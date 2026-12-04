use crate::{
    host::Shared,
    protocol,
    session::{Socket, read, send},
};
use anyhow::{Context, Result, ensure};
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use std::{
    collections::{HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};
use tokio::{
    io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt, SeekFrom},
    sync::watch,
    time::timeout,
};
use tokio_tungstenite::tungstenite::Message;
use uuid::Uuid;

pub const CHUNK: usize = 128 * 1024;
const WINDOW: usize = 8;
const RETENTION: u64 = 7 * 24 * 60 * 60;
const IO_TIMEOUT: Duration = Duration::from_secs(90);
const PREPARE_TIMEOUT: Duration = Duration::from_secs(1800);

pub struct FileScope {
    operation: String,
    file: Option<Uuid>,
}

impl FileScope {
    pub fn from_request(value: &Value) -> Result<Self> {
        let operation = protocol::string(value, "operation")?;
        ensure!(
            matches!(
                operation,
                "files_list" | "files_put" | "files_get" | "files_cancel"
            ),
            "invalid_message"
        );
        let file = if operation == "files_list" {
            None
        } else {
            Some(protocol::identifier(value, "fileId")?)
        };
        Ok(Self {
            operation: operation.to_owned(),
            file,
        })
    }

    fn verify(&self, value: &Value) -> Result<()> {
        ensure!(protocol::kind(value)? == self.operation, "invalid_ticket");
        if let Some(file) = self.file {
            ensure!(file == protocol::identifier(value, "id")?, "invalid_ticket");
        }
        Ok(())
    }
}

#[derive(Clone, Serialize, Deserialize)]
struct FileJob {
    id: Uuid,
    phone: Uuid,
    name: String,
    size: u64,
    outgoing: bool,
    path: PathBuf,
    modified: u64,
    updated: u64,
    status: String,
    #[serde(default)]
    published: Option<PathBuf>,
    #[serde(skip)]
    offset: u64,
}

impl FileJob {
    fn public(&self) -> Value {
        json!({"id":self.id,"clientId":self.phone,"name":self.name,"size":self.size,
               "outgoing":self.outgoing,"status":self.status,"offset":self.offset})
    }
}

#[derive(Clone, Serialize, Deserialize)]
struct Settings {
    directory: PathBuf,
    receive: bool,
}

pub struct Transfers {
    root: PathBuf,
    settings: Settings,
    jobs: HashMap<Uuid, FileJob>,
    tickets: HashMap<Uuid, (Uuid, Uuid, Instant, FileScope)>,
    active: HashMap<Uuid, watch::Sender<bool>>,
}

impl Transfers {
    pub fn open(root: &Path) -> Result<Self> {
        let root = root.join("files");
        fs::create_dir_all(&root)?;
        let default = Settings {
            directory: std::env::var_os("USERPROFILE")
                .map(PathBuf::from)
                .unwrap_or_else(|| root.clone())
                .join("Downloads")
                .join("PC Power Control"),
            receive: true,
        };
        let settings = fs::read(root.join("settings.json"))
            .ok()
            .and_then(|bytes| serde_json::from_slice(&bytes).ok())
            .unwrap_or(default);
        let mut jobs = HashMap::new();
        for entry in fs::read_dir(&root)?.flatten() {
            if entry.path().extension().and_then(|value| value.to_str()) != Some("json") {
                continue;
            }
            let Ok(bytes) = fs::read(entry.path()) else {
                continue;
            };
            let Ok(mut job) = serde_json::from_slice::<FileJob>(&bytes) else {
                continue;
            };
            if job.status == "transferring" {
                job.status = "queued".into();
            }
            if job.status == "complete" {
                job.offset = job.size;
            }
            if !job.outgoing && job.status == "queued" {
                job.offset = fs::metadata(&job.path).map(|m| m.len()).unwrap_or(0);
            }
            jobs.insert(job.id, job);
        }
        Ok(Self {
            root,
            settings,
            jobs,
            tickets: HashMap::new(),
            active: HashMap::new(),
        })
    }

    pub fn prune_unpaired(&mut self, paired: HashSet<Uuid>) -> Result<()> {
        self.prune(|job| {
            !paired.contains(&job.phone) || now().saturating_sub(job.updated) > RETENTION
        })
    }

    fn prune(&mut self, remove: impl Fn(&FileJob) -> bool) -> Result<()> {
        let ids: Vec<_> = self
            .jobs
            .values()
            .filter(|job| remove(job))
            .map(|job| job.id)
            .collect();
        for id in ids {
            self.cancel(id)?;
            self.jobs.remove(&id);
            ignore_not_found(fs::remove_file(self.record(id)))?;
        }
        Ok(())
    }

    pub fn revoke(&mut self, phone: Uuid) -> Result<()> {
        self.tickets.retain(|_, entry| entry.1 != phone);
        self.prune(|job| job.phone == phone)
    }
    pub fn stopped(&mut self) {
        self.tickets.clear();
        self.active.clear();
        for job in self
            .jobs
            .values_mut()
            .filter(|job| job.status == "transferring")
        {
            job.status = "queued".into();
        }
    }

    fn record(&self, id: Uuid) -> PathBuf {
        self.root.join(format!("{id}.json"))
    }
    fn store(&mut self, job: FileJob) -> Result<()> {
        save_json(&self.record(job.id), &job)?;
        self.jobs.insert(job.id, job);
        Ok(())
    }
    pub fn auto_receive(&self) -> bool {
        self.settings.receive
    }
    pub fn destination(&self) -> &Path {
        &self.settings.directory
    }
    pub fn settings(&mut self, input: &Value) -> Result<()> {
        let mut next = self.settings.clone();
        if let Some(receive) = input["receive"].as_bool() {
            next.receive = receive;
        }
        if let Some(path) = input["directory"].as_str() {
            let path = PathBuf::from(path);
            ensure!(
                path.is_absolute() && path.is_dir(),
                "Choose an existing receive folder"
            );
            next.directory = fs::canonicalize(path)?;
        }
        save_json(&self.root.join("settings.json"), &next)?;
        self.settings = next;
        Ok(())
    }
    pub fn snapshot(&self, phone: Option<Uuid>) -> Vec<Value> {
        let mut jobs: Vec<_> = self
            .jobs
            .values()
            .filter(|job| phone.is_none_or(|p| job.phone == p))
            .collect();
        jobs.sort_by_key(|job| (std::cmp::Reverse(job.updated), job.id));
        jobs.into_iter()
            .filter(|job| now().saturating_sub(job.updated) <= RETENTION)
            .take(if phone.is_some() { 24 } else { 250 })
            .map(FileJob::public)
            .collect()
    }
    pub fn queue(&mut self, phone: Uuid, input: &Value) -> Result<()> {
        let paths = input["paths"]
            .as_array()
            .context("Pick one or more files")?;
        let jobs = paths
            .iter()
            .map(|value| -> Result<_> {
                let path = fs::canonicalize(value.as_str().context("Invalid path")?)?;
                let meta = fs::metadata(&path)?;
                ensure!(meta.is_file(), "Only individual files can be sent");
                let name = path
                    .file_name()
                    .context("Invalid file name")?
                    .to_string_lossy()
                    .into_owned();
                Ok(FileJob {
                    id: Uuid::new_v4(),
                    phone,
                    name,
                    size: meta.len(),
                    outgoing: true,
                    path,
                    modified: stamp(meta.modified()?),
                    updated: now(),
                    status: "queued".into(),
                    published: None,
                    offset: 0,
                })
            })
            .collect::<Result<Vec<_>>>()?;
        for job in jobs {
            self.store(job)?;
        }
        Ok(())
    }
    fn offer(&mut self, phone: Uuid, id: Uuid, input: &Value) -> Result<FileJob> {
        let size = input["size"]
            .as_u64()
            .filter(|size| *size <= i64::MAX as u64)
            .context("invalid_size")?;
        let name = safe_name(protocol::string(input, "name")?);
        if let Some(job) = self.jobs.get(&id) {
            ensure!(
                job.phone == phone && !job.outgoing && job.size == size && job.name == name,
                "invalid_file"
            );
            return Ok(job.clone());
        }
        ensure!(self.settings.receive, "receiving_paused");
        let directory = &self.settings.directory;
        fs::create_dir_all(directory)?;
        let path = fs::canonicalize(directory)?.join(format!(".pcpower-{id}.part"));
        let job = FileJob {
            id,
            phone,
            name,
            size,
            outgoing: false,
            path,
            modified: 0,
            updated: now(),
            status: "queued".into(),
            published: None,
            offset: 0,
        };
        self.store(job.clone())?;
        Ok(job)
    }
    pub fn cancel(&mut self, id: Uuid) -> Result<()> {
        let Some(mut job) = self.jobs.get(&id).cloned() else {
            return Ok(());
        };
        if job.status == "complete" {
            return Ok(());
        }
        if let Some(active) = self.active.get(&id) {
            active.send_replace(true);
        }
        if !job.outgoing && !self.active.contains_key(&id) {
            ignore_not_found(fs::remove_file(&job.path))?;
        }
        job.status = "cancelled".into();
        self.store(job)
    }
    pub fn ticket(&mut self, request: Uuid, phone: Uuid, scope: FileScope) -> Uuid {
        let now = Instant::now();
        self.tickets
            .retain(|_, entry| entry.2 > now && entry.0 != request);
        let ticket = Uuid::new_v4();
        self.tickets.insert(
            ticket,
            (request, phone, now + Duration::from_secs(15), scope),
        );
        ticket
    }
    fn claim(&mut self, ticket: Uuid) -> Option<(Uuid, Uuid, FileScope)> {
        let (request, phone, expires, scope) = self.tickets.remove(&ticket)?;
        (expires > Instant::now()).then_some((request, phone, scope))
    }
}

pub async fn serve(socket: &mut Socket, state: &Shared) -> Result<()> {
    let attach = timeout(Duration::from_secs(10), read(socket)).await??;
    ensure!(
        protocol::kind(&attach)? == "files_attach",
        "invalid_message"
    );
    let (phone, revoked, scope) = {
        let mut host = state.lock().await;
        let (request, phone, scope) = host
            .files
            .claim(protocol::identifier(&attach, "ticket")?)
            .context("invalid_ticket")?;
        let client = host.clients.get(&request).context("connection_closed")?;
        ensure!(client.client_id == phone, "invalid_ticket");
        (phone, client.close.subscribe(), scope)
    };
    let result = serve_request(socket, state, phone, revoked, scope).await;
    if let Err(error) = result {
        let _ = send(
            socket,
            json!({"v":1,"type":"files_error","message":error.to_string()}),
        )
        .await;
    }
    Ok(())
}

async fn serve_request(
    socket: &mut Socket,
    state: &Shared,
    phone: Uuid,
    mut revoked: watch::Receiver<bool>,
    scope: FileScope,
) -> Result<()> {
    let request = timeout(Duration::from_secs(10), read(socket)).await??;
    scope.verify(&request)?;
    let action = protocol::kind(&request)?;
    if action == "files_list" {
        let mut host = state.lock().await;
        host.files
            .prune(|job| now().saturating_sub(job.updated) > RETENTION)?;
        let mut queued: Vec<_> = host
            .files
            .jobs
            .values()
            .filter(|job| job.phone == phone && job.outgoing && job.status == "queued")
            .collect();
        queued.sort_by_key(|job| (job.updated, job.id));
        let next = queued.first().map(|job| job.public());
        drop(host);
        return send(socket, json!({"v":1,"type":"files_list","next":next})).await;
    }
    let id = protocol::identifier(&request, "id")?;
    let (mut job, mut cancelled) = {
        let mut host = state.lock().await;
        ensure!(host.storage.phones().contains_key(&phone), "access_revoked");
        if action == "files_cancel" {
            if host
                .files
                .jobs
                .get(&id)
                .is_some_and(|job| job.phone == phone)
            {
                host.files.cancel(id)?;
            }
            host.publish();
            drop(host);
            return send(socket, json!({"v":1,"type":"files_cancelled"})).await;
        }
        let mut job = if action == "files_put" {
            host.files.offer(phone, id, &request)?
        } else {
            host.files.jobs.get(&id).cloned().context("invalid_file")?
        };
        ensure!(
            job.phone == phone
                && ((action == "files_get" && job.outgoing)
                    || (action == "files_put" && !job.outgoing)),
            "invalid_file"
        );
        if job.status == "complete" {
            drop(host);
            return send(socket, json!({"v":1,"type":"files_complete"})).await;
        }
        ensure!(job.status != "cancelled", "cancelled");
        ensure!(!host.files.active.contains_key(&id), "transfer_busy");
        let (cancel, receiver) = watch::channel(false);
        job.status = "transferring".into();
        job.updated = now();
        host.files.store(job.clone())?;
        host.files.active.insert(id, cancel);
        host.publish();
        (job, receiver)
    };
    let result = tokio::select! {
        _ = cancelled.changed() => Err(anyhow::anyhow!("cancelled")),
        _ = revoked.changed() => Err(anyhow::anyhow!("connection_closed")),
        result = exchange(socket, state, &mut job, &request) => result,
    };
    let failed = result.as_ref().err().is_some_and(|error| {
        error.to_string() == "source_changed"
            || error
                .downcast_ref::<std::io::Error>()
                .is_some_and(|error| error.kind() == std::io::ErrorKind::NotFound && job.outgoing)
    });
    settle(state, job, result.is_ok(), failed).await?;
    result?;
    send(socket, json!({"v":1,"type":"files_complete"})).await
}

async fn settle(state: &Shared, mut job: FileJob, success: bool, failed: bool) -> Result<()> {
    let mut host = state.lock().await;
    let Some(active) = host.files.active.remove(&job.id) else {
        return Ok(());
    };
    if *active.borrow() || !host.files.jobs.contains_key(&job.id) {
        if !job.outgoing {
            let _ = fs::remove_file(&job.path);
        }
    } else {
        job.status = if success {
            "complete"
        } else if failed {
            "failed"
        } else {
            "queued"
        }
        .into();
        job.updated = now();
        host.files.store(job)?;
    }
    host.publish();
    Ok(())
}

async fn progress(state: &Shared, job: &FileJob) {
    let mut host = state.lock().await;
    if let Some(current) = host.files.jobs.get_mut(&job.id) {
        current.offset = job.offset;
    }
    host.publish();
}

async fn exchange(
    socket: &mut Socket,
    state: &Shared,
    job: &mut FileJob,
    request: &Value,
) -> Result<()> {
    if job.outgoing {
        let mut file = tokio::fs::File::open(&job.path).await?;
        verify_source(&file, job).await?;
        let offset = request["offset"]
            .as_u64()
            .filter(|offset| *offset <= job.size)
            .context("invalid_offset")?;
        let mut digest = hash_prefix(&mut file, offset).await?;
        job.offset = offset;
        send(socket, json!({"v":1,"type":"files_ready","offset":offset})).await?;
        let mut buffer = vec![0; CHUNK];
        let mut report = Instant::now();
        let mut sent = offset;
        while job.offset < job.size {
            let mut acknowledgements = Vec::with_capacity(WINDOW);
            for _ in 0..WINDOW {
                if sent == job.size {
                    break;
                }
                let limit = CHUNK.min((job.size - sent).try_into().unwrap_or(CHUNK));
                file.read_exact(&mut buffer[..limit]).await?;
                digest.update(&buffer[..limit]);
                timeout(
                    IO_TIMEOUT,
                    socket.send(Message::Binary(buffer[..limit].to_vec().into())),
                )
                .await??;
                sent += limit as u64;
                acknowledgements.push(sent);
            }
            for offset in acknowledgements {
                let ack = timeout(IO_TIMEOUT, read(socket)).await??;
                ensure!(
                    protocol::kind(&ack)? == "files_ack" && ack["offset"].as_u64() == Some(offset),
                    "invalid_offset"
                );
                job.offset = offset;
            }
            if report.elapsed() >= Duration::from_millis(250) {
                progress(state, job).await;
                report = Instant::now();
            }
        }
        verify_source(&file, job).await?;
        send(
            socket,
            json!({"v":1,"type":"files_finish","sha256":hex::encode(digest.finalize())}),
        )
        .await?;
        ensure!(
            protocol::kind(&timeout(PREPARE_TIMEOUT, read(socket)).await??)? == "files_commit",
            "transfer_incomplete"
        );
        Ok(())
    } else {
        let mut file = tokio::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .read(true)
            .write(true)
            .open(&job.path)
            .await?;
        job.offset = file.metadata().await?.len();
        ensure!(job.offset <= job.size, "invalid_offset");
        let mut digest = hash_prefix(&mut file, job.offset).await?;
        send(
            socket,
            json!({"v":1,"type":"files_ready","offset":job.offset}),
        )
        .await?;
        let mut report = Instant::now();
        while job.offset < job.size {
            let frame = timeout(IO_TIMEOUT, socket.next())
                .await?
                .context("connection_closed")??;
            let Message::Binary(bytes) = frame else {
                anyhow::bail!("invalid_chunk")
            };
            ensure!(
                !bytes.is_empty()
                    && bytes.len() <= CHUNK
                    && bytes.len() as u64 <= job.size - job.offset,
                "invalid_chunk"
            );
            file.write_all(&bytes).await?;
            file.sync_data().await?;
            digest.update(&bytes);
            job.offset += bytes.len() as u64;
            send(
                socket,
                json!({"v":1,"type":"files_ack","offset":job.offset}),
            )
            .await?;
            if report.elapsed() >= Duration::from_millis(250) {
                progress(state, job).await;
                report = Instant::now();
            }
        }
        let finish = timeout(IO_TIMEOUT, read(socket)).await??;
        if protocol::kind(&finish)? != "files_finish"
            || finish["sha256"].as_str() != Some(&hex::encode(digest.finalize()))
        {
            file.set_len(0).await?;
            job.offset = 0;
            anyhow::bail!("checksum_mismatch");
        }
        drop(file);
        job.published = Some(publish(&job.path, &job.name)?);
        Ok(())
    }
}

async fn verify_source(file: &tokio::fs::File, job: &FileJob) -> Result<()> {
    let meta = file.metadata().await?;
    ensure!(
        meta.len() == job.size && stamp(meta.modified()?) == job.modified,
        "source_changed"
    );
    Ok(())
}

async fn hash_prefix(file: &mut tokio::fs::File, mut remaining: u64) -> Result<Sha256> {
    file.seek(SeekFrom::Start(0)).await?;
    let mut hash = Sha256::new();
    let mut buffer = vec![0; CHUNK];
    while remaining != 0 {
        let amount = CHUNK.min(remaining.try_into().unwrap_or(CHUNK));
        file.read_exact(&mut buffer[..amount]).await?;
        hash.update(&buffer[..amount]);
        remaining -= amount as u64;
    }
    Ok(hash)
}

fn safe_name(name: &str) -> String {
    let name: String = name
        .chars()
        .map(|c| {
            if c.is_control() || "<>:\"/\\|?*".contains(c) {
                '_'
            } else {
                c
            }
        })
        .take(80)
        .collect();
    let name = name.trim_matches(['.', ' ']);
    if name.is_empty() {
        return "file".into();
    }
    let stem = name
        .split('.')
        .next()
        .unwrap_or_default()
        .to_ascii_uppercase();
    if matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
    ) || ((stem.starts_with("COM") || stem.starts_with("LPT")) && stem.chars().count() == 4)
    {
        return format!("_{name}");
    }
    name.into()
}

fn publish(part: &Path, name: &str) -> Result<PathBuf> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::Storage::FileSystem::MoveFileW;
    let parent = part.parent().context("invalid_destination")?;
    let mut index = 0;
    loop {
        let name = if index == 0 {
            name.to_owned()
        } else if let Some((stem, ext)) = name.rsplit_once('.') {
            format!("{stem} ({index}).{ext}")
        } else {
            format!("{name} ({index})")
        };
        let target = parent.join(name);
        let from: Vec<u16> = part.as_os_str().encode_wide().chain([0]).collect();
        let to: Vec<u16> = target.as_os_str().encode_wide().chain([0]).collect();
        if unsafe { MoveFileW(from.as_ptr(), to.as_ptr()) } != 0 {
            return Ok(target);
        }
        let error = std::io::Error::last_os_error();
        if error.kind() != std::io::ErrorKind::AlreadyExists {
            return Err(error.into());
        }
        index += 1;
    }
}

fn save_json(path: &Path, value: &impl Serialize) -> Result<()> {
    let tmp = path.with_extension("tmp");
    fs::write(&tmp, serde_json::to_vec(value)?)?;
    fs::rename(tmp, path)?;
    Ok(())
}
fn ignore_not_found(result: std::io::Result<()>) -> Result<()> {
    match result {
        Ok(()) => Ok(()),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error.into()),
    }
}
fn now() -> u64 {
    stamp(SystemTime::now()) / 1000
}
fn stamp(value: SystemTime) -> u64 {
    value
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .try_into()
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wire_sizes_are_64_bit_and_receive_names_are_safe() {
        let directory = tempfile::tempdir().unwrap();
        let mut files = Transfers::open(directory.path()).unwrap();
        files
            .settings(&json!({"directory": directory.path()}))
            .unwrap();
        let size = (1_u64 << 32) + 10;
        let job = files
            .offer(
                Uuid::new_v4(),
                Uuid::new_v4(),
                &json!({"size":size,"name":"../NUL:bad.exe"}),
            )
            .unwrap();
        assert_eq!(job.public()["size"].as_u64(), Some(size));
        assert_eq!(job.name, "_NUL_bad.exe");
        assert_eq!(safe_name("COM1.txt"), "_COM1.txt");
        assert_eq!(safe_name("مرحبا.pdf"), "مرحبا.pdf");
    }
}

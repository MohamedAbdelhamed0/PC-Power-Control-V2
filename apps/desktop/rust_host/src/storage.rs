use crate::protocol;
use anyhow::{Context, Result, ensure};
use base64::{Engine, engine::general_purpose::STANDARD};
use rcgen::generate_simple_self_signed;
use serde::{Deserialize, Serialize};
use std::{
    collections::BTreeMap,
    fs::{self, File, OpenOptions},
    io::Write,
    path::{Path, PathBuf},
    sync::Arc,
};
use tokio_rustls::rustls::{
    ServerConfig,
    pki_types::{CertificateDer, PrivatePkcs8KeyDer},
};
use uuid::Uuid;

#[derive(Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Phone {
    pub client_id: Uuid,
    pub name: String,
    pub token_hash: String,
}

#[derive(Clone, Deserialize, Serialize)]
struct Records {
    host_id: Uuid,
    certificate: String,
    private_key: String,
    phones: BTreeMap<Uuid, Phone>,
}

pub struct Storage {
    directory: PathBuf,
    records: Records,
    _lock: File,
}

impl Storage {
    pub fn directory(&self) -> &Path {
        &self.directory
    }
    pub fn open(directory: PathBuf) -> Result<Self> {
        fs::create_dir_all(&directory)?;
        let lock = OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(directory.join("host.lock"))?;
        lock.try_lock()
            .context("Another PC Power Control host is running")?;
        let path = directory.join("host.json");
        let records = match fs::read(&path) {
            Ok(bytes) => serde_json::from_slice(&bytes).context("Invalid host storage")?,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                let host_id = Uuid::new_v4();
                let cert = generate_simple_self_signed(vec![format!("pc-{host_id}.local")])?;
                let records = Records {
                    host_id,
                    certificate: STANDARD.encode(cert.cert.der()),
                    private_key: STANDARD
                        .encode(protect(&cert.signing_key.serialize_der(), false)?),
                    phones: BTreeMap::new(),
                };
                write_records(&directory, &records)?;
                records
            }
            Err(error) => return Err(error.into()),
        };
        Ok(Self {
            directory,
            records,
            _lock: lock,
        })
    }

    pub fn host_id(&self) -> Uuid {
        self.records.host_id
    }

    pub fn phones(&self) -> &BTreeMap<Uuid, Phone> {
        &self.records.phones
    }

    pub fn tls(&self) -> Result<(Arc<ServerConfig>, String)> {
        let certificate = STANDARD.decode(&self.records.certificate)?;
        let fingerprint = protocol::digest(&certificate);
        let private_key = protect(&STANDARD.decode(&self.records.private_key)?, true)?;
        let config = ServerConfig::builder()
            .with_no_client_auth()
            .with_single_cert(
                vec![CertificateDer::from(certificate)],
                PrivatePkcs8KeyDer::from(private_key).into(),
            )?;
        Ok((Arc::new(config), fingerprint))
    }

    pub fn add(&mut self, phone: Phone) -> Result<()> {
        let mut updated = self.records.clone();
        updated.phones.insert(phone.client_id, phone);
        write_records(&self.directory, &updated)?;
        self.records = updated;
        Ok(())
    }

    pub fn revoke(&mut self, client_id: Uuid) -> Result<()> {
        let mut updated = self.records.clone();
        if updated.phones.remove(&client_id).is_some() {
            write_records(&self.directory, &updated)?;
            self.records = updated;
        }
        Ok(())
    }
}

fn write_records(directory: &Path, records: &Records) -> Result<()> {
    write_json(directory, "host.json", records)
}

pub fn write_json(directory: &Path, name: &str, value: &impl Serialize) -> Result<()> {
    let temporary = directory.join(format!("{name}.tmp"));
    let mut file = File::create(&temporary)?;
    file.write_all(&serde_json::to_vec(value)?)?;
    file.sync_all()?;
    drop(file);
    fs::rename(temporary, directory.join(name))?;
    Ok(())
}

#[cfg(windows)]
fn protect(input: &[u8], decrypt: bool) -> Result<Vec<u8>> {
    use std::{ptr, slice};
    use windows_sys::Win32::{
        Foundation::LocalFree,
        Security::Cryptography::{
            CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptProtectData, CryptUnprotectData,
        },
    };

    let blob = CRYPT_INTEGER_BLOB {
        cbData: input.len().try_into()?,
        pbData: input.as_ptr().cast_mut(),
    };
    let mut output = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: ptr::null_mut(),
    };
    // DPAPI owns the output buffer and requires LocalFree after copying it.
    unsafe {
        let success = if decrypt {
            CryptUnprotectData(
                &blob,
                ptr::null_mut(),
                ptr::null(),
                ptr::null(),
                ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        } else {
            CryptProtectData(
                &blob,
                ptr::null(),
                ptr::null(),
                ptr::null(),
                ptr::null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        };
        if success == 0 {
            return Err(std::io::Error::last_os_error()).context("Windows DPAPI");
        }
        ensure!(
            !output.pbData.is_null(),
            "Windows DPAPI returned an empty buffer"
        );
        let bytes = slice::from_raw_parts(output.pbData, output.cbData as usize).to_vec();
        LocalFree(output.pbData.cast());
        Ok(bytes)
    }
}

#[cfg(not(windows))]
fn protect(_input: &[u8], _decrypt: bool) -> Result<Vec<u8>> {
    anyhow::bail!("PC Power Control hosting requires Windows")
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn identity_and_credentials_survive_reopen() {
        let directory = tempfile::tempdir().unwrap();
        let mut storage = Storage::open(directory.path().into()).unwrap();
        assert!(Storage::open(directory.path().into()).is_err());
        let identity = storage.host_id();
        let fingerprint = storage.tls().unwrap().1;
        let client_id = Uuid::new_v4();
        storage
            .add(Phone {
                client_id,
                name: "Android".into(),
                token_hash: "hash".into(),
            })
            .unwrap();
        drop(storage);
        let mut reopened = Storage::open(directory.path().into()).unwrap();
        assert_eq!(reopened.host_id(), identity);
        assert_eq!(reopened.tls().unwrap().1, fingerprint);
        assert_eq!(reopened.phones()[&client_id].token_hash, "hash");
        reopened.revoke(client_id).unwrap();
        assert!(reopened.phones().is_empty());
    }
}

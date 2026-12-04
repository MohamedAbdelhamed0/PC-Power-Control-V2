use crate::{
    barcode::Receiver, clipboard, desktop::Remote, files::Transfers, gamepad::Slots, protocol,
    quick::QuickActions, session, storage::Storage,
};
use anyhow::{Context, Result};
use mdns_sd::{IfKind, ServiceDaemon, ServiceInfo};
use serde_json::{Value, json};
use std::{collections::HashMap, net::Ipv4Addr, sync::Arc};
use tokio::{
    net::TcpListener,
    sync::{Mutex, Semaphore, mpsc, oneshot, watch},
    task::{JoinHandle, JoinSet},
};
use tokio_rustls::TlsAcceptor;
use uuid::Uuid;

pub type Shared = Arc<Mutex<Host>>;

pub struct Approval {
    pub id: Uuid,
    pub phone_name: String,
    pub code: Option<String>,
    pub decision: Option<oneshot::Sender<bool>>,
}

pub struct ClientSession {
    pub client_id: Uuid,
    pub name: String,
    pub close: watch::Sender<bool>,
    pub clipboard: Option<mpsc::Sender<clipboard::Offer>>,
}

pub struct Host {
    pub name: String,
    pub storage: Storage,
    pub pending: Option<Approval>,
    pub clients: HashMap<Uuid, ClientSession>,
    pub desktop: Option<Arc<Remote>>,
    pub pad_slots: Arc<Slots>,
    pub files: Transfers,
    pub quick: QuickActions,
    barcode_receiver: Option<Receiver>,
    pub clipboard: Option<clipboard::Delivery>,
    pub last_test_phone: Option<String>,
    changes: watch::Sender<Value>,
    hosting: bool,
}

impl Host {
    pub fn new(storage: Storage, changes: watch::Sender<Value>) -> Result<Self> {
        let name = std::env::var("COMPUTERNAME").unwrap_or_else(|_| "Windows PC".into());
        let mut files = Transfers::open(storage.directory())?;
        let quick = QuickActions::open(storage.directory())?;
        files.prune_unpaired(storage.phones().keys().copied().collect())?;
        Ok(Self {
            name: name.chars().take(48).collect(),
            storage,
            pending: None,
            clients: HashMap::new(),
            desktop: None,
            pad_slots: Arc::new(Slots::default()),
            files,
            quick,
            barcode_receiver: None,
            clipboard: None,
            last_test_phone: None,
            changes,
            hosting: false,
        })
    }

    pub fn barcode_settings(&mut self, command: &Value) -> Result<()> {
        self.barcode_receiver = match command.get("clientId") {
            Some(Value::Null) => None,
            _ => {
                let client_id = protocol::identifier(command, "clientId")?;
                anyhow::ensure!(
                    self.hosting && self.storage.phones().contains_key(&client_id),
                    "Start hosting and select a paired phone to receive scans"
                );
                let suffix = serde_json::from_value(command["suffix"].clone())
                    .context("Invalid barcode suffix")?;
                Some(Receiver { client_id, suffix })
            }
        };
        Ok(())
    }

    pub fn barcode_receiver(&self, owner: Uuid) -> Option<Receiver> {
        self.barcode_receiver.filter(|receiver| {
            self.hosting
                && self.storage.phones().contains_key(&receiver.client_id)
                && self.clients.get(&owner).is_some_and(|client| {
                    client.client_id == receiver.client_id && !*client.close.borrow()
                })
        })
    }

    pub fn files_command(&mut self, command: &Value) -> Result<()> {
        match protocol::kind(command)? {
            "files_queue" => {
                let phone = protocol::identifier(command, "clientId")?;
                anyhow::ensure!(
                    self.storage.phones().contains_key(&phone),
                    "Phone is not paired"
                );
                self.files.queue(phone, command)
            }
            "files_cancel" => self.files.cancel(protocol::identifier(command, "fileId")?),
            "files_settings" => self.files.settings(command),
            _ => anyhow::bail!("Unknown file command"),
        }
    }

    pub fn publish(&self) {
        let mut phones: Vec<_> = self
            .storage
            .phones()
            .values()
            .map(|phone| {
                json!({
                    "id": phone.client_id,
                    "name": phone.name,
                    "clipboard": self.clients.values().any(|client| client.client_id == phone.client_id && client.clipboard.is_some() && !*client.close.borrow()),
                    "connected": self.clients.values().any(|client| client.client_id == phone.client_id),
                })
            })
            .collect();
        phones.sort_by_key(|phone| phone["name"].as_str().unwrap_or_default().to_lowercase());
        let pending =
            self.pending.as_ref().and_then(|pending| {
                pending.code.as_ref().filter(|_| pending.decision.is_some()).map(|code| {
                json!({"id": pending.id, "phoneName": pending.phone_name, "code": code})
            })
            });
        self.changes.send_replace(json!({
            "v": protocol::VERSION,
            "type": "status",
            "name": self.name,
            "hosting": self.hosting,
            "pending": pending,
            "phones": phones,
            "lastTestPhone": self.last_test_phone,
            "barcodeReceiver": self.barcode_receiver,
            "clipboardDelivery": self.clipboard,
            "quickActions": self.quick.status(),
            "files": self.files.snapshot(None),
            "filesReceive": self.files.auto_receive(),
            "filesDirectory": self.files.destination(),
            "control": self.desktop.as_ref().filter(|remote| !remote.stopped()).map(|remote| remote.status()),
        }));
    }

    pub fn decide(&mut self, request_id: Uuid, approved: bool) {
        if let Some(pending) = self
            .pending
            .as_mut()
            .filter(|pending| pending.id == request_id)
            && let Some(decision) = pending.decision.take()
        {
            let _ = decision.send(approved);
        }
        self.publish();
    }

    pub fn revoke(&mut self, client_id: Uuid) -> Result<()> {
        self.storage.revoke(client_id)?;
        if self
            .barcode_receiver
            .is_some_and(|receiver| receiver.client_id == client_id)
        {
            self.barcode_receiver = None;
        }
        let _ = self.files.revoke(client_id);
        let owner = self.desktop.as_ref().and_then(|remote| {
            self.clients
                .get(&remote.owner)
                .filter(|client| client.client_id == client_id)
                .map(|_| remote.owner)
        });
        if let Some(owner) = owner {
            self.end_desktop(Some(owner), "access_revoked");
        }
        for client in self
            .clients
            .values()
            .filter(|client| client.client_id == client_id)
        {
            client.close.send_replace(true);
        }
        self.publish();
        Ok(())
    }

    pub fn end_desktop(&mut self, owner: Option<Uuid>, reason: &'static str) {
        if self
            .desktop
            .as_ref()
            .is_some_and(|remote| owner.is_none_or(|id| id == remote.owner))
        {
            if let Some(remote) = self.desktop.take() {
                remote.stop(reason);
            }
            self.publish();
        }
    }
}

pub struct RunningHost {
    stop: oneshot::Sender<()>,
    task: JoinHandle<()>,
}

impl RunningHost {
    pub async fn start(state: Shared) -> Result<Self> {
        let test_port = if cfg!(debug_assertions) {
            std::env::var("PC_POWER_TEST_PORT")
                .ok()
                .and_then(|port| port.parse::<u16>().ok())
        } else {
            None
        };
        let address = if test_port.is_some() {
            Ipv4Addr::LOCALHOST
        } else {
            Ipv4Addr::UNSPECIFIED
        };
        let listener = TcpListener::bind((address, test_port.unwrap_or(48731)))
            .await
            .context("The PC Power Control TCP port is unavailable")?;
        let (name, id, tls, fingerprint) = {
            let host = state.lock().await;
            let (tls, fingerprint) = host.storage.tls()?;
            (
                host.name.clone(),
                host.storage.host_id(),
                TlsAcceptor::from(tls),
                fingerprint,
            )
        };
        let advertisement = if test_port.is_some() {
            None
        } else {
            let daemon = ServiceDaemon::new().context("Could not start local discovery")?;
            let fullname = (|| -> Result<String> {
                daemon.disable_interface(vec![IfKind::IPv6, IfKind::LoopbackV4])?;
                let service = ServiceInfo::new(
                    "_pcpower._tcp.local.",
                    &format!("PC Power {}", &id.to_string()[..8]),
                    &format!("pc-{id}.local."),
                    "",
                    listener.local_addr()?.port(),
                    &[
                        ("id", id.to_string().as_str()),
                        ("name", name.as_str()),
                        ("v", "1"),
                    ][..],
                )?
                .enable_addr_auto();
                let fullname = service.get_fullname().to_owned();
                daemon.register(service)?;
                Ok(fullname)
            })();
            match fullname {
                Ok(fullname) => Some((daemon, fullname)),
                Err(error) => {
                    let _ = daemon.shutdown();
                    return Err(error);
                }
            }
        };

        {
            let mut host = state.lock().await;
            host.hosting = true;
            host.last_test_phone = None;
            host.publish();
        }
        let (stop, stopped) = oneshot::channel();
        let task = tokio::spawn(async move {
            accept(listener, tls, fingerprint, state.clone(), stopped).await;
            if let Some((daemon, fullname)) = advertisement {
                if let Ok(receipt) = daemon.unregister(&fullname) {
                    let _ = receipt.recv_timeout(std::time::Duration::from_millis(500));
                }
                if let Ok(receipt) = daemon.shutdown() {
                    let _ = receipt.recv_timeout(std::time::Duration::from_millis(500));
                }
            }
            let mut host = state.lock().await;
            host.hosting = false;
            host.barcode_receiver = None;
            host.pending = None;
            host.clients.clear();
            host.files.stopped();
            host.last_test_phone = None;
            host.publish();
        });
        Ok(Self { stop, task })
    }

    pub async fn stop(self) {
        let _ = self.stop.send(());
        let _ = self.task.await;
    }

    pub fn is_finished(&self) -> bool {
        self.task.is_finished()
    }
}

async fn accept(
    listener: TcpListener,
    tls: TlsAcceptor,
    fingerprint: String,
    host: Shared,
    mut stopped: oneshot::Receiver<()>,
) {
    let permits = Arc::new(Semaphore::new(16));
    let mut tasks = JoinSet::new();
    loop {
        tokio::select! {
            _ = &mut stopped => break,
            _ = tasks.join_next(), if !tasks.is_empty() => {}
            connection = listener.accept() => {
                let Ok((socket, _)) = connection else { break };
                let Ok(permit) = permits.clone().try_acquire_owned() else { continue };
                let (tls, fingerprint, host) = (tls.clone(), fingerprint.clone(), host.clone());
                tasks.spawn(async move {
                    let _permit = permit;
                    session::serve(socket, tls, &fingerprint, host).await;
                });
            }
        }
    }
    host.lock().await.end_desktop(None, "hosting_stopped");
    tasks.shutdown().await;
}

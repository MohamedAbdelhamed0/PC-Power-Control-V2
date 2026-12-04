use crate::{desktop, host::Shared, protocol, storage::write_json};
use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    fs,
    mem::size_of,
    os::windows::ffi::OsStrExt,
    path::{Path, PathBuf},
    sync::Arc,
};
use tokio::sync::{Semaphore, watch};
use uuid::Uuid;
use windows::{
    Win32::{
        System::Com::{
            COINIT_APARTMENTTHREADED, COINIT_DISABLE_OLE1DDE, CoInitializeEx, CoUninitialize,
        },
        UI::{
            Shell::{
                SEE_MASK_FLAG_NO_UI, SEE_MASK_NOASYNC, SEE_MASK_UNICODE, SHELLEXECUTEINFOW,
                ShellExecuteExW,
            },
            WindowsAndMessaging::SW_SHOWNORMAL,
        },
    },
    core::{PCWSTR, w},
};

const MAX_FAVORITES: usize = 24;
const MAX_LABEL: usize = 48;

#[derive(Clone, Default, Deserialize, Serialize)]
struct Settings {
    favorites: Vec<Favorite>,
    startup: Startup,
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Favorite {
    id: Uuid,
    name: String,
    path: PathBuf,
    in_routine: bool,
}

#[derive(Clone, Copy, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(tag = "mode", rename_all = "snake_case")]
pub enum Startup {
    #[default]
    Manual,
    Windows,
    Android {
        #[serde(rename = "clientId")]
        client_id: Uuid,
    },
}

#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Request {
    Catalog,
    Media {
        key: MediaKey,
    },
    Presentation {
        key: PresentationKey,
    },
    Launch {
        #[serde(rename = "appId")]
        app_id: Uuid,
    },
    Routine,
    Startup {
        #[serde(rename = "launchId")]
        launch_id: Uuid,
    },
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum MediaKey {
    VolumeDown,
    VolumeUp,
    Mute,
    Previous,
    PlayPause,
    Next,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum PresentationKey {
    Previous,
    Next,
    ToggleBlank,
}

pub struct QuickActions {
    directory: PathBuf,
    settings: Settings,
    startup_seen: Option<(Uuid, Uuid)>,
    desktop_opened: bool,
    launcher: Arc<Semaphore>,
    pub last_run: Option<Value>,
}

impl QuickActions {
    pub fn open(directory: &Path) -> Result<Self> {
        let settings = match fs::read(directory.join("quick-actions.json")) {
            Ok(bytes) => serde_json::from_slice::<Settings>(&bytes)
                .context("Invalid quick action settings")?,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Settings::default(),
            Err(error) => return Err(error.into()),
        };
        Ok(Self {
            directory: directory.into(),
            settings,
            desktop_opened: false,
            launcher: Arc::new(Semaphore::new(1)),
            startup_seen: None,
            last_run: None,
        })
    }

    pub fn status(&self) -> Value {
        json!({
            "favorites": self.settings.favorites,
            "startup": self.settings.startup,
            "lastRun": self.last_run,
        })
    }

    fn catalog(&self) -> Value {
        json!({"favorites": self.settings.favorites.iter()
            .map(|app| json!({"id": app.id, "name": app.name, "inRoutine": app.in_routine}))
            .collect::<Vec<_>>()})
    }

    fn routine(&self) -> Plan {
        Plan::Open(
            self.settings
                .favorites
                .iter()
                .filter(|app| app.in_routine)
                .cloned()
                .collect(),
            true,
            self.launcher.clone(),
        )
    }

    fn one_app(&self, id: Uuid) -> Option<Plan> {
        self.settings
            .favorites
            .iter()
            .find(|app| app.id == id)
            .map(|app| Plan::Open(vec![app.clone()], false, self.launcher.clone()))
    }

    pub fn edit(&mut self, command: &Value, startup: Option<Startup>) -> Result<()> {
        let mut updated = self.settings.clone();
        match protocol::kind(command)? {
            "quick_add" => {
                let path = PathBuf::from(protocol::string(command, "path")?);
                ensure!(
                    app_path(&path),
                    "Choose an existing Windows application (.exe or .lnk)"
                );
                ensure!(
                    updated.favorites.len() < MAX_FAVORITES,
                    "You can save up to {MAX_FAVORITES} favorite apps"
                );
                let name: String = path
                    .file_stem()
                    .and_then(|item| item.to_str())
                    .unwrap_or("Windows app")
                    .trim()
                    .chars()
                    .take(MAX_LABEL)
                    .collect();
                ensure!(
                    !name.is_empty() && !name.chars().any(char::is_control),
                    "The app needs a valid name"
                );
                ensure!(
                    !updated.favorites.iter().any(|app| app
                        .path
                        .to_string_lossy()
                        .eq_ignore_ascii_case(&path.to_string_lossy())),
                    "That application is already a favorite"
                );
                updated.favorites.push(Favorite {
                    id: Uuid::new_v4(),
                    name,
                    path,
                    in_routine: false,
                });
            }
            "quick_remove" => {
                let id = protocol::identifier(command, "appId")?;
                updated.favorites.retain(|app| app.id != id);
            }
            "quick_include" => {
                let id = protocol::identifier(command, "appId")?;
                let app = updated
                    .favorites
                    .iter_mut()
                    .find(|app| app.id == id)
                    .context("This favorite was removed")?;
                app.in_routine = command["included"]
                    .as_bool()
                    .context("Choose whether to include the app")?;
            }
            "quick_startup" => {
                updated.startup = startup.context("Choose a routine trigger")?;
            }
            _ => anyhow::bail!("Unknown quick actions command"),
        }
        write_json(&self.directory, "quick-actions.json", &updated)?;
        self.settings = updated;
        Ok(())
    }

    fn remote(&mut self, client: Uuid, request: Request) -> Result<Plan, &'static str> {
        match request {
            Request::Catalog => Ok(Plan::Reply(self.catalog())),
            Request::Media { key } => Ok(Plan::Media(key)),
            Request::Presentation { key } => Ok(Plan::Presentation(key)),
            Request::Launch { app_id } => self.one_app(app_id).ok_or("favorite_missing"),
            Request::Routine => Ok(self.routine()),
            Request::Startup { launch_id } => {
                let selected = self.settings.startup == (Startup::Android { client_id: client });
                if !selected || self.startup_seen == Some((client, launch_id)) {
                    return Ok(Plan::Reply(json!({"skipped": true})));
                }
                self.startup_seen = Some((client, launch_id));
                Ok(self.routine())
            }
        }
    }

    fn local(&mut self, command: &Value) -> Result<Option<Plan>> {
        match protocol::kind(command)? {
            "quick_open" => Ok(Some(
                self.one_app(protocol::identifier(command, "appId")?)
                    .context("This favorite was removed")?,
            )),
            "quick_run" => Ok(Some(self.routine())),
            "quick_desktop_opened" => {
                if self.desktop_opened {
                    return Ok(None);
                }
                self.desktop_opened = true;
                Ok((self.settings.startup == Startup::Windows).then(|| self.routine()))
            }
            _ => anyhow::bail!("Unknown quick actions command"),
        }
    }
}

fn app_path(path: &Path) -> bool {
    path.is_absolute()
        && path
            .extension()
            .and_then(|part| part.to_str())
            .is_some_and(|ext| ext.eq_ignore_ascii_case("exe") || ext.eq_ignore_ascii_case("lnk"))
        && path.is_file()
}

type Outcome = Result<Value, &'static str>;

enum Plan {
    Reply(Value),
    Media(MediaKey),
    Presentation(PresentationKey),
    Open(Vec<Favorite>, bool, Arc<Semaphore>),
}

impl Plan {
    async fn execute(self, revoked: Option<watch::Receiver<bool>>) -> Outcome {
        if revoked.as_ref().is_some_and(|close| *close.borrow()) {
            return Err("connection_closed");
        }
        match self {
            Self::Reply(reply) => Ok(reply),
            Self::Media(key) => {
                if !desktop::press_media(key) {
                    return Err("media_unavailable");
                }
                Ok(json!({}))
            }
            Self::Presentation(key) => {
                if !desktop::press_presentation(key) {
                    return Err("presentation_unavailable");
                }
                Ok(json!({}))
            }
            Self::Open(apps, routine, launcher) => {
                let permit = launcher.try_acquire_owned().map_err(|_| "busy")?;
                tokio::task::spawn_blocking(move || {
                    let _permit = permit;
                    let mut results = Vec::new();
                    for app in apps {
                        let still_allowed = revoked
                            .as_ref()
                            .is_none_or(|close| close.has_changed().is_ok() && !*close.borrow());
                        let opened = still_allowed && open_app(&app.path);
                        results.push(json!({"id": app.id, "name": app.name, "opened": opened}));
                    }
                    json!({"results": results, "routine": routine})
                })
                .await
                .map_err(|_| "launch_failed")
            }
        }
    }
}

pub async fn remote(state: &Shared, owner: Uuid, input: &Value) -> Outcome {
    let request = serde_json::from_value(input.clone()).map_err(|_| "invalid_request")?;
    let (plan, closed) = {
        let mut host = state.lock().await;
        let (client, closed) = host
            .clients
            .get(&owner)
            .filter(|session| {
                !*session.close.borrow() && host.storage.phones().contains_key(&session.client_id)
            })
            .map(|session| (session.client_id, session.close.subscribe()))
            .ok_or("connection_closed")?;
        (host.quick.remote(client, request)?, closed)
    };
    let result = plan.execute(Some(closed)).await?;
    if result["routine"] == true {
        let mut host = state.lock().await;
        host.quick.last_run = Some(result.clone());
        host.publish();
    }
    Ok(result)
}

pub async fn local(state: &Shared, command: &Value) -> Result<()> {
    let plan = state.lock().await.quick.local(command)?;
    let Some(plan) = plan else {
        return Ok(());
    };
    let result = plan.execute(None).await.map_err(|code| {
        if code == "busy" {
            anyhow::anyhow!("A favorite app or routine is already opening")
        } else {
            anyhow::anyhow!("Windows could not open the apps")
        }
    })?;
    let mut host = state.lock().await;
    host.quick.last_run = Some(result);
    host.publish();
    Ok(())
}

pub fn reply(id: Uuid, result: Outcome) -> Value {
    match result {
        Ok(data) => json!({"v": protocol::VERSION, "type": "quick_result", "id": id, "data": data}),
        Err(code) => {
            json!({"v": protocol::VERSION, "type": "quick_result", "id": id, "code": code})
        }
    }
}

fn open_app(path: &Path) -> bool {
    if !app_path(path) {
        return false;
    }
    let filename: Vec<_> = path.as_os_str().encode_wide().chain([0]).collect();
    let working_directory: Option<Vec<u16>> = path
        .extension()
        .and_then(|ext| ext.to_str())
        .filter(|ext| ext.eq_ignore_ascii_case("exe"))
        .and_then(|_| path.parent())
        .map(|parent| parent.as_os_str().encode_wide().chain([0]).collect());
    let mut options = SHELLEXECUTEINFOW {
        cbSize: size_of::<SHELLEXECUTEINFOW>() as u32,
        fMask: SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC | SEE_MASK_UNICODE,
        lpVerb: w!("open"),
        lpFile: PCWSTR(filename.as_ptr()),
        lpDirectory: working_directory
            .as_ref()
            .map_or(PCWSTR::null(), |path| PCWSTR(path.as_ptr())),
        nShow: SW_SHOWNORMAL.0,
        ..Default::default()
    };
    unsafe {
        let initialized =
            CoInitializeEx(None, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE).is_ok();
        let opened = ShellExecuteExW(&mut options).is_ok();
        if initialized {
            CoUninitialize();
        }
        opened
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shared_quick_actions_and_replies_match() {
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../docs/fixtures/protocol-v1.json"))
                .unwrap();
        let request = &fixture["quickRequest"];
        let id = protocol::identifier(request, "id").unwrap();
        assert_eq!(protocol::kind(request).unwrap(), "quick_request");
        assert!(matches!(
            serde_json::from_value::<Request>(request.clone()).unwrap(),
            Request::Media {
                key: MediaKey::PlayPause
            }
        ));
        assert_eq!(reply(id, Ok(json!({}))), fixture["quickResult"]);
        assert_eq!(reply(id, Err("favorite_missing")), fixture["quickRejected"]);

        let request = &fixture["presentationRequest"];
        let id = protocol::identifier(request, "id").unwrap();
        assert!(matches!(
            serde_json::from_value::<Request>(request.clone()).unwrap(),
            Request::Presentation {
                key: PresentationKey::ToggleBlank
            }
        ));
        assert_eq!(
            reply(id, Err("presentation_unavailable")),
            fixture["presentationUnavailable"]
        );
    }

    #[test]
    fn automatic_launcher_is_scoped_to_the_selected_phone() {
        let directory = tempfile::tempdir().unwrap();
        let phone = Uuid::new_v4();
        let other = Uuid::new_v4();
        let launch_id = Uuid::new_v4();
        let mut settings = QuickActions::open(directory.path()).unwrap();
        settings
            .edit(
                &json!({"v": 1, "type": "quick_startup"}),
                Some(Startup::Android { client_id: phone }),
            )
            .unwrap();
        let mut reopened = QuickActions::open(directory.path()).unwrap();
        assert!(matches!(
            reopened
                .remote(other, Request::Startup { launch_id })
                .unwrap(),
            Plan::Reply(_)
        ));
        assert!(matches!(
            reopened
                .remote(phone, Request::Startup { launch_id })
                .unwrap(),
            Plan::Open(..)
        ));
        assert!(matches!(
            reopened
                .remote(phone, Request::Startup { launch_id })
                .unwrap(),
            Plan::Reply(_)
        ));
    }
}

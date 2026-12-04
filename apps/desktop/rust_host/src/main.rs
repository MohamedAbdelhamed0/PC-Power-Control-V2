#![cfg_attr(all(windows, not(test)), windows_subsystem = "windows")]

mod barcode;
mod clipboard;
mod desktop;
mod files;
mod gamepad;
mod host;
mod protocol;
mod quick;
mod session;
mod storage;

use anyhow::{Context, Result};
use host::{Host, RunningHost, Shared};
use serde_json::{Value, json};
use std::{path::PathBuf, sync::Arc};
use storage::Storage;
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader, Stdout},
    sync::{Mutex, watch},
};

#[tokio::main]
async fn main() -> Result<()> {
    unsafe {
        use windows::Win32::UI::HiDpi::*;
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
    let mut output = tokio::io::stdout();
    let storage = host_directory().and_then(Storage::open);
    let storage = match storage {
        Ok(storage) => storage,
        Err(error) => {
            emit(&mut output, &local_error(&error)).await?;
            return Err(error);
        }
    };
    let (changes, mut status) = watch::channel(Value::Null);
    let host = Host::new(storage, changes)?;
    host.publish();
    let state = Arc::new(Mutex::new(host));
    let mut running = None;
    let mut input = BufReader::new(tokio::io::stdin()).lines();
    loop {
        tokio::select! {
            next = input.next_line() => {
                let Some(line) = next? else { break };
                let result = match serde_json::from_str(&line) {
                    Ok(command) => handle(command, &state, &mut running).await,
                    Err(error) => Err(error.into()),
                };
                match result {
                    Ok(false) => break,
                    Ok(true) => {}
                    Err(error) => emit(&mut output, &local_error(&error)).await?,
                }
            }
            _ = status.changed() => {
                let snapshot = status.borrow_and_update().clone();
                emit(&mut output, &snapshot).await?;
            }
        }
    }
    if let Some(host) = running {
        host.stop().await;
    }
    Ok(())
}

async fn handle(command: Value, state: &Shared, running: &mut Option<RunningHost>) -> Result<bool> {
    match protocol::kind(&command)? {
        "start" => {
            if running.as_ref().is_none_or(RunningHost::is_finished) {
                *running = Some(RunningHost::start(state.clone()).await?);
            }
        }
        "stop" => {
            if let Some(host) = running.take() {
                host.stop().await;
            }
        }
        "approve" | "deny" => {
            let id = protocol::identifier(&command, "requestId")?;
            state.lock().await.decide(id, command["type"] == "approve");
        }
        "revoke" => {
            let id = protocol::identifier(&command, "clientId")?;
            state.lock().await.revoke(id)?;
        }
        "end_control" => {
            let mut host = state.lock().await;
            host.end_desktop(None, "ended_by_host");
            host.publish();
        }
        "quick_add" | "quick_remove" | "quick_include" | "quick_startup" => {
            let mut host = state.lock().await;
            let startup = if command["type"] == "quick_startup" {
                let choice = serde_json::from_value(command["startup"].clone())
                    .context("Choose a routine trigger")?;
                if let quick::Startup::Android { client_id } = choice {
                    anyhow::ensure!(
                        host.storage.phones().contains_key(&client_id),
                        "Choose a paired phone"
                    );
                }
                Some(choice)
            } else {
                None
            };
            host.quick.edit(&command, startup)?;
            host.publish();
        }
        "quick_open" | "quick_run" | "quick_desktop_opened" => {
            quick::local(state, &command).await?
        }
        "clipboard_send" => clipboard::send_to_phone(state, &command).await?,
        "barcode_settings" => {
            let mut host = state.lock().await;
            host.barcode_settings(&command)?;
            host.publish();
        }
        "files_queue" | "files_cancel" | "files_settings" => {
            let mut host = state.lock().await;
            host.files_command(&command)?;
            host.publish();
        }
        "quit" => return Ok(false),
        _ => anyhow::bail!("Unknown Windows host command"),
    }
    Ok(true)
}

fn host_directory() -> Result<PathBuf> {
    if let Some(path) = std::env::var_os("PC_POWER_STATE_DIR") {
        return Ok(path.into());
    }
    let local = std::env::var_os("LOCALAPPDATA").context("LOCALAPPDATA is unavailable")?;
    Ok(PathBuf::from(local).join("PCPowerControl"))
}

fn local_error(error: &anyhow::Error) -> Value {
    json!({"v": protocol::VERSION, "type": "error", "message": error.to_string()})
}

async fn emit(output: &mut Stdout, value: &Value) -> Result<()> {
    output.write_all(value.to_string().as_bytes()).await?;
    output.write_all(b"\n").await?;
    output.flush().await?;
    Ok(())
}

use crate::{host::Shared, protocol};
use anyhow::{Context, Result, ensure};
use serde::Serialize;
use serde_json::{Value, json};
use std::{mem::size_of, ptr, time::Duration};
use uuid::Uuid;
use windows::{
    Win32::{
        Foundation::{GlobalFree, HANDLE, HGLOBAL},
        System::{
            DataExchange::{CloseClipboard, EmptyClipboard, OpenClipboard, SetClipboardData},
            Memory::{GMEM_MOVEABLE, GlobalAlloc, GlobalLock, GlobalUnlock},
        },
        UI::WindowsAndMessaging::{
            CreateWindowExW, DestroyWindow, HWND_MESSAGE, WINDOW_EX_STYLE, WINDOW_STYLE,
        },
    },
    core::{PCWSTR, w},
};

const MAX_TEXT: usize = 32 * 1024;
pub const MAX_FRAME: usize = MAX_TEXT * 2 + 256;
const UNICODE_TEXT: u32 = 13; // CF_UNICODETEXT

pub struct Offer {
    pub id: Uuid,
    pub text: String,
}

impl Offer {
    pub fn message(self) -> Value {
        json!({"v":protocol::VERSION, "type":"clipboard_offer", "id":self.id, "text":self.text})
    }
}

#[derive(Serialize)]
pub struct Delivery {
    #[serde(skip)]
    id: Uuid,
    #[serde(skip)]
    owner: Uuid,
    phone: String,
    status: &'static str,
}

pub fn valid_text(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= MAX_TEXT
        && !value
            .chars()
            .any(|c| c.is_control() && !matches!(c, '\r' | '\n' | '\t'))
}

pub async fn send_to_phone(state: &Shared, command: &Value) -> Result<()> {
    let client = protocol::identifier(command, "clientId")?;
    let text = protocol::string(command, "text")?;
    ensure!(
        valid_text(text),
        "Choose up to 32 KiB of plain text or a link"
    );
    let id = Uuid::new_v4();
    {
        let mut host = state.lock().await;
        let (&owner, phone) = host
            .clients
            .iter()
            .find(|(_, phone)| phone.client_id == client && !*phone.close.borrow())
            .context("Connect the phone before sending clipboard text")?;
        let sender = phone
            .clipboard
            .as_ref()
            .context("Update PC Power Control on this phone")?;
        sender
            .try_send(Offer {
                id,
                text: text.into(),
            })
            .map_err(|_| anyhow::anyhow!("The phone is busy. Try again."))?;
        host.clipboard = Some(Delivery {
            id,
            owner,
            phone: phone.name.clone(),
            status: "waiting",
        });
        host.publish();
    }
    let state = state.clone();
    tokio::spawn(async move {
        tokio::time::sleep(Duration::from_secs(10)).await;
        let mut host = state.lock().await;
        if let Some(delivery) = host
            .clipboard
            .as_mut()
            .filter(|entry| entry.id == id && entry.status == "waiting")
        {
            delivery.status = "unconfirmed";
            host.publish();
        }
    });
    Ok(())
}

pub async fn acknowledge(state: &Shared, owner: Uuid, input: &Value) {
    let Ok(id) = protocol::identifier(input, "id") else {
        return;
    };
    let status = match input["status"].as_str() {
        Some("copied") => "copied",
        Some("pending") => "pending",
        Some("failed") => "failed",
        Some("discarded") => "discarded",
        _ => return,
    };
    let mut host = state.lock().await;
    if let Some(delivery) = host
        .clipboard
        .as_mut()
        .filter(|entry| entry.id == id && entry.owner == owner)
    {
        delivery.status = status;
        host.publish();
    }
}

pub fn result(id: Uuid, status: &'static str) -> Value {
    json!({"v":protocol::VERSION, "type":"clipboard_result", "id":id, "status":status})
}

pub async fn copy_from_phone(state: &Shared, owner: Uuid, input: &Value) -> &'static str {
    let Some(text) = input["text"].as_str().filter(|text| valid_text(text)) else {
        return "invalid_text";
    };
    let host = state.lock().await;
    if !host.clients.get(&owner).is_some_and(|phone| {
        phone.clipboard.is_some()
            && !*phone.close.borrow()
            && host.storage.phones().contains_key(&phone.client_id)
    }) {
        return "unavailable";
    }
    match set_windows_text(text) {
        Ok(()) => "copied",
        Err(_) => "clipboard_busy",
    }
}

pub fn set_windows_text(text: &str) -> Result<()> {
    let codes: Vec<_> = text.encode_utf16().chain([0]).collect();
    let memory =
        ClipboardMemory(unsafe { GlobalAlloc(GMEM_MOVEABLE, codes.len() * size_of::<u16>())? });
    unsafe {
        let target = GlobalLock(memory.0).cast::<u16>();
        ensure!(!target.is_null(), "Could not allocate clipboard text");
        ptr::copy_nonoverlapping(codes.as_ptr(), target, codes.len());
        let _ = GlobalUnlock(memory.0);
    }

    // EmptyClipboard assigns ownership to the HWND passed to OpenClipboard.
    let window = unsafe {
        CreateWindowExW(
            WINDOW_EX_STYLE(0),
            w!("STATIC"),
            PCWSTR::null(),
            WINDOW_STYLE(0),
            0,
            0,
            0,
            0,
            Some(HWND_MESSAGE),
            None,
            None,
            None,
        )?
    };
    let result = (|| -> Result<()> {
        unsafe { OpenClipboard(Some(window))? };
        let write = unsafe {
            EmptyClipboard().and_then(|_| SetClipboardData(UNICODE_TEXT, Some(HANDLE(memory.0.0))))
        };
        if write.is_ok() {
            std::mem::forget(memory);
        }
        let _ = unsafe { CloseClipboard() };
        write?;
        Ok(())
    })();
    let _ = unsafe { DestroyWindow(window) };
    result
}

struct ClipboardMemory(HGLOBAL);

impl Drop for ClipboardMemory {
    fn drop(&mut self) {
        let _ = unsafe { GlobalFree(Some(self.0)) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shared_protocol_keeps_text_and_rejects_invalid_payloads() {
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../docs/fixtures/protocol-v1.json"))
                .unwrap();
        let push = &fixture["clipboardPush"];
        let id = protocol::identifier(push, "id").unwrap();
        let text = protocol::string(push, "text").unwrap().to_owned();
        assert!(valid_text(&text));
        assert_eq!(Offer { id, text }.message(), fixture["clipboardOffer"]);
        assert_eq!(result(id, "copied"), fixture["clipboardResult"]);
        assert!(valid_text(&"\"".repeat(MAX_TEXT)));
        assert!(!valid_text(&"🐈".repeat(MAX_TEXT / 4 + 1)));
        assert!(!valid_text("a\0b"));
    }
}

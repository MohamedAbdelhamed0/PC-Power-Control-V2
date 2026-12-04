use super::capture::Display;
use crate::{
    barcode::{Outcome, Suffix},
    quick::{MediaKey, PresentationKey},
};
use anyhow::{Result, ensure};
use serde::Deserialize;
use std::{mem::size_of, sync::mpsc, thread, time::Duration};
use windows::{
    Win32::{
        Foundation::{HANDLE, POINT, RECT},
        Graphics::Gdi::{HMONITOR, MONITOR_DEFAULTTONULL, MonitorFromWindow},
        System::{
            Com::{
                CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx,
                CoUninitialize,
            },
            StationsAndDesktops::{
                CloseDesktop, DESKTOP_CONTROL_FLAGS, DESKTOP_READOBJECTS,
                GetUserObjectInformationW, OpenInputDesktop, UOI_NAME,
            },
        },
        UI::{
            Accessibility::*,
            HiDpi::{DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2, SetThreadDpiAwarenessContext},
            Input::KeyboardAndMouse::*,
            WindowsAndMessaging::*,
        },
    },
    core::Interface,
};

#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Button {
    Left,
    Right,
    Middle,
    DoubleLeft,
}

#[derive(Debug, Deserialize)]
pub struct Input {
    pub generation: u32,
    pub x: Option<f64>,
    pub y: Option<f64>,
    #[serde(flatten)]
    pub action: Action,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "action", rename_all = "snake_case")]
pub enum Action {
    Move,
    Relative {
        dx: f64,
        dy: f64,
    },
    Click {
        button: Button,
        #[serde(rename = "clickId")]
        click_id: Option<u32>,
    },
    Down,
    Up,
    Scroll {
        steps: i32,
    },
    Text {
        text: String,
    },
    Key {
        key: String,
    },
    Release,
}

pub fn dpi_aware() {
    unsafe { SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
}

pub fn interactive() -> bool {
    let Ok(desktop) =
        (unsafe { OpenInputDesktop(DESKTOP_CONTROL_FLAGS(0), false, DESKTOP_READOBJECTS) })
    else {
        return false;
    };
    let mut name = [0_u16; 32];
    let read = unsafe {
        GetUserObjectInformationW(
            HANDLE(desktop.0),
            UOI_NAME,
            Some(name.as_mut_ptr().cast()),
            size_of::<[u16; 32]>() as u32,
            None,
        )
    };
    let _ = unsafe { CloseDesktop(desktop) };
    read.is_ok()
        && String::from_utf16_lossy(&name)
            .trim_end_matches('\0')
            .eq_ignore_ascii_case("default")
}

pub fn foreground_on(display: &Display) -> bool {
    let foreground = unsafe { GetForegroundWindow() };
    !foreground.is_invalid()
        && unsafe { MonitorFromWindow(foreground, MONITOR_DEFAULTTONULL) }
            == HMONITOR(display.monitor as *mut _)
}

pub fn focus_worker(
    results: mpsc::SyncSender<(u32, u32, bool)>,
) -> mpsc::SyncSender<(u32, u32, Display)> {
    let (request, queue) = mpsc::sync_channel::<(u32, u32, Display)>(1);
    let _ = thread::Builder::new()
        .name("desktop-focus".into())
        .spawn(move || {
            dpi_aware();
            if unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) }.is_err() {
                return;
            }
            let automation: windows::core::Result<IUIAutomation> =
                unsafe { CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER) };
            if let Ok(automation) = automation {
                if let Ok(settings) = automation.cast::<IUIAutomation2>() {
                    unsafe {
                        let _ = settings.SetConnectionTimeout(250);
                        let _ = settings.SetTransactionTimeout(250);
                    }
                }
                while let Ok((generation, click, display)) = queue.recv() {
                    thread::sleep(Duration::from_millis(75));
                    let editable = interactive()
                        && foreground_on(&display)
                        && focused_editable(&automation).unwrap_or(false);
                    if results.try_send((generation, click, editable)).is_err() {
                        // A stopped or congested session can discard stale keyboard hints.
                        continue;
                    }
                }
            }
            unsafe { CoUninitialize() };
        });
    request
}

fn focused_editable(automation: &IUIAutomation) -> windows::core::Result<bool> {
    unsafe {
        let focus = automation.GetFocusedElement()?;
        if !focus.CurrentIsEnabled()?.as_bool() || !focus.CurrentIsKeyboardFocusable()?.as_bool() {
            return Ok(false);
        }
        if focus.CurrentControlType()? == UIA_EditControlTypeId {
            return Ok(focus
                .GetCurrentPatternAs::<IUIAutomationValuePattern>(UIA_ValuePatternId)
                .and_then(|pattern| pattern.CurrentIsReadOnly())
                .is_ok_and(|readonly| !readonly.as_bool())
                || focus
                    .GetCurrentPatternAs::<IUIAutomationTextEditPattern>(UIA_TextEditPatternId)
                    .is_ok());
        }
        Ok(focus
            .GetCurrentPatternAs::<IUIAutomationTextEditPattern>(UIA_TextEditPatternId)
            .is_ok())
    }
}

#[derive(Default)]
pub struct InputState {
    left_held: bool,
}

impl InputState {
    pub fn apply(
        &mut self,
        input: Input,
        display: &Display,
        virtual_rect: RECT,
    ) -> Result<Option<u32>> {
        let mut events = Vec::new();
        match (input.x, input.y) {
            (Some(x), Some(y)) => {
                ensure!(
                    matches!(
                        &input.action,
                        Action::Move | Action::Click { .. } | Action::Down
                    ),
                    "invalid_message"
                );
                let (x, y) = point(display.rect, x, y)?;
                events.push(absolute(virtual_rect, x, y)?);
            }
            (None, None) => {}
            _ => anyhow::bail!("invalid_message"),
        }
        let mut click_id = None;
        let mut hold = self.left_held;
        match input.action {
            Action::Move => ensure!(!events.is_empty(), "invalid_message"),
            Action::Relative { dx, dy } => {
                ensure!(
                    dx.is_finite() && dy.is_finite() && dx.abs() <= 2048. && dy.abs() <= 2048.,
                    "invalid_message"
                );
                let mut cursor = POINT::default();
                unsafe { GetCursorPos(&mut cursor)? };
                let r = display.rect;
                let x = (cursor.x + dx.round() as i32).clamp(r.left, r.right - 1);
                let y = (cursor.y + dy.round() as i32).clamp(r.top, r.bottom - 1);
                events.push(absolute(virtual_rect, x, y)?);
            }
            Action::Click {
                button,
                click_id: id,
            } => {
                ensure!(!self.left_held, "input_busy");
                self.keep_cursor_on_display(display, virtual_rect, &mut events)?;
                let (down, up) = match button {
                    Button::Left | Button::DoubleLeft => (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP),
                    Button::Right => (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP),
                    Button::Middle => (MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP),
                };
                events.extend([mouse(down, 0, 0, 0), mouse(up, 0, 0, 0)]);
                if matches!(button, Button::DoubleLeft) {
                    events.extend([mouse(down, 0, 0, 0), mouse(up, 0, 0, 0)]);
                }
                if matches!(button, Button::Left) {
                    click_id = id;
                }
            }
            Action::Down => {
                if !self.left_held {
                    self.keep_cursor_on_display(display, virtual_rect, &mut events)?;
                    events.push(mouse(MOUSEEVENTF_LEFTDOWN, 0, 0, 0));
                    hold = true;
                }
            }
            Action::Up | Action::Release => {
                self.release();
                return Ok(None);
            }
            Action::Scroll { steps } => {
                ensure!((-12..=12).contains(&steps), "invalid_message");
                self.keep_cursor_on_display(display, virtual_rect, &mut events)?;
                events.push(mouse(MOUSEEVENTF_WHEEL, 0, 0, (steps * 120) as u32));
            }
            Action::Text { text } => {
                ensure!(foreground_on(display), "focus_display");
                ensure!(
                    text.len() <= 1024 && !text.chars().any(char::is_control),
                    "invalid_message"
                );
                append_text(&mut events, &text);
            }
            Action::Key { key } => {
                ensure!(foreground_on(display), "focus_display");
                let chord: &[VIRTUAL_KEY] = match key.as_str() {
                    "copy" => &[VK_CONTROL, VK_C],
                    "paste" => &[VK_CONTROL, VK_V],
                    "undo" => &[VK_CONTROL, VK_Z],
                    "selectAll" => &[VK_CONTROL, VK_A],
                    "switchApp" => &[VK_MENU, VK_TAB],
                    "showDesktop" => &[VK_LWIN, VK_D],
                    "taskManager" => &[VK_CONTROL, VK_SHIFT, VK_ESCAPE],
                    _ => &[],
                };
                if !chord.is_empty() {
                    append_chord(&mut events, chord);
                } else {
                    let (vk, flags) = match key.as_str() {
                        "home" => (VK_HOME, KEYEVENTF_EXTENDEDKEY),
                        "end" => (VK_END, KEYEVENTF_EXTENDEDKEY),
                        "pageUp" => (VK_PRIOR, KEYEVENTF_EXTENDEDKEY),
                        "pageDown" => (VK_NEXT, KEYEVENTF_EXTENDEDKEY),
                        "f2" => (VK_F2, KEYBD_EVENT_FLAGS(0)),
                        "f5" => (VK_F5, KEYBD_EVENT_FLAGS(0)),
                        "escape" => (VK_ESCAPE, KEYBD_EVENT_FLAGS(0)),
                        "tab" => (VK_TAB, KEYBD_EVENT_FLAGS(0)),
                        "enter" => (VK_RETURN, KEYBD_EVENT_FLAGS(0)),
                        "backspace" => (VK_BACK, KEYBD_EVENT_FLAGS(0)),
                        "delete" => (VK_DELETE, KEYEVENTF_EXTENDEDKEY),
                        "left" => (VK_LEFT, KEYEVENTF_EXTENDEDKEY),
                        "right" => (VK_RIGHT, KEYEVENTF_EXTENDEDKEY),
                        "up" => (VK_UP, KEYEVENTF_EXTENDEDKEY),
                        "down" => (VK_DOWN, KEYEVENTF_EXTENDEDKEY),
                        _ => anyhow::bail!("invalid_message"),
                    };
                    events.extend([
                        keyboard(vk, 0, flags),
                        keyboard(vk, 0, flags | KEYEVENTF_KEYUP),
                    ]);
                }
            }
        }
        if !events.is_empty() {
            let sent = send(&events);
            if sent != events.len() {
                self.release();
                // SendInput can accept a prefix of clicks or keystrokes.
                release_partial(&events[..sent]);
                anyhow::bail!("input_blocked");
            }
            self.left_held = hold;
        }
        Ok(click_id)
    }

    fn keep_cursor_on_display(
        &self,
        display: &Display,
        virtual_rect: RECT,
        events: &mut Vec<INPUT>,
    ) -> Result<()> {
        if !events.is_empty() {
            return Ok(());
        }
        let mut cursor = POINT::default();
        unsafe { GetCursorPos(&mut cursor)? };
        let r = display.rect;
        if !(r.left..r.right).contains(&cursor.x) || !(r.top..r.bottom).contains(&cursor.y) {
            events.push(absolute(
                virtual_rect,
                cursor.x.clamp(r.left, r.right - 1),
                cursor.y.clamp(r.top, r.bottom - 1),
            )?);
        }
        Ok(())
    }

    pub fn release(&mut self) {
        if self.left_held {
            send(&[mouse(MOUSEEVENTF_LEFTUP, 0, 0, 0)]);
            self.left_held = false;
        }
    }
}

impl Drop for InputState {
    fn drop(&mut self) {
        self.release();
    }
}

pub fn press_media(key: MediaKey) -> bool {
    if !interactive() {
        return false;
    }
    let key = match key {
        MediaKey::VolumeDown => VK_VOLUME_DOWN,
        MediaKey::VolumeUp => VK_VOLUME_UP,
        MediaKey::Mute => VK_VOLUME_MUTE,
        MediaKey::Previous => VK_MEDIA_PREV_TRACK,
        MediaKey::PlayPause => VK_MEDIA_PLAY_PAUSE,
        MediaKey::Next => VK_MEDIA_NEXT_TRACK,
    };
    tap_key(key, KEYEVENTF_EXTENDEDKEY)
}

pub fn press_presentation(key: PresentationKey) -> bool {
    let foreground = unsafe { GetForegroundWindow() };
    if foreground.is_invalid() || !interactive() || modifiers_pressed() {
        return false;
    }
    let (key, flags) = match key {
        PresentationKey::Previous => (VK_LEFT, KEYEVENTF_EXTENDEDKEY),
        PresentationKey::Next => (VK_RIGHT, KEYEVENTF_EXTENDEDKEY),
        PresentationKey::ToggleBlank => (VK_B, KEYBD_EVENT_FLAGS(0)),
    };
    foreground == unsafe { GetForegroundWindow() } && tap_key(key, flags)
}

fn tap_key(key: VIRTUAL_KEY, flags: KEYBD_EVENT_FLAGS) -> bool {
    let events = [
        keyboard(key, 0, flags),
        keyboard(key, 0, flags | KEYEVENTF_KEYUP),
    ];
    let sent = send(&events);
    if sent != events.len() {
        release_partial(&events[..sent]);
    }
    sent == events.len()
}

pub fn type_barcode(text: &str, suffix: Suffix) -> Outcome {
    let events = barcode_events(text, suffix);
    if !interactive() {
        return Outcome::NoFocus;
    }
    let foreground = unsafe { GetForegroundWindow() };
    let mut focused = GUITHREADINFO {
        cbSize: size_of::<GUITHREADINFO>() as u32,
        ..Default::default()
    };
    if foreground.is_invalid()
        || unsafe { GetGUIThreadInfo(0, &mut focused) }.is_err()
        || focused.hwndFocus.is_invalid()
        || foreground != focused.hwndActive
    {
        return Outcome::NoFocus;
    }
    if modifiers_pressed() {
        return Outcome::InputBlocked;
    }
    if foreground != unsafe { GetForegroundWindow() } {
        return Outcome::NoFocus;
    }
    let sent = send(&events);
    if sent == events.len() {
        Outcome::Typed
    } else if sent == 0 {
        Outcome::InputBlocked
    } else {
        release_partial(&events[..sent]);
        Outcome::InputPartial
    }
}

fn modifiers_pressed() -> bool {
    [VK_CONTROL, VK_SHIFT, VK_MENU, VK_LWIN, VK_RWIN]
        .into_iter()
        .any(|key| unsafe { GetAsyncKeyState(i32::from(key.0)) } < 0)
}

fn barcode_events(text: &str, suffix: Suffix) -> Vec<INPUT> {
    let mut events = Vec::with_capacity((text.len() + 1) * 2);
    append_text(&mut events, text);
    let suffix = match suffix {
        Suffix::None => return events,
        Suffix::Enter => VK_RETURN,
        Suffix::Tab => VK_TAB,
    };
    events.extend([
        keyboard(suffix, 0, KEYBD_EVENT_FLAGS(0)),
        keyboard(suffix, 0, KEYEVENTF_KEYUP),
    ]);
    events
}

fn append_text(events: &mut Vec<INPUT>, text: &str) {
    for code in text.encode_utf16() {
        events.extend([
            keyboard(VIRTUAL_KEY(0), code, KEYEVENTF_UNICODE),
            keyboard(VIRTUAL_KEY(0), code, KEYEVENTF_UNICODE | KEYEVENTF_KEYUP),
        ]);
    }
}

fn append_chord(events: &mut Vec<INPUT>, chord: &[VIRTUAL_KEY]) {
    let flags = |key| {
        if key == VK_LWIN {
            KEYEVENTF_EXTENDEDKEY
        } else {
            KEYBD_EVENT_FLAGS(0)
        }
    };
    events.extend(chord.iter().map(|&key| keyboard(key, 0, flags(key))));
    events.extend(
        chord
            .iter()
            .rev()
            .map(|&key| keyboard(key, 0, flags(key) | KEYEVENTF_KEYUP)),
    );
}

fn release_partial(events: &[INPUT]) {
    let Some(last) = events.last() else { return };
    unsafe {
        if last.r#type == INPUT_MOUSE {
            let flags = last.Anonymous.mi.dwFlags;
            if flags == MOUSEEVENTF_LEFTDOWN {
                send(&[mouse(MOUSEEVENTF_LEFTUP, 0, 0, 0)]);
            }
            if flags == MOUSEEVENTF_RIGHTDOWN {
                send(&[mouse(MOUSEEVENTF_RIGHTUP, 0, 0, 0)]);
            }
            if flags == MOUSEEVENTF_MIDDLEDOWN {
                send(&[mouse(MOUSEEVENTF_MIDDLEUP, 0, 0, 0)]);
            }
        } else if last.r#type == INPUT_KEYBOARD {
            let mut held = Vec::new();
            for event in events.iter().filter(|item| item.r#type == INPUT_KEYBOARD) {
                let key = event.Anonymous.ki;
                if key.dwFlags.contains(KEYEVENTF_KEYUP) {
                    if let Some(index) = held.iter().rposition(|item: &KEYBDINPUT| {
                        item.wVk == key.wVk && item.wScan == key.wScan
                    }) {
                        held.remove(index);
                    }
                } else {
                    held.push(key);
                }
            }
            let releases: Vec<_> = held
                .into_iter()
                .rev()
                .map(|key| keyboard(key.wVk, key.wScan, key.dwFlags | KEYEVENTF_KEYUP))
                .collect();
            if !releases.is_empty() {
                send(&releases);
            }
        }
    }
}

fn point(rect: RECT, x: f64, y: f64) -> Result<(i32, i32)> {
    ensure!(
        (0.0..=1.0).contains(&x) && (0.0..=1.0).contains(&y),
        "invalid_message"
    );
    Ok((
        rect.left + (x * f64::from(rect.right - rect.left - 1)).round() as i32,
        rect.top + (y * f64::from(rect.bottom - rect.top - 1)).round() as i32,
    ))
}

fn absolute(rect: RECT, x: i32, y: i32) -> Result<INPUT> {
    ensure!(
        (rect.left..rect.right).contains(&x) && (rect.top..rect.bottom).contains(&y),
        "invalid_message"
    );
    // Target the center of the physical pixel in the virtual desktop.
    let normalized = |px: i32, start: i32, end: i32| -> i32 {
        ((i64::from(px - start) * 65536 + 32768) / i64::from(end - start)).min(65535) as i32
    };
    Ok(mouse(
        MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK,
        normalized(x, rect.left, rect.right),
        normalized(y, rect.top, rect.bottom),
        0,
    ))
}

fn mouse(flags: MOUSE_EVENT_FLAGS, dx: i32, dy: i32, data: u32) -> INPUT {
    INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 {
            mi: MOUSEINPUT {
                dx,
                dy,
                mouseData: data,
                dwFlags: flags,
                ..Default::default()
            },
        },
    }
}

fn keyboard(w_vk: VIRTUAL_KEY, scan: u16, flags: KEYBD_EVENT_FLAGS) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: w_vk,
                wScan: scan,
                dwFlags: flags,
                ..Default::default()
            },
        },
    }
}

fn send(events: &[INPUT]) -> usize {
    unsafe { SendInput(events, size_of::<INPUT>() as i32) as usize }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_left_monitor_edges_and_virtual_pixel_center() {
        let display = RECT {
            left: -1920,
            top: -200,
            right: 0,
            bottom: 880,
        };
        let desktop = RECT {
            left: -1920,
            top: -200,
            right: 1920,
            bottom: 1080,
        };
        assert_eq!(point(display, 0., 0.).unwrap(), (-1920, -200));
        assert_eq!(point(display, 1., 1.).unwrap(), (-1, 879));
        assert!(point(display, -0.1, 0.).is_err());
        let position = absolute(desktop, -1, 879).unwrap();
        assert!(unsafe { position.Anonymous.mi.dx } < 32768);
    }
}

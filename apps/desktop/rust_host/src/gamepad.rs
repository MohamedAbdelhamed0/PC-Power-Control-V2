use crate::desktop::input_desktop_active;
use serde::Deserialize;
use std::{
    mem::size_of,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
    thread,
    time::Duration,
};
use tokio::{sync::oneshot, time::timeout};
use uuid::Uuid;
use vigem_client::{Client, TargetId, XButtons, XGamepad, Xbox360Wired};
use windows::Win32::UI::Input::KeyboardAndMouse::*;

#[derive(Clone, Copy, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Mode {
    Keyboard,
    Xbox,
}

#[derive(Clone, Copy, Default, Debug, Deserialize, PartialEq, Eq)]
pub struct State {
    buttons: u16,
    lx: i16,
    ly: i16,
    rx: i16,
    ry: i16,
    lt: u8,
    rt: u8,
}

const ALLOWED: u16 = 0xf3ff;
const IDLE: Duration = Duration::from_millis(800);

impl State {
    pub fn validate(self) -> Option<Self> {
        (self.buttons & !ALLOWED == 0).then_some(self)
    }

    fn wants(self, button: u16) -> bool {
        self.buttons & button != 0
    }

    fn keys(self) -> Vec<VIRTUAL_KEY> {
        const DEAD_ZONE: i16 = 12_000;
        [
            (self.wants(XButtons::UP), VK_UP),
            (self.wants(XButtons::DOWN), VK_DOWN),
            (self.wants(XButtons::LEFT), VK_LEFT),
            (self.wants(XButtons::RIGHT), VK_RIGHT),
            (self.wants(XButtons::START), VK_ESCAPE),
            (self.wants(XButtons::BACK), VK_TAB),
            (self.wants(XButtons::LTHUMB), VK_LSHIFT),
            (self.wants(XButtons::RTHUMB), VK_V),
            (self.wants(XButtons::LB), VK_Q),
            (self.wants(XButtons::RB), VK_G),
            (self.wants(XButtons::A), VK_SPACE),
            (self.wants(XButtons::B), VK_F),
            (self.wants(XButtons::X), VK_R),
            (self.wants(XButtons::Y), VK_E),
            (self.lx > DEAD_ZONE, VK_D),
            (self.lx < -DEAD_ZONE, VK_A),
            (self.ly > DEAD_ZONE, VK_W),
            (self.ly < -DEAD_ZONE, VK_S),
            (self.rx > DEAD_ZONE, VK_L),
            (self.rx < -DEAD_ZONE, VK_J),
            (self.ry > DEAD_ZONE, VK_I),
            (self.ry < -DEAD_ZONE, VK_K),
            (self.lt > 100, VK_Z),
            (self.rt > 100, VK_C),
        ]
        .into_iter()
        .filter_map(|(pressed, key)| pressed.then_some(key))
        .collect()
    }

    fn report(self) -> XGamepad {
        XGamepad {
            buttons: XButtons(self.buttons),
            left_trigger: self.lt,
            right_trigger: self.rt,
            thumb_lx: self.lx,
            thumb_ly: self.ly,
            thumb_rx: self.rx,
            thumb_ry: self.ry,
        }
    }
}

#[derive(Default)]
pub struct Slots(Mutex<Vec<(Uuid, Mode)>>);

impl Slots {
    fn claim(self: &Arc<Self>, phone: Uuid, mode: Mode) -> Result<Lease, &'static str> {
        let mut active = self.0.lock().unwrap();
        if active.iter().any(|&(id, _)| id == phone) {
            return Err("gamepad_busy");
        }
        match mode {
            Mode::Keyboard if !active.is_empty() => return Err("gamepad_keyboard_busy"),
            Mode::Xbox if active.iter().any(|&(_, mode)| mode == Mode::Keyboard) => {
                return Err("gamepad_keyboard_busy");
            }
            Mode::Xbox if active.len() >= 2 => return Err("gamepad_full"),
            _ => {}
        }
        active.push((phone, mode));
        Ok(Lease {
            slots: self.clone(),
            phone,
        })
    }
}

struct Lease {
    slots: Arc<Slots>,
    phone: Uuid,
}

impl Drop for Lease {
    fn drop(&mut self) {
        self.slots
            .0
            .lock()
            .unwrap()
            .retain(|&(phone, _)| phone != self.phone);
    }
}

pub struct Gamepad {
    pub id: Uuid,
    pub player: Option<u32>,
    alive: Arc<AtomicBool>,
    updates: mpsc::SyncSender<State>,
}

impl Gamepad {
    pub async fn start(
        id: Uuid,
        phone: Uuid,
        mode: Mode,
        slots: Arc<Slots>,
    ) -> Result<Self, &'static str> {
        let lease = slots.claim(phone, mode)?;
        let (updates, incoming) = mpsc::sync_channel(24);
        let (ready, opened) = oneshot::channel();
        let alive = Arc::new(AtomicBool::new(true));
        let worker_alive = alive.clone();
        thread::Builder::new()
            .name("gamepad-input".into())
            .spawn(move || {
                let _lease = lease;
                let backend = Backend::open(mode);
                match backend {
                    Ok(mut backend) => {
                        if ready.send(Ok(backend.player())).is_ok() {
                            run(backend, incoming, &worker_alive);
                        }
                    }
                    Err(error) => {
                        let _ = ready.send(Err(error));
                    }
                }
            })
            .map_err(|_| "gamepad_unavailable")?;
        let player = timeout(Duration::from_secs(5), opened)
            .await
            .map_err(|_| "gamepad_unavailable")?
            .map_err(|_| "gamepad_unavailable")??;
        Ok(Self {
            id,
            player,
            alive,
            updates,
        })
    }

    pub fn update(&self, state: State) -> Result<(), &'static str> {
        self.updates.try_send(state).map_err(|_| "gamepad_lost")
    }
}

impl Drop for Gamepad {
    fn drop(&mut self) {
        self.alive.store(false, Ordering::Release);
    }
}

fn run(mut backend: Backend, incoming: mpsc::Receiver<State>, alive: &AtomicBool) {
    let mut previous = State::default();
    while let Ok(current) = incoming.recv_timeout(IDLE) {
        if !alive.load(Ordering::Acquire) || !input_desktop_active() {
            break;
        }
        if previous != current {
            if !backend.apply(current) {
                break;
            }
            previous = current;
        }
    }
}

enum Backend {
    Keyboard(Keyboard),
    Xbox(Xbox360Wired<Client>),
}

impl Backend {
    fn open(mode: Mode) -> Result<Self, &'static str> {
        if !input_desktop_active() {
            return Err("gamepad_locked");
        }
        match mode {
            Mode::Keyboard => Ok(Self::Keyboard(Keyboard::default())),
            Mode::Xbox => {
                let client = Client::connect().map_err(|_| "gamepad_driver_missing")?;
                let mut target = Xbox360Wired::new(client, TargetId::XBOX360_WIRED);
                target.plugin().map_err(|_| "gamepad_unavailable")?;
                target.wait_ready().map_err(|_| "gamepad_unavailable")?;
                Ok(Self::Xbox(target))
            }
        }
    }

    fn player(&mut self) -> Option<u32> {
        match self {
            Self::Keyboard(_) => None,
            Self::Xbox(target) => target
                .get_user_index()
                .ok()
                .filter(|slot| *slot < 4)
                .map(|slot| slot + 1),
        }
    }

    fn apply(&mut self, state: State) -> bool {
        match self {
            Self::Keyboard(keyboard) => keyboard.apply(state.keys()),
            Self::Xbox(target) => target.update(&state.report()).is_ok(),
        }
    }
}

#[derive(Default)]
struct Keyboard {
    held: Vec<VIRTUAL_KEY>,
}

impl Keyboard {
    fn apply(&mut self, desired: Vec<VIRTUAL_KEY>) -> bool {
        let mut released = true;
        self.held.retain(|&key| {
            if desired.contains(&key) {
                return true;
            }
            let still_held = !send_key(key, true);
            released &= !still_held;
            still_held
        });
        if !released {
            return false;
        }
        for key in desired {
            if !self.held.contains(&key) {
                if !send_key(key, false) {
                    return false;
                }
                self.held.push(key);
            }
        }
        true
    }
}

impl Drop for Keyboard {
    fn drop(&mut self) {
        for &key in &self.held {
            send_key(key, true);
        }
    }
}

fn send_key(key: VIRTUAL_KEY, released: bool) -> bool {
    let scan = unsafe { MapVirtualKeyW(u32::from(key.0), MAPVK_VK_TO_VSC_EX) };
    let mut flags = if scan == 0 {
        KEYBD_EVENT_FLAGS(0)
    } else {
        KEYEVENTF_SCANCODE
    };
    if released {
        flags |= KEYEVENTF_KEYUP;
    }
    if scan & 0xff00 == 0xe000 {
        flags |= KEYEVENTF_EXTENDEDKEY;
    }
    let event = INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: if scan == 0 { key } else { VIRTUAL_KEY(0) },
                wScan: (scan & 0xff) as u16,
                dwFlags: flags,
                ..Default::default()
            },
        },
    };
    unsafe { SendInput(&[event], size_of::<INPUT>() as i32) == 1 }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn two_xbox_leases_are_independent_and_keyboard_is_exclusive() {
        let slots = Arc::new(Slots::default());
        let (first, second, third) = (Uuid::new_v4(), Uuid::new_v4(), Uuid::new_v4());
        let one = slots.claim(first, Mode::Xbox).unwrap();
        assert!(matches!(
            slots.claim(first, Mode::Xbox),
            Err("gamepad_busy")
        ));
        let two = slots.claim(second, Mode::Xbox).unwrap();
        assert!(matches!(
            slots.claim(third, Mode::Xbox),
            Err("gamepad_full")
        ));
        assert!(matches!(
            slots.claim(third, Mode::Keyboard),
            Err("gamepad_keyboard_busy")
        ));
        drop(one);
        assert!(matches!(
            slots.claim(second, Mode::Xbox),
            Err("gamepad_busy")
        ));
        drop(slots.claim(third, Mode::Xbox).unwrap());
        drop(two);
        let keys = slots.claim(first, Mode::Keyboard).unwrap();
        assert!(matches!(
            slots.claim(second, Mode::Xbox),
            Err("gamepad_keyboard_busy")
        ));
        drop(keys);
        assert!(slots.claim(second, Mode::Xbox).is_ok());
    }

    #[test]
    fn shared_controller_packet_matches_android() {
        let fixture: serde_json::Value =
            serde_json::from_str(include_str!("../../../../docs/fixtures/protocol-v1.json"))
                .unwrap();
        let packet = &fixture["gamepadState"];
        let state: State = serde_json::from_value(packet["state"].clone()).unwrap();
        assert_eq!(crate::protocol::kind(packet).unwrap(), "gamepad_state");
        assert_eq!(state.validate(), Some(state));
        assert_eq!(state.report().buttons.raw, XButtons::A | XButtons::UP);
        assert_eq!((state.lx, state.ly, state.rt), (-32767, 32767, 255));
    }

    #[test]
    fn controller_reports_validate_buttons_and_map_keys() {
        let state = State {
            buttons: XButtons::A | XButtons::UP,
            lx: -20_000,
            ly: 32_000,
            rt: 255,
            ..State::default()
        };
        assert_eq!(state.validate(), Some(state));
        let keys = state.keys();
        for key in [VK_SPACE, VK_UP, VK_A, VK_W, VK_C] {
            assert!(keys.contains(&key));
        }
        assert!(!keys.contains(&VK_S));
        assert_eq!(state.report().thumb_lx, -20_000);
        assert!(
            State {
                buttons: 0x400,
                ..state
            }
            .validate()
            .is_none()
        );
        assert!(State::default().keys().is_empty());
    }
}

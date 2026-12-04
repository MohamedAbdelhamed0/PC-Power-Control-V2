pub(crate) mod audio;
mod capture;
mod input;

pub use input::{
    interactive as input_desktop_active, press_media, press_presentation, type_barcode,
};

use anyhow::{Result, ensure};
use rand::random;
use serde_json::{Value, json};
use std::{
    sync::{
        Arc, Mutex,
        mpsc::{self, RecvTimeoutError},
    },
    thread,
    time::{Duration, Instant},
};
use tokio::sync::{broadcast, watch};
use uuid::Uuid;

use crate::protocol;
use capture::{Capture, Display, displays};
use input::{Input, InputState};

pub const MAX_JPEG: usize = 1024 * 1024;

#[derive(Clone, Copy, Default, PartialEq, serde::Deserialize, serde::Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Quality {
    Fast,
    #[default]
    Balanced,
    Sharp,
}

impl Quality {
    fn settings(self) -> (u32, u32, u8) {
        match self {
            Self::Fast => (540, 20, 68),
            Self::Balanced => (720, 15, 76),
            Self::Sharp => (1080, 12, 88),
        }
    }
}
const PROBE_INTERVAL: Duration = Duration::from_millis(400);
const ATTACH_TIMEOUT: Duration = Duration::from_secs(10);

pub struct Frame {
    pub sequence: u32,
    pub bytes: Vec<u8>,
}

enum Command {
    Select(String),
    Quality(Quality),
    Input(Input),
}

struct Gate {
    attached: bool,
    stopped: bool,
}

pub struct Remote {
    pub owner: Uuid,
    pub video: bool,
    pub phone_name: String,
    pub ticket: String,
    pub audio: audio::AudioAccess,
    state: watch::Receiver<Value>,
    frames: watch::Receiver<Option<Arc<Frame>>>,
    notices: broadcast::Sender<Value>,
    close: watch::Sender<Option<&'static str>>,
    gate: Arc<Mutex<Gate>>,
    commands: mpsc::SyncSender<Command>,
    opened: Instant,
}

impl Remote {
    pub fn start(owner: Uuid, phone_name: String, video: bool) -> Result<Self> {
        ensure!(input::interactive(), "desktop_unavailable");
        input::dpi_aware();
        let monitors = displays();
        let selected = monitors.first().cloned();
        ensure!(selected.is_some(), "display_unavailable");

        let (actions, commands) = mpsc::sync_channel(128);
        let (state, updates) = watch::channel(desktop_state(
            &monitors,
            selected.as_ref(),
            1,
            None,
            video.then_some(Quality::default()),
        ));
        let (frame, frames) = watch::channel(None);
        let (close, _) = watch::channel(None);
        let (notices, _) = broadcast::channel(16);
        let gate = Arc::new(Mutex::new(Gate {
            attached: !video,
            stopped: false,
        }));
        let opened = Instant::now();

        let worker_close = close.clone();
        let worker_notices = notices.clone();
        let worker_gate = gate.clone();
        thread::Builder::new()
            .name(
                if video {
                    "desktop-capture"
                } else {
                    "desktop-trackpad"
                }
                .into(),
            )
            .spawn(move || {
                Worker {
                    commands,
                    video,
                    state,
                    frame,
                    close: worker_close,
                    notices: worker_notices,
                    gate: worker_gate,
                    opened,
                    monitors,
                    selected,
                    generation: 1,
                    quality: Quality::default(),
                    sequence: 0,
                    capture: None,
                    ready: !video,
                    issue: None,
                    input: InputState::default(),
                }
                .run()
            })?;
        Ok(Self {
            owner,
            video,
            phone_name,
            ticket: hex::encode(random::<[u8; 32]>()),
            audio: audio::AudioAccess::new(),
            state: updates,
            frames,
            notices,
            close,
            gate,
            commands: actions,
            opened,
        })
    }

    pub fn select(&self, id: &str) -> Result<()> {
        ensure!(id.len() <= 80, "invalid_message");
        self.commands
            .try_send(Command::Select(id.into()))
            .map_err(|_| anyhow::anyhow!("desktop_busy"))
    }

    pub fn set_quality(&self, quality: Quality) -> Result<()> {
        ensure!(self.video, "invalid_message");
        self.commands
            .try_send(Command::Quality(quality))
            .map_err(|_| anyhow::anyhow!("desktop_busy"))
    }

    pub fn input(&self, value: Value) -> Result<()> {
        let input = serde_json::from_value::<Input>(value)
            .map_err(|_| anyhow::anyhow!("invalid_message"))?;
        // Motion may be dropped when input arrives faster than the worker can consume it.
        if matches!(
            input.action,
            input::Action::Move | input::Action::Relative { .. }
        ) {
            let _ = self.commands.try_send(Command::Input(input));
            return Ok(());
        }
        if self.commands.try_send(Command::Input(input)).is_err() {
            self.stop("desktop_busy");
            anyhow::bail!("desktop_busy");
        }
        Ok(())
    }

    pub fn claim(&self, ticket: &str) -> bool {
        use subtle::ConstantTimeEq;
        let mut gate = self.gate.lock().unwrap();
        if !self.video
            || gate.attached
            || gate.stopped
            || self.opened.elapsed() >= ATTACH_TIMEOUT
            || !bool::from(self.ticket.as_bytes().ct_eq(ticket.as_bytes()))
        {
            return false;
        }
        gate.attached = true;
        true
    }

    pub fn stop(&self, reason: &'static str) {
        stop(&self.gate, &self.close, reason);
    }

    pub fn stopped(&self) -> bool {
        self.close.borrow().is_some()
    }

    pub fn closing(&self) -> watch::Receiver<Option<&'static str>> {
        self.close.subscribe()
    }

    pub fn updates(&self) -> watch::Receiver<Value> {
        self.state.clone()
    }

    pub fn frames(&self) -> watch::Receiver<Option<Arc<Frame>>> {
        self.frames.clone()
    }

    pub fn notices(&self) -> broadcast::Receiver<Value> {
        self.notices.subscribe()
    }

    pub fn status(&self) -> Value {
        let state = self.state.borrow();
        let selected = &state["selected"];
        let label = state["displays"]
            .as_array()
            .and_then(|monitors| monitors.iter().find(|monitor| &monitor["id"] == selected))
            .and_then(|monitor| monitor["label"].as_str());
        json!({ "phoneName": self.phone_name, "display": label, "trackpad": !self.video })
    }
}

impl Drop for Remote {
    fn drop(&mut self) {
        self.stop("ended");
    }
}

fn stop(gate: &Mutex<Gate>, close: &watch::Sender<Option<&'static str>>, reason: &'static str) {
    let mut gate = gate.lock().unwrap();
    if !gate.stopped {
        gate.stopped = true;
        close.send_replace(Some(reason));
    }
}

struct Worker {
    video: bool,
    commands: mpsc::Receiver<Command>,
    state: watch::Sender<Value>,
    frame: watch::Sender<Option<Arc<Frame>>>,
    close: watch::Sender<Option<&'static str>>,
    notices: broadcast::Sender<Value>,
    gate: Arc<Mutex<Gate>>,
    opened: Instant,
    monitors: Vec<Display>,
    selected: Option<Display>,
    generation: u32,
    sequence: u32,
    quality: Quality,
    capture: Option<Capture>,
    ready: bool,
    issue: Option<&'static str>,
    input: InputState,
}

impl Worker {
    fn run(mut self) {
        input::dpi_aware();
        let (focus_results, results) = mpsc::sync_channel(4);
        let focus = input::focus_worker(focus_results);
        let mut next_probe = Instant::now();
        let mut next_frame = Instant::now();
        let mut last_focus = None;

        loop {
            let now = Instant::now();
            let attached = {
                let gate = self.gate.lock().unwrap();
                if gate.stopped {
                    break;
                }
                gate.attached
            };
            if now >= next_probe {
                next_probe = now + PROBE_INTERVAL;
                if !input::interactive() {
                    stop(&self.gate, &self.close, "desktop_unavailable");
                    break;
                }
                if !attached && now.duration_since(self.opened) >= ATTACH_TIMEOUT {
                    stop(&self.gate, &self.close, "stream_timeout");
                    break;
                }
                self.refresh_displays();
            }
            if self.video && attached && self.selected.is_some() && now >= next_frame {
                next_frame = now
                    + if self.issue.is_some() {
                        PROBE_INTERVAL
                    } else {
                        Duration::from_micros(1_000_000 / u64::from(self.quality.settings().1))
                    };
                // Check the input desktop before each capture, including a GDI fallback.
                if !input::interactive() {
                    stop(&self.gate, &self.close, "desktop_unavailable");
                    break;
                }
                self.capture_frame();
            }
            while let Ok((generation, id, editable)) = results.try_recv() {
                if generation == self.generation && Some(id) == last_focus {
                    let _ = self.notices.send(json!({
                        "v": protocol::VERSION, "type": "desktop_focus",
                        "generation": generation, "clickId": id, "editable": editable,
                    }));
                }
            }

            match self.commands.recv_timeout(Duration::from_millis(12)) {
                Ok(Command::Select(id)) => {
                    if let Some(display) = self
                        .monitors
                        .iter()
                        .find(|monitor| monitor.id == id)
                        .cloned()
                    {
                        self.reset(Some(display), None);
                        next_frame = Instant::now();
                    } else {
                        self.notice("display_unavailable");
                    }
                }
                Ok(Command::Quality(quality)) => {
                    if self.quality != quality {
                        self.quality = quality;
                        self.reset(self.selected.clone(), self.issue);
                        next_frame = Instant::now();
                    }
                }
                Ok(Command::Input(value)) => {
                    if value.generation != self.generation || !attached || !self.ready {
                        continue;
                    }
                    let Some(display) = &self.selected else {
                        continue;
                    };
                    let Some(bounds) = bounds(&self.monitors) else {
                        continue;
                    };
                    let gate = self.gate.lock().unwrap();
                    if gate.stopped {
                        break;
                    }
                    if !input::interactive() {
                        drop(gate);
                        stop(&self.gate, &self.close, "desktop_unavailable");
                        break;
                    }
                    match self.input.apply(value, display, bounds) {
                        Ok(Some(id)) => {
                            last_focus = Some(id);
                            let _ = focus.try_send((self.generation, id, display.clone()));
                        }
                        Ok(None) => {}
                        Err(error) => self.notice(match error.to_string().as_str() {
                            "focus_display" => "focus_display",
                            "invalid_message" => "invalid_message",
                            _ => "input_blocked",
                        }),
                    }
                }
                Err(RecvTimeoutError::Disconnected) => break,
                Err(RecvTimeoutError::Timeout) => {}
            }
        }

        self.input.release();
        self.frame.send_replace(None);
        stop(&self.gate, &self.close, "ended");
    }

    fn refresh_displays(&mut self) {
        let monitors = displays();
        if self.monitors == monitors {
            return;
        }
        let selected = self.selected.as_ref().and_then(|current| {
            monitors
                .iter()
                .find(|display| display.id == current.id)
                .cloned()
        });
        self.monitors = monitors;
        if selected != self.selected {
            let issue = selected.is_none().then_some("display_unavailable");
            self.reset(selected, issue);
        } else {
            self.publish();
        }
    }

    fn reset(&mut self, new_display: Option<Display>, issue: Option<&'static str>) {
        self.input.release();
        self.ready = !self.video && new_display.is_some();
        self.selected = new_display;
        self.generation = self.generation.wrapping_add(1);
        self.capture = None;
        self.frame.send_replace(None);
        self.issue = issue;
        self.publish();
    }

    fn capture_frame(&mut self) {
        let attempt = (|| -> Result<Option<Vec<u8>>> {
            if self.capture.is_none() {
                self.capture = Some(Capture::open(
                    self.selected.as_ref().unwrap().clone(),
                    self.quality,
                )?);
            }
            self.capture.as_mut().unwrap().jpeg(MAX_JPEG)
        })();
        match attempt {
            Ok(Some(jpeg)) => {
                self.ready = true;
                if self.issue.take().is_some() {
                    self.publish();
                }
                self.sequence = self.sequence.wrapping_add(1);
                let mut bytes = Vec::with_capacity(8 + jpeg.len());
                bytes.extend(self.generation.to_be_bytes());
                bytes.extend(self.sequence.to_be_bytes());
                bytes.extend(jpeg);
                self.frame.send_replace(Some(Arc::new(Frame {
                    sequence: self.sequence,
                    bytes,
                })));
            }
            Ok(None) => {}
            Err(_) if self.issue.is_none() => {
                self.reset(self.selected.clone(), Some("capture_unavailable"))
            }
            Err(_) => self.capture = None,
        }
    }

    fn publish(&self) {
        self.state.send_replace(desktop_state(
            &self.monitors,
            self.selected.as_ref(),
            self.generation,
            self.issue,
            self.video.then_some(self.quality),
        ));
    }

    fn notice(&self, code: &'static str) {
        let _ = self.notices.send(json!({
            "v": protocol::VERSION, "type": "desktop_notice", "code": code,
        }));
    }
}

fn desktop_state(
    monitors: &[Display],
    selected: Option<&Display>,
    generation: u32,
    issue: Option<&str>,
    quality: Option<Quality>,
) -> Value {
    json!({
        "v": protocol::VERSION, "type": "desktop_state", "tools": true, "trackpadOnly": quality.is_none(),
        "displays": monitors.iter().map(Display::descriptor).collect::<Vec<_>>(),
        "selected": selected.map(|display| &display.id),
        "generation": generation,
        "issue": issue,
        "quality": quality,
    })
}

fn bounds(monitors: &[Display]) -> Option<windows::Win32::Foundation::RECT> {
    monitors
        .iter()
        .map(|monitor| monitor.rect)
        .reduce(|a, b| windows::Win32::Foundation::RECT {
            left: a.left.min(b.left),
            top: a.top.min(b.top),
            right: a.right.max(b.right),
            bottom: a.bottom.max(b.bottom),
        })
}

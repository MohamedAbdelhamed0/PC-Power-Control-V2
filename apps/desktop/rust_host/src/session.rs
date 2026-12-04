use crate::{
    barcode::{self, RecentScans},
    clipboard,
    desktop::{MAX_JPEG, Remote, audio::PlaybackCapture},
    gamepad::{self, Gamepad},
    host::{Approval, ClientSession, Shared},
    protocol::{self, MAX_MESSAGE, Transcript, identifier, kind, message, string},
    quick,
    storage::Phone,
};
use anyhow::{Context, Result, bail, ensure};
use base64::{Engine, engine::general_purpose::STANDARD};
use futures_util::{SinkExt, StreamExt};
use serde_json::{Value, json};
use std::{collections::VecDeque, future::pending, sync::Arc, time::Duration};
use subtle::ConstantTimeEq;
use tokio::{
    net::TcpStream,
    sync::{broadcast, mpsc, oneshot, watch},
    task::JoinSet,
    time::{Instant, sleep_until, timeout, timeout_at},
};
use tokio_rustls::{TlsAcceptor, server::TlsStream};
use tokio_tungstenite::{
    WebSocketStream, accept_hdr_async_with_config,
    tungstenite::{
        Message,
        handshake::server::{ErrorResponse, Request, Response},
        protocol::WebSocketConfig,
    },
};
use uuid::Uuid;

pub(crate) type Socket = WebSocketStream<TlsStream<TcpStream>>;
const HANDSHAKE: Duration = Duration::from_secs(6);
const PAIRING: Duration = Duration::from_secs(60);
const IDLE: Duration = Duration::from_secs(35);

pub async fn serve(socket: TcpStream, tls: TlsAcceptor, fingerprint: &str, state: Shared) {
    let _ = socket.set_nodelay(true);
    let mut route_name = String::new();
    let handshake = async {
        let tls = tls.accept(socket).await?;
        let route = |request: &Request, response: Response| -> Result<Response, ErrorResponse> {
            let path = request.uri().path();
            if matches!(
                path,
                "/session" | "/desktop-stream" | "/desktop-audio" | "/files"
            ) && request.headers().get("origin").is_none()
            {
                route_name = path.to_owned();
                Ok(response)
            } else {
                let mut error = ErrorResponse::new(None);
                *error.status_mut() = tokio_tungstenite::tungstenite::http::StatusCode::FORBIDDEN;
                Err(error)
            }
        };
        let limits = WebSocketConfig::default()
            .max_message_size(Some(crate::files::CHUNK))
            .max_frame_size(Some(crate::files::CHUNK))
            .max_write_buffer_size(MAX_JPEG + MAX_MESSAGE * 2)
            .write_buffer_size(0);
        Ok::<_, anyhow::Error>(accept_hdr_async_with_config(tls, route, Some(limits)).await?)
    };
    let Ok(Ok(mut socket)) = timeout(HANDSHAKE, handshake).await else {
        return;
    };
    if route_name != "/session" {
        match route_name.as_str() {
            "/files" => {
                let _ = crate::files::serve(&mut socket, &state).await;
            }
            "/desktop-audio" => {
                let _ = audio_session(&mut socket, &state).await;
            }
            _ => {
                let _ = media_session(&mut socket, &state).await;
            }
        }
        let _ = timeout(HANDSHAKE, socket.close(None)).await;
        return;
    }
    let request_id = Uuid::new_v4();
    let result = session(&mut socket, fingerprint, &state, request_id).await;
    {
        let mut host = state.lock().await;
        host.end_desktop(Some(request_id), "connection_closed");
        let had_pending = host
            .pending
            .as_ref()
            .is_some_and(|pending| pending.id == request_id);
        if had_pending {
            host.pending = None;
        }
        if host.clients.remove(&request_id).is_some() || had_pending {
            host.publish();
        }
    }
    if let Err(error) = result {
        let label = error.to_string();
        let code = match label.as_str() {
            "incompatible_version"
            | "invalid_message"
            | "wrong_host"
            | "busy"
            | "credential_rejected"
            | "pair_denied"
            | "pair_timeout"
            | "code_mismatch"
            | "storage_error"
            | "access_revoked" => label.as_str(),
            _ => "connection_closed",
        };
        let _ = send(&mut socket, protocol::error(code)).await;
    }
    let _ = timeout(HANDSHAKE, socket.close(None)).await;
}

async fn session(
    socket: &mut Socket,
    fingerprint: &str,
    state: &Shared,
    request_id: Uuid,
) -> Result<()> {
    let hello = timeout(HANDSHAKE, read(socket)).await??;
    ensure!(kind(&hello)? == "hello", "invalid_message");
    let host_id = identifier(&hello, "hostId")?;
    let client_id = identifier(&hello, "clientId")?;
    let name = string(&hello, "clientName")?.trim();
    ensure!(
        !name.is_empty() && name.chars().count() <= 48 && !name.chars().any(char::is_control),
        "invalid_message"
    );
    ensure!(
        state.lock().await.storage.host_id() == host_id,
        "wrong_host"
    );

    let (close, mut revoked) = watch::channel(false);
    let (clipboard_sender, mut clipboard_rx) = mpsc::channel::<clipboard::Offer>(2);
    let clipboard_sender = (hello["clipboard"] == true).then_some(clipboard_sender);
    if let Some(token) = hello.get("token") {
        let token = token
            .as_str()
            .filter(|token| token.len() == 64)
            .context("credential_rejected")?;
        let hash = protocol::digest(token.as_bytes());
        {
            let mut host = state.lock().await;
            let phone = host
                .storage
                .phones()
                .get(&client_id)
                .context("credential_rejected")?;
            ensure!(
                bool::from(phone.token_hash.as_bytes().ct_eq(hash.as_bytes())),
                "credential_rejected"
            );
            let name = phone.name.clone();
            add_session(
                &mut host,
                request_id,
                client_id,
                name,
                close,
                clipboard_sender,
            );
        }
        send(
            socket,
            json!({"v": protocol::VERSION, "type": "ready", "desktop": true, "files": true, "barcode": true, "quick": true, "clipboard": true, "presentation": true, "gamepad": true, "gamepadCoop": true, "trackpad": true}),
        )
        .await?;
    } else {
        let transcript = Transcript {
            fingerprint,
            host_id,
            client_id,
        };
        let pairing = pair(
            socket,
            state,
            request_id,
            &transcript,
            name,
            close,
            clipboard_sender,
        );
        timeout_at(Instant::now() + PAIRING, pairing)
            .await
            .context("pair_timeout")??;
    }

    let mut control: Option<Control> = None;
    let mut gamepad: Option<Gamepad> = None;
    let pad_slots = state.lock().await.pad_slots.clone();
    let mut scans = RecentScans::default();
    let mut quick_requests = JoinSet::new();
    let mut idle = Instant::now() + IDLE;
    loop {
        let incoming = tokio::select! {
            biased;
            _ = revoked.changed() => bail!("access_revoked"),
            offer = clipboard_rx.recv(), if !clipboard_rx.is_closed() => {
                if let Some(offer) = offer {
                    send(socket, offer.message()).await?;
                }
                continue;
            }
            finished = quick_requests.join_next(), if !quick_requests.is_empty() => {
                if let Some(Ok(response)) = finished {
                    send(socket, response).await?;
                }
                continue;
            }
            event = control_event(&mut control) => {
                let control_id = control.as_ref().map(|control| control.id);
                match event {
                    ControlEvent::State(mut value) => {
                        state.lock().await.publish();
                        value["controlId"] = json!(control_id);
                        send(socket, value).await?;
                    }
                    ControlEvent::Notice(mut value) => {
                        value["controlId"] = json!(control_id);
                        send(socket, value).await?;
                    }
                    ControlEvent::Closed(reason) => {
                        state.lock().await.end_desktop(Some(request_id), reason);
                        control = None;
                        send(socket, json!({"v": protocol::VERSION, "type": "desktop_ended", "code": reason, "controlId": control_id})).await?;
                    }
                }
                continue;
            }
            frame = timeout_at(idle, read_frame(socket, true)) => frame??,
        };
        idle = Instant::now() + IDLE;
        let action = kind(&incoming)?;
        if action.starts_with("gamepad_") {
            let Ok(id) = identifier(&incoming, "id") else {
                continue;
            };
            let response = match action {
                "gamepad_start" => {
                    let mode = serde_json::from_value(incoming["mode"].clone());
                    let result = match mode {
                        Ok(mode) if gamepad.is_none() => {
                            Gamepad::start(id, client_id, mode, pad_slots.clone()).await
                        }
                        Ok(_) => Err("gamepad_busy"),
                        Err(_) => Err("invalid_message"),
                    };
                    Some(match result {
                        Ok(controller) => {
                            let player = controller.player;
                            gamepad = Some(controller);
                            ("gamepad_started", None, player)
                        }
                        Err(code) => ("gamepad_ended", Some(code), None),
                    })
                }
                "gamepad_state" => {
                    if let Some(pad) = gamepad.as_ref().filter(|pad| pad.id == id) {
                        let input =
                            serde_json::from_value::<gamepad::State>(incoming["state"].clone())
                                .ok()
                                .and_then(gamepad::State::validate);
                        let result = input
                            .ok_or("invalid_message")
                            .and_then(|input| pad.update(input));
                        if let Err(code) = result {
                            gamepad.take();
                            Some(("gamepad_ended", Some(code), None))
                        } else {
                            None
                        }
                    } else {
                        None
                    }
                }
                "gamepad_end" => {
                    if gamepad.as_ref().is_some_and(|pad| pad.id == id) {
                        gamepad.take();
                    }
                    None
                }
                _ => None,
            };
            if let Some((kind, code, player)) = response {
                send(
                    socket,
                    json!({"v": protocol::VERSION, "type": kind, "id": id, "code": code, "player": player}),
                )
                .await?;
            }
            continue;
        }
        if action == "clipboard_push" {
            let id = identifier(&incoming, "id")?;
            let status = clipboard::copy_from_phone(state, request_id, &incoming).await;
            send(socket, clipboard::result(id, status)).await?;
            continue;
        }
        if action == "clipboard_ack" {
            clipboard::acknowledge(state, request_id, &incoming).await;
            continue;
        }
        if action == "quick_request" {
            let id = identifier(&incoming, "id")?;
            if quick_requests.len() >= 8 {
                send(socket, quick::reply(id, Err("busy"))).await?;
            } else {
                let state = state.clone();
                quick_requests.spawn(async move {
                    quick::reply(id, quick::remote(&state, request_id, &incoming).await)
                });
            }
            continue;
        }
        if action == "barcode_scan" {
            let id = identifier(&incoming, "id")?;
            let outcome = {
                let host = state.lock().await;
                scans.handle(
                    id,
                    &incoming["text"],
                    host.barcode_receiver(request_id),
                    barcode::type_text,
                )
            };
            send(socket, outcome.message(id)).await?;
            continue;
        }
        if action == "files_open" {
            let id = identifier(&incoming, "id")?;
            let scope = crate::files::FileScope::from_request(&incoming)?;
            let ticket = state
                .lock()
                .await
                .files
                .ticket(request_id, client_id, scope);
            send(
                socket,
                json!({"v":1,"type":"files_ticket","id":id,"ticket":ticket}),
            )
            .await?;
            continue;
        }
        if action != "ping" {
            let result =
                handle_desktop(action, &incoming, socket, state, request_id, &mut control).await;
            if let Err(error) = result {
                let code = match error.to_string().as_str() {
                    "desktop_busy" => "desktop_busy",
                    "desktop_unavailable" => "desktop_unavailable",
                    "display_unavailable" => "display_unavailable",
                    "invalid_message" => "invalid_message",
                    _ => "desktop_inactive",
                };
                send(
                    socket,
                    json!({"v": protocol::VERSION, "type": "desktop_notice", "code": code, "controlId": incoming["controlId"]}),
                )
                .await?;
            }
            continue;
        }
        let id = incoming["id"].as_u64().context("invalid_message")?;
        if incoming["test"].as_bool() == Some(true) {
            let mut host = state.lock().await;
            let client = host.clients.get(&request_id).context("connection_closed")?;
            host.last_test_phone = Some(client.name.clone());
            host.publish();
        }
        send(
            socket,
            json!({"v": protocol::VERSION, "type": "pong", "id": id}),
        )
        .await?;
    }
}

async fn pair(
    socket: &mut Socket,
    state: &Shared,
    request_id: Uuid,
    transcript: &Transcript<'_>,
    name: &str,
    close: watch::Sender<bool>,
    clipboard_sender: Option<mpsc::Sender<clipboard::Offer>>,
) -> Result<()> {
    let (decision, mut approved) = oneshot::channel();
    {
        let mut host = state.lock().await;
        ensure!(
            !host.storage.phones().contains_key(&transcript.client_id),
            "credential_rejected"
        );
        ensure!(host.pending.is_none(), "busy");
        host.pending = Some(Approval {
            id: request_id,
            phone_name: name.into(),
            code: None,
            decision: Some(decision),
        });
    }
    send(socket, message("pair_required")).await?;
    let begin = read(socket).await?;
    ensure!(kind(&begin)? == "pair_begin", "invalid_message");
    let phone_commitment = string(&begin, "commitment")?;
    ensure!(phone_commitment.len() == 64, "invalid_message");
    let host_nonce: [u8; 32] = rand::random();
    send(
        socket,
        json!({
            "v": protocol::VERSION,
            "type": "pair_challenge",
            "commitment": transcript.commitment("host", host_nonce),
        }),
    )
    .await?;

    let reveal = read(socket).await?;
    ensure!(kind(&reveal)? == "pair_reveal", "invalid_message");
    let phone_nonce: [u8; 32] = STANDARD
        .decode(string(&reveal, "nonce")?)
        .ok()
        .and_then(|bytes| bytes.try_into().ok())
        .context("invalid_message")?;
    ensure!(
        transcript.commitment("phone", phone_nonce) == phone_commitment,
        "code_mismatch"
    );
    send(
        socket,
        json!({
            "v": protocol::VERSION,
            "type": "pair_compare",
            "nonce": STANDARD.encode(host_nonce),
        }),
    )
    .await?;
    {
        let mut host = state.lock().await;
        let pending = host.pending.as_mut().context("connection_closed")?;
        pending.code = Some(transcript.comparison_code(phone_nonce, host_nonce));
        host.publish();
    }
    let mut desktop_confirmed = false;
    let mut mobile_confirmed = false;
    while !desktop_confirmed || !mobile_confirmed {
        tokio::select! {
            answer = &mut approved, if !desktop_confirmed => {
                ensure!(answer.unwrap_or(false), "pair_denied");
                desktop_confirmed = true;
            }
            frame = read(socket) => {
                let frame = frame?;
                ensure!(!mobile_confirmed && kind(&frame)? == "pair_confirm", "invalid_message");
                mobile_confirmed = true;
            }
        }
    }

    let token = hex::encode(rand::random::<[u8; 32]>());
    {
        let mut host = state.lock().await;
        host.storage
            .add(Phone {
                client_id: transcript.client_id,
                name: name.into(),
                token_hash: protocol::digest(token.as_bytes()),
            })
            .context("storage_error")?;
        host.pending = None;
        add_session(
            &mut host,
            request_id,
            transcript.client_id,
            name.into(),
            close,
            clipboard_sender,
        );
    }
    send(
        socket,
        json!({"v": protocol::VERSION, "type": "paired", "token": token, "desktop": true, "files": true, "barcode": true, "quick": true, "clipboard": true, "presentation": true, "gamepad": true, "gamepadCoop": true, "trackpad": true}),
    )
    .await
}

fn add_session(
    host: &mut crate::host::Host,
    request_id: Uuid,
    client_id: Uuid,
    name: String,
    close: watch::Sender<bool>,
    clipboard: Option<mpsc::Sender<clipboard::Offer>>,
) {
    for client in host
        .clients
        .values()
        .filter(|client| client.client_id == client_id)
    {
        client.close.send_replace(true);
    }
    host.clients.insert(
        request_id,
        ClientSession {
            client_id,
            name,
            close,
            clipboard,
        },
    );
    host.publish();
}

struct Control {
    id: Uuid,
    remote: Arc<Remote>,
    updates: watch::Receiver<Value>,
    close: watch::Receiver<Option<&'static str>>,
    notices: broadcast::Receiver<Value>,
}

enum ControlEvent {
    State(Value),
    Notice(Value),
    Closed(&'static str),
}

async fn control_event(control: &mut Option<Control>) -> ControlEvent {
    let Some(control) = control else {
        return pending().await;
    };
    if let Some(reason) = *control.close.borrow() {
        return ControlEvent::Closed(reason);
    }
    loop {
        tokio::select! {
            biased;
            _ = control.close.changed() => return ControlEvent::Closed(control.close.borrow().unwrap_or("ended")),
            changed = control.updates.changed() => {
                if changed.is_err() { return ControlEvent::Closed("ended"); }
                return ControlEvent::State(control.updates.borrow_and_update().clone());
            }
            notice = control.notices.recv() => match notice {
                Ok(notice) => return ControlEvent::Notice(notice),
                Err(broadcast::error::RecvError::Lagged(_)) => {}
                Err(broadcast::error::RecvError::Closed) => return ControlEvent::Closed("ended"),
            }
        }
    }
}

async fn handle_desktop(
    action: &str,
    incoming: &Value,
    socket: &mut Socket,
    state: &Shared,
    owner: Uuid,
    control: &mut Option<Control>,
) -> Result<()> {
    let id = identifier(incoming, "controlId")?;
    if action != "desktop_start" {
        ensure!(
            control.as_ref().is_some_and(|control| control.id == id),
            "desktop_inactive"
        );
    }
    match action {
        "desktop_start" => {
            ensure!(control.is_none(), "desktop_busy");
            let video = match incoming.get("mode") {
                None => true,
                Some(Value::String(mode)) if mode == "viewer" => true,
                Some(Value::String(mode)) if mode == "trackpad" => false,
                _ => bail!("invalid_message"),
            };
            let remote = {
                let mut host = state.lock().await;
                ensure!(host.desktop.is_none(), "desktop_busy");
                let phone_name = host
                    .clients
                    .get(&owner)
                    .filter(|client| !*client.close.borrow())
                    .context("desktop_inactive")?
                    .name
                    .clone();
                let remote = Arc::new(Remote::start(owner, phone_name, video)?);
                host.desktop = Some(remote.clone());
                host.publish();
                remote
            };
            let mut updates = remote.updates();
            let mut snapshot = updates.borrow_and_update().clone();
            snapshot["controlId"] = json!(id);
            *control = Some(Control {
                id,
                close: remote.closing(),
                notices: remote.notices(),
                updates,
                remote: remote.clone(),
            });
            send(
                socket,
                if video {
                    json!({"v": protocol::VERSION, "type": "desktop_started", "ticket": remote.ticket, "controlId": id, "audio": true})
                } else {
                    json!({"v": protocol::VERSION, "type": "desktop_started", "mode": "trackpad", "controlId": id})
                },
            )
            .await?;
            send(socket, snapshot).await?;
        }
        "desktop_audio_start" => {
            let audio = &control.as_ref().context("desktop_inactive")?.remote;
            let request = incoming["request"].as_u64().context("invalid_message")?;
            ensure!(audio.video && !audio.stopped(), "desktop_inactive");
            send(
                socket,
                json!({"v": protocol::VERSION, "type": "desktop_audio_ticket",
                    "controlId": id, "request": request, "ticket": audio.audio.issue()}),
            )
            .await?;
        }
        "desktop_quality" => {
            let control = control.as_ref().context("desktop_inactive")?;
            let quality =
                serde_json::from_value(incoming["quality"].clone()).context("invalid_message")?;
            control.remote.set_quality(quality)?;
        }
        "desktop_select" => {
            let control = control.as_ref().context("desktop_inactive")?;
            control.remote.select(string(incoming, "displayId")?)?;
        }
        "desktop_input" => {
            let control = control.as_ref().context("desktop_inactive")?;
            control.remote.input(incoming.clone())?;
        }
        "desktop_end" => state.lock().await.end_desktop(Some(owner), "ended"),
        _ => bail!("invalid_message"),
    }
    Ok(())
}

async fn audio_session(socket: &mut Socket, state: &Shared) -> Result<()> {
    let attach = timeout(HANDSHAKE, read(socket)).await??;
    ensure!(kind(&attach)? == "desktop_audio_attach", "invalid_message");
    let ticket = string(&attach, "ticket")?;
    let (mut close, mut replaced) = {
        let host = state.lock().await;
        let remote = host
            .desktop
            .as_ref()
            .filter(|remote| !remote.stopped())
            .context("desktop_inactive")?;
        let grant = remote.audio.claim(ticket).context("desktop_inactive")?;
        (remote.closing(), grant)
    };
    if close.borrow().is_some() {
        return Ok(());
    }
    let PlaybackCapture {
        format,
        mut packets,
    } = PlaybackCapture::start()?;
    let rate = tokio::select! {
        biased;
        _ = close.changed() => return Ok(()),
        _ = replaced.changed() => return Ok(()),
        rate = timeout(HANDSHAKE, format) => rate??,
    };
    send(
        socket,
        json!({"v": protocol::VERSION, "type": "desktop_audio_format",
        "encoding": "pcm16le", "rate": rate, "channels": 2}),
    )
    .await?;
    let (mut writer, mut reader) = socket.split();
    let mut sent = VecDeque::<(u32, Instant)>::new();
    let mut sequence = 0u32;
    let latency_limit = Duration::from_secs(1);
    loop {
        if close.borrow().is_some() || replaced.has_changed().unwrap_or(true) {
            return Ok(());
        }
        let deadline = sent.front().map(|(_, time)| *time);
        tokio::select! {
            biased;
            _ = close.changed() => return Ok(()),
            _ = replaced.changed() => return Ok(()),
            _ = async { if let Some(deadline) = deadline { sleep_until(deadline).await } else { pending().await } } => bail!("audio_timeout"),
            incoming = reader.next() => {
                match incoming.transpose()? {
                    Some(Message::Text(text)) if text.len() <= MAX_MESSAGE => {
                        let ack: Value = serde_json::from_str(&text)?;
                        ensure!(kind(&ack)? == "desktop_audio_ack", "invalid_message");
                        let received = ack["sequence"].as_u64().context("invalid_message")?;
                        if let Some((expected, _)) = sent.front() {
                            if received == u64::from(*expected) {
                                sent.pop_front();
                            }
                        }
                    }
                    Some(Message::Ping(_)) => timeout(latency_limit, writer.flush()).await??,
                    Some(Message::Pong(_)) => {}
                    Some(Message::Close(_)) | None => return Ok(()),
                    _ => bail!("invalid_message"),
                }
            }
            packet = packets.recv() => {
                let Some(packet) = packet else { bail!("audio_capture_unavailable") };
                // Discard live samples during congestion rather than playing them late.
                if sent.len() < 8 {
                    sequence = sequence.wrapping_add(1);
                    let mut frame = Vec::with_capacity(4 + packet.len());
                    frame.extend_from_slice(&sequence.to_be_bytes());
                    frame.extend_from_slice(&packet);
                    tokio::select! {
                        biased;
                        _ = close.changed() => return Ok(()),
                        _ = replaced.changed() => return Ok(()),
                        written = timeout(latency_limit, writer.send(Message::Binary(frame.into()))) => written??,
                    }
                    sent.push_back((sequence, Instant::now() + latency_limit));
                }
            }
        }
    }
}

async fn media_session(socket: &mut Socket, state: &Shared) -> Result<()> {
    let attach = timeout(HANDSHAKE, read(socket)).await??;
    ensure!(kind(&attach)? == "desktop_attach", "invalid_message");
    let ticket = string(&attach, "ticket")?;
    let remote = {
        let host = state.lock().await;
        host.desktop
            .as_ref()
            .filter(|remote| remote.claim(ticket))
            .context("desktop_inactive")?
            .clone()
    };
    let result = send_media(socket, &remote).await;
    remote.stop("stream_closed");
    result
}

async fn send_media(socket: &mut Socket, remote: &Remote) -> Result<()> {
    let mut close = remote.closing();
    let mut frames = remote.frames();
    let (mut writer, mut reader) = socket.split();
    let mut unacked = VecDeque::<(u32, Instant)>::new();
    let mut last = None;
    loop {
        if close.borrow().is_some() {
            return Ok(());
        }
        let frame = frames.borrow_and_update().clone();
        if unacked.len() < 2 {
            if let Some(frame) = frame.filter(|frame| last != Some(frame.sequence)) {
                let writing = writer.send(Message::Binary(frame.bytes.clone().into()));
                tokio::select! {
                    biased;
                    _ = close.changed() => return Ok(()),
                    written = timeout(HANDSHAKE, writing) => written??,
                }
                last = Some(frame.sequence);
                unacked.push_back((frame.sequence, Instant::now() + HANDSHAKE));
            }
        }
        let deadline = unacked.front().map(|(_, time)| *time);
        tokio::select! {
            biased;
            _ = close.changed() => return Ok(()),
            next = reader.next() => {
                let Some(frame) = next else { return Ok(()) };
                match frame? {
                    Message::Text(text) => {
                        let ack: Value = serde_json::from_str(&text).context("invalid_message")?;
                        ensure!(kind(&ack)? == "desktop_ack", "invalid_message");
                        let sequence = ack["sequence"].as_u64().and_then(|number| u32::try_from(number).ok())
                            .context("invalid_message")?;
                        if let Some(index) = unacked.iter().position(|(sent, _)| *sent == sequence) {
                            unacked.remove(index);
                        }
                    },
                    Message::Close(_) => return Ok(()),
                    Message::Ping(_) | Message::Pong(_) => {},
                    _ => bail!("invalid_message"),
                }
            }
            changed = frames.changed(), if unacked.len() < 2 => {
                if changed.is_err() { return Ok(()); }
            }
            _ = async { if let Some(deadline) = deadline { sleep_until(deadline).await } else { pending().await } } => bail!("stream_timeout"),
        }
    }
}

pub(crate) async fn read(socket: &mut Socket) -> Result<Value> {
    read_frame(socket, false).await
}

async fn read_frame(socket: &mut Socket, authenticated: bool) -> Result<Value> {
    let limit = if authenticated {
        clipboard::MAX_FRAME
    } else {
        MAX_MESSAGE
    };
    while let Some(frame) = socket.next().await {
        match frame? {
            Message::Text(text) if text.len() <= limit => {
                let value: Value = serde_json::from_str(&text).context("invalid_message")?;
                ensure!(
                    text.len() <= MAX_MESSAGE || value["type"] == "clipboard_push",
                    "invalid_message"
                );
                return Ok(value);
            }
            Message::Close(_) => break,
            Message::Ping(_) | Message::Pong(_) => {}
            _ => bail!("invalid_message"),
        }
    }
    bail!("connection_closed")
}

pub(crate) async fn send(socket: &mut Socket, value: Value) -> Result<()> {
    timeout(
        HANDSHAKE,
        socket.send(Message::Text(value.to_string().into())),
    )
    .await??;
    Ok(())
}

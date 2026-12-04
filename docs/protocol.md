# PC Power Control protocol v1

The Windows host advertises `_pcpower._tcp.local.` with TXT keys `id` (stable UUID), `name` and `v=1`. The Android app resolves the SRV port and IPv4 addresses internally. The host serves `wss://<address>:48731/session` with a persistent certificate.

Messages are JSON objects with a numeric `v` and a string `type`. A client first sends `hello` with `hostId`, `clientId` and `clientName`, plus `token` when reconnecting. The host replies with `ready` for a valid saved credential or `pair_required` for a first connection. An invalid supplied token is rejected with `error` code `credential_rejected`. A saved peer certificate must match before the client sends its token.

Pairing uses `pair_begin`, `pair_challenge`, `pair_reveal`, `pair_compare`, `pair_confirm` and `paired`. The client and host independently generate 32-byte random nonces and commit to them before revealing them. Both calculate the commitment as SHA-256 over UTF-8 `pc-power-v1/<role>/<certificate-fingerprint>/<host-id>/<client-id>/` followed by the nonce bytes. Roles are `phone` and `host`. Fingerprints and commitments use lowercase SHA-256 hex. The `nonce` field uses standard base64. Both sides compute SHA-256 over the UTF-8 prefix `pc-power-v1/code/<certificate-fingerprint>/<host-id>/<client-id>/` followed by phone nonce then host nonce. The first four digest bytes, as an unsigned big-endian integer modulo 100,000,000, form an eight-digit zero-padded code. Each screen checks the code visually with the other device. Approval requires both confirmations. The host issues the random credential in `paired` after saving its hash. A pending request expires after 60 seconds.

After authentication, `ping` with an `id` receives `pong` with the same `id`. The optional boolean `test` distinguishes user-triggered tests from background health checks. `error` messages carry a machine-readable `code`. Stop and revoke close affected sockets.

The private desktop process channel also uses versioned JSON and one message per line. Windows sends `start`, `stop`, `approve`, `deny`, `revoke` or `quit`. Rust emits full `status` snapshots and `error` messages. Approval commands carry the pending `requestId`. Revocation carries a `clientId`.

## Remote desktop

An optional `desktop: true` in `ready` and `paired` enables the viewer. The phone sends `desktop_start` with a fresh UUID `controlId` on its authenticated control socket. The host grants one active controller and sends `desktop_started` with a one-use stream `ticket`. Subsequent messages on the control socket include that control ID. On `/desktop-stream` at the same TLS endpoint, the phone sends `desktop_attach` with the ticket within 10 seconds. Both sockets belong to the same control session.

`desktop_state` carries the monitor list, selected monitor ID, generation and any temporary capture issue. Each monitor has `id`, `label`, `width`, `height` and `primary`. The phone sends `desktop_select` with a monitor ID to switch. A removed display clears the selection until the phone picks another. `desktop_end` closes control and video while preserving the paired connection. `desktop_ended` reports closure or revocation. Windows uses the private `end_control` command and optional `control` status object for its host controls.

Video messages are binary. The first eight bytes are the unsigned 32-bit generation and frame sequence in network byte order. The remainder is a JPEG of at most 512 KiB in Fast or Balanced, or 1 MiB in Sharp. The phone acknowledges a processed frame with `desktop_ack` and its sequence on the media socket. The host keeps the latest capture and at most two unacknowledged frames. Generation changes discard frames from older displays or settings.

When `desktop_state` includes `quality`, the phone can send `desktop_quality` with `fast`, `balanced`, or `sharp` on the control socket. The host confirms the change in `desktop_state` with a new generation. The presets fit within 960×540 at 20 fps, 1280×720 at 15 fps, and 1920×1080 at 12 fps respectively, with swapped limits for portrait. Captures preserve the display aspect ratio and avoid upscaling. Balanced is the initial preset and remains compatible with older viewers.

`desktop_input` carries the current generation and an `action`. Supported actions are `move` with normalized `x` and `y`, `relative` with `dx` and `dy`, `click` with `button` and an optional `clickId`, `down` and `up` for left drag, `scroll` with signed `steps`, `text` with committed `text`, and `key` with a named `key`. Mouse actions can include normalized coordinates for direct touch. `desktop_focus` answers a click ID with an editable flag. The desktop only accepts input for the selected display and releases held input when control ends.

An optional `tools: true` in `desktop_state` enables additional viewer actions. `desktop_input` extends `click` with `double_left` and `middle`, and extends `key` with Home, End, Page Up and Down, F2, F5, and a fixed set of Windows shortcuts. The phone enables those actions only when the host advertises support.

### Input-only trackpad

The host advertises optional `trackpad: true` in `ready` and `paired`. For Quick trackpad the phone sends `desktop_start` with `mode: "trackpad"` and the usual fresh `controlId`. This uses the existing desktop-control ownership, monitor selection and input messages. The host responds with `desktop_started` and `mode: "trackpad"` without a stream ticket. In `desktop_state`, `trackpadOnly` is true and `quality` is null. The host starts no screen capture and accepts no media attachments for this mode. A client that omits `mode` starts the regular viewer.

### Playback audio

A Windows host that supports playback audio adds optional `audio: true` to `desktop_started`. Audio starts off. The controlling phone can send `desktop_audio_start` on the paired control socket with the active `controlId` and a numeric `request`. Windows responds with `desktop_audio_ticket` and echoes both fields. The ticket is one-use, expires after 10 seconds, and belongs to that active desktop. A fresh request ends any previous audio stream for the same viewer.

On `/desktop-audio` at the same pinned TLS endpoint, Android sends `desktop_audio_attach` with the ticket. The first host message is `desktop_audio_format` with `encoding: "pcm16le"`, `channels: 2`, and the Windows playback device's `rate` in Hz. Binary frames start with a four-byte unsigned sequence in network byte order, followed by interleaved stereo PCM16 little-endian audio. Each packet carries up to roughly 20 ms of samples and never exceeds 15,360 PCM bytes. Android sends `desktop_audio_ack` with the sequence once it queues a frame. Windows drops live samples if eight frames are outstanding and ends the audio stream after a one-second acknowledgment timeout.

The phone closes this socket when it mutes the viewer. Ending the desktop, disconnecting, revoking the phone, or stopping hosting ends audio as well. Audio-stream failures leave the paired connection and desktop viewer available. Windows captures its default playback output using [WASAPI loopback](https://learn.microsoft.com/en-us/windows/win32/coreaudio/loopback-recording). The phone plays the PCM with [Android AudioTrack](https://developer.android.com/reference/android/media/AudioTrack).

Keep additive v1 fields optional. A breaking change needs a new protocol version and an explicit compatibility message. Use the shared fixtures to check Dart and Rust behavior.

## Game controller

The host advertises optional `gamepad: true` on `ready` and `paired`. The phone sends `gamepad_start` with a fresh UUID `id` and a `mode` of `keyboard` or `xbox`. Hosts that support co-op advertise optional `gamepadCoop: true`. Each paired phone can claim one controller. Windows admits two Xbox controllers or one Keyboard controller. It replies with `gamepad_started`, including an optional one-based XInput slot in `player`, or `gamepad_ended` with a reason code. The connection uses the paired control socket. No additional firewall port is needed.

A `gamepad_state` has the same `id` and a complete `state` object. It contains the Xbox button bitmask `buttons`, signed 16-bit axes `lx`, `ly`, `rx`, `ry` with positive Y pointing up, and unsigned 8-bit triggers `lt` and `rt`. The permitted mask is `0xF3FF`. Android sends a snapshot about every 33 ms and sends button edges immediately. Unrecognized or invalid reports cannot become Windows input.

Sending `gamepad_end`, leaving the phone screen, losing the paired connection, or going 800 ms without input releases held keys or removes the virtual controller. Keyboard output uses an explicit, fixed mapping. Xbox mode sends native gamepad reports through an existing [ViGEmBus installation](https://github.com/nefarius/ViGEmBus#readme).

## Barcode receiver

The optional `barcode: true` field in `ready` and `paired` advertises barcode support. A phone sends `barcode_scan` on its authenticated `/session` socket with a new UUID `id` and a `text` string. The field preserves whitespace, leading zeros and Unicode. It accepts 1–4,000 UTF-8 bytes and excludes C0 and C1 control characters. A local Windows setting selects the optional Enter or Tab suffix.

The Rust host checks that the receiving feature is enabled for the authenticated phone on each request. It sends `barcode_result` with the same `id` and `status: "typed"` after Windows accepts the full input batch. This acknowledges Windows input submission. The target app controls what it does with those events. Failures return `status: "rejected"` with a `code` of `receiver_disabled`, `invalid_text`, `no_focus`, `input_blocked`, or `input_partial`. The phone treats a partial submission or a missing acknowledgement as uncertain and keeps the scan in local history. Delivery is attempted once. A bounded cache of the last 128 processed IDs per session answers duplicates without typing or beeping again.

The private Windows process command `barcode_settings` takes the paired phone's `clientId` and a `suffix` of `none`, `enter`, or `tab`. Send `clientId: null` to turn it off. The `status` snapshot includes `barcodeReceiver` with the selected `clientId` and `suffix`, or null. The receiver is off on process start, hosting stop, and revocation of the selected phone.

## Media and apps

The optional `quick: true` field in `ready` and `paired` advertises support. The authenticated phone sends `quick_request` with a request UUID in `id` and an `op` of `catalog`, `media`, `launch`, `routine`, or `startup`.

- `catalog` returns `favorites` with each saved app’s `id`, `name`, and `inRoutine` flag.
- `media` takes a `key` of `volume_down`, `volume_up`, `mute`, `previous`, `play_pause`, or `next`. Success confirms Windows accepted the key events.
- `launch` takes the configured favorite UUID in `appId`. `routine` launches all included apps in favorite order. Both return `results` containing each app’s `id`, `name`, and `opened` flag. A launch flag confirms the operating system accepted the launch.
- `startup` takes a `launchId` generated once per Android app launch. The host runs the routine for the phone selected in the Windows startup settings. The same launch ID is skipped on a repeat attempt. The response includes the usual routine results or `skipped: true`.

Replies use `quick_result` with the same `id` and either a `data` object or an error `code`. The phone displays an unconfirmed action if the session closes or the reply does not arrive. Favorite paths stay local to Windows. LAN launch requests refer to saved IDs.

Windows uses `quick_add`, `quick_remove`, `quick_include`, `quick_startup`, `quick_open`, `quick_run`, and `quick_desktop_opened` on the private host channel. `quick_startup` supplies a `startup` object with `mode` set to `manual`, `windows`, or `android`. The Android mode includes a selected paired `clientId`. The host includes favorites, trigger settings, and the latest launch result in the private `quickActions` status object.

## Presentation remote

The optional `presentation: true` field in authenticated `ready` and `paired` replies enables slide controls. The phone sends `quick_request` with `op: "presentation"` and a `key` of `previous`, `next`, or `toggle_blank`. The host checks the active, paired session and submits Left, Right, or B to the focused Windows application. An empty `data` object in `quick_result` confirms that Windows accepted the input. The `presentation_unavailable` code means Windows could not accept the keystroke. The slide show manages the blank-screen state. The elapsed timer lives on the phone.

## Clipboard

The phone advertises `clipboard: true` in `hello` to opt into Windows offers. A supporting host advertises `clipboard: true` in its authenticated `ready` or `paired` reply. Both directions use UTF-8 plain text from 1 to 32 KiB. Tabs, carriage returns and line feeds are allowed. Other C0 and C1 controls are rejected. Only authenticated clipboard text frames may exceed the normal control-message limit, up to 65,792 bytes on the wire.

Android sends `clipboard_push` with a UUID `id` and `text`. Windows replies with `clipboard_result` and the same `id`. Its `status` is `copied`, `invalid_text`, `clipboard_busy`, or `unavailable`. In the other direction the local Windows console sends `clipboard_send` with `clientId` and `text` over private IPC. The host sends `clipboard_offer` with its own UUID `id` and `text` to the connected, compatible phone. Android returns `clipboard_ack` with the same `id` and a `status` of `copied`, `pending`, `failed`, or `discarded`. A pending offer can receive a later acknowledgement when the phone copies or discards it. Windows publishes the latest send result in `clipboardDelivery`. Offers and acknowledgements stay scoped to their authenticated sessions.

Android shares use these clipboard messages for links and the existing file transfer protocol for attachments. Clipboard transfers begin with a send action on the source device.

## File transfers

`ready` and `paired` advertise `files: true`. The phone requests `files_open` with a request UUID, an `operation` and a `fileId` for operations targeting a file. The host answers with `files_ticket` and the same request UUID. The phone opens `/files` on the pinned TLS endpoint and consumes the one-use ticket with `files_attach` before sending the specified operation. Tickets expire after 15 seconds and belong to the current authenticated phone session.

`files_list` returns the next queued file for this phone. `files_get` requests that file by `id` with a resume `offset`. `files_put` offers one selected file with `id`, `name` and `size`. `files_ready` confirms the resume offset. Binary messages carry at most 128 KiB of data. Up to eight chunks can be in flight, and the receiver replies with `files_ack` after writing each chunk. Sizes and offsets are 64-bit byte counts. `files_finish` carries the SHA-256 digest. The Windows receiver replies with `files_complete` after validation and publication. The Android receiver sends `files_commit` after validation and publication, and the host acknowledges with `files_complete`. `files_cancel` cancels the matching transfer for that paired phone. `files_error` reports a failed operation. Transfers use the same port as remote control with independent data sockets.

Windows uses `files_queue`, `files_cancel` and `files_settings` on the private host process channel. File contents travel directly between the Android app and the Rust host. Stop, session loss and revocation close the associated transport. A reconnect authenticates the same pinned PC through `/session` and obtains fresh tickets.

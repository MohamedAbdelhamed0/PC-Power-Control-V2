# Development history

## 1. LAN connection

Android discovers the Windows host with mDNS. Phones pair with a matching code and reconnect over the pinned TLS connection. Windows manages pairing, connection tests, and revocation. Start with the [wire contract](protocol.md) for changes to this flow.

## 2. Shared design

Android and Windows adopted the mint and ink palette, shared mark, typography, and reusable components in `pc_power_ui`. Use the [design system](design-system.md) for new screens.

## 3. Remote desktop

The authenticated control socket handles monitor selection and input. A separate ticketed socket streams JPEG frames. The Rust host owns capture and input, and Android owns the viewer, gestures, and keyboard. See the [Android guide](../apps/mobile/README.md) and [Windows guide](../apps/desktop/README.md).

## 4. Stream presets and compact viewer

Android offers Fast, Balanced, and Sharp. Windows confirms the selected preset and advances the frame generation so the viewer discards stale frames. The portrait layout uses an icon toolbar, and landscape uses a side rail. For future updates, keep the presets aligned in both apps and verify the live stream in both orientations.

## 5. Connection and input regression checks

The interactive workspace check sends remote input into a disposable Windows test window. It checks mouse movement, clicks, drag release, keyboard edits, recovery after a host restart, and input during video backpressure. See the [workspace README](../README.md) for the opt-in commands.

On the Android test phone, stopping hosting during control correctly ended the viewer. In that run the phone rediscovered the PC after relaunching the Windows app and starting hosting again. Toggling hosting inside the same Windows process did not restore discovery during the test.

## 6. Windows administrator status

The Host page reads the Windows process elevation status and offers **Run as administrator** while hosting is stopped. The button restarts the same executable through the Windows consent prompt. The Windows runner handles this through a local Flutter channel. The Rust host and Android continue to use the same LAN protocol.

## 7. Windows startup and notification area

The Windows Settings page manages a per-user Startup shortcut and an opt-in minimize-to-tray preference through a local Flutter channel. Minimizing hides the window while its Rust host can keep serving phones. Closing the app or selecting **Exit** in the tray ends hosting. Android uses the existing protocol for these sessions.

## 8. File sharing and background connections

Windows and Android use a separate ticketed TLS file stream alongside the paired control connection. Windows queues outgoing files in the host, and Android can receive while the paired service is active. The foreground notification shows connection and transfer controls. Closing the Windows window while hosting hides it to the tray. See the [file-sharing plan](file-sharing-plan.md) and [protocol](protocol.md) for design and wire details.

## 9. Barcode and QR scanner

Android uses its camera to capture text codes and writes each scan to SQLite before trying to send it. Rust accepts scans on the paired TLS control socket when Windows has enabled its receiver for that phone, types the value and selected suffix into the focused app, and plays a short beep after successful input. The phone shows each delivery outcome in scan history. See the [Android guide](../apps/mobile/README.md), [Windows guide](../apps/desktop/README.md), and [protocol](protocol.md).

## 10. Media controls, favorite apps, and work routine

Android sends media keys and favorite app IDs over the paired control connection. Windows saves favorites and routine settings, handles the actual launches, and reports each result. A work routine can run manually, when the Windows console opens, or on the first foreground connection from one selected phone after it opens. See the [Windows guide](../apps/desktop/README.md) and [protocol](protocol.md#media-and-apps).

## 11. Android Share menu and clipboard transfer

Android receives share intents for text and content URIs and asks which paired PC should receive them. Confirmed files are staged in the existing transfer queue. Shared links and the dedicated clipboard controls send text over the paired control connection. Windows writes incoming text to its clipboard, and Android keeps an offer for manual copy if it arrives while the app is in the background. See the [Android guide](../apps/mobile/README.md) and [clipboard protocol](protocol.md#clipboard). The emulator shared a photo and a text file to Windows byte-for-byte. The paired clipboard check verified Unicode in the Windows system clipboard and checked Android delivery acknowledgements.

## 12. Presentation remote

Android has a presentation screen for previous and next slide, the blank-screen shortcut, and an elapsed timer. The Windows host sends the slide-show keystrokes through the paired control connection. The timer runs locally during a reconnect. See the [Android guide](../apps/mobile/README.md#present-slides) and [presentation protocol](protocol.md#presentation-remote).

## 13. Android screens and controls

The connected PC screen now puts Remote Desktop above the PC tools. Feature screens share a responsive Android layout and give each workflow its own controls and feedback. The camera view adds a framing guide and flashlight control. Scan history supports search and copying the full code. These changes build on the shared theme and use the existing routes, connection state, and Windows host protocol.

## 14. Remote desktop playback audio

The phone can turn Windows playback audio on and off from the remote viewer. The host captures the default Windows playback mix and sends it over a separate ticketed TLS connection. Android plays the stream through its media output. See the [audio protocol](protocol.md#playback-audio) and run the workspace checks with `PC_POWER_VERIFY_AUDIO=1` to test capture with a short tone.

## 15. Viewer controls and phone gamepad

The viewer adds a keyboard shortcut panel and extra mouse clicks. The connected PC dashboard opens the Android controller in Keyboard mode or Xbox mode. The paired host owns one controller and releases input when the viewer closes or misses its reports. Run the workspace checks with `PC_POWER_VERIFY_GAMEPAD=1` on an unlocked Windows desktop to check key press and release against a disposable window.

## 16. Local co-op and Quick trackpad

Two independently paired phones can create separate Xbox controllers with independent reports and cleanup. Quick trackpad reuses desktop control ownership and monitor selection while skipping video capture and media connections. Android provides pointer gestures, scrolling, drag and the Windows keyboard controls.

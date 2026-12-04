# PC Power Control V2

<img src="packages/pc_power_ui/assets/pc_power_mark.png" alt="PC Power Control icon" width="88">

Control a Windows PC from Android over your local network. View and hear your PC, use your phone as a trackpad or game controller, send files and clipboard text in either direction, and scan barcodes into Windows apps.

[Download the latest release](https://github.com/MohamedAbdelhamed0/PC-Power-Control-V2/releases/latest) · [Android guide](apps/mobile/README.md) · [Windows guide](apps/desktop/README.md)

## Install and pair

| Device | Download | Install |
| --- | --- | --- |
| Windows x64 | Windows ZIP from the [latest release](https://github.com/MohamedAbdelhamed0/PC-Power-Control-V2/releases/latest) | Extract the full ZIP and open `pc_power_desktop.exe`. Keep the bundled Rust host, DLLs and `data` folder alongside it. |
| Android 7 or later, ARM64 | Android APK from the [latest release](https://github.com/MohamedAbdelhamed0/PC-Power-Control-V2/releases/latest) | Open the APK on the phone. Allow installation from that source if Android prompts. |

1. Connect both devices to the same local network. The PC can use Ethernet or Wi-Fi.
2. On Windows, open the app and select **Start hosting**. If prompted, allow the host through the firewall on your trusted Private network.
3. On Android, choose the PC under **Nearby PCs**. Compare the eight-digit code on both screens and confirm it on each device.

Install both V2 apps together. The [original PC Power Control release](https://github.com/MohamedAbdelhamed0/PC-Power-Control/releases/tag/v3.1) is maintained in its own repository. The V2 APK uses debug signing for sideloading. Android accepts an in-place update only when the new APK is signed with the same key as the installed copy.

## What you can do

This list covers the source in this repository. Check the notes for your installed release to see which features it includes.

| Feature | Where to start |
| --- | --- |
| Remote desktop and audio | Open **Control PC** on Android. Choose a display, stream quality, and mouse mode. Use the speaker button to hear the PC and the keyboard shortcuts panel for commands such as Copy, Paste, and Switch app. |
| Files in both directions | Open **Files** on either device. Transfers can resume after a reconnect and can continue while the phone is in the background. |
| Android Share menu | Share a photo, file, link or text from another Android app and choose **PC Power Control**. Files enter the transfer queue. Text and links go to the Windows clipboard. |
| Clipboard | Open **Clipboard** on either device to send copied plain text or links. A Windows-to-Android transfer received in the background waits for you to copy it. |
| Barcode and QR scanning | Enable **Barcode** for a paired phone on Windows. Focus the target field and open **Barcode scanner** on Android. Windows types the code and can append Enter or Tab, then plays a short beep. Android keeps local scan history even when the PC is offline. |
| Media and favorites | Open **Media & apps** on Android for playback, track and volume controls or to launch favorite Windows apps. Add favorites in **Apps & routine** on Windows. |
| Game controller and local co-op | Open **Game controller** on each paired phone. Use **Keyboard** mode for games with keyboard bindings. With ViGEmBus installed on Windows, choose **Xbox controller** on both phones to join as separate players in a game that supports local multiplayer. |
| Quick trackpad | From the connected PC screen, open **PC tools → Quick trackpad**. Swipe to move, tap to click, use two fingers to scroll or right-click, or open **Keyboard** to type. Quick trackpad sends input without streaming the screen. |
| Work routine | In **Apps & routine**, choose the Windows apps to open together. Run the routine by hand or trigger it when Windows opens the app or when a selected phone connects after a fresh launch. |
| Presentation remote | Start and focus the slide show on Windows. Open **Presentation** on Android for previous, next, blank or restore, and a local elapsed timer. |

## Connection and troubleshooting

- The apps discover one another over mDNS and use a paired TLS session on your LAN. Android pins the PC certificate after pairing. In **Paired phones**, Windows can revoke a phone's access. The Android app can forget a saved PC.
- If discovery fails, check that both devices are on the same subnet and your Wi-Fi allows them to reach one another. The default ports are UDP 5353 for discovery and TCP 48731 for connections. Keep firewall rules scoped to the Private profile and local subnet.
- Windows needs an unlocked, interactive session for screen capture and input. Keep the destination field or slide show focused while using those features. Windows may block input to elevated apps when the host runs with standard privileges.
- If an Android transfer is interrupted, reconnect to the same PC and check **Files**. Open Android’s notification to see and manage the live connection.

## Build from source

Use PowerShell on Windows. Install Flutter 3.44.4 with Dart 3.12.2, an Android SDK with JDK 17, Visual Studio with **Desktop development with C++**, and the Rust MSVC toolchain. Run `flutter doctor` to check platform setup. Clone to a short path so MSBuild has room for its intermediate files.

```powershell
git clone https://github.com/MohamedAbdelhamed0/PC-Power-Control-V2.git
cd PC-Power-Control-V2
flutter pub get

Push-Location apps/desktop
flutter build windows --release
Pop-Location

Push-Location apps/mobile
flutter build apk --release --target-platform android-arm64
Pop-Location
```

The Windows build bundles the Rust host automatically. Look for the Windows release under `apps/desktop/build/windows/x64/runner/Release` and the APK under `apps/mobile/build/app/outputs/flutter-apk`.

## How the project is organized

| Directory | Role |
| --- | --- |
| [Android companion](apps/mobile) | Flutter and Riverpod UI, camera and scan history, Android sharing, discovery and secure connection storage |
| [Windows console](apps/desktop) | Flutter and Riverpod UI for hosting, pairing, files, receiver controls and work routines |
| [Windows host](apps/desktop/rust_host) | Rust process for LAN discovery and pairing, screen and audio capture, Windows input, virtual controllers, and file transfers |
| [Shared UI](packages/pc_power_ui) | App theme, typography, components and assets used by both Flutter apps |

The Windows console and Rust host exchange newline-delimited JSON over standard input and output. Android connects to the Rust host directly over the LAN. See the [protocol](docs/protocol.md), [design system](docs/design-system.md), and [development history](docs/development-history.md) for details.

## Tests and releases

Run `./tool/check.ps1` from the root for Rust formatting and tests, Flutter analysis and tests, and paired Android client and Windows host checks. For additional checks, set the corresponding PowerShell environment variable to `'1'` before running the script.

| Variable | What it verifies |
| --- | --- |
| `PC_POWER_VERIFY_PRESENTATION` | Slide controls in a disposable foreground window |
| `PC_POWER_VERIFY_AUDIO` | Capture and muting with a short tone on the default playback device |
| `PC_POWER_VERIFY_GAMEPAD` | Keyboard-mode button presses and release |
| `PC_POWER_VERIFY_COOP` | Two independent XInput controllers and cleanup with ViGEmBus |
| `PC_POWER_VERIFY_TRACKPAD` | Mouse and keyboard input without video |

Run the foreground input checks on an unlocked Windows desktop.

Each [GitHub release](https://github.com/MohamedAbdelhamed0/PC-Power-Control-V2/releases) lists the changes and includes matching Android and Windows downloads.

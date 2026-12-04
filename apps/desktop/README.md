# PC Power Control for Windows

Select **Start hosting** to make the PC discoverable on your local network. Compare the code with the phone and approve the pairing request. The Host screen shows connections and the latest successful test. Use **Paired phones** to revoke a phone's access. **Stop hosting** disconnects active phones.

## Settings

- **Launch at Windows sign-in** adds a shortcut for the current Windows account. The app opens at sign-in with hosting stopped. Turn the setting off to remove the shortcut.
- **Minimize to notification area** keeps the app and any active hosting session running when you minimize the window. Closing the window also hides it while hosting. Look for the PC Power Control icon beside the clock or under the hidden-icons arrow. Click it to reopen the app or right-click it for **Open PC Power Control** and **Exit**. Use **Stop hosting** to end sessions or **Exit** to close the app.

Both settings are off by default and work with standard Windows privileges.

## Share files

Open **Files**, select a paired phone, pick or drop files, and select **Send**. Explorer drag and drop works when the app runs with standard privileges. Use **Pick files** when Windows blocks drag and drop into an administrator window. Files queue when the phone is offline. Windows receives into **Downloads / PC Power Control** by default. You can change the folder or pause automatic receiving on the Files page.

## Remote desktop

While hosting is on, paired phones can view and control a display. The Host screen identifies the phone and display in use. Select **End control** to stop its video and input without stopping hosting. The Windows session must be signed in and unlocked. Windows restricts input into elevated apps and system prompts.

The phone selects Fast, Balanced, or Sharp. The Rust host applies the requested resolution, frame rate, and JPEG quality to the selected monitor and controls when the new stream becomes active.

A paired phone can turn on playback audio from inside the live viewer. It receives the mix from the default Windows playback output. Audio stops when you end control, revoke the phone, or stop hosting. If you change your Windows output device, toggle the phone’s speaker off and back on.

## Quick trackpad

A paired phone can send mouse and keyboard input while you watch the Windows display. Quick trackpad uses the same allowed desktop session, without capturing the screen or forwarding audio. Select **End control** on Windows to release the pointer and stop input.

## Phone game controller

Paired Android phones can use the **Game controller** screen while hosting is active. **Keyboard** sends held keys to the focused Windows game, where you can change the game's bindings to match the phone's mapping. **Xbox controller** uses an existing [ViGEmBus driver](https://github.com/nefarius/ViGEmBus#readme) to present a virtual Xbox 360 controller. The driver is retired and separately installed. Keyboard mode is available without it. Two paired phones can play together in Xbox mode with separate XInput slots. Keyboard mode uses the shared Windows keyboard and occupies the controller session by itself. Windows releases inputs when the phone disconnects, leaves the controller, or stops sending reports. With ViGEmBus installed, set `PC_POWER_VERIFY_GAMEPAD_XBOX=1` before the workspace checks to verify the native controller through XInput. The optional `PC_POWER_VERIFY_COOP=1` test checks two separately paired XInput controllers. The `PC_POWER_VERIFY_TRACKPAD=1` test types into a disposable window through the input-only session. Run the focused host test on an unlocked desktop when checking native input.

## Receive barcodes and QR codes

While hosting, open **Barcode**, choose one paired phone, and select the key to append after each scan. The default is **None**. Choose **Enter** to submit a field or **Tab** to move focus when the target app supports those keys. Select **Turn on receiver**, switch to the destination application, and click the field where the code should be typed. Windows plays a short tone after accepting the keyboard input.

The receiver starts off and turns off when you stop hosting, exit the app, or revoke the selected phone. Use **Turn off receiver** before selecting another phone or changing the suffix. Windows must be unlocked, and the focused app must accept Unicode keyboard input. Elevated targets can block input from a standard-privilege host. If the phone reports partial or unconfirmed delivery, check the destination field before scanning again.

## Favorite apps and work routine

Open **Apps & routine**, select **Add app**, and choose a Start menu shortcut. Use **Browse files** to select a Windows executable or shortcut directly. Check **Include in work routine** for each app that should open together. The routine tries each included app in the order it was added and reports which ones Windows could open.

Choose **Manually**, **When the Windows app opens**, or **When the Android app connects**, then select **Save trigger**. The Windows trigger runs when the console opens, even while hosting is stopped. For the Android trigger, select the paired phone that should start it. The first paired connection from a fresh Android launch can run it once. Use **Run work routine** to run it on demand.

Paired phones can open favorites and send media keys while hosting is active. Only Windows can add or change a favorite. The paths and startup settings stay on the PC.

## Clipboard and Android shares

Copy text in Windows, open **Clipboard**, choose a connected phone, and select **Send clipboard to phone**. The result shows whether the phone copied the text or has it waiting for you to copy. Text sent by a paired phone goes to the Windows clipboard. The clipboard transfer supports plain text and links up to 32 KiB.

Photos and files shared from another Android app arrive through **Files** and use your configured Windows receive folder.

## Presentation remote

Start hosting and open your slide show on Windows. Keep the slide show focused while using **Presentation** on a paired Android phone. The remote sends Left, Right, and B. PowerPoint and LibreOffice Impress use these keys in slide-show mode. [PowerPoint slide-show shortcuts](https://support.microsoft.com/en-gb/accessibility/powerpoint/use-keyboard-shortcuts-to-deliver-powerpoint-presentations?appver=zpp900&helpid=47251&ns=powerpnt&syslcid=2057&uilcid=2057&version=90) · [Impress slide-show shortcuts](https://help.libreoffice.org/latest/en-US/text/simpress/04/01020000.html?DbPAR=CALC&System=WIN)

## Run and build

Install Flutter's Windows desktop prerequisites and Rust with the MSVC toolchain. Run `flutter run -d windows` or `flutter build windows` from this folder. The CMake build compiles the Rust host and installs it beside the Flutter executable. Keep the entire Windows release folder together.

Allow the bundled `pc_power_host.exe` on trusted Private networks. If you configure Windows Defender Firewall manually, limit inbound rules to that executable, the Private profile and LocalSubnet. Discovery uses UDP 5353 and the session uses TCP 48731. The PC can use Ethernet or Wi-Fi as long as it shares the phone's network. A guest network or client isolation can prevent discovery and connections.

The Host page shows whether the app is running with standard or administrator privileges. To restart with administrator access, stop hosting and select **Run as administrator**. Approve the Windows User Account Control prompt, then start hosting again. Windows Firewall rules are configured separately.

## Add a feature

Keep UI features under `lib/features` with domain, controller, data and presentation folders. Flutter uses Riverpod to display the host state and call its actions. Rust owns network, trust and session state. The desktop app and Rust exchange newline-delimited JSON over the child process's standard input and output. Rust diagnostics use standard error.

Follow the [PC Power Control design system](../../docs/design-system.md). Use the shared components inside the existing Windows shell and check both themes, shorter windows, and keyboard navigation.

See the [protocol](../../docs/protocol.md) and run the [workspace checks](../../README.md) before changing host behavior.

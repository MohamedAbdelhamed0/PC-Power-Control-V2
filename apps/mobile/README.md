# PC Power Control for Android

The connected PC screen groups its tools in one place. Open **Control PC** for the live desktop, or choose a tool from **PC tools**. Find your current connection and the local scanner under **Nearby PCs**.

The phone lists Windows hosts on the local network. Tap a PC, compare the eight-digit code displayed on both devices and confirm the match. Approve the request on Windows. Once connected, use **Test connection** to measure the round trip. Paired PCs reconnect with a tap. **Forget PC** removes the saved trust and credential for that PC.

## Control a PC

Open a paired PC and select **Control PC**. Use **Screen** to choose a monitor, **Mode** to switch between direct touch and trackpad, and **Keyboard** to open the Android keyboard manually. Pinch to zoom, move the viewport with two fingers, and use **Fit** to reset. **Mouse tools** includes right-click, drag, and scroll. Returning from the viewer or backgrounding the app ends control.

The **Stream quality** button offers **Fast** for responsiveness, **Balanced** for everyday use, and **Sharp** for small text and detail. The session starts in Balanced. Portrait places the compact controls above the screen. Landscape moves them to a side rail so video can use the full available height.

While viewing the PC, tap the speaker to turn on **PC audio**. Use your phone’s media volume buttons to adjust playback. Tap the speaker again to mute the phone while keeping the live view open. Audio stops when you leave the viewer or background the app. If the speaker is unavailable, update PC Power Control on Windows.

Use **Keyboard shortcuts** for navigation keys, Copy, Paste, Undo, Select all, app switching, and Task Manager. **Mouse tools** includes middle-click and double-click when the PC supports them.

## Use Quick trackpad

Choose **Quick trackpad** on the connected PC. Swipe with one finger to move the mouse, tap to click, swipe with two fingers to scroll, or tap with two fingers to right-click. Use **Keyboard** to type, **Choose screen** for another monitor, and **Mouse tools** for drag or additional clicks. Look at the Windows display while using these controls.

## Play with the phone controller

Open a paired PC and select **Game controller**. Choose **Keyboard** for games that accept keyboard bindings or **Xbox controller** when the PC already has ViGEmBus installed. Landscape places both sticks and the button groups side by side. The keyboard mapping is available from the keyboard icon while connected. Focus the game on Windows before playing. Leaving the screen or disconnecting releases the controller inputs. For local co-op, pair both phones with the same PC, choose **Xbox controller** on both and connect. Each phone shows its own Windows player number when available. Start a local multiplayer mode in the game and join using both controllers.

## Share files and stay connected

Open **Files** from a connected PC. Pick one or more files with the Android picker and select **Send**. Incoming files from paired PCs save automatically to **Downloads / PC Power Control** on Android 10 and newer. Choose a folder on older Android versions. You can change the folder or pause automatic receiving. Files are transferred in chunks, and an interrupted transfer keeps its partial data for reconnecting. The Android app uses temporary storage when preparing outgoing files and publishing downloads.

The connection stays active when you leave the screen, switch apps, or lock the phone. Use the notification to see the connection or transfer progress, cancel a transfer, or disconnect. The app retries the same PC after a network drop. If Android stops the background service, open the app to resume. The remote desktop viewer ends when it goes to the background, so new screen control remains a deliberate action.

## Scan barcodes and QR codes

Open a paired PC and select **Barcode scanner**, then **Open camera**. Grant Camera permission and point at one QR code or barcode. After each capture, select **Scan next code** to open the camera for the next item. Holding the same code in view produces one entry per camera opening. Common retail and inventory formats include EAN-8, EAN-13, UPC-A, UPC-E, Code 39, Code 93, Code 128, Codabar and ITF.

On Windows, turn on the receiver for this phone and click the destination field before scanning. Open the scanner from **Nearby PCs** to scan locally without selecting a computer. **Scan history** shows the original value, format, time, PC where applicable, and result. History lives in Android app storage and survives app restarts, including when the PC is offline or rejects the scan. Delivery requires text of up to 4,000 UTF-8 bytes with no control characters. Scans with uncertain delivery stay in history without resending. Check the field on Windows before scanning the same code again.

In the camera view, center the code in the frame and turn on the flashlight when needed. In **Scan history**, search by code text, format, or PC name. Use **Copy code** to put the full value on your clipboard.

If you denied camera access, allow **Camera** for PC Power Control in Android Settings and select **Try again** when you return.

## Media and favorite apps

Open a paired PC and select **Media & apps**. Use **Play / pause**, **Previous**, **Next**, **Volume −**, **Volume +**, and **Mute** to control the Windows player and volume. The active Windows player decides which playback controls it supports.

Tap a favorite to open it on the PC, or select **Run work routine** to open all included apps. Add favorites and choose what goes into the routine on Windows. If the PC uses the Android startup trigger for this phone, the routine runs on the first connection after a fresh app launch.

## Share from another Android app

Choose **PC Power Control** from the Android Share menu. Review the items, select a paired PC, and tap **Send to PC**. Shared photos and files are copied to the transfer queue before upload so the transfer can continue after the source app closes. Follow their progress in **Files**. Shared links and text go to the Windows clipboard.

## Send and receive clipboard text

Copy text in Android, open a paired PC, and select **Clipboard → Send clipboard to PC**. Text can contain up to 32 KiB of plain UTF-8. The phone copies a Windows clipboard message immediately while PC Power Control is visible. If it arrives in the background, return to the app and select **Copy on phone**.

## Present slides

Start the slide show on Windows and leave it focused. On Android, open the paired PC and select **Presentation**. Use **Previous** and **Next slide** to navigate. Use **Blank / show slide** to hide the current slide, then tap it again to restore the slide. The elapsed timer starts, pauses, resumes, and resets on the phone. It continues while the presentation screen stays open during a PC reconnect.

## Run and build

Install Flutter and an Android SDK and connect an Android phone with USB debugging. From this folder run `flutter run`. Use `flutter build apk --release --target-platform android-arm64` to build a test APK for an ARM64 phone. The project uses the debug signing key for local installation. The two devices need to share a local network that allows device-to-device traffic and multicast discovery.

## Add a feature

Keep mobile features under `lib/features` with domain models and repository interfaces, Riverpod controllers, data adapters and presentation widgets. Register routes in the mobile GoRouter and use the theme from `pc_power_ui`. Android's `NsdManager` feeds discovery events through a Flutter platform channel. The connection feature owns the TLS socket and secure credential storage.

Follow the [PC Power Control design system](../../docs/design-system.md). Use the shared components in a scrollable single column and check the feature in both themes on a phone-sized display.

See the [protocol](../../docs/protocol.md) before changing connection behavior. Run the [workspace checks](../../README.md) and test discovery and pairing with a Windows host for network changes.

# PC Power Control design system

Android and Windows share one visual identity. Import `package:pc_power_ui/pc_power_ui.dart` in both apps and build feature screens with its theme and components. [Theme source](../packages/pc_power_ui/lib/src/theme.dart) · [Public UI exports](../packages/pc_power_ui/lib/pc_power_ui.dart)

## Brand and theme

Use `PcPowerWordmark` in app headers and `PcPowerMark` where a standalone mark fits. The mint signal trace on ink is the app mark and the source for both launcher icons. The PC-to-phone circuit illustration belongs in `SignalPanel`, where it reflects the connection or discovery state. [Signal mark](../packages/pc_power_ui/assets/pc_power_mark.png) · [Brand widgets](../packages/pc_power_ui/lib/src/brand.dart)

Apply `PcPowerTheme.light` and `PcPowerTheme.dark` at the app level and follow the system theme. Read roles through `Theme.of(context).colorScheme` in feature screens. Keep palette changes in `PcPowerTheme`. The reference values below describe the current build.

| Role | Light | Dark |
| --- | --- | --- |
| App background · `surface` | `#F4F5EF` | `#101B19` |
| Card background · `surfaceContainerLow` | `#FFFFFF` | `#192824` |
| Primary action · `primary` | `#00614E` | `#9BF2CC` |
| Accent fill · `primaryContainer` | `#D6F3E7` | `#1D463B` |
| Body text · `onSurface` | `#172B25` | `#E8F2EB` |
| Supporting text · `onSurfaceVariant` | `#465F55` | `#B9CCC3` |
| Card border · `outlineVariant` | `#CDDAD1` | `#344A42` |

The signal panel uses ink `#102522` in both themes, with mint `#9BF2CC` for an active signal.

## Type, spacing, and shape

- Use Space Grotesk through the shared `TextTheme`. Use `displaySmall` at 44 logical pixels for wide signal panels, `headlineLarge` at 34 for compact panels, and `headlineSmall` at 24 for section headings. Use `titleMedium` for device and row titles, `bodyMedium` for guidance, and `labelLarge` for actions.
- Use `PcPowerTheme.mono` for pairing codes, compact status labels, and measured values such as round-trip time. Display the eight-digit pairing code in two groups of four, using `PairingCode` or `PairingPanel`.
- Follow the shared component spacing. Common gaps are 8–12 between related items and 16–24 between groups. The current system uses 24 for signal panel corners, 20 for cards, 12 for buttons and icon wells, and 8 for status labels. Preserve the shared 48 logical pixel minimum height for filled and outlined buttons.

## Components and layouts

| Need | Use |
| --- | --- |
| Product header | `PcPowerWordmark` |
| Main hosting or discovery panel | `SignalPanel` |
| Section or content card | `SectionTitle` and `PcPanel` |
| PC or phone row | `DeviceTile` with an icon, a name, and helpful detail |
| Connection, hosting, or pairing state | `StatusLabel` with an icon and visible text |
| Code and approval choices | `PairingPanel` with the actions for that device |
| Empty or unavailable view | `EmptyPanel` with a short explanation and a next action where available |

- On Android, use a scrollable single column like **Nearby PCs** and the connection screen. Keep the main action easy to reach and allow labels to wrap on narrow screens and at larger text sizes.
- In the remote viewer, keep the screen as the main surface. Use icon controls with descriptive tooltips in a horizontal toolbar in portrait and a scrollable side rail in landscape. Keep secondary choices inside menus.
- On Windows, fit features into the existing navigation rail and centered content area. The rail expands from a window width of 1040 logical pixels, and the current content column is capped at 960. `SignalPanel` places the circuit illustration beside the copy at a panel width of 580 or more and below it at narrower widths.
- Keep the same labels and meanings for shared states. A filled button identifies the main action. Outlined or text buttons support actions such as **Cancel**, **Disconnect**, and **Decline**. Use the theme’s error roles and clear text for failures or actions that remove access.

[Shared component source](../packages/pc_power_ui/lib/src/components.dart) · [Android discovery screen](../apps/mobile/lib/features/discovery/presentation/nearby_page.dart) · [Windows host screen](../apps/desktop/lib/features/host/presentation/host_pages.dart)

## Add and verify a feature

1. Start with the shared components. If a new pattern belongs on both platforms, add it to `pc_power_ui` and adapt its placement in each app.
2. Cover the states the feature can show, including loading, empty, unavailable, and error states where applicable. Explain what the user can do in each state.
3. Inspect the changed views in light and dark on Android and Windows. Check narrow layouts, text scaling, touch targets, keyboard focus on Windows, and visible labels for status. The shared tests check a 4.5-to-1 contrast ratio for key text and action pairs.
4. Run `./tool/check.ps1` for code changes. If the change adds or updates shared fonts or images, verify the packaged apps render them. An incremental Windows build can retain an older asset bundle.

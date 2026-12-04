# PC Power Control workspace

- Android and Windows are sibling Flutter apps. Use the shared UI package for shared styles. Keep platform data access in data adapters and keep connection logic out of widgets.
- For any feature with UI, follow the [PC Power Control design system](docs/design-system.md). Reuse its theme and components, and put shared visual patterns in `pc_power_ui`.
- Read the [development history](docs/development-history.md) to orient yourself. Add an entry when a change introduces a feature or changes how a feature works across the apps.
- For every change, trace its effect through the other app, shared UI and relevant protocol or process boundary. Update affected guides and report what you verified.
- Run `./tool/check.ps1` for code changes. For shared visual changes, check both apps in light and dark. For discovery, pairing and session changes, run the LAN flow when devices are available. Use the `check-pc-power-change` skill for work that crosses an app boundary.

---
name: check-pc-power-change
description: Trace and verify PC Power Control changes that cross the Android app, Windows Flutter app, shared theme, Rust host or LAN protocol.
---

Read the root AGENTS.md. Trace the changed route, theme token, controller action or message to its consumers before editing. Read the relevant app guide and consult docs/protocol.md for discovery, host IPC and WebSocket behavior.

- Shared UI changes should use pc_power_ui and be checked in both apps in light and dark.
- For wire changes, check both codecs against the same fixtures. Keep additive v1 fields optional and exercise the changed failure path.
- Use tool/check.ps1 for automated verification. For LAN changes, use the Android and Windows builds on the same network and follow the pairing and connection flow in the app guides.
- Report which app behaviors were affected, which checks ran and any device-dependent checks still pending.

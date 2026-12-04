# File sharing and persistent connections

Windows and Android will send files in both directions over the paired LAN session. Windows offers multi-file pick and Explorer drag and drop. Android opens the system picker. Both auto-receive from paired devices by default, offer a receiving switch and destination settings, and show progress and cancellation. The default destination is Downloads/PC Power Control.

The Rust host owns Windows file operations and the transfer queue. File bytes travel on a separate authenticated stream on the existing TLS port, with bounded chunks, verified resumable offsets, checksums, no overwrites, and no app-level size cap. Files are published only after verification. Interrupted files survive reconnection and restart, and cancelled, revoked and expired partials are cleaned up.

Android keeps its chosen connection running under a foreground service with a notification and Disconnect action, and reconnects to the same authenticated host after network loss. Pending transfers survive reopening if Android stops the service. The desktop viewer ends when backgrounded, preserving the paired connection. Windows hides to the notification area when closed while hosting, with explicit tray Exit.

Verify both directions with different file types and sizes, network interruption, revoked pairing, screen lock, tray behavior, and the existing remote control flow. Update the app guides, protocol and development history as the implementation lands.

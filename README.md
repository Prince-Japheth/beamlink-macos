# KDE Online — macOS

End-to-end encrypted, zero-database-storage KDE Connect companion for macOS, powered by **Supabase Realtime Broadcast + Presence** over TLS WebSockets (`wss://`).

## Quick Start

1. Copy `Config/supabase.example.json` to `Config/supabase.local.json` and fill in your Supabase project URL and publishable key (never committed to Git).
2. Build & run unit tests: `swift test`
3. Bundle the menu bar app: `./scripts/bundle_app.sh`
4. Open `dist/KDEOnline.app` and pair with the Android app using the QR code or `KDE1-...` pairing code.


# BeamLink — macOS

![BeamLink — Mac ↔ Android. Anywhere. Zero cloud storage.](docs/banner.jpg)

**End-to-end encrypted, zero-storage cross-device clipboard, media, ping, and screen-sharing bridge for macOS**, powered by **Supabase Realtime Broadcast & Presence** over TLS WebSockets (`wss://`) and peer-to-peer **WebRTC**. Sync text, screenshots, images, videos, and files — or mirror and control screens both ways — across **any network** with no shared Wi-Fi, no database persistence, and no plaintext leaving your devices.

> Inspired by KDE Connect, built from scratch as an independent project for cross-network E2EE sync.

## Repositories

BeamLink consists of two companion repositories that work together:

| Platform | Repository |
| :--- | :--- |
| **macOS** *(this repo)* | [Prince-Japheth/beamlink-macos](https://github.com/Prince-Japheth/beamlink-macos) |
| **Android** *(companion)* | [Prince-Japheth/beamlink-android](https://github.com/Prince-Japheth/beamlink-android) |

---

## Features

- **Works Over Any Network** — Ephemeral Phoenix v1.0.0 WebSocket relay via Supabase Realtime; zero Postgres tables and zero Supabase Storage buckets.
- **Zero-Knowledge E2EE (`v1`)** — 256-bit random master secret (`BL1-...` QR pairing code). HKDF-SHA256 derives an opaque channel topic, AES-256-GCM encryption key, HMAC auth key, and visual fingerprint. Every message and binary chunk binds metadata in GCM Additional Authenticated Data (AAD) and passes a bounded 5-minute replay guard.
- **Memory-Efficient Streaming Transfers** — Images, videos, and files stream in **96 KB raw encrypted chunks** directly from disk via `FileHandle` with ACK-based selective retransmission, live progress notifications (with graceful cancellation), and SHA-256 verification before placement on `NSPasteboard`.
- **Two-Way HD WebRTC Screen Share & Remote Control** — Share your Mac screen and system audio (`ScreenCaptureKit`) to Android, or view and control your Android screen on Mac (`CGEvent` / Android Accessibility). SDP tuning prioritizes hardware **H.264** (`b=AS:` + `x-google-*-bitrate`), applies `MAINTAIN_RESOLUTION`, silence-gates idle PCM audio, and renders on Retina Metal surfaces (`RTCMTLNSVideoView`).
- **Two-Way Camera & Mic (with System-Wide Mac Virtual Mic)** — Use your phone's mic as **`BeamLink Phone Mic`** inside Zoom, Google Meet, FaceTime, and Discord via a bundled universal (`arm64` + `x86_64`) CoreAudio HAL `AudioServerPlugIn` with 1-click installation. Stream your phone's camera to Mac over WebRTC with a built-in loopback MJPEG server (`http://127.0.0.1:47470/`) for OBS Virtual Camera or a chrome-free pop-out window, or stream your Mac's camera/mic to your phone. Separate **Camera + Mic**, **Camera Only**, and **Mic Only** controls and a built-in first-time walkthrough are included.
- **Continuous Device Ping** — Ring your Mac or Android device continuously until stopped from the notification action or menu bar popover.
- **Finder Integration & Native UX** — Right-click files or text in Finder (**Services → Send File via BeamLink / Send Text via BeamLink**), custom Downloads folder picker, Keychain credential storage, concealed-clipboard protection, Launch at Login, and automatic seasonal icons (`Assets.car` + `AppIcon.icns`).

---

## Modular Architecture (Swift 6 / SwiftPM)

```text
Sources/
├── BeamCore/        # Config, HKDF-SHA256, AES-256-GCM, ReplayGuard, WireModels, SdpVideoTuning, PathSanitizer, ChurchYear
├── BeamRealtime/    # Phoenix WebSocket client, 96 KB ChunkStreamSender/Receiver, SyncEngine
├── BeamPlatform/        # KeychainStore, ClipboardMonitor/Writer, ScreenShare (ScreenCaptureKit, WebRTC, CGEvent), CameraMic (VirtualMicRouter, LocalMjpegCameraServer), Notifications, Icons, System
├── BeamLinkMicDriver/   # Universal (arm64 + x86_64) CoreAudio HAL AudioServerPlugIn ("BeamLink Phone Mic")
└── BeamLinkApp/         # SwiftUI MenuBarExtra popover, Pairing, Settings, CameraMicView, ScreenShareViewerWindow, AppViewModel
Tests/
├── BeamCoreTests/       # Cross-platform HKDF/AES-GCM vectors (shared with Android), PathSanitizer, SdpVideoTuning
└── BeamRealtimeTests/   # Out-of-order chunk reassembly, ACK retransmit & SHA-256 verification
```

---

## Setup Guide

### 1. Prerequisites
- **macOS 14.0+** (Sonoma or newer)
- **Xcode** (with Swift 6 toolchain and `actool`)
- A free **Supabase** project (no database tables or Storage buckets required — only **Project URL** and **Publishable / Anon Key** for Realtime Broadcast & Presence)
- The companion [BeamLink Android app](https://github.com/Prince-Japheth/beamlink-android)

### 2. Configure Supabase
Create a local config file (gitignored so secrets are never committed):

```bash
cp Config/supabase.example.json Config/supabase.local.json
```

Fill in your project details in `Config/supabase.local.json`:

```json
{
  "supabaseUrl": "https://YOUR_PROJECT_REF.supabase.co",
  "publishableKey": "YOUR_SUPABASE_PUBLISHABLE_KEY"
}
```

*(Alternatively, enter your Supabase URL and key later inside the app under **Pairing & Settings → Settings**.)*

### 3. Test, Build & Install

```bash
swift test
./scripts/bundle_app.sh
rm -rf /Applications/BeamLink.app && cp -R dist/BeamLink.app /Applications/BeamLink.app
open /Applications/BeamLink.app
```

> **Tip for persistent permissions:** `scripts/bundle_app.sh` automatically signs `BeamLink.app` with a code-signing certificate named `BeamLink Local Dev` if one exists in your login keychain (falling back to ad-hoc signing otherwise). Using a persistent local signing identity ensures macOS **Screen & System Audio Recording** and **Accessibility** grants survive rebuilds.

### 4. Pair with Android
1. Click the **BeamLink** icon in your menu bar → **Pairing & Settings**.
2. Open [BeamLink Android](https://github.com/Prince-Japheth/beamlink-android) and either **scan the QR code** or paste the `BL1-...` pairing code.
3. Confirm both devices show the same 8-character key fingerprint and **Online** status.

### 5. Grant macOS Permissions (One-Time)
- **Screen & System Audio Recording:** Required to share your Mac screen to Android (**System Settings → Privacy & Security → Screen & System Audio Recording → BeamLink**). If missing when Android requests your screen, BeamLink automatically opens this settings pane.
- **Accessibility:** Required for Android → Mac remote mouse/keyboard control (**System Settings → Privacy & Security → Accessibility → BeamLink**).

---

## How to Use

- **Auto-Sync Clipboard:** Toggle **Auto-sync clipboard** in the menu bar popover to sync copied text/images automatically between devices.
- **Send Clipboard / Send File:** Use the **Send Clipboard** and **Send File** buttons in the popover, or right-click any file/text in Finder → **Services → Send File via BeamLink** / **Send Text via BeamLink**.
- **Two-Way Screen Share:**
  - Click **Share Mac Screen** to stream your Mac display + system audio to Android (landscape viewer with touch, drag, right-click, and keyboard controls).
  - Click **Request Android Screen** to view and control your Android phone in a phone-proportioned window with Back/Home/Recents, trackpad scroll, and Mute/Stop controls.
  - For restrictive NATs/cellular networks where direct P2P cannot connect, configure an optional **TURN server** under **Settings**.
  - **OS Limitations:** Screen share pauses when either device sleeps or locks, remote control is blocked on lock screens, macOS suspends capture with the lid closed unless an external/virtual display is active, Android blanks `FLAG_SECURE` (banking/DRM/password) apps, and Android 14+ requires tapping **Start now** for each share.
- **Camera & Mic (First-Time Tour Built In):**
  - Open **BeamLink › Pairing & Settings › Camera & Mic** to see the 3-step quick tour (replay anytime with **Guide**).
  - **Phone Mic → Mac:** Click **Enable Mac Virtual Mic** and enter your Mac password once to install **`BeamLink Phone Mic`** into `/Library/Audio/Plug-Ins/HAL/`. Select it as your microphone in Zoom, Google Meet, FaceTime, Discord, or System Settings › Sound.
  - **Phone Camera → Mac:** Click **Copy OBS URL**, add a **Browser Source** in OBS pointing to `http://127.0.0.1:47470/`, and click **Start Virtual Camera** — or click **Pop-Out Clean Window** for a borderless feed. *(macOS 14.1+ removed legacy DAL webcam plugins; system-wide virtual cameras require either OBS Virtual Camera or a paid Apple Developer-signed `CMIOExtension`.)*
  - **Mac → Phone:** Choose **Camera + Mic**, **Camera Only**, or **Mic Only** to stream live to your paired Android device.
- **Ping / Ring Device:** Click the bell icon next to a paired device to ring it continuously until stopped from the notification action or banner.
- **Custom Downloads Folder:** Open **Pairing & Settings → Settings** → **Choose…** to change where incoming files are saved (defaults to `~/Downloads/BeamLink/`).
- **Launch at Login:** Enable **Launch at Login** in **Settings** so BeamLink starts automatically on reboot.

---

## Security Practices

- **No Secrets in Source Control** — Credentials load from gitignored `Config/supabase.local.json` or macOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
- **Strict TLS** — Only `wss://` Realtime endpoints are accepted.
- **Concealed Clipboard Protection** — Ignores `ConcealedType`, `TransientType`, `AutoGeneratedType`, and `1Password` pasteboard entries.
- **Path Traversal Guard** — Sanitizes all incoming filenames (strips separators, `..`, null bytes, control chars) before writing to disk.
- **Cross-Platform Test Vectors** — Byte-for-byte HKDF-SHA256 and AES-256-GCM compatibility verified between Swift `CryptoKit` (`BeamCoreTests`) and Kotlin JCA (`:core-protocol:test`).

---

## License & All Rights Reserved

**Copyright © 2026 Japheth Jerry ([Prince-Japheth](https://github.com/Prince-Japheth)). All Rights Reserved.**

> Required Notice: Copyright (c) 2026 Japheth Jerry (https://github.com/Prince-Japheth). All Rights Reserved.

This software is licensed for **noncommercial use only** under the [PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0). See [LICENSE](./LICENSE) for the full terms.

All commercial rights are expressly reserved by the copyright holder. For commercial licensing inquiries, contact [princejaphethjj@gmail.com](mailto:princejaphethjj@gmail.com).

## Companion Apps
- [**BeamClip**](https://github.com/Prince-Japheth/beamclip) — Standalone macOS menu bar clipboard manager (Maccy-inspired) with pinning and on-device Vision OCR search.
- [**beamlink-android**](https://github.com/Prince-Japheth/beamlink-android) — Companion Android app for BeamLink.

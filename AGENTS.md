# Vesper (working title) — Agent Instructions

## What it is
Self-hosted music and music-video player for **macOS** (native SwiftUI) and **Android** (Expo React Native + `bun`). Streams audio, switches seamlessly to online HLS H.264 music videos at the same timestamp, and downloads original audio for full offline playback.

Working title **Vesper** is kept in a single brand configuration constant (`config/brand.json`, `macos/Sources/VesperCore/Config/AppBrand.swift`, `mobile/src/config/brand.ts`) so renaming is a one-line change.

## Where it runs
- **Server:** Jellyfin 12 on the Umbrel (`http://192.168.0.22:8096` LAN, `http://100.79.4.107:8096` Tailscale — LAN/Tailscale only, never public). Navidrome (`:4533`) is unused.
- **Umbrel ingest:** `~/vesper/ingest_youtube_audio.py` extracts audio from SD card (`UUID 6331-6232`, `jellyfin/music-videos`, located dynamically via `lsblk`/marker) + `~/umbrel/home/Downloads/metube` into `~/umbrel/home/Downloads/music/YouTube` (`/downloads/music/YouTube` in Jellyfin).
- **macOS app:** `/Applications/Vesper.app` (`com.atelierastra.vesper`), installed via `./macos/Scripts/build_app.sh install`.
- **Android app:** Expo APK (`com.atelierastra.vesper`), built via `./mobile/build-apk.sh` and uploaded to Umbrel `/Home/APKs/vesper.apk`.

## Stack
- **Ingest (Phase 0):** Python 3 stdlib + `ffmpeg`/`ffprobe` on Umbrel.
- **macOS (`macos/`):** Swift 6 strict concurrency, SwiftUI, macOS 14+, `AVFoundation` (`AVQueuePlayer` gapless audio + `AVPlayer` HLS video), `MediaPlayer` (`MPRemoteCommandCenter` + `MPNowPlayingInfoCenter`), `MenuBarExtra` mini player, native `SQLite3`, macOS Keychain (`Security`), zero external SPM dependencies.
- **Android (`mobile/`):** Expo (React Native) with `bun` (`bun x --bun`), `react-native-track-player`, `expo-sqlite`, `expo-file-system`, `expo-secure-store`, `expo-video`.

## Layout
- `config/brand.json` — single source of truth for app name, bundle ID, LAN/Tailscale URLs, storage cap default (10 GB).
- `scripts/ingest_youtube_audio.py` — Umbrel Phase 0 audio extractor (dynamic SD card lookup by UUID, free-space guard, `comment=yt:<id>` from MeTube `.metube/completed.json`, embedded cover frame, atomic `.part` writes).
- `macos/Sources/VesperCore/` — `MusicServer` protocol, `JellyfinMusicServer`, `MockMusicServer` (with embedded Range-capable HTTP server + synthesized WAV audio), `LocalDatabase` (SQLite3), `DownloadManager` (HTTP Range `.part` resume + LRU storage cap), `PlaybackEngine`, `KeychainStore`.
- `macos/Sources/Vesper/` — SwiftUI views (`LoginView`, `MainView`, `MenuBarPlayerView`, `Theme`), `VesperStore`, `VesperApp` (with `--export-screenshots <dir>`).
- `macos/Scripts/build_app.sh` — Release build, Retina icon generation, codesign, optional `install` to `/Applications/Vesper.app`.
- `mobile/src/` — matching TypeScript `MusicServer` (`JellyfinMusicServer` + `MockMusicServer`), `LocalDatabase` (`expo-sqlite` / `bun:sqlite` adapter), `DownloadManager` (Range `.part` resume + LRU cap), `credentialStore` (`expo-secure-store`), `playbackService` (`react-native-track-player`).
- `mobile/App.tsx`, `mobile/index.ts`, `mobile/build-apk.sh`.
- `docs/decisions/` — project decision records (`0001`–`0004`).
- `OPEN.md` — open threads and remaining live-Jellyfin verification checks.

## Run & test
### macOS
```bash
cd macos
CLANG_MODULE_CACHE_PATH=/tmp/vesper-module-cache SWIFTPM_MODULECACHE_OVERRIDE=/tmp/vesper-module-cache swift test
./Scripts/build_app.sh
./Scripts/build_app.sh install
./build/Vesper.app/Contents/MacOS/Vesper --export-screenshots ../docs/screenshots
```
### Android (Expo + bun)
```bash
cd mobile
bun install
./node_modules/.bin/tsc --noEmit
bun test
./build-apk.sh          # builds release APK
./build-apk.sh upload   # builds and uploads to Umbrel /Home/APKs/vesper.apk
```
### Umbrel Ingest
```bash
ssh umbrel@umbrel.local "python3 -u ~/vesper/ingest_youtube_audio.py --dry-run --limit 10"
ssh umbrel@umbrel.local "python3 -u ~/vesper/ingest_youtube_audio.py"
```

## Conventions
- One git worktree per task (`../vesper-wt/<task>`), never switch branches in main checkout (decision 0001).
- All server calls go through `MusicServer` only — never call Jellyfin endpoints directly from UI or storage layers.
- Always use project-local JS binaries (`./node_modules/.bin/tsc`, `bun x --bun`), never bare `npx`/`bunx`.
- Never print, copy, or commit secrets (`~/monitoring/jellyfin.env` is read in place only).
- Never delete source music videos on the SD card or re-encode them.

## Gotchas
- **macOS AVFoundation stalls on Ogg `.opus`:** Verified 2026-12-11 — `AVPlayer` reaches `readyToPlay` on `.opus` but stays frozen at `rate=0.0, t=0.00s`. Phase 0 ingest defaults to `--opus-mode aac` (AAC 128k `.m4a` for Opus/EAC3 streams, stream-copy `-c:a copy` for the 410 AAC files). See [decision 0002](docs/decisions/0002-opus-to-aac-ingest.md).
- **SD card mount suffix changes across reboots:** Never hard-code `Untitled (2)`; locate dynamically by UUID (`6331-6232`) or `*/jellyfin/music-videos` marker.
- **Jellyfin album cover collapsing:** Setting `album = "<Title> (Single)"` per YouTube track prevents Jellyfin from collapsing all ~411 covers onto one shared `"YouTube"` album thumbnail.
- **Jellyfin 12.4.0 auth parameter casing (`ApiKey` + `Authorization` header):** Jellyfin 12.4.0's `CustomAuthenticationHandler` ignores lowercase `?api_key=` on `/Audio/{id}/universal` and `/Items/{id}/Download` (returning `401 Unauthorized`). Always send PascalCase `?ApiKey=<token>` AND the `Authorization: MediaBrowser ..., Token="<token>"` HTTP header (via `AVURLAssetHTTPHeaderFieldsKey` on macOS and `headers` on Android `TrackPlayer`/`expo-video`/`fetch`).
- **Android 9+ blocks cleartext HTTP by default:** `mobile/app.config.js` sets `android:usesCleartextTraffic="true"` via `@expo/config-plugins` so LAN (`http://192.168.0.22:8096`) and Tailscale (`http://100.79.4.107:8096`) Jellyfin URLs work without HTTPS. `mobile/build-apk.sh` asserts this attribute with `aapt2` on every build.
- **macOS SwiftUI performance with 500+ tracks:** Never run a 30fps `TimelineView` behind the main window or observe `PlaybackEngine` directly inside `MainView` (0.25s time ticks would re-diff the entire track list). Keep `VesperBackdropView` GPU-cached via `.drawingGroup()`, use `LazyVStack` for tracks/queue/artists, precompute `tracksByAlbumId` in `VesperStore`, and isolate `@ObservedObject var playback` to leaf subviews (`TransportDockView`, `StageHorologyView`, `HeroSpotlightCardView`, `LyricsDrawerView`, `QueueDrawerView`).
- **SwiftUI `ImageRenderer` vs AppKit controls:** Use `NSWindow` + `NSHostingView` + `bitmapImageRepForCachingDisplay` (already wired in `--export-screenshots`) so `NavigationSplitView`, `Slider`, and `TextField` render faithfully.

## Decisions
- [0001 — Single `MusicServer` interface backed by Jellyfin](docs/decisions/0001-music-server-interface.md)
- [0002 — Transcode Opus and non-AAC streams to AAC 128k during Phase 0 ingest](docs/decisions/0002-opus-to-aac-ingest.md)
- [0003 — Local SQLite mirror, Range-resumable `.part` downloads, LRU cap, and LWW outbox](docs/decisions/0003-offline-storage-and-outbox.md)
- [0004 — Keep working title in a single brand config constant](docs/decisions/0004-single-brand-constant.md)

## Current state (2026-12-11, v1.0.1)
- **Phase 0 Umbrel ingest complete:** **411/411** `.m4a` tracks (1.7 GB total, 0 errors) extracted into `/home/umbrel/umbrel/home/Downloads/music/YouTube` with `comment=yt:<id>` and embedded 800px JPEG cover frames; SD card `rsync` finished (61.4 GB free on internal SSD).
- **Live Jellyfin 12.4.0 verified:** Server (`astra`) is reachable on LAN `http://192.168.0.22:8096`; all 14 Jellyfin endpoints verified against live `/api-docs/openapi.json`.
- **macOS Desktop client (`/Applications/Vesper.app`, v1.0.1):** Atelier Astra Liquid Glass & Horology UI, **Local LAN + Tailscale auto-failover config** (`Auto (LAN -> Tailscale)`, `LAN Only`, `Tailscale Only`, live **Test Both**), 2.5s fast ping timeout with underlying error details, `NSLocalNetworkUsageDescription`, automatic Mock-library wipe on real Jellyfin login, 5/5 Swift tests passing, visually verified via Retina renders (`docs/screenshots/01`–`05`).
- **Android adaptive Phone + Tablet APK (`/Home/APKs/vesper.apk`, v1.0.1, `arm64-v8a` + `x86_64`):** Built cleanly with `mobile/build-apk.sh upload`, `android:usesCleartextTraffic="true"` verified via `aapt2`, 3s ping timeout + real error reporting, Mock-library wipe on real login, Ionicons + `react-native-safe-area-context` + LAN/Tailscale auto-failover config, adaptive Phone (<720dp) + 3-pane Tablet Studio (>=720dp), 4/4 `bun test` passing, visually verified live on both `Medium_Phone_API_36.1` and `foldable_4_3` (2688x2016) emulators (`docs/screenshots/05`–`08`).
- Waiting on Jellyfin libraries (**Music** `/downloads/music/YouTube` + **Music Videos**) to be added in Jellyfin Dashboard (or API key placed in `~/monitoring/jellyfin.env`) for live library sync and 4K hardware-transcode CPU verification.

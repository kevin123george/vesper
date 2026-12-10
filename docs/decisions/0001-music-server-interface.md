# 0001. Single `MusicServer` interface backed by Jellyfin

- **Status:** Accepted
- **Date:** 2026-12-11

## Context
Vesper streams audio, streams H.264 HLS music videos online, and downloads original audio files for offline playback on macOS (SwiftUI) and Android (Expo React Native). Today, Jellyfin 12 on the Umbrel (`:8096`, LAN `192.168.0.22` + Tailscale `100.79.4.107`) serves both audio and video, while Navidrome is left unused. In the future, a custom server may replace Jellyfin.

## Decision
All client features talk exclusively to a single `MusicServer` protocol/interface (`ping`, `login`, `library`, `audioURL`, `videoURL`, `downloadURL`, `coverURL`, `lyrics`, `playlists`, `sync`). Two implementations ship in both clients:
1. `JellyfinMusicServer` — calls the verified Jellyfin endpoints (`GET /System/Info/Public`, `POST /Users/AuthenticateByName`, `GET /Items`, `GET /Audio/{id}/universal`, `GET /Videos/{id}/master.m3u8`, `GET /Items/{id}/Download`, `GET /Items/{id}/Images/Primary`, `POST/DELETE /Playlists`, `POST/DELETE /UserFavoriteItems`, `POST /Sessions/Playing*`, `GET /Audio/{id}/Lyrics`).
2. `MockMusicServer` — deterministic in-process + local-asset mock server for offline/pre-API development, automated verification, and UI rendering checks.

Audio tracks and music videos are paired by `comment=yt:<youtube_id>` embedded in the audio file metadata, with exact base-filename stem matching as fallback.

## Consequences
- Replacing Jellyfin later requires implementing one adapter class per client with zero UI or persistence rewrites.
- Full end-to-end client development and automated tests run without requiring a live Jellyfin API key.

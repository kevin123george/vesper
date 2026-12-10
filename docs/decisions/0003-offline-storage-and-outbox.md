# 0003. Local SQLite mirror, Range-resumable `.part` downloads, LRU cap, and LWW outbox

- **Status:** Accepted
- **Date:** 2026-12-11

## Context
Vesper must work seamlessly offline on both macOS (Wi-Fi off) and Android (airplane mode): browsing, searching, playing downloaded audio, editing playlists/favourites, and automatically resuming interrupted downloads without exhausting device storage.

## Decision
1. **SQLite metadata mirror**: Both macOS (native `SQLite3`) and Android (`expo-sqlite`) mirror tracks, albums, artists, music videos, playlists, playlist items, lyrics, download state, outbox queue, and last playback state in a local SQLite database.
2. **Playback priority**: Always check the local verified audio file first; fall back to `MusicServer.audioURL` only when not downloaded and online. Disable the Video switch when offline or when a track has no paired video.
3. **Resumable downloads**: Download original audio bytes into `<trackId>.part`. If an existing `.part` file is present (e.g. after app kill mid-download), send `Range: bytes=<offset>-`, append on HTTP `206 Partial Content` (restart cleanly on `200 OK`), verify final file size matches server `Content-Length`, then atomically rename to `<trackId>.<ext>`.
4. **Storage cap & LRU eviction**: Default cap 10 GB (configurable in Settings, including 200 MB for verification). Before/after storing a download, evict unpinned downloaded tracks ordered by `last_played_at ASC` (oldest played first) until usage is under cap. Never evict pinned tracks (favourites, pinned tracks/albums, or tracks belonging to keep-downloaded playlists).
5. **Offline outbox**: Offline mutations (`toggle_favorite`, `create_playlist`, `add_playlist_item`, `remove_playlist_item`, `record_play`) append to `outbox` with millisecond timestamps (`updated_at_ms`). When connectivity returns, operations replay in order via `MusicServer.sync`; conflicts resolve by later timestamp wins.

## Consequences
- Browsing, search, and downloaded playback have zero network dependency.
- Interrupted downloads resume from the exact byte offset and never leave half-written files playable.

# Vesper — Decision Records

Project-only architectural decisions for **Vesper** (working title). Cross-project decisions live in `~/Projects/homelab-wiki/decisions/`.

| # | Decision | Status | Date |
|---|---|---|---|
| [0001](0001-music-server-interface.md) | Single `MusicServer` interface backed by Jellyfin | Accepted | 2026-12-11 |
| [0002](0002-opus-to-aac-ingest.md) | Transcode Opus and non-AAC streams to AAC 128k during Phase 0 ingest | Accepted | 2026-12-11 |
| [0003](0003-offline-storage-and-outbox.md) | Local SQLite mirror, Range-resumable `.part` downloads, LRU cap, and LWW outbox | Accepted | 2026-12-11 |
| [0004](0004-single-brand-constant.md) | Keep working title in a single brand config constant | Accepted | 2026-12-11 |

# Vesper — Open Threads

Updated: 2026-12-11

## Blocked on Jellyfin API key / server start
1. **Place Jellyfin API key in `~/monitoring/jellyfin.env` on Umbrel** (owner action; never printed or copied) and ensure Jellyfin container is running on `:8096` (currently not listening on `127.0.0.1:8096` / `192.168.0.22:8096` during the SD card rsync move).
2. **Verify Jellyfin Swagger (`/api-docs/swagger` / `/api-docs/openapi.json`)** against every endpoint in `JellyfinMusicServer` (macOS + Android).
3. **Create Jellyfin libraries & run Phase 0 live checks:**
   - Phase 0 audio ingest finished cleanly (**411/411** `.m4a` tracks, 1.7 GB, 0 errors in `/home/umbrel/umbrel/home/Downloads/music/YouTube`, SD card `rsync` done).
   - Mount SD card `jellyfin/music-videos` into Jellyfin (if not yet mapped) and create **Music** (`/downloads/music/YouTube`) and **Music Videos** libraries.
   - Check all 411 audio files appear in Jellyfin with covers.
   - Verify one 4K video plays via Jellyfin HLS on Mac with Umbrel CPU < 60% (confirm Intel QuickSync `/dev/dri` hardware transcoding is enabled in Jellyfin Dashboard -> Playback -> Transcoding).
4. **Create dedicated Jellyfin user** for Vesper login (`POST /Users/AuthenticateByName`).

## Live device checks after Jellyfin is connected
- **Phase 1 (Mac live):** Song starts within 2 s on LAN, hardware media keys work in background, live Audio <-> HLS Video switch keeps position. `/Applications/Vesper.app` is installed and ready.
- **Phase 2 (Android live):** Adaptive Phone + Tablet APK (`vesper.apk`, 68 MB) is uploaded to Umbrel `/Home/APKs/vesper.apk` and saved locally at `mobile/build/vesper.apk`. Install on phone + OnePlus Pad, verify 30 min playback with screen off, notification controls, and Video switch over Wi-Fi.
- **Phase 3 (Offline live):** Wi-Fi off (Mac) + airplane mode (phone) with a downloaded album; verify playback, offline search, disabled Video button, 200 MB cap eviction with 3 real albums, and kill mid-download resume.
- **Phase 4 (Cross-device sync):** Edit playlist offline on phone, reconnect, verify it appears on Mac after sync.
- **Forgejo repo:** Create private repo `atelier-astra/vesper` on Forgejo (`http://umbrel.local:8101`), push `main` (`git push -u forgejo main`), and add `vesper` to `tools/aa-sync.sh`.

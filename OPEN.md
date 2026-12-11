# Vesper — Open Threads

Updated: 2026-12-11 (v1.0.1)

## Remaining Jellyfin library setup & Phase 0 live checks
1. **Add Jellyfin libraries (Dashboard or API key):** Jellyfin 12.4.0 (`astra`) is online at `http://192.168.0.22:8096` and all 14 endpoints have been verified against `/api-docs/openapi.json`. Next: either add **Music** (`/downloads/music/YouTube`) and **Music Videos** (SD card `jellyfin/music-videos`) in Jellyfin Dashboard, or place a Jellyfin API key in `~/monitoring/jellyfin.env` on Umbrel (never printed or copied) so automation can configure libraries.
2. **Verify Phase 0 live media checks:**
   - Phase 0 audio ingest finished cleanly (**411/411** `.m4a` tracks, 1.7 GB, 0 errors in `/home/umbrel/umbrel/home/Downloads/music/YouTube`, SD card `rsync` done).
   - Check all 411 audio files appear in Jellyfin with covers.
   - Verify one 4K video plays via Jellyfin HLS on Mac with Umbrel CPU < 60% (confirm Intel QuickSync `/dev/dri` hardware transcoding is enabled in Jellyfin Dashboard -> Playback -> Transcoding).
3. **Tailscale reachability:** Confirm Tailscale is connected on Mac / phone so `http://100.79.4.107:8096` works off-LAN (LAN `http://192.168.0.22:8096` is already working).

## Live device checks after Jellyfin libraries are populated
- **Phase 1 (Mac live):** Song starts within 2 s on LAN, hardware media keys work in background, live Audio <-> HLS Video switch keeps position. `/Applications/Vesper.app` (`v1.0.1`) is installed and ready.
- **Phase 2 (Android live):** Adaptive Phone + Tablet APK (`vesper.apk`, `v1.0.1`, `usesCleartextTraffic=true`) is uploaded to Umbrel `/Home/APKs/vesper.apk` and GitHub Releases. Install on phone + OnePlus Pad, verify 30 min playback with screen off, notification controls, and Video switch over Wi-Fi.
- **Phase 3 (Offline live):** Wi-Fi off (Mac) + airplane mode (phone) with a downloaded album; verify playback, offline search, disabled Video button, 200 MB cap eviction with 3 real albums, and kill mid-download resume.
- **Phase 4 (Cross-device sync):** Edit playlist offline on phone, reconnect, verify it appears on Mac after sync.
- **Forgejo repo:** Create private repo `atelier-astra/vesper` on Forgejo (`http://umbrel.local:8101`), push `main` (`git push -u forgejo main`), and add `vesper` to `tools/aa-sync.sh`.

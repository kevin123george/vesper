# Vesper (working title): build brief

Self-hosted music player for Mac and Android. Design page: https://claude.ai/artifact/PoxWvwNJkxaK6CybRW8z2Z

```text
BUILD BRIEF: Vesper (working title), self-hosted music player for Mac and Android. Streams audio, plays the music video when online, downloads audio for offline.

Owner: astra (Atelier Astra). Before work: read AGENTS.md in ~/Projects and the company guide. One git worktree per task, decisions in docs/decisions/, commit before you stop, verify with real renders, use project-local binaries (bun x --bun, never bare npx/bunx), never print or commit secrets.

GOAL
Play my own music from my Umbrel server on a Mac app and an Android app. Online: audio, or the song's music video. Offline: downloaded audio only.

FACTS
- Umbrel: LAN 192.168.0.22, Tailscale 100.79.4.107. LAN and Tailscale only, never public.
- Jellyfin 12 runs on :8096, has /dev/dri passed in (hardware transcode, not yet verified), reads /downloads (= Umbrel home/Downloads).
- Source: 408 YouTube music videos in home/Downloads/metube (53 GB, mostly 4K VP9/AV1). Audio only is about 1.5 GB (26.4 h).
- Navidrome is also installed (:4533) but is not used.
- Umbrel internal disk is nearly full (about 5.7 GB free). Check free space before large writes. Do not delete the videos.
- The videos (55.8 GB) go on the SD card (Umbrel external drive, label Untitled (2), 39.3 GB free). Space was freed; about 1.7 GB is spare after the move. The move to jellyfin/music-videos is running (rsync, finished files only). Find the drive by label or UUID, never hard-code the (2) suffix.
- Do not shrink or re-encode the videos for now.
- The app name Vesper is a working title. Keep it in one config constant so the final name is a one-line change.

DECISIONS
- Jellyfin is the only server, for audio and video. Apps call it only through one MusicServer interface (ping, login, library, audioURL, videoURL, downloadURL, coverURL, playlists, sync) so a custom server can replace it later.
- Keep original audio formats (m4a/AAC, opus, mp3, flac). No re-encode to MP3.
- Video: online only, HLS H.264 transcoded by Jellyfin. Switching audio/video keeps the position. Video is never downloaded in v1.
- Pair a song's audio and video by the YouTube id written into the audio file tag (comment=yt:<id>) and the same base file name.
- Mac: native SwiftUI, macOS 14+, AVFoundation, media keys, Now Playing, menu bar mini player. Install with ./Scripts/build_app.sh install.
- Android: Expo (React Native) with bun, react-native-track-player, expo-sqlite, expo-file-system. APK goes to Umbrel /Home/APKs.
- Offline: download the original audio with Range resume, write .part then rename after a size check. Mirror the whole library metadata in local SQLite. Play the local file first, else stream.
- Storage cap setting (default 10 GB), evict least recently played, never evict pinned items (keep-downloaded playlists, favourites).
- Changes made offline (favourite, playlist edit, plays) go into an outbox and are sent in order when online. Later timestamp wins.
- Auth: a dedicated Jellyfin user, login by name and password, token in Keychain / Keystore.

JELLYFIN ENDPOINTS (verify each against the server's /api-docs/swagger first)
GET /System/Info/Public, POST /Users/AuthenticateByName, GET /Items (includeItemTypes=MusicArtist,MusicAlbum,Audio,MusicVideo,Playlist, searchTerm, minDateLastSaved), GET /Audio/{id}/universal, GET /Videos/{id}/master.m3u8 (startTimeTicks), GET /Items/{id}/Download, GET /Items/{id}/Images/Primary, POST /Playlists, POST+DELETE /Playlists/{id}/Items, POST+DELETE /UserFavoriteItems/{id}, POST /Sessions/Playing, /Playing/Progress, /Playing/Stopped, GET /Audio/{id}/Lyrics.

PHASES (each ends with its check; do not skip ahead)
0. Ingest script on the Umbrel: for each video, ffprobe the audio codec, ffmpeg -vn -c:a copy to .m4a or .opus, tags from the file name plus the YouTube id, embedded cover frame, save to /Downloads/music/YouTube. Create Jellyfin Music and Music Videos libraries. Check: 408 audio files in Jellyfin with covers, one .opus plays on the Mac (else convert those to AAC 128k), one 4K video plays through Jellyfin on the Mac with CPU under 60 percent.
1. Mac app streaming. Check: song starts within 2 s on LAN, media keys work in background, Video switch moves to the video at the same position and back.
2. Android app streaming. Check: plays 30 min with screen off, notification controls work, Video switch works over Wi-Fi.
3. Offline on both. Check: Wi-Fi off (Mac) and airplane mode (phone), a downloaded album plays fully, browse and search work, Video button is disabled.
4. Sync and polish: outbox, lyrics, sleep timer, menu bar player. Check: a playlist edited offline on the phone appears on the Mac after reconnect.
5. Ship: install paths above, AGENTS.md, decision records, OPEN.md.

FEATURES (both apps): browse, search (also offline), full playback controls and queue, sleep timer, lyrics, audio/video switch, downloads with storage cap, settings. Gapless playback, resume after restart. UI layout and style are up to you; use sensible platform-native defaults.

CHECKS TO RUN FOR REAL
- Kill app mid-download, reopen, download resumes, size matches server.
- Wrong password and unreachable server show clear messages.
- Cap at 200 MB: a third album evicts the least recently played, keeps pinned.
- No audible gap between two tracks.

NOT AVAILABLE YET: the Jellyfin API key. Astra will put it in ~/monitoring/jellyfin.env later (read it in place, never print or copy it). Until then do only what needs no API: the ingest script, the Opus test on the Mac, and the client code against a mock MusicServer. Do not delete anything on the SD card yourself.
```

# 0002. Transcode Opus and non-AAC streams to AAC 128k during Phase 0 ingest

- **Status:** Accepted
- **Date:** 2026-12-11

## Context
Phase 0 ingests ~411 YouTube music videos from the Umbrel (`jellyfin/music-videos` on external SD card UUID `6331-6232` and `home/Downloads/metube`) into `/Downloads/music/YouTube`. Full `ffprobe` survey on 2026-12-11 showed:
- 410 `.mp4` files with `aac` audio
- 3 `.webm` files with `opus` audio
- 2 `.mp4` files with `eac3` audio

The Phase 0 check requires testing whether a `.opus` file plays natively on macOS (`AVFoundation`), and if not, converting those to AAC 128k.

## Decision
We tested Ogg Opus (`test.opus`), MP4 Opus (`test_opus.mp4`), and M4A AAC (`test_aac.m4a`) directly in macOS `AVPlayer` and `AVAudioPlayer`:
- `test.opus` reached `AVPlayerItem.status == .readyToPlay` but stalled permanently at `rate=0.0, timeControlStatus=.paused, t=0.00s` (`AVAudioPlayer.prepareToPlay() == false`).
- `test_aac.m4a` played cleanly (`rate=1.0, timeControlStatus=.playing, t=1.50s`).

Therefore `scripts/ingest_youtube_audio.py` defaults to `--opus-mode aac`:
- `aac` / `alac` -> stream copy (`-vn -c:a copy`) to `.m4a` (zero quality loss, covers 99% of library)
- `mp3` -> stream copy to `.mp3`, `flac` -> stream copy to `.flac`
- `opus` and other codecs (e.g. `eac3`) -> transcode to AAC 128k `.m4a` (`-c:a aac -b:a 128k`)
- Embeds a cover frame (`attached_pic`), clean `title`/`artist`, per-track `album` (so Jellyfin does not collapse all 408 covers onto one shared album image), and `comment=yt:<id>` resolved from MeTube's `.metube/completed.json`.

## Consequences
- 100% of ingested audio files play natively via AVFoundation on macOS and ExoPlayer on Android without server-side audio transcoding.
- Source videos on the SD card are never re-encoded, shrunk, or deleted.

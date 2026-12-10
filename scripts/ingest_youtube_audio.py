#!/usr/bin/env python3
"""
Vesper Phase 0 — Umbrel YouTube Music Video -> Audio Ingest Script.

Extracts audio tracks from downloaded YouTube music videos on the Umbrel server
into /home/umbrel/umbrel/home/Downloads/music/YouTube (mounted in Jellyfin as
/downloads/music/YouTube) without modifying or deleting the source videos.

Key invariants:
- Dynamically locates the external SD card by UUID or directory marker
  (`jellyfin/music-videos`) — never hard-codes the `Untitled (2)` mount suffix.
- Checks free disk space on the target filesystem before starting and before
  every file write.
- Preserves original audio formats via `ffmpeg -vn -c:a copy` (AAC -> .m4a,
  MP3 -> .mp3, FLAC -> .flac). For Opus streams, defaults to `--opus-mode aac`
  (transcode to AAC 128k .m4a) because macOS AVFoundation AVPlayer stalls on
  Ogg Opus (.opus) files (verified on macOS; see docs/decisions/0002).
- Pairs each audio file with its source music video in two ways:
  1. Identical base filename (stem)
  2. Embedded `comment=yt:<youtube_id>` tag (resolved from MeTube's
     `.metube/completed.json`, filename `[<id>]`, or container metadata)
- Embeds a cover frame extracted from the video (or adjacent .jpg/.webp/.png)
  and writes clean title/artist/album tags derived from the filename so Jellyfin
  displays per-track artwork.
- Atomic writes (`.part` -> size & ffprobe check -> `os.replace`) and idempotent
  re-runs so an in-progress rsync or interrupted run can safely resume.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unicodedata
from dataclasses import dataclass
from pathlib import Path
from typing import Any

DEFAULT_SD_UUID = "6331-6232"
DEFAULT_EXTERNAL_ROOT = Path("/home/umbrel/umbrel/external")
DEFAULT_METUBE_DIR = Path("/home/umbrel/umbrel/home/Downloads/metube")
DEFAULT_OUTPUT_DIR = Path("/home/umbrel/umbrel/home/Downloads/music/YouTube")

VIDEO_EXTS = {".mp4", ".webm", ".mkv", ".mov"}
SKIP_PATTERNS = (
    re.compile(r"\.part$", re.IGNORECASE),
    re.compile(r"\.ytdl$", re.IGNORECASE),
    re.compile(r"\.temp\.", re.IGNORECASE),
    re.compile(r"\.f\d+\.", re.IGNORECASE),
    re.compile(r"\.tmp-", re.IGNORECASE),
)
YT_ID_BRACKET_RE = re.compile(r"\[([A-Za-z0-9_-]{11})\]")
YT_URL_ID_RE = re.compile(r"(?:v=|youtu\.be/)([A-Za-z0-9_-]{11})")

# Fullwidth / yt-dlp sanitized punctuation normalization for matching completed.json titles
FULLWIDTH_MAP = str.maketrans({
    "｜": "|",
    "⧸": "/",
    "：": ":",
    "＂": '"',
    "＊": "*",
    "？": "?",
    "＜": "<",
    "＞": ">",
    "＼": "\\",
})

NOISE_PAREN_RE = re.compile(
    r"\s*[\(\[]"
    r"(?:official\s+)?(?:music\s+|lyrical?\s+|full\s+|4k\s+|8k\s+)?(?:video|audio|lyric\s+video|visualizer|hd|hq|4k|8k|60fps)"
    r"[^\)\]]*[\)\]]",
    re.IGNORECASE,
)
NOISE_WORDS_RE = re.compile(
    r"\b(?:8K/4K|4K/8K|8K|4K|60FPS|HD|Official\s+Music\s+Video|Official\s+Video|Official\s+Lyrical?\s+Video|Lyric(?:al)?\s+Video|Video\s+Song|Full\s+Video\s+Song|Music\s+Video)\b",
    re.IGNORECASE,
)


@dataclass
class TrackMeta:
    title: str
    artist: str
    album: str
    youtube_id: str | None


def normalize_match_key(text: str) -> str:
    s = unicodedata.normalize("NFKC", text.translate(FULLWIDTH_MAP)).lower()
    s = re.sub(r"[^a-z0-9]+", " ", s).strip()
    return s


def find_sd_music_videos_dir(
    external_root: Path = DEFAULT_EXTERNAL_ROOT,
    expected_uuid: str = DEFAULT_SD_UUID,
) -> Path | None:
    """Locate `jellyfin/music-videos` on the external drive by UUID or marker, never hard-coding `(2)`."""
    # 1. Try lsblk by UUID first
    try:
        raw = subprocess.check_output(
            ["lsblk", "-J", "-o", "NAME,LABEL,UUID,MOUNTPOINT"],
            text=True,
            stderr=subprocess.DEVNULL,
        )
        data = json.loads(raw)

        def walk_devices(devs: list[dict[str, Any]]) -> list[str]:
            mounts: list[str] = []
            for d in devs:
                if d.get("uuid") == expected_uuid and d.get("mountpoint"):
                    mounts.append(str(d["mountpoint"]))
                for child in d.get("children", []) or []:
                    mounts.extend(walk_devices([child]))
            return mounts

        for mp in walk_devices(data.get("blockdevices", [])):
            # On umbrelOS, mountpoint may be /data/umbrel-os/home/umbrel/umbrel/external/...
            candidate = Path(mp) / "jellyfin" / "music-videos"
            if candidate.is_dir():
                return candidate
    except Exception:
        pass

    # 2. Fallback: scan external_root/*/jellyfin/music-videos
    if external_root.is_dir():
        candidates = sorted(
            p for p in external_root.glob("*/jellyfin/music-videos") if p.is_dir()
        )
        if candidates:
            # Prefer non-empty directory
            candidates.sort(key=lambda p: sum(1 for _ in p.iterdir()), reverse=True)
            return candidates[0]
    return None


def load_metube_index(metube_dir: Path) -> dict[str, dict[str, str]]:
    """Build lookup maps from MeTube's `.metube/completed.json` and `queue.json`."""
    by_filename: dict[str, dict[str, str]] = {}
    by_stem: dict[str, dict[str, str]] = {}
    by_norm_title: dict[str, dict[str, str]] = {}

    for name in ("completed.json", "queue.json"):
        p = metube_dir / ".metube" / name
        if not p.is_file():
            continue
        try:
            payload = json.loads(p.read_text(encoding="utf-8"))
        except Exception:
            continue
        items = payload.get("items", []) if isinstance(payload, dict) else []
        for entry in items:
            info = entry.get("info", {}) if isinstance(entry, dict) else {}
            yt_id = info.get("id")
            if not yt_id:
                url = info.get("url") or entry.get("key") or ""
                m = YT_URL_ID_RE.search(url)
                if m:
                    yt_id = m.group(1)
            if not yt_id:
                continue
            record = {
                "id": str(yt_id),
                "title": str(info.get("title") or ""),
                "filename": str(info.get("filename") or ""),
            }
            fn = record["filename"]
            if fn:
                base = os.path.basename(fn)
                by_filename[base] = record
                stem = Path(base).stem
                by_stem[stem] = record
                by_norm_title[normalize_match_key(stem)] = record
            if record["title"]:
                by_norm_title[normalize_match_key(record["title"])] = record

    return {
        "by_filename": by_filename,
        "by_stem": by_stem,
        "by_norm_title": by_norm_title,
    }


def is_candidate_video(path: Path) -> bool:
    if not path.is_file():
        return False
    if path.suffix.lower() not in VIDEO_EXTS:
        return False
    name = path.name
    for pat in SKIP_PATTERNS:
        if pat.search(name):
            return False
    return True


def collect_videos(roots: list[Path]) -> list[Path]:
    """Collect video files across roots, deduplicating by stem (preferring SD card copy)."""
    seen_stems: set[str] = set()
    videos: list[Path] = []
    for root in roots:
        if not root or not root.is_dir():
            continue
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames[:] = sorted(
                d for d in dirnames if d not in (".metube", ".rsync-partial") and not d.startswith(".")
            )
            for fn in sorted(filenames):
                p = Path(dirpath) / fn
                if not is_candidate_video(p):
                    continue
                if p.stem in seen_stems:
                    continue
                seen_stems.add(p.stem)
                videos.append(p)
    return videos


def ffprobe_media(path: Path) -> dict[str, Any]:
    out = subprocess.check_output(
        [
            "ffprobe",
            "-v",
            "quiet",
            "-print_format",
            "json",
            "-show_format",
            "-show_streams",
            str(path),
        ],
        text=True,
    )
    return json.loads(out)


def parse_tags_from_filename(
    video_path: Path,
    probe: dict[str, Any],
    metube_idx: dict[str, dict[str, str]],
) -> TrackMeta:
    stem = video_path.stem
    fmt_tags = (probe.get("format", {}).get("tags") or {})

    # Resolve YouTube ID: MeTube index -> filename [id] -> container purl/comment
    yt_id: str | None = None
    rec = (
        metube_idx["by_filename"].get(video_path.name)
        or metube_idx["by_stem"].get(stem)
        or metube_idx["by_norm_title"].get(normalize_match_key(stem))
    )
    if rec:
        yt_id = rec["id"]

    if not yt_id:
        m = YT_ID_BRACKET_RE.search(stem)
        if m:
            yt_id = m.group(1)
    if not yt_id:
        for k in ("purl", "comment", "description"):
            val = str(fmt_tags.get(k) or "")
            m = YT_URL_ID_RE.search(val)
            if m:
                yt_id = m.group(1)
                break
            m2 = re.search(r"yt:([A-Za-z0-9_-]{11})", val)
            if m2:
                yt_id = m2.group(1)
                break

    # Clean display string (leaving output filename untouched!)
    display = stem.translate(FULLWIDTH_MAP)
    display = YT_ID_BRACKET_RE.sub("", display).strip()
    display = NOISE_PAREN_RE.sub("", display).strip()

    # Split pipe-separated segments (very common in Indian / YouTube music videos)
    pipe_parts = [p.strip() for p in display.split("|") if p.strip()]
    primary = pipe_parts[0] if pipe_parts else display
    secondary = pipe_parts[1:] if len(pipe_parts) > 1 else []

    artist = ""
    title = primary

    # Pattern 1: "Artist - Title"
    if " - " in primary:
        left, right = primary.split(" - ", 1)
        left_clean = NOISE_WORDS_RE.sub("", left).strip(" -–—")
        right_clean = NOISE_WORDS_RE.sub("", right).strip(" -–—")
        if left_clean and right_clean:
            artist = left_clean.lstrip("@")
            title = right_clean
    elif " – " in primary:
        left, right = primary.split(" – ", 1)
        left_clean = NOISE_WORDS_RE.sub("", left).strip(" -–—")
        right_clean = NOISE_WORDS_RE.sub("", right).strip(" -–—")
        if left_clean and right_clean:
            artist = left_clean.lstrip("@")
            title = right_clean
    else:
        title = NOISE_WORDS_RE.sub("", primary).strip(" -–—") or primary
        if secondary:
            # Often second pipe segment is Song or Artist; pick best non-empty cue
            cand = NOISE_WORDS_RE.sub("", secondary[-1]).strip(" -–—")
            if not cand and len(secondary) > 1:
                cand = NOISE_WORDS_RE.sub("", secondary[0]).strip(" -–—")
            artist = cand.lstrip("@")

    # If still no artist and secondary segments exist, take last credit segment
    if not artist and secondary:
        artist = secondary[-1].lstrip("@").strip()
    if not artist:
        artist = "YouTube"

    title = re.sub(r"\s{2,}", " ", title).strip(" -–—|") or stem
    artist = re.sub(r"\s{2,}", " ", artist).strip(" -–—|") or "YouTube"

    # Give each track a distinct album name so Jellyfin keeps per-track cover art
    # instead of collapsing all 408 covers onto one shared "YouTube" album thumbnail.
    album = f"{title} (Single)"

    return TrackMeta(title=title, artist=artist, album=album, youtube_id=yt_id)


def find_adjacent_cover(video_path: Path) -> Path | None:
    for ext in (".jpg", ".jpeg", ".png", ".webp"):
        cand = video_path.with_suffix(ext)
        if cand.is_file() and cand.stat().st_size > 1024:
            return cand
    return None


def extract_cover_jpeg(video_path: Path, duration: float, dst_jpg: Path) -> bool:
    adjacent = find_adjacent_cover(video_path)
    if adjacent is not None:
        try:
            subprocess.check_call(
                [
                    "ffmpeg",
                    "-y",
                    "-v",
                    "error",
                    "-i",
                    str(adjacent),
                    "-vf",
                    "scale='min(800,iw)':-2",
                    "-frames:v",
                    "1",
                    "-q:v",
                    "3",
                    str(dst_jpg),
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if dst_jpg.is_file() and dst_jpg.stat().st_size > 512:
                return True
        except Exception:
            pass

    seek = max(1.0, min(duration * 0.2, 20.0)) if duration > 5.0 else 0.0
    for ts in (seek, 1.0, 0.0):
        try:
            subprocess.check_call(
                [
                    "ffmpeg",
                    "-y",
                    "-v",
                    "error",
                    "-ss",
                    f"{ts:.2f}",
                    "-skip_frame",
                    "nokey",
                    "-i",
                    str(video_path),
                    "-an",
                    "-vf",
                    "scale='min(800,iw)':-2",
                    "-frames:v",
                    "1",
                    "-q:v",
                    "3",
                    str(dst_jpg),
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if dst_jpg.is_file() and dst_jpg.stat().st_size > 512:
                return True
        except Exception:
            continue
    return False


def choose_output_format(audio_codec: str, opus_mode: str) -> tuple[str, list[str]]:
    codec = audio_codec.lower()
    if codec in ("aac", "alac"):
        return ".m4a", ["-c:a", "copy"]
    if codec == "mp3":
        return ".mp3", ["-c:a", "copy"]
    if codec == "flac":
        return ".flac", ["-c:a", "copy"]
    if codec == "opus":
        if opus_mode == "copy":
            return ".opus", ["-c:a", "copy"]
        # Default fallback per Phase 0 check: macOS AVPlayer stalls on .opus
        return ".m4a", ["-c:a", "aac", "-b:a", "128k"]
    # Any other codec (e.g. vorbis): convert to AAC 128k .m4a
    return ".m4a", ["-c:a", "aac", "-b:a", "128k"]


def is_valid_existing_output(path: Path) -> bool:
    if not path.is_file() or path.stat().st_size < 4096:
        return False
    try:
        out = subprocess.check_output(
            [
                "ffprobe",
                "-v",
                "quiet",
                "-select_streams",
                "a:0",
                "-show_entries",
                "stream=codec_name",
                "-of",
                "csv=p=0",
                str(path),
            ],
            text=True,
        ).strip()
        return bool(out)
    except Exception:
        return False


def ingest_one(
    video_path: Path,
    output_dir: Path,
    metube_idx: dict[str, dict[str, str]],
    opus_mode: str,
    force: bool,
    dry_run: bool,
) -> tuple[str, str]:
    probe = ffprobe_media(video_path)
    audio_streams = [s for s in probe.get("streams", []) if s.get("codec_type") == "audio"]
    if not audio_streams:
        return "skipped_no_audio", video_path.name

    audio_codec = str(audio_streams[0].get("codec_name") or "aac")
    duration = float(probe.get("format", {}).get("duration") or 0.0)
    ext, audio_args = choose_output_format(audio_codec, opus_mode)

    final_path = output_dir / f"{video_path.stem}{ext}"
    if not force and is_valid_existing_output(final_path):
        return "skipped_exists", final_path.name

    meta = parse_tags_from_filename(video_path, probe, metube_idx)
    if dry_run:
        return "dry_run", f"{video_path.name} -> {final_path.name} (codec={audio_codec}, yt={meta.youtube_id})"

    comment_val = f"yt:{meta.youtube_id}" if meta.youtube_id else ""

    with tempfile.TemporaryDirectory(prefix="vesper-ingest-") as tmpdir:
        cover_jpg = Path(tmpdir) / "cover.jpg"
        has_cover = extract_cover_jpeg(video_path, duration, cover_jpg)
        part_path = output_dir / f".{final_path.name}.part"
        if part_path.exists():
            part_path.unlink()

        cmd = ["ffmpeg", "-y", "-v", "error", "-i", str(video_path)]
        if has_cover and ext in (".m4a", ".mp3", ".flac"):
            cmd += ["-i", str(cover_jpg)]

        cmd += ["-map", "0:a:0"]
        if has_cover and ext in (".m4a", ".mp3", ".flac"):
            cmd += ["-map", "1:v:0", "-c:v", "mjpeg", "-disposition:v:0", "attached_pic"]
        else:
            cmd += ["-vn"]

        cmd += audio_args
        cmd += [
            "-metadata", f"title={meta.title}",
            "-metadata", f"artist={meta.artist}",
            "-metadata", f"album_artist={meta.artist}",
            "-metadata", f"album={meta.album}",
        ]
        if comment_val:
            cmd += ["-metadata", f"comment={comment_val}"]

        if ext == ".m4a":
            cmd += ["-movflags", "+faststart", "-f", "ipod"]
        elif ext == ".mp3":
            cmd += ["-id3v2_version", "3", "-f", "mp3"]
        elif ext == ".flac":
            cmd += ["-f", "flac"]
        elif ext == ".opus":
            cmd += ["-f", "opus"]

        cmd.append(str(part_path))
        subprocess.check_call(cmd)

        if not is_valid_existing_output(part_path):
            part_path.unlink(missing_ok=True)
            raise RuntimeError(f"Output failed ffprobe validation: {final_path.name}")

        os.replace(part_path, final_path)

    return "ingested", f"{final_path.name} (codec={audio_codec}, yt={meta.youtube_id}, cover={has_cover})"


def free_gb(path: Path) -> float:
    check_path = path if path.exists() else path.parent
    while not check_path.exists() and check_path != check_path.parent:
        check_path = check_path.parent
    usage = shutil.disk_usage(check_path)
    return usage.free / (1024 ** 3)


def main() -> int:
    parser = argparse.ArgumentParser(description="Vesper YouTube audio ingest for Umbrel/Jellyfin")
    parser.add_argument("--source", action="append", type=Path, help="Extra video source directory (repeatable)")
    parser.add_argument("--metube-dir", type=Path, default=DEFAULT_METUBE_DIR, help="MeTube directory")
    parser.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT_DIR, help="Output audio directory")
    parser.add_argument("--sd-uuid", default=DEFAULT_SD_UUID, help="Expected external SD card UUID")
    parser.add_argument("--opus-mode", choices=("aac", "copy"), default="aac", help="Opus handling (default: aac 128k for macOS AVFoundation compatibility)")
    parser.add_argument("--min-free-gb", type=float, default=2.5, help="Minimum free GB required before starting")
    parser.add_argument("--stop-free-gb", type=float, default=1.0, help="Abort mid-run if free GB drops below this")
    parser.add_argument("--limit", type=int, default=0, help="Process at most N files (0 = all)")
    parser.add_argument("--force", action="store_true", help="Overwrite existing output files")
    parser.add_argument("--dry-run", action="store_true", help="Print plan without writing files")
    args = parser.parse_args()

    sources: list[Path] = []
    if args.source:
        sources.extend(args.source)
    else:
        sd_dir = find_sd_music_videos_dir(expected_uuid=args.sd_uuid)
        if sd_dir:
            print(f"[vesper-ingest] Found SD card music-videos: {sd_dir}")
            sources.append(sd_dir)
        else:
            print("[vesper-ingest] Warning: SD card music-videos directory not found; scanning MeTube dir only")
        if args.metube_dir.is_dir():
            sources.append(args.metube_dir)

    if not sources:
        print("[vesper-ingest] Error: No source directories found.", file=sys.stderr)
        return 1

    avail = free_gb(args.output_dir)
    print(f"[vesper-ingest] Output dir: {args.output_dir} (free: {avail:.2f} GB)")
    if not args.dry_run and avail < args.min_free_gb:
        print(
            f"[vesper-ingest] Aborting: only {avail:.2f} GB free (< {args.min_free_gb:.2f} GB minimum).",
            file=sys.stderr,
        )
        return 2

    if not args.dry_run:
        args.output_dir.mkdir(parents=True, exist_ok=True)

    metube_idx = load_metube_index(args.metube_dir)
    print(
        f"[vesper-ingest] Loaded MeTube index: {len(metube_idx['by_stem'])} filenames, "
        f"{len(metube_idx['by_norm_title'])} normalized titles"
    )

    videos = collect_videos(sources)
    print(f"[vesper-ingest] Found {len(videos)} candidate video files across {len(sources)} root(s)")
    if args.limit > 0:
        videos = videos[: args.limit]

    stats = {"ingested": 0, "skipped_exists": 0, "skipped_no_audio": 0, "dry_run": 0, "errors": 0}
    matched_yt = 0
    errors: list[str] = []

    for i, vp in enumerate(videos, start=1):
        if not args.dry_run:
            cur_free = free_gb(args.output_dir)
            if cur_free < args.stop_free_gb:
                print(
                    f"[vesper-ingest] Stopping safely at {i}/{len(videos)}: free space {cur_free:.2f} GB < {args.stop_free_gb:.2f} GB",
                    file=sys.stderr,
                )
                return 3
        if not vp.exists():
            # rsync --remove-source-files may have just moved this file to the SD card
            relocated = None
            for root in sources:
                cand = root / vp.name
                if cand.is_file():
                    relocated = cand
                    break
            if relocated is not None:
                vp = relocated
            else:
                stats["skipped_moved"] = stats.get("skipped_moved", 0) + 1
                continue
        try:
            status, detail = ingest_one(vp, args.output_dir, metube_idx, args.opus_mode, args.force, args.dry_run)
            stats[status] = stats.get(status, 0) + 1
            if "yt=" in detail and "yt=None" not in detail:
                matched_yt += 1
            if status in ("ingested", "dry_run") and (i <= 5 or i % 25 == 0 or i == len(videos)):
                print(f"[{i}/{len(videos)}] {status}: {detail}")
        except Exception as exc:
            stats["errors"] += 1
            msg = f"{vp.name}: {exc}"
            errors.append(msg)
            print(f"[{i}/{len(videos)}] ERROR: {msg}", file=sys.stderr)

    print(
        f"[vesper-ingest] Summary: {json.dumps(stats)} | "
        f"yt_id_matched_in_run={matched_yt} | free_after={free_gb(args.output_dir):.2f} GB"
    )
    if errors:
        print(f"[vesper-ingest] {len(errors)} error(s) occurred.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

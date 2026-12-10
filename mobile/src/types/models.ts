export interface ServerInfo {
  serverName: string;
  version: string;
  serverId: string;
  baseURL: string;
}

export interface AuthSession {
  serverURL: string;
  userId: string;
  username: string;
  accessToken: string;
  serverId: string;
  isMock: boolean;
}

export interface Artist {
  id: string;
  name: string;
  imageTag?: string;
}

export interface Album {
  id: string;
  title: string;
  artistId?: string;
  artistName: string;
  year?: number;
  imageTag?: string;
  isPinned: boolean;
}

export interface MusicVideo {
  id: string;
  title: string;
  fileStem: string;
  youtubeId?: string;
  durationSeconds: number;
  imageTag?: string;
}

export interface Track {
  id: string;
  title: string;
  artistId?: string;
  artistName: string;
  albumId?: string;
  albumTitle: string;
  trackNumber?: number;
  durationSeconds: number;
  fileExtension: string;
  fileStem: string;
  youtubeId?: string;
  pairedVideoId?: string;
  imageTag?: string;
  sizeBytes: number;
  isFavorite: boolean;
  isPinned: boolean;
  playCount: number;
  lastPlayedAtMs: number;
  updatedAtMs: number;
}

export interface Playlist {
  id: string;
  name: string;
  trackIds: string[];
  keepDownloaded: boolean;
  updatedAtMs: number;
}

export interface LyricLine {
  id: string;
  startSeconds?: number;
  text: string;
}

export interface LibrarySnapshot {
  artists: Artist[];
  albums: Album[];
  tracks: Track[];
  musicVideos: MusicVideo[];
  playlists: Playlist[];
  syncedAtMs: number;
}

export type DownloadStatus = "queued" | "downloading" | "paused" | "completed" | "failed";

export interface DownloadRecord {
  trackId: string;
  status: DownloadStatus;
  localUri?: string;
  bytesDownloaded: number;
  totalBytes: number;
  errorMessage?: string;
  updatedAtMs: number;
}

export type OutboxOpType =
  | "setFavorite"
  | "createPlaylist"
  | "addPlaylistItem"
  | "removePlaylistItem"
  | "recordPlay";

export interface OutboxOperation {
  id: string;
  type: OutboxOpType;
  entityId: string;
  payloadJSON: string;
  updatedAtMs: number;
}

export interface SyncResult {
  appliedOperationIds: string[];
  snapshot: LibrarySnapshot;
}

export type RepeatMode = "off" | "all" | "one";
export type SleepTimerPreset = 0 | 15 | 30 | 45 | 60 | -1;

export interface PlaybackSnapshot {
  queueTrackIds: string[];
  currentIndex: number;
  positionSeconds: number;
  isShuffle: boolean;
  repeatMode: RepeatMode;
}

export type MusicServerErrorCode =
  | "INVALID_URL"
  | "UNREACHABLE"
  | "INVALID_CREDENTIALS"
  | "UNAUTHORIZED"
  | "SERVER_ERROR"
  | "OFFLINE";

export class MusicServerError extends Error {
  public readonly code: MusicServerErrorCode;
  public readonly statusCode?: number;

  constructor(code: MusicServerErrorCode, message: string, statusCode?: number) {
    super(message);
    this.name = "MusicServerError";
    this.code = code;
    this.statusCode = statusCode;
  }
}

export function extractYouTubeId(text?: string | null): string | undefined {
  if (!text) return undefined;
  const match = text.match(/yt:([A-Za-z0-9_-]{11})/);
  return match ? match[1] : undefined;
}

export function pairTracksWithVideos(tracks: Track[], videos: MusicVideo[]): Track[] {
  const byYt = new Map<string, string>();
  const byStem = new Map<string, string>();
  for (const v of videos) {
    if (v.youtubeId) byYt.set(v.youtubeId, v.id);
    const stem = v.fileStem.trim().toLowerCase();
    if (stem) byStem.set(stem, v.id);
  }
  return tracks.map((t) => {
    const vid =
      (t.youtubeId ? byYt.get(t.youtubeId) : undefined) ??
      byStem.get(t.fileStem.trim().toLowerCase());
    return { ...t, pairedVideoId: vid ?? t.pairedVideoId };
  });
}

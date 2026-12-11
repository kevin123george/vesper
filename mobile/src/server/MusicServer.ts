import type {
  AuthSession,
  LibrarySnapshot,
  LyricLine,
  OutboxOperation,
  Playlist,
  ServerInfo,
  SyncResult
} from "../types/models";

/**
 * Single server abstraction for the Android client (matches macOS `MusicServer`).
 * Allows replacing Jellyfin with a custom server later without touching UI or offline storage.
 */
export interface MusicServer {
  getSession(): AuthSession | null;
  restoreSession(session: AuthSession): void;

  ping(serverURL: string): Promise<ServerInfo>;
  login(serverURL: string, username: string, password: string): Promise<AuthSession>;
  library(opts?: { since?: Date; searchTerm?: string }): Promise<LibrarySnapshot>;

  audioURL(trackId: string): string;
  videoURL(videoId: string, startTimeTicks: number): string;
  downloadURL(trackId: string): string;
  coverURL(itemId: string, tag?: string, maxWidth?: number): string | null;
  mediaHTTPHeaders?(): Record<string, string>;
  lyrics(trackId: string): Promise<LyricLine[]>;

  createPlaylist(name: string, trackIds: string[]): Promise<Playlist>;
  addItemsToPlaylist(playlistId: string, trackIds: string[]): Promise<void>;
  removeItemsFromPlaylist(playlistId: string, trackIds: string[]): Promise<void>;
  setFavorite(trackId: string, isFavorite: boolean): Promise<void>;

  reportPlaybackStart(trackId: string, positionTicks: number): Promise<void>;
  reportPlaybackProgress(trackId: string, positionTicks: number, isPaused: boolean): Promise<void>;
  reportPlaybackStopped(trackId: string, positionTicks: number): Promise<void>;

  sync(operations: OutboxOperation[], since?: Date): Promise<SyncResult>;
}

import {
  Album,
  Artist,
  AuthSession,
  LibrarySnapshot,
  LyricLine,
  MusicServerError,
  MusicVideo,
  OutboxOperation,
  Playlist,
  ServerInfo,
  SyncResult,
  Track,
  pairTracksWithVideos
} from "../types/models";
import type { MusicServer } from "./MusicServer";

export class MockMusicServer implements MusicServer {
  private session: AuthSession | null = null;
  private offlineSimulated = false;
  private baseURL: string;

  private artists: Artist[] = [
    { id: "ar-anirudh", name: "Anirudh Ravichander" },
    { id: "ar-sai", name: "Sai Abhyankkar" },
    { id: "ar-govind", name: "Govind Vasantha" },
    { id: "ar-rahman", name: "A.R. Rahman" }
  ];

  private albums: Album[] = [
    { id: "al-3", title: "3 (Moonu)", artistId: "ar-anirudh", artistName: "Anirudh Ravichander", year: 2012, isPinned: false },
    { id: "al-indie", title: "Think Indie Sessions", artistId: "ar-sai", artistName: "Sai Abhyankkar", year: 2025, isPinned: false },
    { id: "al-96", title: "96 Original Soundtrack", artistId: "ar-govind", artistName: "Govind Vasantha", year: 2018, isPinned: false }
  ];

  private videos: MusicVideo[] = [
    { id: "vid-tr-1", title: "Nee Paartha Vizhigal (MV)", fileStem: "Nee Paartha Vizhigal", youtubeId: "Rhrahd3ea6U", durationSeconds: 263 },
    { id: "vid-tr-2", title: "Idhazhin Oram (MV)", fileStem: "Idhazhin Oram", youtubeId: "lZORMUufA_Y", durationSeconds: 204 },
    { id: "vid-tr-4", title: "Aasa Kooda (MV)", fileStem: "Aasa Kooda", youtubeId: "aasaKooda01", durationSeconds: 215 }
  ];

  private tracks: Track[] = [
    { id: "tr-1", title: "Nee Paartha Vizhigal", artistId: "ar-anirudh", artistName: "Anirudh Ravichander", albumId: "al-3", albumTitle: "3 (Moonu)", trackNumber: 1, durationSeconds: 263, fileExtension: "m4a", fileStem: "Nee Paartha Vizhigal", youtubeId: "Rhrahd3ea6U", sizeBytes: 4_200_000, isFavorite: true, isPinned: false, playCount: 12, lastPlayedAtMs: 0, updatedAtMs: 0 },
    { id: "tr-2", title: "Idhazhin Oram", artistId: "ar-anirudh", artistName: "Anirudh Ravichander", albumId: "al-3", albumTitle: "3 (Moonu)", trackNumber: 2, durationSeconds: 204, fileExtension: "m4a", fileStem: "Idhazhin Oram", youtubeId: "lZORMUufA_Y", sizeBytes: 3_300_000, isFavorite: false, isPinned: false, playCount: 8, lastPlayedAtMs: 0, updatedAtMs: 0 },
    { id: "tr-4", title: "Aasa Kooda", artistId: "ar-sai", artistName: "Sai Abhyankkar", albumId: "al-indie", albumTitle: "Think Indie Sessions", trackNumber: 1, durationSeconds: 215, fileExtension: "m4a", fileStem: "Aasa Kooda", youtubeId: "aasaKooda01", sizeBytes: 3_500_000, isFavorite: false, isPinned: false, playCount: 5, lastPlayedAtMs: 0, updatedAtMs: 0 },
    { id: "tr-6", title: "Iravingu Theevai", artistId: "ar-govind", artistName: "Govind Vasantha", albumId: "al-96", albumTitle: "96 Original Soundtrack", trackNumber: 1, durationSeconds: 248, fileExtension: "m4a", fileStem: "Iravingu Theevai", youtubeId: "b3-lyX9O6kY", sizeBytes: 4_000_000, isFavorite: false, isPinned: false, playCount: 3, lastPlayedAtMs: 0, updatedAtMs: 0 }
  ];

  private playlists: Playlist[] = [
    { id: "pl-night", name: "Late Night Drives", trackIds: ["tr-1", "tr-4", "tr-6"], keepDownloaded: true, updatedAtMs: 0 }
  ];

  private lyricsMap: Record<string, LyricLine[]> = {
    "tr-1": [
      { id: "l1", startSeconds: 0, text: "Nee paartha vizhigal, nee paartha nodigal" },
      { id: "l2", startSeconds: 12, text: "Kettaalum varumaa, ketkaadha varamaa" },
      { id: "l3", startSeconds: 24, text: "Idhu podhumaa, idhil avasaramaa" }
    ]
  };

  private favTimestamps = new Map<string, number>();

  constructor(baseURL = "http://127.0.0.1:8096") {
    this.baseURL = baseURL;
  }

  setSimulatedOffline(offline: boolean): void {
    this.offlineSimulated = offline;
  }

  getSession(): AuthSession | null {
    return this.session;
  }

  restoreSession(session: AuthSession): void {
    this.session = session;
  }

  async ping(serverURL: string): Promise<ServerInfo> {
    if (this.offlineSimulated || serverURL.includes("unreachable")) {
      throw new MusicServerError("UNREACHABLE", `Could not reach server at ${serverURL}.`);
    }
    return {
      serverName: "Vesper Demo Umbrel (Mock)",
      version: "12.0-mock",
      serverId: "mock-umbrel-01",
      baseURL: this.baseURL
    };
  }

  async login(serverURL: string, username: string, password: string): Promise<AuthSession> {
    if (this.offlineSimulated || serverURL.includes("unreachable")) {
      throw new MusicServerError("UNREACHABLE", `Could not reach server at ${serverURL}.`);
    }
    if (!username.trim() || password === "wrong" || password === "badpassword") {
      throw new MusicServerError(
        "INVALID_CREDENTIALS",
        "Incorrect username or password. Please check your Jellyfin credentials.",
        401
      );
    }
    const sess: AuthSession = {
      serverURL: this.baseURL,
      userId: "demo-user-astra",
      username,
      accessToken: `mock-token-${username}`,
      serverId: "mock-umbrel-01",
      isMock: true
    };
    this.session = sess;
    return sess;
  }

  async library(opts?: { since?: Date; searchTerm?: string }): Promise<LibrarySnapshot> {
    if (this.offlineSimulated) {
      throw new MusicServerError("OFFLINE", "You are offline.");
    }
    let tracks = pairTracksWithVideos(this.tracks, this.videos);
    const q = opts?.searchTerm?.trim().toLowerCase();
    if (q) {
      tracks = tracks.filter(
        (t) =>
          t.title.toLowerCase().includes(q) ||
          t.artistName.toLowerCase().includes(q) ||
          t.albumTitle.toLowerCase().includes(q)
      );
    }
    return {
      artists: [...this.artists],
      albums: [...this.albums],
      tracks,
      musicVideos: [...this.videos],
      playlists: this.playlists.map((p) => ({ ...p, trackIds: [...p.trackIds] })),
      syncedAtMs: Date.now()
    };
  }

  audioURL(trackId: string): string {
    return `${this.baseURL}/audio/${trackId}`;
  }

  videoURL(videoId: string, startTimeTicks: number): string {
    return `${this.baseURL}/video/${videoId}/master.m3u8?startTimeTicks=${Math.floor(startTimeTicks)}`;
  }

  downloadURL(trackId: string): string {
    return `${this.baseURL}/download/${trackId}`;
  }

  coverURL(): string | null {
    return null;
  }

  async lyrics(trackId: string): Promise<LyricLine[]> {
    if (this.offlineSimulated) throw new MusicServerError("OFFLINE", "Offline");
    return this.lyricsMap[trackId] ?? [];
  }

  async createPlaylist(name: string, trackIds: string[]): Promise<Playlist> {
    if (this.offlineSimulated) throw new MusicServerError("OFFLINE", "Offline");
    const pl: Playlist = {
      id: `pl-${Date.now()}`,
      name,
      trackIds: [...trackIds],
      keepDownloaded: false,
      updatedAtMs: Date.now()
    };
    this.playlists.push(pl);
    return pl;
  }

  async addItemsToPlaylist(playlistId: string, trackIds: string[]): Promise<void> {
    if (this.offlineSimulated) throw new MusicServerError("OFFLINE", "Offline");
    const pl = this.playlists.find((p) => p.id === playlistId);
    if (!pl) return;
    for (const id of trackIds) {
      if (!pl.trackIds.includes(id)) pl.trackIds.push(id);
    }
    pl.updatedAtMs = Date.now();
  }

  async removeItemsFromPlaylist(playlistId: string, trackIds: string[]): Promise<void> {
    if (this.offlineSimulated) throw new MusicServerError("OFFLINE", "Offline");
    const pl = this.playlists.find((p) => p.id === playlistId);
    if (!pl) return;
    pl.trackIds = pl.trackIds.filter((id) => !trackIds.includes(id));
    pl.updatedAtMs = Date.now();
  }

  async setFavorite(trackId: string, isFavorite: boolean): Promise<void> {
    if (this.offlineSimulated) throw new MusicServerError("OFFLINE", "Offline");
    const t = this.tracks.find((x) => x.id === trackId);
    if (t) {
      t.isFavorite = isFavorite;
      t.updatedAtMs = Date.now();
    }
  }

  async reportPlaybackStart(): Promise<void> {}
  async reportPlaybackProgress(): Promise<void> {}
  async reportPlaybackStopped(trackId: string): Promise<void> {
    const t = this.tracks.find((x) => x.id === trackId);
    if (t) {
      t.playCount += 1;
      t.lastPlayedAtMs = Date.now();
    }
  }

  async sync(operations: OutboxOperation[], since?: Date): Promise<SyncResult> {
    if (this.offlineSimulated) throw new MusicServerError("OFFLINE", "Offline");
    const applied: string[] = [];
    const sorted = [...operations].sort((a, b) => a.updatedAtMs - b.updatedAtMs);
    for (const op of sorted) {
      const payload = JSON.parse(op.payloadJSON || "{}") as Record<string, unknown>;
      if (op.type === "setFavorite") {
        const last = this.favTimestamps.get(op.entityId) ?? 0;
        if (op.updatedAtMs >= last) {
          this.favTimestamps.set(op.entityId, op.updatedAtMs);
          const t = this.tracks.find((x) => x.id === op.entityId);
          if (t) {
            t.isFavorite = Boolean(payload.isFavorite);
            t.updatedAtMs = op.updatedAtMs;
          }
        }
      } else if (op.type === "createPlaylist") {
        const existing = this.playlists.find((p) => p.id === op.entityId);
        if (existing) {
          if (op.updatedAtMs >= existing.updatedAtMs) {
            existing.name = String(payload.name ?? existing.name);
            existing.trackIds = (payload.trackIds as string[]) ?? existing.trackIds;
            existing.updatedAtMs = op.updatedAtMs;
          }
        } else {
          this.playlists.push({
            id: op.entityId,
            name: String(payload.name ?? "Untitled"),
            trackIds: (payload.trackIds as string[]) ?? [],
            keepDownloaded: false,
            updatedAtMs: op.updatedAtMs
          });
        }
      } else if (op.type === "addPlaylistItem") {
        await this.addItemsToPlaylist(op.entityId, (payload.trackIds as string[]) ?? []);
      } else if (op.type === "removePlaylistItem") {
        await this.removeItemsFromPlaylist(op.entityId, (payload.trackIds as string[]) ?? []);
      } else if (op.type === "recordPlay") {
        await this.reportPlaybackStopped(op.entityId);
      }
      applied.push(op.id);
    }
    const snapshot = await this.library({ since });
    return { appliedOperationIds: applied, snapshot };
  }
}

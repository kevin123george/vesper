import { APP_BRAND } from "../config/brand";
import {
  AuthSession,
  Album,
  Artist,
  LibrarySnapshot,
  LyricLine,
  MusicServerError,
  MusicVideo,
  OutboxOperation,
  Playlist,
  ServerInfo,
  SyncResult,
  Track,
  extractYouTubeId,
  pairTracksWithVideos
} from "../types/models";
import type { MusicServer } from "./MusicServer";

interface JellyfinItemDTO {
  Id: string;
  Name: string;
  Type: string;
  Path?: string;
  Overview?: string;
  Album?: string;
  AlbumId?: string;
  AlbumArtist?: string;
  Artists?: string[];
  ArtistItems?: Array<{ Id: string; Name: string }>;
  IndexNumber?: number;
  ProductionYear?: number;
  RunTimeTicks?: number;
  ImageTags?: Record<string, string>;
  AlbumPrimaryImageTag?: string;
  MediaSources?: Array<{ Size?: number }>;
  UserData?: { IsFavorite?: boolean; PlayCount?: number };
}

function encodeQuery(params: Record<string, string | undefined>): string {
  return Object.entries(params)
    .filter(([, v]) => v !== undefined && v !== "")
    .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v!)}`)
    .join("&");
}

export class JellyfinMusicServer implements MusicServer {
  private session: AuthSession | null = null;
  private readonly deviceId: string;

  constructor(deviceId = "vesper-android-01") {
    this.deviceId = deviceId;
  }

  getSession(): AuthSession | null {
    return this.session;
  }

  restoreSession(session: AuthSession): void {
    this.session = session;
  }

  mediaHTTPHeaders(): Record<string, string> {
    if (!this.session) return {};
    return { Authorization: this.authHeader(this.session.accessToken) };
  }

  private normalizeBase(raw: string): string {
    let trimmed = raw.trim();
    if (!trimmed) throw new MusicServerError("INVALID_URL", "Server URL is required.");
    if (!trimmed.includes("://")) trimmed = `http://${trimmed}`;
    trimmed = trimmed.replace(/\/+$/, "");
    if (!/^https?:\/\/[^/\s]+/i.test(trimmed)) {
      throw new MusicServerError("INVALID_URL", `Invalid server address: ${raw}`);
    }
    return trimmed;
  }

  private authHeader(token?: string): string {
    const parts = [
      `Client="${APP_BRAND.appName}"`,
      `Device="Android"`,
      `DeviceId="${this.deviceId}"`,
      `Version="${APP_BRAND.clientVersion}"`
    ];
    if (token) parts.push(`Token="${token}"`);
    return `MediaBrowser ${parts.join(", ")}`;
  }

  private async requestJSON<T>(
    base: string,
    path: string,
    init: RequestInit = {},
    token?: string,
    timeoutMs = 10_000
  ): Promise<T> {
    const url = `${base}${path}`;
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeoutMs);
    let res: Response;
    try {
      res = await fetch(url, {
        ...init,
        signal: controller.signal,
        headers: {
          Accept: "application/json",
          "Content-Type": "application/json",
          Authorization: this.authHeader(token),
          ...(init.headers ?? {})
        }
      });
    } catch (err) {
      const detail = err instanceof Error && err.message ? ` (${err.message})` : "";
      throw new MusicServerError(
        "UNREACHABLE",
        `Could not reach server at ${base}${detail}. Check LAN or Tailscale connection.`
      );
    } finally {
      clearTimeout(timer);
    }
    if (res.status === 401 || res.status === 403) {
      throw new MusicServerError(
        path.includes("AuthenticateByName") ? "INVALID_CREDENTIALS" : "UNAUTHORIZED",
        path.includes("AuthenticateByName")
          ? "Incorrect username or password. Please check your Jellyfin credentials."
          : "Your session expired. Sign in again.",
        res.status
      );
    }
    if (!res.ok) {
      throw new MusicServerError("SERVER_ERROR", `Server returned HTTP ${res.status}`, res.status);
    }
    if (res.status === 204) return undefined as T;
    return (await res.json()) as T;
  }

  private requireSession(): AuthSession {
    if (!this.session) {
      throw new MusicServerError("UNAUTHORIZED", "Not signed in.");
    }
    return this.session;
  }

  async ping(serverURL: string): Promise<ServerInfo> {
    const base = this.normalizeBase(serverURL);
    const data = await this.requestJSON<{ ServerName?: string; Version?: string; Id?: string }>(
      base,
      "/System/Info/Public",
      {},
      undefined,
      3000
    );
    return {
      serverName: data.ServerName ?? "Jellyfin",
      version: data.Version ?? "unknown",
      serverId: data.Id ?? "unknown",
      baseURL: base
    };
  }

  async login(serverURL: string, username: string, password: string): Promise<AuthSession> {
    const base = this.normalizeBase(serverURL);
    const data = await this.requestJSON<{
      User: { Id: string; Name: string };
      AccessToken: string;
      ServerId?: string;
    }>(base, "/Users/AuthenticateByName", {
      method: "POST",
      body: JSON.stringify({ Username: username, Pw: password })
    });
    const session: AuthSession = {
      serverURL: base,
      userId: data.User.Id,
      username: data.User.Name,
      accessToken: data.AccessToken,
      serverId: data.ServerId ?? "jellyfin",
      isMock: false
    };
    this.session = session;
    return session;
  }

  async library(opts?: { since?: Date; searchTerm?: string }): Promise<LibrarySnapshot> {
    const sess = this.requireSession();
    const query = encodeQuery({
      userId: sess.userId,
      recursive: "true",
      includeItemTypes: "MusicArtist,MusicAlbum,Audio,MusicVideo,Playlist",
      fields:
        "Path,MediaSources,Overview,DateLastSaved,UserData,Artists,AlbumArtist,AlbumId,IndexNumber,RunTimeTicks,ProductionYear",
      searchTerm: opts?.searchTerm,
      minDateLastSaved: opts?.since ? opts.since.toISOString() : undefined
    });

    const res = await this.requestJSON<{ Items: JellyfinItemDTO[] }>(
      sess.serverURL,
      `/Items?${query}`,
      {},
      sess.accessToken
    );

    const nowMs = Date.now();
    const artists: Artist[] = [];
    const albums: Album[] = [];
    const rawTracks: Track[] = [];
    const musicVideos: MusicVideo[] = [];
    const playlists: Playlist[] = [];

    for (const item of res.Items ?? []) {
      const imageTag = item.ImageTags?.Primary;
      const pathStr = item.Path ?? "";
      const baseName = pathStr.split(/[\\/]/).pop() ?? item.Name;
      const dotIdx = baseName.lastIndexOf(".");
      const ext = dotIdx > 0 ? baseName.slice(dotIdx + 1).toLowerCase() : "m4a";
      const stem = dotIdx > 0 ? baseName.slice(0, dotIdx) : baseName;
      const ytId = extractYouTubeId(item.Overview) ?? extractYouTubeId(pathStr);

      if (item.Type === "MusicArtist") {
        artists.push({ id: item.Id, name: item.Name, imageTag });
      } else if (item.Type === "MusicAlbum") {
        albums.push({
          id: item.Id,
          title: item.Name,
          artistId: item.ArtistItems?.[0]?.Id,
          artistName: item.AlbumArtist ?? item.Artists?.[0] ?? "Unknown Artist",
          year: item.ProductionYear,
          imageTag,
          isPinned: false
        });
      } else if (item.Type === "Audio") {
        rawTracks.push({
          id: item.Id,
          title: item.Name,
          artistId: item.ArtistItems?.[0]?.Id,
          artistName: item.Artists?.[0] ?? item.AlbumArtist ?? "Unknown Artist",
          albumId: item.AlbumId,
          albumTitle: item.Album ?? `${item.Name} (Single)`,
          trackNumber: item.IndexNumber,
          durationSeconds: (item.RunTimeTicks ?? 0) / 10_000_000,
          fileExtension: ext,
          fileStem: stem,
          youtubeId: ytId,
          imageTag: imageTag ?? item.AlbumPrimaryImageTag,
          sizeBytes: item.MediaSources?.[0]?.Size ?? 0,
          isFavorite: Boolean(item.UserData?.IsFavorite),
          isPinned: false,
          playCount: item.UserData?.PlayCount ?? 0,
          lastPlayedAtMs: 0,
          updatedAtMs: nowMs
        });
      } else if (item.Type === "MusicVideo") {
        musicVideos.push({
          id: item.Id,
          title: item.Name,
          fileStem: stem,
          youtubeId: ytId,
          durationSeconds: (item.RunTimeTicks ?? 0) / 10_000_000,
          imageTag
        });
      } else if (item.Type === "Playlist") {
        const plItems = await this.requestJSON<{ Items: Array<{ Id: string }> }>(
          sess.serverURL,
          `/Playlists/${item.Id}/Items?userId=${encodeURIComponent(sess.userId)}`,
          {},
          sess.accessToken
        ).catch(() => ({ Items: [] }));
        playlists.push({
          id: item.Id,
          name: item.Name,
          trackIds: plItems.Items.map((x) => x.Id),
          keepDownloaded: false,
          updatedAtMs: nowMs
        });
      }
    }

    return {
      artists,
      albums,
      tracks: pairTracksWithVideos(rawTracks, musicVideos),
      musicVideos,
      playlists,
      syncedAtMs: nowMs
    };
  }

  audioURL(trackId: string): string {
    const sess = this.requireSession();
    const query = encodeQuery({
      UserId: sess.userId,
      DeviceId: this.deviceId,
      Container: "m4a,mp4,aac,mp3,flac,opus,ogg",
      AudioCodec: "aac",
      TranscodingContainer: "ts",
      TranscodingProtocol: "hls",
      MaxStreamingBitrate: "320000",
      ApiKey: sess.accessToken
    });
    return `${sess.serverURL}/Audio/${trackId}/universal?${query}`;
  }

  videoURL(videoId: string, startTimeTicks: number): string {
    const sess = this.requireSession();
    const query = encodeQuery({
      MediaSourceId: videoId,
      DeviceId: this.deviceId,
      VideoCodec: "h264",
      AudioCodec: "aac",
      StartTimeTicks: String(Math.max(0, Math.floor(startTimeTicks))),
      TranscodingMaxAudioChannels: "2",
      SegmentContainer: "ts",
      ApiKey: sess.accessToken
    });
    return `${sess.serverURL}/Videos/${videoId}/master.m3u8?${query}`;
  }

  downloadURL(trackId: string): string {
    const sess = this.requireSession();
    return `${sess.serverURL}/Items/${trackId}/Download?ApiKey=${encodeURIComponent(sess.accessToken)}`;
  }

  coverURL(itemId: string, tag?: string, maxWidth = 480): string | null {
    if (!this.session) return null;
    const query = encodeQuery({
      maxWidth: String(maxWidth),
      quality: "90",
      ApiKey: this.session.accessToken,
      tag
    });
    return `${this.session.serverURL}/Items/${itemId}/Images/Primary?${query}`;
  }

  async lyrics(trackId: string): Promise<LyricLine[]> {
    const sess = this.requireSession();
    try {
      const data = await this.requestJSON<{
        Lyrics?: Array<{ Start?: number; Text?: string }>;
      }>(sess.serverURL, `/Audio/${trackId}/Lyrics`, {}, sess.accessToken);
      return (data.Lyrics ?? [])
        .filter((l) => Boolean(l.Text))
        .map((l, idx) => ({
          id: `${trackId}-${idx}`,
          startSeconds: l.Start !== undefined ? l.Start / 10_000_000 : undefined,
          text: l.Text ?? ""
        }));
    } catch {
      return [];
    }
  }

  async createPlaylist(name: string, trackIds: string[]): Promise<Playlist> {
    const sess = this.requireSession();
    const data = await this.requestJSON<{ Id: string }>(
      sess.serverURL,
      "/Playlists",
      {
        method: "POST",
        body: JSON.stringify({
          Name: name,
          Ids: trackIds,
          UserId: sess.userId,
          MediaType: "Audio"
        })
      },
      sess.accessToken
    );
    return {
      id: data.Id,
      name,
      trackIds,
      keepDownloaded: false,
      updatedAtMs: Date.now()
    };
  }

  async addItemsToPlaylist(playlistId: string, trackIds: string[]): Promise<void> {
    const sess = this.requireSession();
    const query = encodeQuery({
      ids: trackIds.join(","),
      userId: sess.userId
    });
    await this.requestJSON<void>(
      sess.serverURL,
      `/Playlists/${playlistId}/Items?${query}`,
      { method: "POST" },
      sess.accessToken
    );
  }

  async removeItemsFromPlaylist(playlistId: string, trackIds: string[]): Promise<void> {
    const sess = this.requireSession();
    const query = encodeQuery({ entryIds: trackIds.join(",") });
    await this.requestJSON<void>(
      sess.serverURL,
      `/Playlists/${playlistId}/Items?${query}`,
      { method: "DELETE" },
      sess.accessToken
    );
  }

  async setFavorite(trackId: string, isFavorite: boolean): Promise<void> {
    const sess = this.requireSession();
    await this.requestJSON<void>(
      sess.serverURL,
      `/UserFavoriteItems/${trackId}?userId=${encodeURIComponent(sess.userId)}`,
      { method: isFavorite ? "POST" : "DELETE" },
      sess.accessToken
    );
  }

  async reportPlaybackStart(trackId: string, positionTicks: number): Promise<void> {
    await this.postSession("/Sessions/Playing", trackId, positionTicks, false);
  }

  async reportPlaybackProgress(
    trackId: string,
    positionTicks: number,
    isPaused: boolean
  ): Promise<void> {
    await this.postSession("/Sessions/Playing/Progress", trackId, positionTicks, isPaused);
  }

  async reportPlaybackStopped(trackId: string, positionTicks: number): Promise<void> {
    await this.postSession("/Sessions/Playing/Stopped", trackId, positionTicks, true);
  }

  private async postSession(
    path: string,
    trackId: string,
    positionTicks: number,
    isPaused: boolean
  ): Promise<void> {
    if (!this.session) return;
    await this.requestJSON<void>(
      this.session.serverURL,
      path,
      {
        method: "POST",
        body: JSON.stringify({
          ItemId: trackId,
          PositionTicks: Math.max(0, Math.floor(positionTicks)),
          IsPaused: isPaused
        })
      },
      this.session.accessToken
    ).catch(() => {});
  }

  async sync(operations: OutboxOperation[], since?: Date): Promise<SyncResult> {
    const applied: string[] = [];
    const sorted = [...operations].sort((a, b) => a.updatedAtMs - b.updatedAtMs);
    for (const op of sorted) {
      const payload = JSON.parse(op.payloadJSON || "{}") as Record<string, unknown>;
      if (op.type === "setFavorite") {
        await this.setFavorite(op.entityId, Boolean(payload.isFavorite));
      } else if (op.type === "createPlaylist") {
        await this.createPlaylist(
          String(payload.name ?? "Untitled"),
          (payload.trackIds as string[]) ?? []
        );
      } else if (op.type === "addPlaylistItem") {
        await this.addItemsToPlaylist(op.entityId, (payload.trackIds as string[]) ?? []);
      } else if (op.type === "removePlaylistItem") {
        await this.removeItemsFromPlaylist(op.entityId, (payload.trackIds as string[]) ?? []);
      } else if (op.type === "recordPlay") {
        await this.reportPlaybackStopped(op.entityId, Number(payload.positionTicks ?? 0));
      }
      applied.push(op.id);
    }
    const snapshot = await this.library({ since });
    return { appliedOperationIds: applied, snapshot };
  }
}

import type {
  Album,
  Artist,
  DownloadRecord,
  DownloadStatus,
  LibrarySnapshot,
  LyricLine,
  OutboxOperation,
  OutboxOpType,
  PlaybackSnapshot,
  Playlist,
  Track
} from "../types/models";

/**
 * Minimal async SQLite adapter compatible with both `expo-sqlite` (Android runtime)
 * and `bun:sqlite` (automated tests).
 */
export interface SQLiteAdapter {
  execAsync(sql: string): Promise<void>;
  runAsync(sql: string, params?: unknown[]): Promise<void>;
  getAllAsync<T>(sql: string, params?: unknown[]): Promise<T[]>;
  getFirstAsync<T>(sql: string, params?: unknown[]): Promise<T | null>;
}

export async function createExpoSQLiteAdapter(dbName = "vesper.db"): Promise<SQLiteAdapter> {
  const SQLite = await import("expo-sqlite");
  const db = await SQLite.openDatabaseAsync(dbName);
  return {
    execAsync: (sql) => db.execAsync(sql),
    runAsync: async (sql, params = []) => {
      await db.runAsync(sql, params as never[]);
    },
    getAllAsync: <T,>(sql: string, params: unknown[] = []) =>
      db.getAllAsync<T>(sql, params as never[]),
    getFirstAsync: <T,>(sql: string, params: unknown[] = []) =>
      db.getFirstAsync<T>(sql, params as never[])
  };
}

export class LocalDatabase {
  constructor(private readonly db: SQLiteAdapter) {}

  async init(): Promise<void> {
    await this.db.execAsync(`
      PRAGMA journal_mode = WAL;
      PRAGMA foreign_keys = ON;

      CREATE TABLE IF NOT EXISTS artists (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        image_tag TEXT
      );

      CREATE TABLE IF NOT EXISTS albums (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        artist_id TEXT,
        artist_name TEXT NOT NULL,
        year INTEGER,
        image_tag TEXT,
        is_pinned INTEGER NOT NULL DEFAULT 0
      );

      CREATE TABLE IF NOT EXISTS music_videos (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        file_stem TEXT NOT NULL,
        youtube_id TEXT,
        duration_seconds REAL NOT NULL DEFAULT 0,
        image_tag TEXT
      );

      CREATE TABLE IF NOT EXISTS tracks (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        artist_id TEXT,
        artist_name TEXT NOT NULL,
        album_id TEXT,
        album_title TEXT NOT NULL,
        track_number INTEGER,
        duration_seconds REAL NOT NULL DEFAULT 0,
        file_extension TEXT NOT NULL DEFAULT 'm4a',
        file_stem TEXT NOT NULL DEFAULT '',
        youtube_id TEXT,
        paired_video_id TEXT,
        image_tag TEXT,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        is_pinned INTEGER NOT NULL DEFAULT 0,
        play_count INTEGER NOT NULL DEFAULT 0,
        last_played_at_ms INTEGER NOT NULL DEFAULT 0,
        updated_at_ms INTEGER NOT NULL DEFAULT 0
      );

      CREATE TABLE IF NOT EXISTS playlists (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        keep_downloaded INTEGER NOT NULL DEFAULT 0,
        updated_at_ms INTEGER NOT NULL DEFAULT 0
      );

      CREATE TABLE IF NOT EXISTS playlist_tracks (
        playlist_id TEXT NOT NULL,
        track_id TEXT NOT NULL,
        position INTEGER NOT NULL,
        PRIMARY KEY (playlist_id, position),
        FOREIGN KEY (playlist_id) REFERENCES playlists(id) ON DELETE CASCADE
      );

      CREATE TABLE IF NOT EXISTS lyrics (
        track_id TEXT PRIMARY KEY,
        lines_json TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL DEFAULT 0
      );

      CREATE TABLE IF NOT EXISTS downloads (
        track_id TEXT PRIMARY KEY,
        status TEXT NOT NULL,
        local_uri TEXT,
        bytes_downloaded INTEGER NOT NULL DEFAULT 0,
        total_bytes INTEGER NOT NULL DEFAULT 0,
        error_message TEXT,
        updated_at_ms INTEGER NOT NULL DEFAULT 0
      );

      CREATE TABLE IF NOT EXISTS outbox (
        id TEXT PRIMARY KEY,
        op_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL
      );

      CREATE TABLE IF NOT EXISTS kv_state (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );

      CREATE INDEX IF NOT EXISTS idx_tracks_search ON tracks(title, artist_name, album_title);
      CREATE INDEX IF NOT EXISTS idx_tracks_last_played ON tracks(last_played_at_ms);
    `);
  }

  async clearLibraryData(): Promise<void> {
    await this.db.execAsync(`
      DELETE FROM playlist_tracks;
      DELETE FROM playlists;
      DELETE FROM tracks;
      DELETE FROM albums;
      DELETE FROM artists;
      DELETE FROM music_videos;
      DELETE FROM lyrics;
      DELETE FROM downloads;
      DELETE FROM outbox;
      DELETE FROM kv_state WHERE key = 'playback_snapshot';
    `);
  }

  async mergeSnapshot(snapshot: LibrarySnapshot): Promise<void> {
    for (const a of snapshot.artists) {
      await this.db.runAsync(
        `INSERT OR REPLACE INTO artists (id, name, image_tag) VALUES (?, ?, ?)`,
        [a.id, a.name, a.imageTag ?? null]
      );
    }
    for (const al of snapshot.albums) {
      await this.db.runAsync(
        `INSERT INTO albums (id, title, artist_id, artist_name, year, image_tag, is_pinned)
         VALUES (?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           title = excluded.title,
           artist_id = excluded.artist_id,
           artist_name = excluded.artist_name,
           year = excluded.year,
           image_tag = excluded.image_tag`,
        [al.id, al.title, al.artistId ?? null, al.artistName, al.year ?? null, al.imageTag ?? null, al.isPinned ? 1 : 0]
      );
    }
    for (const v of snapshot.musicVideos) {
      await this.db.runAsync(
        `INSERT OR REPLACE INTO music_videos (id, title, file_stem, youtube_id, duration_seconds, image_tag)
         VALUES (?, ?, ?, ?, ?, ?)`,
        [v.id, v.title, v.fileStem, v.youtubeId ?? null, v.durationSeconds, v.imageTag ?? null]
      );
    }
    for (const t of snapshot.tracks) {
      await this.db.runAsync(
        `INSERT INTO tracks (
           id, title, artist_id, artist_name, album_id, album_title, track_number,
           duration_seconds, file_extension, file_stem, youtube_id, paired_video_id,
           image_tag, size_bytes, is_favorite, is_pinned, play_count, last_played_at_ms, updated_at_ms
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           title = excluded.title,
           artist_id = excluded.artist_id,
           artist_name = excluded.artist_name,
           album_id = excluded.album_id,
           album_title = excluded.album_title,
           track_number = excluded.track_number,
           duration_seconds = excluded.duration_seconds,
           file_extension = excluded.file_extension,
           file_stem = excluded.file_stem,
           youtube_id = excluded.youtube_id,
           paired_video_id = excluded.paired_video_id,
           image_tag = excluded.image_tag,
           size_bytes = CASE WHEN excluded.size_bytes > 0 THEN excluded.size_bytes ELSE tracks.size_bytes END,
           is_favorite = CASE WHEN excluded.updated_at_ms >= tracks.updated_at_ms THEN excluded.is_favorite ELSE tracks.is_favorite END,
           play_count = MAX(tracks.play_count, excluded.play_count),
           last_played_at_ms = MAX(tracks.last_played_at_ms, excluded.last_played_at_ms),
           updated_at_ms = MAX(tracks.updated_at_ms, excluded.updated_at_ms)`,
        [
          t.id,
          t.title,
          t.artistId ?? null,
          t.artistName,
          t.albumId ?? null,
          t.albumTitle,
          t.trackNumber ?? null,
          t.durationSeconds,
          t.fileExtension,
          t.fileStem,
          t.youtubeId ?? null,
          t.pairedVideoId ?? null,
          t.imageTag ?? null,
          t.sizeBytes,
          t.isFavorite ? 1 : 0,
          t.isPinned ? 1 : 0,
          t.playCount,
          t.lastPlayedAtMs,
          t.updatedAtMs
        ]
      );
    }
    for (const pl of snapshot.playlists) {
      await this.upsertPlaylist(pl, true);
    }
  }

  async fetchArtists(): Promise<Artist[]> {
    const rows = await this.db.getAllAsync<{ id: string; name: string; image_tag: string | null }>(
      `SELECT id, name, image_tag FROM artists ORDER BY name COLLATE NOCASE ASC`
    );
    return rows.map((r) => ({ id: r.id, name: r.name, imageTag: r.image_tag ?? undefined }));
  }

  async fetchAlbums(): Promise<Album[]> {
    const rows = await this.db.getAllAsync<{
      id: string;
      title: string;
      artist_id: string | null;
      artist_name: string;
      year: number | null;
      image_tag: string | null;
      is_pinned: number;
    }>(`SELECT id, title, artist_id, artist_name, year, image_tag, is_pinned FROM albums ORDER BY title COLLATE NOCASE ASC`);
    return rows.map((r) => ({
      id: r.id,
      title: r.title,
      artistId: r.artist_id ?? undefined,
      artistName: r.artist_name,
      year: r.year ?? undefined,
      imageTag: r.image_tag ?? undefined,
      isPinned: r.is_pinned !== 0
    }));
  }

  async fetchTracks(search = ""): Promise<Track[]> {
    const q = search.trim();
    const rows = q
      ? await this.db.getAllAsync<Record<string, unknown>>(
          `SELECT * FROM tracks
           WHERE title LIKE ? COLLATE NOCASE
              OR artist_name LIKE ? COLLATE NOCASE
              OR album_title LIKE ? COLLATE NOCASE
           ORDER BY title COLLATE NOCASE ASC`,
          [`%${q}%`, `%${q}%`, `%${q}%`]
        )
      : await this.db.getAllAsync<Record<string, unknown>>(
          `SELECT * FROM tracks ORDER BY album_title COLLATE NOCASE ASC, COALESCE(track_number, 9999) ASC, title COLLATE NOCASE ASC`
        );

    return rows.map((r) => ({
      id: String(r.id),
      title: String(r.title),
      artistId: r.artist_id ? String(r.artist_id) : undefined,
      artistName: String(r.artist_name),
      albumId: r.album_id ? String(r.album_id) : undefined,
      albumTitle: String(r.album_title),
      trackNumber: r.track_number != null ? Number(r.track_number) : undefined,
      durationSeconds: Number(r.duration_seconds ?? 0),
      fileExtension: String(r.file_extension ?? "m4a"),
      fileStem: String(r.file_stem ?? ""),
      youtubeId: r.youtube_id ? String(r.youtube_id) : undefined,
      pairedVideoId: r.paired_video_id ? String(r.paired_video_id) : undefined,
      imageTag: r.image_tag ? String(r.image_tag) : undefined,
      sizeBytes: Number(r.size_bytes ?? 0),
      isFavorite: Number(r.is_favorite ?? 0) !== 0,
      isPinned: Number(r.is_pinned ?? 0) !== 0,
      playCount: Number(r.play_count ?? 0),
      lastPlayedAtMs: Number(r.last_played_at_ms ?? 0),
      updatedAtMs: Number(r.updated_at_ms ?? 0)
    }));
  }

  async fetchPlaylists(): Promise<Playlist[]> {
    const rows = await this.db.getAllAsync<{
      id: string;
      name: string;
      keep_downloaded: number;
      updated_at_ms: number;
    }>(`SELECT id, name, keep_downloaded, updated_at_ms FROM playlists ORDER BY name COLLATE NOCASE ASC`);
    const result: Playlist[] = [];
    for (const r of rows) {
      const items = await this.db.getAllAsync<{ track_id: string }>(
        `SELECT track_id FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC`,
        [r.id]
      );
      result.push({
        id: r.id,
        name: r.name,
        trackIds: items.map((x) => x.track_id),
        keepDownloaded: r.keep_downloaded !== 0,
        updatedAtMs: Number(r.updated_at_ms ?? 0)
      });
    }
    return result;
  }

  async upsertPlaylist(playlist: Playlist, preserveKeepDownloaded = false): Promise<void> {
    if (preserveKeepDownloaded) {
      await this.db.runAsync(
        `INSERT INTO playlists (id, name, keep_downloaded, updated_at_ms)
         VALUES (?, ?, ?, ?)
         ON CONFLICT(id) DO UPDATE SET
           name = excluded.name,
           updated_at_ms = MAX(playlists.updated_at_ms, excluded.updated_at_ms)`,
        [playlist.id, playlist.name, playlist.keepDownloaded ? 1 : 0, playlist.updatedAtMs]
      );
    } else {
      await this.db.runAsync(
        `INSERT OR REPLACE INTO playlists (id, name, keep_downloaded, updated_at_ms) VALUES (?, ?, ?, ?)`,
        [playlist.id, playlist.name, playlist.keepDownloaded ? 1 : 0, playlist.updatedAtMs]
      );
    }
    await this.db.runAsync(`DELETE FROM playlist_tracks WHERE playlist_id = ?`, [playlist.id]);
    for (let i = 0; i < playlist.trackIds.length; i++) {
      await this.db.runAsync(
        `INSERT INTO playlist_tracks (playlist_id, track_id, position) VALUES (?, ?, ?)`,
        [playlist.id, playlist.trackIds[i], i]
      );
    }
  }

  async setTrackFavorite(trackId: string, isFavorite: boolean, updatedAtMs: number): Promise<void> {
    await this.db.runAsync(
      `UPDATE tracks SET is_favorite = ?, updated_at_ms = ? WHERE id = ?`,
      [isFavorite ? 1 : 0, updatedAtMs, trackId]
    );
  }

  async setTrackPinned(trackId: string, isPinned: boolean): Promise<void> {
    await this.db.runAsync(`UPDATE tracks SET is_pinned = ? WHERE id = ?`, [isPinned ? 1 : 0, trackId]);
  }

  async setAlbumPinned(albumId: string, isPinned: boolean): Promise<void> {
    await this.db.runAsync(`UPDATE albums SET is_pinned = ? WHERE id = ?`, [isPinned ? 1 : 0, albumId]);
  }

  async setPlaylistKeepDownloaded(playlistId: string, keepDownloaded: boolean): Promise<void> {
    await this.db.runAsync(`UPDATE playlists SET keep_downloaded = ? WHERE id = ?`, [
      keepDownloaded ? 1 : 0,
      playlistId
    ]);
  }

  async recordTrackPlayed(trackId: string, playedAtMs: number): Promise<void> {
    await this.db.runAsync(
      `UPDATE tracks SET play_count = play_count + 1, last_played_at_ms = MAX(last_played_at_ms, ?) WHERE id = ?`,
      [playedAtMs, trackId]
    );
  }

  async saveLyrics(trackId: string, lines: LyricLine[]): Promise<void> {
    await this.db.runAsync(
      `INSERT OR REPLACE INTO lyrics (track_id, lines_json, updated_at_ms) VALUES (?, ?, ?)`,
      [trackId, JSON.stringify(lines), Date.now()]
    );
  }

  async fetchLyrics(trackId: string): Promise<LyricLine[] | null> {
    const row = await this.db.getFirstAsync<{ lines_json: string }>(
      `SELECT lines_json FROM lyrics WHERE track_id = ?`,
      [trackId]
    );
    return row ? (JSON.parse(row.lines_json) as LyricLine[]) : null;
  }

  async upsertDownload(record: DownloadRecord): Promise<void> {
    await this.db.runAsync(
      `INSERT OR REPLACE INTO downloads (track_id, status, local_uri, bytes_downloaded, total_bytes, error_message, updated_at_ms)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
      [
        record.trackId,
        record.status,
        record.localUri ?? null,
        record.bytesDownloaded,
        record.totalBytes,
        record.errorMessage ?? null,
        record.updatedAtMs
      ]
    );
  }

  async deleteDownload(trackId: string): Promise<void> {
    await this.db.runAsync(`DELETE FROM downloads WHERE track_id = ?`, [trackId]);
  }

  async fetchDownloads(): Promise<DownloadRecord[]> {
    const rows = await this.db.getAllAsync<{
      track_id: string;
      status: DownloadStatus;
      local_uri: string | null;
      bytes_downloaded: number;
      total_bytes: number;
      error_message: string | null;
      updated_at_ms: number;
    }>(`SELECT * FROM downloads`);
    return rows.map((r) => ({
      trackId: r.track_id,
      status: r.status,
      localUri: r.local_uri ?? undefined,
      bytesDownloaded: Number(r.bytes_downloaded ?? 0),
      totalBytes: Number(r.total_bytes ?? 0),
      errorMessage: r.error_message ?? undefined,
      updatedAtMs: Number(r.updated_at_ms ?? 0)
    }));
  }

  async fetchEvictionCandidates(protectingIds: Set<string> = new Set()): Promise<DownloadRecord[]> {
    const rows = await this.db.getAllAsync<{
      track_id: string;
      status: DownloadStatus;
      local_uri: string | null;
      bytes_downloaded: number;
      total_bytes: number;
      error_message: string | null;
      updated_at_ms: number;
    }>(`
      SELECT d.track_id, d.status, d.local_uri, d.bytes_downloaded, d.total_bytes, d.error_message, d.updated_at_ms
      FROM downloads d
      JOIN tracks t ON t.id = d.track_id
      LEFT JOIN albums a ON a.id = t.album_id
      WHERE d.status = 'completed'
        AND t.is_favorite = 0
        AND t.is_pinned = 0
        AND COALESCE(a.is_pinned, 0) = 0
        AND NOT EXISTS (
          SELECT 1 FROM playlist_tracks pt
          JOIN playlists p ON p.id = pt.playlist_id
          WHERE pt.track_id = t.id AND p.keep_downloaded = 1
        )
      ORDER BY t.last_played_at_ms ASC, d.updated_at_ms ASC
    `);
    return rows
      .filter((r) => !protectingIds.has(r.track_id))
      .map((r) => ({
        trackId: r.track_id,
        status: r.status,
        localUri: r.local_uri ?? undefined,
        bytesDownloaded: Number(r.bytes_downloaded ?? 0),
        totalBytes: Number(r.total_bytes ?? 0),
        errorMessage: r.error_message ?? undefined,
        updatedAtMs: Number(r.updated_at_ms ?? 0)
      }));
  }

  async enqueueOutbox(op: OutboxOperation): Promise<void> {
    await this.db.runAsync(
      `INSERT OR REPLACE INTO outbox (id, op_type, entity_id, payload_json, updated_at_ms) VALUES (?, ?, ?, ?, ?)`,
      [op.id, op.type, op.entityId, op.payloadJSON, op.updatedAtMs]
    );
  }

  async fetchOutbox(): Promise<OutboxOperation[]> {
    const rows = await this.db.getAllAsync<{
      id: string;
      op_type: OutboxOpType;
      entity_id: string;
      payload_json: string;
      updated_at_ms: number;
    }>(`SELECT id, op_type, entity_id, payload_json, updated_at_ms FROM outbox ORDER BY updated_at_ms ASC`);
    return rows.map((r) => ({
      id: r.id,
      type: r.op_type,
      entityId: r.entity_id,
      payloadJSON: r.payload_json,
      updatedAtMs: Number(r.updated_at_ms)
    }));
  }

  async removeOutbox(ids: string[]): Promise<void> {
    for (const id of ids) {
      await this.db.runAsync(`DELETE FROM outbox WHERE id = ?`, [id]);
    }
  }

  async setKV(key: string, value: string): Promise<void> {
    await this.db.runAsync(`INSERT OR REPLACE INTO kv_state (key, value) VALUES (?, ?)`, [key, value]);
  }

  async getKV(key: string): Promise<string | null> {
    const row = await this.db.getFirstAsync<{ value: string }>(
      `SELECT value FROM kv_state WHERE key = ?`,
      [key]
    );
    return row?.value ?? null;
  }

  async savePlaybackSnapshot(snapshot: PlaybackSnapshot): Promise<void> {
    await this.setKV("playback_snapshot", JSON.stringify(snapshot));
  }

  async loadPlaybackSnapshot(): Promise<PlaybackSnapshot | null> {
    const raw = await this.getKV("playback_snapshot");
    return raw ? (JSON.parse(raw) as PlaybackSnapshot) : null;
  }
}

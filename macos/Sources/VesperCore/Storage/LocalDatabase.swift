import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class SQLiteHandleBox: @unchecked Sendable {
    var ptr: OpaquePointer?
    init(_ ptr: OpaquePointer?) { self.ptr = ptr }
    deinit {
        if let ptr { sqlite3_close(ptr) }
    }
}

/// Local SQLite mirror of the full library metadata, downloads, offline outbox, and playback state.
public actor LocalDatabase {
    private let handleBox: SQLiteHandleBox
    private var db: OpaquePointer? { handleBox.ptr }
    public let dbURL: URL

    public init(dbURL: URL) throws {
        self.dbURL = dbURL
        try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        if sqlite3_open_v2(dbURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open failed"
            if let handle { sqlite3_close(handle) }
            throw NSError(domain: "VesperSQLite", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        self.handleBox = SQLiteHandleBox(handle)
        try Self.bootstrapSchema(db: handle)
    }

    private static func bootstrapSchema(db: OpaquePointer?) throws {
        let sql = """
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
            local_relative_path TEXT,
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
        CREATE INDEX IF NOT EXISTS idx_tracks_album ON tracks(album_id);
        CREATE INDEX IF NOT EXISTS idx_tracks_last_played ON tracks(last_played_at_ms);
        """
        try execRaw(db: db, sql: sql)
    }

    private static func execRaw(db: OpaquePointer?, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite error \(rc)"
            sqlite3_free(errMsg)
            throw NSError(domain: "VesperSQLite", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func exec(_ sql: String) throws {
        try Self.execRaw(db: db, sql: sql)
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, index, value, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnString(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let cstr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cstr)
    }

    // MARK: - Library Save / Query

    public func clearLibraryData() throws {
        try exec("""
        BEGIN IMMEDIATE TRANSACTION;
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
        COMMIT;
        """)
    }

    public func purgeMockData() throws {
        try exec("""
        BEGIN IMMEDIATE TRANSACTION;
        DELETE FROM playlist_tracks WHERE track_id LIKE 'tr-%' OR playlist_id LIKE 'pl-demo-%';
        DELETE FROM playlists WHERE id LIKE 'pl-demo-%';
        DELETE FROM tracks WHERE id LIKE 'tr-%';
        DELETE FROM albums WHERE id LIKE 'alb-%';
        DELETE FROM artists WHERE id LIKE 'art-%';
        DELETE FROM music_videos WHERE id LIKE 'mv-%' OR id LIKE 'vid-tr-%';
        DELETE FROM lyrics WHERE track_id LIKE 'tr-%';
        DELETE FROM downloads WHERE track_id LIKE 'tr-%';
        COMMIT;
        """)
    }

    public func mergeSnapshot(_ snapshot: LibrarySnapshot) throws {
        try exec("BEGIN IMMEDIATE TRANSACTION;")
        do {
            for artist in snapshot.artists {
                let sql = "INSERT OR REPLACE INTO artists (id, name, image_tag) VALUES (?, ?, ?);"
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { continue }
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, artist.id)
                bindText(stmt, 2, artist.name)
                bindText(stmt, 3, artist.imageTag)
                sqlite3_step(stmt)
            }

            for album in snapshot.albums {
                let sql = """
                INSERT INTO albums (id, title, artist_id, artist_name, year, image_tag, is_pinned)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    title = excluded.title,
                    artist_id = excluded.artist_id,
                    artist_name = excluded.artist_name,
                    year = excluded.year,
                    image_tag = excluded.image_tag;
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { continue }
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, album.id)
                bindText(stmt, 2, album.title)
                bindText(stmt, 3, album.artistId)
                bindText(stmt, 4, album.artistName)
                if let y = album.year { sqlite3_bind_int(stmt, 5, Int32(y)) } else { sqlite3_bind_null(stmt, 5) }
                bindText(stmt, 6, album.imageTag)
                sqlite3_bind_int(stmt, 7, album.isPinned ? 1 : 0)
                sqlite3_step(stmt)
            }

            for video in snapshot.musicVideos {
                let sql = """
                INSERT OR REPLACE INTO music_videos (id, title, file_stem, youtube_id, duration_seconds, image_tag)
                VALUES (?, ?, ?, ?, ?, ?);
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { continue }
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, video.id)
                bindText(stmt, 2, video.title)
                bindText(stmt, 3, video.fileStem)
                bindText(stmt, 4, video.youtubeId)
                sqlite3_bind_double(stmt, 5, video.durationSeconds)
                bindText(stmt, 6, video.imageTag)
                sqlite3_step(stmt)
            }

            for track in snapshot.tracks {
                // Preserve local pins, last_played_at_ms, and newer local favorite edits (LWW)
                let sql = """
                INSERT INTO tracks (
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
                    updated_at_ms = MAX(tracks.updated_at_ms, excluded.updated_at_ms);
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { continue }
                defer { sqlite3_finalize(stmt) }
                bindText(stmt, 1, track.id)
                bindText(stmt, 2, track.title)
                bindText(stmt, 3, track.artistId)
                bindText(stmt, 4, track.artistName)
                bindText(stmt, 5, track.albumId)
                bindText(stmt, 6, track.albumTitle)
                if let tn = track.trackNumber { sqlite3_bind_int(stmt, 7, Int32(tn)) } else { sqlite3_bind_null(stmt, 7) }
                sqlite3_bind_double(stmt, 8, track.durationSeconds)
                bindText(stmt, 9, track.fileExtension)
                bindText(stmt, 10, track.fileStem)
                bindText(stmt, 11, track.youtubeId)
                bindText(stmt, 12, track.pairedVideoId)
                bindText(stmt, 13, track.imageTag)
                sqlite3_bind_int64(stmt, 14, track.sizeBytes)
                sqlite3_bind_int(stmt, 15, track.isFavorite ? 1 : 0)
                sqlite3_bind_int(stmt, 16, track.isPinned ? 1 : 0)
                sqlite3_bind_int(stmt, 17, Int32(track.playCount))
                sqlite3_bind_int64(stmt, 18, track.lastPlayedAtMs)
                sqlite3_bind_int64(stmt, 19, track.updatedAtMs)
                sqlite3_step(stmt)
            }

            for playlist in snapshot.playlists {
                let sql = """
                INSERT INTO playlists (id, name, keep_downloaded, updated_at_ms)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    name = excluded.name,
                    updated_at_ms = MAX(playlists.updated_at_ms, excluded.updated_at_ms);
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    bindText(stmt, 1, playlist.id)
                    bindText(stmt, 2, playlist.name)
                    sqlite3_bind_int(stmt, 3, playlist.keepDownloaded ? 1 : 0)
                    sqlite3_bind_int64(stmt, 4, playlist.updatedAtMs)
                    sqlite3_step(stmt)
                    sqlite3_finalize(stmt)
                }

                var delStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM playlist_tracks WHERE playlist_id = ?;", -1, &delStmt, nil) == SQLITE_OK {
                    bindText(delStmt, 1, playlist.id)
                    sqlite3_step(delStmt)
                    sqlite3_finalize(delStmt)
                }

                for (pos, tid) in playlist.trackIds.enumerated() {
                    var insStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, "INSERT INTO playlist_tracks (playlist_id, track_id, position) VALUES (?, ?, ?);", -1, &insStmt, nil) == SQLITE_OK {
                        bindText(insStmt, 1, playlist.id)
                        bindText(insStmt, 2, tid)
                        sqlite3_bind_int(insStmt, 3, Int32(pos))
                        sqlite3_step(insStmt)
                        sqlite3_finalize(insStmt)
                    }
                }
            }

            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    public func fetchArtists() -> [Artist] {
        var result: [Artist] = []
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, name, image_tag FROM artists ORDER BY name COLLATE NOCASE ASC;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let id = columnString(stmt, 0), let name = columnString(stmt, 1) {
                result.append(Artist(id: id, name: name, imageTag: columnString(stmt, 2)))
            }
        }
        return result
    }

    public func fetchAlbums() -> [Album] {
        var result: [Album] = []
        var stmt: OpaquePointer?
        let sql = "SELECT id, title, artist_id, artist_name, year, image_tag, is_pinned FROM albums ORDER BY title COLLATE NOCASE ASC;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let id = columnString(stmt, 0), let title = columnString(stmt, 1), let artistName = columnString(stmt, 3) {
                let year: Int? = sqlite3_column_type(stmt, 4) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 4))
                result.append(Album(
                    id: id,
                    title: title,
                    artistId: columnString(stmt, 2),
                    artistName: artistName,
                    year: year,
                    imageTag: columnString(stmt, 5),
                    isPinned: sqlite3_column_int(stmt, 6) != 0
                ))
            }
        }
        return result
    }

    public func fetchTracks(search: String? = nil) -> [Track] {
        var result: [Track] = []
        var stmt: OpaquePointer?
        let trimmed = search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let sql: String
        if trimmed.isEmpty {
            sql = """
            SELECT id, title, artist_id, artist_name, album_id, album_title, track_number,
                   duration_seconds, file_extension, file_stem, youtube_id, paired_video_id,
                   image_tag, size_bytes, is_favorite, is_pinned, play_count, last_played_at_ms, updated_at_ms
            FROM tracks
            ORDER BY album_title COLLATE NOCASE ASC, COALESCE(track_number, 9999) ASC, title COLLATE NOCASE ASC;
            """
        } else {
            sql = """
            SELECT id, title, artist_id, artist_name, album_id, album_title, track_number,
                   duration_seconds, file_extension, file_stem, youtube_id, paired_video_id,
                   image_tag, size_bytes, is_favorite, is_pinned, play_count, last_played_at_ms, updated_at_ms
            FROM tracks
            WHERE title LIKE ? COLLATE NOCASE
               OR artist_name LIKE ? COLLATE NOCASE
               OR album_title LIKE ? COLLATE NOCASE
            ORDER BY title COLLATE NOCASE ASC;
            """
        }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        if !trimmed.isEmpty {
            let pattern = "%\(trimmed)%"
            bindText(stmt, 1, pattern)
            bindText(stmt, 2, pattern)
            bindText(stmt, 3, pattern)
        }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnString(stmt, 0),
                  let title = columnString(stmt, 1),
                  let artistName = columnString(stmt, 3),
                  let albumTitle = columnString(stmt, 5) else { continue }
            let tn: Int? = sqlite3_column_type(stmt, 6) == SQLITE_NULL ? nil : Int(sqlite3_column_int(stmt, 6))
            result.append(Track(
                id: id,
                title: title,
                artistId: columnString(stmt, 2),
                artistName: artistName,
                albumId: columnString(stmt, 4),
                albumTitle: albumTitle,
                trackNumber: tn,
                durationSeconds: sqlite3_column_double(stmt, 7),
                fileExtension: columnString(stmt, 8) ?? "m4a",
                fileStem: columnString(stmt, 9) ?? "",
                youtubeId: columnString(stmt, 10),
                pairedVideoId: columnString(stmt, 11),
                imageTag: columnString(stmt, 12),
                sizeBytes: sqlite3_column_int64(stmt, 13),
                isFavorite: sqlite3_column_int(stmt, 14) != 0,
                isPinned: sqlite3_column_int(stmt, 15) != 0,
                playCount: Int(sqlite3_column_int(stmt, 16)),
                lastPlayedAtMs: sqlite3_column_int64(stmt, 17),
                updatedAtMs: sqlite3_column_int64(stmt, 18)
            ))
        }
        return result
    }

    public func fetchPlaylists() -> [Playlist] {
        var lists: [Playlist] = []
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, name, keep_downloaded, updated_at_ms FROM playlists ORDER BY name COLLATE NOCASE ASC;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnString(stmt, 0), let name = columnString(stmt, 1) else { continue }
            let keep = sqlite3_column_int(stmt, 2) != 0
            let updated = sqlite3_column_int64(stmt, 3)
            lists.append(Playlist(id: id, name: name, trackIds: fetchTrackIds(forPlaylist: id), keepDownloaded: keep, updatedAtMs: updated))
        }
        return lists
    }

    private func fetchTrackIds(forPlaylist playlistId: String) -> [String] {
        var ids: [String] = []
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT track_id FROM playlist_tracks WHERE playlist_id = ? ORDER BY position ASC;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, playlistId)
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let tid = columnString(stmt, 0) { ids.append(tid) }
        }
        return ids
    }

    // MARK: - Local Mutations (Track / Album / Playlist)

    public func setTrackFavorite(trackId: String, isFavorite: Bool, updatedAtMs: Int64) throws {
        var stmt: OpaquePointer?
        let sql = "UPDATE tracks SET is_favorite = ?, updated_at_ms = ? WHERE id = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, isFavorite ? 1 : 0)
        sqlite3_bind_int64(stmt, 2, updatedAtMs)
        bindText(stmt, 3, trackId)
        sqlite3_step(stmt)
    }

    public func setTrackPinned(trackId: String, isPinned: Bool) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "UPDATE tracks SET is_pinned = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
        bindText(stmt, 2, trackId)
        sqlite3_step(stmt)
    }

    public func setAlbumPinned(albumId: String, isPinned: Bool) throws {
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "UPDATE albums SET is_pinned = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
            bindText(stmt, 2, albumId)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    public func setPlaylistKeepDownloaded(playlistId: String, keepDownloaded: Bool) throws {
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "UPDATE playlists SET keep_downloaded = ? WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int(stmt, 1, keepDownloaded ? 1 : 0)
            bindText(stmt, 2, playlistId)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    public func recordTrackPlayed(trackId: String, playedAtMs: Int64) throws {
        var stmt: OpaquePointer?
        let sql = "UPDATE tracks SET play_count = play_count + 1, last_played_at_ms = MAX(last_played_at_ms, ?) WHERE id = ?;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, playedAtMs)
        bindText(stmt, 2, trackId)
        sqlite3_step(stmt)
    }

    public func upsertPlaylist(_ playlist: Playlist) throws {
        try exec("BEGIN IMMEDIATE TRANSACTION;")
        do {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO playlists (id, name, keep_downloaded, updated_at_ms) VALUES (?, ?, ?, ?);", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, playlist.id)
                bindText(stmt, 2, playlist.name)
                sqlite3_bind_int(stmt, 3, playlist.keepDownloaded ? 1 : 0)
                sqlite3_bind_int64(stmt, 4, playlist.updatedAtMs)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
            var del: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM playlist_tracks WHERE playlist_id = ?;", -1, &del, nil) == SQLITE_OK {
                bindText(del, 1, playlist.id)
                sqlite3_step(del)
                sqlite3_finalize(del)
            }
            for (i, tid) in playlist.trackIds.enumerated() {
                var ins: OpaquePointer?
                if sqlite3_prepare_v2(db, "INSERT INTO playlist_tracks (playlist_id, track_id, position) VALUES (?, ?, ?);", -1, &ins, nil) == SQLITE_OK {
                    bindText(ins, 1, playlist.id)
                    bindText(ins, 2, tid)
                    sqlite3_bind_int(ins, 3, Int32(i))
                    sqlite3_step(ins)
                    sqlite3_finalize(ins)
                }
            }
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    // MARK: - Lyrics Cache

    public func saveLyrics(trackId: String, lines: [LyricLine]) throws {
        let data = try JSONEncoder().encode(lines)
        let json = String(decoding: data, as: UTF8.self)
        var stmt: OpaquePointer?
        let sql = "INSERT OR REPLACE INTO lyrics (track_id, lines_json, updated_at_ms) VALUES (?, ?, ?);"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, trackId)
        bindText(stmt, 2, json)
        sqlite3_bind_int64(stmt, 3, Int64(Date().timeIntervalSince1970 * 1000))
        sqlite3_step(stmt)
    }

    public func fetchLyrics(trackId: String) -> [LyricLine]? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT lines_json FROM lyrics WHERE track_id = ?;", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, trackId)
        guard sqlite3_step(stmt) == SQLITE_ROW, let json = columnString(stmt, 0) else { return nil }
        return try? JSONDecoder().decode([LyricLine].self, from: Data(json.utf8))
    }

    // MARK: - Downloads & LRU Eviction

    public func upsertDownload(_ record: DownloadRecord) throws {
        var stmt: OpaquePointer?
        let sql = """
        INSERT OR REPLACE INTO downloads
        (track_id, status, local_relative_path, bytes_downloaded, total_bytes, error_message, updated_at_ms)
        VALUES (?, ?, ?, ?, ?, ?, ?);
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, record.trackId)
        bindText(stmt, 2, record.status.rawValue)
        bindText(stmt, 3, record.localRelativePath)
        sqlite3_bind_int64(stmt, 4, record.bytesDownloaded)
        sqlite3_bind_int64(stmt, 5, record.totalBytes)
        bindText(stmt, 6, record.errorMessage)
        sqlite3_bind_int64(stmt, 7, record.updatedAtMs)
        sqlite3_step(stmt)
    }

    public func deleteDownload(trackId: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "DELETE FROM downloads WHERE track_id = ?;", -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, trackId)
        sqlite3_step(stmt)
    }

    public func fetchDownloads() -> [DownloadRecord] {
        var records: [DownloadRecord] = []
        var stmt: OpaquePointer?
        let sql = "SELECT track_id, status, local_relative_path, bytes_downloaded, total_bytes, error_message, updated_at_ms FROM downloads;"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let tid = columnString(stmt, 0),
                  let rawStatus = columnString(stmt, 1),
                  let status = DownloadStatus(rawValue: rawStatus) else { continue }
            records.append(DownloadRecord(
                trackId: tid,
                status: status,
                localRelativePath: columnString(stmt, 2),
                bytesDownloaded: sqlite3_column_int64(stmt, 3),
                totalBytes: sqlite3_column_int64(stmt, 4),
                errorMessage: columnString(stmt, 5),
                updatedAtMs: sqlite3_column_int64(stmt, 6)
            ))
        }
        return records
    }

    /// Returns completed downloads that are NOT pinned (not favorite, not track-pinned, not album-pinned,
    /// and not in any keep-downloaded playlist), ordered least-recently-played first.
    public func fetchEvictionCandidates(excludingTrackIds: Set<String> = []) -> [DownloadRecord] {
        var records: [DownloadRecord] = []
        var stmt: OpaquePointer?
        let sql = """
        SELECT d.track_id, d.status, d.local_relative_path, d.bytes_downloaded, d.total_bytes, d.error_message, d.updated_at_ms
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
        ORDER BY t.last_played_at_ms ASC, d.updated_at_ms ASC;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let tid = columnString(stmt, 0),
                  !excludingTrackIds.contains(tid),
                  let rawStatus = columnString(stmt, 1),
                  let status = DownloadStatus(rawValue: rawStatus) else { continue }
            records.append(DownloadRecord(
                trackId: tid,
                status: status,
                localRelativePath: columnString(stmt, 2),
                bytesDownloaded: sqlite3_column_int64(stmt, 3),
                totalBytes: sqlite3_column_int64(stmt, 4),
                errorMessage: columnString(stmt, 5),
                updatedAtMs: sqlite3_column_int64(stmt, 6)
            ))
        }
        return records
    }

    public func isTrackPinned(_ trackId: String) -> Bool {
        var stmt: OpaquePointer?
        let sql = """
        SELECT 1
        FROM tracks t
        LEFT JOIN albums a ON a.id = t.album_id
        WHERE t.id = ?
          AND (
              t.is_favorite = 1
              OR t.is_pinned = 1
              OR COALESCE(a.is_pinned, 0) = 1
              OR EXISTS (
                  SELECT 1 FROM playlist_tracks pt
                  JOIN playlists p ON p.id = pt.playlist_id
                  WHERE pt.track_id = t.id AND p.keep_downloaded = 1
              )
          )
        LIMIT 1;
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, trackId)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    // MARK: - Offline Outbox

    public func enqueueOutbox(_ op: OutboxOperation) throws {
        var stmt: OpaquePointer?
        let sql = "INSERT OR REPLACE INTO outbox (id, op_type, entity_id, payload_json, updated_at_ms) VALUES (?, ?, ?, ?, ?);"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, op.id)
        bindText(stmt, 2, op.type.rawValue)
        bindText(stmt, 3, op.entityId)
        bindText(stmt, 4, op.payloadJSON)
        sqlite3_bind_int64(stmt, 5, op.updatedAtMs)
        sqlite3_step(stmt)
    }

    public func fetchOutbox() -> [OutboxOperation] {
        var ops: [OutboxOperation] = []
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, op_type, entity_id, payload_json, updated_at_ms FROM outbox ORDER BY updated_at_ms ASC;", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let id = columnString(stmt, 0),
                  let rawType = columnString(stmt, 1),
                  let opType = OutboxOpType(rawValue: rawType),
                  let entityId = columnString(stmt, 2),
                  let payload = columnString(stmt, 3) else { continue }
            ops.append(OutboxOperation(
                id: id,
                type: opType,
                entityId: entityId,
                payloadJSON: payload,
                updatedAtMs: sqlite3_column_int64(stmt, 4)
            ))
        }
        return ops
    }

    public func removeOutbox(ids: [String]) throws {
        for id in ids {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM outbox WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
                bindText(stmt, 1, id)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    // MARK: - Key-Value State (Playback snapshot, storage cap, last sync)

    public func setKV(key: String, value: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO kv_state (key, value) VALUES (?, ?);", -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        bindText(stmt, 2, value)
        sqlite3_step(stmt)
    }

    public func getKV(key: String) -> String? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT value FROM kv_state WHERE key = ?;", -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return columnString(stmt, 0)
    }

    public func savePlaybackSnapshot(_ snapshot: PlaybackSnapshot) throws {
        let data = try JSONEncoder().encode(snapshot)
        try setKV(key: "playback_snapshot", value: String(decoding: data, as: UTF8.self))
    }

    public func loadPlaybackSnapshot() -> PlaybackSnapshot? {
        guard let raw = getKV(key: "playback_snapshot") else { return nil }
        return try? JSONDecoder().decode(PlaybackSnapshot.self, from: Data(raw.utf8))
    }
}

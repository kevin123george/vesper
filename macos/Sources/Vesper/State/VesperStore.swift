import Foundation
import SwiftUI
import Observation
import VesperCore

public enum NavSection: Hashable, Sendable {
    case home
    case songs
    case albums
    case artists
    case playlists
    case playlist(String)
    case downloads
    case settings
}

@Observable
@MainActor
public final class VesperStore {
    // Session & Connection
    public var session: AuthSession?
    public var serverURLInput: String = AppBrand.defaultLanURL
    public var usernameInput: String = ""
    public var passwordInput: String = ""
    public var serverStatusMessage: String?
    public var authErrorMessage: String?
    public var isConnecting: Bool = false
    public var isOnline: Bool = true
    public var isSyncing: Bool = false
    public var pendingOutboxCount: Int = 0

    // Navigation & UI panels
    public var selectedSection: NavSection = .home
    public var searchQuery: String = ""
    public var showLyricsPanel: Bool = false
    public var showQueuePanel: Bool = false
    public var newPlaylistName: String = ""

    // Library (always sourced from local SQLite mirror -> works 100% offline)
    public var artists: [Artist] = []
    public var albums: [Album] = []
    public var tracks: [Track] = []
    public var playlists: [Playlist] = []
    public var downloads: [String: DownloadRecord] = [:]
    public var currentLyrics: [LyricLine] = []
    public var usedDownloadBytes: Int64 = 0
    public var storageCapMB: Int = 10_240 // 10 GB default

    public let playback: PlaybackEngine

    private var server: any MusicServer
    private let database: LocalDatabase
    private let downloadManager: DownloadManager
    private let credentialStore: any SessionCredentialStore
    private let appSupportDir: URL

    public init(headless: Bool = false, demoAutoLogin: Bool = false) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent(AppBrand.appName, isDirectory: true)
        self.appSupportDir = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let dbURL = base.appendingPathComponent("vesper.sqlite")
        let downloadsDir = base.appendingPathComponent("Downloads", isDirectory: true)
        let db = try! LocalDatabase(dbURL: dbURL)
        self.database = db
        self.downloadManager = try! DownloadManager(downloadsDirectory: downloadsDir, database: db)
        self.credentialStore = headless ? InMemorySessionStore() : KeychainSessionStore()
        self.playback = PlaybackEngine(headless: headless)
        self.server = JellyfinMusicServer()

        configurePlaybackHooks()

        Task { [weak self] in
            guard let self else { return }
            await self.downloadManager.setProgressHandler { [weak self] record in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.downloads[record.trackId] = record
                    self.usedDownloadBytes = await self.downloadManager.totalDownloadedBytes()
                }
            }
            if demoAutoLogin {
                await self.signInWithMockServer()
            } else {
                await self.bootstrapFromDisk()
            }
        }
    }

    private func configurePlaybackHooks() {
        let dm = self.downloadManager
        let db = self.database
        playback.configure(
            urlResolver: { [weak self] track, mode, startSeconds in
                if mode == .audio, let localURL = await dm.localFileURL(for: track) {
                    return localURL
                }
                guard let self else { throw MusicServerError.offline }
                let online = await MainActor.run { self.isOnline }
                guard online else { throw MusicServerError.offline }
                let srv = await MainActor.run { self.server }
                if mode == .video {
                    guard let vid = track.pairedVideoId else {
                        throw MusicServerError.serverError(404, "No paired video")
                    }
                    return try await srv.videoURL(videoId: vid, startTimeTicks: Int64(startSeconds * 10_000_000))
                } else {
                    return try await srv.audioURL(trackId: track.id)
                }
            },
            onTrackPlayed: { [weak self] track in
                Task { @MainActor [weak self] in
                    await self?.recordPlay(track: track)
                }
            },
            onStatePersist: { snapshot in
                Task {
                    try? await db.savePlaybackSnapshot(snapshot)
                }
            }
        )
    }

    private func bootstrapFromDisk() async {
        if let savedCapStr = await database.getKV(key: "storage_cap_bytes"), let cap = Int64(savedCapStr) {
            storageCapMB = max(50, Int(cap / (1024 * 1024)))
            _ = try? await downloadManager.setStorageCap(bytes: cap)
        }
        await reloadFromSQLite()
        if let saved = credentialStore.load() {
            self.session = saved
            self.serverURLInput = saved.serverURL
            self.usernameInput = saved.username
            if saved.isMock, let mock = try? MockMusicServer() {
                self.server = mock
            }
            await server.restoreSession(saved)
            await restorePlaybackSnapshot()
            if isOnline {
                await syncNow()
            }
        }
    }

    public func reloadFromSQLite() async {
        artists = await database.fetchArtists()
        albums = await database.fetchAlbums()
        tracks = await database.fetchTracks(search: searchQuery)
        playlists = await database.fetchPlaylists()
        let dlList = await database.fetchDownloads()
        downloads = Dictionary(uniqueKeysWithValues: dlList.map { ($0.trackId, $0) })
        pendingOutboxCount = await database.fetchOutbox().count
        usedDownloadBytes = await downloadManager.totalDownloadedBytes()
    }

    private func restorePlaybackSnapshot() async {
        guard let snap = await database.loadPlaybackSnapshot(), !snap.queueTrackIds.isEmpty else { return }
        let all = await database.fetchTracks(search: nil)
        let byId = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        let restoredQueue = snap.queueTrackIds.compactMap { byId[$0] }
        guard !restoredQueue.isEmpty else { return }
        playback.isShuffle = snap.isShuffle
        playback.repeatMode = snap.repeatMode
        playback.volume = snap.volume
        await playback.playQueue(restoredQueue, startingAt: snap.currentIndex, seekTo: snap.positionSeconds, autoPlay: false)
    }

    // MARK: - Auth & Connection

    public func pingServer() async {
        isConnecting = true
        authErrorMessage = nil
        serverStatusMessage = nil
        defer { isConnecting = false }
        let jf = JellyfinMusicServer()
        do {
            let info = try await jf.ping(serverURL: serverURLInput)
            serverStatusMessage = "Connected to \(info.serverName) (v\(info.version))"
        } catch {
            authErrorMessage = error.localizedDescription
        }
    }

    public func signInWithJellyfin() async {
        isConnecting = true
        authErrorMessage = nil
        defer { isConnecting = false }
        let jf = JellyfinMusicServer()
        do {
            let sess = try await jf.login(serverURL: serverURLInput, username: usernameInput, password: passwordInput)
            self.server = jf
            self.session = sess
            try? credentialStore.save(session: sess)
            self.passwordInput = ""
            await syncNow()
        } catch {
            authErrorMessage = error.localizedDescription
        }
    }

    public func signInWithMockServer() async {
        isConnecting = true
        authErrorMessage = nil
        defer { isConnecting = false }
        do {
            let mock = try MockMusicServer(assetDirectory: appSupportDir.appendingPathComponent("MockAssets", isDirectory: true))
            let sess = try await mock.login(serverURL: "mock://local", username: "astra", password: "demo")
            self.server = mock
            self.session = sess
            try? credentialStore.save(session: sess)
            await syncNow()
        } catch {
            authErrorMessage = error.localizedDescription
        }
    }

    public func signOut() {
        playback.pause()
        credentialStore.clear()
        session = nil
        authErrorMessage = nil
        serverStatusMessage = nil
    }

    public func setOfflineMode(_ offline: Bool) async {
        isOnline = !offline
        if let mock = server as? MockMusicServer {
            await mock.setSimulatedOffline(offline)
        }
        if offline && playback.mode == .video {
            await playback.switchMode(to: .audio, isOnline: false)
        }
        if !offline {
            await syncNow()
        }
    }

    // MARK: - Sync & Outbox

    public func syncNow() async {
        guard isOnline, session != nil else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let pending = await database.fetchOutbox()
            let res = try await server.sync(operations: pending, since: nil)
            try await database.removeOutbox(ids: res.appliedOperationIds)
            try await database.mergeSnapshot(res.snapshot)
            await reloadFromSQLite()
        } catch {
            serverStatusMessage = error.localizedDescription
        }
    }

    // MARK: - Playback & Lyrics

    public func playTrack(_ track: Track, in list: [Track]? = nil) async {
        let targetQueue = list ?? tracks
        let idx = targetQueue.firstIndex(where: { $0.id == track.id }) ?? 0
        await playback.playQueue(targetQueue, startingAt: idx, seekTo: 0, autoPlay: true)
        await loadLyrics(for: track)
    }

    public func loadLyrics(for track: Track) async {
        if let cached = await database.fetchLyrics(trackId: track.id), !cached.isEmpty {
            currentLyrics = cached
            return
        }
        guard isOnline else {
            currentLyrics = []
            return
        }
        if let fetched = try? await server.lyrics(trackId: track.id) {
            currentLyrics = fetched
            try? await database.saveLyrics(trackId: track.id, lines: fetched)
        } else {
            currentLyrics = []
        }
    }

    public func switchAudioVideo(to mode: PlaybackMode) async {
        await playback.switchMode(to: mode, isOnline: isOnline)
    }

    private func recordPlay(track: Track) async {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? await database.recordTrackPlayed(trackId: track.id, playedAtMs: nowMs)
        if isOnline {
            await server.reportPlaybackStart(trackId: track.id, positionTicks: 0)
        } else {
            let op = OutboxOperation(type: .recordPlay, entityId: track.id, payloadJSON: #"{"positionTicks":0}"#, updatedAtMs: nowMs)
            try? await database.enqueueOutbox(op)
        }
        await reloadFromSQLite()
    }

    // MARK: - Offline-Capable Mutations (Favorites, Playlists, Pins)

    public func toggleFavorite(_ track: Track) async {
        let next = !track.isFavorite
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try? await database.setTrackFavorite(trackId: track.id, isFavorite: next, updatedAtMs: nowMs)
        let op = OutboxOperation(
            type: .setFavorite,
            entityId: track.id,
            payloadJSON: #"{"isFavorite":\#(next ? "true" : "false")}"#,
            updatedAtMs: nowMs
        )
        try? await database.enqueueOutbox(op)
        await reloadFromSQLite()
        if isOnline {
            await syncNow()
        }
    }

    public func togglePin(_ track: Track) async {
        try? await database.setTrackPinned(trackId: track.id, isPinned: !track.isPinned)
        await reloadFromSQLite()
    }

    public func toggleAlbumPin(_ album: Album) async {
        try? await database.setAlbumPinned(albumId: album.id, isPinned: !album.isPinned)
        await reloadFromSQLite()
    }

    public func togglePlaylistKeepDownloaded(_ playlist: Playlist) async {
        let next = !playlist.keepDownloaded
        try? await database.setPlaylistKeepDownloaded(playlistId: playlist.id, keepDownloaded: next)
        await reloadFromSQLite()
        if next && isOnline {
            let byId = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
            for tid in playlist.trackIds {
                if let t = byId[tid] {
                    await downloadTrack(t)
                }
            }
        }
    }

    public func createPlaylist(name: String, initialTrackIds: [String] = []) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let localId = "pl-local-\(UUID().uuidString.prefix(8))"
        let pl = Playlist(id: localId, name: trimmed, trackIds: initialTrackIds, keepDownloaded: false, updatedAtMs: nowMs)
        try? await database.upsertPlaylist(pl)
        let payload = (try? JSONSerialization.data(withJSONObject: ["name": trimmed, "trackIds": initialTrackIds]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        try? await database.enqueueOutbox(OutboxOperation(type: .createPlaylist, entityId: localId, payloadJSON: payload, updatedAtMs: nowMs))
        newPlaylistName = ""
        await reloadFromSQLite()
        if isOnline { await syncNow() }
    }

    public func addTrack(_ track: Track, to playlist: Playlist) async {
        guard !playlist.trackIds.contains(track.id) else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var updated = playlist
        updated.trackIds.append(track.id)
        updated.updatedAtMs = nowMs
        try? await database.upsertPlaylist(updated)
        let payload = (try? JSONSerialization.data(withJSONObject: ["trackIds": [track.id]]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        try? await database.enqueueOutbox(OutboxOperation(type: .addPlaylistItem, entityId: playlist.id, payloadJSON: payload, updatedAtMs: nowMs))
        await reloadFromSQLite()
        if isOnline { await syncNow() }
    }

    // MARK: - Downloads & Storage Cap

    public func downloadTrack(_ track: Track) async {
        guard isOnline else { return }
        do {
            let url = try await server.downloadURL(trackId: track.id)
            _ = try await downloadManager.downloadTrack(track, from: url)
            await reloadFromSQLite()
        } catch {
            await reloadFromSQLite()
        }
    }

    public func downloadAlbum(_ album: Album) async {
        let albumTracks = tracks.filter { $0.albumId == album.id }
        for track in albumTracks {
            await downloadTrack(track)
        }
    }

    public func removeDownload(_ track: Track) async {
        try? await downloadManager.removeDownload(trackId: track.id, ext: track.fileExtension)
        await reloadFromSQLite()
    }

    public func updateStorageCap(mb: Int) async {
        storageCapMB = max(50, mb)
        let bytes = Int64(storageCapMB) * 1024 * 1024
        _ = try? await downloadManager.setStorageCap(bytes: bytes)
        await reloadFromSQLite()
    }

    public func clearUnpinnedDownloads() async {
        _ = try? await downloadManager.clearUnpinnedDownloads()
        await reloadFromSQLite()
    }

    public func isDownloaded(_ track: Track) -> Bool {
        downloads[track.id]?.status == .completed
    }
}

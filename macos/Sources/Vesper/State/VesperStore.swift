import Foundation
import SwiftUI
import Observation
import VesperCore

public enum NavSection: Hashable, Sendable {
    case home
    case stage
    case songs
    case albums
    case artists
    case playlists
    case playlist(String)
    case downloads
    case settings
}

public enum ConnectionRouteMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto (LAN → Tailscale)"
    case lanOnly = "LAN Only"
    case tailscaleOnly = "Tailscale Only"

    public var id: String { rawValue }
}

@Observable
@MainActor
public final class VesperStore {
    // Session & Connection
    public var session: AuthSession?
    public var serverURLInput: String = AppBrand.defaultLanURL
    public var lanURLConfig: String = AppBrand.defaultLanURL
    public var tailscaleURLConfig: String = AppBrand.defaultTailscaleURL
    public var routeMode: ConnectionRouteMode = .auto
    public var activeRouteLabel: String = "LAN"
    public var lanProbeStatus: String = "Not tested"
    public var tailscaleProbeStatus: String = "Not tested"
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
    public var tracksByAlbumId: [String: [Track]] = [:]
    public var tracksByArtistKey: [String: [Track]] = [:]
    public var playlists: [Playlist] = []
    public var downloads: [String: DownloadRecord] = [:]
    public var currentLyrics: [LyricLine] = []
    public var usedDownloadBytes: Int64 = 0
    public var storageCapMB: Int = 10_240 // 10 GB default
    public var completedDownloadCount: Int = 0
    public var pairedVideoCount: Int = 0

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
            httpHeadersResolver: { [weak self] in
                guard let self else { return [:] }
                let srv = await MainActor.run { self.server }
                return await srv.mediaHTTPHeaders()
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
        if let savedLan = await database.getKV(key: "lan_server_url"), !savedLan.isEmpty {
            lanURLConfig = savedLan
        }
        if let savedTs = await database.getKV(key: "tailscale_server_url"), !savedTs.isEmpty {
            tailscaleURLConfig = savedTs
        }
        if let savedMode = await database.getKV(key: "connection_route_mode"),
           let parsed = ConnectionRouteMode(rawValue: savedMode) {
            routeMode = parsed
        }
        serverURLInput = routeMode == .tailscaleOnly ? tailscaleURLConfig : lanURLConfig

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
                self.activeRouteLabel = "Mock"
            } else {
                self.activeRouteLabel = saved.serverURL == tailscaleURLConfig ? "Tailscale" : "LAN"
                try? await database.purgeMockData()
                await reloadFromSQLite()
            }
            await server.restoreSession(saved)
            await restorePlaybackSnapshot()
            if isOnline {
                await syncNow()
            }
        }
    }

    public func saveNetworkConfig() async {
        let lan = lanURLConfig.trimmingCharacters(in: .whitespacesAndNewlines)
        let ts = tailscaleURLConfig.trimmingCharacters(in: .whitespacesAndNewlines)
        if !lan.isEmpty {
            lanURLConfig = lan
            try? await database.setKV(key: "lan_server_url", value: lan)
        }
        if !ts.isEmpty {
            tailscaleURLConfig = ts
            try? await database.setKV(key: "tailscale_server_url", value: ts)
        }
        try? await database.setKV(key: "connection_route_mode", value: routeMode.rawValue)
        serverURLInput = routeMode == .tailscaleOnly ? tailscaleURLConfig : lanURLConfig
    }

    /// Resolves the best reachable Jellyfin URL according to `routeMode` (Auto tries LAN first, then Tailscale).
    public func resolvePreferredServerURL() async -> (url: String, routeLabel: String) {
        let jf = JellyfinMusicServer()
        switch routeMode {
        case .lanOnly:
            return (lanURLConfig, "LAN")
        case .tailscaleOnly:
            return (tailscaleURLConfig, "Tailscale")
        case .auto:
            if (try? await jf.ping(serverURL: lanURLConfig)) != nil {
                lanProbeStatus = "Reachable"
                return (lanURLConfig, "LAN")
            }
            lanProbeStatus = "Unreachable"
            if (try? await jf.ping(serverURL: tailscaleURLConfig)) != nil {
                tailscaleProbeStatus = "Reachable"
                return (tailscaleURLConfig, "Tailscale")
            }
            tailscaleProbeStatus = "Unreachable"
            return (lanURLConfig, "LAN")
        }
    }

    public func testBothRoutes() async {
        await saveNetworkConfig()
        isConnecting = true
        authErrorMessage = nil
        serverStatusMessage = nil
        lanProbeStatus = "Testing…"
        tailscaleProbeStatus = "Testing…"
        defer { isConnecting = false }

        let jf = JellyfinMusicServer()
        var found: (String, String, ServerInfo)? = nil

        do {
            let info = try await jf.ping(serverURL: lanURLConfig)
            lanProbeStatus = "Reachable (\(info.serverName) v\(info.version))"
            found = (lanURLConfig, "LAN", info)
        } catch {
            lanProbeStatus = "Unreachable"
        }

        do {
            let info = try await jf.ping(serverURL: tailscaleURLConfig)
            tailscaleProbeStatus = "Reachable (\(info.serverName) v\(info.version))"
            if found == nil || routeMode == .tailscaleOnly {
                found = (tailscaleURLConfig, "Tailscale", info)
            }
        } catch {
            tailscaleProbeStatus = "Unreachable"
        }

        if let (url, label, info) = found {
            serverURLInput = url
            activeRouteLabel = label
            serverStatusMessage = "Active route: \(label) · \(info.serverName) (v\(info.version))"
            // If already signed in to real Jellyfin, switch active session endpoint seamlessly
            if let cur = session, !cur.isMock {
                let updated = AuthSession(
                    serverURL: url,
                    userId: cur.userId,
                    username: cur.username,
                    accessToken: cur.accessToken,
                    serverId: cur.serverId,
                    isMock: false
                )
                session = updated
                try? credentialStore.save(session: updated)
                await server.restoreSession(updated)
            }
        } else {
            authErrorMessage = "Neither LAN (\(lanURLConfig)) nor Tailscale (\(tailscaleURLConfig)) responded on :8096."
        }
    }

    public func reloadFromSQLite() async {
        artists = await database.fetchArtists()
        albums = await database.fetchAlbums()
        tracks = await database.fetchTracks(search: searchQuery)
        var byAlbum: [String: [Track]] = [:]
        var byArtist: [String: [Track]] = [:]
        var videoCount = 0
        for t in tracks {
            if let aid = t.albumId { byAlbum[aid, default: []].append(t) }
            if let arid = t.artistId { byArtist[arid, default: []].append(t) }
            byArtist[t.artistName, default: []].append(t)
            if t.hasPairedVideo { videoCount += 1 }
        }
        tracksByAlbumId = byAlbum
        tracksByArtistKey = byArtist
        pairedVideoCount = videoCount
        playlists = await database.fetchPlaylists()
        let dlList = await database.fetchDownloads()
        downloads = Dictionary(uniqueKeysWithValues: dlList.map { ($0.trackId, $0) })
        completedDownloadCount = dlList.reduce(into: 0) { if $1.status == .completed { $0 += 1 } }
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
        await saveNetworkConfig()
        isConnecting = true
        authErrorMessage = nil
        defer { isConnecting = false }
        let jf = JellyfinMusicServer()
        let resolved = await resolvePreferredServerURL()
        serverURLInput = resolved.url
        do {
            let sess = try await jf.login(serverURL: resolved.url, username: usernameInput, password: passwordInput)
            try? await database.clearLibraryData()
            self.server = jf
            self.session = sess
            self.activeRouteLabel = resolved.routeLabel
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
            if session?.isMock == false {
                try? await database.purgeMockData()
            }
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
            let headers = await server.mediaHTTPHeaders()
            _ = try await downloadManager.downloadTrack(track, from: url, headers: headers)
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

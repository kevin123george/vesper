import Foundation
import AVFoundation
import Darwin

/// Embedded local HTTP/1.1 file server supporting `GET` and `Range: bytes=start-` (`206 Partial Content`).
/// Powers real streaming, Range-resume download verification, and AVPlayer playback in mock/demo mode.
public final class LocalRangeHTTPServer: @unchecked Sendable {
    private var listenFD: Int32 = -1
    private let queue = DispatchQueue(label: "com.atelierastra.vesper.mockhttp", attributes: .concurrent)
    private let lock = NSLock()
    private var routes: [String: URL] = [:]
    private var isRunning = false
    public private(set) var port: UInt16 = 0

    public init() {}

    deinit {
        stop()
    }

    public func register(path: String, fileURL: URL) {
        lock.lock()
        routes[path] = fileURL
        lock.unlock()
    }

    public func start() throws -> UInt16 {
        if isRunning { return port }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0 // ephemeral port
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRC = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRC == 0 else {
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard Darwin.listen(fd, 32) == 0 else {
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        self.port = UInt16(bigEndian: boundAddr.sin_port)
        self.listenFD = fd
        self.isRunning = true

        queue.async { [weak self] in
            while let self, self.isRunning {
                let clientFD = Darwin.accept(fd, nil, nil)
                if clientFD < 0 { break }
                self.queue.async {
                    self.handleClient(clientFD)
                }
            }
        }
        return self.port
    }

    public func stop() {
        isRunning = false
        if listenFD >= 0 {
            Darwin.close(listenFD)
            listenFD = -1
        }
    }

    private func handleClient(_ fd: Int32) {
        defer { Darwin.close(fd) }
        var buf = [UInt8](repeating: 0, count: 8192)
        let n = Darwin.read(fd, &buf, buf.count)
        guard n > 0 else { return }
        let reqStr = String(decoding: buf.prefix(n), as: UTF8.self)
        let lines = reqStr.components(separatedBy: "\r\n")
        guard let reqLine = lines.first else { return }
        let parts = reqLine.split(separator: " ")
        guard parts.count >= 2 else { return }
        let rawPath = String(parts[1]).split(separator: "?").first.map(String.init) ?? "/"

        var rangeHeader: String?
        for line in lines.dropFirst() {
            if line.lowercased().hasPrefix("range:") {
                rangeHeader = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            }
        }

        lock.lock()
        let fileURL = routes[rawPath]
        lock.unlock()

        guard let fileURL, let fileData = try? Data(contentsOf: fileURL) else {
            let resp = "HTTP/1.1 404 Not Found\r\nContent-Length: 9\r\nConnection: close\r\n\r\nNot Found"
            _ = resp.withCString { Darwin.write(fd, $0, strlen($0)) }
            return
        }

        let total = fileData.count
        let contentType: String
        switch fileURL.pathExtension.lowercased() {
        case "m4a": contentType = "audio/mp4"
        case "wav": contentType = "audio/wav"
        case "mp4": contentType = "video/mp4"
        case "png": contentType = "image/png"
        default: contentType = "application/octet-stream"
        }

        if let rangeHeader, rangeHeader.hasPrefix("bytes=") {
            let spec = rangeHeader.dropFirst(6)
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
            let start = Int(bounds.first ?? "") ?? 0
            let end = bounds.count > 1 && !bounds[1].isEmpty ? min(total - 1, Int(bounds[1]) ?? (total - 1)) : (total - 1)
            if start >= total || start > end {
                let resp = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nConnection: close\r\n\r\n"
                _ = resp.withCString { Darwin.write(fd, $0, strlen($0)) }
                return
            }
            let slice = fileData[start...end]
            let header = "HTTP/1.1 206 Partial Content\r\nContent-Type: \(contentType)\r\nAccept-Ranges: bytes\r\nContent-Range: bytes \(start)-\(end)/\(total)\r\nContent-Length: \(slice.count)\r\nConnection: close\r\n\r\n"
            sendAll(fd, Data(header.utf8))
            sendAll(fd, Data(slice))
        } else {
            let header = "HTTP/1.1 200 OK\r\nContent-Type: \(contentType)\r\nAccept-Ranges: bytes\r\nContent-Length: \(total)\r\nConnection: close\r\n\r\n"
            sendAll(fd, Data(header.utf8))
            sendAll(fd, fileData)
        }
    }

    private func sendAll(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < data.count {
                let w = Darwin.write(fd, base.advanced(by: sent), data.count - sent)
                if w <= 0 { break }
                sent += w
            }
        }
    }
}

/// Complete mock `MusicServer` backed by real procedural audio/video files served over local HTTP with Range support.
public actor MockMusicServer: MusicServer {
    private var currentSession: AuthSession?
    private let httpServer = LocalRangeHTTPServer()
    private let assetDir: URL
    private var artists: [Artist] = []
    private var albums: [Album] = []
    private var tracks: [Track] = []
    private var videos: [MusicVideo] = []
    private var playlists: [Playlist] = []
    private var lyricsByTrack: [String: [LyricLine]] = [:]
    private var favoriteTimestamps: [String: Int64] = [:]
    private var isOfflineSimulated = false
    private var port: UInt16 = 0

    public init(assetDirectory: URL? = nil, syntheticFileSizeBytes: Int? = nil) throws {
        let dir = assetDirectory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-mock-assets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.assetDir = dir
        let startedPort = try httpServer.start()
        self.port = startedPort
        try Self.seedCatalog(
            assetDir: dir,
            httpServer: httpServer,
            syntheticFileSizeBytes: syntheticFileSizeBytes,
            artists: &artists,
            albums: &albums,
            tracks: &tracks,
            videos: &videos,
            playlists: &playlists,
            lyricsByTrack: &lyricsByTrack
        )
    }

    deinit {
        httpServer.stop()
    }

    public var session: AuthSession? { currentSession }

    public func setSimulatedOffline(_ offline: Bool) {
        self.isOfflineSimulated = offline
    }

    public func restoreSession(_ session: AuthSession) async {
        self.currentSession = session
    }

    public func ping(serverURL: String) async throws -> ServerInfo {
        if isOfflineSimulated || serverURL.contains("unreachable") || serverURL.contains("192.0.2.") {
            throw MusicServerError.unreachable(serverURL)
        }
        return ServerInfo(
            serverName: "Vesper Demo Umbrel (Mock)",
            version: "12.0-mock",
            serverId: "mock-umbrel-01",
            baseURL: "http://127.0.0.1:\(port)"
        )
    }

    public func login(serverURL: String, username: String, password: String) async throws -> AuthSession {
        if isOfflineSimulated || serverURL.contains("unreachable") || serverURL.contains("192.0.2.") {
            throw MusicServerError.unreachable(serverURL)
        }
        if username.trimmingCharacters(in: .whitespaces).isEmpty || password == "wrong" || password == "badpassword" {
            throw MusicServerError.invalidCredentials
        }
        let sess = AuthSession(
            serverURL: "http://127.0.0.1:\(port)",
            userId: "demo-user-astra",
            username: username,
            accessToken: "mock-token-\(username)",
            serverId: "mock-umbrel-01",
            isMock: true
        )
        self.currentSession = sess
        return sess
    }

    public func library(since: Date?, searchTerm: String?) async throws -> LibrarySnapshot {
        if isOfflineSimulated { throw MusicServerError.offline }
        let paired = TrackVideoMatcher.pair(tracks: tracks, videos: videos)
        let filteredTracks: [Track]
        if let q = searchTerm?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            filteredTracks = paired.filter {
                $0.title.localizedCaseInsensitiveContains(q) ||
                $0.artistName.localizedCaseInsensitiveContains(q) ||
                $0.albumTitle.localizedCaseInsensitiveContains(q)
            }
        } else {
            filteredTracks = paired
        }
        return LibrarySnapshot(
            artists: artists,
            albums: albums,
            tracks: filteredTracks,
            musicVideos: videos,
            playlists: playlists
        )
    }

    public func audioURL(trackId: String) async throws -> URL {
        if isOfflineSimulated { throw MusicServerError.offline }
        return URL(string: "http://127.0.0.1:\(port)/audio/\(trackId)")!
    }

    public func videoURL(videoId: String, startTimeTicks: Int64) async throws -> URL {
        if isOfflineSimulated { throw MusicServerError.offline }
        return URL(string: "http://127.0.0.1:\(port)/video/\(videoId)?startTimeTicks=\(startTimeTicks)")!
    }

    public func downloadURL(trackId: String) async throws -> URL {
        if isOfflineSimulated { throw MusicServerError.offline }
        return URL(string: "http://127.0.0.1:\(port)/download/\(trackId)")!
    }

    public func coverURL(itemId: String, tag: String?, maxWidth: Int) async -> URL? {
        nil
    }

    public func lyrics(trackId: String) async throws -> [LyricLine] {
        if isOfflineSimulated { throw MusicServerError.offline }
        return lyricsByTrack[trackId] ?? []
    }

    public func createPlaylist(name: String, trackIds: [String]) async throws -> Playlist {
        if isOfflineSimulated { throw MusicServerError.offline }
        let pl = Playlist(
            id: "pl-\(UUID().uuidString.prefix(8))",
            name: name,
            trackIds: trackIds,
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        playlists.append(pl)
        return pl
    }

    public func addItemsToPlaylist(playlistId: String, trackIds: [String]) async throws {
        if isOfflineSimulated { throw MusicServerError.offline }
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        for tid in trackIds where !playlists[idx].trackIds.contains(tid) {
            playlists[idx].trackIds.append(tid)
        }
        playlists[idx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
    }

    public func removeItemsFromPlaylist(playlistId: String, trackIds: [String]) async throws {
        if isOfflineSimulated { throw MusicServerError.offline }
        guard let idx = playlists.firstIndex(where: { $0.id == playlistId }) else { return }
        playlists[idx].trackIds.removeAll { trackIds.contains($0) }
        playlists[idx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
    }

    public func setFavorite(trackId: String, isFavorite: Bool) async throws {
        if isOfflineSimulated { throw MusicServerError.offline }
        guard let idx = tracks.firstIndex(where: { $0.id == trackId }) else { return }
        tracks[idx].isFavorite = isFavorite
        tracks[idx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
    }

    public func reportPlaybackStart(trackId: String, positionTicks: Int64) async {}
    public func reportPlaybackProgress(trackId: String, positionTicks: Int64, isPaused: Bool) async {}
    public func reportPlaybackStopped(trackId: String, positionTicks: Int64) async {
        guard let idx = tracks.firstIndex(where: { $0.id == trackId }) else { return }
        tracks[idx].playCount += 1
        tracks[idx].lastPlayedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
    }

    public func sync(operations: [OutboxOperation], since: Date?) async throws -> SyncResult {
        if isOfflineSimulated { throw MusicServerError.offline }
        var applied: [String] = []
        for op in operations.sorted(by: { $0.updatedAtMs < $1.updatedAtMs }) {
            let payload = (try? JSONSerialization.jsonObject(with: Data(op.payloadJSON.utf8)) as? [String: Any]) ?? [:]
            switch op.type {
            case .setFavorite:
                let lastTs = favoriteTimestamps[op.entityId] ?? 0
                if op.updatedAtMs >= lastTs {
                    favoriteTimestamps[op.entityId] = op.updatedAtMs
                    let fav = payload["isFavorite"] as? Bool ?? true
                    if let idx = tracks.firstIndex(where: { $0.id == op.entityId }) {
                        tracks[idx].isFavorite = fav
                        tracks[idx].updatedAtMs = op.updatedAtMs
                    }
                }
            case .createPlaylist:
                let name = payload["name"] as? String ?? "New Playlist"
                let ids = payload["trackIds"] as? [String] ?? []
                if let existingIdx = playlists.firstIndex(where: { $0.id == op.entityId }) {
                    if op.updatedAtMs >= playlists[existingIdx].updatedAtMs {
                        playlists[existingIdx].name = name
                        playlists[existingIdx].trackIds = ids
                        playlists[existingIdx].updatedAtMs = op.updatedAtMs
                    }
                } else {
                    playlists.append(Playlist(id: op.entityId, name: name, trackIds: ids, updatedAtMs: op.updatedAtMs))
                }
            case .addPlaylistItem:
                let ids = payload["trackIds"] as? [String] ?? []
                try await addItemsToPlaylist(playlistId: op.entityId, trackIds: ids)
            case .removePlaylistItem:
                let ids = payload["trackIds"] as? [String] ?? []
                try await removeItemsFromPlaylist(playlistId: op.entityId, trackIds: ids)
            case .recordPlay:
                let pos = (payload["positionTicks"] as? NSNumber)?.int64Value ?? 0
                await reportPlaybackStopped(trackId: op.entityId, positionTicks: pos)
            }
            applied.append(op.id)
        }
        let snap = try await library(since: since, searchTerm: nil)
        return SyncResult(appliedOperationIds: applied, snapshot: snap)
    }

    // MARK: - Procedural Playable Audio + Seed Data

    private static func seedCatalog(
        assetDir: URL,
        httpServer: LocalRangeHTTPServer,
        syntheticFileSizeBytes: Int?,
        artists: inout [Artist],
        albums: inout [Album],
        tracks: inout [Track],
        videos: inout [MusicVideo],
        playlists: inout [Playlist],
        lyricsByTrack: inout [String: [LyricLine]]
    ) throws {
        artists = [
            Artist(id: "ar-anirudh", name: "Anirudh Ravichander"),
            Artist(id: "ar-sai", name: "Sai Abhyankkar"),
            Artist(id: "ar-govind", name: "Govind Vasantha"),
            Artist(id: "ar-rahman", name: "A.R. Rahman")
        ]
        albums = [
            Album(id: "al-3", title: "3 (Moonu)", artistId: "ar-anirudh", artistName: "Anirudh Ravichander", year: 2012),
            Album(id: "al-indie", title: "Think Indie Sessions", artistId: "ar-sai", artistName: "Sai Abhyankkar", year: 2025),
            Album(id: "al-96", title: "96 Original Soundtrack", artistId: "ar-govind", artistName: "Govind Vasantha", year: 2018),
            Album(id: "al-galatta", title: "Galatta Kalyaanam", artistId: "ar-rahman", artistName: "A.R. Rahman", year: 2021)
        ]

        struct SeedSpec {
            let id: String
            let title: String
            let artistId: String
            let artistName: String
            let albumId: String
            let albumTitle: String
            let trackNo: Int
            let ytId: String?
            let freq: Double
            let duration: Double
            let hasVideo: Bool
        }

        let specs: [SeedSpec] = [
            SeedSpec(id: "tr-1", title: "Nee Paartha Vizhigal", artistId: "ar-anirudh", artistName: "Anirudh Ravichander", albumId: "al-3", albumTitle: "3 (Moonu)", trackNo: 1, ytId: "Rhrahd3ea6U", freq: 261.63, duration: 4.0, hasVideo: true),
            SeedSpec(id: "tr-2", title: "Idhazhin Oram", artistId: "ar-anirudh", artistName: "Anirudh Ravichander", albumId: "al-3", albumTitle: "3 (Moonu)", trackNo: 2, ytId: "lZORMUufA_Y", freq: 293.66, duration: 4.0, hasVideo: true),
            SeedSpec(id: "tr-3", title: "Kannuladha", artistId: "ar-anirudh", artistName: "Anirudh Ravichander", albumId: "al-3", albumTitle: "3 (Moonu)", trackNo: 3, ytId: "mLv0IV6zpAU", freq: 329.63, duration: 4.0, hasVideo: true),
            SeedSpec(id: "tr-4", title: "Aasa Kooda", artistId: "ar-sai", artistName: "Sai Abhyankkar", albumId: "al-indie", albumTitle: "Think Indie Sessions", trackNo: 1, ytId: "aasaKooda01", freq: 349.23, duration: 4.0, hasVideo: true),
            SeedSpec(id: "tr-5", title: "Pavazha Malli (Unplugged)", artistId: "ar-sai", artistName: "Sai Abhyankkar", albumId: "al-indie", albumTitle: "Think Indie Sessions", trackNo: 2, ytId: "pavazhaM002", freq: 392.00, duration: 4.0, hasVideo: true),
            SeedSpec(id: "tr-6", title: "Iravingu Theevai", artistId: "ar-govind", artistName: "Govind Vasantha", albumId: "al-96", albumTitle: "96 Original Soundtrack", trackNo: 1, ytId: "b3-lyX9O6kY", freq: 440.00, duration: 4.0, hasVideo: true),
            SeedSpec(id: "tr-7", title: "Kaadhalai Solla Mudiyaadha", artistId: "ar-rahman", artistName: "A.R. Rahman", albumId: "al-galatta", albumTitle: "Galatta Kalyaanam", trackNo: 1, ytId: "rahmanGk007", freq: 493.88, duration: 4.0, hasVideo: false)
        ]

        for s in specs {
            let audioURL = assetDir.appendingPathComponent("\(s.id).wav")
            if let syntheticFileSizeBytes {
                try writeSynthesizedWAV(to: audioURL, frequency: s.freq, durationSeconds: s.duration, padToBytes: syntheticFileSizeBytes)
            } else {
                try writeSynthesizedWAV(to: audioURL, frequency: s.freq, durationSeconds: s.duration, padToBytes: nil)
            }
            let sz = ((try? FileManager.default.attributesOfItem(atPath: audioURL.path)[.size] as? NSNumber)?.int64Value) ?? 0
            httpServer.register(path: "/audio/\(s.id)", fileURL: audioURL)
            httpServer.register(path: "/download/\(s.id)", fileURL: audioURL)

            var vidId: String? = nil
            if s.hasVideo {
                let vId = "vid-\(s.id)"
                vidId = vId
                // Register playable audio/video stream for mock video switch
                httpServer.register(path: "/video/\(vId)", fileURL: audioURL)
                videos.append(MusicVideo(
                    id: vId,
                    title: "\(s.title) (Music Video)",
                    fileStem: s.title,
                    youtubeId: s.ytId,
                    durationSeconds: s.duration
                ))
            }

            tracks.append(Track(
                id: s.id,
                title: s.title,
                artistId: s.artistId,
                artistName: s.artistName,
                albumId: s.albumId,
                albumTitle: s.albumTitle,
                trackNumber: s.trackNo,
                durationSeconds: s.duration,
                fileExtension: "wav",
                fileStem: s.title,
                youtubeId: s.ytId,
                pairedVideoId: vidId,
                sizeBytes: sz,
                isFavorite: s.id == "tr-1"
            ))
        }

        playlists = [
            Playlist(id: "pl-night", name: "Late Night Drives", trackIds: ["tr-1", "tr-4", "tr-6"], keepDownloaded: true),
            Playlist(id: "pl-indie", name: "Tamil Indie Mix", trackIds: ["tr-4", "tr-5", "tr-2"], keepDownloaded: false)
        ]

        lyricsByTrack["tr-1"] = [
            LyricLine(id: "l1", startSeconds: 0.0, text: "Nee paartha vizhigal, nee paartha nodigal"),
            LyricLine(id: "l2", startSeconds: 1.2, text: "Kettaalum varumaa, ketkaadha varamaa"),
            LyricLine(id: "l3", startSeconds: 2.4, text: "Idhu podhumaa, idhil avasaramaa"),
            LyricLine(id: "l4", startSeconds: 3.3, text: "Innum vendumaa, idhu nirandharamaa")
        ]
        lyricsByTrack["tr-4"] = [
            LyricLine(id: "l5", startSeconds: 0.0, text: "Aasa kooda aasa kooda aasaiyellaam"),
            LyricLine(id: "l6", startSeconds: 1.5, text: "Unna paathu poothirukku nenjukkulla"),
            LyricLine(id: "l7", startSeconds: 3.0, text: "Enna panna sollu ippo kannukulla")
        ]
    }

    /// Generates a gentle harmonic stereo PCM WAV file (100% native AVFoundation playable, zero external tools).
    public static func writeSynthesizedWAV(to url: URL, frequency: Double, durationSeconds: Double, padToBytes: Int?) throws {
        let sampleRate = 44_100
        let channels = 2
        let bitsPerSample = 16
        let minFrames = Int(Double(sampleRate) * durationSeconds)
        let bytesPerFrame = channels * (bitsPerSample / 8)
        let targetDataBytes: Int
        if let padToBytes {
            targetDataBytes = max(minFrames * bytesPerFrame, padToBytes - 44)
        } else {
            targetDataBytes = minFrames * bytesPerFrame
        }
        let totalFrames = targetDataBytes / bytesPerFrame

        var data = Data(capacity: 44 + totalFrames * bytesPerFrame)
        func appendLE<T: FixedWidthInteger>(_ val: T) {
            var le = val.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }

        let pcmByteCount = UInt32(totalFrames * bytesPerFrame)
        data.append(contentsOf: "RIFF".utf8)
        appendLE(UInt32(36) + pcmByteCount)
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        appendLE(UInt32(16))
        appendLE(UInt16(1)) // PCM
        appendLE(UInt16(channels))
        appendLE(UInt32(sampleRate))
        appendLE(UInt32(sampleRate * bytesPerFrame))
        appendLE(UInt16(bytesPerFrame))
        appendLE(UInt16(bitsPerSample))
        data.append(contentsOf: "data".utf8)
        appendLE(pcmByteCount)

        // Generate soft electric-piano chord (root + fifth) with smooth fade-in/out so gapless checks have zero clicks
        let fifth = frequency * 1.498
        let fadeFrames = min(totalFrames / 10, sampleRate / 10)
        for i in 0..<totalFrames {
            let t = Double(i) / Double(sampleRate)
            var env = 0.22
            if i < fadeFrames { env *= Double(i) / Double(max(1, fadeFrames)) }
            else if i > totalFrames - fadeFrames { env *= Double(totalFrames - i) / Double(max(1, fadeFrames)) }
            let sample = (sin(2.0 * .pi * frequency * t) * 0.7 + sin(2.0 * .pi * fifth * t) * 0.3) * env
            let s16 = Int16(max(-32767, min(32767, sample * 32767.0)))
            appendLE(s16)
            appendLE(s16)
        }
        try data.write(to: url, options: .atomic)
    }
}

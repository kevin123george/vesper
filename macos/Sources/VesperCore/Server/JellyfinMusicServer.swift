import Foundation

/// Jellyfin 10/12 implementation of `MusicServer`.
/// Endpoints verified against the brief:
/// - GET /System/Info/Public
/// - POST /Users/AuthenticateByName
/// - GET /Items (includeItemTypes=MusicArtist,MusicAlbum,Audio,MusicVideo,Playlist, searchTerm, minDateLastSaved)
/// - GET /Audio/{id}/universal
/// - GET /Videos/{id}/master.m3u8 (startTimeTicks)
/// - GET /Items/{id}/Download
/// - GET /Items/{id}/Images/Primary
/// - POST /Playlists
/// - POST+DELETE /Playlists/{id}/Items
/// - POST+DELETE /UserFavoriteItems/{id}
/// - POST /Sessions/Playing, /Playing/Progress, /Playing/Stopped
/// - GET /Audio/{id}/Lyrics
public actor JellyfinMusicServer: MusicServer {
    private var currentSession: AuthSession?
    private let deviceId: String
    private let urlSession: URLSession

    public init(deviceId: String? = nil, urlSession: URLSession? = nil) {
        if let deviceId {
            self.deviceId = deviceId
        } else {
            let defaultsKey = "vesper.device.id"
            if let existing = UserDefaults.standard.string(forKey: defaultsKey) {
                self.deviceId = existing
            } else {
                let fresh = UUID().uuidString
                UserDefaults.standard.set(fresh, forKey: defaultsKey)
                self.deviceId = fresh
            }
        }
        if let urlSession {
            self.urlSession = urlSession
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 10
            cfg.timeoutIntervalForResource = 60
            self.urlSession = URLSession(configuration: cfg)
        }
    }

    public var session: AuthSession? { currentSession }

    public func restoreSession(_ session: AuthSession) async {
        self.currentSession = session
    }

    private func normalizedBase(_ raw: String) throws -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { throw MusicServerError.invalidURL(raw) }
        if !trimmed.contains("://") {
            trimmed = "http://" + trimmed
        }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), url.host != nil else {
            throw MusicServerError.invalidURL(raw)
        }
        return trimmed
    }

    private func authHeader(token: String? = nil) -> String {
        var parts = [
            #"Client="\#(AppBrand.appName)""#,
            #"Device="Mac""#,
            #"DeviceId="\#(deviceId)""#,
            #"Version="\#(AppBrand.clientVersion)""#
        ]
        if let token, !token.isEmpty {
            parts.append(#"Token="\#(token)""#)
        }
        return "MediaBrowser " + parts.joined(separator: ", ")
    }

    private func makeRequest(
        base: String,
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        token: String? = nil,
        body: Data? = nil
    ) throws -> URLRequest {
        guard var comps = URLComponents(string: base + path) else {
            throw MusicServerError.invalidURL(base + path)
        }
        if !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        guard let url = comps.url else {
            throw MusicServerError.invalidURL(base + path)
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(authHeader(token: token), forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func send(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let host = req.url?.host ?? "server"
        do {
            let (data, response) = try await urlSession.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw MusicServerError.unreachable(host)
            }
            return (data, http)
        } catch let err as MusicServerError {
            throw err
        } catch {
            throw MusicServerError.unreachable("\(host) (\(error.localizedDescription))")
        }
    }

    public func ping(serverURL: String) async throws -> ServerInfo {
        let base = try normalizedBase(serverURL)
        var req = try makeRequest(base: base, path: "/System/Info/Public")
        req.timeoutInterval = 2.5
        let (data, http) = try await send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw MusicServerError.serverError(http.statusCode, "Public info failed")
        }
        struct PublicInfoDTO: Decodable {
            let ServerName: String?
            let Version: String?
            let Id: String?
        }
        let dto = try decode(PublicInfoDTO.self, from: data)
        return ServerInfo(
            serverName: dto.ServerName ?? "Jellyfin",
            version: dto.Version ?? "unknown",
            serverId: dto.Id ?? "unknown",
            baseURL: base
        )
    }

    public func login(serverURL: String, username: String, password: String) async throws -> AuthSession {
        let base = try normalizedBase(serverURL)
        let payload = try JSONSerialization.data(withJSONObject: ["Username": username, "Pw": password])
        let req = try makeRequest(base: base, path: "/Users/AuthenticateByName", method: "POST", body: payload)
        let (data, http) = try await send(req)
        if http.statusCode == 401 || http.statusCode == 400 || http.statusCode == 403 {
            throw MusicServerError.invalidCredentials
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MusicServerError.serverError(http.statusCode, "Authentication failed")
        }
        struct AuthDTO: Decodable {
            struct UserDTO: Decodable {
                let Id: String
                let Name: String
            }
            let User: UserDTO
            let AccessToken: String
            let ServerId: String?
        }
        let dto = try decode(AuthDTO.self, from: data)
        let auth = AuthSession(
            serverURL: base,
            userId: dto.User.Id,
            username: dto.User.Name,
            accessToken: dto.AccessToken,
            serverId: dto.ServerId ?? "jellyfin",
            isMock: false
        )
        self.currentSession = auth
        return auth
    }

    private func requireSession() throws -> AuthSession {
        guard let currentSession else { throw MusicServerError.unauthorized }
        return currentSession
    }

    public func library(since: Date?, searchTerm: String?) async throws -> LibrarySnapshot {
        let sess = try requireSession()
        var query: [URLQueryItem] = [
            URLQueryItem(name: "userId", value: sess.userId),
            URLQueryItem(name: "recursive", value: "true"),
            URLQueryItem(name: "includeItemTypes", value: "MusicArtist,MusicAlbum,Audio,MusicVideo,Playlist"),
            URLQueryItem(name: "fields", value: "Path,MediaSources,Overview,DateLastSaved,UserData,Genres,Artists,AlbumArtist,AlbumId,IndexNumber,RunTimeTicks,ProductionYear")
        ]
        if let searchTerm, !searchTerm.isEmpty {
            query.append(URLQueryItem(name: "searchTerm", value: searchTerm))
        }
        if let since {
            let iso = ISO8601DateFormatter().string(from: since)
            query.append(URLQueryItem(name: "minDateLastSaved", value: iso))
        }
        let req = try makeRequest(base: sess.serverURL, path: "/Items", queryItems: query, token: sess.accessToken)
        let (data, http) = try await send(req)
        if http.statusCode == 401 { throw MusicServerError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            throw MusicServerError.serverError(http.statusCode, "Failed to fetch library items")
        }
        let dto = try decode(ItemsResponseDTO.self, from: data)
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        var artists: [Artist] = []
        var albums: [Album] = []
        var rawTracks: [Track] = []
        var videos: [MusicVideo] = []
        var playlists: [Playlist] = []

        for item in dto.Items {
            let imageTag = item.ImageTags?["Primary"]
            let pathURL = item.Path.map { URL(fileURLWithPath: $0) }
            let ext = pathURL?.pathExtension.lowercased().isEmpty == false ? (pathURL?.pathExtension.lowercased() ?? "m4a") : "m4a"
            let stem = pathURL?.deletingPathExtension().lastPathComponent ?? item.Name
            let ytId = TrackVideoMatcher.extractYouTubeId(from: item.Overview)
                ?? TrackVideoMatcher.extractYouTubeId(from: item.Path)

            switch item.`Type` {
            case "MusicArtist":
                artists.append(Artist(id: item.Id, name: item.Name, imageTag: imageTag))
            case "MusicAlbum":
                albums.append(Album(
                    id: item.Id,
                    title: item.Name,
                    artistId: item.ArtistItems?.first?.Id,
                    artistName: item.AlbumArtist ?? item.Artists?.first ?? "Unknown Artist",
                    year: item.ProductionYear,
                    imageTag: imageTag
                ))
            case "Audio":
                let durationSec = Double(item.RunTimeTicks ?? 0) / 10_000_000.0
                let sizeBytes = item.MediaSources?.first?.Size ?? 0
                rawTracks.append(Track(
                    id: item.Id,
                    title: item.Name,
                    artistId: item.ArtistItems?.first?.Id,
                    artistName: item.Artists?.first ?? item.AlbumArtist ?? "Unknown Artist",
                    albumId: item.AlbumId,
                    albumTitle: item.Album ?? "\(item.Name) (Single)",
                    trackNumber: item.IndexNumber,
                    durationSeconds: durationSec,
                    fileExtension: ext,
                    fileStem: stem,
                    youtubeId: ytId,
                    pairedVideoId: nil,
                    imageTag: imageTag ?? item.AlbumPrimaryImageTag,
                    sizeBytes: sizeBytes,
                    isFavorite: item.UserData?.IsFavorite ?? false,
                    playCount: item.UserData?.PlayCount ?? 0,
                    updatedAtMs: nowMs
                ))
            case "MusicVideo":
                let durationSec = Double(item.RunTimeTicks ?? 0) / 10_000_000.0
                videos.append(MusicVideo(
                    id: item.Id,
                    title: item.Name,
                    fileStem: stem,
                    youtubeId: ytId,
                    durationSeconds: durationSec,
                    imageTag: imageTag
                ))
            case "Playlist":
                let trackIds = try await fetchPlaylistTrackIds(playlistId: item.Id, session: sess)
                playlists.append(Playlist(id: item.Id, name: item.Name, trackIds: trackIds, updatedAtMs: nowMs))
            default:
                break
            }
        }

        let pairedTracks = TrackVideoMatcher.pair(tracks: rawTracks, videos: videos)
        return LibrarySnapshot(
            artists: artists,
            albums: albums,
            tracks: pairedTracks,
            musicVideos: videos,
            playlists: playlists,
            syncedAtMs: nowMs
        )
    }

    private func fetchPlaylistTrackIds(playlistId: String, session: AuthSession) async throws -> [String] {
        let req = try makeRequest(
            base: session.serverURL,
            path: "/Playlists/\(playlistId)/Items",
            queryItems: [URLQueryItem(name: "userId", value: session.userId)],
            token: session.accessToken
        )
        let (data, http) = try await send(req)
        guard (200..<300).contains(http.statusCode) else { return [] }
        let dto = try decode(ItemsResponseDTO.self, from: data)
        return dto.Items.map(\.Id)
    }

    public func audioURL(trackId: String) async throws -> URL {
        let sess = try requireSession()
        guard var comps = URLComponents(string: "\(sess.serverURL)/Audio/\(trackId)/universal") else {
            throw MusicServerError.invalidURL(sess.serverURL)
        }
        comps.queryItems = [
            URLQueryItem(name: "UserId", value: sess.userId),
            URLQueryItem(name: "DeviceId", value: deviceId),
            URLQueryItem(name: "Container", value: "m4a,mp4,aac,mp3,flac,opus,ogg"),
            URLQueryItem(name: "AudioCodec", value: "aac"),
            URLQueryItem(name: "TranscodingContainer", value: "ts"),
            URLQueryItem(name: "TranscodingProtocol", value: "hls"),
            URLQueryItem(name: "MaxStreamingBitrate", value: "320000"),
            URLQueryItem(name: "ApiKey", value: sess.accessToken)
        ]
        guard let url = comps.url else { throw MusicServerError.invalidURL(sess.serverURL) }
        return url
    }

    public func videoURL(videoId: String, startTimeTicks: Int64) async throws -> URL {
        let sess = try requireSession()
        guard var comps = URLComponents(string: "\(sess.serverURL)/Videos/\(videoId)/master.m3u8") else {
            throw MusicServerError.invalidURL(sess.serverURL)
        }
        comps.queryItems = [
            URLQueryItem(name: "MediaSourceId", value: videoId),
            URLQueryItem(name: "DeviceId", value: deviceId),
            URLQueryItem(name: "VideoCodec", value: "h264"),
            URLQueryItem(name: "AudioCodec", value: "aac"),
            URLQueryItem(name: "StartTimeTicks", value: String(max(0, startTimeTicks))),
            URLQueryItem(name: "TranscodingMaxAudioChannels", value: "2"),
            URLQueryItem(name: "SegmentContainer", value: "ts"),
            URLQueryItem(name: "ApiKey", value: sess.accessToken)
        ]
        guard let url = comps.url else { throw MusicServerError.invalidURL(sess.serverURL) }
        return url
    }

    public func downloadURL(trackId: String) async throws -> URL {
        let sess = try requireSession()
        guard var comps = URLComponents(string: "\(sess.serverURL)/Items/\(trackId)/Download") else {
            throw MusicServerError.invalidURL(sess.serverURL)
        }
        comps.queryItems = [URLQueryItem(name: "ApiKey", value: sess.accessToken)]
        guard let url = comps.url else { throw MusicServerError.invalidURL(sess.serverURL) }
        return url
    }

    public func coverURL(itemId: String, tag: String?, maxWidth: Int) async -> URL? {
        guard let sess = currentSession else { return nil }
        guard var comps = URLComponents(string: "\(sess.serverURL)/Items/\(itemId)/Images/Primary") else {
            return nil
        }
        var items = [
            URLQueryItem(name: "maxWidth", value: String(maxWidth)),
            URLQueryItem(name: "quality", value: "90"),
            URLQueryItem(name: "ApiKey", value: sess.accessToken)
        ]
        if let tag, !tag.isEmpty {
            items.append(URLQueryItem(name: "tag", value: tag))
        }
        comps.queryItems = items
        return comps.url
    }

    public func mediaHTTPHeaders() async -> [String: String] {
        guard let sess = currentSession else { return [:] }
        return ["Authorization": authHeader(token: sess.accessToken)]
    }

    public func lyrics(trackId: String) async throws -> [LyricLine] {
        let sess = try requireSession()
        let req = try makeRequest(base: sess.serverURL, path: "/Audio/\(trackId)/Lyrics", token: sess.accessToken)
        let (data, http) = try await send(req)
        if http.statusCode == 404 { return [] }
        guard (200..<300).contains(http.statusCode) else { return [] }
        struct LyricsDTO: Decodable {
            struct LineDTO: Decodable {
                let Start: Int64?
                let Text: String?
            }
            let Lyrics: [LineDTO]?
        }
        let dto = try decode(LyricsDTO.self, from: data)
        return (dto.Lyrics ?? []).enumerated().compactMap { idx, line in
            guard let text = line.Text else { return nil }
            let start = line.Start.map { Double($0) / 10_000_000.0 }
            return LyricLine(id: "\(trackId)-\(idx)", startSeconds: start, text: text)
        }
    }

    public func createPlaylist(name: String, trackIds: [String]) async throws -> Playlist {
        let sess = try requireSession()
        let body = try JSONSerialization.data(withJSONObject: [
            "Name": name,
            "Ids": trackIds,
            "UserId": sess.userId,
            "MediaType": "Audio"
        ])
        let req = try makeRequest(base: sess.serverURL, path: "/Playlists", method: "POST", token: sess.accessToken, body: body)
        let (data, http) = try await send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw MusicServerError.serverError(http.statusCode, "Failed to create playlist")
        }
        struct CreateDTO: Decodable { let Id: String }
        let dto = try decode(CreateDTO.self, from: data)
        return Playlist(
            id: dto.Id,
            name: name,
            trackIds: trackIds,
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    public func addItemsToPlaylist(playlistId: String, trackIds: [String]) async throws {
        let sess = try requireSession()
        let req = try makeRequest(
            base: sess.serverURL,
            path: "/Playlists/\(playlistId)/Items",
            method: "POST",
            queryItems: [
                URLQueryItem(name: "ids", value: trackIds.joined(separator: ",")),
                URLQueryItem(name: "userId", value: sess.userId)
            ],
            token: sess.accessToken
        )
        let (_, http) = try await send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw MusicServerError.serverError(http.statusCode, "Failed to add playlist items")
        }
    }

    public func removeItemsFromPlaylist(playlistId: String, trackIds: [String]) async throws {
        let sess = try requireSession()
        let req = try makeRequest(
            base: sess.serverURL,
            path: "/Playlists/\(playlistId)/Items",
            method: "DELETE",
            queryItems: [URLQueryItem(name: "entryIds", value: trackIds.joined(separator: ","))],
            token: sess.accessToken
        )
        let (_, http) = try await send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw MusicServerError.serverError(http.statusCode, "Failed to remove playlist items")
        }
    }

    public func setFavorite(trackId: String, isFavorite: Bool) async throws {
        let sess = try requireSession()
        let req = try makeRequest(
            base: sess.serverURL,
            path: "/UserFavoriteItems/\(trackId)",
            method: isFavorite ? "POST" : "DELETE",
            queryItems: [URLQueryItem(name: "userId", value: sess.userId)],
            token: sess.accessToken
        )
        let (_, http) = try await send(req)
        guard (200..<300).contains(http.statusCode) else {
            throw MusicServerError.serverError(http.statusCode, "Failed to update favorite")
        }
    }

    public func reportPlaybackStart(trackId: String, positionTicks: Int64) async {
        await postSessionEvent(path: "/Sessions/Playing", trackId: trackId, positionTicks: positionTicks, isPaused: false)
    }

    public func reportPlaybackProgress(trackId: String, positionTicks: Int64, isPaused: Bool) async {
        await postSessionEvent(path: "/Sessions/Playing/Progress", trackId: trackId, positionTicks: positionTicks, isPaused: isPaused)
    }

    public func reportPlaybackStopped(trackId: String, positionTicks: Int64) async {
        await postSessionEvent(path: "/Sessions/Playing/Stopped", trackId: trackId, positionTicks: positionTicks, isPaused: true)
    }

    private func postSessionEvent(path: String, trackId: String, positionTicks: Int64, isPaused: Bool) async {
        guard let sess = currentSession else { return }
        guard let body = try? JSONSerialization.data(withJSONObject: [
            "ItemId": trackId,
            "PositionTicks": max(0, positionTicks),
            "IsPaused": isPaused
        ]) else { return }
        guard let req = try? makeRequest(base: sess.serverURL, path: path, method: "POST", token: sess.accessToken, body: body) else { return }
        _ = try? await send(req)
    }

    public func sync(operations: [OutboxOperation], since: Date?) async throws -> SyncResult {
        var applied: [String] = []
        let sorted = operations.sorted { $0.updatedAtMs < $1.updatedAtMs }
        for op in sorted {
            let payload = (try? JSONSerialization.jsonObject(with: Data(op.payloadJSON.utf8)) as? [String: Any]) ?? [:]
            switch op.type {
            case .setFavorite:
                let fav = payload["isFavorite"] as? Bool ?? true
                try await setFavorite(trackId: op.entityId, isFavorite: fav)
            case .createPlaylist:
                let name = payload["name"] as? String ?? "Untitled Playlist"
                let ids = payload["trackIds"] as? [String] ?? []
                _ = try await createPlaylist(name: name, trackIds: ids)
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
        let snapshot = try await library(since: since, searchTerm: nil)
        return SyncResult(appliedOperationIds: applied, snapshot: snapshot)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw MusicServerError.decodingError(error.localizedDescription)
        }
    }
}

private struct ItemsResponseDTO: Decodable {
    struct ItemDTO: Decodable {
        struct NamedId: Decodable { let Id: String; let Name: String }
        struct MediaSourceDTO: Decodable { let Size: Int64? }
        struct UserDataDTO: Decodable { let IsFavorite: Bool?; let PlayCount: Int? }

        let Id: String
        let Name: String
        let `Type`: String
        let Path: String?
        let Overview: String?
        let Album: String?
        let AlbumId: String?
        let AlbumArtist: String?
        let Artists: [String]?
        let ArtistItems: [NamedId]?
        let IndexNumber: Int?
        let ProductionYear: Int?
        let RunTimeTicks: Int64?
        let ImageTags: [String: String]?
        let AlbumPrimaryImageTag: String?
        let MediaSources: [MediaSourceDTO]?
        let UserData: UserDataDTO?
    }
    let Items: [ItemDTO]
}

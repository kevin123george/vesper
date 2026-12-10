import Foundation

public struct ServerInfo: Codable, Sendable, Equatable {
    public let serverName: String
    public let version: String
    public let serverId: String
    public let baseURL: String

    public init(serverName: String, version: String, serverId: String, baseURL: String) {
        self.serverName = serverName
        self.version = version
        self.serverId = serverId
        self.baseURL = baseURL
    }
}

public struct AuthSession: Codable, Sendable, Equatable {
    public let serverURL: String
    public let userId: String
    public let username: String
    public let accessToken: String
    public let serverId: String
    public let isMock: Bool

    public init(
        serverURL: String,
        userId: String,
        username: String,
        accessToken: String,
        serverId: String,
        isMock: Bool = false
    ) {
        self.serverURL = serverURL
        self.userId = userId
        self.username = username
        self.accessToken = accessToken
        self.serverId = serverId
        self.isMock = isMock
    }
}

public struct Artist: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let imageTag: String?

    public init(id: String, name: String, imageTag: String? = nil) {
        self.id = id
        self.name = name
        self.imageTag = imageTag
    }
}

public struct Album: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artistId: String?
    public let artistName: String
    public let year: Int?
    public let imageTag: String?
    public var isPinned: Bool

    public init(
        id: String,
        title: String,
        artistId: String? = nil,
        artistName: String,
        year: Int? = nil,
        imageTag: String? = nil,
        isPinned: Bool = false
    ) {
        self.id = id
        self.title = title
        self.artistId = artistId
        self.artistName = artistName
        self.year = year
        self.imageTag = imageTag
        self.isPinned = isPinned
    }
}

public struct MusicVideo: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let fileStem: String
    public let youtubeId: String?
    public let durationSeconds: Double
    public let imageTag: String?

    public init(
        id: String,
        title: String,
        fileStem: String,
        youtubeId: String? = nil,
        durationSeconds: Double = 0,
        imageTag: String? = nil
    ) {
        self.id = id
        self.title = title
        self.fileStem = fileStem
        self.youtubeId = youtubeId
        self.durationSeconds = durationSeconds
        self.imageTag = imageTag
    }
}

public struct Track: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let artistId: String?
    public let artistName: String
    public let albumId: String?
    public let albumTitle: String
    public let trackNumber: Int?
    public let durationSeconds: Double
    public let fileExtension: String
    public let fileStem: String
    public let youtubeId: String?
    public var pairedVideoId: String?
    public let imageTag: String?
    public let sizeBytes: Int64
    public var isFavorite: Bool
    public var isPinned: Bool
    public var playCount: Int
    public var lastPlayedAtMs: Int64
    public var updatedAtMs: Int64

    public init(
        id: String,
        title: String,
        artistId: String? = nil,
        artistName: String,
        albumId: String? = nil,
        albumTitle: String,
        trackNumber: Int? = nil,
        durationSeconds: Double,
        fileExtension: String = "m4a",
        fileStem: String = "",
        youtubeId: String? = nil,
        pairedVideoId: String? = nil,
        imageTag: String? = nil,
        sizeBytes: Int64 = 0,
        isFavorite: Bool = false,
        isPinned: Bool = false,
        playCount: Int = 0,
        lastPlayedAtMs: Int64 = 0,
        updatedAtMs: Int64 = 0
    ) {
        self.id = id
        self.title = title
        self.artistId = artistId
        self.artistName = artistName
        self.albumId = albumId
        self.albumTitle = albumTitle
        self.trackNumber = trackNumber
        self.durationSeconds = durationSeconds
        self.fileExtension = fileExtension
        self.fileStem = fileStem
        self.youtubeId = youtubeId
        self.pairedVideoId = pairedVideoId
        self.imageTag = imageTag
        self.sizeBytes = sizeBytes
        self.isFavorite = isFavorite
        self.isPinned = isPinned
        self.playCount = playCount
        self.lastPlayedAtMs = lastPlayedAtMs
        self.updatedAtMs = updatedAtMs
    }

    public var hasPairedVideo: Bool {
        pairedVideoId != nil && !(pairedVideoId?.isEmpty ?? true)
    }
}

public struct Playlist: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var trackIds: [String]
    public var keepDownloaded: Bool
    public var updatedAtMs: Int64

    public init(
        id: String,
        name: String,
        trackIds: [String] = [],
        keepDownloaded: Bool = false,
        updatedAtMs: Int64 = 0
    ) {
        self.id = id
        self.name = name
        self.trackIds = trackIds
        self.keepDownloaded = keepDownloaded
        self.updatedAtMs = updatedAtMs
    }
}

public struct LyricLine: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let startSeconds: Double?
    public let text: String

    public init(id: String = UUID().uuidString, startSeconds: Double? = nil, text: String) {
        self.id = id
        self.startSeconds = startSeconds
        self.text = text
    }
}

public struct LibrarySnapshot: Codable, Sendable {
    public let artists: [Artist]
    public let albums: [Album]
    public let tracks: [Track]
    public let musicVideos: [MusicVideo]
    public let playlists: [Playlist]
    public let syncedAtMs: Int64

    public init(
        artists: [Artist],
        albums: [Album],
        tracks: [Track],
        musicVideos: [MusicVideo],
        playlists: [Playlist],
        syncedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.artists = artists
        self.albums = albums
        self.tracks = tracks
        self.musicVideos = musicVideos
        self.playlists = playlists
        self.syncedAtMs = syncedAtMs
    }
}

public enum DownloadStatus: String, Codable, Sendable {
    case queued
    case downloading
    case paused
    case completed
    case failed
}

public struct DownloadRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: String { trackId }
    public let trackId: String
    public var status: DownloadStatus
    public var localRelativePath: String?
    public var bytesDownloaded: Int64
    public var totalBytes: Int64
    public var errorMessage: String?
    public var updatedAtMs: Int64

    public init(
        trackId: String,
        status: DownloadStatus,
        localRelativePath: String? = nil,
        bytesDownloaded: Int64 = 0,
        totalBytes: Int64 = 0,
        errorMessage: String? = nil,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.trackId = trackId
        self.status = status
        self.localRelativePath = localRelativePath
        self.bytesDownloaded = bytesDownloaded
        self.totalBytes = totalBytes
        self.errorMessage = errorMessage
        self.updatedAtMs = updatedAtMs
    }

    public var progress: Double {
        guard totalBytes > 0 else { return status == .completed ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(bytesDownloaded) / Double(totalBytes)))
    }
}

public enum OutboxOpType: String, Codable, Sendable {
    case setFavorite
    case createPlaylist
    case addPlaylistItem
    case removePlaylistItem
    case recordPlay
}

public struct OutboxOperation: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let type: OutboxOpType
    public let entityId: String
    public let payloadJSON: String
    public let updatedAtMs: Int64

    public init(
        id: String = UUID().uuidString,
        type: OutboxOpType,
        entityId: String,
        payloadJSON: String,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.type = type
        self.entityId = entityId
        self.payloadJSON = payloadJSON
        self.updatedAtMs = updatedAtMs
    }
}

public struct SyncResult: Sendable {
    public let appliedOperationIds: [String]
    public let snapshot: LibrarySnapshot

    public init(appliedOperationIds: [String], snapshot: LibrarySnapshot) {
        self.appliedOperationIds = appliedOperationIds
        self.snapshot = snapshot
    }
}

public enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off
    case all
    case one
}

public enum SleepTimerPreset: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case fifteen = 15
    case thirty = 30
    case fortyFive = 45
    case sixty = 60
    case endOfTrack = -1

    public var id: Int { rawValue }
    public var label: String {
        switch self {
        case .off: return "Off"
        case .fifteen: return "15 min"
        case .thirty: return "30 min"
        case .fortyFive: return "45 min"
        case .sixty: return "60 min"
        case .endOfTrack: return "End of track"
        }
    }
}

public struct PlaybackSnapshot: Codable, Equatable, Sendable {
    public let queueTrackIds: [String]
    public let currentIndex: Int
    public let positionSeconds: Double
    public let isShuffle: Bool
    public let repeatMode: RepeatMode
    public let volume: Double

    public init(
        queueTrackIds: [String],
        currentIndex: Int,
        positionSeconds: Double,
        isShuffle: Bool,
        repeatMode: RepeatMode,
        volume: Double
    ) {
        self.queueTrackIds = queueTrackIds
        self.currentIndex = currentIndex
        self.positionSeconds = positionSeconds
        self.isShuffle = isShuffle
        self.repeatMode = repeatMode
        self.volume = volume
    }
}

public enum MusicServerError: LocalizedError, Sendable, Equatable {
    case invalidURL(String)
    case unreachable(String)
    case invalidCredentials
    case unauthorized
    case serverError(Int, String)
    case decodingError(String)
    case offline

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid server address: \(raw)"
        case .unreachable(let host):
            return "Could not reach server at \(host). Check LAN or Tailscale connection."
        case .invalidCredentials:
            return "Incorrect username or password. Please check your Jellyfin credentials."
        case .unauthorized:
            return "Your session expired. Sign in again."
        case .serverError(let code, let detail):
            return "Server returned HTTP \(code): \(detail)"
        case .decodingError(let detail):
            return "Unexpected server response: \(detail)"
        case .offline:
            return "You are offline. Reconnect to perform this action."
        }
    }
}

/// Pairs audio tracks with music videos by `comment=yt:<id>` first, then exact base file stem.
public enum TrackVideoMatcher {
    public static func extractYouTubeId(from comment: String?) -> String? {
        guard let comment, !comment.isEmpty else { return nil }
        if let range = comment.range(of: #"yt:([A-Za-z0-9_-]{11})"#, options: .regularExpression) {
            let match = String(comment[range])
            return String(match.dropFirst(3))
        }
        return nil
    }

    public static func pair(tracks: [Track], videos: [MusicVideo]) -> [Track] {
        var videoByYtId: [String: String] = [:]
        var videoByStem: [String: String] = [:]
        for v in videos {
            if let yt = v.youtubeId, !yt.isEmpty {
                videoByYtId[yt] = v.id
            }
            let normStem = v.fileStem.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if !normStem.isEmpty {
                videoByStem[normStem] = v.id
            }
        }
        return tracks.map { track in
            var copy = track
            if let yt = copy.youtubeId, let vid = videoByYtId[yt] {
                copy.pairedVideoId = vid
            } else {
                let normStem = copy.fileStem.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if !normStem.isEmpty, let vid = videoByStem[normStem] {
                    copy.pairedVideoId = vid
                }
            }
            return copy
        }
    }
}

import Foundation

/// The single server abstraction every Vesper client feature uses.
/// Currently implemented by `JellyfinMusicServer` and `MockMusicServer` so a custom server can replace Jellyfin later.
public protocol MusicServer: Sendable {
    var session: AuthSession? { get async }

    func ping(serverURL: String) async throws -> ServerInfo
    func login(serverURL: String, username: String, password: String) async throws -> AuthSession
    func restoreSession(_ session: AuthSession) async

    func library(since: Date?, searchTerm: String?) async throws -> LibrarySnapshot
    func audioURL(trackId: String) async throws -> URL
    func videoURL(videoId: String, startTimeTicks: Int64) async throws -> URL
    func downloadURL(trackId: String) async throws -> URL
    func coverURL(itemId: String, tag: String?, maxWidth: Int) async -> URL?
    func mediaHTTPHeaders() async -> [String: String]
    func lyrics(trackId: String) async throws -> [LyricLine]

    func createPlaylist(name: String, trackIds: [String]) async throws -> Playlist
    func addItemsToPlaylist(playlistId: String, trackIds: [String]) async throws
    func removeItemsFromPlaylist(playlistId: String, trackIds: [String]) async throws
    func setFavorite(trackId: String, isFavorite: Bool) async throws

    func reportPlaybackStart(trackId: String, positionTicks: Int64) async
    func reportPlaybackProgress(trackId: String, positionTicks: Int64, isPaused: Bool) async
    func reportPlaybackStopped(trackId: String, positionTicks: Int64) async

    /// Replays offline outbox operations in chronological order (later timestamp wins) and returns updated library state.
    func sync(operations: [OutboxOperation], since: Date?) async throws -> SyncResult
}

public extension MusicServer {
    func mediaHTTPHeaders() async -> [String: String] { [:] }
}

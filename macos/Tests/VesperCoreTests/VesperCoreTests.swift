import XCTest
import AVFoundation
@testable import VesperCore

final class VesperCoreTests: XCTestCase {
    private func makeTempDir(_ name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vesper-test-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// CHECK: Wrong password and unreachable server show clear messages.
    func testWrongPasswordAndUnreachableServerErrors() async throws {
        let server = try MockMusicServer()

        do {
            _ = try await server.login(serverURL: "http://192.168.0.22:8096", username: "astra", password: "wrong")
            XCTFail("Expected invalidCredentials error")
        } catch let err as MusicServerError {
            XCTAssertEqual(err, .invalidCredentials)
            XCTAssertTrue(err.localizedDescription.lowercased().contains("password"))
        }

        do {
            _ = try await server.ping(serverURL: "http://unreachable.local:8096")
            XCTFail("Expected unreachable error")
        } catch let err as MusicServerError {
            XCTAssertEqual(err, .unreachable("http://unreachable.local:8096"))
            XCTAssertTrue(err.localizedDescription.lowercased().contains("could not reach"))
        }
    }

    /// CHECK: Kill app mid-download, reopen, download resumes via HTTP Range, final size matches server.
    func testKillMidDownloadResumesViaRangeAndMatchesExactSize() async throws {
        let dir = try makeTempDir("range-resume")
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetSize = 512_000
        let server = try MockMusicServer(assetDirectory: dir.appendingPathComponent("server"), syntheticFileSizeBytes: targetSize)
        _ = try await server.login(serverURL: "mock", username: "astra", password: "ok")
        let snap = try await server.library(since: nil, searchTerm: nil)
        let track = try XCTUnwrap(snap.tracks.first)
        let remoteURL = try await server.downloadURL(trackId: track.id)

        let dbURL = dir.appendingPathComponent("vesper.sqlite")
        let downloadsDir = dir.appendingPathComponent("downloads")

        // Session 1: Abort mid-download after 120 KB (simulating killing the app)
        do {
            let db1 = try LocalDatabase(dbURL: dbURL)
            try await db1.mergeSnapshot(snap)
            let dm1 = try DownloadManager(downloadsDirectory: downloadsDir, database: db1)
            do {
                _ = try await dm1.downloadTrack(track, from: remoteURL, abortAfterBytes: 120_000)
                XCTFail("Expected simulated abort")
            } catch {
                // Expected cancellation
            }
            let partURL = await dm1.partFileURL(trackId: track.id)
            XCTAssertTrue(FileManager.default.fileExists(atPath: partURL.path), ".part file must persist after kill")
            let partSize = try FileManager.default.attributesOfItem(atPath: partURL.path)[.size] as? Int64 ?? 0
            XCTAssertGreaterThanOrEqual(partSize, 120_000)
            XCTAssertLessThan(partSize, track.sizeBytes)
            let finalBeforeResume = await dm1.finalFileURL(trackId: track.id, ext: track.fileExtension)
            XCTAssertFalse(FileManager.default.fileExists(atPath: finalBeforeResume.path), "Incomplete file must never be renamed early")
        }

        // Session 2: "Reopen app" with fresh LocalDatabase + DownloadManager and resume
        let db2 = try LocalDatabase(dbURL: dbURL)
        let dm2 = try DownloadManager(downloadsDirectory: downloadsDir, database: db2)
        let completed = try await dm2.downloadTrack(track, from: remoteURL)
        XCTAssertEqual(completed.status, .completed)
        XCTAssertEqual(completed.bytesDownloaded, track.sizeBytes)
        XCTAssertEqual(completed.totalBytes, track.sizeBytes)

        let localFile = await dm2.localFileURL(for: track)
        XCTAssertNotNil(localFile)
        let actualSize = try FileManager.default.attributesOfItem(atPath: XCTUnwrap(localFile).path)[.size] as? Int64 ?? 0
        XCTAssertEqual(actualSize, track.sizeBytes, "Resumed file size must match server exactly")
        let partURLAfter = await dm2.partFileURL(trackId: track.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partURLAfter.path), ".part file must be renamed away on completion")
    }

    /// CHECK: Storage cap evicts least-recently-played unpinned album when a third album arrives, keeping pinned items.
    func testStorageCapEvictsLeastRecentlyPlayedAndKeepsPinned() async throws {
        let dir = try makeTempDir("cap-eviction")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Each track = 1.2 MB; cap = 2.6 MB -> holds 2 tracks max, 3rd download must evict LRU unpinned track while keeping pinned track
        let fileSize = 1_200_000
        let server = try MockMusicServer(assetDirectory: dir.appendingPathComponent("server"), syntheticFileSizeBytes: fileSize)
        _ = try await server.login(serverURL: "mock", username: "astra", password: "ok")
        let snap = try await server.library(since: nil, searchTerm: nil)

        let db = try LocalDatabase(dbURL: dir.appendingPathComponent("vesper.sqlite"))
        try await db.mergeSnapshot(snap)

        // Pick 3 distinct tracks:
        // tr-1: favourite (pinned!) and played earliest (ts = 1000)
        // tr-2: unpinned, played early (ts = 2000) -> MUST be evicted first!
        // tr-4: unpinned, played recently (ts = 9000) -> stays when tr-6 downloads if cap fits 2? Wait: 3 tracks = 3.6 MB > 2.6 MB -> 1 eviction needed -> tr-2 evicted!
        let tr1 = try XCTUnwrap(snap.tracks.first(where: { $0.id == "tr-1" })) // isFavorite == true
        let tr2 = try XCTUnwrap(snap.tracks.first(where: { $0.id == "tr-2" }))
        let tr4 = try XCTUnwrap(snap.tracks.first(where: { $0.id == "tr-4" }))

        try await db.recordTrackPlayed(trackId: tr1.id, playedAtMs: 1000)
        try await db.recordTrackPlayed(trackId: tr2.id, playedAtMs: 2000)
        try await db.recordTrackPlayed(trackId: tr4.id, playedAtMs: 9000)

        let dm = try DownloadManager(
            downloadsDirectory: dir.appendingPathComponent("downloads"),
            database: db,
            storageCapBytes: 2_600_000
        )

        _ = try await dm.downloadTrack(tr1, from: try await server.downloadURL(trackId: tr1.id))
        _ = try await dm.downloadTrack(tr2, from: try await server.downloadURL(trackId: tr2.id))
        // Now 2.4 MB used (<= 2.6 MB). Downloading tr4 brings usage to 3.6 MB -> must evict tr2 (LRU unpinned), NOT tr1 (favourite/pinned, even though tr1 has older timestamp 1000)!
        _ = try await dm.downloadTrack(tr4, from: try await server.downloadURL(trackId: tr4.id))

        let tr1Local = await dm.localFileURL(for: tr1)
        let tr2Local = await dm.localFileURL(for: tr2)
        let tr4Local = await dm.localFileURL(for: tr4)

        XCTAssertNotNil(tr1Local, "Pinned/favourite track must NEVER be evicted even if oldest played")
        XCTAssertNil(tr2Local, "Least recently played unpinned track must be evicted to stay under storage cap")
        XCTAssertNotNil(tr4Local, "Newly downloaded track must remain present")
        let usedBytes = await dm.totalDownloadedBytes()
        XCTAssertLessThanOrEqual(usedBytes, 2_600_000)
    }

    /// CHECK: Offline SQLite browse/search + Offline Outbox LWW sync upon reconnect.
    func testOfflineSearchAndOutboxSyncLastWriteWins() async throws {
        let dir = try makeTempDir("offline-outbox")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = try MockMusicServer(assetDirectory: dir.appendingPathComponent("server"))
        _ = try await server.login(serverURL: "mock", username: "astra", password: "ok")
        let initial = try await server.library(since: nil, searchTerm: nil)

        let db = try LocalDatabase(dbURL: dir.appendingPathComponent("vesper.sqlite"))
        try await db.mergeSnapshot(initial)

        // Go offline: search must still work from local SQLite
        await server.setSimulatedOffline(true)
        let hits = await db.fetchTracks(search: "Aasa")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.title, "Aasa Kooda")

        // Edit playlist + favourite while offline -> enqueued in outbox
        let newPl = Playlist(id: "pl-offline-1", name: "Roadtrip Offline", trackIds: ["tr-2", "tr-4"], keepDownloaded: true, updatedAtMs: 50_000)
        try await db.upsertPlaylist(newPl)
        let payloadData = try JSONSerialization.data(withJSONObject: ["name": newPl.name, "trackIds": newPl.trackIds])
        try await db.enqueueOutbox(OutboxOperation(
            type: .createPlaylist,
            entityId: newPl.id,
            payloadJSON: String(decoding: payloadData, as: UTF8.self),
            updatedAtMs: 50_000
        ))
        // Conflicting favorite toggles: false at t=1000, true at t=2000 -> later timestamp wins!
        try await db.enqueueOutbox(OutboxOperation(type: .setFavorite, entityId: "tr-2", payloadJSON: #"{"isFavorite":false}"#, updatedAtMs: 1000))
        try await db.enqueueOutbox(OutboxOperation(type: .setFavorite, entityId: "tr-2", payloadJSON: #"{"isFavorite":true}"#, updatedAtMs: 2000))

        // Reconnect and flush outbox
        await server.setSimulatedOffline(false)
        let pending = await db.fetchOutbox()
        XCTAssertEqual(pending.count, 3)
        let syncResult = try await server.sync(operations: pending, since: nil)
        try await db.removeOutbox(ids: syncResult.appliedOperationIds)
        try await db.mergeSnapshot(syncResult.snapshot)

        let remainingOutbox = await db.fetchOutbox()
        XCTAssertTrue(remainingOutbox.isEmpty)
        let serverPlaylists = try await server.library(since: nil, searchTerm: nil).playlists
        XCTAssertTrue(serverPlaylists.contains(where: { $0.id == "pl-offline-1" && $0.name == "Roadtrip Offline" }))
        let tr2After = syncResult.snapshot.tracks.first(where: { $0.id == "tr-2" })
        XCTAssertEqual(tr2After?.isFavorite, true, "Later timestamp must win in LWW sync")
    }

    /// CHECK: Gapless AVQueuePlayer preloads next track & Audio<->Video switch preserves playback position + disables video offline.
    @MainActor
    func testGaplessPreloadAndAudioVideoSwitchPreservesPosition() async throws {
        let dir = try makeTempDir("playback")
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = try MockMusicServer(assetDirectory: dir.appendingPathComponent("server"))
        _ = try await server.login(serverURL: "mock", username: "astra", password: "ok")
        let snap = try await server.library(since: nil, searchTerm: nil)

        let engine = PlaybackEngine(headless: true)
        engine.volume = 0.0
        engine.configure(
            urlResolver: { track, mode, startSeconds in
                if mode == .video, let vid = track.pairedVideoId {
                    return try await server.videoURL(videoId: vid, startTimeTicks: Int64(startSeconds * 10_000_000))
                }
                return try await server.audioURL(trackId: track.id)
            },
            onTrackPlayed: { _ in },
            onStatePersist: { _ in }
        )

        await engine.playQueue(Array(snap.tracks.prefix(2)), startingAt: 0, seekTo: 0, autoPlay: true)
        // Gapless: AVQueuePlayer should already hold 2 items (current + preloaded next)
        XCTAssertEqual(engine.audioPlayer.items().count, 2, "AVQueuePlayer must preload next track for gapless playback")

        // Seek to 1.5s and switch to Video while online -> position preserved
        await engine.seek(to: 1.5)
        await engine.switchMode(to: .video, isOnline: true)
        XCTAssertEqual(engine.mode, .video)
        XCTAssertEqual(engine.currentTime, 1.5, accuracy: 0.4)

        // Switch back to Audio -> position preserved
        await engine.switchMode(to: .audio, isOnline: true)
        XCTAssertEqual(engine.mode, .audio)
        XCTAssertEqual(engine.currentTime, 1.5, accuracy: 0.4)

        // While offline, switching to Video must be blocked
        await engine.switchMode(to: .video, isOnline: false)
        XCTAssertEqual(engine.mode, .audio, "Video mode must be refused while offline")
        XCTAssertNotNil(engine.lastPlaybackError)

        engine.pause()
    }
}

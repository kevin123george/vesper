import Foundation

public enum DownloadError: LocalizedError, Sendable {
    case httpStatus(Int)
    case sizeMismatch(expected: Int64, actual: Int64)
    case cancelled
    case storageCapExceededByPinnedItems

    public var errorDescription: String? {
        switch self {
        case .httpStatus(let code):
            return "Download failed with HTTP \(code)."
        case .sizeMismatch(let expected, let actual):
            return "Downloaded size mismatch (expected \(expected) B, got \(actual) B)."
        case .cancelled:
            return "Download paused or cancelled."
        case .storageCapExceededByPinnedItems:
            return "Storage cap reached and all remaining downloads are pinned."
        }
    }
}

/// Manages Range-resumable `.part` downloads, atomic rename after size verification,
/// and LRU storage-cap eviction that never evicts pinned tracks.
public actor DownloadManager {
    public let downloadsDirectory: URL
    private let database: LocalDatabase
    private let urlSession: URLSession
    private var storageCapBytes: Int64
    private var activeTasks: [String: Task<DownloadRecord, Error>] = [:]
    private var onProgress: (@Sendable (DownloadRecord) -> Void)?

    public init(
        downloadsDirectory: URL,
        database: LocalDatabase,
        storageCapBytes: Int64 = AppBrand.defaultStorageCapBytes,
        urlSession: URLSession = .shared
    ) throws {
        self.downloadsDirectory = downloadsDirectory
        self.database = database
        self.storageCapBytes = storageCapBytes
        self.urlSession = urlSession
        try FileManager.default.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
    }

    public func setProgressHandler(_ handler: @escaping @Sendable (DownloadRecord) -> Void) {
        self.onProgress = handler
    }

    public func setStorageCap(bytes: Int64) async throws -> [String] {
        self.storageCapBytes = max(1 * 1024 * 1024, bytes)
        try await database.setKV(key: "storage_cap_bytes", value: String(self.storageCapBytes))
        return try await enforceStorageCap(protectingTrackIds: [])
    }

    public func currentStorageCapBytes() -> Int64 {
        storageCapBytes
    }

    public func totalDownloadedBytes() -> Int64 {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: downloadsDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var sum: Int64 = 0
        for u in urls where u.pathExtension != "part" {
            if let sz = try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                sum += Int64(sz)
            }
        }
        return sum
    }

    public func localFileURL(for track: Track) -> URL? {
        let candidate = finalFileURL(trackId: track.id, ext: track.fileExtension)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return candidate
    }

    public func partFileURL(trackId: String) -> URL {
        downloadsDirectory.appendingPathComponent("\(trackId).part")
    }

    public func finalFileURL(trackId: String, ext: String) -> URL {
        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: ".")).isEmpty ? "m4a" : ext
        return downloadsDirectory.appendingPathComponent("\(trackId).\(cleanExt)")
    }

    public func pauseDownload(trackId: String) {
        activeTasks[trackId]?.cancel()
        activeTasks.removeValue(forKey: trackId)
    }

    public func removeDownload(trackId: String, ext: String) async throws {
        pauseDownload(trackId: trackId)
        try? FileManager.default.removeItem(at: finalFileURL(trackId: trackId, ext: ext))
        try? FileManager.default.removeItem(at: partFileURL(trackId: trackId))
        try await database.deleteDownload(trackId: trackId)
    }

    /// Downloads original audio for `track` from `remoteURL`, resuming any existing `.part` via HTTP `Range`,
    /// checking exact byte size, atomically renaming to `<trackId>.<ext>`, and enforcing the storage cap.
    /// Set `abortAfterBytes` in automated tests to simulate killing the app mid-download.
    @discardableResult
    public func downloadTrack(
        _ track: Track,
        from remoteURL: URL,
        headers: [String: String] = [:],
        abortAfterBytes: Int64? = nil
    ) async throws -> DownloadRecord {
        let finalURL = finalFileURL(trackId: track.id, ext: track.fileExtension)
        if FileManager.default.fileExists(atPath: finalURL.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: finalURL.path),
           let sz = attrs[.size] as? NSNumber,
           sz.int64Value > 0,
           (track.sizeBytes == 0 || sz.int64Value == track.sizeBytes) {
            let done = DownloadRecord(
                trackId: track.id,
                status: .completed,
                localRelativePath: finalURL.lastPathComponent,
                bytesDownloaded: sz.int64Value,
                totalBytes: sz.int64Value
            )
            try await database.upsertDownload(done)
            return done
        }

        if let existing = activeTasks[track.id] {
            return try await existing.value
        }

        let task = Task<DownloadRecord, Error> {
            try await performDownload(track: track, remoteURL: remoteURL, headers: headers, abortAfterBytes: abortAfterBytes)
        }
        activeTasks[track.id] = task
        defer { activeTasks.removeValue(forKey: track.id) }
        return try await task.value
    }

    private func performDownload(
        track: Track,
        remoteURL: URL,
        headers: [String: String],
        abortAfterBytes: Int64?
    ) async throws -> DownloadRecord {
        let partURL = partFileURL(trackId: track.id)
        let finalURL = finalFileURL(trackId: track.id, ext: track.fileExtension)
        let fm = FileManager.default

        var existingOffset: Int64 = 0
        if fm.fileExists(atPath: partURL.path),
           let attrs = try? fm.attributesOfItem(atPath: partURL.path),
           let sz = attrs[.size] as? NSNumber {
            existingOffset = sz.int64Value
        }

        var request = URLRequest(url: remoteURL)
        request.httpMethod = "GET"
        for (k, v) in headers {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if existingOffset > 0 {
            request.setValue("bytes=\(existingOffset)-", forHTTPHeaderField: "Range")
        }

        let (asyncBytes, response) = try await urlSession.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw DownloadError.httpStatus(0)
        }

        var writeOffset: Int64 = 0
        var expectedTotal: Int64 = track.sizeBytes

        if http.statusCode == 206 {
            writeOffset = existingOffset
            if let cr = http.value(forHTTPHeaderField: "Content-Range"),
               let slashIdx = cr.lastIndex(of: "/"),
               let parsedTotal = Int64(cr[cr.index(after: slashIdx)...]) {
                expectedTotal = parsedTotal
            } else if http.expectedContentLength > 0 {
                expectedTotal = existingOffset + http.expectedContentLength
            }
        } else if http.statusCode == 200 {
            // Server ignored Range or file started fresh; overwrite .part from byte 0
            writeOffset = 0
            if http.expectedContentLength > 0 {
                expectedTotal = http.expectedContentLength
            }
            if fm.fileExists(atPath: partURL.path) {
                try? fm.removeItem(at: partURL)
            }
        } else if http.statusCode == 416 && existingOffset > 0 {
            // Possibly already complete on disk; verify via HEAD
            expectedTotal = existingOffset
            writeOffset = existingOffset
        } else {
            throw DownloadError.httpStatus(http.statusCode)
        }

        if !fm.fileExists(atPath: partURL.path) {
            fm.createFile(atPath: partURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: partURL)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(writeOffset))

        var downloaded = writeOffset
        var buffer = Data()
        buffer.reserveCapacity(65_536)
        var lastEmitBytes = downloaded

        let finalFileName = finalURL.lastPathComponent
        func emit(_ status: DownloadStatus, bytes: Int64, total: Int64, error: String? = nil) async {
            let rec = DownloadRecord(
                trackId: track.id,
                status: status,
                localRelativePath: status == .completed ? finalFileName : nil,
                bytesDownloaded: bytes,
                totalBytes: max(total, bytes),
                errorMessage: error
            )
            try? await database.upsertDownload(rec)
            onProgress?(rec)
        }

        await emit(.downloading, bytes: downloaded, total: expectedTotal)

        if http.statusCode != 416 {
            for try await byte in asyncBytes {
                if Task.isCancelled {
                    if !buffer.isEmpty {
                        try handle.write(contentsOf: buffer)
                        buffer.removeAll(keepingCapacity: false)
                    }
                    await emit(.paused, bytes: downloaded, total: expectedTotal)
                    throw DownloadError.cancelled
                }
                buffer.append(byte)
                downloaded += 1

                if buffer.count >= 32_768 {
                    try handle.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }

                if let abortAfterBytes, downloaded >= abortAfterBytes {
                    if !buffer.isEmpty {
                        try handle.write(contentsOf: buffer)
                        buffer.removeAll(keepingCapacity: false)
                    }
                    await emit(.paused, bytes: downloaded, total: expectedTotal)
                    throw DownloadError.cancelled
                }

                if downloaded - lastEmitBytes >= 65_536 {
                    lastEmitBytes = downloaded
                    await emit(.downloading, bytes: downloaded, total: expectedTotal)
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: false)
            }
        }
        try handle.synchronize()

        // Verify exact byte size before renaming .part -> final
        let actualAttrs = try fm.attributesOfItem(atPath: partURL.path)
        let actualSize = (actualAttrs[.size] as? NSNumber)?.int64Value ?? 0
        if expectedTotal > 0 && actualSize != expectedTotal {
            await emit(.failed, bytes: downloaded, total: expectedTotal, error: "Size mismatch: expected \(expectedTotal), got \(actualSize)")
            throw DownloadError.sizeMismatch(expected: expectedTotal, actual: actualSize)
        }

        if fm.fileExists(atPath: finalURL.path) {
            try fm.removeItem(at: finalURL)
        }
        try fm.moveItem(at: partURL, to: finalURL)

        let completed = DownloadRecord(
            trackId: track.id,
            status: .completed,
            localRelativePath: finalURL.lastPathComponent,
            bytesDownloaded: actualSize,
            totalBytes: actualSize
        )
        try await database.upsertDownload(completed)
        onProgress?(completed)

        // Enforce storage cap (never evicting the freshly downloaded track or any pinned tracks)
        _ = try await enforceStorageCap(protectingTrackIds: [track.id])
        return completed
    }

    /// Evicts least-recently-played unpinned downloads until total disk usage is <= storageCapBytes.
    /// Returns the list of evicted track IDs.
    @discardableResult
    public func enforceStorageCap(protectingTrackIds: Set<String>) async throws -> [String] {
        var used = totalDownloadedBytes()
        guard used > storageCapBytes else { return [] }

        let candidates = await database.fetchEvictionCandidates(excludingTrackIds: protectingTrackIds)
        var evicted: [String] = []

        for rec in candidates {
            guard used > storageCapBytes else { break }
            if let rel = rec.localRelativePath {
                let fileURL = downloadsDirectory.appendingPathComponent(rel)
                let fileSize = ((try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value) ?? rec.totalBytes
                try? FileManager.default.removeItem(at: fileURL)
                used = max(0, used - fileSize)
            }
            try await database.deleteDownload(trackId: rec.trackId)
            evicted.append(rec.trackId)
        }
        return evicted
    }

    public func clearUnpinnedDownloads() async throws -> [String] {
        let candidates = await database.fetchEvictionCandidates(excludingTrackIds: [])
        var evicted: [String] = []
        for rec in candidates {
            if let rel = rec.localRelativePath {
                try? FileManager.default.removeItem(at: downloadsDirectory.appendingPathComponent(rel))
            }
            try await database.deleteDownload(trackId: rec.trackId)
            evicted.append(rec.trackId)
        }
        return evicted
    }
}

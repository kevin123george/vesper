import Foundation
import AVFoundation
import MediaPlayer

public enum PlaybackMode: String, Sendable {
    case audio
    case video
}

private final class NotificationTokenBox: @unchecked Sendable {
    var token: NSObjectProtocol?
    deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}

/// Coordinates AVFoundation gapless audio playback (`AVQueuePlayer`), position-preserving Audio<->Video switching,
/// macOS Media Keys (`MPRemoteCommandCenter`), Now Playing info (`MPNowPlayingInfoCenter`), and Sleep Timer.
@MainActor
public final class PlaybackEngine: ObservableObject {
    @Published public private(set) var queue: [Track] = []
    @Published public private(set) var currentIndex: Int = 0
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var currentTime: Double = 0
    @Published public private(set) var duration: Double = 0
    @Published public private(set) var mode: PlaybackMode = .audio
    @Published public var isShuffle: Bool = false
    @Published public var repeatMode: RepeatMode = .off
    @Published public var volume: Double = 0.85 {
        didSet {
            audioPlayer.volume = Float(volume)
            videoPlayer.volume = Float(volume)
        }
    }
    @Published public private(set) var sleepPreset: SleepTimerPreset = .off
    @Published public private(set) var sleepRemainingSeconds: Int? = nil
    @Published public private(set) var lastPlaybackError: String? = nil

    public let audioPlayer = AVQueuePlayer()
    public let videoPlayer = AVPlayer()

    private var urlResolver: (@Sendable (Track, PlaybackMode, Double) async throws -> URL)?
    private var httpHeadersResolver: (@Sendable () async -> [String: String])?
    private var onTrackPlayed: (@Sendable (Track) -> Void)?
    private var onStatePersist: (@Sendable (PlaybackSnapshot) -> Void)?

    private var timeObserver: Any?
    private var videoTimeObserver: Any?
    private let itemEndObserverBox = NotificationTokenBox()
    private let itemFailObserverBox = NotificationTokenBox()
    private var itemStatusObservation: NSKeyValueObservation?
    private var sleepTimerTask: Task<Void, Never>?
    private var preloadedNextTrackId: String?
    private var isHeadless: Bool

    public var currentTrack: Track? {
        guard queue.indices.contains(currentIndex) else { return nil }
        return queue[currentIndex]
    }

    public var activePlayer: AVPlayer {
        mode == .video ? videoPlayer : audioPlayer
    }

    public init(headless: Bool = false) {
        self.isHeadless = headless
        audioPlayer.actionAtItemEnd = .advance
        audioPlayer.volume = Float(volume)
        videoPlayer.volume = Float(volume)
        if !headless {
            configureRemoteCommands()
        }
        installObservers()
    }

    public func configure(
        urlResolver: @escaping @Sendable (Track, PlaybackMode, Double) async throws -> URL,
        httpHeadersResolver: (@Sendable () async -> [String: String])? = nil,
        onTrackPlayed: @escaping @Sendable (Track) -> Void,
        onStatePersist: @escaping @Sendable (PlaybackSnapshot) -> Void
    ) {
        self.urlResolver = urlResolver
        self.httpHeadersResolver = httpHeadersResolver
        self.onTrackPlayed = onTrackPlayed
        self.onStatePersist = onStatePersist
    }

    private func makePlayerItem(url: URL) async -> AVPlayerItem {
        if !url.isFileURL, let headers = await httpHeadersResolver?(), !headers.isEmpty {
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
            return AVPlayerItem(asset: asset)
        }
        return AVPlayerItem(url: url)
    }

    private func observeItemStatus(_ item: AVPlayerItem) {
        itemStatusObservation?.invalidate()
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            let msg = observed.error?.localizedDescription ?? "Stream failed to load."
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastPlaybackError = "Playback failed: \(msg)"
                self.isPlaying = false
            }
        }
    }

    // MARK: - Queue & Playback Control

    public func playQueue(_ tracks: [Track], startingAt index: Int = 0, seekTo position: Double = 0, autoPlay: Bool = true) async {
        guard !tracks.isEmpty else { return }
        let safeIndex = max(0, min(index, tracks.count - 1))
        self.queue = tracks
        self.currentIndex = safeIndex
        self.mode = .audio
        videoPlayer.pause()
        videoPlayer.replaceCurrentItem(with: nil)
        await loadCurrentAudio(seekTo: position, autoPlay: autoPlay)
    }

    public func enqueueNext(_ track: Track) {
        if queue.isEmpty {
            queue = [track]
            currentIndex = 0
        } else {
            queue.insert(track, at: min(currentIndex + 1, queue.count))
        }
        Task { await preloadNextTrackForGapless() }
        persistSnapshot()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    public func pause() {
        activePlayer.pause()
        isPlaying = false
        updateNowPlayingInfo()
        persistSnapshot()
    }

    public func resume() {
        if activePlayer.currentItem == nil, currentTrack != nil {
            Task { await loadCurrentAudio(seekTo: currentTime, autoPlay: true) }
            return
        }
        activePlayer.play()
        isPlaying = true
        updateNowPlayingInfo()
        persistSnapshot()
    }

    public func seek(to seconds: Double) async {
        let clamped = max(0, min(seconds, max(duration, seconds)))
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        await activePlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        updateNowPlayingInfo()
        persistSnapshot()
    }

    public func nextTrack() async {
        guard !queue.isEmpty else { return }
        if repeatMode == .one {
            await seek(to: 0)
            resume()
            return
        }
        let nextIdx: Int?
        if isShuffle && queue.count > 1 {
            var cand = Int.random(in: 0..<queue.count)
            if cand == currentIndex { cand = (cand + 1) % queue.count }
            nextIdx = cand
        } else if currentIndex + 1 < queue.count {
            nextIdx = currentIndex + 1
        } else if repeatMode == .all {
            nextIdx = 0
        } else {
            nextIdx = nil
        }

        guard let nextIdx else {
            pause()
            return
        }
        currentIndex = nextIdx
        mode = .audio
        videoPlayer.pause()
        videoPlayer.replaceCurrentItem(with: nil)
        await loadCurrentAudio(seekTo: 0, autoPlay: true)
    }

    public func previousTrack() async {
        guard !queue.isEmpty else { return }
        if currentTime > 3.0 {
            await seek(to: 0)
            return
        }
        let prevIdx: Int
        if currentIndex > 0 {
            prevIdx = currentIndex - 1
        } else if repeatMode == .all {
            prevIdx = queue.count - 1
        } else {
            await seek(to: 0)
            return
        }
        currentIndex = prevIdx
        mode = .audio
        videoPlayer.pause()
        videoPlayer.replaceCurrentItem(with: nil)
        await loadCurrentAudio(seekTo: 0, autoPlay: true)
    }

    // MARK: - Audio <-> Video Position-Preserving Switch

    public func switchMode(to newMode: PlaybackMode, isOnline: Bool) async {
        guard let track = currentTrack else { return }
        guard newMode != mode else { return }

        if newMode == .video {
            guard isOnline, track.hasPairedVideo else {
                lastPlaybackError = isOnline ? "No paired music video for this track." : "Music videos are only available online."
                return
            }
            let preservedSeconds = max(0, CMTimeGetSeconds(audioPlayer.currentTime()))
            let wasPlaying = isPlaying
            audioPlayer.pause()
            do {
                guard let urlResolver else { return }
                let videoURL = try await urlResolver(track, .video, preservedSeconds)
                let item = await makePlayerItem(url: videoURL)
                observeItemStatus(item)
                videoPlayer.replaceCurrentItem(with: item)
                if preservedSeconds > 0.1 {
                    let target = CMTime(seconds: preservedSeconds, preferredTimescale: 600)
                    await videoPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                }
                mode = .video
                currentTime = preservedSeconds
                lastPlaybackError = nil
                if wasPlaying {
                    videoPlayer.play()
                    isPlaying = true
                }
                updateNowPlayingInfo()
            } catch {
                lastPlaybackError = error.localizedDescription
                if wasPlaying { audioPlayer.play() }
            }
        } else {
            let preservedSeconds = max(0, CMTimeGetSeconds(videoPlayer.currentTime()))
            let wasPlaying = isPlaying
            videoPlayer.pause()
            videoPlayer.replaceCurrentItem(with: nil)
            mode = .audio
            await loadCurrentAudio(seekTo: preservedSeconds, autoPlay: wasPlaying)
        }
    }

    // MARK: - Sleep Timer

    public func setSleepTimer(_ preset: SleepTimerPreset) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepPreset = preset

        switch preset {
        case .off:
            sleepRemainingSeconds = nil
        case .endOfTrack:
            sleepRemainingSeconds = nil
        case .fifteen, .thirty, .fortyFive, .sixty:
            let total = preset.rawValue * 60
            sleepRemainingSeconds = total
            sleepTimerTask = Task { [weak self] in
                var remaining = total
                while remaining > 0 && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    remaining -= 1
                    await MainActor.run {
                        self?.sleepRemainingSeconds = remaining
                    }
                }
                if !Task.isCancelled {
                    await MainActor.run {
                        self?.pause()
                        self?.sleepPreset = .off
                        self?.sleepRemainingSeconds = nil
                    }
                }
            }
        }
    }

    // MARK: - Internal AVQueuePlayer Loading & Gapless Preload

    private func loadCurrentAudio(seekTo position: Double, autoPlay: Bool) async {
        guard let track = currentTrack, let urlResolver else { return }
        do {
            let url = try await urlResolver(track, .audio, 0)
            let item = await makePlayerItem(url: url)
            observeItemStatus(item)
            audioPlayer.removeAllItems()
            preloadedNextTrackId = nil
            audioPlayer.insert(item, after: nil)
            duration = max(track.durationSeconds, 0)
            currentTime = position
            lastPlaybackError = nil
            if position > 0.1 {
                let target = CMTime(seconds: position, preferredTimescale: 600)
                await audioPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            if autoPlay {
                audioPlayer.play()
                isPlaying = true
                onTrackPlayed?(track)
            } else {
                audioPlayer.pause()
                isPlaying = false
            }
            await preloadNextTrackForGapless()
            updateNowPlayingInfo()
            persistSnapshot()
        } catch {
            lastPlaybackError = error.localizedDescription
            isPlaying = false
        }
    }

    /// Pre-enqueues the upcoming track on `AVQueuePlayer` so the transition between consecutive tracks is gapless.
    public func preloadNextTrackForGapless() async {
        guard mode == .audio, !isShuffle, repeatMode != .one else { return }
        let nextIdx = currentIndex + 1
        guard queue.indices.contains(nextIdx), let urlResolver else { return }
        let nextTrack = queue[nextIdx]
        guard preloadedNextTrackId != nextTrack.id else { return }
        do {
            let nextURL = try await urlResolver(nextTrack, .audio, 0)
            let nextItem = await makePlayerItem(url: nextURL)
            if audioPlayer.items().count < 2 {
                audioPlayer.insert(nextItem, after: audioPlayer.items().last)
                preloadedNextTrackId = nextTrack.id
            }
        } catch {
            // Next track will retry on demand if offline/unreachable
        }
    }

    private func installObservers() {
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = audioPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.mode == .audio else { return }
                let sec = CMTimeGetSeconds(time)
                if sec.isFinite && sec >= 0 { self.currentTime = sec }
                if let dur = self.audioPlayer.currentItem?.duration, dur.isNumeric {
                    let d = CMTimeGetSeconds(dur)
                    if d > 0 { self.duration = d }
                }
            }
        }
        videoTimeObserver = videoPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.mode == .video else { return }
                let sec = CMTimeGetSeconds(time)
                if sec.isFinite && sec >= 0 { self.currentTime = sec }
                if let dur = self.videoPlayer.currentItem?.duration, dur.isNumeric {
                    let d = CMTimeGetSeconds(dur)
                    if d > 0 { self.duration = d }
                }
            }
        }
        itemEndObserverBox.token = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let finishedItem = note.object as? AVPlayerItem else { return }
            Task { @MainActor [weak self] in
                await self?.handleItemFinished(finishedItem)
            }
        }
        itemFailObserverBox.token = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let err = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor [weak self] in
                self?.lastPlaybackError = "Playback interrupted: \(err ?? "Stream error")"
                self?.isPlaying = false
            }
        }
    }

    private func handleItemFinished(_ finishedItem: AVPlayerItem) async {
        if sleepPreset == .endOfTrack {
            pause()
            sleepPreset = .off
            return
        }
        if mode == .video {
            await nextTrack()
            return
        }
        // AVQueuePlayer has already gaplessly advanced to the preloaded next item if one was queued!
        if repeatMode == .one {
            await loadCurrentAudio(seekTo: 0, autoPlay: true)
            return
        }
        if let preloadedNextTrackId,
           currentIndex + 1 < queue.count,
           queue[currentIndex + 1].id == preloadedNextTrackId,
           !audioPlayer.items().isEmpty {
            currentIndex += 1
            self.preloadedNextTrackId = nil
            currentTime = 0
            if let track = currentTrack {
                duration = track.durationSeconds
                onTrackPlayed?(track)
            }
            await preloadNextTrackForGapless()
            updateNowPlayingInfo()
            persistSnapshot()
        } else {
            await nextTrack()
        }
    }

    private func persistSnapshot() {
        let snap = PlaybackSnapshot(
            queueTrackIds: queue.map(\.id),
            currentIndex: currentIndex,
            positionSeconds: currentTime,
            isShuffle: isShuffle,
            repeatMode: repeatMode,
            volume: volume
        )
        onStatePersist?(snap)
    }

    // MARK: - Media Keys & Now Playing

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in await self?.nextTrack() }
            return .success
        }
        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in await self?.previousTrack() }
            return .success
        }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in await self?.seek(to: posEvent.positionTime) }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard !isHeadless, let track = currentTrack else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistName,
            MPMediaItemPropertyAlbumTitle: track.albumTitle,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        info[MPNowPlayingInfoPropertyMediaType] = mode == .video
            ? MPNowPlayingInfoMediaType.video.rawValue
            : MPNowPlayingInfoMediaType.audio.rawValue
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

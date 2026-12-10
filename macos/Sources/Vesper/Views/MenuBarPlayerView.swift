import SwiftUI
import VesperCore

public struct MenuBarPlayerView: View {
    @Bindable var store: VesperStore
    @ObservedObject var playback: PlaybackEngine
    let openMainWindow: () -> Void

    public init(store: VesperStore, openMainWindow: @escaping () -> Void) {
        self.store = store
        self.playback = store.playback
        self.openMainWindow = openMainWindow
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ArtworkTile(seed: playback.currentTrack?.albumTitle ?? AppBrand.appName, size: 46, cornerRadius: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playback.currentTrack?.title ?? "Nothing playing")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(playback.currentTrack?.artistName ?? AppBrand.appName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if !store.isOnline {
                    Image(systemName: "wifi.slash")
                        .font(.caption)
                        .foregroundStyle(VesperTheme.danger)
                }
            }

            if playback.currentTrack != nil {
                ProgressView(value: playback.currentTime, total: max(playback.duration, 1))
                    .tint(VesperTheme.accent)
            }

            HStack(spacing: 16) {
                Spacer()
                Button { Task { await playback.previousTrack() } } label: {
                    Image(systemName: "backward.fill")
                }.buttonStyle(.plain)

                Button { playback.togglePlayPause() } label: {
                    Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.title)
                        .foregroundStyle(VesperTheme.accent)
                }.buttonStyle(.plain)

                Button { Task { await playback.nextTrack() } } label: {
                    Image(systemName: "forward.fill")
                }.buttonStyle(.plain)
                Spacer()
            }

            Divider()

            HStack {
                Button("Open \(AppBrand.appName)") {
                    openMainWindow()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 280)
    }
}

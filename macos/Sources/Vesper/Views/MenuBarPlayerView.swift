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
                ArtworkTile(seed: playback.currentTrack?.albumTitle ?? AppBrand.appName, size: 48, cornerRadius: 10, showVinylGlint: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(playback.currentTrack?.title ?? "Nothing playing")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(VesperTheme.textPrimary)
                        .lineLimit(1)
                    Text(playback.currentTrack?.artistName ?? AppBrand.appName)
                        .font(.caption)
                        .foregroundStyle(VesperTheme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Circle()
                    .fill(store.isOnline ? VesperTheme.success : VesperTheme.danger)
                    .frame(width: 7, height: 7)
            }

            if playback.currentTrack != nil {
                VStack(spacing: 4) {
                    ProgressView(value: playback.currentTime, total: max(playback.duration, 1))
                        .tint(VesperTheme.accent)
                    HStack {
                        Text(formatDuration(playback.currentTime)).font(.caption2.monospacedDigit()).foregroundStyle(VesperTheme.textMuted)
                        Spacer()
                        Text(formatDuration(playback.duration)).font(.caption2.monospacedDigit()).foregroundStyle(VesperTheme.textMuted)
                    }
                }
            }

            HStack(spacing: 20) {
                Spacer()
                Button { Task { await playback.previousTrack() } } label: {
                    Image(systemName: "backward.fill").foregroundStyle(VesperTheme.textPrimary)
                }.buttonStyle(.plain)

                Button { playback.togglePlayPause() } label: {
                    Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(VesperTheme.accent)
                }.buttonStyle(.plain)

                Button { Task { await playback.nextTrack() } } label: {
                    Image(systemName: "forward.fill").foregroundStyle(VesperTheme.textPrimary)
                }.buttonStyle(.plain)
                Spacer()
            }

            Divider().overlay(VesperTheme.border)

            HStack {
                Button("Open \(AppBrand.appName)") {
                    openMainWindow()
                }
                .buttonStyle(.borderedProminent)
                .tint(VesperTheme.accent)
                .controlSize(.small)
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(VesperTheme.textSecondary)
            }
        }
        .padding(14)
        .frame(width: 292)
        .background(VesperTheme.bgDeep)
        .preferredColorScheme(.dark)
    }
}

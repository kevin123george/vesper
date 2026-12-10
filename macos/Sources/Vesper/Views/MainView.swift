import SwiftUI
import AVKit
import VesperCore

struct NativeVideoView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}

public struct MainView: View {
    @Bindable var store: VesperStore
    @ObservedObject var playback: PlaybackEngine

    public init(store: VesperStore) {
        self.store = store
        self.playback = store.playback
    }

    public var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                sidebar
            } detail: {
                ZStack {
                    VesperTheme.bgDeep.ignoresSafeArea()
                    HStack(spacing: 0) {
                        mainContent
                        if store.showLyricsPanel {
                            Divider().overlay(VesperTheme.border)
                            lyricsDrawer
                                .frame(width: 280)
                        }
                        if store.showQueuePanel {
                            Divider().overlay(VesperTheme.border)
                            queueDrawer
                                .frame(width: 280)
                        }
                    }
                    if playback.mode == .video, let track = playback.currentTrack {
                        videoOverlay(track: track)
                    }
                }
            }
            Divider().overlay(VesperTheme.border)
            transportBar
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(VesperTheme.textPrimary)
        .onChange(of: store.searchQuery) { _, _ in
            Task { await store.reloadFromSQLite() }
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $store.selectedSection) {
            Section("Library") {
                Label("Home", systemImage: "house")
                    .tag(NavSection.home)
                Label("Songs", systemImage: "music.note")
                    .tag(NavSection.songs)
                Label("Albums", systemImage: "square.stack")
                    .tag(NavSection.albums)
                Label("Artists", systemImage: "person.2")
                    .tag(NavSection.artists)
                Label("Downloads", systemImage: "arrow.down.circle")
                    .tag(NavSection.downloads)
            }

            Section("Playlists") {
                Label("All Playlists", systemImage: "music.note.list")
                    .tag(NavSection.playlists)
                ForEach(store.playlists) { pl in
                    HStack {
                        Label(pl.name, systemImage: pl.keepDownloaded ? "pin.fill" : "list.bullet")
                        Spacer()
                        Text("\(pl.trackIds.count)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(VesperTheme.textSecondary)
                    }
                    .tag(NavSection.playlist(pl.id))
                }
            }

            Section("System") {
                Label("Settings", systemImage: "gearshape")
                    .tag(NavSection.settings)
            }
        }
        .listStyle(.sidebar)
        .tint(VesperTheme.accent)
        .symbolRenderingMode(.hierarchical)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.isOnline ? VesperTheme.success : VesperTheme.danger)
                        .frame(width: 8, height: 8)
                    Text(store.isOnline ? (store.session?.isMock == true ? "Mock Server" : "Online") : "Offline Mode")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(VesperTheme.textPrimary)
                    Spacer()
                    if store.pendingOutboxCount > 0 {
                        Text("\(store.pendingOutboxCount) queued")
                            .font(.caption2.monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(VesperTheme.accent.opacity(0.2))
                            .foregroundStyle(VesperTheme.accent)
                            .clipShape(Capsule())
                    }
                }
                Text("\(formatBytes(store.usedDownloadBytes)) / \(store.storageCapMB >= 1024 ? String(format: "%.1f GB", Double(store.storageCapMB)/1024.0) : "\(store.storageCapMB) MB")")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(VesperTheme.textSecondary)
            }
            .padding(12)
            .background(VesperTheme.bgSurface.opacity(0.85))
        }
        .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContent: some View {
        VStack(spacing: 0) {
            topBar
            Divider().overlay(VesperTheme.border)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let err = playback.lastPlaybackError {
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(VesperTheme.accent)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(VesperTheme.textPrimary)
                            Spacer()
                        }
                        .padding(10)
                        .background(VesperTheme.bgElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    switch store.selectedSection {
                    case .home:
                        homeView
                    case .songs:
                        songsSection(title: store.searchQuery.isEmpty ? "All Songs" : "Search Results", list: store.tracks)
                    case .albums:
                        albumsGrid
                    case .artists:
                        artistsView
                    case .playlists:
                        playlistsOverview
                    case .playlist(let id):
                        playlistDetail(id: id)
                    case .downloads:
                        downloadsView
                    case .settings:
                        settingsView
                    }
                }
                .padding(24)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(VesperTheme.textSecondary)
                TextField("Search songs, artists, albums (works offline)…", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                if !store.searchQuery.isEmpty {
                    Button {
                        store.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(VesperTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(VesperTheme.bgSurface)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(VesperTheme.border, lineWidth: 1))
            .frame(maxWidth: 380)

            Spacer()

            Toggle(isOn: Binding(
                get: { !store.isOnline },
                set: { offline in Task { await store.setOfflineMode(offline) } }
            )) {
                Label("Offline", systemImage: store.isOnline ? "wifi" : "wifi.slash")
                    .font(.caption.weight(.medium))
            }
            .toggleStyle(.button)
            .tint(store.isOnline ? .secondary : VesperTheme.danger)

            Button {
                Task { await store.syncNow() }
            } label: {
                if store.isSyncing {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.medium))
                }
            }
            .buttonStyle(.bordered)
            .disabled(!store.isOnline || store.isSyncing)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(VesperTheme.bgDeep)
    }

    private var homeView: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(AppBrand.appName)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(VesperTheme.textPrimary)
                Text("\(store.tracks.count) tracks · \(store.albums.count) albums · \(store.downloads.values.filter { $0.status == .completed }.count) downloaded")
                    .font(.subheadline)
                    .foregroundStyle(VesperTheme.textSecondary)
            }

            if !store.albums.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Albums")
                        .font(.headline)
                        .foregroundStyle(VesperTheme.textPrimary)
                    albumsGridContent
                }
            }

            songsSection(title: "Tracks", list: store.tracks)
        }
    }

    private var albumsGrid: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Albums")
                .font(.title2.bold())
                .foregroundStyle(VesperTheme.textPrimary)
            albumsGridContent
        }
    }

    private var albumsGridContent: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 220), spacing: 16)], spacing: 16) {
            ForEach(store.albums) { album in
                let albumTracks = store.tracks.filter { $0.albumId == album.id }
                VStack(alignment: .leading, spacing: 10) {
                    ArtworkTile(seed: album.title, size: 156, cornerRadius: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(VesperTheme.textPrimary)
                            .lineLimit(1)
                        Text(album.artistName)
                            .font(.caption)
                            .foregroundStyle(VesperTheme.textSecondary)
                            .lineLimit(1)
                    }
                    HStack(spacing: 8) {
                        Button {
                            if let first = albumTracks.first {
                                Task { await store.playTrack(first, in: albumTracks) }
                            }
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(VesperTheme.accent)
                        .controlSize(.small)

                        Button {
                            Task { await store.downloadAlbum(album) }
                        } label: {
                            Image(systemName: "arrow.down.circle")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!store.isOnline)
                        .help("Download album")

                        Button {
                            Task { await store.toggleAlbumPin(album) }
                        } label: {
                            Image(systemName: album.isPinned ? "pin.fill" : "pin")
                                .foregroundStyle(album.isPinned ? VesperTheme.accent : VesperTheme.textSecondary)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Pin album (never evict)")
                    }
                }
                .padding(12)
                .background(VesperTheme.bgSurface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(VesperTheme.border, lineWidth: 1))
            }
        }
    }

    private var artistsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Artists")
                .font(.title2.bold())
            ForEach(store.artists) { artist in
                let artistTracks = store.tracks.filter { $0.artistId == artist.id || $0.artistName == artist.name }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        ArtworkTile(seed: artist.name, size: 42, cornerRadius: 21)
                        VStack(alignment: .leading) {
                            Text(artist.name).font(.headline)
                            Text("\(artistTracks.count) tracks").font(.caption).foregroundStyle(VesperTheme.textSecondary)
                        }
                        Spacer()
                        Button("Play All") {
                            if let first = artistTracks.first {
                                Task { await store.playTrack(first, in: artistTracks) }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    ForEach(artistTracks) { track in
                        trackRow(track, in: artistTracks)
                    }
                }
                .padding(14)
                .background(VesperTheme.bgSurface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var playlistsOverview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Playlists")
                .font(.title2.bold())
            HStack {
                TextField("New playlist name…", text: $store.newPlaylistName)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
                Button("Create") {
                    Task { await store.createPlaylist(name: store.newPlaylistName) }
                }
                .buttonStyle(.borderedProminent)
                .tint(VesperTheme.accent)
                .disabled(store.newPlaylistName.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            ForEach(store.playlists) { pl in
                HStack {
                    ArtworkTile(seed: pl.name, size: 44, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pl.name).font(.headline)
                        Text("\(pl.trackIds.count) tracks · \(pl.keepDownloaded ? "Pinned offline" : "Stream on demand")")
                            .font(.caption)
                            .foregroundStyle(VesperTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("Keep Downloaded", isOn: Binding(
                        get: { pl.keepDownloaded },
                        set: { _ in Task { await store.togglePlaylistKeepDownloaded(pl) } }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    Button("Open") {
                        store.selectedSection = .playlist(pl.id)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(12)
                .background(VesperTheme.bgSurface)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    @ViewBuilder
    private func playlistDetail(id: String) -> some View {
        if let pl = store.playlists.first(where: { $0.id == id }) {
            let byId = Dictionary(uniqueKeysWithValues: store.tracks.map { ($0.id, $0) })
            let plTracks = pl.trackIds.compactMap { byId[$0] }
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pl.name).font(.title2.bold())
                        Text("\(plTracks.count) tracks").font(.caption).foregroundStyle(VesperTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("Keep Downloaded (Pinned)", isOn: Binding(
                        get: { pl.keepDownloaded },
                        set: { _ in Task { await store.togglePlaylistKeepDownloaded(pl) } }
                    ))
                    .toggleStyle(.switch)
                    Button {
                        if let first = plTracks.first {
                            Task { await store.playTrack(first, in: plTracks) }
                        }
                    } label: {
                        Label("Play Playlist", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(VesperTheme.accent)
                    .disabled(plTracks.isEmpty)
                }
                songsSection(title: "Tracks", list: plTracks)
            }
        } else {
            Text("Playlist not found").foregroundStyle(VesperTheme.textSecondary)
        }
    }

    private var downloadsView: some View {
        let downloadedTracks = store.tracks.filter { store.isDownloaded($0) }
        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Offline Downloads")
                        .font(.title2.bold())
                    Text("\(downloadedTracks.count) tracks stored locally · \(formatBytes(store.usedDownloadBytes)) used")
                        .font(.subheadline)
                        .foregroundStyle(VesperTheme.textSecondary)
                }
                Spacer()
                Button("Clear Unpinned Cache") {
                    Task { await store.clearUnpinnedDownloads() }
                }
                .buttonStyle(.bordered)
            }

            let capBytes = Double(store.storageCapMB) * 1024 * 1024
            let ratio = capBytes > 0 ? min(1.0, Double(store.usedDownloadBytes) / capBytes) : 0
            VStack(alignment: .leading, spacing: 6) {
                ProgressView(value: ratio)
                    .tint(ratio > 0.85 ? VesperTheme.danger : VesperTheme.accent)
                HStack {
                    Text("Storage Cap: \(store.storageCapMB >= 1024 ? String(format: "%.1f GB", Double(store.storageCapMB)/1024.0) : "\(store.storageCapMB) MB")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(VesperTheme.textSecondary)
                    Spacer()
                    Text("LRU eviction never removes favourites, pinned tracks/albums, or keep-downloaded playlists.")
                        .font(.caption2)
                        .foregroundStyle(VesperTheme.textSecondary)
                }
            }
            .padding(14)
            .background(VesperTheme.bgSurface)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            songsSection(title: "Downloaded Audio", list: downloadedTracks)
        }
    }

    private var settingsView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Settings")
                .font(.title2.bold())

            GroupBox("Server & Account") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Server URL").foregroundStyle(VesperTheme.textSecondary)
                        Spacer()
                        Text(store.session?.serverURL ?? "Not connected").font(.body.monospaced())
                    }
                    HStack {
                        Text("Signed in as").foregroundStyle(VesperTheme.textSecondary)
                        Spacer()
                        Text(store.session?.username ?? "—").fontWeight(.medium)
                    }
                    HStack {
                        Text("Pending Offline Outbox").foregroundStyle(VesperTheme.textSecondary)
                        Spacer()
                        Text("\(store.pendingOutboxCount) operations").monospacedDigit()
                    }
                    HStack {
                        Spacer()
                        Button("Sign Out", role: .destructive) {
                            store.signOut()
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(8)
            }

            GroupBox("Offline Storage Cap") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ForEach([200, 1024, 5120, 10240, 25600], id: \.self) { mb in
                            Button(mb >= 1024 ? "\(mb / 1024) GB" : "\(mb) MB") {
                                Task { await store.updateStorageCap(mb: mb) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(store.storageCapMB == mb ? VesperTheme.accent : VesperTheme.bgElevated)
                        }
                    }
                    Text("When downloads exceed the cap, least-recently-played unpinned audio is evicted automatically. Pinned items (favourites, pinned albums/tracks, keep-downloaded playlists) are always kept.")
                        .font(.caption)
                        .foregroundStyle(VesperTheme.textSecondary)
                }
                .padding(8)
            }
        }
    }

    private func songsSection(title: String, list: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(VesperTheme.textPrimary)
            if list.isEmpty {
                Text("No tracks match.")
                    .font(.subheadline)
                    .foregroundStyle(VesperTheme.textSecondary)
                    .padding(.vertical, 16)
            } else {
                VStack(spacing: 4) {
                    ForEach(list) { track in
                        trackRow(track, in: list)
                    }
                }
            }
        }
    }

    private func trackRow(_ track: Track, in list: [Track]) -> some View {
        let isCurrent = playback.currentTrack?.id == track.id
        let dl = store.downloads[track.id]
        let isDownloaded = dl?.status == .completed
        return HStack(spacing: 12) {
            Button {
                Task { await store.playTrack(track, in: list) }
            } label: {
                ZStack {
                    ArtworkTile(seed: track.albumTitle, size: 38, cornerRadius: 6)
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(.black.opacity(0.45))
                            .frame(width: 38, height: 38)
                        Image(systemName: playback.isPlaying ? "speaker.wave.2.fill" : "play.fill")
                            .font(.caption.bold())
                            .foregroundStyle(VesperTheme.accent)
                    }
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                        .foregroundStyle(isCurrent ? VesperTheme.accent : VesperTheme.textPrimary)
                        .lineLimit(1)
                    if track.hasPairedVideo {
                        Text("MV")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(VesperTheme.accentSecondary.opacity(0.2))
                            .foregroundStyle(VesperTheme.accentSecondary)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    if isDownloaded {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(VesperTheme.success)
                    }
                }
                Text("\(track.artistName) · \(track.albumTitle)")
                    .font(.caption)
                    .foregroundStyle(VesperTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer()

            if let dl, dl.status == .downloading {
                ProgressView(value: dl.progress)
                    .frame(width: 56)
            }

            Button {
                Task { await store.toggleFavorite(track) }
            } label: {
                Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                    .foregroundStyle(track.isFavorite ? VesperTheme.danger : VesperTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .help("Favourite (pinned from eviction)")

            Button {
                Task {
                    if isDownloaded {
                        await store.removeDownload(track)
                    } else {
                        await store.downloadTrack(track)
                    }
                }
            } label: {
                Image(systemName: isDownloaded ? "trash" : "arrow.down.circle")
                    .foregroundStyle(isDownloaded ? VesperTheme.textSecondary : VesperTheme.textPrimary)
            }
            .buttonStyle(.plain)
            .disabled(!isDownloaded && !store.isOnline)
            .help(isDownloaded ? "Remove local copy" : "Download for offline")

            Menu {
                Button("Play Next") {
                    playback.enqueueNext(track)
                }
                Button(track.isPinned ? "Unpin Track" : "Pin Track (Never Evict)") {
                    Task { await store.togglePin(track) }
                }
                Divider()
                ForEach(store.playlists) { pl in
                    Button("Add to \(pl.name)") {
                        Task { await store.addTrack(track, to: pl) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(VesperTheme.textSecondary)
            }
            .menuStyle(.borderlessButton)
            .frame(width: 24)

            Text(formatDuration(track.durationSeconds))
                .font(.caption.monospacedDigit())
                .foregroundStyle(VesperTheme.textSecondary)
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isCurrent ? VesperTheme.bgElevated : VesperTheme.bgSurface.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Video Overlay

    private func videoOverlay(track: Track) -> some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.headline)
                    Text("\(track.artistName) · Music Video (Online HLS)")
                        .font(.caption)
                        .foregroundStyle(VesperTheme.textSecondary)
                }
                Spacer()
                Button {
                    Task { await store.switchAudioVideo(to: .audio) }
                } label: {
                    Label("Back to Audio", systemImage: "headphones")
                }
                .buttonStyle(.borderedProminent)
                .tint(VesperTheme.accent)
            }
            .padding(16)
            .background(VesperTheme.bgSurface)

            NativeVideoView(player: playback.videoPlayer)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black)
        }
        .background(.black)
        .transition(.opacity)
    }

    // MARK: - Lyrics & Queue Drawers

    private var lyricsDrawer: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Lyrics").font(.headline)
                Spacer()
                Button { store.showLyricsPanel = false } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(.plain)
            }
            if store.currentLyrics.isEmpty {
                Text("No lyrics available for this track.")
                    .font(.caption)
                    .foregroundStyle(VesperTheme.textSecondary)
                    .padding(.top, 20)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(store.currentLyrics) { line in
                            let active = isActiveLyric(line)
                            Text(line.text)
                                .font(active ? .body.weight(.semibold) : .subheadline)
                                .foregroundStyle(active ? VesperTheme.accent : VesperTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(VesperTheme.bgSurface)
    }

    private func isActiveLyric(_ line: LyricLine) -> Bool {
        guard let start = line.startSeconds else { return false }
        let idx = store.currentLyrics.firstIndex(where: { $0.id == line.id }) ?? 0
        let nextStart: Double = (idx + 1 < store.currentLyrics.count)
            ? (store.currentLyrics[idx + 1].startSeconds ?? .infinity)
            : .infinity
        return playback.currentTime >= start && playback.currentTime < nextStart
    }

    private var queueDrawer: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Up Next (\(playback.queue.count))").font(.headline)
                Spacer()
                Button { store.showQueuePanel = false } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(.plain)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(playback.queue.enumerated()), id: \.offset) { idx, track in
                        HStack(spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(idx == playback.currentIndex ? VesperTheme.accent : VesperTheme.textSecondary)
                                .frame(width: 20, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.title)
                                    .font(.caption.weight(idx == playback.currentIndex ? .semibold : .regular))
                                    .foregroundStyle(idx == playback.currentIndex ? VesperTheme.accent : VesperTheme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artistName)
                                    .font(.caption2)
                                    .foregroundStyle(VesperTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(6)
                        .background(idx == playback.currentIndex ? VesperTheme.bgElevated : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .onTapGesture {
                            Task { await playback.playQueue(playback.queue, startingAt: idx, seekTo: 0, autoPlay: true) }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(VesperTheme.bgSurface)
    }

    // MARK: - Bottom Transport Bar

    private var transportBar: some View {
        HStack(spacing: 16) {
            // Track summary
            HStack(spacing: 10) {
                if let track = playback.currentTrack {
                    ArtworkTile(seed: track.albumTitle, size: 44, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(track.artistName)
                            .font(.caption)
                            .foregroundStyle(VesperTheme.textSecondary)
                            .lineLimit(1)
                    }
                } else {
                    ArtworkTile(seed: AppBrand.appName, size: 44, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ready to play").font(.subheadline.weight(.medium))
                        Text(AppBrand.appName).font(.caption).foregroundStyle(VesperTheme.textSecondary)
                    }
                }
            }
            .frame(width: 240, alignment: .leading)

            // Center controls + scrub bar
            VStack(spacing: 4) {
                HStack(spacing: 18) {
                    Button { playback.isShuffle.toggle() } label: {
                        Image(systemName: "shuffle")
                            .foregroundStyle(playback.isShuffle ? VesperTheme.accent : VesperTheme.textSecondary)
                    }.buttonStyle(.plain)

                    Button { Task { await playback.previousTrack() } } label: {
                        Image(systemName: "backward.fill")
                    }.buttonStyle(.plain)

                    Button { playback.togglePlayPause() } label: {
                        Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(VesperTheme.accent)
                    }.buttonStyle(.plain)

                    Button { Task { await playback.nextTrack() } } label: {
                        Image(systemName: "forward.fill")
                    }.buttonStyle(.plain)

                    Button {
                        switch playback.repeatMode {
                        case .off: playback.repeatMode = .all
                        case .all: playback.repeatMode = .one
                        case .one: playback.repeatMode = .off
                        }
                    } label: {
                        Image(systemName: playback.repeatMode == .one ? "repeat.1" : "repeat")
                            .foregroundStyle(playback.repeatMode == .off ? VesperTheme.textSecondary : VesperTheme.accent)
                    }.buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    Text(formatDuration(playback.currentTime))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(VesperTheme.textSecondary)
                        .frame(width: 36, alignment: .trailing)
                    Slider(
                        value: Binding(
                            get: { playback.currentTime },
                            set: { newVal in Task { await playback.seek(to: newVal) } }
                        ),
                        in: 0...max(playback.duration, 1)
                    )
                    .tint(VesperTheme.accent)
                    Text(formatDuration(playback.duration))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(VesperTheme.textSecondary)
                        .frame(width: 36, alignment: .leading)
                }
            }
            .frame(maxWidth: 460)

            Spacer()

            // Right utility controls: Audio/Video switch, Sleep Timer, Lyrics, Queue, Volume
            HStack(spacing: 10) {
                let canVideo = store.isOnline && (playback.currentTrack?.hasPairedVideo ?? false)
                Button {
                    Task {
                        await store.switchAudioVideo(to: playback.mode == .audio ? .video : .audio)
                    }
                } label: {
                    Label(playback.mode == .video ? "Audio" : "Video", systemImage: playback.mode == .video ? "headphones" : "play.tv")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(playback.mode == .video ? VesperTheme.accentSecondary : VesperTheme.bgElevated)
                .disabled(!canVideo && playback.mode == .audio)
                .help(canVideo ? "Switch between audio and music video at same position" : "Video available online for tracks with a paired music video")

                Menu {
                    ForEach(SleepTimerPreset.allCases) { preset in
                        Button {
                            playback.setSleepTimer(preset)
                        } label: {
                            HStack {
                                Text(preset.label)
                                if playback.sleepPreset == preset { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "moon.zzz")
                        if let rem = playback.sleepRemainingSeconds {
                            Text(formatDuration(Double(rem))).font(.caption2.monospacedDigit())
                        }
                    }
                    .foregroundStyle(playback.sleepPreset == .off ? VesperTheme.textSecondary : VesperTheme.accent)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sleep timer")

                Button {
                    store.showLyricsPanel.toggle()
                    if store.showLyricsPanel, let track = playback.currentTrack {
                        Task { await store.loadLyrics(for: track) }
                    }
                } label: {
                    Image(systemName: "quote.bubble")
                        .foregroundStyle(store.showLyricsPanel ? VesperTheme.accent : VesperTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Lyrics")

                Button {
                    store.showQueuePanel.toggle()
                } label: {
                    Image(systemName: "list.bullet")
                        .foregroundStyle(store.showQueuePanel ? VesperTheme.accent : VesperTheme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("Queue")

                HStack(spacing: 4) {
                    Image(systemName: "speaker.fill").font(.caption2).foregroundStyle(VesperTheme.textSecondary)
                    Slider(value: $playback.volume, in: 0...1)
                        .frame(width: 72)
                        .tint(VesperTheme.accent)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(VesperTheme.bgSurface)
    }
}

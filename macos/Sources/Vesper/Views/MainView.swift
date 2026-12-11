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

    public init(store: VesperStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            BackdropContainerView(store: store, playback: store.playback)

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    customSidebar
                        .frame(width: 232)

                    Rectangle()
                        .fill(VesperTheme.border)
                        .frame(width: 1)

                    ZStack {
                        HStack(spacing: 0) {
                            mainContent
                            if store.showLyricsPanel {
                                Rectangle().fill(VesperTheme.border).frame(width: 1)
                                LyricsDrawerView(store: store, playback: store.playback).frame(width: 292)
                            }
                            if store.showQueuePanel {
                                Rectangle().fill(VesperTheme.border).frame(width: 1)
                                QueueDrawerView(store: store, playback: store.playback).frame(width: 292)
                            }
                        }

                        VideoOverlayContainerView(store: store, playback: store.playback)
                    }
                }

                // Floating Liquid Glass Transport Dock (isolated observer for 0.25s time ticks)
                TransportDockView(store: store, playback: store.playback)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .padding(.top, 6)
            }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(VesperTheme.textPrimary)
        .onChange(of: store.searchQuery) { _, _ in
            Task { await store.reloadFromSQLite() }
        }
    }

    // MARK: - Custom High-Contrast Studio Sidebar

    private var customSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand Header with Atelier Astra ("Aa") signature
            HStack(spacing: 10) {
                AtelierAstraMark(size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(AppBrand.appName)
                        .font(.system(size: 17, weight: .semibold, design: .serif))
                        .foregroundStyle(VesperTheme.textPrimary)
                    Text("BY ATELIER ASTRA")
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(2.0)
                        .foregroundStyle(VesperTheme.textMuted)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 26)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    sidebarGroup("LIBRARY") {
                        sidebarButton("Home", icon: "house.fill", section: .home)
                        sidebarButton("Now Playing", icon: "record.circle.fill", section: .stage)
                        sidebarButton("Songs", icon: "music.note", section: .songs, badge: "\(store.tracks.count)")
                        sidebarButton("Albums", icon: "square.stack.fill", section: .albums, badge: "\(store.albums.count)")
                        sidebarButton("Artists", icon: "person.2.fill", section: .artists)
                        sidebarButton(
                            "Downloads",
                            icon: "arrow.down.circle.fill",
                            section: .downloads,
                            badge: "\(store.completedDownloadCount)"
                        )
                    }

                    sidebarGroup("PLAYLISTS") {
                        sidebarButton("All Playlists", icon: "music.note.list", section: .playlists)
                        ForEach(store.playlists) { pl in
                            sidebarButton(
                                pl.name,
                                icon: pl.keepDownloaded ? "pin.fill" : "list.bullet",
                                section: .playlist(pl.id),
                                badge: "\(pl.trackIds.count)"
                            )
                        }
                    }

                    sidebarGroup("SYSTEM") {
                        sidebarButton("Settings", icon: "gearshape.fill", section: .settings)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            }

            // Live Connection + Storage Footer
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(store.isOnline ? VesperTheme.success : VesperTheme.danger)
                        .frame(width: 8, height: 8)
                        .shadow(color: (store.isOnline ? VesperTheme.success : VesperTheme.danger).opacity(0.6), radius: 4)
                    Text(store.isOnline ? (store.session?.isMock == true ? "Mock Server" : "Connected") : "Offline Mode")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(VesperTheme.textPrimary)
                    Spacer()
                    if store.pendingOutboxCount > 0 {
                        Text("\(store.pendingOutboxCount) queued")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(VesperTheme.accentSoft)
                            .foregroundStyle(VesperTheme.accent)
                            .clipShape(Capsule())
                    }
                }

                let capBytes = Double(store.storageCapMB) * 1024 * 1024
                let ratio = capBytes > 0 ? min(1.0, Double(store.usedDownloadBytes) / capBytes) : 0
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [VesperTheme.accent, VesperTheme.accentSecondary], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(4, geo.size.width * ratio))
                    }
                }
                .frame(height: 4)

                HStack {
                    Text(formatBytes(store.usedDownloadBytes))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(VesperTheme.textSecondary)
                    Spacer()
                    Text(store.storageCapMB >= 1024 ? String(format: "%.1f GB cap", Double(store.storageCapMB) / 1024.0) : "\(store.storageCapMB) MB cap")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(VesperTheme.textMuted)
                }
            }
            .padding(12)
            .vesperGlass(cornerRadius: 12)
            .padding(10)
        }
        .background(Color.black.opacity(0.28))
    }

    private func sidebarGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(VesperTheme.textMuted)
                .padding(.horizontal, 10)
                .padding(.bottom, 3)
            content()
        }
    }

    private func sidebarButton(_ title: String, icon: String, section: NavSection, badge: String? = nil) -> some View {
        let active = store.selectedSection == section
        return Button {
            store.selectedSection = section
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? VesperTheme.accent : VesperTheme.textSecondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? VesperTheme.textPrimary : VesperTheme.textSecondary)
                    .lineLimit(1)
                Spacer()
                if let badge {
                    Text(badge)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(active ? VesperTheme.accent : VesperTheme.textMuted)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? VesperTheme.accent.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(active ? VesperTheme.accent.opacity(0.32) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Main Content

    private var mainContent: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(VesperTheme.border).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    PlaybackErrorBannerView(playback: store.playback)

                    switch store.selectedSection {
                    case .home:
                        homeView
                    case .stage:
                        StageHorologyView(store: store, playback: store.playback)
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
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(VesperTheme.textSecondary)
                TextField("Search songs, artists, albums (works offline)…", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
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
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .vesperGlass(cornerRadius: 10)
            .frame(maxWidth: 400)

            Spacer()

            Button {
                Task { await store.setOfflineMode(store.isOnline) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: store.isOnline ? "wifi" : "wifi.slash")
                    Text(store.isOnline ? "Online" : "Offline")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(store.isOnline ? VesperTheme.success.opacity(0.14) : VesperTheme.danger.opacity(0.20))
                .foregroundStyle(store.isOnline ? VesperTheme.success : VesperTheme.danger)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke((store.isOnline ? VesperTheme.success : VesperTheme.danger).opacity(0.35), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            Button {
                Task { await store.syncNow() }
            } label: {
                HStack(spacing: 5) {
                    if store.isSyncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text("Sync")
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .vesperGlass(cornerRadius: 14)
            }
            .buttonStyle(.plain)
            .opacity(store.isOnline ? 1 : 0.45)
            .disabled(!store.isOnline || store.isSyncing)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
    }

    // MARK: - Home with Hero Spotlight

    private var homeView: some View {
        let previewAlbums = Array(store.albums.prefix(12))
        let previewTracks = Array(store.tracks.prefix(24))

        return VStack(alignment: .leading, spacing: 26) {
            HeroSpotlightCardView(store: store, playback: store.playback)

            if !previewAlbums.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Albums")
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                        Spacer()
                        if store.albums.count > previewAlbums.count {
                            Button("See All \(store.albums.count) →") {
                                store.selectedSection = .albums
                            }
                            .buttonStyle(.plain)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(VesperTheme.accent)
                        } else {
                            Text("\(store.albums.count) collections")
                                .font(.caption)
                                .foregroundStyle(VesperTheme.textMuted)
                        }
                    }
                    albumsGridView(albums: previewAlbums)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(store.searchQuery.isEmpty ? "Tracks" : "Search Results")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Spacer()
                    if store.tracks.count > previewTracks.count {
                        Button("See All \(store.tracks.count) Songs →") {
                            store.selectedSection = .songs
                        }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(VesperTheme.accent)
                    } else {
                        Text("\(store.tracks.count) items")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(VesperTheme.textMuted)
                    }
                }
                if previewTracks.isEmpty {
                    Text("No tracks match.")
                        .font(.subheadline)
                        .foregroundStyle(VesperTheme.textSecondary)
                        .padding(.vertical, 16)
                } else {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(previewTracks.enumerated()), id: \.element.id) { idx, track in
                            TrackRowView(store: store, track: track, index: idx + 1, list: store.tracks)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Albums Grid

    private var albumsGrid: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Albums")
                .font(.system(size: 24, weight: .bold, design: .rounded))
            albumsGridView(albums: store.albums)
        }
    }

    private func albumsGridView(albums: [Album]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 178, maximum: 215), spacing: 16)], spacing: 16) {
            ForEach(albums) { album in
                let albumTracks = store.tracksByAlbumId[album.id] ?? []
                VStack(alignment: .leading, spacing: 10) {
                    ZStack(alignment: .bottomTrailing) {
                        ArtworkTile(seed: album.title, size: 162, cornerRadius: 12, showVinylGlint: true)
                        Button {
                            if let first = albumTracks.first {
                                Task { await store.playTrack(first, in: albumTracks) }
                            }
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 34, height: 34)
                                .background(VesperTheme.accent)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(10)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let first = albumTracks.first {
                            Task { await store.playTrack(first, in: albumTracks) }
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(album.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(VesperTheme.textPrimary)
                            .lineLimit(1)
                        Text(album.year != nil ? "\(album.artistName) · \(album.year!)" : album.artistName)
                            .font(.caption)
                            .foregroundStyle(VesperTheme.textSecondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 8) {
                        Text("\(albumTracks.count) tracks")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(VesperTheme.textMuted)
                        Spacer()
                        Button {
                            Task { await store.downloadAlbum(album) }
                        } label: {
                            Image(systemName: "arrow.down.circle")
                                .foregroundStyle(store.isOnline ? VesperTheme.textSecondary : VesperTheme.textMuted)
                        }
                        .buttonStyle(.plain)
                        .disabled(!store.isOnline)
                        .help("Download album")

                        Button {
                            Task { await store.toggleAlbumPin(album) }
                        } label: {
                            Image(systemName: album.isPinned ? "pin.fill" : "pin")
                                .foregroundStyle(album.isPinned ? VesperTheme.accent : VesperTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("Pin album (never evict)")
                    }
                }
                .padding(12)
                .vesperGlass(cornerRadius: 16)
            }
        }
    }

    private var artistsView: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Artists")
                .font(.system(size: 24, weight: .bold, design: .rounded))
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(store.artists) { artist in
                    let artistTracks = store.tracksByArtistKey[artist.id] ?? store.tracksByArtistKey[artist.name] ?? []
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            ArtworkTile(seed: artist.name, size: 46, cornerRadius: 23)
                            VStack(alignment: .leading, spacing: 2) {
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
                        LazyVStack(spacing: 6) {
                            ForEach(artistTracks) { track in
                                TrackRowView(store: store, track: track, index: nil, list: artistTracks)
                            }
                        }
                    }
                    .padding(16)
                    .vesperGlass(cornerRadius: 14)
                }
            }
        }
    }

    private var playlistsOverview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Playlists")
                .font(.system(size: 24, weight: .bold, design: .rounded))
            HStack {
                TextField("New playlist name (works offline)…", text: $store.newPlaylistName)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 300)
                Button("Create Playlist") {
                    Task { await store.createPlaylist(name: store.newPlaylistName) }
                }
                .buttonStyle(.borderedProminent)
                .tint(VesperTheme.accent)
                .disabled(store.newPlaylistName.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            ForEach(store.playlists) { pl in
                HStack(spacing: 12) {
                    ArtworkTile(seed: pl.name, size: 46, cornerRadius: 10)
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
                .padding(14)
                .vesperGlass(cornerRadius: 12)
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
                    ArtworkTile(seed: pl.name, size: 64, cornerRadius: 14, showVinylGlint: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pl.name).font(.system(size: 24, weight: .bold, design: .rounded))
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
                        .font(.system(size: 24, weight: .bold, design: .rounded))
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
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [VesperTheme.accent, VesperTheme.success], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, geo.size.width * ratio))
                    }
                }
                .frame(height: 6)
                HStack {
                    Text("Storage Cap: \(store.storageCapMB >= 1024 ? String(format: "%.1f GB", Double(store.storageCapMB) / 1024.0) : "\(store.storageCapMB) MB")")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(VesperTheme.textPrimary)
                    Spacer()
                    Text("LRU eviction never removes favourites, pinned tracks/albums, or keep-downloaded playlists.")
                        .font(.caption2)
                        .foregroundStyle(VesperTheme.textSecondary)
                }
            }
            .padding(16)
            .vesperGlass(cornerRadius: 14)

            songsSection(title: "Downloaded Audio", list: downloadedTracks)
        }
    }

    private var settingsView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Settings")
                .font(.system(size: 24, weight: .bold, design: .rounded))

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("NETWORK CONFIGURATION (LOCAL LAN & TAILSCALE)")
                        .font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(VesperTheme.textMuted)
                    Spacer()
                    Text("Active: \(store.activeRouteLabel)")
                        .font(.caption2.weight(.bold).monospaced())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(VesperTheme.accentSoft)
                        .foregroundStyle(VesperTheme.accent)
                        .clipShape(Capsule())
                }

                Picker("Connection Mode", selection: $store.routeMode) {
                    ForEach(ConnectionRouteMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: store.routeMode) { _, _ in
                    Task { await store.saveNetworkConfig() }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text("Local LAN")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(VesperTheme.accent)
                            .frame(width: 78, alignment: .leading)
                        TextField("http://192.168.0.22:8096", text: $store.lanURLConfig)
                            .textFieldStyle(.roundedBorder)
                        Text(store.lanProbeStatus)
                            .font(.caption2.monospaced())
                            .foregroundStyle(store.lanProbeStatus.hasPrefix("Reachable") ? VesperTheme.success : VesperTheme.textMuted)
                            .frame(width: 140, alignment: .trailing)
                    }

                    HStack(spacing: 10) {
                        Text("Tailscale")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(VesperTheme.accentSecondary)
                            .frame(width: 78, alignment: .leading)
                        TextField("http://100.79.4.107:8096", text: $store.tailscaleURLConfig)
                            .textFieldStyle(.roundedBorder)
                        Text(store.tailscaleProbeStatus)
                            .font(.caption2.monospaced())
                            .foregroundStyle(store.tailscaleProbeStatus.hasPrefix("Reachable") ? VesperTheme.success : VesperTheme.textMuted)
                            .frame(width: 140, alignment: .trailing)
                    }
                }

                HStack(spacing: 10) {
                    Button("Save Endpoints") {
                        Task { await store.saveNetworkConfig() }
                    }
                    .buttonStyle(.bordered)

                    Button("Test LAN & Tailscale") {
                        Task { await store.testBothRoutes() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(VesperTheme.accent)
                    .disabled(store.isConnecting)

                    Spacer()

                    if let status = store.serverStatusMessage {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(VesperTheme.success)
                    }
                }
            }
            .padding(18)
            .vesperGlass(cornerRadius: 14)

            VStack(alignment: .leading, spacing: 12) {
                Text("ACCOUNT & OUTBOX")
                    .font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(VesperTheme.textMuted)
                HStack {
                    Text("Active Server URL").foregroundStyle(VesperTheme.textSecondary)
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
            .padding(18)
            .vesperGlass(cornerRadius: 14)

            VStack(alignment: .leading, spacing: 12) {
                Text("OFFLINE STORAGE CAP")
                    .font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(VesperTheme.textMuted)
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
            .padding(18)
            .vesperGlass(cornerRadius: 14)
        }
    }

    private func songsSection(title: String, list: [Track]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                Spacer()
                Text("\(list.count) items")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(VesperTheme.textMuted)
            }
            if list.isEmpty {
                Text("No tracks match.")
                    .font(.subheadline)
                    .foregroundStyle(VesperTheme.textSecondary)
                    .padding(.vertical, 16)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(store: store, track: track, index: idx + 1, list: list)
                    }
                }
            }
        }
    }
}

// MARK: - Isolated High-Performance Subviews (keep 0.25s playback ticks off the 500-row list)

private func vesperPillBadge(_ text: String, color: Color) -> some View {
    Text(text)
        .font(.system(size: 9, weight: .bold, design: .monospaced))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.18))
        .foregroundStyle(color)
        .clipShape(Capsule())
}

private struct BackdropContainerView: View {
    var store: VesperStore
    @ObservedObject var playback: PlaybackEngine

    var body: some View {
        let seed = playback.currentTrack?.albumTitle ?? store.albums.first?.title ?? AppBrand.appName
        let colors = VesperTheme.palette(for: seed)
        VesperBackdropView(primaryGlow: colors[0], secondaryGlow: colors[1], isPlaying: playback.isPlaying)
    }
}

private struct PlaybackErrorBannerView: View {
    @ObservedObject var playback: PlaybackEngine

    var body: some View {
        if let err = playback.lastPlaybackError {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(VesperTheme.accent)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(VesperTheme.textPrimary)
                Spacer()
            }
            .padding(12)
            .vesperGlass(cornerRadius: 10, highlighted: true)
        }
    }
}

private struct VideoOverlayContainerView: View {
    var store: VesperStore
    @ObservedObject var playback: PlaybackEngine

    var body: some View {
        if playback.mode == .video, let track = playback.currentTrack {
            VStack(spacing: 0) {
                HStack {
                    ArtworkTile(seed: track.albumTitle, size: 36, cornerRadius: 8)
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
    }
}

private struct TrackRowView: View {
    var store: VesperStore
    let track: Track
    let index: Int?
    let list: [Track]
    @State private var isHovering = false

    var body: some View {
        let dl = store.downloads[track.id]
        let isDownloaded = dl?.status == .completed
        HStack(spacing: 12) {
            if let index {
                Text("\(index)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isHovering ? VesperTheme.accent : VesperTheme.textMuted)
                    .frame(width: 24, alignment: .center)
            }

            HStack(spacing: 12) {
                ZStack {
                    ArtworkTile(seed: track.albumTitle, size: 40, cornerRadius: 8)
                    if isHovering {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                            .frame(width: 40, height: 40)
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(VesperTheme.accent)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(track.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(VesperTheme.textPrimary)
                            .lineLimit(1)
                        if track.hasPairedVideo {
                            vesperPillBadge("MV", color: VesperTheme.accentSecondary)
                        }
                        if isDownloaded {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(VesperTheme.success)
                        }
                    }
                    Text("\(track.artistName) · \(track.albumTitle)")
                        .font(.caption)
                        .foregroundStyle(VesperTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                Task { await store.playTrack(track, in: list) }
            }

            if let dl, dl.status == .downloading {
                ProgressView(value: dl.progress).frame(width: 56)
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
                    .foregroundStyle(isDownloaded ? VesperTheme.textMuted : VesperTheme.textSecondary)
            }
            .buttonStyle(.plain)
            .disabled(!isDownloaded && !store.isOnline)
            .help(isDownloaded ? "Remove local copy" : "Download for offline")

            Menu {
                Button("Play Next") { store.playback.enqueueNext(track) }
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
            .fixedSize()

            Text(formatDuration(track.durationSeconds))
                .font(.caption.monospacedDigit())
                .foregroundStyle(VesperTheme.textSecondary)
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .vesperGlass(cornerRadius: 11, highlighted: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

private struct HeroSpotlightCardView: View {
    var store: VesperStore
    @ObservedObject var playback: PlaybackEngine

    var body: some View {
        if let track = playback.currentTrack ?? store.tracks.first {
            let colors = VesperTheme.palette(for: track.albumTitle)
            let canVideo = store.isOnline && track.hasPairedVideo
            HStack(spacing: 22) {
                ArtworkTile(seed: track.albumTitle, size: 128, cornerRadius: 16, showVinylGlint: true)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(playback.currentTrack?.id == track.id ? "NOW SPINNING" : "FEATURED TRACK")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(1.6)
                            .foregroundStyle(VesperTheme.accent)
                        if track.hasPairedVideo {
                            vesperPillBadge("4K MUSIC VIDEO", color: VesperTheme.accentSecondary)
                        }
                        if store.isDownloaded(track) {
                            vesperPillBadge("OFFLINE READY", color: VesperTheme.success)
                        }
                    }

                    Text(track.title)
                        .font(.system(size: 28, weight: .semibold, design: .serif))
                        .foregroundStyle(VesperTheme.textPrimary)
                        .lineLimit(1)

                    Text("\(track.artistName) · \(track.albumTitle)")
                        .font(.subheadline)
                        .foregroundStyle(VesperTheme.textSecondary)

                    HStack(spacing: 10) {
                        Button {
                            if playback.currentTrack?.id == track.id {
                                playback.togglePlayPause()
                            } else {
                                Task { await store.playTrack(track, in: store.tracks) }
                            }
                        } label: {
                            Label(
                                playback.currentTrack?.id == track.id && playback.isPlaying ? "Pause" : "Play Now",
                                systemImage: playback.currentTrack?.id == track.id && playback.isPlaying ? "pause.fill" : "play.fill"
                            )
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(VesperTheme.accent)
                            .foregroundStyle(Color.black.opacity(0.9))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task {
                                if playback.currentTrack?.id != track.id {
                                    await store.playTrack(track, in: store.tracks)
                                }
                                await store.switchAudioVideo(to: .video)
                            }
                        } label: {
                            Label("Watch Video", systemImage: "play.tv")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .vesperGlass(cornerRadius: 20)
                        }
                        .buttonStyle(.plain)
                        .opacity(canVideo ? 1 : 0.4)
                        .disabled(!canVideo)

                        Spacer()

                        HStack(spacing: 14) {
                            statChip(value: "\(store.tracks.count)", label: "Tracks")
                            statChip(value: "\(store.pairedVideoCount)", label: "Videos")
                            statChip(value: "\(store.completedDownloadCount)", label: "Offline")
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(20)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [colors[0].opacity(0.45), VesperTheme.bgSurface.opacity(0.92)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.26), colors[1].opacity(0.28), Color.white.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
        }
    }

    private func statChip(value: String, label: String) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(VesperTheme.textPrimary)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(VesperTheme.textMuted)
        }
    }
}

private struct StageHorologyView: View {
    var store: VesperStore
    @ObservedObject var playback: PlaybackEngine

    var body: some View {
        let track = playback.currentTrack ?? store.tracks.first
        let progressFrac = playback.duration > 0 ? min(1, max(0, playback.currentTime / playback.duration)) : 0.28
        let colors = VesperTheme.palette(for: track?.albumTitle ?? AppBrand.appName)
        let canVideo = store.isOnline && (track?.hasPairedVideo ?? false)

        HStack(alignment: .center, spacing: 36) {
            VStack(spacing: 22) {
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 1, dash: [2, 8]))
                        .frame(width: 304, height: 304)

                    Circle()
                        .stroke(Color.white.opacity(0.10), lineWidth: 5)
                        .frame(width: 274, height: 274)

                    Circle()
                        .trim(from: 0, to: max(0.03, progressFrac))
                        .stroke(
                            AngularGradient(
                                gradient: Gradient(colors: [colors[1].opacity(0.55), VesperTheme.accent, VesperTheme.accentSecondary]),
                                center: .center
                            ),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round)
                        )
                        .frame(width: 274, height: 274)
                        .rotationEffect(.degrees(-90))
                        .shadow(color: VesperTheme.accent.opacity(0.55), radius: 8)

                    ArtworkTile(
                        seed: track?.albumTitle ?? AppBrand.appName,
                        size: 214,
                        cornerRadius: 107,
                        showVinylGlint: true
                    )
                }

                VStack(spacing: 6) {
                    Text(track?.title ?? "Ready to listen")
                        .font(.system(size: 28, weight: .semibold, design: .serif))
                        .foregroundStyle(VesperTheme.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(track != nil ? "\(track!.artistName) · \(track!.albumTitle)" : AppBrand.tagline)
                        .font(.subheadline)
                        .foregroundStyle(VesperTheme.textSecondary)

                    HStack(spacing: 12) {
                        Button {
                            if let track, playback.currentTrack?.id != track.id {
                                Task { await store.playTrack(track, in: store.tracks) }
                            } else {
                                playback.togglePlayPause()
                            }
                        } label: {
                            Label(playback.isPlaying ? "Pause" : "Play", systemImage: playback.isPlaying ? "pause.fill" : "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(VesperTheme.accent)
                                .foregroundStyle(Color.black.opacity(0.9))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { await store.switchAudioVideo(to: .video) }
                        } label: {
                            Label("Music Video", systemImage: "play.tv")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .vesperGlass(cornerRadius: 20)
                        }
                        .buttonStyle(.plain)
                        .opacity(canVideo ? 1 : 0.4)
                        .disabled(!canVideo)
                    }
                    .padding(.top, 8)
                }
            }
            .frame(maxWidth: 380)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("SYNCED LYRICS")
                        .font(.system(size: 10.5, weight: .bold))
                        .tracking(2.4)
                        .foregroundStyle(VesperTheme.accent)
                    Spacer()
                    if let track {
                        Text("\(formatDuration(playback.currentTime)) / \(formatDuration(max(playback.duration, track.durationSeconds)))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(VesperTheme.textMuted)
                    }
                }

                if store.currentLyrics.isEmpty {
                    Text("No synced lyrics cached for this track yet.")
                        .font(.system(size: 18, weight: .regular, design: .serif))
                        .foregroundStyle(VesperTheme.textSecondary)
                        .padding(.top, 24)
                } else {
                    VStack(alignment: .leading, spacing: 20) {
                        ForEach(store.currentLyrics) { line in
                            let active = isActiveLyric(line)
                            Text(line.text)
                                .font(.system(size: active ? 24 : 18, weight: active ? .semibold : .regular, design: .serif))
                                .foregroundStyle(active ? VesperTheme.textPrimary : VesperTheme.textMuted)
                                .shadow(color: active ? VesperTheme.accent.opacity(0.35) : .clear, radius: 10)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 8)
                }
                Spacer(minLength: 0)
            }
            .padding(26)
            .frame(maxWidth: .infinity, minHeight: 420, alignment: .topLeading)
            .vesperGlass(cornerRadius: 22)
        }
        .padding(.top, 12)
    }

    private func isActiveLyric(_ line: LyricLine) -> Bool {
        guard let start = line.startSeconds else { return false }
        let idx = store.currentLyrics.firstIndex(where: { $0.id == line.id }) ?? 0
        let nextStart: Double = (idx + 1 < store.currentLyrics.count)
            ? (store.currentLyrics[idx + 1].startSeconds ?? .infinity)
            : .infinity
        return playback.currentTime >= start && playback.currentTime < nextStart
    }
}

private struct LyricsDrawerView: View {
    var store: VesperStore
    @ObservedObject var playback: PlaybackEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Lyrics", systemImage: "quote.bubble.fill")
                    .font(.headline)
                    .foregroundStyle(VesperTheme.accent)
                Spacer()
                Button { store.showLyricsPanel = false } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(VesperTheme.textMuted)
                }.buttonStyle(.plain)
            }

            if let track = playback.currentTrack {
                HStack(spacing: 10) {
                    ArtworkTile(seed: track.albumTitle, size: 42, cornerRadius: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.caption.weight(.semibold)).lineLimit(1)
                        Text(track.artistName).font(.caption2).foregroundStyle(VesperTheme.textSecondary).lineLimit(1)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .vesperGlass(cornerRadius: 10)
            }

            if store.currentLyrics.isEmpty {
                Text("No lyrics cached for this track.")
                    .font(.caption)
                    .foregroundStyle(VesperTheme.textSecondary)
                    .padding(.top, 16)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(store.currentLyrics) { line in
                            let active = isActiveLyric(line)
                            Text(line.text)
                                .font(active ? .system(size: 16, weight: .bold, design: .rounded) : .system(size: 14, weight: .regular))
                                .foregroundStyle(active ? VesperTheme.accent : VesperTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(Color.black.opacity(0.24))
    }

    private func isActiveLyric(_ line: LyricLine) -> Bool {
        guard let start = line.startSeconds else { return false }
        let idx = store.currentLyrics.firstIndex(where: { $0.id == line.id }) ?? 0
        let nextStart: Double = (idx + 1 < store.currentLyrics.count)
            ? (store.currentLyrics[idx + 1].startSeconds ?? .infinity)
            : .infinity
        return playback.currentTime >= start && playback.currentTime < nextStart
    }
}

private struct QueueDrawerView: View {
    var store: VesperStore
    @ObservedObject var playback: PlaybackEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Up Next (\(playback.queue.count))", systemImage: "list.bullet")
                    .font(.headline)
                    .foregroundStyle(VesperTheme.accent)
                Spacer()
                Button { store.showQueuePanel = false } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(VesperTheme.textMuted)
                }.buttonStyle(.plain)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(playback.queue.enumerated()), id: \.offset) { idx, track in
                        let isCur = idx == playback.currentIndex
                        HStack(spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(isCur ? VesperTheme.accent : VesperTheme.textMuted)
                                .frame(width: 24, alignment: .trailing)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.title)
                                    .font(.caption.weight(isCur ? .semibold : .regular))
                                    .foregroundStyle(isCur ? VesperTheme.accent : VesperTheme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artistName)
                                    .font(.caption2)
                                    .foregroundStyle(VesperTheme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(8)
                        .vesperGlass(cornerRadius: 8, highlighted: isCur)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Task { await playback.playQueue(playback.queue, startingAt: idx, seekTo: 0, autoPlay: true) }
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(Color.black.opacity(0.24))
    }
}

private struct TransportDockView: View {
    var store: VesperStore
    @ObservedObject var playback: PlaybackEngine

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 12) {
                if let track = playback.currentTrack {
                    ArtworkTile(seed: track.albumTitle, size: 46, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(VesperTheme.textPrimary)
                            .lineLimit(1)
                        Text(track.artistName)
                            .font(.caption)
                            .foregroundStyle(VesperTheme.textSecondary)
                            .lineLimit(1)
                    }
                } else {
                    ArtworkTile(seed: AppBrand.appName, size: 46, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ready to listen")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(VesperTheme.textPrimary)
                        Text(AppBrand.appName)
                            .font(.caption)
                            .foregroundStyle(VesperTheme.textSecondary)
                    }
                }
            }
            .frame(width: 230, alignment: .leading)

            VStack(spacing: 5) {
                HStack(spacing: 20) {
                    Button { playback.isShuffle.toggle() } label: {
                        Image(systemName: "shuffle")
                            .foregroundStyle(playback.isShuffle ? VesperTheme.accent : VesperTheme.textSecondary)
                    }.buttonStyle(.plain)

                    Button { Task { await playback.previousTrack() } } label: {
                        Image(systemName: "backward.fill")
                            .foregroundStyle(VesperTheme.textPrimary)
                    }.buttonStyle(.plain)

                    Button { playback.togglePlayPause() } label: {
                        Image(systemName: playback.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(VesperTheme.accent)
                    }.buttonStyle(.plain)

                    Button { Task { await playback.nextTrack() } } label: {
                        Image(systemName: "forward.fill")
                            .foregroundStyle(VesperTheme.textPrimary)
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
                    LiquidGlassScrubber(
                        value: playback.duration > 0 ? playback.currentTime / playback.duration : 0,
                        accent: VesperTheme.accent
                    ) { frac in
                        Task { await playback.seek(to: frac * max(playback.duration, 1)) }
                    }
                    Text(formatDuration(playback.duration))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(VesperTheme.textSecondary)
                        .frame(width: 36, alignment: .leading)
                }
            }
            .frame(maxWidth: 460)

            Spacer()

            HStack(spacing: 11) {
                let canVideo = store.isOnline && (playback.currentTrack?.hasPairedVideo ?? false)
                Button {
                    Task {
                        await store.switchAudioVideo(to: playback.mode == .audio ? .video : .audio)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: playback.mode == .video ? "headphones" : "play.tv")
                        Text(playback.mode == .video ? "Audio" : "Video")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        playback.mode == .video
                            ? VesperTheme.accentSecondary.opacity(0.28)
                            : (canVideo ? Color.white.opacity(0.09) : Color.white.opacity(0.04))
                    )
                    .foregroundStyle(
                        playback.mode == .video
                            ? VesperTheme.accentSecondary
                            : (canVideo ? VesperTheme.textPrimary : VesperTheme.textMuted)
                    )
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().stroke(
                            playback.mode == .video ? VesperTheme.accentSecondary.opacity(0.5) : VesperTheme.border,
                            lineWidth: 1
                        )
                    )
                }
                .buttonStyle(.plain)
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
                        Image(systemName: "moon.zzz.fill")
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
                    Image(systemName: store.showLyricsPanel ? "quote.bubble.fill" : "quote.bubble")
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

                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2.fill").font(.caption2).foregroundStyle(VesperTheme.textSecondary)
                    LiquidGlassScrubber(value: playback.volume, accent: VesperTheme.accentSecondary) { val in
                        playback.volume = val
                    }
                    .frame(width: 78)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .vesperGlass(cornerRadius: 16)
        .shadow(color: .black.opacity(0.42), radius: 18, y: 6)
    }
}

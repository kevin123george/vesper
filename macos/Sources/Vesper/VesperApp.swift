import SwiftUI
import AppKit
import VesperCore

@main
struct VesperApp: App {
    @State private var store: VesperStore
    @Environment(\.openWindow) private var openWindow

    init() {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--export-screenshots"), idx + 1 < args.count {
            let outDir = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
            Self.exportScreenshotsAndExit(to: outDir)
        }
        _store = State(initialValue: VesperStore(headless: false, demoAutoLogin: false))
    }

    var body: some Scene {
        WindowGroup(AppBrand.appName, id: "main") {
            Group {
                if store.session == nil {
                    LoginView(store: store)
                } else {
                    MainView(store: store)
                }
            }
            .frame(minWidth: 980, minHeight: 650)
            .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1220, height: 780)

        MenuBarExtra {
            MenuBarPlayerView(store: store) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
        } label: {
            Image(systemName: store.playback.isPlaying ? "waveform" : "music.note")
        }
        .menuBarExtraStyle(.window)
    }

    @MainActor
    private static func exportScreenshotsAndExit(to dir: URL) -> Never {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func render<V: View>(_ view: V, size: CGSize, fileName: String) {
            let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height).preferredColorScheme(.dark))
            hosting.appearance = NSAppearance(named: .darkAqua)
            hosting.frame = NSRect(origin: .zero, size: size)

            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 1.0)
            window.contentView = hosting
            window.layoutIfNeeded()
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))

            let bounds = hosting.bounds
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) else { return }
            hosting.cacheDisplay(in: bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent(fileName))
            }
            window.orderOut(nil)
        }

        // 1. Login screen
        let loginStore = VesperStore(headless: true, demoAutoLogin: false)
        render(LoginView(store: loginStore), size: CGSize(width: 1120, height: 720), fileName: "01-login.png")

        // 2. Main studio screen populated via MockMusicServer
        let demoStore = VesperStore(headless: true, demoAutoLogin: false)
        let sem = DispatchSemaphore(value: 0)
        Task { @MainActor in
            await demoStore.signInWithMockServer()
            if let first = demoStore.tracks.first {
                await demoStore.downloadTrack(first)
                await demoStore.playTrack(first, in: demoStore.tracks)
                demoStore.playback.pause()
                demoStore.showLyricsPanel = true
                await demoStore.loadLyrics(for: first)
            }
            sem.signal()
        }
        while sem.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        render(MainView(store: demoStore), size: CGSize(width: 1240, height: 780), fileName: "02-library-lyrics.png")

        // 3. Offline Downloads screen
        demoStore.selectedSection = .downloads
        demoStore.showLyricsPanel = false
        demoStore.isOnline = false
        render(MainView(store: demoStore), size: CGSize(width: 1240, height: 780), fileName: "03-offline-downloads.png")

        // 4. Settings (LAN + Tailscale auto-failover config)
        demoStore.selectedSection = .settings
        demoStore.isOnline = true
        demoStore.lanProbeStatus = "Reachable (Umbrel v12)"
        demoStore.tailscaleProbeStatus = "Reachable (Umbrel v12)"
        demoStore.activeRouteLabel = "LAN"
        render(MainView(store: demoStore), size: CGSize(width: 1240, height: 780), fileName: "04-settings-network.png")

        // 5. Horological Now Playing Stage (Solstice-inspired dial + editorial lyrics)
        demoStore.selectedSection = .stage
        demoStore.showLyricsPanel = false
        render(MainView(store: demoStore), size: CGSize(width: 1240, height: 780), fileName: "05-now-playing-stage.png")

        exit(0)
    }
}

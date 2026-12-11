import SwiftUI
import VesperCore

public struct LoginView: View {
    @Bindable var store: VesperStore

    public init(store: VesperStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            VesperBackdropView(
                primaryGlow: VesperTheme.accent,
                secondaryGlow: VesperTheme.accentSecondary,
                isPlaying: true
            )

            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    AtelierAstraMark(size: 62)
                    Text(AppBrand.appName)
                        .font(.system(size: 34, weight: .semibold, design: .serif))
                        .foregroundStyle(VesperTheme.textPrimary)
                    Text(AppBrand.tagline.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(2.4)
                        .foregroundStyle(VesperTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 15) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("NETWORK ROUTE (LAN & TAILSCALE)")
                                .font(.caption2.weight(.bold))
                                .tracking(1.4)
                                .foregroundStyle(VesperTheme.textSecondary)
                            Spacer()
                            Button("Test Both") {
                                Task { await store.testBothRoutes() }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(store.isConnecting)
                        }

                        Picker("Route Mode", selection: $store.routeMode) {
                            ForEach(ConnectionRouteMode.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .onChange(of: store.routeMode) { _, _ in
                            Task { await store.saveNetworkConfig() }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text("LAN")
                                    .font(.caption2.weight(.bold).monospaced())
                                    .foregroundStyle(VesperTheme.accent)
                                    .frame(width: 66, alignment: .leading)
                                TextField("http://192.168.0.22:8096", text: $store.lanURLConfig)
                                    .textFieldStyle(.roundedBorder)
                            }
                            HStack(spacing: 8) {
                                Text("Tailscale")
                                    .font(.caption2.weight(.bold).monospaced())
                                    .foregroundStyle(VesperTheme.accentSecondary)
                                    .frame(width: 66, alignment: .leading)
                                TextField("http://100.79.4.107:8096", text: $store.tailscaleURLConfig)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("USERNAME")
                            .font(.caption2.weight(.bold))
                            .tracking(1.4)
                            .foregroundStyle(VesperTheme.textSecondary)
                        TextField("Jellyfin username", text: $store.usernameInput)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("PASSWORD")
                            .font(.caption2.weight(.bold))
                            .tracking(1.4)
                            .foregroundStyle(VesperTheme.textSecondary)
                        SecureField("Password", text: $store.passwordInput)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                Task { await store.signInWithJellyfin() }
                            }
                    }

                    if let status = store.serverStatusMessage {
                        Label(status, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(VesperTheme.success)
                    }

                    if let error = store.authErrorMessage {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(VesperTheme.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        Task { await store.signInWithJellyfin() }
                    } label: {
                        HStack {
                            Spacer()
                            if store.isConnecting {
                                ProgressView().controlSize(.small)
                            }
                            Text("Sign In to Jellyfin")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(VesperTheme.accent)
                    .disabled(store.isConnecting || store.usernameInput.trimmingCharacters(in: .whitespaces).isEmpty)

                    Divider().overlay(VesperTheme.border)

                    Button {
                        Task { await store.signInWithMockServer() }
                    } label: {
                        HStack {
                            Spacer()
                            Image(systemName: "sparkles")
                                .foregroundStyle(VesperTheme.accent)
                            Text("Open Demo Library (Mock Server)")
                                .fontWeight(.medium)
                            Spacer()
                        }
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isConnecting)
                }
                .padding(24)
                .frame(width: 430)
                .vesperGlass(cornerRadius: 20, highlighted: false)
                .shadow(color: .black.opacity(0.45), radius: 28, y: 12)
            }
            .padding(32)
        }
        .foregroundStyle(VesperTheme.textPrimary)
    }
}

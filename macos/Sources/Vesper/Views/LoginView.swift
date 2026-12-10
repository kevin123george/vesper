import SwiftUI
import VesperCore

public struct LoginView: View {
    @Bindable var store: VesperStore

    public init(store: VesperStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            VesperTheme.bgDeep.ignoresSafeArea()
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(VesperTheme.accent.opacity(0.16))
                            .frame(width: 68, height: 68)
                        Image(systemName: "music.note.tv")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(VesperTheme.accent)
                    }
                    Text(AppBrand.appName)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(VesperTheme.textPrimary)
                    Text(AppBrand.tagline)
                        .font(.subheadline)
                        .foregroundStyle(VesperTheme.textSecondary)
                }

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("JELLYFIN SERVER")
                            .font(.caption2.weight(.semibold))
                            .tracking(1.2)
                            .foregroundStyle(VesperTheme.textSecondary)
                        HStack(spacing: 8) {
                            TextField("http://192.168.0.22:8096", text: $store.serverURLInput)
                                .textFieldStyle(.roundedBorder)
                            Button("Ping") {
                                Task { await store.pingServer() }
                            }
                            .buttonStyle(.bordered)
                            .disabled(store.isConnecting)
                        }
                        HStack(spacing: 8) {
                            Button("LAN (192.168.0.22)") {
                                store.serverURLInput = AppBrand.defaultLanURL
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                            Text("·").foregroundStyle(VesperTheme.textSecondary)
                            Button("Tailscale (100.79.4.107)") {
                                store.serverURLInput = AppBrand.defaultTailscaleURL
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("USERNAME")
                            .font(.caption2.weight(.semibold))
                            .tracking(1.2)
                            .foregroundStyle(VesperTheme.textSecondary)
                        TextField("Jellyfin username", text: $store.usernameInput)
                            .textFieldStyle(.roundedBorder)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("PASSWORD")
                            .font(.caption2.weight(.semibold))
                            .tracking(1.2)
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
                        .padding(.vertical, 6)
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
                            Text("Open Demo Library (Mock Server)")
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.isConnecting)
                }
                .padding(22)
                .frame(width: 400)
                .background(VesperTheme.bgSurface)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(VesperTheme.border, lineWidth: 1)
                )
            }
            .padding(32)
        }
    }
}

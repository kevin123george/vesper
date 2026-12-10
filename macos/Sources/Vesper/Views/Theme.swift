import SwiftUI

public enum VesperTheme {
    public static let bgDeep = Color(red: 0.06, green: 0.07, blue: 0.09)
    public static let bgSurface = Color(red: 0.10, green: 0.11, blue: 0.14)
    public static let bgElevated = Color(red: 0.14, green: 0.16, blue: 0.20)
    public static let accent = Color(red: 0.94, green: 0.62, blue: 0.28) // Warm Vesper amber
    public static let accentSecondary = Color(red: 0.44, green: 0.64, blue: 0.98)
    public static let border = Color.white.opacity(0.09)
    public static let textPrimary = Color.white.opacity(0.94)
    public static let textSecondary = Color.white.opacity(0.60)
    public static let success = Color(red: 0.30, green: 0.78, blue: 0.56)
    public static let danger = Color(red: 0.93, green: 0.36, blue: 0.38)
}

public func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    let m = total / 60
    let s = total % 60
    return String(format: "%d:%02d", m, s)
}

public func formatBytes(_ bytes: Int64) -> String {
    let f = ByteCountFormatter()
    f.allowedUnits = [.useKB, .useMB, .useGB]
    f.countStyle = .file
    return f.string(fromByteCount: max(0, bytes))
}

public struct ArtworkTile: View {
    public let seed: String
    public let size: CGFloat
    public let cornerRadius: CGFloat

    public init(seed: String, size: CGFloat = 44, cornerRadius: CGFloat = 8) {
        self.seed = seed
        self.size = size
        self.cornerRadius = cornerRadius
    }

    private var gradientColors: [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.20, green: 0.16, blue: 0.38), Color(red: 0.85, green: 0.45, blue: 0.24)],
            [Color(red: 0.10, green: 0.28, blue: 0.36), Color(red: 0.24, green: 0.66, blue: 0.60)],
            [Color(red: 0.36, green: 0.14, blue: 0.24), Color(red: 0.86, green: 0.38, blue: 0.46)],
            [Color(red: 0.16, green: 0.20, blue: 0.36), Color(red: 0.46, green: 0.56, blue: 0.92)],
            [Color(red: 0.26, green: 0.22, blue: 0.12), Color(red: 0.84, green: 0.66, blue: 0.26)]
        ]
        let hash = abs(seed.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) })
        return palettes[hash % palettes.count]
    }

    public var body: some View {
        ZStack {
            LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "waveform")
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white.opacity(0.86))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
    }
}

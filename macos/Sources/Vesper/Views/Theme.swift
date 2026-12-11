import AppKit
import SwiftUI

public enum VesperTheme {
    // Deep nocturnal Atelier Astra palette
    public static let baseTop = Color(red: 0.035, green: 0.047, blue: 0.075)
    public static let baseMid = Color(red: 0.055, green: 0.068, blue: 0.105)
    public static let baseBottom = Color(red: 0.028, green: 0.035, blue: 0.055)

    public static let bgDeep = baseTop
    public static let bgSurface = Color(red: 0.078, green: 0.094, blue: 0.132)
    public static let bgElevated = Color(red: 0.118, green: 0.138, blue: 0.188)

    // Signature Studio Lamp amber + Holo Cyan accents
    public static let accent = Color(red: 1.0, green: 0.706, blue: 0.369)       // #ffb45e Studio Lamp
    public static let accentSecondary = Color(red: 0.247, green: 0.949, blue: 1.0) // #3ff2ff Holo Cyan
    public static let accentSoft = accent.opacity(0.16)
    public static let mist = Color(red: 0.769, green: 0.957, blue: 1.0)        // #c4f4ff

    public static let border = Color.white.opacity(0.10)
    public static let textPrimary = Color.white.opacity(0.95)
    public static let textSecondary = Color.white.opacity(0.64)
    public static let textMuted = Color.white.opacity(0.42)
    public static let success = Color(red: 0.28, green: 0.84, blue: 0.62)
    public static let danger = Color(red: 0.96, green: 0.39, blue: 0.43)

    public static func palette(for seed: String) -> [Color] {
        let palettes: [[Color]] = [
            [Color(red: 0.20, green: 0.14, blue: 0.44), Color(red: 1.00, green: 0.70, blue: 0.37)],
            [Color(red: 0.07, green: 0.26, blue: 0.38), Color(red: 0.25, green: 0.95, blue: 1.00)],
            [Color(red: 0.38, green: 0.13, blue: 0.26), Color(red: 0.95, green: 0.48, blue: 0.42)],
            [Color(red: 0.13, green: 0.20, blue: 0.42), Color(red: 0.48, green: 0.64, blue: 0.98)],
            [Color(red: 0.28, green: 0.20, blue: 0.10), Color(red: 0.95, green: 0.72, blue: 0.32)]
        ]
        let hash = abs(seed.unicodeScalars.reduce(0) { $0 &* 31 &+ Int($1.value) })
        return palettes[hash % palettes.count]
    }
}

/// Sculptural directional top-lit Liquid Glass surface matching Solstice / Cadence / Meridian.
public struct LiquidGlassCard<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color
    let fillOpacity: Double
    let specularStrength: Double

    public func body(content: Content) -> some View {
        content
            .background(
                shape
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(fillOpacity * 0.44),
                                Color.black.opacity(fillOpacity * 1.15)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        shape
                            .strokeBorder(
                                LinearGradient(
                                    stops: [
                                        .init(color: Color.white.opacity(0.32 * specularStrength), location: 0.0),
                                        .init(color: tint.opacity(0.18 * specularStrength), location: 0.30),
                                        .init(color: Color.white.opacity(0.04 * specularStrength), location: 0.70),
                                        .init(color: tint.opacity(0.16 * specularStrength), location: 1.0)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.95
                            )
                    )
            )
    }
}

public extension View {
    func liquidGlass<S: InsettableShape>(
        in shape: S,
        tint: Color = .white,
        fillOpacity: Double = 0.28,
        specularStrength: Double = 1.0
    ) -> some View {
        modifier(LiquidGlassCard(shape: shape, tint: tint, fillOpacity: fillOpacity, specularStrength: specularStrength))
    }

    func vesperGlass(cornerRadius: CGFloat = 14, highlighted: Bool = false) -> some View {
        liquidGlass(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            tint: highlighted ? VesperTheme.accent : VesperTheme.accentSecondary,
            fillOpacity: highlighted ? 0.36 : 0.26,
            specularStrength: highlighted ? 1.25 : 0.95
        )
    }
}

/// Living volumetric Atelier Astra backdrop with dual nebula blooms, silk aurora ribbon,
/// diagonal glass light shafts, starlight motes, and optical vignette.
public struct VesperBackdropView: View {
    public let primaryGlow: Color
    public let secondaryGlow: Color
    public let isPlaying: Bool

    public init(primaryGlow: Color, secondaryGlow: Color, isPlaying: Bool) {
        self.primaryGlow = primaryGlow
        self.secondaryGlow = secondaryGlow
        self.isPlaying = isPlaying
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [VesperTheme.baseTop, VesperTheme.baseMid, VesperTheme.baseBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Canvas { ctx, size in
                    drawAtmosphere(ctx: &ctx, size: size, time: t, energy: isPlaying ? 1.0 : 0.35)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            RadialGradient(
                colors: [.clear, Color.black.opacity(0.36)],
                center: .center,
                startRadius: 260,
                endRadius: 820
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private func drawAtmosphere(ctx: inout GraphicsContext, size: CGSize, time: Double, energy: Double) {
        let w = size.width
        let h = size.height

        // 1. Dual drifting nebula blooms
        let c1 = CGPoint(x: w * 0.22 + CGFloat(sin(time * 0.14) * 32), y: h * 0.18 + CGFloat(cos(time * 0.11) * 22))
        let r1 = max(w, h) * 0.54
        ctx.fill(
            Path(ellipseIn: CGRect(x: c1.x - r1, y: c1.y - r1, width: r1 * 2, height: r1 * 2)),
            with: .radialGradient(
                Gradient(colors: [primaryGlow.opacity(0.22 + energy * 0.08), .clear]),
                center: c1,
                startRadius: 10,
                endRadius: r1
            )
        )

        let c2 = CGPoint(x: w * 0.82 + CGFloat(cos(time * 0.12) * 36), y: h * 0.80 + CGFloat(sin(time * 0.09) * 24))
        let r2 = max(w, h) * 0.48
        ctx.fill(
            Path(ellipseIn: CGRect(x: c2.x - r2, y: c2.y - r2, width: r2 * 2, height: r2 * 2)),
            with: .radialGradient(
                Gradient(colors: [secondaryGlow.opacity(0.16 + energy * 0.05), .clear]),
                center: c2,
                startRadius: 10,
                endRadius: r2
            )
        )

        // 2. Whisper-quiet silk aurora ribbon
        var ribbon = Path()
        let baseY = h * 0.44
        ribbon.move(to: CGPoint(x: 0, y: baseY))
        let steps = 28
        for i in 0...steps {
            let u = Double(i) / Double(steps)
            let x = CGFloat(u) * w
            let wave1 = sin(u * .pi * 2.2 + time * 0.24) * (22.0 + energy * 12.0)
            let wave2 = cos(u * .pi * 3.4 - time * 0.18) * 11.0
            ribbon.addLine(to: CGPoint(x: x, y: baseY + CGFloat(wave1 + wave2)))
        }
        ctx.stroke(
            ribbon,
            with: .linearGradient(
                Gradient(colors: [
                    .clear,
                    primaryGlow.opacity(0.12 + energy * 0.06),
                    secondaryGlow.opacity(0.10 + energy * 0.05),
                    .clear
                ]),
                startPoint: CGPoint(x: 0, y: baseY),
                endPoint: CGPoint(x: w, y: baseY)
            ),
            style: StrokeStyle(lineWidth: 28, lineCap: .round, lineJoin: .round)
        )

        // 3. Delicate diagonal glass light shafts
        for idx in 0..<3 {
            let frac = 0.20 + Double(idx) * 0.30 + sin(time * 0.07 + Double(idx)) * 0.025
            let topX = CGFloat(frac) * w
            var beam = Path()
            beam.move(to: CGPoint(x: topX - 48, y: 0))
            beam.addLine(to: CGPoint(x: topX + 34, y: 0))
            beam.addLine(to: CGPoint(x: topX - 115, y: h))
            beam.addLine(to: CGPoint(x: topX - 210, y: h))
            beam.closeSubpath()
            ctx.fill(
                beam,
                with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.032), Color.white.opacity(0.008), .clear]),
                    startPoint: CGPoint(x: topX, y: 0),
                    endPoint: CGPoint(x: topX - 140, y: h)
                )
            )
        }

        // 4. Fine ambient starlight motes
        for i in 0..<24 {
            let seed = Double(i) * 1.6180339
            let px = CGFloat((seed * 73.13 + time * (0.003 + Double(i % 3) * 0.0015)).truncatingRemainder(dividingBy: 1.0)) * w
            let rawY = (seed * 41.7 + time * (0.005 + Double(i % 4) * 0.0015)).truncatingRemainder(dividingBy: 1.0)
            let py = CGFloat(1.0 - rawY) * h
            let twinkle = 0.35 + 0.65 * (0.5 + 0.5 * sin(time * 1.0 + seed * 9.0))
            let r = CGFloat(0.9 + Double(i % 3) * 0.45)
            let color = (i % 3 == 0 ? VesperTheme.accent : (i % 3 == 1 ? VesperTheme.accentSecondary : Color.white))
            ctx.fill(
                Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)),
                with: .color(color.opacity(0.26 * twinkle))
            )
        }
    }
}

/// Silky click-and-drag Liquid Glass scrubber (inspired by Solstice & Cadence).
public struct LiquidGlassScrubber: View {
    public let value: Double // 0...1
    public let accent: Color
    public let onChange: (Double) -> Void

    @State private var isHovering = false
    @State private var isDragging = false

    public init(value: Double, accent: Color = VesperTheme.accent, onChange: @escaping (Double) -> Void) {
        self.value = value
        self.accent = accent
        self.onChange = onChange
    }

    private var clamped: Double {
        min(1.0, max(0.0, value.isFinite ? value : 0.0))
    }

    public var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let fillW = w * CGFloat(clamped)
            let thumb: CGFloat = (isDragging || isHovering) ? 11 : 8

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 3.5)

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.75), accent, Color.white.opacity(0.95)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(0, fillW), height: 3.5)
                    .shadow(color: accent.opacity(0.60), radius: 4)

                Circle()
                    .fill(Color.white.opacity(0.96))
                    .frame(width: thumb, height: thumb)
                    .shadow(color: accent.opacity(0.65), radius: 4)
                    .offset(x: min(max(0, fillW - thumb / 2), w - thumb))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        isDragging = true
                        onChange(min(1, max(0, Double(g.location.x / w))))
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.14)) {
                    isHovering = hovering
                }
            }
        }
        .frame(height: 18)
    }
}

/// Official Atelier Astra ("Aa") small mark rendered natively in Canvas (from Solstice/Cadence).
public struct AtelierAstraMark: View {
    public var size: CGFloat = 20

    public init(size: CGFloat = 20) {
        self.size = size
    }

    public var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height) / 512.0
            let bgRect = CGRect(x: 0, y: 0, width: sz.width, height: sz.height)
            let bgPath = Path(roundedRect: bgRect, cornerRadius: 96.0 * s)

            ctx.fill(bgPath, with: .color(Color(red: 7.0/255.0, green: 11.0/255.0, blue: 18.0/255.0)))
            ctx.fill(
                bgPath,
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 180.0/255.0, blue: 94.0/255.0).opacity(0.30),
                        Color(red: 79.0/255.0, green: 86.0/255.0, blue: 136.0/255.0).opacity(0.18),
                        .clear
                    ]),
                    center: CGPoint(x: sz.width * 0.15, y: sz.height * 1.05),
                    startRadius: 0,
                    endRadius: sz.width * 0.95
                )
            )
            ctx.fill(
                bgPath,
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 63.0/255.0, green: 242.0/255.0, blue: 1.0).opacity(0.14),
                        .clear
                    ]),
                    center: CGPoint(x: sz.width * 0.85, y: sz.height * 0.05),
                    startRadius: 0,
                    endRadius: sz.width * 0.80
                )
            )

            var inner = ctx
            inner.scaleBy(x: s, y: s)
            inner.translateBy(x: -32, y: -18)
            inner.scaleBy(x: 1.06, y: 1.06)

            var aPath = Path()
            aPath.move(to: CGPoint(x: 108, y: 392))
            aPath.addLine(to: CGPoint(x: 196, y: 124))
            aPath.addLine(to: CGPoint(x: 284, y: 392))
            inner.stroke(
                aPath,
                with: .color(VesperTheme.mist),
                style: StrokeStyle(lineWidth: 58, lineCap: .round, lineJoin: .round)
            )

            var star = Path()
            star.move(to: CGPoint(x: 196, y: 254))
            star.addQuadCurve(to: CGPoint(x: 236, y: 294), control: CGPoint(x: 204.8, y: 285.2))
            star.addQuadCurve(to: CGPoint(x: 196, y: 334), control: CGPoint(x: 204.8, y: 302.8))
            star.addQuadCurve(to: CGPoint(x: 156, y: 294), control: CGPoint(x: 187.2, y: 302.8))
            star.addQuadCurve(to: CGPoint(x: 196, y: 254), control: CGPoint(x: 187.2, y: 285.2))
            star.closeSubpath()
            inner.fill(star, with: .color(VesperTheme.accent))

            let circleRect = CGRect(x: 374 - 54, y: 338 - 54, width: 108, height: 108)
            inner.stroke(Path(ellipseIn: circleRect), with: .color(VesperTheme.accentSecondary), lineWidth: 47.6)

            var stem = Path()
            stem.move(to: CGPoint(x: 428, y: 266))
            stem.addLine(to: CGPoint(x: 428, y: 392))
            inner.stroke(stem, with: .color(VesperTheme.accentSecondary), style: StrokeStyle(lineWidth: 47.6, lineCap: .round))
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: size * (96.0 / 512.0), style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
        )
    }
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
    public let showVinylGlint: Bool

    public init(seed: String, size: CGFloat = 44, cornerRadius: CGFloat = 10, showVinylGlint: Bool = false) {
        self.seed = seed
        self.size = size
        self.cornerRadius = cornerRadius
        self.showVinylGlint = showVinylGlint
    }

    public var body: some View {
        let colors = VesperTheme.palette(for: seed)
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            if showVinylGlint {
                Circle()
                    .stroke(Color.white.opacity(0.11), lineWidth: max(1, size * 0.014))
                    .frame(width: size * 0.80, height: size * 0.80)
                Circle()
                    .stroke(Color.white.opacity(0.08), lineWidth: max(1, size * 0.011))
                    .frame(width: size * 0.56, height: size * 0.56)
                Circle()
                    .stroke(Color.white.opacity(0.06), lineWidth: max(1, size * 0.009))
                    .frame(width: size * 0.34, height: size * 0.34)
            }
            LinearGradient(
                colors: [Color.white.opacity(0.26), Color.clear, Color.black.opacity(0.26)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "waveform")
                .font(.system(size: size * 0.32, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.38), Color.white.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.95
                )
        )
        .shadow(color: colors.last?.opacity(0.28) ?? .black.opacity(0.35), radius: size > 80 ? 18 : 6, y: size > 80 ? 8 : 3)
    }
}

public struct EqualizerGlyph: View {
    public let isPlaying: Bool

    public var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            Capsule().fill(VesperTheme.accent).frame(width: 2.5, height: isPlaying ? 12 : 5)
            Capsule().fill(VesperTheme.accent).frame(width: 2.5, height: isPlaying ? 16 : 8)
            Capsule().fill(VesperTheme.accentSecondary).frame(width: 2.5, height: isPlaying ? 9 : 4)
        }
        .frame(width: 14, height: 16, alignment: .bottom)
    }
}

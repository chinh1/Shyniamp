import SwiftUI

/// Exact port of VisualizationView.java — 5 mesmerizing Canvas visualizer modes
/// driven by VizEngine's 40-band log-spaced FFT spectrum.
enum VisualizerMode: String, CaseIterable, Identifiable {
    case bars = "bars"
    case aurora = "aurora"
    case galaxy = "galaxy"
    case circle = "circle"
    case firefly = "firefly"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .aurora: return "오로라"
        case .bars: return "막대"
        case .galaxy: return "갤럭시"
        case .circle: return "원형"
        case .firefly: return "반딧불"
        }
    }
}

struct VisualizationView: View {
    let mode: VisualizerMode
    let isPlaying: Bool

    @State private var model = VizCanvasState()

    var body: some View {
        TimelineView(.animation(paused: !isPlaying)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let frame = VizEngine.shared.step(isPlaying: isPlaying, time: t)
                let w = size.width
                let h = size.height
                guard w > 10 && h > 10 else { return }

                switch mode {
                case .bars:
                    drawBarsAndParticles(context: &context, size: size, bands: frame.bands, beat: frame.beat, t: t)
                case .aurora:
                    drawAurora(context: &context, size: size, bands: frame.bands, t: t)
                case .galaxy:
                    drawGalaxy(context: &context, size: size, bands: frame.bands, t: t)
                case .circle:
                    drawCircleDots(context: &context, size: size, bands: frame.bands, t: t)
                case .firefly:
                    drawFireflies(context: &context, size: size, bands: frame.bands, t: t)
                }
            }
        }
    }

    // MARK: 1. BARS (40 rounded bars + up to 160 rising beat-triggered particles)

    private func drawBarsAndParticles(context: inout GraphicsContext, size: CGSize, bands: [Float], beat: Bool, t: TimeInterval) {
        let w = size.width
        let h = size.height
        let count = bands.count
        let gap: CGFloat = 3
        let barW = max(2, (w - gap * CGFloat(count - 1)) / CGFloat(count))
        let pal = ShyniTheme.activePreset.palette
        let c1 = (
            r: Double((pal.accentDark >> 16) & 0xFF) / 255.0,
            g: Double((pal.accentDark >> 8) & 0xFF) / 255.0,
            b: Double(pal.accentDark & 0xFF) / 255.0
        )
        let c2 = (
            r: Double((pal.vizSecondaryHex >> 16) & 0xFF) / 255.0,
            g: Double((pal.vizSecondaryHex >> 8) & 0xFF) / 255.0,
            b: Double(pal.vizSecondaryHex & 0xFF) / 255.0
        )

        for i in 0..<count {
            let f = CGFloat(i) / CGFloat(max(1, count - 1))
            let col = Color(
                red: c1.r + (c2.r - c1.r) * Double(f),
                green: c1.g + (c2.g - c1.g) * Double(f),
                blue: c1.b + (c2.b - c1.b) * Double(f)
            )
            let amp = CGFloat(bands[i])
            let barH = max(4, amp * h * 0.62)
            let x = CGFloat(i) * (barW + gap)
            let rect = CGRect(x: x, y: h - barH, width: barW, height: barH)
            context.fill(Path(roundedRect: rect, cornerRadius: barW / 2), with: .color(col.opacity(0.76)))
        }

        // Update particles
        if beat {
            let spawnCount = min(14, 160 - model.particles.count)
            for _ in 0..<max(0, spawnCount) {
                let x = CGFloat.random(in: 0...w)
                let vx = CGFloat.random(in: -0.9...0.9)
                let vy = -CGFloat.random(in: 1.5...4.2)
                let r = CGFloat.random(in: 2.0...4.8)
                let f = x / w
                let col = Color(
                    red: c1.r + (c2.r - c1.r) * Double(f),
                    green: c1.g + (c2.g - c1.g) * Double(f),
                    blue: c1.b + (c2.b - c1.b) * Double(f)
                )
                model.particles.append(.init(x: x, y: h - CGFloat.random(in: 10...40), vx: vx, vy: vy, life: 1.0, radius: r, color: col))
            }
        }
        model.particles = model.particles.compactMap { p in
            var np = p
            np.x += np.vx
            np.y += np.vy
            np.vy *= 0.985
            np.life -= 0.018
            return np.life > 0 && np.y > 0 ? np : nil
        }
        for p in model.particles {
            let rect = CGRect(x: p.x - p.radius, y: p.y - p.radius, width: p.radius * 2, height: p.radius * 2)
            context.fill(Path(ellipseIn: rect), with: .color(p.color.opacity(p.life * 0.85)))
        }
    }

    // MARK: 2. AURORA (4 layered sine waves, 48 segments)

    private func drawAurora(context: inout GraphicsContext, size: CGSize, bands: [Float], t: TimeInterval) {
        let w = size.width
        let h = size.height
        let palette: [Color] = [
            Color(hex: 0xE5A00D),
            Color(hex: 0xFF6B4A),
            Color(hex: 0x2EC4B6),
            Color(hex: 0x7B61FF)
        ]
        let bass = Double((0..<8).reduce(0) { $0 + bands[$1] } / 8)
        let mid = Double((8..<24).reduce(0) { $0 + bands[$1] } / 16)
        let treble = Double((24..<40).reduce(0) { $0 + bands[$1] } / 16)
        let energies = [bass, (bass + mid) * 0.5, mid, treble]

        for layer in 0..<4 {
            let energy = energies[layer]
            let phase = t * (0.9 + Double(layer) * 0.32) + Double(layer) * 1.4
            let baseY = h * (0.38 + CGFloat(layer) * 0.11)
            let amp = h * CGFloat(0.08 + energy * 0.19)
            var path = Path()
            let segs = 48
            path.move(to: CGPoint(x: 0, y: h))
            for i in 0...segs {
                let frac = Double(i) / Double(segs)
                let x = CGFloat(frac) * w
                let env = sin(frac * .pi)
                let yVal = sin(frac * .pi * (2.5 + Double(layer) * 0.6) + phase) * 0.65
                    + cos(frac * .pi * 5.0 - phase * 0.7) * 0.35
                let y = baseY + CGFloat(yVal * env) * amp
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: w, y: h))
            path.closeSubpath()

            let grad = Gradient(colors: [palette[layer].opacity(0.46), palette[layer].opacity(0.04)])
            context.fill(path, with: .linearGradient(grad, startPoint: CGPoint(x: w / 2, y: baseY - amp), endPoint: CGPoint(x: w / 2, y: h)))
        }
    }

    // MARK: 3. GALAXY (460 spiral stars in 3 arms + 26 twinkling cross sparkles)

    private func drawGalaxy(context: inout GraphicsContext, size: CGSize, bands: [Float], t: TimeInterval) {
        let cx = size.width / 2
        let cy = size.height / 2
        let maxR = min(cx, cy) * 0.94
        let bass = CGFloat((0..<6).reduce(0) { $0 + bands[$1] } / 6)
        let high = CGFloat((26..<40).reduce(0) { $0 + bands[$1] } / 14)

        // Core glow
        let glowR = maxR * (0.34 + bass * 0.18)
        let coreGrad = Gradient(colors: [Color(hex: 0x3A86FF).opacity(0.48), Color(hex: 0x7B61FF).opacity(0.18), .clear])
        context.fill(
            Path(ellipseIn: CGRect(x: cx - glowR, y: cy - glowR, width: glowR * 2, height: glowR * 2)),
            with: .radialGradient(coreGrad, center: CGPoint(x: cx, y: cy), startRadius: 2, endRadius: glowR)
        )

        let palette: [Color] = [
            Color(hex: 0x2EC4B6),
            Color(hex: 0x3A86FF),
            Color(hex: 0x7B61FF),
            Color(hex: 0xFF5DA2)
        ]

        // 460 spiral stars across 3 arms
        let starCount = 460
        let rot = t * 0.22
        for i in 0..<starCount {
            let arm = i % 3
            let f = CGFloat(i) / CGFloat(starCount)
            let jitter = sin(Double(i) * 12.9898) * 0.32
            let angle = Double(arm) * (.pi * 2.0 / 3.0) + Double(f) * 5.2 + rot + jitter
            let bandVal = CGFloat(bands[i % bands.count])
            let r = maxR * (0.06 + f * (0.82 + bandVal * 0.18 + bass * 0.08))
            let x = cx + cos(angle) * r
            let y = cy + sin(angle) * r
            let sr: CGFloat = 0.8 + (f * 1.4) + bandVal * 1.1
            let col = palette[i % palette.count].opacity(Double(0.32 + (1 - f) * 0.55))
            context.fill(Path(ellipseIn: CGRect(x: x - sr, y: y - sr, width: sr * 2, height: sr * 2)), with: .color(col))
        }

        // 26 twinkling cross sparkles
        for i in 0..<26 {
            let angle = Double(i) * 2.39996 + rot * 0.4
            let dist = maxR * CGFloat(0.22 + (Double(i) / 26.0) * 0.72)
            let x = cx + cos(angle) * dist
            let y = cy + sin(angle) * dist
            let twinkle = CGFloat(sin(t * (2.5 + Double(i % 5) * 0.7) + Double(i)) * 0.5 + 0.5)
            let len = (3.5 + high * 6.5) * twinkle
            var p = Path()
            p.move(to: CGPoint(x: x - len, y: y))
            p.addLine(to: CGPoint(x: x + len, y: y))
            p.move(to: CGPoint(x: x, y: y - len))
            p.addLine(to: CGPoint(x: x, y: y + len))
            context.stroke(p, with: .color(.white.opacity(Double(0.35 + twinkle * 0.65))), lineWidth: 1.2)
        }
    }

    // MARK: 4. CIRCLE (Dot-matrix radial ring: 72 spokes x 8 concentric dots)

    private func drawCircleDots(context: inout GraphicsContext, size: CGSize, bands: [Float], t: TimeInterval) {
        let cx = size.width / 2
        let cy = size.height / 2
        let maxR = min(cx, cy) * 0.90
        let innerR = maxR * 0.24
        let ringColors: [Color] = [
            Color(hex: 0x12D6C8),
            Color(hex: 0x57E389),
            Color(hex: 0xB8E356),
            Color(hex: 0xF2D13D),
            Color(hex: 0xFFA62B),
            Color(hex: 0xFF7A45),
            Color(hex: 0xFF5D5D),
            Color(hex: 0xFF5DA2)
        ]

        let spokes = 72
        let rings = 8
        let rot = t * 0.14
        let bass = CGFloat((0..<6).reduce(0) { $0 + bands[$1] } / 6)

        // Pulsing center dot
        let centerR = innerR * (0.28 + bass * 0.22)
        context.fill(
            Path(ellipseIn: CGRect(x: cx - centerR, y: cy - centerR, width: centerR * 2, height: centerR * 2)),
            with: .color(.white.opacity(0.85))
        )

        for s in 0..<spokes {
            let symIdx = s < spokes / 2 ? s : (spokes - 1 - s)
            let bIdx = min(bands.count - 1, Int(Double(symIdx) / Double(spokes / 2) * Double(bands.count)))
            let level = bands[bIdx]
            let litRings = max(1, Int((level * Float(rings)).rounded()))
            let angle = Double(s) / Double(spokes) * (.pi * 2) + rot

            for r in 0..<rings {
                let rad = innerR + (maxR - innerR) * CGFloat(r) / CGFloat(rings - 1)
                let x = cx + cos(angle) * rad
                let y = cy + sin(angle) * rad
                let dotR: CGFloat = r < litRings ? 3.2 : 1.7
                let alpha: Double = r < litRings ? 0.92 : 0.16
                context.fill(
                    Path(ellipseIn: CGRect(x: x - dotR, y: y - dotR, width: dotR * 2, height: dotR * 2)),
                    with: .color(ringColors[r].opacity(alpha))
                )
            }
        }
    }

    // MARK: 5. FIREFLY (110 drifting glowing orbs, 3 concentric circles)

    private func drawFireflies(context: inout GraphicsContext, size: CGSize, bands: [Float], t: TimeInterval) {
        let w = size.width
        let h = size.height
        let palette: [Color] = [
            Color(hex: 0x2EC4B6),
            Color(hex: 0x57E389),
            Color(hex: 0xB8E356),
            Color(hex: 0x3AD6A5)
        ]
        let count = 110
        for i in 0..<count {
            let seed = Double(i) * 1.6180339
            let fx = (sin(t * (0.18 + Double(i % 7) * 0.04) + seed * 5.0) * 0.44 + 0.5)
            let fy = (cos(t * (0.14 + Double(i % 5) * 0.05) + seed * 3.7) * 0.44 + 0.5)
            let x = CGFloat(fx) * w
            let y = CGFloat(fy) * h
            let energy = CGFloat(bands[i % bands.count])
            let pulse = CGFloat(sin(t * (1.8 + Double(i % 9) * 0.35) + seed) * 0.4 + 0.6)
            let baseR = (2.5 + CGFloat(i % 4) * 1.1) * (0.7 + energy * 0.8) * pulse
            let col = palette[i % palette.count]

            // Outer halo
            let r3 = baseR * 3.2
            context.fill(Path(ellipseIn: CGRect(x: x - r3, y: y - r3, width: r3 * 2, height: r3 * 2)), with: .color(col.opacity(0.11)))
            // Mid glow
            let r2 = baseR * 1.7
            context.fill(Path(ellipseIn: CGRect(x: x - r2, y: y - r2, width: r2 * 2, height: r2 * 2)), with: .color(col.opacity(0.32)))
            // Warm white core
            let r1 = baseR * 0.65
            context.fill(Path(ellipseIn: CGRect(x: x - r1, y: y - r1, width: r1 * 2, height: r1 * 2)), with: .color(Color(hex: 0xFFFFE8).opacity(0.9)))
        }
    }
}

private final class VizCanvasState {
    struct Particle {
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var life: Double
        var radius: CGFloat
        var color: Color
    }
    var particles: [Particle] = []
}

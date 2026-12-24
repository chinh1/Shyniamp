import SwiftUI

/// Smoothly scrolling marquee text for long track titles/artists (matches Android marquee behavior).
struct MarqueeText: View {
    let text: String
    var font: Font = .system(size: 14, weight: .semibold)
    var color: Color = ShyniTheme.text
    var speed: Double = 32

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var animate = false

    private var needsScroll: Bool {
        textWidth > containerWidth + 4 && containerWidth > 0
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Text(text)
                    .font(font)
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .background(
                        GeometryReader { tg in
                            Color.clear
                                .onAppear { textWidth = tg.size.width; containerWidth = w; restart() }
                                .onChange(of: text) { _, _ in
                                    textWidth = tg.size.width
                                    containerWidth = w
                                    restart()
                                }
                        }
                    )
                    .offset(x: needsScroll && animate ? -(textWidth - w + 16) : 0)
                    .animation(
                        needsScroll && animate
                            ? .linear(duration: max(3.0, Double(textWidth - w + 16) / speed)).delay(1.8).repeatForever(autoreverses: true)
                            : .default,
                        value: animate
                    )
            }
            .frame(width: w, alignment: .leading)
            .clipped()
            .onChange(of: w) { _, newW in
                containerWidth = newW
                restart()
            }
        }
        .frame(height: 20)
    }

    private func restart() {
        animate = false
        guard needsScroll else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            animate = true
        }
    }
}

/// Animated 3-bar mini equalizer indicator (matches EqView.java: 900ms phase loop).
struct MiniEqBarsView: View {
    let isPlaying: Bool
    var color: Color = ShyniTheme.accent
    var barWidth: CGFloat = 3
    var height: CGFloat = 14

    var body: some View {
        TimelineView(.animation(paused: !isPlaying)) { timeline in
            let t = isPlaying ? timeline.date.timeIntervalSinceReferenceDate * (.pi * 2 / 0.9) : 0
            HStack(alignment: .bottom, spacing: 2.5) {
                ForEach(0..<3, id: \.self) { i in
                    let hFrac: CGFloat = isPlaying
                        ? CGFloat(abs(sin(t + Double(i) * 1.1)) * 0.65 + 0.35)
                        : 0.4
                    RoundedRectangle(cornerRadius: barWidth / 2)
                        .fill(color)
                        .frame(width: barWidth, height: max(3, height * hFrac))
                }
            }
            .frame(height: height, alignment: .bottom)
        }
    }
}

/// Loading shimmer placeholder matching ShimmerDrawable.
struct ShimmerView: View {
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            LinearGradient(
                colors: [
                    Color.primary.opacity(0.06),
                    Color.primary.opacity(0.14),
                    Color.primary.opacity(0.06)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: w * 2)
            .offset(x: phase * w)
            .onAppear {
                withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) {
                    phase = 0.5
                }
            }
        }
        .clipped()
    }
}

/// Rotating arc ring overlay matching SpinnerRingDrawable.
struct SpinnerRingView: View {
    var color: Color = ShyniTheme.accent
    var lineWidth: CGFloat = 3
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.08, to: 0.72)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
    }
}

/// Crisp letter tile fallback matching LetterTileDrawable.
struct LetterTileView: View {
    let title: String
    var fontSize: CGFloat = 24
    var cornerRadius: CGFloat = ShyniTheme.coverCorner

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(ArtworkPalette.tileColor(for: title))
            Text(ArtworkPalette.tileInitial(for: title))
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.88))
        }
    }
}

/// Sleek toast banner overlay.
struct ToastBannerView: View {
    let message: String
    var isError: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? ShyniTheme.error : ShyniTheme.accent)
                .font(.system(size: 15, weight: .semibold))
            Text(message)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(ShyniTheme.text)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(ShyniTheme.hairline.opacity(0.7), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.22), radius: 14, y: 6)
    }
}

/// Global lightweight toast controller.
@Observable
final class ToastCenter {
    static let shared = ToastCenter()
    var message: String? = nil
    var isError: Bool = false
    private var dismissWork: DispatchWorkItem?

    func show(_ text: String, isError: Bool = false, duration: TimeInterval = 2.4) {
        DispatchQueue.main.async {
            self.dismissWork?.cancel()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                self.message = text
                self.isError = isError
            }
            let work = DispatchWorkItem { [weak self] in
                withAnimation(.easeOut(duration: 0.25)) {
                    self?.message = nil
                }
            }
            self.dismissWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }
}

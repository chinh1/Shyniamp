import SwiftUI
import UIKit

enum ShyniTheme {
    // Exact Shyniamp color tokens (Light / Dark)
    static let accent = Color(hex: 0xE5A00D)
    static let eqActiveBlue = Color(hex: 0x2E7CF6)

    static let accentDim = Color.adaptive(light: 0xB57E08, dark: 0xE5A00D)
    static let bg = Color.adaptive(light: 0xFFFFFF, dark: 0x0E0E12)
    static let bgSoft = Color.adaptive(light: 0xF7F7F9, dark: 0x17171D)
    static let surface = Color.adaptive(light: 0xF2F2F5, dark: 0x17171D)
    static let card = Color.adaptive(light: 0xEDEDF1, dark: 0x1E1E26)
    static let hairline = Color.adaptive(light: 0xE2E2E8, dark: 0x26262E)
    static let text = Color.adaptive(light: 0x111116, dark: 0xF5F5F7)
    static let text2 = Color.adaptive(light: 0x6E6E78, dark: 0x9A9AA3)
    static let tabInactive = Color.adaptive(light: 0x8A8A94, dark: 0x77777F)
    static let error = Color.adaptive(light: 0xD64545, dark: 0xFF6B6B)
    static let popup = Color.adaptive(light: 0xEDEDF1, dark: 0x2B2B36)
    static let popupBorder = Color.adaptive(light: 0xC6C6D0, dark: 0x484858)
    static let eqPanel = Color.adaptive(light: 0xFFFFFF, dark: 0x2B2B36)
    static let eqPill = Color.adaptive(light: 0xD9D9E2, dark: 0x3A3A46)
    static let eqThumb = Color.adaptive(light: 0xD9D9E2, dark: 0x3A3A46)

    static let coverCorner: CGFloat = 10
    static let cardCorner: CGFloat = 12
    static let miniPlayerCorner: CGFloat = 16
}

struct NpColors {
    let isLight: Bool

    var title: Color { isLight ? Color(hex: 0x141419) : .white }
    var lyricsCurrent: Color { title }
    var rowTitle: Color { title }
    var artist: Color { isLight ? Color(hex: 0x141419, alpha: 0.85) : Color(hex: 0xEDEDF2) }
    var album: Color { isLight ? Color(hex: 0x141419, alpha: 0.65) : Color.white.opacity(0.60) }
    var meta: Color { isLight ? Color(hex: 0x141419, alpha: 0.65) : Color.white.opacity(0.70) }
    var rowSub: Color { meta }
    var time: Color { isLight ? Color(hex: 0x141419, alpha: 0.85) : Color.white.opacity(0.85) }
    var error: Color { isLight ? Color(hex: 0xC62F2F) : Color(hex: 0xFF9E99) }
    var handle: Color { isLight ? Color(hex: 0x141419, alpha: 0.55) : Color.white.opacity(0.55) }
    var iconDim: Color { handle }
    var seekRest: Color { isLight ? Color(hex: 0x141419, alpha: 0.35) : Color.white.opacity(0.35) }
    var btnOffText: Color { isLight ? Color(hex: 0x141419, alpha: 0.60) : Color.white.opacity(0.85) }
    var lyricsOther: Color { isLight ? Color(hex: 0x141419, alpha: 0.65) : Color.white.opacity(0.65) }
    var rowTitlePast: Color { isLight ? Color(hex: 0x141419, alpha: 0.80) : Color.white.opacity(0.80) }
    var rowSubPast: Color { isLight ? Color(hex: 0x141419, alpha: 0.60) : Color.white.opacity(0.60) }
    var header: Color { rowSubPast }
    var pillBg: Color { isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14) }
    var hairline: Color { isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.14) }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: 1.0
            )
        })
    }
}

enum Haptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

func formatDurationMs(_ ms: Int64) -> String {
    guard ms > 0 else { return "0:00" }
    let totalSec = ms / 1000
    let hours = totalSec / 3600
    let mins = (totalSec % 3600) / 60
    let secs = totalSec % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, mins, secs)
    }
    return String(format: "%d:%02d", mins, secs)
}

func formatBytes(_ bytes: Int64) -> String {
    let f = ByteCountFormatter()
    f.countStyle = .file
    return f.string(fromByteCount: max(0, bytes))
}

func radioToastText(titles: [String]) -> String {
    guard let first = titles.first else { return "연관곡을 대기열에 추가했습니다" }
    let short = first.count > 20 ? String(first.prefix(20)) + "…" : first
    if titles.count <= 1 {
        return "연관곡 '\(short)'을(를) 대기열에 추가했습니다"
    }
    return "연관곡 '\(short)' 외 \(titles.count - 1)곡을 대기열에 추가했습니다"
}

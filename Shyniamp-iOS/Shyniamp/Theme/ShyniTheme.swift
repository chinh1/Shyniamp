import SwiftUI
import UIKit

/// Iconic music-app inspired visual themes paired independently with Dark / Light / System mode.
enum AppThemePreset: String, CaseIterable, Identifiable {
    case shyniamp = "shyniamp"
    case apple = "apple"
    case spotify = "spotify"
    case tidal = "tidal"
    case youtube = "youtube"
    case midnight = "midnight"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .shyniamp: return "샤이니 앰버"
        case .apple: return "애플 뮤직"
        case .spotify: return "스포티파이"
        case .tidal: return "타이달 HiFi"
        case .youtube: return "유튜브 뮤직"
        case .midnight: return "미드나잇 퍼플"
        }
    }

    var subtitle: String {
        switch self {
        case .shyniamp: return "클래식 앰버 골드"
        case .apple: return "OLED 블랙 · 크림슨"
        case .spotify: return "딥 차콜 · 그린"
        case .tidal: return "OLED 블랙 · 시안"
        case .youtube: return "다크 · 비비드 레드"
        case .midnight: return "딥 인디고 · 바이올렛"
        }
    }

    var palette: ThemePalette {
        switch self {
        case .shyniamp:
            return ThemePalette(
                accentLight: 0x9E6900, accentDark: 0xE5A00D,
                accentDimLight: 0x7A5100, accentDimDark: 0xF2B830,
                onAccentLight: 0xFFFFFF, onAccentDark: 0x000000,
                bgLight: 0xFFFFFF, bgDark: 0x0E0E12,
                bgSoftLight: 0xF7F7F9, bgSoftDark: 0x17171D,
                surfaceLight: 0xF2F2F5, surfaceDark: 0x17171D,
                cardLight: 0xEDEDF1, cardDark: 0x1E1E26,
                hairlineLight: 0xE2E2E8, hairlineDark: 0x26262E,
                textLight: 0x111116, textDark: 0xF5F5F7,
                text2Light: 0x5E5E68, text2Dark: 0x9A9AA3,
                tabInactiveLight: 0x4E4E58, tabInactiveDark: 0xA8A8B4,
                popupLight: 0xEDEDF1, popupDark: 0x2B2B36,
                popupBorderLight: 0xC6C6D0, popupBorderDark: 0x484858,
                eqPanelLight: 0xFFFFFF, eqPanelDark: 0x2B2B36,
                eqPillLight: 0xD9D9E2, eqPillDark: 0x3A3A46,
                eqActiveHex: 0x2E7CF6,
                vizSecondaryHex: 0x2EC4B6
            )
        case .apple:
            return ThemePalette(
                accentLight: 0xD41E3A, accentDark: 0xFA2D48,
                accentDimLight: 0xB0162E, accentDimDark: 0xFF4F67,
                onAccentLight: 0xFFFFFF, onAccentDark: 0x000000,
                bgLight: 0xFFFFFF, bgDark: 0x000000,
                bgSoftLight: 0xF5F5F7, bgSoftDark: 0x0C0C0E,
                surfaceLight: 0xF2F2F7, surfaceDark: 0x141416,
                cardLight: 0xF2F2F7, cardDark: 0x1C1C1E,
                hairlineLight: 0xE5E5EA, hairlineDark: 0x2C2C2E,
                textLight: 0x000000, textDark: 0xFFFFFF,
                text2Light: 0x626268, text2Dark: 0x98989F,
                tabInactiveLight: 0x52525B, tabInactiveDark: 0xAEAEB8,
                popupLight: 0xF2F2F7, popupDark: 0x1C1C1E,
                popupBorderLight: 0xD1D1D6, popupBorderDark: 0x3A3A3C,
                eqPanelLight: 0xFFFFFF, eqPanelDark: 0x1C1C1E,
                eqPillLight: 0xE5E5EA, eqPillDark: 0x2C2C2E,
                eqActiveHex: 0xFA2D48,
                vizSecondaryHex: 0xFF6B8A
            )
        case .spotify:
            return ThemePalette(
                accentLight: 0x0E7C36, accentDark: 0x1DB954,
                accentDimLight: 0x0A5E29, accentDimDark: 0x1ED760,
                onAccentLight: 0xFFFFFF, onAccentDark: 0x000000,
                bgLight: 0xFFFFFF, bgDark: 0x121212,
                bgSoftLight: 0xF4F9F6, bgSoftDark: 0x181818,
                surfaceLight: 0xEEF5F0, surfaceDark: 0x181818,
                cardLight: 0xE7F0EA, cardDark: 0x242424,
                hairlineLight: 0xD6E3DA, hairlineDark: 0x333333,
                textLight: 0x121212, textDark: 0xFFFFFF,
                text2Light: 0x56605A, text2Dark: 0xB3B3B3,
                tabInactiveLight: 0x455249, tabInactiveDark: 0xA8B0AA,
                popupLight: 0xEEF5F0, popupDark: 0x282828,
                popupBorderLight: 0xC6D6CB, popupBorderDark: 0x444444,
                eqPanelLight: 0xFFFFFF, eqPanelDark: 0x242424,
                eqPillLight: 0xD6E3DA, eqPillDark: 0x3A3A3A,
                eqActiveHex: 0x1DB954,
                vizSecondaryHex: 0x62E88E
            )
        case .tidal:
            return ThemePalette(
                accentLight: 0x006F7A, accentDark: 0x00E5E5,
                accentDimLight: 0x00545C, accentDimDark: 0x00FFFF,
                onAccentLight: 0xFFFFFF, onAccentDark: 0x000000,
                bgLight: 0xF7FAFC, bgDark: 0x000000,
                bgSoftLight: 0xEDF4F7, bgSoftDark: 0x0A0E12,
                surfaceLight: 0xE8F1F5, surfaceDark: 0x0F1419,
                cardLight: 0xE1EDF2, cardDark: 0x161D24,
                hairlineLight: 0xCBDCE3, hairlineDark: 0x24303B,
                textLight: 0x0C141A, textDark: 0xF2F9FA,
                text2Light: 0x4F616D, text2Dark: 0x8AA0AD,
                tabInactiveLight: 0x465A66, tabInactiveDark: 0x9BB0BC,
                popupLight: 0xE8F1F5, popupDark: 0x161D24,
                popupBorderLight: 0xBFD3DC, popupBorderDark: 0x2D3C4A,
                eqPanelLight: 0xFFFFFF, eqPanelDark: 0x161D24,
                eqPillLight: 0xD1E2E9, eqPillDark: 0x23303B,
                eqActiveHex: 0x00E5E5,
                vizSecondaryHex: 0x3A86FF
            )
        case .youtube:
            return ThemePalette(
                accentLight: 0xD60028, accentDark: 0xFF335C,
                accentDimLight: 0xB00021, accentDimDark: 0xFF5C7D,
                onAccentLight: 0xFFFFFF, onAccentDark: 0x000000,
                bgLight: 0xFFFFFF, bgDark: 0x030303,
                bgSoftLight: 0xF7F7F7, bgSoftDark: 0x0F0F0F,
                surfaceLight: 0xF2F2F2, surfaceDark: 0x121212,
                cardLight: 0xECECEC, cardDark: 0x212121,
                hairlineLight: 0xE0E0E0, hairlineDark: 0x2F2F2F,
                textLight: 0x0F0F0F, textDark: 0xFFFFFF,
                text2Light: 0x5A5A5A, text2Dark: 0xAAAAAA,
                tabInactiveLight: 0x4E4E4E, tabInactiveDark: 0xA8A8A8,
                popupLight: 0xF2F2F2, popupDark: 0x212121,
                popupBorderLight: 0xCFCFCF, popupBorderDark: 0x3D3D3D,
                eqPanelLight: 0xFFFFFF, eqPanelDark: 0x212121,
                eqPillLight: 0xDDDDDD, eqPillDark: 0x353535,
                eqActiveHex: 0xFF0033,
                vizSecondaryHex: 0xFF8A3D
            )
        case .midnight:
            return ThemePalette(
                accentLight: 0x7C3AED, accentDark: 0xA78BFA,
                accentDimLight: 0x6D28D9, accentDimDark: 0xC4B5FD,
                onAccentLight: 0xFFFFFF, onAccentDark: 0x000000,
                bgLight: 0xFAF8FF, bgDark: 0x0B0816,
                bgSoftLight: 0xF3EEFF, bgSoftDark: 0x120E24,
                surfaceLight: 0xEFEAFF, surfaceDark: 0x15102A,
                cardLight: 0xE9E2FC, cardDark: 0x1F183B,
                hairlineLight: 0xD9CEF7, hairlineDark: 0x2E2452,
                textLight: 0x18122B, textDark: 0xF5F2FF,
                text2Light: 0x5E537C, text2Dark: 0x9F93C2,
                tabInactiveLight: 0x524870, tabInactiveDark: 0xACA0CF,
                popupLight: 0xEFEAFF, popupDark: 0x211940,
                popupBorderLight: 0xC8BBEB, popupBorderDark: 0x3E316E,
                eqPanelLight: 0xFFFFFF, eqPanelDark: 0x1F183B,
                eqPillLight: 0xDED4F7, eqPillDark: 0x33285E,
                eqActiveHex: 0xA78BFA,
                vizSecondaryHex: 0xFF5DA2
            )
        }
    }
}

struct ThemePalette {
    let accentLight: UInt32
    let accentDark: UInt32
    let accentDimLight: UInt32
    let accentDimDark: UInt32
    let onAccentLight: UInt32
    let onAccentDark: UInt32
    let bgLight: UInt32
    let bgDark: UInt32
    let bgSoftLight: UInt32
    let bgSoftDark: UInt32
    let surfaceLight: UInt32
    let surfaceDark: UInt32
    let cardLight: UInt32
    let cardDark: UInt32
    let hairlineLight: UInt32
    let hairlineDark: UInt32
    let textLight: UInt32
    let textDark: UInt32
    let text2Light: UInt32
    let text2Dark: UInt32
    let tabInactiveLight: UInt32
    let tabInactiveDark: UInt32
    let popupLight: UInt32
    let popupDark: UInt32
    let popupBorderLight: UInt32
    let popupBorderDark: UInt32
    let eqPanelLight: UInt32
    let eqPanelDark: UInt32
    let eqPillLight: UInt32
    let eqPillDark: UInt32
    let eqActiveHex: UInt32
    let vizSecondaryHex: UInt32
}

/// Reactive theme token accessor: reading `PrefsStore.shared.themePreset` synchronously
/// inside each getter ensures SwiftUI Observation refreshes every view live with zero navigation reset.
enum ShyniTheme {
    static var activePreset: AppThemePreset {
        AppThemePreset(rawValue: PrefsStore.shared.themePreset) ?? .shyniamp
    }
    private static var p: ThemePalette { activePreset.palette }

    static var accent: Color {
        let pal = p
        return Color.adaptive(light: pal.accentLight, dark: pal.accentDark)
    }
    static var onAccent: Color {
        let pal = p
        return Color.adaptive(light: pal.onAccentLight, dark: pal.onAccentDark)
    }
    static var eqActiveBlue: Color { Color(hex: p.eqActiveHex) }
    static var vizSecondary: Color { Color(hex: p.vizSecondaryHex) }

    static var accentDim: Color {
        let pal = p
        return Color.adaptive(light: pal.accentDimLight, dark: pal.accentDimDark)
    }
    static var bg: Color {
        let pal = p
        return Color.adaptive(light: pal.bgLight, dark: pal.bgDark)
    }
    static var bgSoft: Color {
        let pal = p
        return Color.adaptive(light: pal.bgSoftLight, dark: pal.bgSoftDark)
    }
    static var surface: Color {
        let pal = p
        return Color.adaptive(light: pal.surfaceLight, dark: pal.surfaceDark)
    }
    static var card: Color {
        let pal = p
        return Color.adaptive(light: pal.cardLight, dark: pal.cardDark)
    }
    static var hairline: Color {
        let pal = p
        return Color.adaptive(light: pal.hairlineLight, dark: pal.hairlineDark)
    }
    static var text: Color {
        let pal = p
        return Color.adaptive(light: pal.textLight, dark: pal.textDark)
    }
    static var text2: Color {
        let pal = p
        return Color.adaptive(light: pal.text2Light, dark: pal.text2Dark)
    }
    static var tabInactive: Color {
        let pal = p
        return Color.adaptive(light: pal.tabInactiveLight, dark: pal.tabInactiveDark)
    }
    static let error = Color.adaptive(light: 0xD64545, dark: 0xFF6B6B)
    static var popup: Color {
        let pal = p
        return Color.adaptive(light: pal.popupLight, dark: pal.popupDark)
    }
    static var popupBorder: Color {
        let pal = p
        return Color.adaptive(light: pal.popupBorderLight, dark: pal.popupBorderDark)
    }
    static var eqPanel: Color {
        let pal = p
        return Color.adaptive(light: pal.eqPanelLight, dark: pal.eqPanelDark)
    }
    static var eqPill: Color {
        let pal = p
        return Color.adaptive(light: pal.eqPillLight, dark: pal.eqPillDark)
    }
    static var eqThumb: Color { eqPill }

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

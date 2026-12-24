import SwiftUI

/// Exact port of Shyniamp's 9-band EQ panel:
/// Hardcoded #2E7CF6 active blue, -12dB..+12dB (0.5dB steps), 8 built-in presets + 2 user slots.
struct EqSheetView: View {
    @State private var eq = EqController.shared
    @State private var playback = PlaybackManager.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Header toggle
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("9밴드 이퀄라이저")
                                .font(.system(size: 17.5, weight: .bold))
                                .foregroundStyle(ShyniTheme.text)
                            Text(playback.isUsingLocalEngine ? "실시간 오디오 엔진에 적용 중" : "로컬/다운로드 곡 재생 시 실시간 적용")
                                .font(.system(size: 13.5))
                                .foregroundStyle(ShyniTheme.text2)
                        }
                        Spacer()
                        Toggle("", isOn: $eq.enabled)
                            .labelsHidden()
                            .tint(ShyniTheme.eqActiveBlue)
                    }
                    .padding(14)
                    .background(ShyniTheme.eqPanel, in: RoundedRectangle(cornerRadius: 16))

                    // 9 Vertical Sliders
                    HStack(spacing: 4) {
                        ForEach(0..<EqController.bandCount, id: \.self) { idx in
                            EqBandSlider(
                                label: EqController.frequencyLabels[idx],
                                levelMb: Binding(
                                    get: { eq.bandLevelsMb[idx] },
                                    set: { eq.setBand(idx, levelMb: $0) }
                                ),
                                enabled: eq.enabled
                            )
                        }
                    }
                    .padding(.vertical, 16)
                    .padding(.horizontal, 10)
                    .background(ShyniTheme.eqPanel, in: RoundedRectangle(cornerRadius: 18))

                    // 2-column preset pills (8 built-in + 2 user slots)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(EqController.builtInPresets) { preset in
                            PresetPill(
                                title: preset.name,
                                selected: eq.selectedPreset == preset.index
                            ) {
                                Haptics.selection()
                                eq.applyPreset(preset.index)
                            }
                        }
                        PresetPill(title: "사용자 설정 1", selected: eq.selectedPreset == -1) {
                            Haptics.selection()
                            eq.applyPreset(-1)
                        }
                        PresetPill(title: "사용자 설정 2", selected: eq.selectedPreset == -2) {
                            Haptics.selection()
                            eq.applyPreset(-2)
                        }
                    }
                }
                .padding(16)
            }
            .background(ShyniTheme.bg)
            .navigationTitle("EQ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") { dismiss() }
                }
            }
        }
    }
}

private struct PresetPill: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? .white : ShyniTheme.text)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(selected ? ShyniTheme.eqActiveBlue : ShyniTheme.eqPill)
                )
        }
        .buttonStyle(.plain)
    }
}

private struct EqBandSlider: View {
    let label: String
    @Binding var levelMb: Int
    let enabled: Bool

    private let trackHeight: CGFloat = 172

    var body: some View {
        let normalized = CGFloat(levelMb - EqController.minLevelMb) / CGFloat(EqController.maxLevelMb - EqController.minLevelMb)
        let dbText = String(format: "%+.1f", Double(levelMb) / 100.0)

        VStack(spacing: 8) {
            Text(dbText)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(enabled ? ShyniTheme.text : ShyniTheme.text2)

            GeometryReader { geo in
                let h = geo.size.height
                let midY = h / 2
                let thumbY = (1 - normalized) * h
                let activeColor = enabled ? ShyniTheme.eqActiveBlue : ShyniTheme.text2

                ZStack {
                    // Track
                    Capsule()
                        .fill(Color(hex: 0x5A5A5E).opacity(0.65))
                        .frame(width: 4, height: h)

                    // Zero mark
                    Rectangle()
                        .fill(Color(hex: 0x3A3A3C))
                        .frame(width: 14, height: 1.5)
                        .position(x: geo.size.width / 2, y: midY)

                    // Active fill from zero to thumb
                    let fillTop = min(midY, thumbY)
                    let fillH = abs(thumbY - midY)
                    Capsule()
                        .fill(activeColor)
                        .frame(width: 4, height: max(2, fillH))
                        .position(x: geo.size.width / 2, y: fillTop + fillH / 2)

                    // Thumb with 3pt blue ring
                    Circle()
                        .fill(ShyniTheme.eqThumb)
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(activeColor, lineWidth: 3))
                        .position(x: geo.size.width / 2, y: thumbY)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let frac = max(0, min(1, 1 - (value.location.y / max(1, h))))
                            let raw = Double(EqController.minLevelMb) + Double(frac) * Double(EqController.maxLevelMb - EqController.minLevelMb)
                            levelMb = Int(raw)
                        }
                )
            }
            .frame(height: trackHeight)

            Text(label)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(ShyniTheme.text2)
        }
        .frame(maxWidth: .infinity)
    }
}

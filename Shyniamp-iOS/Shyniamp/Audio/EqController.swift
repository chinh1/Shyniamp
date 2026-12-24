import Foundation
import AVFoundation

/// Exact port of EqController.java + EqAudioProcessor.java peaking biquad math.
/// 9 bands: [63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000] Hz, Q = 1.41, [-1200..+1200] mB.
@Observable
final class EqController {
    static let shared = EqController()

    static let bandCount = 9
    static let frequenciesHz: [Float] = [63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let frequencyLabels: [String] = ["63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    static let minLevelMb = -1200
    static let maxLevelMb = 1200
    static let stepMb = 50
    /// Exact constant-Q octave bandwidth for peaking EQ with Q = 1.41:
    /// bw = 2 * asinh(1 / (2 * Q)) / ln(2) ≈ 1.003
    static let bandwidthOctaves: Float = 1.003

    struct Preset: Identifiable, Equatable {
        let index: Int
        let name: String
        let levelsMb: [Int]
        var id: Int { index }
    }

    static let builtInPresets: [Preset] = [
        Preset(index: 0, name: "플랫", levelsMb: [0, 0, 0, 0, 0, 0, 0, 0, 0]),
        Preset(index: 1, name: "베이스 부스트", levelsMb: [600, 500, 400, 200, 0, 0, 0, 0, 0]),
        Preset(index: 2, name: "트레블 부스트", levelsMb: [0, 0, 0, 0, 0, 200, 400, 500, 600]),
        Preset(index: 3, name: "보컬", levelsMb: [-200, -200, 0, 300, 500, 400, 200, 0, -100]),
        Preset(index: 4, name: "록", levelsMb: [500, 300, 100, -100, -200, 100, 300, 400, 500]),
        Preset(index: 5, name: "팝", levelsMb: [-100, 100, 300, 400, 200, 0, -100, -100, -200]),
        Preset(index: 6, name: "재즈", levelsMb: [300, 200, 100, 200, -100, -100, 0, 200, 300]),
        Preset(index: 7, name: "클래식", levelsMb: [300, 200, 100, 0, 0, 0, -100, -200, -300]),
    ]

    var enabled: Bool {
        didSet {
            PrefsStore.shared.eqEnabled = enabled
            onChange?()
        }
    }
    var selectedPreset: Int {
        didSet { PrefsStore.shared.eqPreset = selectedPreset }
    }
    var bandLevelsMb: [Int] {
        didSet {
            PrefsStore.shared.eqBandLevels = bandLevelsMb
            onChange?()
        }
    }

    var onChange: (() -> Void)?

    private init() {
        let p = PrefsStore.shared
        enabled = p.eqEnabled
        selectedPreset = p.eqPreset
        if p.eqBandLevels.count == Self.bandCount {
            bandLevelsMb = p.eqBandLevels
        } else {
            bandLevelsMb = Array(repeating: 0, count: Self.bandCount)
        }
    }

    var isActive: Bool {
        enabled && bandLevelsMb.contains { $0 != 0 }
    }

    func applyPreset(_ index: Int) {
        if index >= 0 && index < Self.builtInPresets.count {
            selectedPreset = index
            bandLevelsMb = Self.builtInPresets[index].levelsMb
        } else if index == -1 || index == -2 {
            let slot = index == -1 ? 0 : 1
            PrefsStore.shared.eqUserSlot = slot
            selectedPreset = index
            bandLevelsMb = PrefsStore.shared.eqUserLevels(slot: slot) ?? Array(repeating: 0, count: Self.bandCount)
        }
    }

    func setBand(_ index: Int, levelMb: Int) {
        guard index >= 0 && index < Self.bandCount else { return }
        let snapped = Int((Double(levelMb) / Double(Self.stepMb)).rounded()) * Self.stepMb
        let clamped = max(Self.minLevelMb, min(Self.maxLevelMb, snapped))
        if selectedPreset >= 0 {
            // Copy current curve into active user slot
            let slot = PrefsStore.shared.eqUserSlot
            selectedPreset = slot == 0 ? -1 : -2
        }
        var copy = bandLevelsMb
        copy[index] = clamped
        bandLevelsMb = copy
        let slot = selectedPreset == -2 ? 1 : 0
        PrefsStore.shared.setEqUserLevels(slot: slot, levels: copy)
    }

    func apply(to eqNode: AVAudioUnitEQ, sampleRate: Double) {
        eqNode.bypass = !isActive
        for i in 0..<min(Self.bandCount, eqNode.bands.count) {
            let band = eqNode.bands[i]
            let freq = Self.frequenciesHz[i]
            band.filterType = .parametric
            band.frequency = freq
            band.bandwidth = Self.bandwidthOctaves
            let db = Float(bandLevelsMb[i]) / 100.0
            let safeNyquist = sampleRate > 0 ? Float(sampleRate * 0.45) : 20000
            if db == 0 || freq >= safeNyquist {
                band.gain = 0
                band.bypass = true
            } else {
                band.gain = db
                band.bypass = false
            }
        }
    }
}

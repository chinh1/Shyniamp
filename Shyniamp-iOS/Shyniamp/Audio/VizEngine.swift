import Foundation
import Accelerate

/// 40-band log-spaced FFT spectrum analyzer matching VizTap.java + VisualizationView.java exactly:
/// FFT_SIZE = 1024, BAND_COUNT = 40, MIN_FREQ = 40Hz, max = min(16000Hz, Nyquist),
/// Hann window, peak magnitude per bin, smoothing 0.18/0.82, peak hold decay -0.008/frame.
final class VizEngine {
    static let shared = VizEngine()

    static let fftSize = 1024
    static let bandCount = 40
    static let minFreq: Float = 40.0

    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: 8192)
    private var writePos = 0
    private var sampleRate: Float = 44100
    private var lastAudioTapTime: TimeInterval = 0

    private var bands = [Float](repeating: 0, count: bandCount)
    private var peaks = [Float](repeating: 0, count: bandCount)
    private var prevBass: Float = 0

    private let hannWindow: [Float]
    private let fftSetup: FFTSetup?
    private let log2n: vDSP_Length

    // Accumulator for real-time RMS waveform (local AVAudioEngine tap)
    private var waveSumSq: Double = 0
    private var waveFrames: Int64 = 0

    private init() {
        log2n = vDSP_Length(log2(Double(Self.fftSize)))
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        hannWindow = (0..<Self.fftSize).map { i in
            0.5 - 0.5 * cosf((2.0 * .pi * Float(i)) / Float(Self.fftSize - 1))
        }
    }

    deinit {
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    func pushSamples(mono: UnsafePointer<Float>, count: Int, sampleRate: Float) {
        lock.lock()
        defer { lock.unlock() }
        self.sampleRate = max(8000, sampleRate)
        self.lastAudioTapTime = Date().timeIntervalSince1970
        let ringCount = ring.count
        var sq: Double = 0
        for i in 0..<count {
            let s = max(-1.0, min(1.0, mono[i]))
            ring[writePos] = s
            writePos = (writePos + 1) % ringCount
            sq += Double(s * s)
        }
        waveSumSq += sq
        waveFrames += Int64(count)
    }

    func drainWaveform() -> (sumSq: Double, frames: Int64, sampleRate: Float) {
        lock.lock()
        defer { lock.unlock() }
        let out = (waveSumSq, waveFrames, sampleRate)
        waveSumSq = 0
        waveFrames = 0
        return out
    }

    /// Returns (bands[40], peaks[40], bassBeatTriggered).
    /// When real PCM tap is active (local/downloaded), computes true vDSP FFT.
    /// When streaming remotely via AVPlayer, drives smooth musical energy waves while playing.
    func step(isPlaying: Bool, time: TimeInterval) -> (bands: [Float], peaks: [Float], beat: Bool) {
        lock.lock()
        defer { lock.unlock() }

        let hasLivePCM = isPlaying && (Date().timeIntervalSince1970 - lastAudioTapTime) < 0.35

        var rawBands = [Float](repeating: 0, count: Self.bandCount)
        if hasLivePCM, let setup = fftSetup {
            var samples = [Float](repeating: 0, count: Self.fftSize)
            let ringCount = ring.count
            let start = (writePos - Self.fftSize + ringCount) % ringCount
            for i in 0..<Self.fftSize {
                samples[i] = ring[(start + i) % ringCount] * hannWindow[i]
            }
            let half = Self.fftSize / 2
            var real = [Float](repeating: 0, count: half)
            var imag = [Float](repeating: 0, count: half)
            real.withUnsafeMutableBufferPointer { rBuf in
                imag.withUnsafeMutableBufferPointer { iBuf in
                    var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                    samples.withUnsafeBufferPointer { sBuf in
                        sBuf.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cPtr in
                            vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    var mags = [Float](repeating: 0, count: half)
                    vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(half))
                    let maxFreq = min(16000.0, self.sampleRate * 0.5)
                    let ratio = maxFreq / Self.minFreq
                    for b in 0..<Self.bandCount {
                        let f0 = Self.minFreq * powf(ratio, Float(b) / Float(Self.bandCount))
                        let f1 = Self.minFreq * powf(ratio, Float(b + 1) / Float(Self.bandCount))
                        let bin0 = max(1, min(half - 1, Int(f0 * Float(Self.fftSize) / self.sampleRate)))
                        let bin1 = max(bin0, min(half - 1, Int(f1 * Float(Self.fftSize) / self.sampleRate)))
                        var peak: Float = 0
                        for bin in bin0...bin1 {
                            if mags[bin] > peak { peak = mags[bin] }
                        }
                        let db = 20.0 * log10f(peak / 256.0 + 1e-6)
                        rawBands[b] = max(0, min(1, (db + 60.0) / 60.0))
                    }
                }
            }
        } else if isPlaying {
            // Smooth organic rhythmic energy curve for remote AVPlayer streams
            for b in 0..<Self.bandCount {
                let norm = Float(b) / Float(Self.bandCount)
                let wave1 = sin(time * (2.6 + Double(norm) * 1.8) + Double(b) * 0.35) * 0.5 + 0.5
                let wave2 = cos(time * (1.3 + Double(1 - norm) * 2.1) + Double(b) * 0.17) * 0.5 + 0.5
                let pulse = pow(sin(time * 2.05) * 0.5 + 0.5, 2.0)
                let tilt = 1.0 - Double(norm) * 0.45
                rawBands[b] = Float(max(0.06, min(0.95, (wave1 * 0.45 + wave2 * 0.35 + pulse * 0.3) * tilt)))
            }
        }

        // Smoothing: instant attack, 0.18/0.82 decay + peak hold -0.008/frame
        for b in 0..<Self.bandCount {
            let newV = rawBands[b]
            let oldV = bands[b]
            bands[b] = newV > oldV ? newV : (newV * 0.18 + oldV * 0.82)
            peaks[b] = max(bands[b], peaks[b] - 0.008)
        }

        let bass = (0..<6).reduce(Float(0)) { $0 + bands[$1] } / 6.0
        let beat = bass > 0.45 && bass > prevBass + 0.10
        prevBass = bass
        return (bands, peaks, beat)
    }
}

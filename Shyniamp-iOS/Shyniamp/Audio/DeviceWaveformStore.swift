import Foundation
import AVFoundation
import CryptoKit

/// Exact port of DeviceWaveform.java — 128-bucket RMS waveform cache & offline AVAudioFile analyzer.
final class DeviceWaveformStore {
    static let shared = DeviceWaveformStore()

    static let buckets = 128
    private static let negativeTTLMs: Int64 = 86_400_000
    private let defaults = UserDefaults.standard
    private let prefix = "dw_"
    private let queue = DispatchQueue(label: "shyniamp.device-waveform", qos: .utility)

    private init() {}

    static func cacheKey(originKey: String, lib: Int, itemId: Int) -> String {
        let raw = "\(PrefsStore.shared.serverUrl)|\(PrefsStore.shared.username)|\(originKey)|\(lib)/\(itemId)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func rawLevels(originKey: String, lib: Int, itemId: Int) -> [Float]? {
        let key = prefix + Self.cacheKey(originKey: originKey, lib: lib, itemId: itemId)
        guard let stored = defaults.string(forKey: key) else { return nil }
        if stored.hasPrefix("raw1:") {
            let vals = stored.dropFirst(5).split(separator: ",").compactMap { Float($0) }
            return vals.count == Self.buckets ? vals : nil
        }
        return nil
    }

    func displayLevels(originKey: String, lib: Int, itemId: Int, exponent: Float) -> [Float]? {
        guard let raw = rawLevels(originKey: originKey, lib: lib, itemId: itemId) else { return nil }
        let peak = raw.max() ?? 1.0
        guard peak > 0 else { return Array(repeating: 0.05, count: Self.buckets) }
        return raw.map { pow(max(0, min(1, $0 / peak)), exponent) }
    }

    func saveRaw(_ levels: [Float], originKey: String, lib: Int, itemId: Int) {
        guard levels.count == Self.buckets else { return }
        let key = prefix + Self.cacheKey(originKey: originKey, lib: lib, itemId: itemId)
        let csv = levels.map { String(format: "%.4f", max(0, $0)) }.joined(separator: ",")
        defaults.set("raw1:\(csv)", forKey: key)
    }

    func clearAll() {
        let dict = defaults.dictionaryRepresentation()
        for k in dict.keys where k.hasPrefix(prefix) {
            defaults.removeObject(forKey: k)
        }
    }

    func analyzeLocalFile(url: URL, originKey: String, lib: Int, itemId: Int, completion: @escaping ([Float]?) -> Void) {
        if let existing = rawLevels(originKey: originKey, lib: lib, itemId: itemId) {
            completion(existing)
            return
        }
        queue.async {
            guard let file = try? AVAudioFile(forReading: url) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let totalFrames = Int64(file.length)
            guard totalFrames > 0 else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let framesPerBucket = max(1, totalFrames / Int64(Self.buckets))
            var sums = [Double](repeating: 0, count: Self.buckets)
            var counts = [Int64](repeating: 0, count: Self.buckets)

            let chunkSize: AVAudioFrameCount = 8192
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunkSize) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            var framePos: Int64 = 0
            while framePos < totalFrames {
                let remaining = totalFrames - framePos
                let toRead = AVAudioFrameCount(min(Int64(chunkSize), remaining))
                do {
                    try file.read(into: buffer, frameCount: toRead)
                } catch {
                    break
                }
                let n = Int(buffer.frameLength)
                guard n > 0, let channels = buffer.floatChannelData else { break }
                let chCount = Int(buffer.format.channelCount)
                for i in 0..<n {
                    let b = min(Self.buckets - 1, Int((framePos + Int64(i)) / framesPerBucket))
                    var sq: Double = 0
                    for ch in 0..<chCount {
                        let s = Double(channels[ch][i])
                        sq += s * s
                    }
                    sums[b] += sq / Double(max(1, chCount))
                    counts[b] += 1
                }
                framePos += Int64(n)
            }
            let rms: [Float] = (0..<Self.buckets).map { i in
                counts[i] > 0 ? Float(sqrt(sums[i] / Double(counts[i]))) : 0
            }
            self.saveRaw(rms, originKey: originKey, lib: lib, itemId: itemId)
            DispatchQueue.main.async { completion(rms) }
        }
    }
}

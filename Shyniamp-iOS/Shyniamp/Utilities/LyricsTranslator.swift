import Foundation
import CryptoKit

/// Lightweight, disk-cached lyrics translator providing Apple Music-style Korean subtitles underneath lyrics.
/// Uses strict 1:1 line alignment with automatic Korean detection so K-pop / Korean songs stay clean.
actor LyricsTranslator {
    static let shared = LyricsTranslator()

    enum TranslationStatus: Sendable {
        case translated([Int: String])
        case alreadyKorean
        case failed(String)
    }

    private let cacheDir: URL
    private let session: URLSession
    private var memoryCache: [String: [Int: String]] = [:]

    private static let strictQueryAllowed: CharacterSet = {
        var cs = CharacterSet.urlQueryAllowed
        cs.remove(charactersIn: "+&=/#?:;'\"!()*@$,")
        return cs
    }()

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("lyrics_tr_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheDir = dir

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 25
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15"
        ]
        self.session = URLSession(configuration: cfg)
    }

    /// Returns true if the whole song is predominantly Korean (Hangul >= 55% of letter scalars).
    static func isMostlyKorean(_ lines: [String]) -> Bool {
        var hangul = 0
        var otherLetters = 0
        for line in lines {
            let counts = scriptCounts(line)
            hangul += counts.hangul
            otherLetters += counts.otherLetters
        }
        let total = hangul + otherLetters
        guard total > 0 else { return true }
        return Double(hangul) / Double(total) >= 0.55
    }

    /// Returns true if a single line needs Korean translation (skips pure Korean, numbers, punctuation).
    static func lineNeedsTranslation(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let counts = scriptCounts(trimmed)
        let total = counts.hangul + counts.otherLetters
        guard total > 0, counts.otherLetters > 0 else { return false }
        // In mixed K-pop lines, translate only if non-Korean letters make up at least 45%
        return Double(counts.otherLetters) / Double(total) >= 0.45
    }

    /// Cached check without network call.
    func cachedTranslation(trackKey: String, lines: [String]) -> [Int: String]? {
        let key = cacheKey(trackKey: trackKey, lines: lines)
        if let mem = memoryCache[key] { return mem }
        let url = cacheDir.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else {
            return nil
        }
        var mapped: [Int: String] = [:]
        for (k, v) in raw {
            if let idx = Int(k), !v.isEmpty {
                mapped[idx] = v
            }
        }
        memoryCache[key] = mapped
        return mapped
    }

    /// Translates non-Korean lines to Korean, preserving exact 1:1 indices and caching to disk.
    func translateToKorean(trackKey: String, lines: [String]) async -> TranslationStatus {
        guard !lines.isEmpty else { return .alreadyKorean }
        if Self.isMostlyKorean(lines) {
            return .alreadyKorean
        }

        let key = cacheKey(trackKey: trackKey, lines: lines)
        if let cached = cachedTranslation(trackKey: trackKey, lines: lines) {
            return .translated(cached)
        }

        var targets: [(index: Int, text: String)] = []
        for (idx, raw) in lines.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if Self.lineNeedsTranslation(trimmed) {
                targets.append((idx, trimmed))
            }
        }
        guard !targets.isEmpty else { return .alreadyKorean }

        // Split into safe URL-length batches (~1,100 chars / max 16 lines)
        var batches: [[(index: Int, text: String)]] = []
        var current: [(index: Int, text: String)] = []
        var currentLen = 0
        for item in targets {
            let addLen = item.text.utf8.count + 4
            if !current.isEmpty && (current.count >= 16 || currentLen + addLen > 1100) {
                batches.append(current)
                current = []
                currentLen = 0
            }
            current.append(item)
            currentLen += addLen
        }
        if !current.isEmpty {
            batches.append(current)
        }

        var result: [Int: String] = [:]
        var hadNetworkFailure = false

        for batch in batches {
            if Task.isCancelled { return .failed("cancelled") }
            let texts = batch.map(\.text)
            if let translated = await translateBatch(texts), translated.count == batch.count {
                for (i, item) in batch.enumerated() {
                    let tr = translated[i].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tr.isEmpty && tr.lowercased() != item.text.lowercased() {
                        result[item.index] = tr
                    }
                }
            } else {
                // Alignment mismatch fallback: translate line-by-line so lines NEVER shift out of sync
                var batchOk = false
                for item in batch {
                    if Task.isCancelled { return .failed("cancelled") }
                    if let single = await translateSingle(item.text) {
                        batchOk = true
                        let tr = single.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !tr.isEmpty && tr.lowercased() != item.text.lowercased() {
                            result[item.index] = tr
                        }
                    }
                }
                if !batchOk {
                    hadNetworkFailure = true
                }
            }
        }

        if result.isEmpty && hadNetworkFailure {
            return .failed("번역 서버에 연결하지 못했습니다")
        }

        saveToCache(key: key, map: result)
        return .translated(result)
    }

    // MARK: HTTP Helpers

    private func translateBatch(_ lines: [String]) async -> [String]? {
        let joined = lines.joined(separator: "\n")
        guard let full = await translateSingle(joined) else { return nil }
        let split = full.components(separatedBy: .newlines)
        guard split.count == lines.count else { return nil }
        return split
    }

    private func translateSingle(_ text: String) async -> String? {
        guard let encoded = text.addingPercentEncoding(withAllowedCharacters: Self.strictQueryAllowed) else {
            return nil
        }
        let urlStr = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=ko&dt=t&q=\(encoded)"
        guard let url = URL(string: urlStr) else { return nil }
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            guard let root = try JSONSerialization.jsonObject(with: data) as? [Any],
                  let sentences = root.first as? [Any] else {
                return nil
            }
            var out = ""
            for entry in sentences {
                if let pair = entry as? [Any], let chunk = pair.first as? String {
                    out += chunk
                }
            }
            return out.isEmpty ? nil : out
        } catch {
            return nil
        }
    }

    // MARK: Cache & Script Detection

    private func cacheKey(trackKey: String, lines: [String]) -> String {
        let payload = "\(trackKey)|ko|\(lines.count)|\(lines.joined(separator: "\n"))"
        let digest = SHA256.hash(data: Data(payload.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private func saveToCache(key: String, map: [Int: String]) {
        memoryCache[key] = map
        let stringMap = Dictionary(uniqueKeysWithValues: map.map { (String($0.key), $0.value) })
        let url = cacheDir.appendingPathComponent("\(key).json")
        if let data = try? JSONEncoder().encode(stringMap) {
            try? data.write(to: url, options: .atomic)
        }
        pruneCacheIfNeeded()
    }

    private func pruneCacheIfNeeded() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return }
        var total: Int64 = 0
        var entries: [(url: URL, size: Int64, date: Date)] = []
        for url in files {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = Int64(vals?.fileSize ?? 0)
            let dt = vals?.contentModificationDate ?? .distantPast
            total += sz
            entries.append((url, sz, dt))
        }
        let maxBytes: Int64 = 2 * 1024 * 1024
        if total > maxBytes {
            for e in entries.sorted(by: { $0.date < $1.date }) {
                try? fm.removeItem(at: e.url)
                total -= e.size
                if total <= maxBytes / 2 { break }
            }
        }
    }

    private static func scriptCounts(_ s: String) -> (hangul: Int, otherLetters: Int) {
        var hangul = 0
        var other = 0
        for scalar in s.unicodeScalars {
            let v = scalar.value
            // Hangul Syllables, Jamo, Compatibility Jamo
            if (0xAC00...0xD7A3).contains(v) || (0x1100...0x11FF).contains(v) || (0x3130...0x318F).contains(v) {
                hangul += 1
            } else if CharacterSet.letters.contains(scalar) {
                other += 1
            }
        }
        return (hangul, other)
    }
}

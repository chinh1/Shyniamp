import Foundation

enum LrcParser {
    struct Line: Equatable, Identifiable {
        let id: Int
        let timeMs: Int64
        let text: String
    }

    private static let timestampRegex = try! NSRegularExpression(pattern: #"\[(\d+):(\d+)(?:[.:](\d+))?\]"#)
    private static let enhancedTagRegex = try! NSRegularExpression(pattern: #"<\d+:\d+(?:[.:]\d+)?>"#)
    private static let metaLineRegex = try! NSRegularExpression(pattern: #"^\[[a-zA-Z]+:[^\]]*\]$"#)

    static func parse(_ raw: String) -> [Line] {
        let rows = raw.components(separatedBy: .newlines)
        var parsed: [(Int64, String)] = []
        var carriedTimestamps: [Int64] = []

        for rawLine in rows {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            let ns = trimmed as NSString
            let matches = timestampRegex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            if matches.isEmpty {
                continue
            }

            var lineTimes: [Int64] = []
            for m in matches {
                guard let minStr = substring(ns, m.range(at: 1)),
                      let secStr = substring(ns, m.range(at: 2)),
                      let mins = Int64(minStr),
                      let secs = Int64(secStr) else { continue }
                var fracMs: Int64 = 0
                if m.range(at: 3).location != NSNotFound, let f = substring(ns, m.range(at: 3)) {
                    if f.count == 1 {
                        fracMs = (Int64(f) ?? 0) * 100
                    } else if f.count == 2 {
                        fracMs = (Int64(f) ?? 0) * 10
                    } else {
                        fracMs = Int64(String(f.prefix(3))) ?? 0
                    }
                }
                lineTimes.append((mins * 60 + secs) * 1000 + fracMs)
            }

            let stripped = stripTags(trimmed).trimmingCharacters(in: .whitespaces)
            if stripped.isEmpty {
                carriedTimestamps.append(contentsOf: lineTimes)
                continue
            }
            let allTimes = carriedTimestamps + lineTimes
            carriedTimestamps.removeAll()
            for t in allTimes {
                parsed.append((t, stripped))
            }
        }

        let sorted = parsed.sorted { $0.0 < $1.0 }
        let nonBlank = sorted.filter { !$0.1.isEmpty }
        guard !nonBlank.isEmpty else { return [] }
        return nonBlank.enumerated().map { idx, pair in
            Line(id: idx, timeMs: pair.0, text: pair.1)
        }
    }

    static func currentIndex(in lines: [Line], positionMs: Int64) -> Int {
        var idx = -1
        for (i, line) in lines.enumerated() {
            if line.timeMs <= positionMs {
                idx = i
            } else {
                break
            }
        }
        return idx
    }

    static func plainText(_ raw: String) -> String {
        let lines = raw.components(separatedBy: .newlines).compactMap { line -> String? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return "" }
            let ns = trimmed as NSString
            if metaLineRegex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) != nil {
                return nil
            }
            return stripTags(trimmed).trimmingCharacters(in: .whitespaces)
        }
        // Collapse leading/trailing blank lines
        var start = 0
        while start < lines.count && lines[start].isEmpty { start += 1 }
        var end = lines.count
        while end > start && lines[end - 1].isEmpty { end -= 1 }
        return lines[start..<end].joined(separator: "\n")
    }

    static func hasWords(_ raw: String) -> Bool {
        let text = plainText(raw)
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func stripTags(_ text: String) -> String {
        var result = text
        let r1 = NSRange(location: 0, length: (result as NSString).length)
        result = timestampRegex.stringByReplacingMatches(in: result, range: r1, withTemplate: "")
        let r2 = NSRange(location: 0, length: (result as NSString).length)
        result = enhancedTagRegex.stringByReplacingMatches(in: result, range: r2, withTemplate: "")
        return result
    }

    private static func substring(_ ns: NSString, _ range: NSRange) -> String? {
        guard range.location != NSNotFound, range.location + range.length <= ns.length else { return nil }
        return ns.substring(with: range)
    }
}

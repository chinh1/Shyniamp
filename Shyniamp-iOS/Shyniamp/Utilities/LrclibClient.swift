import Foundation
import CryptoKit

/// Lightweight disk-cached client for LRCLIB (https://lrclib.net) synced lyrics fallback.
/// Never touches the user's Shyni server; caches both hits and misses (7-day TTL) locally in Caches/lrclib_cache/.
actor LrclibClient {
    static let shared = LrclibClient()

    private struct CacheEntry: Codable {
        let found: Bool
        let syncedLyrics: String?
        let savedAt: Double
    }

    private let cacheDir: URL
    private let session: URLSession
    private var memoryCache: [String: CacheEntry] = [:]
    private static let missTtlSec: Double = 7 * 24 * 3600
    private static let maxCacheBytes: Int64 = 5 * 1024 * 1024

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("lrclib_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.cacheDir = dir

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 4.0
        cfg.timeoutIntervalForResource = 8.0
        cfg.httpAdditionalHeaders = [
            "User-Agent": "Shyniamp-iOS/1.0.7m (https://github.com/chinh1/Shyniamp)"
        ]
        self.session = URLSession(configuration: cfg)
    }

    private enum LookupOutcome {
        case found(String)
        case notFound
        case transientError
    }

    /// Looks up synced LRC lyrics matching title, artist, album, and durationMs.
    /// Returns nil quickly on miss or timeout; never throws.
    func fetchSyncedLyrics(title: String, artist: String, album: String, durationMs: Int64) async -> String? {
        let cleanTitle = cleanQuery(title)
        let cleanArtist = cleanQuery(artist)
        guard !cleanTitle.isEmpty else { return nil }

        let key = cacheKey(title: cleanTitle, artist: cleanArtist, durationSec: Int(durationMs / 1000))
        if let cached = loadEntry(key: key) {
            if cached.found, let lrc = cached.syncedLyrics, !lrc.isEmpty {
                return lrc
            }
            if !cached.found && Date().timeIntervalSince1970 - cached.savedAt < Self.missTtlSec {
                return nil
            }
        }

        // 1. Exact /api/get lookup (fast, duration-checked)
        let exact = await lookupExact(title: cleanTitle, artist: cleanArtist, album: cleanQuery(album), durationSec: Int(durationMs / 1000))
        if case .found(let lrc) = exact {
            saveEntry(key: key, entry: CacheEntry(found: true, syncedLyrics: lrc, savedAt: Date().timeIntervalSince1970))
            return lrc
        }

        // 2. Fallback /api/search lookup (picks closest synced match within ±6 seconds)
        let searched = await lookupSearch(title: cleanTitle, artist: cleanArtist, durationSec: Int(durationMs / 1000))
        if case .found(let lrc) = searched {
            saveEntry(key: key, entry: CacheEntry(found: true, syncedLyrics: lrc, savedAt: Date().timeIntervalSince1970))
            return lrc
        }

        // Cache 7-day miss ONLY when both lookups genuinely returned not-found (never on timeout / 429 / 5xx)
        let hadTransientError: Bool
        if case .transientError = exact { hadTransientError = true }
        else if case .transientError = searched { hadTransientError = true }
        else { hadTransientError = false }

        if !hadTransientError {
            saveEntry(key: key, entry: CacheEntry(found: false, syncedLyrics: nil, savedAt: Date().timeIntervalSince1970))
        }
        return nil
    }

    private func lookupExact(title: String, artist: String, album: String, durationSec: Int) async -> LookupOutcome {
        guard !artist.isEmpty else { return .notFound }
        guard var comps = URLComponents(string: "https://lrclib.net/api/get") else { return .transientError }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        if !album.isEmpty {
            items.append(URLQueryItem(name: "album_name", value: album))
        }
        if durationSec > 0 {
            items.append(URLQueryItem(name: "duration", value: String(durationSec)))
        }
        comps.queryItems = items
        guard let url = comps.url else { return .transientError }

        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse else { return .transientError }
            if http.statusCode == 404 { return .notFound }
            guard http.statusCode == 200 else { return .transientError }
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let synced = obj["syncedLyrics"] as? String,
                  !LrcParser.parse(synced).isEmpty else {
                return .notFound
            }
            return .found(synced)
        } catch {
            return .transientError
        }
    }

    private func lookupSearch(title: String, artist: String, durationSec: Int) async -> LookupOutcome {
        guard var comps = URLComponents(string: "https://lrclib.net/api/search") else { return .transientError }
        var items: [URLQueryItem] = [URLQueryItem(name: "track_name", value: title)]
        if !artist.isEmpty {
            items.append(URLQueryItem(name: "artist_name", value: artist))
        }
        comps.queryItems = items
        guard let url = comps.url else { return .transientError }

        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse else { return .transientError }
            if http.statusCode == 404 { return .notFound }
            guard http.statusCode == 200 else { return .transientError }
            guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                return .transientError
            }

            var bestSynced: String?
            var bestDelta = Int.max
            for obj in list {
                guard let synced = obj["syncedLyrics"] as? String,
                      !LrcParser.parse(synced).isEmpty else { continue }
                let rowDur = (obj["duration"] as? Double).map { Int($0.rounded()) }
                    ?? (obj["duration"] as? Int)
                    ?? 0
                if durationSec > 0 && rowDur > 0 {
                    let delta = abs(rowDur - durationSec)
                    if delta <= 6 && delta < bestDelta {
                        bestDelta = delta
                        bestSynced = synced
                    }
                } else if bestSynced == nil {
                    bestSynced = synced
                }
            }
            return bestSynced.map { .found($0) } ?? .notFound
        } catch {
            return .transientError
        }
    }

    // MARK: Helpers & Disk Cache

    private func cleanQuery(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip common trailing tags like (Feat. ...), [Remix], etc. for higher LRCLIB match rates
        if let r = s.range(of: #"\s*[\(\[]\s*(feat\.?|ft\.?|with)\b[^\)\]]*[\)\]]"#, options: [.regularExpression, .caseInsensitive]) {
            s.removeSubrange(r)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func cacheKey(title: String, artist: String, durationSec: Int) -> String {
        let bucket = durationSec > 0 ? (durationSec / 2) : 0
        let raw = "\(title.lowercased())|\(artist.lowercased())|\(bucket)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private func loadEntry(key: String) -> CacheEntry? {
        if let mem = memoryCache[key] { return mem }
        let url = cacheDir.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(CacheEntry.self, from: data) else {
            return nil
        }
        memoryCache[key] = entry
        return entry
    }

    private func saveEntry(key: String, entry: CacheEntry) {
        memoryCache[key] = entry
        let url = cacheDir.appendingPathComponent("\(key).json")
        if let data = try? JSONEncoder().encode(entry) {
            try? data.write(to: url, options: .atomic)
        }
        pruneIfNeeded()
    }

    private func pruneIfNeeded() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return }
        var total: Int64 = 0
        var entries: [(URL, Int64, Date)] = []
        for url in files {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = Int64(vals?.fileSize ?? 0)
            let dt = vals?.contentModificationDate ?? .distantPast
            total += sz
            entries.append((url, sz, dt))
        }
        if total > Self.maxCacheBytes {
            for (url, sz, _) in entries.sorted(by: { $0.2 < $1.2 }) {
                try? fm.removeItem(at: url)
                total -= sz
                if total <= Self.maxCacheBytes / 2 { break }
            }
        }
    }
}

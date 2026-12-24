import Foundation
import SwiftUI
import UIKit
import CryptoKit

/// 128 MiB disk cache + in-memory NSCache with auth headers, redirect credential stripping,
/// Genie 140x140 -> 600x600 upgrade with fallback, and dead-URL TTLs.
final class ArtworkCache: NSObject, URLSessionTaskDelegate {
    static let shared = ArtworkCache()

    private static let maxDiskBytes: Int64 = 128 * 1024 * 1024
    private static let deadTTL: TimeInterval = 86_400
    private static let failureTTL: TimeInterval = 10

    private let memory = NSCache<NSString, UIImage>()
    private let diskDir: URL
    private var deadMap: [String: TimeInterval] = [:]
    private var failMap: [String: TimeInterval] = [:]
    private let lock = NSLock()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private var session: URLSession!

    private override init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        diskDir = caches.appendingPathComponent("artwork_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
        super.init()
        memory.totalCostLimit = 64 * 1024 * 1024
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        cfg.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    // Strip Authorization & X-Device-Id when redirecting off Shyni server origin
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let urlStr = request.url?.absoluteString {
            if urlStr.lowercased().contains("err_page") {
                completionHandler(nil)
                return
            }
            if !ShyniApi.isCredentialOrigin(urlStr) {
                var stripped = request
                stripped.setValue(nil, forHTTPHeaderField: "Authorization")
                stripped.setValue(nil, forHTTPHeaderField: "X-Device-Id")
                completionHandler(stripped)
                return
            }
        }
        completionHandler(request)
    }

    static func cacheKey(for urlString: String) -> String {
        let norm = ShyniApi.originalGenieArt(urlString)
        let digest = SHA256.hash(data: Data(norm.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func image(urlString: String?, localPath: String? = nil) async -> UIImage? {
        if let localPath, FileManager.default.fileExists(atPath: localPath) {
            if let mem = memory.object(forKey: localPath as NSString) { return mem }
            if let img = UIImage(contentsOfFile: localPath) {
                memory.setObject(img, forKey: localPath as NSString)
                return img
            }
        }
        guard let urlString = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !urlString.isEmpty else { return nil }
        if urlString.hasPrefix("file://") {
            let p = URL(string: urlString)?.path ?? ""
            return UIImage(contentsOfFile: p)
        }
        guard urlString.hasPrefix("http://") || urlString.hasPrefix("https://") else { return nil }

        let key = Self.cacheKey(for: urlString)
        if let mem = memory.object(forKey: key as NSString) { return mem }

        let diskURL = diskDir.appendingPathComponent("\(key).bin")
        if let data = try? Data(contentsOf: diskURL), let img = UIImage(data: data) {
            memory.setObject(img, forKey: key as NSString, cost: data.count)
            return img
        }

        // Check TTL
        let now = Date().timeIntervalSince1970
        lock.lock()
        if let dead = deadMap[key], now - dead < Self.deadTTL { lock.unlock(); return nil }
        if let fail = failMap[key], now - fail < Self.failureTTL { lock.unlock(); return nil }
        if let existing = inFlight[key] {
            lock.unlock()
            return await existing.value
        }
        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            defer {
                self.lock.lock()
                self.inFlight.removeValue(forKey: key)
                self.lock.unlock()
            }
            let candidates = Self.candidateURLs(from: urlString)
            for (idx, candidate) in candidates.enumerated() {
                if let (data, img) = await self.downloadImage(from: candidate) {
                    try? data.write(to: diskURL, options: .atomic)
                    self.memory.setObject(img, forKey: key as NSString, cost: data.count)
                    self.pruneIfNeeded()
                    return img
                }
                if idx == candidates.count - 1 {
                    self.lock.lock()
                    self.failMap[key] = Date().timeIntervalSince1970
                    self.lock.unlock()
                }
            }
            return nil
        }
        inFlight[key] = task
        lock.unlock()
        return await task.value
    }

    func downloadToFile(urlString: String, destination: URL) async -> Bool {
        guard let url = URL(string: ShyniApi.upscaleGenieArt(urlString)) else { return false }
        let candidates = Self.candidateURLs(from: url.absoluteString)
        for cand in candidates {
            if let (data, _) = await downloadImage(from: cand) {
                do {
                    try data.write(to: destination, options: .atomic)
                    return true
                } catch {
                    return false
                }
            }
        }
        return false
    }

    func clearAll() {
        memory.removeAllObjects()
        lock.lock()
        deadMap.removeAll()
        failMap.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: diskDir)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    private static func candidateURLs(from urlString: String) -> [String] {
        let up = ShyniApi.upscaleGenieArt(urlString)
        let orig = ShyniApi.originalGenieArt(urlString)
        return up == orig ? [up] : [up, orig]
    }

    private func downloadImage(from urlString: String) async -> (Data, UIImage)? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        if let tok = await ShyniApi.shared.browseTokenForURL(urlString) {
            req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
            req.setValue(PrefsStore.shared.deviceId, forHTTPHeaderField: "X-Device-Id")
        }
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            if http.statusCode == 404 || http.statusCode == 410 {
                let k = Self.cacheKey(for: urlString)
                lock.lock()
                deadMap[k] = Date().timeIntervalSince1970
                lock.unlock()
                return nil
            }
            guard (200..<300).contains(http.statusCode), data.count >= 12, let img = UIImage(data: data) else {
                return nil
            }
            return (data, img)
        } catch {
            return nil
        }
    }

    private func pruneIfNeeded() {
        DispatchQueue.global(qos: .background).async { [diskDir] in
            let fm = FileManager.default
            guard let files = try? fm.contentsOfDirectory(at: diskDir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
            var total: Int64 = 0
            var entries: [(url: URL, size: Int64, date: Date)] = []
            for f in files {
                if let vals = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
                    let s = Int64(vals.fileSize ?? 0)
                    total += s
                    entries.append((f, s, vals.contentModificationDate ?? .distantPast))
                }
            }
            guard total > Self.maxDiskBytes else { return }
            for item in entries.sorted(by: { $0.date < $1.date }) {
                try? fm.removeItem(at: item.url)
                total -= item.size
                if total <= (Self.maxDiskBytes * 8) / 10 { break }
            }
        }
    }
}

/// Drop-in SwiftUI artwork view with Shimmer loading and LetterTile fallback.
struct ShyniArtworkView: View {
    let urlString: String?
    var localPath: String? = nil
    var title: String = ""
    var cornerRadius: CGFloat = ShyniTheme.coverCorner
    var isCircular: Bool = false
    var onImageLoaded: ((UIImage) -> Void)? = nil

    @State private var loaded: UIImage?
    @State private var failed = false

    private var loadId: String { "\(localPath ?? "")|\(urlString ?? "")" }

    var body: some View {
        Group {
            if let img = loaded {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else if failed || ((urlString?.isEmpty ?? true) && (localPath?.isEmpty ?? true)) {
                LetterTileView(title: title, fontSize: 22, cornerRadius: isCircular ? 999 : cornerRadius)
            } else {
                ShimmerView()
            }
        }
        .clipShape(isCircular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
        .task(id: loadId) {
            failed = false
            loaded = nil
            guard !(urlString?.isEmpty ?? true) || !(localPath?.isEmpty ?? true) else {
                failed = true
                return
            }
            let img = await ArtworkCache.shared.image(urlString: urlString, localPath: localPath)
            if let img {
                loaded = img
                onImageLoaded?(img)
            } else {
                failed = true
            }
        }
    }
}

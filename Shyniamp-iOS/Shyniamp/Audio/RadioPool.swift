import Foundation

/// Exact port of RadioPool.java — pre-fetches & polls endless radio mixes with LRU cache and failure latch.
actor RadioPool {
    static let shared = RadioPool()

    private static let maxCached = 4
    private static let failureLatchMs: Int64 = 60_000
    private static let maxPollAttempts = 60

    private var completed: [String: [Track]] = [:]
    private var completedOrder: [String] = []
    private var failedAt: [String: Int64] = [:]
    private var loadingKey: String?
    private var pendingSeed: (key: String, seed: QueueItem, artistCodes: [String])?

    private init() {}

    static func seedKey(for seed: QueueItem, queueArtistCodes: [String], basisQueue: Bool) -> String {
        let base = "\(seed.originKey):\(seed.lib):\(seed.itemId)"
        guard basisQueue && !queueArtistCodes.isEmpty else { return base }
        let sorted = Array(Set(queueArtistCodes.prefix(50))).sorted().joined(separator: ",")
        return "\(base)|q:\(sorted.hashValue)"
    }

    func hasReady(for key: String) -> Bool {
        completed[key] != nil
    }

    func isLoading(for key: String) -> Bool {
        loadingKey == key
    }

    func consumeReady(for key: String) -> [Track]? {
        guard let tracks = completed.removeValue(forKey: key) else { return nil }
        completedOrder.removeAll { $0 == key }
        return tracks
    }

    func prefetch(seed: QueueItem, queueArtistCodes: [String], basisQueue: Bool) {
        let key = Self.seedKey(for: seed, queueArtistCodes: queueArtistCodes, basisQueue: basisQueue)
        if completed[key] != nil || loadingKey == key { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if let failed = failedAt[key], nowMs - failed < Self.failureLatchMs { return }

        if loadingKey != nil {
            pendingSeed = (key, seed, queueArtistCodes)
            return
        }
        loadingKey = key
        Task {
            await self.runFetch(key: key, seed: seed, artistCodes: basisQueue ? queueArtistCodes : [])
        }
    }

    func fetchNow(seed: QueueItem, queueArtistCodes: [String], basisQueue: Bool) async -> [Track] {
        let key = Self.seedKey(for: seed, queueArtistCodes: queueArtistCodes, basisQueue: basisQueue)
        if let ready = consumeReady(for: key) { return ready }
        // Poll wait if already loading
        if loadingKey == key {
            for _ in 0..<180 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if let ready = consumeReady(for: key) { return ready }
                if loadingKey != key { break }
            }
        }
        do {
            let reqId = try await ShyniApi.shared.radioStart(seed: seed, queueArtistCodes: basisQueue ? queueArtistCodes : [])
            for _ in 0..<Self.maxPollAttempts {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                if let tracks = try await ShyniApi.shared.radioPoll(requestId: reqId), !tracks.isEmpty {
                    return tracks
                }
            }
        } catch {
            failedAt[key] = Int64(Date().timeIntervalSince1970 * 1000)
        }
        return []
    }

    private func runFetch(key: String, seed: QueueItem, artistCodes: [String]) async {
        defer {
            loadingKey = nil
            if let next = pendingSeed {
                pendingSeed = nil
                loadingKey = next.key
                Task { await self.runFetch(key: next.key, seed: next.seed, artistCodes: next.artistCodes) }
            }
        }
        do {
            let reqId = try await ShyniApi.shared.radioStart(seed: seed, queueArtistCodes: artistCodes)
            for _ in 0..<Self.maxPollAttempts {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                if let tracks = try await ShyniApi.shared.radioPoll(requestId: reqId) {
                    if !tracks.isEmpty {
                        completed[key] = tracks
                        completedOrder.removeAll { $0 == key }
                        completedOrder.append(key)
                        while completedOrder.count > Self.maxCached {
                            let evict = completedOrder.removeFirst()
                            completed.removeValue(forKey: evict)
                        }
                    } else {
                        failedAt[key] = Int64(Date().timeIntervalSince1970 * 1000)
                    }
                    return
                }
            }
        } catch {
            failedAt[key] = Int64(Date().timeIntervalSince1970 * 1000)
        }
    }
}

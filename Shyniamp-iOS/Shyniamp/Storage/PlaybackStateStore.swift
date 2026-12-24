import Foundation

/// Atomic JSON persistence matching PlaybackStateStore.java (SCHEMA = 1, MAX_ITEMS = 2000).
enum PlaybackStateStore {
    static let schema = 1
    static let maxItems = 2000

    struct State: Codable {
        let schema: Int
        let owner: String
        let savedAt: Int64
        let index: Int
        let positionMs: Int64
        let shuffle: Bool
        let repeatMode: Int
        let items: [QueueItem]
    }

    private static let queue = DispatchQueue(label: "shyniamp.playback-state", qos: .utility)

    private static var fileURL: URL {
        let docs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        return docs.appendingPathComponent("playback_state.json")
    }

    static func save(
        items: [QueueItem],
        index: Int,
        positionMs: Int64,
        shuffle: Bool,
        repeatMode: RepeatMode
    ) {
        guard let owner = PrefsStore.shared.currentOwnerKey, !items.isEmpty else { return }
        let clampedItems = Array(items.prefix(maxItems))
        let safeIdx = max(0, min(clampedItems.count - 1, index))
        let state = State(
            schema: schema,
            owner: owner,
            savedAt: Int64(Date().timeIntervalSince1970 * 1000),
            index: safeIdx,
            positionMs: max(0, positionMs),
            shuffle: shuffle,
            repeatMode: repeatMode.rawValue,
            items: clampedItems
        )
        queue.async {
            let url = fileURL
            let tmp = url.appendingPathExtension("tmp")
            guard let data = try? JSONEncoder().encode(state) else { return }
            do {
                try data.write(to: tmp, options: .atomic)
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                try FileManager.default.moveItem(at: tmp, to: url)
            } catch {
                try? FileManager.default.removeItem(at: tmp)
            }
        }
    }

    static func load() -> State? {
        guard let owner = PrefsStore.shared.currentOwnerKey else { return nil }
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(State.self, from: data),
              state.schema == schema,
              state.owner == owner,
              !state.items.isEmpty,
              state.items.count <= maxItems else {
            return nil
        }
        return state
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

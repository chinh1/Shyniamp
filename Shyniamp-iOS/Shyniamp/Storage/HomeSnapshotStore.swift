import Foundation

struct HomeSnapshotData: Codable {
    var quickPicks: [Track] = []
    var playlists: [Playlist] = []
    var systemPlaylists: [Playlist] = []
    var preferredArtists: [PreferredArtist] = []
    var recentAlbums: [Album] = []
    var libraries: [Library] = []
    var savedAt: Int64 = 0
}

enum HomeSnapshotStore {
    private static func fileURL() -> URL {
        let docs = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("home_snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let sKey = PrefsStore.shared.serverKey
        let oKey = PrefsStore.shared.username.replacingOccurrences(of: "/", with: "_")
        return dir.appendingPathComponent("home_snapshot_\(sKey)_\(oKey).json")
    }

    static func load() -> HomeSnapshotData? {
        guard PrefsStore.shared.configured else { return nil }
        let url = fileURL()
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(HomeSnapshotData.self, from: data)
    }

    static func save(_ snapshot: HomeSnapshotData) {
        guard PrefsStore.shared.configured else { return }
        var copy = snapshot
        copy.savedAt = Int64(Date().timeIntervalSince1970 * 1000)
        guard let data = try? JSONEncoder().encode(copy) else { return }
        try? data.write(to: fileURL(), options: .atomic)
    }

    static func clear() {
        let docs = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("home_snapshots", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }
}

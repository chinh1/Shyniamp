import Foundation

@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    static let kindAlbum = "album"
    static let kindPlaylist = "playlist"
    static let kindTrack = "track"
    static let maxEntries = 30
    static let originVersion = 2
    static let recentSearchMax = 10

    struct Entry: Codable, Equatable, Identifiable {
        let lib: Int
        let item: Int
        let title: String
        let artist: String
        let album: String
        var art: String? = nil
        let ts: Int64
        var albumId: Int = 0
        let kind: String
        var plid: Int? = nil
        var pkey: String? = nil
        var org: String = "local"
        var dur: Int64 = 0
        var acct: String = ""
        var orgv: Int = 2

        var id: String { "\(kind)|\(org)|\(lib)|\(item)|\(albumId)|\(plid ?? -1)|\(pkey ?? "")" }
        var isPlaylist: Bool { kind == HistoryStore.kindPlaylist }
        var isAlbum: Bool { kind == HistoryStore.kindAlbum }
    }

    struct LikedEntry: Codable, Equatable, Identifiable {
        let track: Track
        let addedAt: Int64
        let accountKey: String

        var id: String { "\(track.originKey):\(track.lib):\(track.itemId)" }
    }

    private let defaults = UserDefaults.standard
    private let historyKey = "shyniamp_history_entries"
    private let likedKey = "shyniamp_liked_entries"
    private let searchKey = "shyniamp_search_recent"

    private(set) var allHistory: [Entry] = []
    private(set) var allLiked: [LikedEntry] = []
    private(set) var recentSearches: [String] = []

    private init() {
        load()
    }

    var currentAccountKey: String {
        let url = PrefsStore.shared.serverUrl.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let user = PrefsStore.shared.username.trimmingCharacters(in: .whitespaces)
        return "\(url)\n\(user)"
    }

    private func load() {
        if let raw = defaults.data(forKey: historyKey),
           let decoded = try? JSONDecoder().decode([Entry].self, from: raw) {
            allHistory = decoded.filter { $0.isPlaylist || $0.orgv >= Self.originVersion || $0.org != "local" }
        }
        if let raw = defaults.data(forKey: likedKey),
           let decoded = try? JSONDecoder().decode([LikedEntry].self, from: raw) {
            allLiked = decoded
        }
        if let raw = defaults.stringArray(forKey: searchKey) {
            recentSearches = raw
        }
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(allHistory) {
            defaults.set(data, forKey: historyKey)
        }
    }

    private func saveLiked() {
        if let data = try? JSONEncoder().encode(allLiked) {
            defaults.set(data, forKey: likedKey)
        }
    }

    private func saveSearches() {
        defaults.set(recentSearches, forKey: searchKey)
    }

    // MARK: History

    var recentEntries: [Entry] {
        let acct = currentAccountKey
        return allHistory.filter { $0.acct == acct }.sorted { $0.ts > $1.ts }
    }

    func record(queueItem: QueueItem) {
        guard !queueItem.isDownloaded else { return }
        let acct = currentAccountKey
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let httpArt = (queueItem.artworkUrl?.hasPrefix("http") == true) ? queueItem.artworkUrl : nil

        let entry: Entry
        if let plid = queueItem.playlistId {
            entry = Entry(
                lib: 0, item: 0, title: queueItem.album.isEmpty ? queueItem.title : queueItem.album,
                artist: queueItem.artist, album: queueItem.album, art: httpArt, ts: now,
                kind: Self.kindPlaylist, plid: plid, pkey: nil, org: "local",
                dur: queueItem.durationMs, acct: acct, orgv: Self.originVersion
            )
        } else if let pkey = queueItem.presetKey, !pkey.isEmpty {
            entry = Entry(
                lib: 0, item: 0, title: queueItem.album.isEmpty ? queueItem.title : queueItem.album,
                artist: queueItem.artist, album: queueItem.album, art: httpArt, ts: now,
                kind: Self.kindPlaylist, plid: nil, pkey: pkey, org: "local",
                dur: queueItem.durationMs, acct: acct, orgv: Self.originVersion
            )
        } else if let albumId = queueItem.albumId, albumId > 0 {
            entry = Entry(
                lib: queueItem.lib, item: queueItem.itemId,
                title: queueItem.album.isEmpty ? queueItem.title : queueItem.album,
                artist: queueItem.artist, album: queueItem.album, art: httpArt, ts: now,
                albumId: albumId, kind: Self.kindAlbum, org: queueItem.originKey,
                dur: queueItem.durationMs, acct: acct, orgv: Self.originVersion
            )
        } else {
            entry = Entry(
                lib: queueItem.lib, item: queueItem.itemId,
                title: queueItem.title, artist: queueItem.artist, album: queueItem.album,
                art: httpArt, ts: now, albumId: 0, kind: Self.kindTrack,
                org: queueItem.originKey, dur: queueItem.durationMs, acct: acct, orgv: Self.originVersion
            )
        }

        allHistory.removeAll { $0.acct == acct && $0.id == entry.id }
        allHistory.insert(entry, at: 0)
        // Trim to MAX per account
        var perAcct = 0
        allHistory = allHistory.filter {
            if $0.acct == acct {
                perAcct += 1
                return perAcct <= Self.maxEntries
            }
            return true
        }
        saveHistory()
    }

    func recordPlaylist(playlist: Playlist) {
        let acct = currentAccountKey
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let httpArt = (playlist.coverUrl?.hasPrefix("http") == true) ? playlist.coverUrl : nil
        let entry = Entry(
            lib: 0, item: 0, title: playlist.name, artist: "재생목록", album: playlist.name,
            art: httpArt, ts: now, kind: Self.kindPlaylist,
            plid: playlist.id, pkey: playlist.presetKey, org: "local",
            dur: (playlist.totalDurationSec ?? 0) * 1000, acct: acct, orgv: Self.originVersion
        )
        allHistory.removeAll { $0.acct == acct && $0.id == entry.id }
        allHistory.insert(entry, at: 0)
        saveHistory()
    }

    func recordAlbum(album: Album, artistName: String = "") {
        let acct = currentAccountKey
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let httpArt = (album.thumbUrl?.hasPrefix("http") == true) ? album.thumbUrl : nil
        let entry = Entry(
            lib: album.lib, item: album.id, title: album.title,
            artist: artistName.isEmpty ? (album.artistTitle ?? "") : artistName,
            album: album.title, art: httpArt, ts: now, albumId: album.id,
            kind: Self.kindAlbum, org: album.originKey, dur: 0, acct: acct, orgv: Self.originVersion
        )
        allHistory.removeAll { $0.acct == acct && $0.id == entry.id }
        allHistory.insert(entry, at: 0)
        saveHistory()
    }

    func clearHistory() {
        let acct = currentAccountKey
        allHistory.removeAll { $0.acct == acct }
        saveHistory()
    }

    func removeHistory(entry: Entry) {
        allHistory.removeAll { $0.acct == entry.acct && $0.id == entry.id }
        saveHistory()
    }

    // MARK: Liked Tracks

    var likedTracks: [Track] {
        let acct = currentAccountKey
        return allLiked
            .filter { $0.accountKey == acct }
            .sorted { $0.addedAt > $1.addedAt }
            .map(\.track)
    }

    func isLiked(originKey: String, lib: Int, itemId: Int) -> Bool {
        let acct = currentAccountKey
        return allLiked.contains {
            $0.accountKey == acct
            && $0.track.originKey == originKey
            && $0.track.lib == lib
            && $0.track.itemId == itemId
        }
    }

    @discardableResult
    func toggleLike(track: Track) -> Bool {
        let acct = currentAccountKey
        if let idx = allLiked.firstIndex(where: {
            $0.accountKey == acct
            && $0.track.originKey == track.originKey
            && $0.track.lib == track.lib
            && $0.track.itemId == track.itemId
        }) {
            allLiked.remove(at: idx)
            saveLiked()
            return false
        } else {
            var cleaned = track
            if let art = cleaned.artworkUrl, !art.hasPrefix("http") {
                cleaned.artworkUrl = nil
            }
            let entry = LikedEntry(
                track: cleaned,
                addedAt: Int64(Date().timeIntervalSince1970 * 1000),
                accountKey: acct
            )
            allLiked.insert(entry, at: 0)
            saveLiked()
            return true
        }
    }

    func addLike(track: Track) {
        guard !isLiked(originKey: track.originKey, lib: track.lib, itemId: track.itemId) else { return }
        _ = toggleLike(track: track)
    }

    func removeLike(track: Track) {
        let acct = currentAccountKey
        allLiked.removeAll {
            $0.accountKey == acct
            && $0.track.originKey == track.originKey
            && $0.track.lib == track.lib
            && $0.track.itemId == track.itemId
        }
        saveLiked()
    }

    // MARK: Recent Searches

    func addSearchQuery(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        recentSearches.removeAll { $0.caseInsensitiveCompare(q) == .orderedSame }
        recentSearches.insert(q, at: 0)
        if recentSearches.count > Self.recentSearchMax {
            recentSearches = Array(recentSearches.prefix(Self.recentSearchMax))
        }
        saveSearches()
    }

    func removeSearchQuery(_ query: String) {
        recentSearches.removeAll { $0 == query }
        saveSearches()
    }

    func clearSearchQueries() {
        recentSearches.removeAll()
        saveSearches()
    }
}

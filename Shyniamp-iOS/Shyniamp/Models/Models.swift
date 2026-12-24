import Foundation

struct ServerProfile: Codable, Equatable, Identifiable, Hashable {
    var name: String
    var url: String
    var username: String
    var password: String

    var id: String { "\(trimmedURL)|\(username)" }
    var trimmedURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
    var normalizedURL: String { trimmedURL.lowercased() }
}

struct LibRef: Codable, Equatable, Hashable {
    let lib: Int
    var remoteServerId: Int? = nil
    var serverName: String? = nil
    var baseUrl: String? = nil

    var isRemote: Bool { remoteServerId != nil }
    var originKey: String {
        if let rid = remoteServerId { return "r\(rid)" }
        return "local"
    }
    var cacheKey: String { "\(originKey):\(lib)" }
    var federatedId: String { "\(originKey):\(lib)" }

    static func from(lib: Int, originKey: String?, baseUrl: String? = nil, serverName: String? = nil) -> LibRef {
        guard let ok = originKey, ok.hasPrefix("r"), let rid = Int(ok.dropFirst()) else {
            return LibRef(lib: lib)
        }
        return LibRef(lib: lib, remoteServerId: rid, serverName: serverName, baseUrl: baseUrl)
    }
}

struct Library: Codable, Equatable, Identifiable, Hashable {
    let id: Int
    let name: String
    let type: String
    var remoteServerId: Int? = nil
    var serverName: String? = nil
    var baseUrl: String? = nil
    var federatedId: String
    var reachable: Bool = true
    // Decoration fields populated asynchronously
    var coverUrl: String? = nil
    var albumCount: Int = 0
    var trackTotal: Int? = nil

    var listId: String { federatedId }
    var isRemote: Bool { remoteServerId != nil }
    var originKey: String {
        if let rid = remoteServerId { return "r\(rid)" }
        return "local"
    }
    var cacheKey: String { "\(originKey):\(id)" }
    var isMusic: Bool {
        let lower = type.lowercased()
        return lower == "music" || lower == "audio" || lower == "music_locked"
    }
    var ref: LibRef {
        LibRef(lib: id, remoteServerId: remoteServerId, serverName: serverName, baseUrl: baseUrl)
    }

    init(
        id: Int,
        name: String,
        type: String,
        remoteServerId: Int? = nil,
        serverName: String? = nil,
        baseUrl: String? = nil,
        federatedId: String? = nil,
        reachable: Bool = true,
        coverUrl: String? = nil,
        albumCount: Int = 0,
        trackTotal: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.remoteServerId = remoteServerId
        self.serverName = serverName
        self.baseUrl = baseUrl
        self.federatedId = federatedId ?? (remoteServerId.map { "r\($0):\(id)" } ?? "local:\(id)")
        self.reachable = reachable
        self.coverUrl = coverUrl
        self.albumCount = albumCount
        self.trackTotal = trackTotal
    }
}

struct Artist: Codable, Equatable, Identifiable, Hashable {
    let lib: Int
    let id: Int
    let title: String
    var thumbUrl: String? = nil
    var addedAt: String? = nil
    var originKey: String = "local"
    var metadataCode: String? = nil

    var uniqueKey: String { "\(originKey):\(lib):\(id)" }
}

struct SimilarArtist: Codable, Equatable, Hashable {
    var id: Int? = nil
    let name: String
    var thumbUrl: String? = nil
    var code: String? = nil
    var originKey: String? = nil
    var lib: Int? = nil
}

struct ArtistInfo: Codable, Equatable, Hashable {
    var metadataCode: String? = nil
    var thumbUrl: String? = nil
    var summary: String? = nil
    var similar: [SimilarArtist] = []
}

struct Album: Codable, Equatable, Identifiable, Hashable {
    let lib: Int
    let id: Int
    let title: String
    var year: Int? = nil
    var thumbUrl: String? = nil
    var addedAt: String? = nil
    var trackCount: Int? = nil
    var originKey: String = "local"
    var artistTitle: String? = nil

    var uniqueKey: String { "\(originKey):\(lib):\(id)" }
}

struct AlbumDetail: Codable, Equatable, Hashable {
    var year: Int? = nil
    var summary: String? = nil
    var releasedAt: String? = nil
    var genres: [String] = []
    var studio: String? = nil
    var producers: String? = nil
    var artistId: Int? = nil
    var artistName: String? = nil
    var thumbUrl: String? = nil
}

struct Track: Codable, Equatable, Identifiable, Hashable {
    let lib: Int
    let itemId: Int
    let title: String
    let artist: String
    let album: String
    let durationMs: Int64
    var artworkUrl: String? = nil
    var codec: String? = nil
    var entryId: Int? = nil
    var originKey: String = "local"
    var trackNumber: Int? = nil
    var sampleRateHz: Int? = nil
    var bitDepth: Int? = nil
    var bitrateKbps: Int? = nil
    var albumId: Int? = nil

    var id: String { "\(originKey):\(lib):\(itemId):\(entryId ?? -1)" }
    var trackIdentity: String { "\(originKey):\(lib):\(itemId)" }
}

struct TrackContext: Codable, Equatable, Hashable {
    let albumId: Int
    let albumTitle: String
    var albumArt: String? = nil
    let artistId: Int
    let artistName: String
}

struct Playlist: Codable, Equatable, Identifiable, Hashable {
    var id: Int? = nil
    let name: String
    var trackCount: Int? = nil
    var coverUrl: String? = nil
    var presetKey: String? = nil
    var totalDurationSec: Int64? = nil
    var playbackMode: String? = nil
    var updatedAt: String? = nil

    var uniqueKey: String {
        if let presetKey { return "sys:\(presetKey)" }
        return "pl:\(id ?? -1)"
    }
    var isSystem: Bool { presetKey != nil }
    var isArtistMix: Bool { presetKey == "artist_mix" || playbackMode == "radio" }
}

struct PlaylistDetail: Equatable {
    let playlist: Playlist
    let tracks: [Track]
    let readOnly: Bool
    let canReorder: Bool
    let acceptsAdditions: Bool
}

struct ResolvedStream: Equatable {
    let url: String
    let transcode: Bool
    var partId: Int = 0
    var metadataItemId: Int? = nil
    var libraryViewId: Int? = nil
    var viewItemId: Int? = nil
}

struct PreferredArtist: Codable, Equatable, Identifiable, Hashable {
    let code: String
    let title: String
    var thumbUrl: String? = nil
    var id: String { code }
}

struct SearchHit: Codable, Equatable, Identifiable, Hashable {
    let kind: Int // 1=artist, 2=album, 4=track
    let lib: Int
    let itemId: Int
    let title: String
    let subtitle: String
    var thumbUrl: String? = nil
    var originKey: String = "local"
    var albumTitle: String = ""

    var id: String { "\(originKey):\(kind):\(lib):\(itemId)" }
}

struct LyricEntry: Equatable {
    let id: Int
    let format: String
    let available: Bool
}

struct FormatParts: Equatable {
    var codec: String? = nil
    var rateHz: Int? = nil
    var bits: Int? = nil
    var bitrateKbps: Int? = nil
    var durationMs: Int64 = 0
}

struct HomeSectionsResult: Equatable {
    var quickPicks: [Track] = []
    var recentAlbums: [Album] = []
}

struct PlaylistCoverPicks: Equatable {
    let arts: [String]
    let trackCount: Int?
}

struct LibraryDecoration: Equatable {
    var coverUrl: String? = nil
    var albumCount: Int = 0
    var trackTotal: Int? = nil
}

enum AddResult: Equatable {
    case added
    case alreadyPresent
}

struct BatchAddResult: Equatable {
    let added: Int
    let duplicates: Int
    let error: String?
}

enum QueueTab: Int, CaseIterable, Identifiable {
    case prev = 0
    case next = 1
    case radio = 2

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .prev: return "이전 트랙"
        case .next: return "다음 트랙"
        case .radio: return "라디오"
        }
    }
}

struct QueueItem: Codable, Equatable, Identifiable, Hashable {
    var uid: String = UUID().uuidString
    let mediaId: String
    let lib: Int
    let itemId: Int
    let title: String
    let artist: String
    let album: String
    var durationMs: Int64
    var artworkUrl: String? = nil
    var codec: String? = nil
    var sampleRateHz: Int? = nil
    var bitDepth: Int? = nil
    var bitrateKbps: Int? = nil
    var originKey: String = "local"
    var isRadio: Bool = false
    var downloadFile: String? = nil
    var downloadLyrics: String? = nil
    var downloadCollection: String? = nil
    var artworkFile: String? = nil
    var albumId: Int? = nil
    var playlistId: Int? = nil
    var presetKey: String? = nil

    var id: String { uid }
    var isDownloaded: Bool { downloadFile != nil }
    var trackIdentity: String { "\(originKey):\(lib):\(itemId)" }

    func toTrack() -> Track {
        Track(
            lib: lib,
            itemId: itemId,
            title: title,
            artist: artist,
            album: album,
            durationMs: durationMs,
            artworkUrl: artworkUrl,
            codec: codec,
            originKey: originKey,
            sampleRateHz: sampleRateHz,
            bitDepth: bitDepth,
            bitrateKbps: bitrateKbps,
            albumId: albumId
        )
    }

    static func from(
        track: Track,
        context: String = "s",
        albumId: Int? = nil,
        playlistId: Int? = nil,
        presetKey: String? = nil,
        isRadio: Bool = false,
        downloadFile: String? = nil,
        downloadLyrics: String? = nil,
        downloadCollection: String? = nil,
        artworkFile: String? = nil
    ) -> QueueItem {
        let mid: String
        switch context {
        case "a": mid = "trk:a:\(track.lib):\(albumId ?? track.albumId ?? 0):\(track.itemId):\(track.originKey)"
        case "p": mid = "trk:p:\(playlistId ?? 0):\(track.lib):\(track.itemId):\(track.originKey)"
        case "lk": mid = "trk:lk:\(track.lib):\(track.itemId):\(track.originKey)"
        case "qp": mid = "trk:qp:\(track.lib):\(track.itemId):\(track.originKey)"
        case "rc": mid = "trk:rc:\(track.lib):\(track.itemId):\(track.originKey)"
        case "sp": mid = "trk:sp:\(presetKey ?? ""):\(track.lib):\(track.itemId):\(track.originKey)"
        default: mid = "trk:s:\(track.lib):\(track.itemId):\(track.originKey)"
        }
        return QueueItem(
            mediaId: mid,
            lib: track.lib,
            itemId: track.itemId,
            title: track.title,
            artist: track.artist,
            album: track.album,
            durationMs: track.durationMs,
            artworkUrl: track.artworkUrl,
            codec: track.codec,
            sampleRateHz: track.sampleRateHz,
            bitDepth: track.bitDepth,
            bitrateKbps: track.bitrateKbps,
            originKey: track.originKey,
            isRadio: isRadio,
            downloadFile: downloadFile,
            downloadLyrics: downloadLyrics,
            downloadCollection: downloadCollection,
            artworkFile: artworkFile,
            albumId: albumId ?? track.albumId,
            playlistId: playlistId,
            presetKey: presetKey
        )
    }
}

enum RepeatMode: Int, Codable, Equatable {
    case off = 0
    case one = 1
    case all = 2

    /// Matches Android PlaybackService ACTION_TOGGLE_REPEAT cycle: OFF -> ALL -> ONE -> OFF
    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var koreanLabel: String {
        switch self {
        case .off: return "반복 끄기"
        case .all: return "전체 반복"
        case .one: return "한 곡 반복"
        }
    }
}

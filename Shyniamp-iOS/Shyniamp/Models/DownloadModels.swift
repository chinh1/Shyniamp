import Foundation

enum DownloadKind: String, Codable, Equatable {
    case album = "ALBUM"
    case playlist = "PLAYLIST"
    case artist = "ARTIST"
    case track = "TRACK"

    var label: String {
        switch self {
        case .album: return "앨범"
        case .playlist: return "재생목록"
        case .artist: return "가수"
        case .track: return "곡"
        }
    }
}

enum SyncOutcome: Equatable {
    case startedSync
    case startedResume
    case excludedTrack
    case active
    case otherServer
    case otherAccount
    case notFound
}

struct SyncResult: Equatable {
    let outcome: SyncOutcome
    let message: String
}

struct DArtistDetail: Codable, Equatable, Hashable {
    var summary: String? = nil
    var metadataCode: String? = nil
    var similar: [SimilarArtist] = []
}

struct DAlbum: Codable, Equatable, Hashable, Identifiable {
    let lib: Int
    let id: Int
    let originKey: String
    let title: String
    var year: Int? = nil
    var thumbUrl: String? = nil
    var artFileName: String? = nil
    var detail: AlbumDetail? = nil

    var key: String { "\(originKey):\(lib):\(id)" }
}

struct DTrack: Codable, Equatable, Hashable, Identifiable {
    let lib: Int
    let itemId: Int
    let originKey: String
    let title: String
    let artist: String
    let album: String
    var durationMs: Int64
    var artworkUrl: String? = nil
    var codec: String? = nil
    var trackNumber: Int? = nil
    var albumId: Int? = nil
    var sampleRateHz: Int? = nil
    var bitDepth: Int? = nil
    var bitrateKbps: Int? = nil
    var fileName: String? = nil
    var artFileName: String? = nil
    var lyricsFileName: String? = nil
    var sharedFileName: String? = nil
    var sharedLyricsFileName: String? = nil
    var lyricsChecked: Bool = false
    var lyricsFormats: [String]? = nil
    var bytes: Int64 = 0
    var done: Bool = false
    var error: String? = nil

    var id: String { "\(originKey):\(lib):\(itemId)" }
    var identity: String { "\(originKey):\(lib):\(itemId)" }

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
            trackNumber: trackNumber,
            sampleRateHz: sampleRateHz,
            bitDepth: bitDepth,
            bitrateKbps: bitrateKbps,
            albumId: albumId
        )
    }
}

struct DownloadCollection: Codable, Equatable, Identifiable {
    var v: Int = 1
    let id: String
    let kind: DownloadKind
    var title: String
    var subtitle: String
    var artworkUrl: String? = nil
    var artFileName: String? = nil
    let serverKey: String
    var ownerKey: String? = nil
    let sourceLib: Int
    let sourceId: Int
    let originKey: String
    var presetKey: String? = nil
    let createdAt: Int64
    var updatedAt: Int64
    var error: String? = nil
    var albumDetail: AlbumDetail? = nil
    var artistDetail: DArtistDetail? = nil
    var albums: [DAlbum] = []
    var tracks: [DTrack] = []

    var totalBytes: Int64 { tracks.reduce(0) { $0 + $1.bytes } }
    var doneCount: Int { tracks.filter(\.done).count }
    var isComplete: Bool { !tracks.isEmpty && tracks.allSatisfy(\.done) }
    var hasFailed: Bool { tracks.contains { !$0.done && ($0.error?.isEmpty == false) } }
}

struct DownloadAlbumGroup: Identifiable, Equatable {
    let key: String
    let title: String
    var year: Int? = nil
    var thumbUrl: String? = nil
    var artFileName: String? = nil
    var detail: AlbumDetail? = nil
    let trackIndices: [Int]
    var albumId: Int? = nil
    let lib: Int
    let originKey: String

    var id: String { key }
}

struct DeleteImpact: Equatable {
    let removing: Set<String>
    let remaining: Set<String>
}

struct DownloadedRef: Equatable {
    let collectionId: String
    let track: DTrack
    let audioURL: URL
    let artworkURL: URL?
    let lyricsURL: URL?
}

struct DownloadProgress: Equatable {
    let collectionId: String
    let doneTracks: Int
    let totalTracks: Int
    var currentTitle: String? = nil
    var fraction: Float
    var currentFraction: Float = 0
    var currentKnown: Bool = false
    var currentIdentity: String? = nil
}

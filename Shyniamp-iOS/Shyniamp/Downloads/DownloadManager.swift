import Foundation
import CryptoKit

/// Exact port of Downloads.java — offline download manager with _shared SHA-1 20-char dedup pool,
/// atomic manifest.json, 3-pass retry, cover & lyrics download, and delete impact calculation.
@Observable
final class DownloadManager {
    static let shared = DownloadManager()

    var collections: [DownloadCollection] = []
    var activeProgress: DownloadProgress? = nil
    var queuedIds: Set<String> = []
    var activeCollectionId: String? = nil

    private let rootDir: URL
    private let sharedDir: URL
    private var cancelledIds: Set<String> = []
    private var activeTask: Task<Void, Never>? = nil
    private var isWorking = false
    private let workQueue = DispatchQueue(label: "shyniamp.downloads", qos: .utility)

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        rootDir = docs.appendingPathComponent("downloads", isDirectory: true)
        sharedDir = rootDir.appendingPathComponent("_shared", isDirectory: true)
        try? FileManager.default.createDirectory(at: sharedDir, withIntermediateDirectories: true)
        reloadCollections()
        // Auto-resume interrupted downloads after 3 seconds (matches Downloads.init)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.resumeInterrupted()
        }
    }

    // MARK: Hashing & Paths

    private static func sha1Short(_ input: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(20).description
    }

    private func ownerPart() -> String {
        PrefsStore.shared.currentOwnerKey ?? "anon"
    }

    private func collectionDir(_ id: String) -> URL {
        rootDir.appendingPathComponent(id, isDirectory: true)
    }

    private func sharedAudioURL(key: String, ext: String) -> URL {
        sharedDir.appendingPathComponent("s_\(key).\(ext)")
    }

    private func sharedLyricsURL(key: String) -> URL {
        sharedDir.appendingPathComponent("s_\(key).lyrics.txt")
    }

    func coverURL(for collection: DownloadCollection) -> URL? {
        guard let fn = collection.artFileName else { return nil }
        let url = collectionDir(collection.id).appendingPathComponent(fn)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func audioURL(for track: DTrack, in collection: DownloadCollection) -> URL? {
        if let sf = track.sharedFileName {
            let u = sharedDir.appendingPathComponent(sf)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        if let f = track.fileName {
            let u = collectionDir(collection.id).appendingPathComponent(f)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    func lyricsURL(for track: DTrack, in collection: DownloadCollection) -> URL? {
        if let sf = track.sharedLyricsFileName {
            let u = sharedDir.appendingPathComponent(sf)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        if let f = track.lyricsFileName {
            let u = collectionDir(collection.id).appendingPathComponent(f)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    func trackArtURL(for track: DTrack, in collection: DownloadCollection) -> URL? {
        if let fn = track.artFileName {
            let u = collectionDir(collection.id).appendingPathComponent(fn)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return coverURL(for: collection)
    }

    func downloadedRef(originKey: String, lib: Int, itemId: Int) -> DownloadedRef? {
        let serverKey = PrefsStore.shared.serverKey
        for col in collections where col.serverKey == serverKey {
            if let t = col.tracks.first(where: { $0.done && $0.originKey == originKey && $0.lib == lib && $0.itemId == itemId }),
               let aUrl = audioURL(for: t, in: col) {
                return DownloadedRef(
                    collectionId: col.id,
                    track: t,
                    audioURL: aUrl,
                    artworkURL: trackArtURL(for: t, in: col),
                    lyricsURL: lyricsURL(for: t, in: col)
                )
            }
        }
        return nil
    }

    var totalBytes: Int64 {
        var seenShared = Set<String>()
        var sum: Int64 = 0
        for col in collections {
            for t in col.tracks where t.done {
                if let sf = t.sharedFileName {
                    if !seenShared.contains(sf) {
                        seenShared.insert(sf)
                        sum += t.bytes
                    }
                } else {
                    sum += t.bytes
                }
            }
        }
        return sum
    }

    func visibleCollections() -> [DownloadCollection] {
        let sKey = PrefsStore.shared.serverKey
        let oKey = PrefsStore.shared.currentOwnerKey
        return collections
            .filter { $0.serverKey == sKey && ($0.ownerKey == nil || $0.ownerKey == oKey) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    // MARK: Enqueue Downloads

    func enqueueAlbum(album: Album, artistName: String, tracks: [Track], detail: AlbumDetail?) {
        let sKey = PrefsStore.shared.serverKey
        let oKey = ownerPart()
        let id = Self.sha1Short("album|\(sKey)|\(oKey)|\(album.originKey)|\(album.lib)|\(album.id)")
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let dTracks = tracks.map { Self.toDTrack($0) }
        let col = DownloadCollection(
            id: id, kind: .album, title: album.title, subtitle: artistName,
            artworkUrl: album.thumbUrl ?? detail?.thumbUrl,
            serverKey: sKey, ownerKey: PrefsStore.shared.currentOwnerKey,
            sourceLib: album.lib, sourceId: album.id, originKey: album.originKey,
            createdAt: now, updatedAt: now, albumDetail: detail, tracks: dTracks
        )
        upsertAndEnqueue(col)
        ToastCenter.shared.show("'\(album.title)' 다운로드를 시작합니다")
    }

    func enqueuePlaylist(playlist: Playlist, tracks: [Track]) {
        let sKey = PrefsStore.shared.serverKey
        let oKey = ownerPart()
        let keyPart = playlist.presetKey ?? "\(playlist.id ?? 0)"
        let id = Self.sha1Short("playlist|\(sKey)|\(oKey)|\(keyPart)")
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let col = DownloadCollection(
            id: id, kind: .playlist, title: playlist.name, subtitle: "\(tracks.count)곡",
            artworkUrl: playlist.coverUrl,
            serverKey: sKey, ownerKey: PrefsStore.shared.currentOwnerKey,
            sourceLib: 0, sourceId: playlist.id ?? 0, originKey: "local",
            presetKey: playlist.presetKey, createdAt: now, updatedAt: now,
            tracks: tracks.map { Self.toDTrack($0) }
        )
        upsertAndEnqueue(col)
        ToastCenter.shared.show("'\(playlist.name)' 다운로드를 시작합니다")
    }

    func enqueueArtist(artist: Artist, info: ArtistInfo?, albums: [Album], tracks: [Track]) {
        let sKey = PrefsStore.shared.serverKey
        let oKey = ownerPart()
        let id = Self.sha1Short("artist|\(sKey)|\(oKey)|\(artist.originKey)|\(artist.lib)|\(artist.id)")
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let dAlbums = albums.map {
            DAlbum(lib: $0.lib, id: $0.id, originKey: $0.originKey, title: $0.title, year: $0.year, thumbUrl: $0.thumbUrl)
        }
        let dArtist = info.map { DArtistDetail(summary: $0.summary, metadataCode: $0.metadataCode, similar: $0.similar) }
        let col = DownloadCollection(
            id: id, kind: .artist, title: artist.title, subtitle: "앨범 \(albums.count)개 · \(tracks.count)곡",
            artworkUrl: artist.thumbUrl ?? info?.thumbUrl,
            serverKey: sKey, ownerKey: PrefsStore.shared.currentOwnerKey,
            sourceLib: artist.lib, sourceId: artist.id, originKey: artist.originKey,
            createdAt: now, updatedAt: now, artistDetail: dArtist, albums: dAlbums,
            tracks: tracks.map { Self.toDTrack($0) }
        )
        upsertAndEnqueue(col)
        ToastCenter.shared.show("'\(artist.title)' 다운로드를 시작합니다")
    }

    func enqueueTrack(_ track: Track) {
        let sKey = PrefsStore.shared.serverKey
        let oKey = ownerPart()
        let id = Self.sha1Short("track|\(sKey)|\(oKey)|\(track.originKey)|\(track.lib)|\(track.itemId)")
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let col = DownloadCollection(
            id: id, kind: .track, title: track.title, subtitle: track.artist,
            artworkUrl: track.artworkUrl,
            serverKey: sKey, ownerKey: PrefsStore.shared.currentOwnerKey,
            sourceLib: track.lib, sourceId: track.itemId, originKey: track.originKey,
            createdAt: now, updatedAt: now, tracks: [Self.toDTrack(track)]
        )
        upsertAndEnqueue(col)
        ToastCenter.shared.show("'\(track.title)' 다운로드를 시작합니다")
    }

    func resumeCollection(id: String) {
        guard collections.contains(where: { $0.id == id }) else { return }
        if activeCollectionId == id || queuedIds.contains(id) { return }
        cancelledIds.remove(id)
        queuedIds.insert(id)
        pumpQueue()
    }

    func retryAllFailed() {
        var count = 0
        for col in visibleCollections() where !col.isComplete && activeCollectionId != col.id {
            cancelledIds.remove(col.id)
            queuedIds.insert(col.id)
            count += 1
        }
        pumpQueue()
        ToastCenter.shared.show(count > 0 ? "\(count)개 항목을 다시 시도합니다" : "재시도할 항목이 없습니다")
    }

    func syncCollection(_ col: DownloadCollection) {
        if col.kind == .track {
            ToastCenter.shared.show("단일 곡은 동기화할 수 없습니다")
            return
        }
        Task {
            do {
                let ref = LibRef.from(lib: col.sourceLib, originKey: col.originKey)
                var fresh: [Track] = []
                switch col.kind {
                case .album:
                    fresh = try await ShyniApi.shared.fetchAlbumTracks(ref: ref, albumId: col.sourceId)
                case .playlist:
                    if let pkey = col.presetKey {
                        fresh = try await ShyniApi.shared.fetchSystemPlaylistTracks(presetKey: pkey)
                    } else {
                        fresh = try await ShyniApi.shared.fetchPlaylistDetail(id: col.sourceId).tracks
                    }
                case .artist:
                    let albums = try await ShyniApi.shared.fetchArtistAlbums(ref: ref, artistId: col.sourceId)
                    for a in albums {
                        if let t = try? await ShyniApi.shared.fetchAlbumTracks(ref: ref, albumId: a.id) {
                            fresh.append(contentsOf: t)
                        }
                    }
                case .track: break
                }
                guard !fresh.isEmpty else { return }
                let syncedTracks = fresh
                await MainActor.run {
                    if let idx = self.collections.firstIndex(where: { $0.id == col.id }) {
                        let existing = Dictionary(uniqueKeysWithValues: self.collections[idx].tracks.map { ($0.identity, $0) })
                        self.collections[idx].tracks = syncedTracks.map { existing[$0.trackIdentity] ?? Self.toDTrack($0) }
                        self.collections[idx].updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
                        self.saveManifest(self.collections[idx])
                        self.resumeCollection(id: col.id)
                    }
                }
                ToastCenter.shared.show("'\(col.title)' 동기화를 시작합니다")
            } catch {
                ToastCenter.shared.show(AppErrors.friendly(error), isError: true)
            }
        }
    }

    // MARK: Deletion & Shared Pool Cleanup

    func deleteImpact(ids: Set<String>) -> DeleteImpact {
        let sKey = PrefsStore.shared.serverKey
        var removing = Set<String>()
        var remaining = Set<String>()
        for col in collections where col.serverKey == sKey {
            for t in col.tracks where t.done {
                let k = "\(col.serverKey)|\(col.ownerKey ?? "anon")|\(t.identity)"
                if ids.contains(col.id) {
                    removing.insert(k)
                } else {
                    remaining.insert(k)
                }
            }
        }
        return DeleteImpact(removing: removing, remaining: remaining)
    }

    func delete(id: String) {
        cancelledIds.insert(id)
        queuedIds.remove(id)
        if activeCollectionId == id {
            activeTask?.cancel()
            activeTask = nil
        }
        guard let idx = collections.firstIndex(where: { $0.id == id }) else { return }
        let removed = collections.remove(at: idx)
        try? FileManager.default.removeItem(at: collectionDir(id))

        // Delete unreferenced shared files
        var stillUsed = Set<String>()
        for col in collections {
            for t in col.tracks {
                if let sf = t.sharedFileName { stillUsed.insert(sf) }
                if let lf = t.sharedLyricsFileName { stillUsed.insert(lf) }
            }
        }
        for t in removed.tracks {
            if let sf = t.sharedFileName, !stillUsed.contains(sf) {
                try? FileManager.default.removeItem(at: sharedDir.appendingPathComponent(sf))
            }
            if let lf = t.sharedLyricsFileName, !stillUsed.contains(lf) {
                try? FileManager.default.removeItem(at: sharedDir.appendingPathComponent(lf))
            }
        }
        PrefsStore.shared.bumpDataRevision()
    }

    func pauseCollection(id: String) {
        cancelledIds.insert(id)
        queuedIds.remove(id)
        if activeCollectionId == id {
            activeTask?.cancel()
            activeTask = nil
            activeCollectionId = nil
            activeProgress = nil
            isWorking = false
            pumpQueue()
        }
    }

    func pauseAll() {
        var ids = queuedIds
        if let active = activeCollectionId {
            ids.insert(active)
        }
        for id in ids {
            cancelledIds.insert(id)
        }
        queuedIds.removeAll()
        activeTask?.cancel()
        activeTask = nil
        activeCollectionId = nil
        activeProgress = nil
        isWorking = false
    }

    func deleteAll() {
        let targets = visibleCollections().map(\.id)
        pauseAll()
        for id in targets {
            delete(id: id)
        }
    }

    // MARK: Artist Album Grouping

    func artistAlbumGroups(for col: DownloadCollection) -> [DownloadAlbumGroup] {
        var usedIndices = Set<Int>()
        var groups: [DownloadAlbumGroup] = []
        for alb in col.albums {
            let indices = col.tracks.enumerated().compactMap { idx, t -> Int? in
                if t.albumId == alb.id && t.lib == alb.lib && t.originKey == alb.originKey {
                    usedIndices.insert(idx)
                    return idx
                }
                return nil
            }
            if !indices.isEmpty {
                groups.append(DownloadAlbumGroup(
                    key: alb.key, title: alb.title, year: alb.year,
                    thumbUrl: alb.thumbUrl, artFileName: alb.artFileName, detail: alb.detail,
                    trackIndices: indices, albumId: alb.id, lib: alb.lib, originKey: alb.originKey
                ))
            }
        }
        var leftovers: [String: [Int]] = [:]
        for (idx, t) in col.tracks.enumerated() where !usedIndices.contains(idx) {
            let key = "derived:\(t.album.isEmpty ? t.title : t.album)|\(t.artworkUrl ?? "")"
            leftovers[key, default: []].append(idx)
        }
        for (key, indices) in leftovers {
            guard let first = indices.first else { continue }
            let t = col.tracks[first]
            groups.append(DownloadAlbumGroup(
                key: key, title: t.album.isEmpty ? t.title : t.album,
                thumbUrl: t.artworkUrl, artFileName: t.artFileName,
                trackIndices: indices, albumId: t.albumId, lib: t.lib, originKey: t.originKey
            ))
        }
        return groups.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
    }

    // MARK: Worker Execution (3 passes: 3s / 8s backoff)

    private func upsertAndEnqueue(_ col: DownloadCollection) {
        if let idx = collections.firstIndex(where: { $0.id == col.id }) {
            let existing = Dictionary(uniqueKeysWithValues: collections[idx].tracks.map { ($0.identity, $0) })
            var merged = col
            merged.tracks = col.tracks.map { existing[$0.identity] ?? $0 }
            collections[idx] = merged
            saveManifest(merged)
        } else {
            collections.insert(col, at: 0)
            saveManifest(col)
        }
        cancelledIds.remove(col.id)
        queuedIds.insert(col.id)
        pumpQueue()
    }

    private func resumeInterrupted() {
        let sKey = PrefsStore.shared.serverKey
        let oKey = PrefsStore.shared.currentOwnerKey
        for col in collections where col.serverKey == sKey && (col.ownerKey == nil || col.ownerKey == oKey) && !col.isComplete {
            queuedIds.insert(col.id)
        }
        pumpQueue()
    }

    private func pumpQueue() {
        guard !isWorking else { return }
        guard let nextId = queuedIds.first else { return }
        isWorking = true
        queuedIds.remove(nextId)
        activeCollectionId = nextId

        activeTask = Task {
            await runCollection(id: nextId)
            await MainActor.run {
                guard self.activeCollectionId == nextId else { return }
                self.activeTask = nil
                self.isWorking = false
                self.activeCollectionId = nil
                self.activeProgress = nil
                self.pumpQueue()
            }
        }
    }

    private func runCollection(id: String) async {
        guard var col = collections.first(where: { $0.id == id }) else { return }
        let dir = collectionDir(id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Download collection cover
        if col.artFileName == nil, let artUrl = col.artworkUrl {
            let coverDest = dir.appendingPathComponent("cover.jpg")
            if await ArtworkCache.shared.downloadToFile(urlString: artUrl, destination: coverDest) {
                if cancelledIds.contains(id) || Task.isCancelled {
                    try? FileManager.default.removeItem(at: coverDest)
                    return
                }
                col.artFileName = "cover.jpg"
                saveAndPublish(col)
            }
        }

        let total = max(1, col.tracks.count)
        for pass in 0..<3 {
            if cancelledIds.contains(id) || Task.isCancelled { return }
            if pass > 0 {
                let delay: UInt64 = pass == 1 ? 3_000_000_000 : 8_000_000_000
                try? await Task.sleep(nanoseconds: delay)
                if cancelledIds.contains(id) || Task.isCancelled { return }
            }
            var allDone = true
            for i in col.tracks.indices {
                if cancelledIds.contains(id) || Task.isCancelled { return }
                if col.tracks[i].done { continue }
                let t = col.tracks[i]
                let sharedKey = Self.sha1Short("shared|\(col.serverKey)|\(col.ownerKey ?? "anon")|\(t.identity)")
                let doneCount = col.tracks.filter(\.done).count

                await MainActor.run {
                    self.activeProgress = DownloadProgress(
                        collectionId: id, doneTracks: doneCount, totalTracks: total,
                        currentTitle: t.title, fraction: Float(doneCount) / Float(total),
                        currentIdentity: t.identity
                    )
                }

                // Check if already downloaded in shared pool
                if let existingShared = findSharedFile(key: sharedKey) {
                    if cancelledIds.contains(id) || Task.isCancelled { return }
                    col.tracks[i].sharedFileName = existingShared.lastPathComponent
                    col.tracks[i].bytes = (try? FileManager.default.attributesOfItem(atPath: existingShared.path)[.size] as? Int64) ?? 0
                    col.tracks[i].done = true
                    col.tracks[i].error = nil
                    saveAndPublish(col)
                    continue
                }

                do {
                    let ref = LibRef.from(lib: t.lib, originKey: t.originKey)
                    let resolved = try await ShyniApi.shared.resolveStream(ref: ref, itemId: t.itemId, startMs: 0, bitrateOverride: 0)
                    let headers = try await ShyniApi.shared.streamHeaders(for: ref)
                    if cancelledIds.contains(id) || Task.isCancelled { return }
                    guard let url = URL(string: resolved.url) else { throw ApiException("스트림 주소 오류") }
                    var req = URLRequest(url: url)
                    headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
                    let (tmpURL, resp) = try await ShyniApi.shared.streamDownloadSession().download(for: req)
                    if cancelledIds.contains(id) || Task.isCancelled {
                        try? FileManager.default.removeItem(at: tmpURL)
                        return
                    }
                    guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                        try? FileManager.default.removeItem(at: tmpURL)
                        throw ApiException("다운로드 실패 (HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0))")
                    }
                    let ext = AudioFileFormatProbe.extFor(codec: t.codec, serverExt: url.pathExtension)
                    let finalURL = sharedAudioURL(key: sharedKey, ext: ext)
                    try? FileManager.default.removeItem(at: finalURL)
                    try FileManager.default.moveItem(at: tmpURL, to: finalURL)

                    if cancelledIds.contains(id) || Task.isCancelled {
                        if !isSharedFileReferenced(finalURL.lastPathComponent) {
                            try? FileManager.default.removeItem(at: finalURL)
                        }
                        return
                    }

                    let size = (try? FileManager.default.attributesOfItem(atPath: finalURL.path)[.size] as? Int64) ?? 0
                    let spec = AudioFileFormatProbe.probe(url: finalURL)
                    col.tracks[i].sharedFileName = finalURL.lastPathComponent
                    col.tracks[i].bytes = size
                    col.tracks[i].codec = spec.codec ?? col.tracks[i].codec
                    col.tracks[i].sampleRateHz = spec.rateHz ?? col.tracks[i].sampleRateHz
                    col.tracks[i].bitDepth = spec.bits ?? col.tracks[i].bitDepth
                    col.tracks[i].bitrateKbps = spec.bitrateKbps ?? col.tracks[i].bitrateKbps

                    // Download lyrics
                    if let lyr = try? await ShyniApi.shared.fetchBestLyrics(ref: ref, itemId: t.itemId) {
                        if cancelledIds.contains(id) || Task.isCancelled { return }
                        let lyrDest = sharedLyricsURL(key: sharedKey)
                        try? lyr.text.write(to: lyrDest, atomically: true, encoding: .utf8)
                        col.tracks[i].sharedLyricsFileName = lyrDest.lastPathComponent
                        col.tracks[i].lyricsFormats = [lyr.format]
                        col.tracks[i].lyricsChecked = true
                    }

                    // Per-track artwork if different from cover
                    if let tArt = t.artworkUrl, tArt != col.artworkUrl {
                        let artName = "a_\(Self.sha1Short(tArt)).jpg"
                        let artDest = dir.appendingPathComponent(artName)
                        if !FileManager.default.fileExists(atPath: artDest.path) {
                            _ = await ArtworkCache.shared.downloadToFile(urlString: tArt, destination: artDest)
                            if cancelledIds.contains(id) || Task.isCancelled {
                                try? FileManager.default.removeItem(at: artDest)
                                return
                            }
                        }
                        if FileManager.default.fileExists(atPath: artDest.path) {
                            col.tracks[i].artFileName = artName
                        }
                    }

                    if cancelledIds.contains(id) || Task.isCancelled { return }
                    col.tracks[i].done = true
                    col.tracks[i].error = nil
                    col.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
                    saveAndPublish(col)
                } catch {
                    if cancelledIds.contains(id) || Task.isCancelled || (error as NSError).code == NSURLErrorCancelled {
                        return
                    }
                    allDone = false
                    col.tracks[i].error = AppErrors.friendly(error)
                    saveAndPublish(col)
                }
            }
            if allDone { break }
        }
    }

    private func isSharedFileReferenced(_ fileName: String) -> Bool {
        collections.contains { col in
            col.tracks.contains { $0.sharedFileName == fileName || $0.sharedLyricsFileName == fileName }
        }
    }

    private func findSharedFile(key: String) -> URL? {
        guard let files = try? FileManager.default.contentsOfDirectory(at: sharedDir, includingPropertiesForKeys: nil) else { return nil }
        let prefix = "s_\(key)."
        return files.first {
            let n = $0.lastPathComponent
            return n.hasPrefix(prefix) && !n.hasSuffix(".part") && !n.hasSuffix(".lyrics.txt") && !n.hasSuffix(".tmp")
        }
    }

    // MARK: Manifest Persistence

    private func saveAndPublish(_ col: DownloadCollection) {
        guard !cancelledIds.contains(col.id) else { return }
        saveManifest(col)
        DispatchQueue.main.async {
            guard !self.cancelledIds.contains(col.id) else { return }
            if let idx = self.collections.firstIndex(where: { $0.id == col.id }) {
                self.collections[idx] = col
            }
            PrefsStore.shared.bumpDataRevision()
        }
    }

    private func saveManifest(_ col: DownloadCollection) {
        guard !cancelledIds.contains(col.id) else { return }
        let dir = collectionDir(col.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("manifest.json")
        guard let data = try? JSONEncoder().encode(col) else { return }
        // True atomic write (OS-level temp file + rename); never removes old manifest before replacing.
        try? data.write(to: url, options: .atomic)
    }

    private func reloadCollections() {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: rootDir, includingPropertiesForKeys: nil) else { return }
        var loaded: [DownloadCollection] = []
        for dir in dirs where dir.lastPathComponent != "_shared" {
            let manifest = dir.appendingPathComponent("manifest.json")
            if let data = try? Data(contentsOf: manifest),
               let col = try? JSONDecoder().decode(DownloadCollection.self, from: data) {
                loaded.append(col)
            }
        }
        collections = loaded.sorted { $0.updatedAt > $1.updatedAt }
    }

    private static func toDTrack(_ t: Track) -> DTrack {
        DTrack(
            lib: t.lib, itemId: t.itemId, originKey: t.originKey,
            title: t.title, artist: t.artist, album: t.album,
            durationMs: t.durationMs, artworkUrl: t.artworkUrl, codec: t.codec,
            trackNumber: t.trackNumber, albumId: t.albumId,
            sampleRateHz: t.sampleRateHz, bitDepth: t.bitDepth, bitrateKbps: t.bitrateKbps
        )
    }
}

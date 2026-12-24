import SwiftUI

struct TracksView: View {
    enum Mode {
        case album(Album)
        case playlist(Playlist)
        case liked
    }

    let mode: Mode

    @State private var history = HistoryStore.shared
    @State private var playback = PlaybackManager.shared
    @State private var tracks: [Track] = []
    @State private var albumDetail: AlbumDetail? = nil
    @State private var loading = false
    @State private var errorMsg: String? = nil
    @State private var detailExpanded = false
    @State private var selectionMode = false
    @State private var selectedIds: Set<String> = []
    @State private var pickerTracks: [Track]? = nil
    @State private var showCoverPick = false
    @State private var canReorder = false
    @State private var reorderMode = false

    private var title: String {
        switch mode {
        case .album(let a): return a.title
        case .playlist(let p): return p.name
        case .liked: return "좋아요 표시한 음악"
        }
    }

    private var coverURL: String? {
        switch mode {
        case .album(let a): return albumDetail?.thumbUrl ?? a.thumbUrl
        case .playlist(let p): return p.coverUrl
        case .liked: return displayedTracks.first?.artworkUrl
        }
    }

    private var displayedTracks: [Track] {
        if case .liked = mode { return history.likedTracks }
        return tracks
    }

    private var totalDurationMs: Int64 {
        displayedTracks.reduce(0) { $0 + $1.durationMs }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header
                headerView
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                // Multi-select bar
                if selectionMode {
                    HStack(spacing: 10) {
                        Text("\(selectedIds.count)곡 선택")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(ShyniTheme.accent)
                        Spacer()
                        Button("전체 선택") {
                            if selectedIds.count == displayedTracks.count {
                                selectedIds.removeAll()
                            } else {
                                selectedIds = Set(displayedTracks.map(\.id))
                            }
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        Button("재생목록 추가") {
                            let items = displayedTracks.filter { selectedIds.contains($0.id) }
                            if !items.isEmpty { pickerTracks = items }
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        Button("대기열 추가") {
                            let items = displayedTracks.filter { selectedIds.contains($0.id) }
                            PlaybackManager.shared.appendToQueue(items)
                            selectionMode = false
                            selectedIds.removeAll()
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        Button {
                            selectionMode = false
                            selectedIds.removeAll()
                        } label: { Image(systemName: "xmark") }
                    }
                    .padding(12)
                    .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                }

                // Tracks
                if loading && displayedTracks.isEmpty {
                    ProgressView("불러오는 중…").tint(ShyniTheme.accent).frame(maxWidth: .infinity).padding(.vertical, 50)
                } else if let err = errorMsg, displayedTracks.isEmpty {
                    Text(err).font(.system(size: 14)).foregroundStyle(ShyniTheme.text2).padding(24)
                } else if displayedTracks.isEmpty {
                    Text(isLikedMode ? "0곡 · 재생 화면에서 하트를 눌러 추가하세요" : "곡이 없습니다.")
                        .font(.system(size: 14))
                        .foregroundStyle(ShyniTheme.text2)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 50)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(displayedTracks.enumerated()), id: \.element.id) { idx, track in
                            TrackRowView(
                                track: track,
                                trackNumber: isAlbumMode ? (track.trackNumber ?? idx + 1) : nil,
                                showArtwork: !isAlbumMode,
                                isCurrent: playback.currentItem?.trackIdentity == track.trackIdentity,
                                isPlaying: playback.isPlaying,
                                isSelected: selectedIds.contains(track.id),
                                selectionMode: selectionMode,
                                onTap: {
                                    if selectionMode {
                                        if selectedIds.contains(track.id) { selectedIds.remove(track.id) }
                                        else { selectedIds.insert(track.id) }
                                    } else {
                                        playTrack(at: idx)
                                    }
                                },
                                onAddToPlaylist: { pickerTracks = [track] },
                                onRemove: canRemoveTrack ? { removeTrack(track) } : nil,
                                removeTitle: isLikedMode ? "좋아요에서 제거" : "재생목록에서 제거"
                            )
                        }
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(isLikedMode ? "좋아요" : title)
        .navigationBarTitleDisplayMode(isLikedMode ? .large : .inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        selectionMode.toggle()
                        selectedIds.removeAll()
                    } label: { Label("여러 곡 선택", systemImage: "checkmark.circle") }

                    if case .playlist(let pl) = mode {
                        Button {
                            showCoverPick = true
                        } label: { Label("표지 수정", systemImage: "photo") }
                        if !pl.isSystem {
                            Button {
                                DownloadManager.shared.enqueuePlaylist(playlist: pl, tracks: displayedTracks)
                            } label: { Label("다운로드", systemImage: "arrow.down.circle") }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: Binding(get: { pickerTracks != nil }, set: { if !$0 { pickerTracks = nil } })) {
            if let items = pickerTracks {
                PlaylistPickerSheet(tracks: items)
            }
        }
        .sheet(isPresented: $showCoverPick) {
            if case .playlist(let pl) = mode {
                CoverPickSheet(playlist: pl)
            }
        }
        .task { await load() }
    }

    private var isAlbumMode: Bool {
        if case .album = mode { return true }
        return false
    }
    private var isLikedMode: Bool {
        if case .liked = mode { return true }
        return false
    }
    private var canRemoveTrack: Bool {
        switch mode {
        case .liked: return true
        case .playlist(let p): return !p.isSystem
        case .album: return false
        }
    }

    @ViewBuilder
    private var headerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                ShyniArtworkView(urlString: coverURL, title: title, cornerRadius: 12)
                    .frame(width: 118, height: 118)
                    .shadow(color: .black.opacity(0.26), radius: 10, y: 5)

                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(ShyniTheme.text)
                        .lineLimit(2)

                    if case .album(let alb) = mode {
                        let artist = albumDetail?.artistName ?? alb.artistTitle ?? ""
                        if !artist.isEmpty {
                            Text(artist)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(ShyniTheme.accent)
                                .lineLimit(1)
                        }
                        let meta = [
                            (albumDetail?.year ?? alb.year).map(String.init),
                            "\(displayedTracks.count)곡",
                            totalDurationMs > 0 ? formatDurationMs(totalDurationMs) : nil
                        ].compactMap { $0 }.joined(separator: " · ")
                        Text(meta)
                            .font(.system(size: 12.5))
                            .foregroundStyle(ShyniTheme.text2)
                    } else {
                        Text("\(displayedTracks.count)곡" + (totalDurationMs > 0 ? " · \(formatDurationMs(totalDurationMs))" : ""))
                            .font(.system(size: 13))
                            .foregroundStyle(ShyniTheme.text2)
                    }
                    Spacer()
                }
            }

            // Action buttons
            HStack(spacing: 10) {
                AccentCapsuleButton(title: "전체 재생", icon: "play.fill") {
                    if !displayedTracks.isEmpty { playTrack(at: 0) }
                }
                if case .album(let alb) = mode {
                    GhostCapsuleButton(title: "다운로드", icon: "arrow.down.circle") {
                        DownloadManager.shared.enqueueAlbum(
                            album: alb,
                            artistName: albumDetail?.artistName ?? alb.artistTitle ?? "",
                            tracks: displayedTracks,
                            detail: albumDetail
                        )
                    }
                } else if case .playlist(let pl) = mode {
                    GhostCapsuleButton(title: "다운로드", icon: "arrow.down.circle") {
                        DownloadManager.shared.enqueuePlaylist(playlist: pl, tracks: displayedTracks)
                    }
                } else if case .liked = mode {
                    GhostCapsuleButton(title: "재생목록 만들기", icon: "plus.square") {
                        if !displayedTracks.isEmpty { pickerTracks = displayedTracks }
                    }
                }
            }

            // Album expandable facts
            if let detail = albumDetail {
                let hasDetails = (detail.summary?.isEmpty == false) || !detail.genres.isEmpty || detail.studio != nil || detail.releasedAt != nil
                if hasDetails {
                    VStack(alignment: .leading, spacing: 6) {
                        if let summary = detail.summary, !summary.isEmpty {
                            Text(summary)
                                .font(.system(size: 13))
                                .foregroundStyle(ShyniTheme.text2)
                                .lineLimit(detailExpanded ? nil : 2)
                        }
                        if detailExpanded {
                            if let rel = detail.releasedAt, !rel.isEmpty { factRow("발매일", rel) }
                            if !detail.genres.isEmpty { factRow("장르", detail.genres.joined(separator: ", ")) }
                            if let studio = detail.studio, !studio.isEmpty { factRow("스튜디오", studio) }
                            if let prod = detail.producers, !prod.isEmpty { factRow("제작", prod) }
                        }
                        Button(detailExpanded ? "접기" : "펼치기") {
                            withAnimation { detailExpanded.toggle() }
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ShyniTheme.accent)
                    }
                }
            }
        }
    }

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ShyniTheme.text)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(ShyniTheme.text2)
        }
    }

    private func playTrack(at idx: Int) {
        switch mode {
        case .album(let alb):
            HistoryStore.shared.recordAlbum(album: alb, artistName: albumDetail?.artistName ?? alb.artistTitle ?? "")
            playback.play(tracks: displayedTracks, startIndex: idx, context: "a", albumId: alb.id)
        case .playlist(let pl):
            HistoryStore.shared.recordPlaylist(playlist: pl)
            if let pkey = pl.presetKey {
                playback.play(tracks: displayedTracks, startIndex: idx, context: "sp", presetKey: pkey)
            } else {
                playback.play(tracks: displayedTracks, startIndex: idx, context: "p", playlistId: pl.id)
            }
        case .liked:
            playback.play(tracks: displayedTracks, startIndex: idx, context: "lk")
        }
    }

    private func removeTrack(_ track: Track) {
        switch mode {
        case .liked:
            history.removeLike(track: track)
            ToastCenter.shared.show("'\(track.title)'을(를) 제거했습니다")
        case .playlist(let pl):
            guard let pid = pl.id, let eid = track.entryId else { return }
            PlaylistWorkState.shared.enqueue(label: "곡 제거 중…") {
                try await ShyniApi.shared.removePlaylistEntry(playlistId: pid, entryId: eid)
                return "'\(track.title)'을(를) 제거했습니다"
            }
            tracks.removeAll { $0.id == track.id }
        case .album: break
        }
    }

    private func load() async {
        switch mode {
        case .liked:
            return
        case .album(let alb):
            loading = true
            errorMsg = nil
            let ref = LibRef.from(lib: alb.lib, originKey: alb.originKey)
            do {
                async let dTask = ShyniApi.shared.fetchAlbumDetail(ref: ref, albumId: alb.id)
                async let tTask = ShyniApi.shared.fetchAlbumTracks(ref: ref, albumId: alb.id)
                albumDetail = try? await dTask
                tracks = try await tTask
            } catch {
                errorMsg = AppErrors.friendly(error)
            }
            loading = false
        case .playlist(let pl):
            loading = true
            errorMsg = nil
            do {
                if let pkey = pl.presetKey {
                    tracks = try await ShyniApi.shared.fetchSystemPlaylistTracks(presetKey: pkey)
                } else if let pid = pl.id {
                    let detail = try await ShyniApi.shared.fetchPlaylistDetail(id: pid)
                    tracks = detail.tracks
                    canReorder = detail.canReorder
                }
            } catch {
                errorMsg = AppErrors.friendly(error)
            }
            loading = false
        }
    }
}

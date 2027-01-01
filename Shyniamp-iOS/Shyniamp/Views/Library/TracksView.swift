import SwiftUI
import UIKit

struct TracksView: View {
    enum Mode {
        case album(Album)
        case playlist(Playlist)
        case liked
    }

    let mode: Mode

    @Environment(\.colorScheme) private var colorScheme
    @State private var history = HistoryStore.shared
    @State private var playback = PlaybackManager.shared
    @State private var tracks: [Track] = []
    @State private var albumDetail: AlbumDetail? = nil
    @State private var heroImage: UIImage? = nil
    @State private var cachedPageColors: (Color, Color, Color)? = nil
    @State private var loading = false
    @State private var errorMsg: String? = nil
    @State private var detailExpanded = false
    @State private var selectionMode = false
    @State private var selectedIds: Set<String> = []
    @State private var pickerTracks: [Track]? = nil
    @State private var showCoverPick = false
    @State private var canReorder = false
    @State private var reorderMode = false
    @State private var showCompactNavBar = false
    @State private var showNavBackdrop = false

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

    private var isMultiArtistAlbum: Bool {
        guard isAlbumMode else { return true }
        let artists = Set(displayedTracks.map { $0.artist.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        return artists.count > 1
    }

    private var losslessLabel: String? {
        let losslessCodecs: Set<String> = ["flac", "alac", "wav", "aiff", "pcm", "dsd", "dsf", "dff", "ape"]
        var hasLossless = false
        var hasHiRes = false
        for t in displayedTracks {
            let c = (t.codec ?? "").lowercased()
            if losslessCodecs.contains(c) {
                hasLossless = true
                if (t.bitDepth ?? 0) >= 24 || (t.sampleRateHz ?? 0) >= 88200 {
                    hasHiRes = true
                }
            }
        }
        if hasHiRes { return "고해상도 무손실" }
        if hasLossless { return "무손실" }
        return nil
    }

    private var pageColors: (Color, Color, Color) {
        cachedPageColors ?? (ShyniTheme.bg, ShyniTheme.bg, ShyniTheme.bg)
    }

    var body: some View {
        ZStack {
            // Album-color adaptive full-bleed background (Apple Music style)
            adaptiveBackdrop

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Header
                    if isLikedMode {
                        compactHeaderView
                            .padding(.horizontal, 16)
                            .padding(.top, 8)
                    } else {
                        appleMusicHeroHeader
                            .padding(.horizontal, 20)
                            .padding(.top, 4)
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: TracksScrollTopKey.self,
                                        value: geo.frame(in: .named("tracksScroll")).minY
                                    )
                                }
                            )
                    }

                    // Multi-select bar
                    if selectionMode {
                        HStack(spacing: 10) {
                            Text("\(selectedIds.count)곡 선택")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(ShyniTheme.accent)
                            Spacer()
                            Button("전체 선택") {
                                if selectedIds.count == displayedTracks.count {
                                    selectedIds.removeAll()
                                } else {
                                    selectedIds = Set(displayedTracks.map(\.id))
                                }
                            }
                            .font(.system(size: 14, weight: .semibold))
                            Button("재생목록 추가") {
                                let items = displayedTracks.filter { selectedIds.contains($0.id) }
                                if !items.isEmpty { pickerTracks = items }
                            }
                            .font(.system(size: 14, weight: .semibold))
                            Button("대기열 추가") {
                                let items = displayedTracks.filter { selectedIds.contains($0.id) }
                                PlaybackManager.shared.appendToQueue(items)
                                selectionMode = false
                                selectedIds.removeAll()
                            }
                            .font(.system(size: 14, weight: .semibold))
                            Button {
                                selectionMode = false
                                selectedIds.removeAll()
                            } label: {
                                Image(systemName: "xmark")
                                    .frame(minWidth: 32, minHeight: 32)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("선택 모드 닫기")
                        }
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 16)
                    }

                    // Tracks
                    if loading && displayedTracks.isEmpty {
                        ProgressView("불러오는 중…")
                            .tint(ShyniTheme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 50)
                    } else if let err = errorMsg, displayedTracks.isEmpty {
                        VStack(spacing: 12) {
                            Text(err)
                                .font(.system(size: 15.5))
                                .foregroundStyle(ShyniTheme.text2)
                                .multilineTextAlignment(.center)
                            Button("다시 시도") {
                                Task { await load() }
                            }
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(ShyniTheme.onAccent)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(ShyniTheme.accent, in: Capsule())
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(24)
                    } else if displayedTracks.isEmpty {
                        Text(isLikedMode ? "0곡 · 재생 화면에서 하트를 눌러 추가하세요" : "곡이 없습니다.")
                            .font(.system(size: 15.5))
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
                                    subtitleOverride: isAlbumMode && isMultiArtistAlbum ? track.artist : nil,
                                    hideSubtitle: isAlbumMode && !isMultiArtistAlbum,
                                    isAlbumRow: isAlbumMode,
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

                                if idx < displayedTracks.count - 1 {
                                    Rectangle()
                                        .fill(ShyniTheme.hairline.opacity(colorScheme == .dark ? 0.55 : 0.65))
                                        .frame(height: 0.5)
                                        .padding(.leading, isAlbumMode ? 54 : 78)
                                        .padding(.trailing, 16)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                .shyniScrollBottomPadding(extra: 20)
            }
            .coordinateSpace(name: "tracksScroll")
            .onPreferenceChange(TracksScrollTopKey.self) { minY in
                guard !isLikedMode else { return }
                let shouldBlur = minY < -10
                if shouldBlur != showNavBackdrop {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showNavBackdrop = shouldBlur
                    }
                }
            }
            .onPreferenceChange(TracksHeroTitleBottomKey.self) { maxY in
                guard !isLikedMode else { return }
                let shouldShow = maxY < 110
                if shouldShow != showCompactNavBar {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showCompactNavBar = shouldShow
                    }
                }
            }
        }
        .navigationTitle(isLikedMode ? "좋아요" : (showCompactNavBar ? title : ""))
        .navigationBarTitleDisplayMode(isLikedMode ? .large : .inline)
        .toolbarBackground(isLikedMode ? .automatic : ((showNavBackdrop || showCompactNavBar) ? .visible : .hidden), for: .navigationBar)
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    Button {
                        selectionMode.toggle()
                        selectedIds.removeAll()
                    } label: { Label("여러 곡 선택", systemImage: "checkmark.circle") }

                    if case .album(let alb) = mode {
                        Button {
                            DownloadManager.shared.enqueueAlbum(
                                album: alb,
                                artistName: albumDetail?.artistName ?? alb.artistTitle ?? "",
                                tracks: displayedTracks,
                                detail: albumDetail
                            )
                        } label: { Label("앨범 다운로드", systemImage: "arrow.down.circle") }
                    }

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
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ShyniTheme.text)
                        .frame(width: 34, height: 34)
                        .background {
                            Circle().fill(.ultraThinMaterial)
                        }
                        .overlay(
                            Circle().strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.45), lineWidth: 0.6)
                        )
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("더 보기")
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
        .onChange(of: colorScheme) { _, newScheme in
            if let img = heroImage {
                cachedPageColors = ArtworkPalette.albumPageColors(from: img, dark: newScheme == .dark)
            }
        }
        .task { await load() }
    }

    // MARK: Adaptive Album-Color Backdrop

    @ViewBuilder
    private var adaptiveBackdrop: some View {
        ZStack(alignment: .top) {
            ShyniTheme.bg.ignoresSafeArea()

            if !isLikedMode {
                let cols = pageColors
                LinearGradient(
                    stops: [
                        .init(color: cols.0, location: 0.0),
                        .init(color: cols.1, location: 0.46),
                        .init(color: cols.2, location: 0.82),
                        .init(color: cols.2, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.45), value: heroImage.map { ObjectIdentifier($0) })

                if let img = heroImage {
                    Color.clear
                        .frame(height: 580)
                        .frame(maxWidth: .infinity)
                        .overlay {
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .saturation(colorScheme == .dark ? 1.35 : 1.15)
                                .blur(radius: 58)
                                .opacity(colorScheme == .dark ? 0.38 : 0.28)
                        }
                        .clipped()
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .black, location: 0.0),
                                    .init(color: .black.opacity(0.72), location: 0.52),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
    }

    // MARK: Apple Music Hero Header (.album & .playlist)

    private var appleMusicHeroHeader: some View {
        VStack(spacing: 16) {
            // Centered large hero cover
            ShyniArtworkView(
                urlString: coverURL,
                title: title,
                cornerRadius: 16,
                onImageLoaded: { img in
                    let cols = ArtworkPalette.albumPageColors(from: img, dark: colorScheme == .dark)
                    withAnimation(.easeInOut(duration: 0.4)) {
                        heroImage = img
                        cachedPageColors = cols
                    }
                }
            )
            .frame(width: 274, height: 274)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.48 : 0.24), radius: 26, y: 14)
            .padding(.top, 2)

            // Centered title / artist / metadata
            VStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 29, weight: .bold))
                    .foregroundStyle(ShyniTheme.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 8)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: TracksHeroTitleBottomKey.self,
                                value: geo.frame(in: .global).maxY
                            )
                        }
                    )

                if case .album(let alb) = mode {
                    let artistName = albumDetail?.artistName ?? alb.artistTitle ?? ""
                    if !artistName.isEmpty {
                        if let aid = albumDetail?.artistId {
                            let artistModel = Artist(lib: alb.lib, id: aid, title: artistName, originKey: alb.originKey)
                            NavigationLink(destination: ArtistAlbumsView(artist: artistModel, libraryRef: LibRef.from(lib: alb.lib, originKey: alb.originKey))) {
                                HStack(spacing: 4) {
                                    Text(artistName)
                                        .font(.system(size: 22, weight: .medium))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .opacity(0.6)
                                }
                                .foregroundStyle(ShyniTheme.text.opacity(0.86))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text(artistName)
                                .font(.system(size: 22, weight: .medium))
                                .foregroundStyle(ShyniTheme.text.opacity(0.86))
                                .lineLimit(1)
                        }
                    }

                    let yearStr = (albumDetail?.year ?? alb.year).map { "\($0)년" }
                    let genreStr = albumDetail?.genres.first
                    let countStr = (loading && displayedTracks.isEmpty) ? nil : "\(displayedTracks.count)곡"
                    let metaParts = [
                        genreStr,
                        yearStr,
                        countStr,
                        totalDurationMs > 0 ? formatDurationMs(totalDurationMs) : nil
                    ].compactMap { $0 }

                    if !metaParts.isEmpty || losslessLabel != nil {
                        HStack(spacing: 5) {
                            Text(metaParts.joined(separator: " · "))
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(ShyniTheme.text2)
                                .lineLimit(1)

                            if let lossless = losslessLabel {
                                HStack(spacing: 3) {
                                    if !metaParts.isEmpty { Text("·") }
                                    Image(systemName: "waveform")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(lossless)
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .foregroundStyle(ShyniTheme.text2)
                                .lineLimit(1)
                            }
                        }
                        .padding(.top, 1)
                    }
                } else if !(loading && displayedTracks.isEmpty) {
                    Text("\(displayedTracks.count)곡" + (totalDurationMs > 0 ? " · \(formatDurationMs(totalDurationMs))" : ""))
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(ShyniTheme.text2)
                }
            }

            // Apple Music 3-button centered action bar: Shuffle · Play · Download/Add
            HStack(spacing: 14) {
                circularGlassAction(icon: "shuffle", label: "셔플 재생") {
                    guard !displayedTracks.isEmpty else { return }
                    playback.shuffleEnabled = true
                    playTrack(at: Int.random(in: 0..<displayedTracks.count))
                }

                Button {
                    guard !displayedTracks.isEmpty else { return }
                    playback.shuffleEnabled = false
                    playTrack(at: 0)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 16.5, weight: .bold))
                        Text("재생")
                            .font(.system(size: 18, weight: .bold))
                    }
                    .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                    .frame(minWidth: 162, minHeight: 54)
                    .padding(.horizontal, 22)
                    .background(ShyniTheme.text, in: Capsule())
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 10, y: 4)
                }
                .buttonStyle(.plain)

                if case .album(let alb) = mode {
                    circularGlassAction(icon: "arrow.down", label: "다운로드") {
                        DownloadManager.shared.enqueueAlbum(
                            album: alb,
                            artistName: albumDetail?.artistName ?? alb.artistTitle ?? "",
                            tracks: displayedTracks,
                            detail: albumDetail
                        )
                    }
                } else if case .playlist(let pl) = mode {
                    if !pl.isSystem {
                        circularGlassAction(icon: "arrow.down", label: "다운로드") {
                            DownloadManager.shared.enqueuePlaylist(playlist: pl, tracks: displayedTracks)
                        }
                    } else {
                        circularGlassAction(icon: "plus", label: "재생목록 만들기") {
                            if !displayedTracks.isEmpty { pickerTracks = displayedTracks }
                        }
                    }
                }
            }
            .padding(.top, 2)

            // Expandable editorial summary & metadata
            if let detail = albumDetail {
                let hasDetails = (detail.summary?.isEmpty == false) || !detail.genres.isEmpty || detail.studio != nil || detail.releasedAt != nil
                if hasDetails {
                    VStack(alignment: .leading, spacing: 6) {
                        if let summary = detail.summary, !summary.isEmpty {
                            HStack(alignment: .bottom, spacing: 4) {
                                Text(summary)
                                    .font(.system(size: 15.5))
                                    .foregroundStyle(ShyniTheme.text.opacity(0.78))
                                    .lineSpacing(3)
                                    .lineLimit(detailExpanded ? nil : 2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        if detailExpanded {
                            VStack(alignment: .leading, spacing: 5) {
                                if let rel = detail.releasedAt, !rel.isEmpty { factRow("발매일", rel) }
                                if !detail.genres.isEmpty { factRow("장르", detail.genres.joined(separator: ", ")) }
                                if let studio = detail.studio, !studio.isEmpty { factRow("스튜디오", studio) }
                                if let prod = detail.producers, !prod.isEmpty { factRow("제작", prod) }
                            }
                            .padding(.top, 4)
                        }
                        Button(detailExpanded ? "접기" : "더 보기") {
                            withAnimation(.easeInOut(duration: 0.24)) { detailExpanded.toggle() }
                        }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(ShyniTheme.text)
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func circularGlassAction(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19.5, weight: .semibold))
                .foregroundStyle(ShyniTheme.text)
                .frame(width: 54, height: 54)
                .background {
                    ZStack {
                        Circle().fill(.ultraThinMaterial)
                        Circle().fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.05))
                    }
                }
                .overlay(
                    Circle().strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.45), lineWidth: 0.6)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: Compact Header (.liked)

    private var compactHeaderView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                ShyniArtworkView(urlString: coverURL, title: title, cornerRadius: 12)
                    .frame(width: 112, height: 112)
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 5)

                VStack(alignment: .leading, spacing: 5) {
                    Text(title)
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(ShyniTheme.text)
                        .lineLimit(2)
                    Text("\(displayedTracks.count)곡" + (totalDurationMs > 0 ? " · \(formatDurationMs(totalDurationMs))" : ""))
                        .font(.system(size: 14.5))
                        .foregroundStyle(ShyniTheme.text2)
                    Spacer()
                }
            }

            HStack(spacing: 10) {
                AccentCapsuleButton(title: "전체 재생", icon: "play.fill") {
                    if !displayedTracks.isEmpty { playTrack(at: 0) }
                }
                GhostCapsuleButton(title: "재생목록 만들기", icon: "plus.square") {
                    if !displayedTracks.isEmpty { pickerTracks = displayedTracks }
                }
            }
        }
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

    private func factRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ShyniTheme.text)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(size: 15))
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
            let detailTask = Task {
                let d = try? await ShyniApi.shared.fetchAlbumDetail(ref: ref, albumId: alb.id)
                if !Task.isCancelled, let d {
                    await MainActor.run { self.albumDetail = d }
                }
            }
            defer {
                loading = false
            }
            do {
                tracks = try await ShyniApi.shared.fetchAlbumTracks(ref: ref, albumId: alb.id)
            } catch is CancellationError {
                detailTask.cancel()
                return
            } catch {
                errorMsg = AppErrors.friendly(error)
            }
        case .playlist(let pl):
            loading = true
            errorMsg = nil
            defer {
                loading = false
            }
            do {
                if let pkey = pl.presetKey {
                    tracks = try await ShyniApi.shared.fetchSystemPlaylistTracks(presetKey: pkey)
                } else if let pid = pl.id {
                    let detail = try await ShyniApi.shared.fetchPlaylistDetail(id: pid)
                    tracks = detail.tracks
                    canReorder = detail.canReorder
                }
            } catch is CancellationError {
                return
            } catch {
                errorMsg = AppErrors.friendly(error)
            }
        }
    }
}

private struct TracksHeroTitleBottomKey: PreferenceKey {
    static var defaultValue: CGFloat = 999
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct TracksScrollTopKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}



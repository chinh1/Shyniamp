import SwiftUI
import UIKit

struct HomeView: View {
    let onOpenSettings: () -> Void

    @State private var prefs = PrefsStore.shared
    @State private var history = HistoryStore.shared
    @State private var quickPicks: [Track] = []
    @State private var playlists: [Playlist] = []
    @State private var systemPlaylists: [Playlist] = []
    @State private var preferredArtists: [PreferredArtist] = []
    @State private var recentAlbums: [Album] = []
    @State private var libraries: [Library] = []
    @State private var loading = false
    @State private var errorMsg: String? = nil
    @State private var showServerMenu = false
    @State private var showCardSize = false
    @State private var showCreatePlaylist = false
    @State private var showUrlImport = false
    @State private var showTagPicker = false
    @State private var showPlaylistOrder = false
    @State private var newPlaylistName = ""
    @State private var hasLoadedSnapshot = false
    @State private var lastRefreshAt: Date? = nil

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, min(8, prefs.cardColumnsHome)))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                // Header
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("음악")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(ShyniTheme.text)
                        Button {
                            if !prefs.servers.isEmpty { showServerMenu = true }
                            else { onOpenSettings() }
                        } label: {
                            HStack(spacing: 4) {
                                Text(prefs.activeServer?.name ?? "서버 미등록")
                                    .font(.system(size: 15, weight: .medium))
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .foregroundStyle(ShyniTheme.text2)
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Button {
                        showCardSize = true
                    } label: {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 19.5, weight: .medium))
                            .foregroundStyle(ShyniTheme.text)
                            .frame(width: 44, height: 44)
                            .background(ShyniTheme.card, in: Circle())
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("카드 크기 조정")
                    .popover(isPresented: $showCardSize) {
                        CardSizePopoverView(columns: $prefs.cardColumnsHome)
                            .presentationCompactAdaptation(.popover)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if !prefs.configured {
                    emptyState("설정 탭에서 샤이니 서버를 먼저 등록해 주세요.", actionTitle: "설정으로 이동", action: onOpenSettings)
                } else if loading && quickPicks.isEmpty && playlists.isEmpty && recentAlbums.isEmpty {
                    ProgressView("불러오는 중…")
                        .tint(ShyniTheme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                } else if let err = errorMsg, quickPicks.isEmpty && playlists.isEmpty && recentAlbums.isEmpty {
                    emptyState(err, actionTitle: "다시 시도") { Task { await refresh(force: true) } }
                } else {
                    // Pinned Recent History
                    if !history.recentEntries.isEmpty {
                        recentSection
                    }

                    // Configurable 5 sections in exact user order
                    ForEach(prefs.homeLayout.filter(\.visible)) { entry in
                        switch entry.key {
                        case "quick_picks":
                            if !quickPicks.isEmpty { quickPicksSection }
                        case "playlists":
                            playlistsSection
                        case "system":
                            if !systemPlaylists.isEmpty { systemPlaylistsSection }
                        case "preferred":
                            preferredSection
                        case "recent_albums":
                            if !recentAlbums.isEmpty { recentAlbumsSection }
                        default:
                            EmptyView()
                        }
                    }
                }
            }
            .shyniScrollBottomPadding(extra: 20)
        }
        .background(ShyniTheme.bg)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(.regularMaterial)
                .overlay(ShyniTheme.bg.opacity(0.80))
                .overlay(alignment: .bottom) {
                    ShyniTheme.hairline.opacity(0.45).frame(height: 0.5)
                }
                .frame(height: (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.top ?? 54)
                .frame(maxWidth: .infinity)
                .offset(y: -((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.top ?? 54))
                .allowsHitTesting(false)
        }
        .refreshable {
            await refresh(force: true)
        }
        .confirmationDialog("서버 전환", isPresented: $showServerMenu, titleVisibility: .visible) {
            ForEach(Array(prefs.servers.enumerated()), id: \.offset) { idx, srv in
                Button(idx == prefs.activeServerIndex ? "✓ \(srv.name)" : srv.name) {
                    Task {
                        prefs.switchServer(to: idx)
                        await ShyniApi.shared.resetSession()
                        await refresh(force: true)
                        ToastCenter.shared.show("서버를 전환했습니다")
                    }
                }
            }
            Button("취소", role: .cancel) {}
        }
        .alert("새 재생목록 만들기", isPresented: $showCreatePlaylist) {
            TextField("재생목록 이름", text: $newPlaylistName)
            Button("만들기") {
                let name = newPlaylistName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                PlaylistWorkState.shared.enqueue(label: "'\(name)' 생성 중…") {
                    _ = try await ShyniApi.shared.createPlaylist(name: name)
                    return "'\(name)' 재생목록을 만들었습니다"
                }
            }
            Button("취소", role: .cancel) {}
        }
        .sheet(isPresented: $showUrlImport) {
            PlaylistUrlImportSheet()
        }
        .sheet(isPresented: $showTagPicker) {
            PlaylistTagSheet()
        }
        .sheet(isPresented: $showPlaylistOrder) {
            PlaylistOrderSheet(playlists: systemPlaylists + playlists)
        }
        .task {
            if !hasLoadedSnapshot {
                hasLoadedSnapshot = true
                if let snap = HomeSnapshotStore.load() {
                    quickPicks = snap.quickPicks
                    playlists = snap.playlists
                    systemPlaylists = snap.systemPlaylists
                    preferredArtists = snap.preferredArtists
                    recentAlbums = snap.recentAlbums
                    libraries = snap.libraries
                }
            }
            if prefs.configured {
                let isStale = lastRefreshAt.map { Date().timeIntervalSince($0) > 60 } ?? true
                if isStale || recentAlbums.isEmpty {
                    await refresh(force: false)
                }
            }
        }
        .onChange(of: prefs.dataRevision) { _, _ in
            if prefs.configured {
                Task { await refresh(force: false) }
            }
        }
        .onChange(of: prefs.recentAlbumsPerLibrary) { _, _ in
            if prefs.configured {
                Task { await refresh(force: true) }
            }
        }
    }

    // MARK: Sections

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("최근 재생")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ShyniTheme.text)
                Spacer()
                NavigationLink("모두 보기") {
                    SectionListView(kind: .recent)
                }
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(ShyniTheme.text2)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(history.recentEntries.prefix(15)) { entry in
                        if entry.isPlaylist {
                            NavigationLink {
                                TracksView(mode: .playlist(Playlist(id: entry.plid, name: entry.title, coverUrl: entry.art, presetKey: entry.pkey)))
                            } label: {
                                RecentEntryCardView(entry: entry)
                                    .frame(width: 132)
                            }
                            .buttonStyle(.plain)
                        } else if entry.albumId > 0 {
                            NavigationLink {
                                TracksView(mode: .album(Album(lib: entry.lib, id: entry.albumId, title: entry.title, thumbUrl: entry.art, originKey: entry.org, artistTitle: entry.artist)))
                            } label: {
                                RecentEntryCardView(entry: entry)
                                    .frame(width: 132)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                let t = Track(lib: entry.lib, itemId: entry.item, title: entry.title, artist: entry.artist, album: entry.album, durationMs: entry.dur, artworkUrl: entry.art, originKey: entry.org)
                                PlaybackManager.shared.play(tracks: [t], startIndex: 0, context: "rc")
                            } label: {
                                RecentEntryCardView(entry: entry)
                                    .frame(width: 132)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var quickPicksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("빠른 선곡")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ShyniTheme.text)
                Spacer()
                NavigationLink("모두 보기") {
                    SectionListView(kind: .quickPicks(quickPicks))
                }
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(ShyniTheme.text2)
            }
            .padding(.horizontal, 16)

            LazyVStack(spacing: 0) {
                ForEach(Array(quickPicks.prefix(5).enumerated()), id: \.element.id) { idx, track in
                    TrackRowView(
                        track: track,
                        isCurrent: PlaybackManager.shared.currentItem?.trackIdentity == track.trackIdentity,
                        isPlaying: PlaybackManager.shared.isPlaying,
                        onTap: {
                            PlaybackManager.shared.play(tracks: quickPicks, startIndex: idx, context: "qp")
                        }
                    )
                }
            }
        }
    }

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Text("재생목록")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ShyniTheme.text)
                Menu {
                    Button {
                        showUrlImport = true
                    } label: { Label("URL 추가", systemImage: "link") }
                    Button {
                        showTagPicker = true
                    } label: { Label("태그 추가", systemImage: "tag") }
                    Button {
                        newPlaylistName = ""
                        showCreatePlaylist = true
                    } label: { Label("새 음악 재생목록 추가", systemImage: "plus.square") }
                    if !playlists.isEmpty {
                        Button {
                            showPlaylistOrder = true
                        } label: { Label("위치 편집", systemImage: "arrow.up.arrow.down") }
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(ShyniTheme.accent)
                }
                Spacer()
                NavigationLink("모두 보기") {
                    SectionListView(kind: .playlists)
                }
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(ShyniTheme.text2)
            }
            .padding(.horizontal, 16)

            if playlists.isEmpty {
                Button {
                    newPlaylistName = ""
                    showCreatePlaylist = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(ShyniTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("새 재생목록 만들기")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(ShyniTheme.text)
                            Text("자주 듣는 곡을 모아 나만의 목록을 만들어 보세요.")
                                .font(.system(size: 13.5))
                                .foregroundStyle(ShyniTheme.text2)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(playlists) { pl in
                            NavigationLink {
                                TracksView(mode: .playlist(pl))
                            } label: {
                                PlaylistCardView(playlist: pl)
                                    .frame(width: 132)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private var systemPlaylistsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("믹스와 차트")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ShyniTheme.text)
                Spacer()
                NavigationLink("모두 보기") {
                    SectionListView(kind: .systemPlaylists)
                }
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(ShyniTheme.text2)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(systemPlaylists) { pl in
                        NavigationLink {
                            TracksView(mode: .playlist(pl))
                        } label: {
                            PlaylistCardView(playlist: pl)
                                .frame(width: 132)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var preferredSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("선호 아티스트")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ShyniTheme.text)
                Spacer()
                NavigationLink("관리") {
                    PreferredArtistsView()
                }
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(ShyniTheme.text2)
            }
            .padding(.horizontal, 16)

            if preferredArtists.isEmpty {
                NavigationLink {
                    PreferredArtistsView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "star.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(ShyniTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("선호 아티스트 등록하기")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(ShyniTheme.text)
                            Text("선호 아티스트 중 최대 4명을 선정해 믹스를 구성합니다.")
                                .font(.system(size: 13.5))
                                .foregroundStyle(ShyniTheme.text2)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(ShyniTheme.text2)
                    }
                    .padding(14)
                    .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(preferredArtists) { artist in
                            VStack(spacing: 6) {
                                ShyniArtworkView(urlString: artist.thumbUrl, title: artist.title, isCircular: true)
                                    .frame(width: 82, height: 82)
                                Text(artist.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(ShyniTheme.text)
                                    .lineLimit(1)
                                    .frame(width: 84)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private var recentAlbumsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("최근 추가된 앨범")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ShyniTheme.text)
                Spacer()
                NavigationLink("모두 보기") {
                    SectionListView(kind: .recentAlbums(recentAlbums))
                }
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(ShyniTheme.text2)
            }
            .padding(.horizontal, 16)

            LazyVGrid(columns: gridColumns, spacing: 14) {
                ForEach(recentAlbums.prefix(18)) { album in
                    NavigationLink {
                        TracksView(mode: .album(album))
                    } label: {
                        AlbumCardView(album: album)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func emptyState(_ text: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "music.note.house")
                .font(.system(size: 46))
                .foregroundStyle(ShyniTheme.text2)
            Text(text)
                .font(.system(size: 16))
                .foregroundStyle(ShyniTheme.text2)
                .multilineTextAlignment(.center)
            AccentCapsuleButton(title: actionTitle, action: action)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.horizontal, 32)
    }

    // MARK: Data Loading

    private func refresh(force: Bool) async {
        guard prefs.configured else { return }
        loading = true
        errorMsg = nil
        defer { loading = false }

        do {
            async let homeTask = ShyniApi.shared.fetchHomeSections(force: force)
            async let plTask = ShyniApi.shared.fetchPlaylists()
            async let prefTask = ShyniApi.shared.fetchPreferredArtists()
            async let libTask = ShyniApi.shared.fetchLibraries(force: force)

            let (home, pl, pref, libs) = try await (homeTask, plTask, prefTask, libTask)
            quickPicks = home.quickPicks
            playlists = pl.user
            systemPlaylists = pl.system
            preferredArtists = pref
            libraries = libs

            if prefs.recentAlbumsPerLibrary {
                let order = prefs.recentAlbumLibraryOrder()
                let disabledIds = Set(order.filter { !$0.visible }.map(\.id))
                let enabledLibs = libs.filter { !disabledIds.contains($0.federatedId) }
                let (merged, anyOk) = await withTaskGroup(of: [Album]?.self) { group -> ([Album], Bool) in
                    for lib in enabledLibs {
                        group.addTask {
                            try? await ShyniApi.shared.fetchAlbums(ref: lib.ref, force: force)
                        }
                    }
                    var acc: [Album] = []
                    var ok = false
                    for await batch in group {
                        if let batch {
                            ok = true
                            acc.append(contentsOf: batch)
                        }
                    }
                    return (acc, ok)
                }
                guard !Task.isCancelled else { return }
                if anyOk {
                    recentAlbums = Array(merged.sorted { ($0.addedAt ?? "") > ($1.addedAt ?? "") }.prefix(300))
                } else if recentAlbums.isEmpty {
                    recentAlbums = home.recentAlbums
                }
            } else {
                guard !Task.isCancelled else { return }
                recentAlbums = home.recentAlbums
            }

            guard !Task.isCancelled else { return }
            lastRefreshAt = Date()
            HomeSnapshotStore.save(HomeSnapshotData(
                quickPicks: quickPicks,
                playlists: playlists,
                systemPlaylists: systemPlaylists,
                preferredArtists: preferredArtists,
                recentAlbums: recentAlbums,
                libraries: libraries
            ))
        } catch is CancellationError {
            return
        } catch {
            errorMsg = AppErrors.friendly(error)
        }
    }
}

import SwiftUI

struct LibraryBrowseView: View {
    let library: Library

    @State private var prefs = PrefsStore.shared
    @State private var albums: [Album] = []
    @State private var artists: [Artist] = []
    @State private var displayedAlbums: [Album] = []
    @State private var displayedArtists: [Artist] = []
    @State private var pageLimit = 60
    @State private var loadingAlbums = false
    @State private var loadingArtists = false
    @State private var errorAlbums: String? = nil
    @State private var errorArtists: String? = nil
    @State private var hasLoadedOnce = false
    @State private var showCardSize = false

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, min(8, prefs.cardColumnsAlbum)))
    }

    private var isAlbumsTab: Bool { prefs.libraryView == "albums" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // View / Sort Chips
                HStack(spacing: 8) {
                    chip("앨범", selected: isAlbumsTab) {
                        guard prefs.libraryView != "albums" else { return }
                        prefs.libraryView = "albums"
                        pageLimit = 60
                        Task { await loadAlbumsIfNeeded(force: false) }
                    }
                    chip("아티스트", selected: !isAlbumsTab) {
                        guard prefs.libraryView != "artists" else { return }
                        prefs.libraryView = "artists"
                        pageLimit = 60
                        Task { await loadArtistsIfNeeded(force: false) }
                    }
                    Spacer()
                    Button {
                        prefs.librarySort = prefs.librarySort == "recent" ? "name" : "recent"
                        rebuildSorted()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 12.5))
                            Text(prefs.librarySort == "recent" ? "최근 추가순" : "이름순")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(ShyniTheme.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(ShyniTheme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                if isAlbumsTab {
                    albumsBody
                } else {
                    artistsBody
                }
            }
            .padding(.top, 12)
            .shyniScrollBottomPadding(extra: 20)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(library.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showCardSize = true
                } label: { Image(systemName: "square.grid.2x2") }
                .accessibilityLabel("카드 크기 조정")
                .popover(isPresented: $showCardSize) {
                    CardSizePopoverView(columns: $prefs.cardColumnsAlbum)
                        .presentationCompactAdaptation(.popover)
                }
                Button {
                    prefs.libraryBrowseForm = prefs.libraryBrowseForm == "grid" ? "list" : "grid"
                } label: {
                    Image(systemName: prefs.libraryBrowseForm == "grid" ? "list.bullet" : "rectangle.grid.2x2")
                }
            }
        }
        .refreshable {
            await loadActive(force: true)
        }
        .task {
            guard !hasLoadedOnce else { return }
            hasLoadedOnce = true
            await bootstrap()
        }
    }

    // MARK: Albums Section

    @ViewBuilder
    private var albumsBody: some View {
        if loadingAlbums && displayedAlbums.isEmpty {
            ProgressView("불러오는 중…")
                .tint(ShyniTheme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
        } else if let err = errorAlbums, displayedAlbums.isEmpty {
            retryState(err) {
                Task { await loadAlbumsIfNeeded(force: true) }
            }
        } else if displayedAlbums.isEmpty {
            Text("앨범이 없습니다.")
                .foregroundStyle(ShyniTheme.text2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
        } else {
            HStack {
                Text("앨범 \(displayedAlbums.count)개")
                    .font(.system(size: 14))
                    .foregroundStyle(ShyniTheme.text2)
                if loadingAlbums {
                    ProgressView().controlSize(.mini).tint(ShyniTheme.accent)
                }
            }
            .padding(.horizontal, 16)

            let visibleCount = min(pageLimit, displayedAlbums.count)
            let slice = displayedAlbums[..<visibleCount]
            let triggerIdx = max(0, visibleCount - 6)
            if prefs.libraryBrowseForm == "grid" {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(Array(slice.enumerated()), id: \.element.id) { idx, album in
                        NavigationLink {
                            TracksView(mode: .album(album))
                        } label: {
                            AlbumCardView(album: album)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if idx >= triggerIdx {
                                loadNextPage(total: displayedAlbums.count)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(Array(slice.enumerated()), id: \.element.id) { idx, album in
                        NavigationLink {
                            TracksView(mode: .album(album))
                        } label: {
                            HStack(spacing: 12) {
                                ShyniArtworkView(urlString: album.thumbUrl, title: album.title, cornerRadius: 8)
                                    .frame(width: 50, height: 50)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.title)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(ShyniTheme.text)
                                        .lineLimit(1)
                                    Text([album.artistTitle, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(ShyniTheme.text2)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if idx >= triggerIdx {
                                loadNextPage(total: displayedAlbums.count)
                            }
                        }
                    }
                }
            }

            if displayedAlbums.count > visibleCount {
                loadMoreFooter(remaining: displayedAlbums.count - visibleCount) {
                    loadNextPage(total: displayedAlbums.count)
                }
            }
        }
    }

    // MARK: Artists Section

    @ViewBuilder
    private var artistsBody: some View {
        if loadingArtists && displayedArtists.isEmpty {
            ProgressView("불러오는 중…")
                .tint(ShyniTheme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
        } else if let err = errorArtists, displayedArtists.isEmpty {
            retryState(err) {
                Task { await loadArtistsIfNeeded(force: true) }
            }
        } else if displayedArtists.isEmpty {
            Text("아티스트가 없습니다.")
                .foregroundStyle(ShyniTheme.text2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
        } else {
            HStack {
                Text("아티스트 \(displayedArtists.count)개")
                    .font(.system(size: 14))
                    .foregroundStyle(ShyniTheme.text2)
                if loadingArtists {
                    ProgressView().controlSize(.mini).tint(ShyniTheme.accent)
                }
            }
            .padding(.horizontal, 16)

            let visibleCount = min(pageLimit, displayedArtists.count)
            let slice = displayedArtists[..<visibleCount]
            let triggerIdx = max(0, visibleCount - 6)
            if prefs.libraryBrowseForm == "grid" {
                LazyVGrid(columns: gridColumns, spacing: 14) {
                    ForEach(Array(slice.enumerated()), id: \.element.id) { idx, artist in
                        NavigationLink {
                            ArtistAlbumsView(artist: artist, libraryRef: library.ref)
                        } label: {
                            ArtistCardView(artist: artist)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if idx >= triggerIdx {
                                loadNextPage(total: displayedArtists.count)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(Array(slice.enumerated()), id: \.element.id) { idx, artist in
                        NavigationLink {
                            ArtistAlbumsView(artist: artist, libraryRef: library.ref)
                        } label: {
                            HStack(spacing: 12) {
                                ShyniArtworkView(urlString: artist.thumbUrl, title: artist.title, isCircular: true)
                                    .frame(width: 48, height: 48)
                                Text(artist.title)
                                    .font(.system(size: 16.5, weight: .semibold))
                                    .foregroundStyle(ShyniTheme.text)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if idx >= triggerIdx {
                                loadNextPage(total: displayedArtists.count)
                            }
                        }
                    }
                }
            }

            if displayedArtists.count > visibleCount {
                loadMoreFooter(remaining: displayedArtists.count - visibleCount) {
                    loadNextPage(total: displayedArtists.count)
                }
            }
        }
    }

    // MARK: Components

    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(selected ? ShyniTheme.onAccent : ShyniTheme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(selected ? ShyniTheme.accent : ShyniTheme.card, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func retryState(_ err: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            Text(err)
                .font(.system(size: 15.5))
                .foregroundStyle(ShyniTheme.text2)
                .multilineTextAlignment(.center)
            Button("다시 시도", action: action)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(ShyniTheme.onAccent)
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(ShyniTheme.accent, in: Capsule())
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
        .padding(.horizontal, 24)
    }

    private func loadMoreFooter(remaining: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("더 보기 (\(remaining)개 남음)")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(ShyniTheme.text)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .onAppear {
            action()
        }
    }

    private func loadNextPage(total: Int) {
        let next = min(total, pageLimit + 60)
        if next > pageLimit {
            pageLimit = next
        }
    }

    // MARK: Sorting & Data Loading

    private func rebuildSorted() {
        let sortMode = prefs.librarySort
        let srcAlbums = albums
        let srcArtists = artists
        Task.detached(priority: .userInitiated) {
            let sortedAlbs: [Album]
            let sortedArts: [Artist]
            if sortMode == "name" {
                sortedAlbs = srcAlbums.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
                sortedArts = srcArtists.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
            } else {
                sortedAlbs = srcAlbums.sorted { ($0.addedAt ?? "") > ($1.addedAt ?? "") }
                sortedArts = srcArtists.sorted { ($0.addedAt ?? "") > ($1.addedAt ?? "") }
            }
            await MainActor.run {
                self.displayedAlbums = sortedAlbs
                self.displayedArtists = sortedArts
            }
        }
    }

    private func bootstrap() async {
        // 1. Instantly show disk/memory cached items (matches Android 0ms open)
        if let cachedAlbs = await ShyniApi.shared.cachedAlbums(ref: library.ref), !cachedAlbs.isEmpty {
            albums = cachedAlbs
        }
        if let cachedArts = await ShyniApi.shared.cachedArtists(ref: library.ref), !cachedArts.isEmpty {
            artists = cachedArts
        }
        if !albums.isEmpty || !artists.isEmpty {
            rebuildSorted()
        }

        // 2. Fetch active tab immediately without blocking on the other tab
        if isAlbumsTab {
            await loadAlbumsIfNeeded(force: false)
            Task { await loadArtistsIfNeeded(force: false) }
        } else {
            await loadArtistsIfNeeded(force: false)
            Task { await loadAlbumsIfNeeded(force: false) }
        }
    }

    private func loadActive(force: Bool) async {
        if isAlbumsTab {
            await loadAlbumsIfNeeded(force: force)
        } else {
            await loadArtistsIfNeeded(force: force)
        }
    }

    private func loadAlbumsIfNeeded(force: Bool) async {
        if !force && !albums.isEmpty && loadingAlbums { return }
        loadingAlbums = true
        errorAlbums = nil
        defer { loadingAlbums = false }
        do {
            let fetched = try await ShyniApi.shared.fetchAlbums(ref: library.ref, force: force)
            guard !Task.isCancelled else { return }
            albums = fetched
            rebuildSorted()
        } catch is CancellationError {
            return
        } catch {
            if albums.isEmpty {
                errorAlbums = AppErrors.friendly(error)
            }
        }
    }

    private func loadArtistsIfNeeded(force: Bool) async {
        if !force && !artists.isEmpty && loadingArtists { return }
        loadingArtists = true
        errorArtists = nil
        defer { loadingArtists = false }
        do {
            let fetched = try await ShyniApi.shared.fetchArtists(ref: library.ref, force: force)
            guard !Task.isCancelled else { return }
            artists = fetched
            rebuildSorted()
        } catch is CancellationError {
            return
        } catch {
            if artists.isEmpty {
                errorArtists = AppErrors.friendly(error)
            }
        }
    }
}

import SwiftUI

struct SearchView: View {
    @State private var prefs = PrefsStore.shared
    @State private var history = HistoryStore.shared
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var loading = false
    @State private var hasSearched = false
    @State private var errorMsg: String? = nil
    @State private var partialNotice: String? = nil
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var searchGen = 0
    @State private var showFilterSheet = false
    @State private var sortMode: String = PrefsStore.shared.searchSort()
    @State private var kindsMask: Int = PrefsStore.shared.searchKindsMask
    @State private var unified: Bool = PrefsStore.shared.searchUnified()

    private var artists: [SearchHit] { hits.filter { $0.kind == PrefsStore.searchArtist } }
    private var albums: [SearchHit] { hits.filter { $0.kind == PrefsStore.searchAlbum } }
    private var tracks: [SearchHit] { hits.filter { $0.kind == PrefsStore.searchTrack } }

    var body: some View {
        VStack(spacing: 0) {
            // Search Bar
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(ShyniTheme.text2)
                    TextField("아티스트, 앨범, 곡 검색", text: $query)
                        .submitLabel(.search)
                        .onSubmit { Task { await executeSearch() } }
                        .foregroundStyle(ShyniTheme.text)
                    if !query.isEmpty {
                        Button {
                            query = ""
                            searchTask?.cancel()
                            searchGen += 1
                            loading = false
                            hasSearched = false
                            errorMsg = nil
                            partialNotice = nil
                            hits = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(ShyniTheme.text2)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("검색어 지우기")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 12))

                // Sort & Filter chips
                HStack(spacing: 8) {
                    let expand = prefs.searchExpand()
                    Menu {
                        Button("인기순") { sortMode = PrefsStore.searchSortPopular; prefs.setSearchSort(sortMode); if hasSearched { Task { await executeSearch() } } }
                        Button("최신순") { sortMode = PrefsStore.searchSortLatest; prefs.setSearchSort(sortMode); if hasSearched { Task { await executeSearch() } } }
                        Button("정확도순") { sortMode = PrefsStore.searchSortRelevance; prefs.setSearchSort(sortMode); if hasSearched { Task { await executeSearch() } } }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down").font(.system(size: 12.5))
                            Text(sortLabel(sortMode)).font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(expand ? ShyniTheme.text : ShyniTheme.text2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(ShyniTheme.card, in: Capsule())
                    }
                    .disabled(!expand)

                    Button {
                        showFilterSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.3").font(.system(size: 12.5))
                            Text("검색 대상").font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(ShyniTheme.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(ShyniTheme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(ShyniTheme.bgSoft)

            Divider().background(ShyniTheme.hairline)

            ScrollView {
                if !prefs.configured {
                    Text("설정 탭에서 서버를 먼저 등록해 주세요")
                        .font(.system(size: 15.5))
                        .foregroundStyle(ShyniTheme.text2)
                        .padding(.vertical, 60)
                } else if loading {
                    ProgressView("검색 중…").tint(ShyniTheme.accent).padding(.vertical, 60)
                } else if let err = errorMsg {
                    Text(err).font(.system(size: 15.5)).foregroundStyle(ShyniTheme.text2).padding(.vertical, 60)
                } else if !hasSearched {
                    // Recent search queries
                    if !history.recentSearches.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("최근 검색어")
                                    .font(.system(size: 16.5, weight: .bold))
                                    .foregroundStyle(ShyniTheme.text)
                                Spacer()
                                Button("지우기") { history.clearSearchQueries() }
                                    .font(.system(size: 14))
                                    .foregroundStyle(ShyniTheme.text2)
                            }
                            .padding(.horizontal, 16)

                            ForEach(history.recentSearches, id: \.self) { recent in
                                HStack {
                                    Image(systemName: "clock")
                                        .font(.system(size: 14.5))
                                        .foregroundStyle(ShyniTheme.text2)
                                    Text(recent)
                                        .font(.system(size: 16))
                                        .foregroundStyle(ShyniTheme.text)
                                    Spacer()
                                    Button {
                                        history.removeSearchQuery(recent)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 13.5))
                                            .foregroundStyle(ShyniTheme.text2)
                                            .frame(width: 36, height: 36)
                                            .contentShape(Rectangle())
                                    }
                                    .accessibilityLabel("'\(recent)' 검색 기록 삭제")
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    query = recent
                                    Task { await executeSearch() }
                                }
                            }
                        }
                        .padding(.top, 14)
                        .shyniScrollBottomPadding(extra: 20)
                    }
                } else if hits.isEmpty {
                    Text("검색 결과가 없습니다.")
                        .font(.system(size: 16))
                        .foregroundStyle(ShyniTheme.text2)
                        .padding(.vertical, 60)
                } else {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if let notice = partialNotice {
                            Label(notice, systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                                .padding(.horizontal, 16)
                        }
                        if !artists.isEmpty {
                            Text("아티스트 (\(artists.count)개)")
                                .font(.system(size: 17.5, weight: .bold))
                                .padding(.horizontal, 16)
                            ForEach(artists) { hit in
                                NavigationLink {
                                    ArtistAlbumsView(
                                        artist: Artist(lib: hit.lib, id: hit.itemId, title: hit.title, thumbUrl: hit.thumbUrl, originKey: hit.originKey),
                                        libraryRef: LibRef.from(lib: hit.lib, originKey: hit.originKey)
                                    )
                                } label: {
                                    hitRow(hit, circular: true)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if !albums.isEmpty {
                            Text("앨범 (\(albums.count)개)")
                                .font(.system(size: 17.5, weight: .bold))
                                .padding(.horizontal, 16)
                            ForEach(albums) { hit in
                                NavigationLink {
                                    TracksView(mode: .album(Album(lib: hit.lib, id: hit.itemId, title: hit.title, thumbUrl: hit.thumbUrl, originKey: hit.originKey, artistTitle: hit.subtitle)))
                                } label: {
                                    hitRow(hit, circular: false)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if !tracks.isEmpty {
                            Text("곡 (\(tracks.count)개)")
                                .font(.system(size: 17.5, weight: .bold))
                                .padding(.horizontal, 16)
                            ForEach(tracks) { hit in
                                let t = Track(lib: hit.lib, itemId: hit.itemId, title: hit.title, artist: hit.subtitle, album: hit.albumTitle, durationMs: 0, artworkUrl: hit.thumbUrl, originKey: hit.originKey)
                                TrackRowView(
                                    track: t,
                                    isCurrent: PlaybackManager.shared.currentItem?.trackIdentity == t.trackIdentity,
                                    isPlaying: PlaybackManager.shared.isPlaying,
                                    onTap: { PlaybackManager.shared.play(tracks: [t], startIndex: 0) }
                                )
                            }
                        }
                    }
                    .padding(.top, 14)
                    .shyniScrollBottomPadding(extra: 20)
                }
            }
            .refreshable {
                if hasSearched { await executeSearch() }
            }
        }
        .background(ShyniTheme.bg)
        .navigationTitle("검색")
        .sheet(isPresented: $showFilterSheet) {
            filterSheet
                .presentationDetents([.medium])
        }
    }

    private func hitRow(_ hit: SearchHit, circular: Bool) -> some View {
        HStack(spacing: 12) {
            ShyniArtworkView(urlString: hit.thumbUrl, title: hit.title, cornerRadius: 8, isCircular: circular)
                .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(hit.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(ShyniTheme.text)
                    .lineLimit(1)
                if !hit.subtitle.isEmpty {
                    Text(hit.subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(ShyniTheme.text2)
                        .lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 13.5)).foregroundStyle(ShyniTheme.text2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
    }

    private var filterSheet: some View {
        NavigationStack {
            List {
                Section("검색 대상") {
                    kindToggle("아티스트", flag: PrefsStore.searchArtist)
                    kindToggle("앨범", flag: PrefsStore.searchAlbum)
                    kindToggle("곡", flag: PrefsStore.searchTrack)
                }
                Section("검색 범위") {
                    Toggle("통합검색", isOn: $unified)
                        .tint(ShyniTheme.accent)
                        .onChange(of: unified) { _, val in prefs.setSearchUnified(val) }
                }
            }
            .navigationTitle("검색 대상 선택")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("완료") {
                        showFilterSheet = false
                        if hasSearched { Task { await executeSearch() } }
                    }
                }
            }
        }
    }

    private func kindToggle(_ label: String, flag: Int) -> some View {
        Toggle(label, isOn: Binding(
            get: { kindsMask & flag != 0 },
            set: { on in
                let next = on ? (kindsMask | flag) : (kindsMask & ~flag)
                if next == 0 {
                    ToastCenter.shared.show("검색 대상을 하나 이상 선택해 주세요")
                } else {
                    kindsMask = next
                    prefs.searchKindsMask = next
                }
            }
        ))
        .tint(ShyniTheme.accent)
    }

    private func sortLabel(_ s: String) -> String {
        switch s {
        case PrefsStore.searchSortLatest: return "최신순"
        case PrefsStore.searchSortRelevance: return "정확도순"
        default: return "인기순"
        }
    }

    private func executeSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        searchTask?.cancel()
        searchGen += 1
        let myGen = searchGen
        history.addSearchQuery(q)
        hasSearched = true
        loading = true
        errorMsg = nil
        partialNotice = nil

        let currentUnified = unified
        let currentKinds = kindsMask
        let currentSort = sortMode
        let expand = prefs.searchExpand()
        let excluded = prefs.searchExcludedLibIds()

        let task = Task {
            do {
                if currentUnified {
                    let result = try await ShyniApi.shared.searchGlobal(query: q, kindsMask: currentKinds, expand: expand, sort: currentSort)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard self.searchGen == myGen else { return }
                        self.hits = result
                        self.loading = false
                    }
                } else {
                    let libs = try await ShyniApi.shared.fetchLibraries()
                    let targets = libs.filter { !excluded.contains($0.federatedId) }
                    var merged: [SearchHit] = []
                    var seen = Set<String>()
                    var okCount = 0
                    var failCount = 0
                    for lib in targets {
                        if Task.isCancelled { return }
                        do {
                            let res = try await ShyniApi.shared.searchLibrary(ref: lib.ref, query: q, kindsMask: currentKinds, expand: expand, sort: currentSort)
                            okCount += 1
                            for h in res where !seen.contains(h.id) {
                                seen.insert(h.id)
                                merged.append(h)
                            }
                        } catch is CancellationError {
                            return
                        } catch {
                            failCount += 1
                        }
                    }
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard self.searchGen == myGen else { return }
                        if !targets.isEmpty && okCount == 0 && failCount > 0 {
                            self.hits = []
                            self.errorMsg = "검색에 실패했습니다. 네트워크 상태를 확인해 주세요."
                        } else {
                            self.hits = merged
                            if failCount > 0 {
                                self.partialNotice = "일부 라이브러리(\(failCount)곳) 검색에 실패했습니다."
                            }
                        }
                        self.loading = false
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.searchGen == myGen else { return }
                    self.errorMsg = AppErrors.friendly(error)
                    self.loading = false
                }
            }
        }
        searchTask = task
        await task.value
    }
}

import SwiftUI

struct ArtistAlbumsView: View {
    let artist: Artist
    let libraryRef: LibRef

    @State private var prefs = PrefsStore.shared
    @State private var info: ArtistInfo? = nil
    @State private var albums: [Album] = []
    @State private var loading = true
    @State private var bioExpanded = false
    @State private var isPreferred = false
    @State private var showCardSize = false
    @State private var showBestDialog = false
    @State private var bestLimitText = "20"

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, min(8, prefs.cardColumnsAlbum)))
    }

    private var yearRangeText: String {
        let years = albums.compactMap(\.year).sorted()
        guard let first = years.first, let last = years.last else { return "" }
        return first == last ? "\(first)" : "\(first)–\(last)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Header
                HStack(spacing: 16) {
                    ShyniArtworkView(urlString: info?.thumbUrl ?? artist.thumbUrl, title: artist.title, isCircular: true)
                        .frame(width: 80, height: 80)
                        .shadow(color: .black.opacity(0.22), radius: 8, y: 4)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(artist.title)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(ShyniTheme.text)
                            .lineLimit(2)

                        Text("앨범 \(albums.count)개" + (yearRangeText.isEmpty ? "" : " · \(yearRangeText)"))
                            .font(.system(size: 14.5))
                            .foregroundStyle(ShyniTheme.text2)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)

                // Action chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        AccentCapsuleButton(title: "전체 재생", icon: "play.fill") {
                            Task { await playAll() }
                        }
                        if let code = info?.metadataCode ?? artist.metadataCode, !code.isEmpty {
                            GhostCapsuleButton(
                                title: isPreferred ? "선호 아티스트 해제" : "선호 아티스트로 등록",
                                icon: isPreferred ? "star.fill" : "star",
                                tint: isPreferred ? ShyniTheme.accent : ShyniTheme.text
                            ) {
                                Task { await togglePreferred(code: code) }
                            }
                        }
                        GhostCapsuleButton(title: "다운로드", icon: "arrow.down.circle") {
                            Task { await downloadAll() }
                        }
                        GhostCapsuleButton(title: "BEST 만들기", icon: "sparkles") {
                            bestLimitText = "20"
                            showBestDialog = true
                        }
                    }
                    .padding(.horizontal, 16)
                }

                // Expandable bio
                if let bio = info?.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(bio)
                            .font(.system(size: 15))
                            .foregroundStyle(ShyniTheme.text2)
                            .lineLimit(bioExpanded ? nil : 3)
                        Button(bioExpanded ? "접기" : "펼치기") {
                            withAnimation { bioExpanded.toggle() }
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(ShyniTheme.accent)
                    }
                    .padding(.horizontal, 16)
                }

                // Albums section
                HStack {
                    Text("앨범")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(ShyniTheme.text)
                    Spacer()
                }
                .padding(.horizontal, 16)

                if loading {
                    ProgressView("불러오는 중…").tint(ShyniTheme.accent).frame(maxWidth: .infinity).padding(.vertical, 40)
                } else if albums.isEmpty {
                    Text("앨범이 없습니다.")
                        .font(.system(size: 15.5))
                        .foregroundStyle(ShyniTheme.text2)
                        .padding(.horizontal, 16)
                } else if prefs.artistAlbumsForm == "grid" {
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        ForEach(albums) { alb in
                            NavigationLink {
                                TracksView(mode: .album(alb))
                            } label: {
                                AlbumCardView(album: alb)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(albums) { alb in
                            NavigationLink {
                                TracksView(mode: .album(alb))
                            } label: {
                                HStack(spacing: 12) {
                                    ShyniArtworkView(urlString: alb.thumbUrl, title: alb.title, cornerRadius: 8)
                                        .frame(width: 52, height: 52)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(alb.title).font(.system(size: 16, weight: .semibold)).foregroundStyle(ShyniTheme.text)
                                        if let y = alb.year {
                                            Text("\(y)").font(.system(size: 13.5)).foregroundStyle(ShyniTheme.text2)
                                        }
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.top, 12)
            .shyniScrollBottomPadding(extra: 20)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(artist.title)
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
                    prefs.artistAlbumsForm = prefs.artistAlbumsForm == "grid" ? "list" : "grid"
                } label: {
                    Image(systemName: prefs.artistAlbumsForm == "grid" ? "list.bullet" : "rectangle.grid.2x2")
                }
            }
        }
        .alert("BEST 만들기", isPresented: $showBestDialog) {
            TextField("곡 수 (1~200)", text: $bestLimitText)
                .keyboardType(.numberPad)
            Button("만들기") {
                let limit = max(1, min(200, Int(bestLimitText) ?? 20))
                let plName = "\(artist.title) BEST"
                PlaylistWorkState.shared.enqueue(label: "'\(plName)' 생성 중…") {
                    let pl = try await ShyniApi.shared.createPlaylist(name: plName)
                    if let pid = pl.id {
                        let added = try await ShyniApi.shared.addArtistToPlaylist(playlistId: pid, artist: artist, trackLimit: limit)
                        return "'\(plName)'에 \(added)곡 추가했습니다"
                    }
                    return "'\(plName)' 재생목록을 만들었습니다"
                }
            }
            Button("취소", role: .cancel) {}
        }
        .task {
            if albums.isEmpty {
                await load()
            }
        }
    }

    private func load() async {
        loading = albums.isEmpty
        defer { loading = false }
        let infoTask = Task {
            let fetchedInfo = try? await ShyniApi.shared.fetchArtistInfo(ref: libraryRef, artistId: artist.id)
            if !Task.isCancelled, let fetchedInfo {
                await MainActor.run { self.info = fetchedInfo }
            }
            if let prefsList = try? await ShyniApi.shared.fetchPreferredArtists(), !Task.isCancelled {
                let code = fetchedInfo?.metadataCode ?? artist.metadataCode
                if let code {
                    await MainActor.run {
                        self.isPreferred = prefsList.contains { $0.code == code }
                    }
                }
            }
        }
        do {
            let fetched = try await ShyniApi.shared.fetchArtistAlbums(ref: libraryRef, artistId: artist.id)
            if !Task.isCancelled {
                albums = fetched.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
            }
        } catch is CancellationError {
            infoTask.cancel()
        } catch {
            // Keep existing albums on transient failure
        }
    }

    private func togglePreferred(code: String) async {
        do {
            if isPreferred {
                _ = try await ShyniApi.shared.removePreferredArtist(code: code)
                isPreferred = false
                ToastCenter.shared.show("선호 아티스트에서 해제했습니다")
            } else {
                _ = try await ShyniApi.shared.addPreferredArtist(code: code)
                isPreferred = true
                ToastCenter.shared.show("선호 아티스트로 등록했습니다")
            }
            PrefsStore.shared.bumpDataRevision()
        } catch {
            ToastCenter.shared.show(AppErrors.friendly(error), isError: true)
        }
    }

    private func playAll() async {
        var all: [Track] = []
        for a in albums {
            if let t = try? await ShyniApi.shared.fetchAlbumTracks(ref: libraryRef, albumId: a.id) {
                all.append(contentsOf: t)
            }
        }
        if !all.isEmpty {
            PlaybackManager.shared.play(tracks: all, startIndex: 0)
        }
    }

    private func downloadAll() async {
        ToastCenter.shared.show("'\(artist.title)' 트랙 목록을 불러오는 중…")
        var all: [Track] = []
        for a in albums {
            if let t = try? await ShyniApi.shared.fetchAlbumTracks(ref: libraryRef, albumId: a.id) {
                all.append(contentsOf: t)
            }
        }
        if !all.isEmpty {
            DownloadManager.shared.enqueueArtist(artist: artist, info: info, albums: albums, tracks: all)
        }
    }
}

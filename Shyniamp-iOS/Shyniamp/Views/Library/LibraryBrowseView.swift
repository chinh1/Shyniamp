import SwiftUI

struct LibraryBrowseView: View {
    let library: Library

    @State private var prefs = PrefsStore.shared
    @State private var albums: [Album] = []
    @State private var artists: [Artist] = []
    @State private var pageLimit = 50
    @State private var loading = true
    @State private var errorMsg: String? = nil
    @State private var showCardSize = false

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, min(8, prefs.cardColumnsAlbum)))
    }

    private var sortedAlbums: [Album] {
        if prefs.librarySort == "name" {
            return albums.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        }
        return albums.sorted { ($0.addedAt ?? "") > ($1.addedAt ?? "") }
    }

    private var sortedArtists: [Artist] {
        if prefs.librarySort == "name" {
            return artists.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        }
        return artists.sorted { ($0.addedAt ?? "") > ($1.addedAt ?? "") }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // View / Sort Chips
                HStack(spacing: 8) {
                    chip("앨범", selected: prefs.libraryView == "albums") {
                        prefs.libraryView = "albums"
                        pageLimit = 50
                    }
                    chip("아티스트", selected: prefs.libraryView == "artists") {
                        prefs.libraryView = "artists"
                        pageLimit = 50
                    }
                    Spacer()
                    Button {
                        prefs.librarySort = prefs.librarySort == "recent" ? "name" : "recent"
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11))
                            Text(prefs.librarySort == "recent" ? "최근 추가순" : "이름순")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(ShyniTheme.text)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(ShyniTheme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                if loading {
                    ProgressView("불러오는 중…").tint(ShyniTheme.accent).frame(maxWidth: .infinity).padding(.vertical, 60)
                } else if let err = errorMsg {
                    Text(err).font(.system(size: 14)).foregroundStyle(ShyniTheme.text2).padding(24)
                } else if prefs.libraryView == "albums" {
                    Text("앨범 \(albums.count)개")
                        .font(.system(size: 12.5))
                        .foregroundStyle(ShyniTheme.text2)
                        .padding(.horizontal, 16)

                    if sortedAlbums.isEmpty {
                        Text("앨범이 없습니다.").foregroundStyle(ShyniTheme.text2).padding(32)
                    } else {
                        let slice = Array(sortedAlbums.prefix(pageLimit))
                        if prefs.libraryBrowseForm == "grid" {
                            LazyVGrid(columns: gridColumns, spacing: 14) {
                                ForEach(slice) { album in
                                    NavigationLink {
                                        TracksView(mode: .album(album))
                                    } label: {
                                        AlbumCardView(album: album)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(slice) { album in
                                    NavigationLink {
                                        TracksView(mode: .album(album))
                                    } label: {
                                        HStack(spacing: 12) {
                                            ShyniArtworkView(urlString: album.thumbUrl, title: album.title, cornerRadius: 8)
                                                .frame(width: 50, height: 50)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(album.title).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(ShyniTheme.text).lineLimit(1)
                                                Text([album.artistTitle, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                                                    .font(.system(size: 12)).foregroundStyle(ShyniTheme.text2)
                                            }
                                            Spacer()
                                        }
                                        .padding(.horizontal, 16)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if sortedAlbums.count > pageLimit {
                            moreButton(remaining: sortedAlbums.count - pageLimit) {
                                pageLimit += 50
                            }
                        }
                    }
                } else {
                    Text("아티스트 \(artists.count)개")
                        .font(.system(size: 12.5))
                        .foregroundStyle(ShyniTheme.text2)
                        .padding(.horizontal, 16)

                    if sortedArtists.isEmpty {
                        Text("아티스트가 없습니다.").foregroundStyle(ShyniTheme.text2).padding(32)
                    } else {
                        let slice = Array(sortedArtists.prefix(pageLimit))
                        if prefs.libraryBrowseForm == "grid" {
                            LazyVGrid(columns: gridColumns, spacing: 14) {
                                ForEach(slice) { artist in
                                    NavigationLink {
                                        ArtistAlbumsView(artist: artist, libraryRef: library.ref)
                                    } label: {
                                        ArtistCardView(artist: artist)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(slice) { artist in
                                    NavigationLink {
                                        ArtistAlbumsView(artist: artist, libraryRef: library.ref)
                                    } label: {
                                        HStack(spacing: 12) {
                                            ShyniArtworkView(urlString: artist.thumbUrl, title: artist.title, isCircular: true)
                                                .frame(width: 48, height: 48)
                                            Text(artist.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(ShyniTheme.text)
                                            Spacer()
                                        }
                                        .padding(.horizontal, 16)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if sortedArtists.count > pageLimit {
                            moreButton(remaining: sortedArtists.count - pageLimit) {
                                pageLimit += 50
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(library.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showCardSize = true
                } label: { Image(systemName: "square.grid.2x2") }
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
        .task { await load() }
    }

    private func chip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(selected ? ShyniTheme.onAccent : ShyniTheme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(selected ? ShyniTheme.accent : ShyniTheme.card, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func moreButton(remaining: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("더 보기 (\(remaining)개 남음)")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ShyniTheme.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func load() async {
        loading = true
        errorMsg = nil
        do {
            async let albs = ShyniApi.shared.fetchAlbums(ref: library.ref)
            async let arts = ShyniApi.shared.fetchArtists(ref: library.ref)
            (albums, artists) = try await (albs, arts)
        } catch {
            errorMsg = AppErrors.friendly(error)
        }
        loading = false
    }
}

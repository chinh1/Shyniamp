import SwiftUI

struct SectionListView: View {
    enum Kind {
        case recent
        case quickPicks([Track])
        case playlists
        case systemPlaylists
        case recentAlbums([Album])
    }

    let kind: Kind

    @State private var prefs = PrefsStore.shared
    @State private var history = HistoryStore.shared
    @State private var playlists: [Playlist] = []
    @State private var loading = false
    @State private var showCreate = false
    @State private var showUrlImport = false
    @State private var showTagPicker = false
    @State private var showOrderEdit = false
    @State private var newName = ""
    @State private var showClearConfirm = false
    @State private var renameTarget: Playlist? = nil
    @State private var deleteTarget: Playlist? = nil
    @State private var coverTarget: Playlist? = nil
    @State private var showCardSize = false

    private var title: String {
        switch kind {
        case .recent: return "최근 재생"
        case .quickPicks: return "빠른 선곡"
        case .playlists: return "재생목록"
        case .systemPlaylists: return "믹스와 차트"
        case .recentAlbums: return "최근 추가된 앨범"
        }
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, min(8, prefs.cardColumnsHome)))
    }

    var body: some View {
        ScrollView {
            Group {
                switch kind {
            case .recent:
                if history.recentEntries.isEmpty {
                    empty("최근 재생 기록이 없습니다.")
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(history.recentEntries) { entry in
                            NavigationLink {
                                if entry.isPlaylist {
                                    TracksView(mode: .playlist(Playlist(id: entry.plid, name: entry.title, coverUrl: entry.art, presetKey: entry.pkey)))
                                } else {
                                    TracksView(mode: .album(Album(lib: entry.lib, id: max(entry.albumId, entry.item), title: entry.title, thumbUrl: entry.art, originKey: entry.org, artistTitle: entry.artist)))
                                }
                            } label: {
                                RecentEntryCardView(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }

            case .quickPicks(let tracks):
                if tracks.isEmpty {
                    empty("빠른 선곡이 없습니다.")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { idx, t in
                            TrackRowView(
                                track: t,
                                isCurrent: PlaybackManager.shared.currentItem?.trackIdentity == t.trackIdentity,
                                isPlaying: PlaybackManager.shared.isPlaying,
                                onTap: { PlaybackManager.shared.play(tracks: tracks, startIndex: idx, context: "qp") }
                            )
                        }
                    }
                    .padding(.vertical, 8)
                }

            case .playlists, .systemPlaylists:
                if loading {
                    ProgressView().tint(ShyniTheme.accent).padding(.vertical, 60)
                } else if playlists.isEmpty {
                    empty("재생목록이 없습니다.\n오른쪽 위 + 를 눌러 새 재생목록을 만들 수 있습니다.")
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(playlists) { pl in
                            NavigationLink {
                                TracksView(mode: .playlist(pl))
                            } label: {
                                PlaylistCardView(playlist: pl)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    coverTarget = pl
                                } label: { Label("표지 수정", systemImage: "photo") }
                                if !pl.isSystem {
                                    Button {
                                        newName = pl.name
                                        renameTarget = pl
                                    } label: { Label("이름수정", systemImage: "pencil") }
                                    Button(role: .destructive) {
                                        deleteTarget = pl
                                    } label: { Label("목록삭제", systemImage: "trash") }
                                }
                            }
                        }
                    }
                    .padding(16)
                }

            case .recentAlbums(let albums):
                if albums.isEmpty {
                    empty("앨범이 없습니다.")
                } else {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(albums) { alb in
                            NavigationLink {
                                TracksView(mode: .album(alb))
                            } label: {
                                AlbumCardView(album: alb)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
                }
            }
            .shyniScrollBottomPadding(extra: 20)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if case .playlists = kind {
                    Menu {
                        Button {
                            showUrlImport = true
                        } label: { Label("URL 추가", systemImage: "link") }
                        Button {
                            showTagPicker = true
                        } label: { Label("태그 추가", systemImage: "tag") }
                        Button {
                            newName = ""
                            showCreate = true
                        } label: { Label("새 음악 재생목록 추가", systemImage: "plus.square") }
                        if !playlists.isEmpty {
                            Button {
                                showOrderEdit = true
                            } label: { Label("위치 편집", systemImage: "arrow.up.arrow.down") }
                        }
                    } label: { Image(systemName: "plus") }
                    .accessibilityLabel("재생목록 추가 및 편집")
                }
                if case .recent = kind, !history.recentEntries.isEmpty {
                    Button("전체 삭제") { showClearConfirm = true }
                        .foregroundStyle(ShyniTheme.error)
                }
                Button {
                    showCardSize = true
                } label: { Image(systemName: "square.grid.2x2") }
                .accessibilityLabel("카드 크기 조정")
                .popover(isPresented: $showCardSize) {
                    CardSizePopoverView(columns: $prefs.cardColumnsHome)
                        .presentationCompactAdaptation(.popover)
                }
            }
        }
        .sheet(isPresented: $showUrlImport) {
            PlaylistUrlImportSheet()
        }
        .sheet(isPresented: $showTagPicker) {
            PlaylistTagSheet()
        }
        .sheet(isPresented: $showOrderEdit) {
            PlaylistOrderSheet(playlists: playlists)
        }
        .alert("새 재생목록 만들기", isPresented: $showCreate) {
            TextField("재생목록 이름", text: $newName)
            Button("만들기") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                PlaylistWorkState.shared.enqueue(label: "'\(name)' 생성 중…") {
                    _ = try await ShyniApi.shared.createPlaylist(name: name)
                    return "'\(name)' 재생목록을 만들었습니다"
                }
            }
            Button("취소", role: .cancel) {}
        }
        .alert("이름수정", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("재생목록 이름", text: $newName)
            Button("저장") {
                guard let pl = renameTarget, let pid = pl.id else { return }
                let n = newName.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                PlaylistWorkState.shared.enqueue(label: "이름 변경 중…") {
                    try await ShyniApi.shared.renamePlaylist(id: pid, name: n)
                    return "이름을 변경했습니다"
                }
            }
            Button("취소", role: .cancel) {}
        }
        .alert("목록삭제", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
            Button("삭제", role: .destructive) {
                guard let pl = deleteTarget, let pid = pl.id else { return }
                PlaylistWorkState.shared.enqueue(label: "삭제 중…") {
                    try await ShyniApi.shared.deletePlaylist(id: pid)
                    return "'\(pl.name)' 재생목록을 삭제했습니다"
                }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("'\(deleteTarget?.name ?? "")' 재생목록을 삭제할까요?\n삭제한 재생목록은 되돌릴 수 없습니다.")
        }
        .alert("기록 삭제", isPresented: $showClearConfirm) {
            Button("삭제", role: .destructive) {
                history.clearHistory()
                ToastCenter.shared.show("재생 기록을 삭제했습니다")
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("재생 기록을 모두 삭제할까요?\n삭제한 기록은 되돌릴 수 없습니다.")
        }
        .sheet(isPresented: Binding(get: { coverTarget != nil }, set: { if !$0 { coverTarget = nil } })) {
            if let pl = coverTarget {
                CoverPickSheet(playlist: pl)
            }
        }
        .task { await loadIfNeeded() }
        .onChange(of: prefs.dataRevision) { _, _ in
            Task { await loadIfNeeded() }
        }
    }

    private func loadIfNeeded() async {
        switch kind {
        case .playlists:
            loading = true
            playlists = ((try? await ShyniApi.shared.fetchPlaylists())?.user) ?? []
            loading = false
        case .systemPlaylists:
            loading = true
            playlists = ((try? await ShyniApi.shared.fetchPlaylists())?.system) ?? []
            loading = false
        default:
            break
        }
    }

    private func empty(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15.5))
            .foregroundStyle(ShyniTheme.text2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 80)
            .padding(.horizontal, 24)
    }
}

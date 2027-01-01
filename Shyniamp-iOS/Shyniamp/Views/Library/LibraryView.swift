import SwiftUI

struct LibraryView: View {
    @State private var prefs = PrefsStore.shared
    @State private var libraries: [Library] = []
    @State private var loading = false
    @State private var errorMsg: String? = nil
    @State private var showCardSize = false

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, min(8, prefs.cardColumnsAlbum)))
    }

    var body: some View {
        ScrollView {
            if !prefs.configured {
                Text("설정 탭에서 샤이니 서버를 먼저 등록해 주세요.")
                    .font(.system(size: 16))
                    .foregroundStyle(ShyniTheme.text2)
                    .padding(.vertical, 80)
            } else if loading && libraries.isEmpty {
                ProgressView("불러오는 중…").tint(ShyniTheme.accent).padding(.vertical, 80)
            } else if let err = errorMsg, libraries.isEmpty {
                VStack(spacing: 12) {
                    Text(err).font(.system(size: 15.5)).foregroundStyle(ShyniTheme.text2)
                    AccentCapsuleButton(title: "다시 시도") { Task { await load(force: true) } }
                }
                .padding(.vertical, 80)
            } else if libraries.isEmpty {
                Text("음악 라이브러리가 없습니다.")
                    .font(.system(size: 16))
                    .foregroundStyle(ShyniTheme.text2)
                    .padding(.vertical, 80)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("라이브러리 \(libraries.count)개")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(ShyniTheme.text2)
                        .padding(.horizontal, 16)

                    if prefs.libraryListForm == "grid" {
                        LazyVGrid(columns: gridColumns, spacing: 14) {
                            ForEach(libraries) { lib in
                                NavigationLink {
                                    LibraryBrowseView(library: lib)
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ShyniArtworkView(urlString: lib.coverUrl, title: lib.name, cornerRadius: ShyniTheme.coverCorner)
                                            .aspectRatio(1, contentMode: .fit)
                                        Text(lib.name)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(ShyniTheme.text)
                                            .lineLimit(1)
                                        Text(libSub(lib))
                                            .font(.system(size: 13))
                                            .foregroundStyle(ShyniTheme.text2)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(libraries) { lib in
                                NavigationLink {
                                    LibraryBrowseView(library: lib)
                                } label: {
                                    HStack(spacing: 14) {
                                        ShyniArtworkView(urlString: lib.coverUrl, title: lib.name, cornerRadius: 10)
                                            .frame(width: 58, height: 58)
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(lib.name)
                                                    .font(.system(size: 17.5, weight: .semibold))
                                                    .foregroundStyle(ShyniTheme.text)
                                                if lib.isRemote {
                                                    Text(lib.serverName ?? "원격 서버")
                                                        .font(.system(size: 11.5, weight: .bold))
                                                        .foregroundStyle(ShyniTheme.accent)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(ShyniTheme.accent.opacity(0.16), in: Capsule())
                                                }
                                            }
                                            Text(libSub(lib))
                                                .font(.system(size: 14))
                                                .foregroundStyle(ShyniTheme.text2)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 14.5, weight: .semibold))
                                            .foregroundStyle(ShyniTheme.text2)
                                    }
                                    .padding(12)
                                    .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 14))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.top, 8)
                .shyniScrollBottomPadding(extra: 20)
            }
        }
        .background(ShyniTheme.bg)
        .navigationTitle("라이브러리")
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
                    prefs.libraryListForm = prefs.libraryListForm == "grid" ? "list" : "grid"
                } label: {
                    Image(systemName: prefs.libraryListForm == "grid" ? "list.bullet" : "rectangle.grid.2x2")
                }
            }
        }
        .refreshable { await load(force: true) }
        .task {
            if libraries.isEmpty {
                await load(force: false)
            }
        }
    }

    private func libSub(_ lib: Library) -> String {
        if let total = lib.trackTotal {
            return "앨범 \(lib.albumCount)개 · \(total)곡"
        }
        if lib.albumCount > 0 {
            return "앨범 \(lib.albumCount)개"
        }
        return lib.isRemote ? "연합 서버: \(lib.serverName ?? "원격")" : "음악 라이브러리"
    }

    private func load(force: Bool) async {
        guard prefs.configured else { return }
        loading = libraries.isEmpty
        errorMsg = nil
        defer { loading = false }
        do {
            var libs = try await ShyniApi.shared.fetchLibraries(force: force)
            libraries = libs
            for i in libs.indices {
                if Task.isCancelled { return }
                let dec = await ShyniApi.shared.decorateLibrary(libs[i])
                libs[i].coverUrl = dec.coverUrl
                libs[i].albumCount = dec.albumCount
                libs[i].trackTotal = dec.trackTotal
            }
            libraries = libs
        } catch is CancellationError {
            return
        } catch {
            errorMsg = AppErrors.friendly(error)
        }
    }
}

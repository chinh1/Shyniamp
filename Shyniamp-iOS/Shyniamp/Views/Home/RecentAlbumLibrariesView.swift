import SwiftUI

struct RecentAlbumLibrariesView: View {
    struct Row: Identifiable {
        let library: Library
        var visible: Bool
        var id: String { library.federatedId }
    }

    @State private var rows: [Row] = []
    @State private var loading = true

    var body: some View {
        List {
            Section {
                Text("≡ 손잡이를 끌어 순서를 바꾸고, 체크를 해제하면 최근 추가된 앨범에서 제외합니다.")
                    .font(.system(size: 14.5))
                    .foregroundStyle(ShyniTheme.text2)
                    .listRowBackground(Color.clear)
            }

            if loading {
                HStack {
                    Spacer()
                    ProgressView().tint(ShyniTheme.accent)
                    Spacer()
                }
            } else if rows.isEmpty {
                Text("음악 라이브러리가 없습니다.")
                    .foregroundStyle(ShyniTheme.text2)
            } else {
                Section {
                    ForEach($rows) { $row in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.library.name)
                                    .font(.system(size: 16.5, weight: .medium))
                                    .foregroundStyle(ShyniTheme.text.opacity(row.visible ? 1 : 0.4))
                                if let srv = row.library.serverName, row.library.isRemote {
                                    Text(srv)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(ShyniTheme.text2)
                                }
                            }
                            Spacer()
                            Toggle("", isOn: $row.visible)
                                .labelsHidden()
                                .tint(ShyniTheme.accent)
                                .onChange(of: row.visible) { _, _ in persist() }
                        }
                    }
                    .onMove { from, to in
                        rows.move(fromOffsets: from, toOffset: to)
                        persist()
                    }
                }
            }
            Section {
                ShyniBottomSpacer(extra: 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("라이브러리 선택")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let libs = (try? await ShyniApi.shared.fetchLibraries()) ?? []
            let saved = PrefsStore.shared.recentAlbumLibraryOrder()
            let savedMap = Dictionary(uniqueKeysWithValues: saved.map { ($0.id, $0.visible) })
            let orderedIds = saved.map(\.id)
            var result: [Row] = []
            for id in orderedIds {
                if let lib = libs.first(where: { $0.federatedId == id }) {
                    result.append(Row(library: lib, visible: savedMap[id] ?? true))
                }
            }
            for lib in libs where !result.contains(where: { $0.id == lib.federatedId }) {
                result.append(Row(library: lib, visible: true))
            }
            rows = result
            loading = false
        }
    }

    private func persist() {
        PrefsStore.shared.setRecentAlbumLibraryOrder(rows.map { ($0.id, $0.visible) })
    }
}

import SwiftUI

struct PlaylistPickerSheet: View {
    let tracks: [Track]
    @Environment(\.dismiss) private var dismiss

    @State private var playlists: [Playlist] = []
    @State private var loading = true
    @State private var showCreate = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                Button {
                    newName = ""
                    showCreate = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.square.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(ShyniTheme.accent)
                            .frame(width: 44, height: 44)
                        Text("＋ 새 재생목록 만들기")
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(ShyniTheme.accent)
                    }
                }

                if loading {
                    HStack {
                        Spacer()
                        ProgressView().tint(ShyniTheme.accent)
                        Spacer()
                    }
                } else {
                    ForEach(playlists) { pl in
                        Button {
                            guard let pid = pl.id else { return }
                            let items = tracks
                            dismiss()
                            PlaylistWorkState.shared.enqueue(label: "'\(pl.name)'에 추가 중…") {
                                var added = 0
                                var dup = 0
                                for t in items {
                                    let res = try await ShyniApi.shared.addTrackToPlaylist(playlistId: pid, track: t)
                                    if res == .added { added += 1 } else { dup += 1 }
                                }
                                if dup > 0 {
                                    return "'\(pl.name)'에 \(added)곡 추가 (\(dup)곡 중복)"
                                }
                                return "'\(pl.name)'에 \(added)곡 추가했습니다"
                            }
                        } label: {
                            HStack(spacing: 12) {
                                ShyniArtworkView(urlString: pl.coverUrl, title: pl.name, cornerRadius: 8)
                                    .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pl.name)
                                        .font(.system(size: 16.5, weight: .medium))
                                        .foregroundStyle(ShyniTheme.text)
                                    Text("\(pl.trackCount ?? 0)곡")
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(ShyniTheme.text2)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .background(ShyniTheme.bg)
            .navigationTitle("재생목록에 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .alert("새 재생목록 만들기", isPresented: $showCreate) {
                TextField("재생목록 이름", text: $newName)
                Button("만들기") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    let items = tracks
                    dismiss()
                    PlaylistWorkState.shared.enqueue(label: "'\(name)' 생성 중…") {
                        let pl = try await ShyniApi.shared.createPlaylist(name: name)
                        if let pid = pl.id {
                            for t in items {
                                _ = try? await ShyniApi.shared.addTrackToPlaylist(playlistId: pid, track: t)
                            }
                        }
                        return "'\(name)' 재생목록을 만들었습니다"
                    }
                }
                Button("취소", role: .cancel) {}
            }
            .task {
                if let res = try? await ShyniApi.shared.fetchPlaylists() {
                    playlists = res.user
                }
                loading = false
            }
        }
    }
}

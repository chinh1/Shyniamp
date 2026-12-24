import SwiftUI

struct CoverPickSheet: View {
    let playlist: Playlist
    @Environment(\.dismiss) private var dismiss

    @State private var tracks: [Track] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView().tint(ShyniTheme.accent)
                } else if tracks.isEmpty {
                    Text("표지로 고를 곡이 없습니다.")
                        .font(.system(size: 14))
                        .foregroundStyle(ShyniTheme.text2)
                } else {
                    List(tracks) { track in
                        Button {
                            Task {
                                do {
                                    if let pkey = playlist.presetKey {
                                        try await ShyniApi.shared.setSystemPlaylistCover(presetKey: pkey, itemId: track.itemId)
                                    } else if let pid = playlist.id {
                                        try await ShyniApi.shared.setPlaylistCover(playlistId: pid, itemId: track.itemId)
                                    }
                                    PrefsStore.shared.bumpDataRevision()
                                    ToastCenter.shared.show("표지를 변경했습니다")
                                    dismiss()
                                } catch {
                                    ToastCenter.shared.show(AppErrors.friendly(error), isError: true)
                                }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                ShyniArtworkView(urlString: track.artworkUrl, title: track.title, cornerRadius: 8)
                                    .frame(width: 48, height: 48)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundStyle(ShyniTheme.text)
                                        .lineLimit(1)
                                    Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(ShyniTheme.text2)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(ShyniTheme.bg)
            .navigationTitle("표지 수정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("닫기") { dismiss() }
                }
            }
            .task {
                do {
                    if let pkey = playlist.presetKey {
                        tracks = try await ShyniApi.shared.fetchSystemPlaylistTracks(presetKey: pkey)
                    } else if let pid = playlist.id {
                        tracks = try await ShyniApi.shared.fetchPlaylistDetail(id: pid).tracks
                    }
                } catch {}
                loading = false
            }
        }
    }
}

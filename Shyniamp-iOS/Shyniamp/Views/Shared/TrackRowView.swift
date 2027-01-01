import SwiftUI

struct TrackRowView: View {
    let track: Track
    var trackNumber: Int? = nil
    var showArtwork: Bool = true
    var isCurrent: Bool = false
    var isPlaying: Bool = false
    var isSelected: Bool = false
    var selectionMode: Bool = false
    var isRadio: Bool = false
    var subtitleOverride: String? = nil
    var hideSubtitle: Bool = false
    var isAlbumRow: Bool = false
    var onTap: () -> Void
    var onAddToPlaylist: (() -> Void)? = nil
    var onRemove: (() -> Void)? = nil
    var removeTitle: String = "제거"

    @State private var showLyrics = false

    var body: some View {
        let isDownloaded = DownloadManager.shared.downloadedRef(
            originKey: track.originKey, lib: track.lib, itemId: track.itemId
        ) != nil

        HStack(spacing: isAlbumRow ? 10 : 12) {
            // Artwork or track number + animated MiniEqBars when active
            ZStack {
                if showArtwork {
                    ShyniArtworkView(urlString: track.artworkUrl, title: track.title, cornerRadius: 8)
                        .frame(width: 50, height: 50)
                } else if isCurrent && isAlbumRow {
                    MiniEqBarsView(isPlaying: isPlaying)
                        .frame(width: 32, height: 18)
                } else {
                    Text(trackNumber.map(String.init) ?? "•")
                        .font(.system(size: isAlbumRow ? 16.5 : 15.5, weight: isAlbumRow ? .medium : .medium, design: .rounded))
                        .foregroundStyle(isCurrent ? ShyniTheme.accent : ShyniTheme.text2)
                        .frame(width: isAlbumRow ? 32 : 32)
                }
                if isCurrent && showArtwork {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(0.55))
                        .frame(width: 50, height: 50)
                    MiniEqBarsView(isPlaying: isPlaying)
                }
                if isDownloaded && showArtwork {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 13.5))
                        .foregroundStyle(ShyniTheme.accent)
                        .background(Circle().fill(Color.black.opacity(0.75)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(2)
                        .frame(width: 50, height: 50)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.system(size: isAlbumRow ? 18 : 16, weight: isCurrent ? .bold : (isAlbumRow ? .medium : .medium)))
                        .foregroundStyle(isCurrent ? ShyniTheme.accent : ShyniTheme.text)
                        .lineLimit(1)

                    if isRadio {
                        Text("라디오")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(ShyniTheme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(ShyniTheme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                    }
                    if isDownloaded && isAlbumRow {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(ShyniTheme.text2.opacity(0.75))
                    }
                }

                if !hideSubtitle {
                    let sub = subtitleOverride ?? [track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !sub.isEmpty {
                        Text(sub)
                            .font(.system(size: isAlbumRow ? 14.5 : 13.5))
                            .foregroundStyle(ShyniTheme.text2)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 6)

            if selectionMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(isSelected ? ShyniTheme.accent : ShyniTheme.text2)
            } else {
                Text(formatDurationMs(track.durationMs))
                    .font(.system(size: isAlbumRow ? 15 : 13.5, design: .monospaced))
                    .foregroundStyle(ShyniTheme.text2)

                Menu {
                    Button {
                        PlaybackManager.shared.play(tracks: [track], startIndex: 0)
                    } label: {
                        Label("바로 재생", systemImage: "play.fill")
                    }
                    Button {
                        PlaybackManager.shared.appendToQueue([track], playNext: true)
                    } label: {
                        Label("다음 곡으로 재생", systemImage: "text.insert")
                    }
                    Button {
                        PlaybackManager.shared.appendToQueue([track], playNext: false)
                    } label: {
                        Label("대기열 추가", systemImage: "text.append")
                    }
                    if let onAddToPlaylist {
                        Button(action: onAddToPlaylist) {
                            Label("재생목록에 추가", systemImage: "plus.square.on.square")
                        }
                    }
                    Button {
                        showLyrics = true
                    } label: {
                        Label("가사 보기", systemImage: "quote.bubble")
                    }
                    Button {
                        let liked = HistoryStore.shared.toggleLike(track: track)
                        ToastCenter.shared.show(liked ? "좋아요에 추가했습니다" : "좋아요에서 제거했습니다")
                    } label: {
                        let isLiked = HistoryStore.shared.isLiked(originKey: track.originKey, lib: track.lib, itemId: track.itemId)
                        Label(isLiked ? "좋아요 취소" : "좋아요", systemImage: isLiked ? "heart.slash" : "heart")
                    }
                    Button {
                        DownloadManager.shared.enqueueTrack(track)
                    } label: {
                        Label("다운로드", systemImage: "arrow.down.circle")
                    }
                    if let onRemove {
                        Divider()
                        Button(role: .destructive, action: onRemove) {
                            Label(removeTitle, systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: isAlbumRow ? 18 : 16.5, weight: .semibold))
                        .foregroundStyle(ShyniTheme.text2)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("\(track.title) 옵션")
            }
        }
        .padding(.vertical, isAlbumRow ? 11.5 : 6)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .sheet(isPresented: $showLyrics) {
            LyricsPopupView(track: track)
        }
    }
}

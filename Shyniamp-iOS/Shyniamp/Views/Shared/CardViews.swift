import SwiftUI

struct AlbumCardView: View {
    let album: Album
    var showSubtitle: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ShyniArtworkView(urlString: album.thumbUrl, title: album.title, cornerRadius: ShyniTheme.coverCorner)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)

            Text(album.title)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(ShyniTheme.text)
                .lineLimit(1)

            if showSubtitle {
                let sub = [album.artistTitle, album.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                Text(sub.isEmpty ? " " : sub)
                    .font(.system(size: 13))
                    .foregroundStyle(ShyniTheme.text2)
                    .lineLimit(1)
            }
        }
    }
}

struct ArtistCardView: View {
    let artist: Artist

    var body: some View {
        VStack(spacing: 7) {
            ShyniArtworkView(urlString: artist.thumbUrl, title: artist.title, isCircular: true)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.16), radius: 5, y: 3)

            Text(artist.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ShyniTheme.text)
                .lineLimit(1)
        }
    }
}

struct PlaylistCardView: View {
    let playlist: Playlist

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ShyniArtworkView(urlString: playlist.coverUrl, title: playlist.name, cornerRadius: ShyniTheme.coverCorner)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)

            Text(playlist.name)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(ShyniTheme.text)
                .lineLimit(1)

            if let count = playlist.trackCount {
                Text("\(count)곡")
                    .font(.system(size: 13))
                    .foregroundStyle(ShyniTheme.text2)
                    .lineLimit(1)
            }
        }
    }
}

struct RecentEntryCardView: View {
    let entry: HistoryStore.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ShyniArtworkView(urlString: entry.art, title: entry.title, cornerRadius: ShyniTheme.coverCorner)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)

            Text(entry.title)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(ShyniTheme.text)
                .lineLimit(1)

            Text(entry.isPlaylist ? "재생목록" : (entry.artist.isEmpty ? "앨범" : entry.artist))
                .font(.system(size: 13))
                .foregroundStyle(ShyniTheme.text2)
                .lineLimit(1)
        }
    }
}

struct CardSizePopoverView: View {
    @Binding var columns: Int

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("카드 열 수")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(ShyniTheme.text)
                Spacer()
                Text("\(columns)열")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(ShyniTheme.accent)
            }
            Slider(
                value: Binding(
                    get: { Double(columns) },
                    set: { columns = Int($0.rounded()) }
                ),
                in: 1...8,
                step: 1
            )
            .tint(ShyniTheme.accent)
        }
        .padding(16)
        .frame(width: 240)
        .background(ShyniTheme.popup)
    }
}

struct SectionHeaderView: View {
    let title: String
    var onSeeAll: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(ShyniTheme.text)
            Spacer()
            if let onSeeAll {
                Button(action: onSeeAll) {
                    HStack(spacing: 2) {
                        Text("모두 보기")
                            .font(.system(size: 14.5, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(ShyniTheme.text2)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct AccentCapsuleButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 14.5, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .bold))
            }
            .foregroundStyle(ShyniTheme.onAccent)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(ShyniTheme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct GhostCapsuleButton: View {
    let title: String
    var icon: String? = nil
    var tint: Color = ShyniTheme.text
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 14.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(ShyniTheme.card, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

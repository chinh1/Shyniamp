import SwiftUI

struct DownloadsView: View {
    @State private var dm = DownloadManager.shared
    @State private var deleteTarget: DownloadCollection? = nil

    private var visible: [DownloadCollection] { dm.visibleCollections() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(visible.count)개 · \(formatBytes(dm.totalBytes))")
                            .font(.system(size: 13))
                            .foregroundStyle(ShyniTheme.text2)
                    }
                    Spacer()
                    if !visible.isEmpty {
                        AccentCapsuleButton(title: "전체 재생", icon: "play.fill") {
                            playAllOffline()
                        }
                    }
                }
                .padding(.horizontal, 16)

                if visible.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 46))
                            .foregroundStyle(ShyniTheme.text2)
                        Text("다운로드한 곡이 없습니다.\n앨범·재생목록·가수·곡을 길게 눌러 다운로드하세요.")
                            .font(.system(size: 14))
                            .foregroundStyle(ShyniTheme.text2)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 80)
                    .padding(.horizontal, 24)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(visible) { col in
                            NavigationLink {
                                if col.kind == .artist {
                                    DownloadArtistView(collection: col)
                                } else {
                                    DownloadDetailView(collection: col)
                                }
                            } label: {
                                collectionRow(col)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { playCollection(col) } label: { Label("바로 재생", systemImage: "play.fill") }
                                if col.kind != .track {
                                    Button { dm.syncCollection(col) } label: { Label("동기화", systemImage: "arrow.triangle.2.circlepath") }
                                }
                                if !col.isComplete {
                                    Button { dm.resumeCollection(id: col.id) } label: { Label("이어받기", systemImage: "arrow.down.circle") }
                                }
                                Button(role: .destructive) {
                                    deleteTarget = col
                                } label: { Label("삭제", systemImage: "trash") }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 12)
        }
        .background(ShyniTheme.bg)
        .navigationTitle("다운로드")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        dm.retryAllFailed()
                    } label: { Label("실패한 다운로드 모두 다시 시도", systemImage: "arrow.clockwise") }
                    Button {
                        let items = allOfflineQueueItems()
                        if !items.isEmpty {
                            PlaybackManager.shared.appendToQueue(items.map { $0.toTrack() })
                        }
                    } label: { Label("전체 대기열 추가", systemImage: "text.append") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert("삭제", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } })) {
            Button("삭제", role: .destructive) {
                if let col = deleteTarget {
                    dm.delete(id: col.id)
                    ToastCenter.shared.show("삭제했습니다")
                }
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("'\(deleteTarget?.title ?? "")' 다운로드를 삭제할까요?")
        }
    }

    private func collectionRow(_ col: DownloadCollection) -> some View {
        let active = dm.activeCollectionId == col.id
        let queued = dm.queuedIds.contains(col.id)
        let coverPath = dm.coverURL(for: col)?.path

        return HStack(spacing: 12) {
            ShyniArtworkView(urlString: col.artworkUrl, localPath: coverPath, title: col.title, cornerRadius: 9)
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(col.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ShyniTheme.text)
                        .lineLimit(1)
                    Text(col.kind.label)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(ShyniTheme.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(ShyniTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                }
                let status: String = {
                    if active { return "다운로드 중 · \(col.doneCount)/\(col.tracks.count)" }
                    if queued { return "다운로드 대기 중" }
                    if !col.isComplete { return "이어받기 필요 · \(col.doneCount)/\(col.tracks.count)" }
                    return "\(col.tracks.count)곡 · \(formatBytes(col.totalBytes))"
                }()
                Text(status)
                    .font(.system(size: 12.5))
                    .foregroundStyle(ShyniTheme.text2)
                if active || (!col.isComplete && col.tracks.count > 0) {
                    ProgressView(value: Double(col.doneCount), total: Double(max(1, col.tracks.count)))
                        .tint(ShyniTheme.accent)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(ShyniTheme.text2)
        }
        .padding(12)
        .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func allOfflineQueueItems() -> [QueueItem] {
        visible.flatMap { col in
            col.tracks.filter(\.done).compactMap { t -> QueueItem? in
                guard let aUrl = dm.audioURL(for: t, in: col) else { return nil }
                return QueueItem.from(
                    track: t.toTrack(),
                    downloadFile: aUrl.path,
                    downloadLyrics: dm.lyricsURL(for: t, in: col)?.path,
                    downloadCollection: col.id,
                    artworkFile: dm.trackArtURL(for: t, in: col)?.path
                )
            }
        }
    }

    private func playAllOffline() {
        let items = allOfflineQueueItems()
        if !items.isEmpty {
            PlaybackManager.shared.playQueueItems(items, startIndex: 0)
        }
    }

    private func playCollection(_ col: DownloadCollection) {
        let items = col.tracks.filter(\.done).compactMap { t -> QueueItem? in
            guard let aUrl = dm.audioURL(for: t, in: col) else { return nil }
            return QueueItem.from(
                track: t.toTrack(),
                downloadFile: aUrl.path,
                downloadLyrics: dm.lyricsURL(for: t, in: col)?.path,
                downloadCollection: col.id,
                artworkFile: dm.trackArtURL(for: t, in: col)?.path
            )
        }
        if !items.isEmpty {
            PlaybackManager.shared.playQueueItems(items, startIndex: 0)
        }
    }
}

struct DownloadArtistView: View {
    let collection: DownloadCollection
    @State private var dm = DownloadManager.shared

    var body: some View {
        let groups = dm.artistAlbumGroups(for: collection)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ShyniArtworkView(urlString: collection.artworkUrl, localPath: dm.coverURL(for: collection)?.path, title: collection.title, isCircular: true)
                        .frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(collection.title).font(.system(size: 20, weight: .bold))
                        Text("\(collection.doneCount)/\(collection.tracks.count)곡 · \(formatBytes(collection.totalBytes))")
                            .font(.system(size: 13)).foregroundStyle(ShyniTheme.text2)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)

                if let bio = collection.artistDetail?.summary, !bio.isEmpty {
                    Text(bio).font(.system(size: 13)).foregroundStyle(ShyniTheme.text2).padding(.horizontal, 16)
                }

                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.title + (group.year.map { " (\($0))" } ?? ""))
                            .font(.system(size: 16, weight: .bold))
                            .padding(.horizontal, 16)
                        ForEach(group.trackIndices, id: \.self) { idx in
                            let t = collection.tracks[idx]
                            TrackRowView(
                                track: t.toTrack(),
                                showArtwork: false,
                                trackNumber: t.trackNumber,
                                onTap: {
                                    guard t.done, let aUrl = dm.audioURL(for: t, in: collection) else {
                                        ToastCenter.shared.show("아직 받지 못한 곡입니다.")
                                        return
                                    }
                                    let qi = QueueItem.from(
                                        track: t.toTrack(),
                                        downloadFile: aUrl.path,
                                        downloadLyrics: dm.lyricsURL(for: t, in: collection)?.path,
                                        downloadCollection: collection.id,
                                        artworkFile: dm.trackArtURL(for: t, in: collection)?.path
                                    )
                                    PlaybackManager.shared.playQueueItems([qi], startIndex: 0)
                                }
                            )
                        }
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(collection.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DownloadDetailView: View {
    let collection: DownloadCollection
    @State private var dm = DownloadManager.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ShyniArtworkView(urlString: collection.artworkUrl, localPath: dm.coverURL(for: collection)?.path, title: collection.title, cornerRadius: 12)
                        .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(collection.title).font(.system(size: 19, weight: .bold)).lineLimit(2)
                        Text(collection.isComplete ? "다운로드 완료" : "다운로드 중 · \(collection.doneCount)/\(collection.tracks.count)")
                            .font(.system(size: 13)).foregroundStyle(ShyniTheme.text2)
                        AccentCapsuleButton(title: "바로 재생", icon: "play.fill") {
                            play(from: 0)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)

                LazyVStack(spacing: 0) {
                    ForEach(Array(collection.tracks.enumerated()), id: \.element.id) { idx, t in
                        TrackRowView(
                            track: t.toTrack(),
                            trackNumber: t.trackNumber ?? idx + 1,
                            showArtwork: collection.kind == .playlist,
                            onTap: {
                                if t.done {
                                    play(from: idx)
                                } else {
                                    ToastCenter.shared.show("아직 받지 못한 곡입니다.")
                                }
                            }
                        )
                        .opacity(t.done ? 1.0 : 0.45)
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(collection.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func play(from idx: Int) {
        let doneTracks = collection.tracks.filter(\.done)
        let items = doneTracks.compactMap { t -> QueueItem? in
            guard let aUrl = dm.audioURL(for: t, in: collection) else { return nil }
            return QueueItem.from(
                track: t.toTrack(),
                downloadFile: aUrl.path,
                downloadLyrics: dm.lyricsURL(for: t, in: collection)?.path,
                downloadCollection: collection.id,
                artworkFile: dm.trackArtURL(for: t, in: collection)?.path
            )
        }
        guard !items.isEmpty else { return }
        let safeIdx = min(max(0, idx), items.count - 1)
        PlaybackManager.shared.playQueueItems(items, startIndex: safeIdx)
    }
}

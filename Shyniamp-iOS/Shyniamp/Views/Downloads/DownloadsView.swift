import SwiftUI

struct DownloadsView: View {
    @State private var dm = DownloadManager.shared
    @State private var deleteTarget: DownloadCollection? = nil
    @State private var showDeleteAllConfirm = false

    private var visible: [DownloadCollection] { dm.visibleCollections() }
    private var hasActiveOrQueued: Bool { dm.activeCollectionId != nil || !dm.queuedIds.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(visible.count)개 · \(formatBytes(dm.totalBytes))")
                            .font(.system(size: 14.5))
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
                            .font(.system(size: 15.5))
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
                                if dm.activeCollectionId == col.id || dm.queuedIds.contains(col.id) {
                                    Button { dm.pauseCollection(id: col.id) } label: { Label("멈춤", systemImage: "pause.circle") }
                                } else if !col.isComplete {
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
            .padding(.top, 12)
            .shyniScrollBottomPadding(extra: 20)
        }
        .background(ShyniTheme.bg)
        .navigationTitle("다운로드")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if hasActiveOrQueued {
                        Button {
                            dm.pauseAll()
                            ToastCenter.shared.show("진행 중인 다운로드를 멈췄습니다")
                        } label: { Label("진행 중인 다운로드 모두 멈추기", systemImage: "pause.circle") }
                    }
                    Button {
                        dm.retryAllFailed()
                    } label: { Label("실패한 다운로드 모두 다시 시도", systemImage: "arrow.clockwise") }
                    Button {
                        let items = allOfflineQueueItems()
                        if !items.isEmpty {
                            PlaybackManager.shared.appendToQueue(items.map { $0.toTrack() })
                        }
                    } label: { Label("전체 대기열 추가", systemImage: "text.append") }
                    if !visible.isEmpty {
                        Divider()
                        Button(role: .destructive) {
                            showDeleteAllConfirm = true
                        } label: { Label("다운로드 전체 삭제", systemImage: "trash") }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("다운로드 옵션")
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
        .alert("다운로드 전체 삭제", isPresented: $showDeleteAllConfirm) {
            Button("전체 삭제", role: .destructive) {
                dm.deleteAll()
                ToastCenter.shared.show("다운로드를 모두 삭제했습니다")
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("다운로드한 \(visible.count)개 항목(\(formatBytes(dm.totalBytes)))을 모두 멈추고 삭제할까요?\n삭제한 파일은 되돌릴 수 없습니다.")
        }
    }

    private func collectionRow(_ col: DownloadCollection) -> some View {
        let active = dm.activeCollectionId == col.id
        let queued = dm.queuedIds.contains(col.id)
        let coverPath = dm.coverURL(for: col)?.path

        return HStack(spacing: 10) {
            ShyniArtworkView(urlString: col.artworkUrl, localPath: coverPath, title: col.title, cornerRadius: 9)
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(col.title)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(ShyniTheme.text)
                        .lineLimit(1)
                    Text(col.kind.label)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ShyniTheme.accent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(ShyniTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                }
                let status: String = {
                    if active { return "다운로드 중 · \(col.doneCount)/\(col.tracks.count)" }
                    if queued { return "다운로드 대기 중" }
                    if !col.isComplete { return "일시정지 · \(col.doneCount)/\(col.tracks.count)" }
                    return "\(col.tracks.count)곡 · \(formatBytes(col.totalBytes))"
                }()
                Text(status)
                    .font(.system(size: 14))
                    .foregroundStyle(ShyniTheme.text2)
                if active || (!col.isComplete && col.tracks.count > 0) {
                    ProgressView(value: Double(col.doneCount), total: Double(max(1, col.tracks.count)))
                        .tint(ShyniTheme.accent)
                }
            }
            Spacer(minLength: 4)

            if active || queued {
                Button {
                    dm.pauseCollection(id: col.id)
                    ToastCenter.shared.show("다운로드를 멈췄습니다")
                } label: {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(ShyniTheme.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("'\(col.title)' 다운로드 멈춤")
            } else if !col.isComplete {
                Button {
                    dm.resumeCollection(id: col.id)
                    ToastCenter.shared.show("이어받기를 시작합니다")
                } label: {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(ShyniTheme.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("'\(col.title)' 이어받기")
            }

            Button(role: .destructive) {
                deleteTarget = col
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(ShyniTheme.error)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("'\(col.title)' 삭제")
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 8)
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
    @State private var showDeleteConfirm = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let groups = dm.artistAlbumGroups(for: collection)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ShyniArtworkView(urlString: collection.artworkUrl, localPath: dm.coverURL(for: collection)?.path, title: collection.title, isCircular: true)
                        .frame(width: 72, height: 72)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(collection.title).font(.system(size: 22, weight: .bold))
                        Text("\(collection.doneCount)/\(collection.tracks.count)곡 · \(formatBytes(collection.totalBytes))")
                            .font(.system(size: 14.5)).foregroundStyle(ShyniTheme.text2)
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)

                if let bio = collection.artistDetail?.summary, !bio.isEmpty {
                    Text(bio).font(.system(size: 14.5)).foregroundStyle(ShyniTheme.text2).padding(.horizontal, 16)
                }

                ForEach(groups) { group in
                    albumGroupSection(group)
                }
            }
            .padding(.top, 12)
            .shyniScrollBottomPadding(extra: 20)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(collection.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if dm.activeCollectionId == collection.id || dm.queuedIds.contains(collection.id) {
                        Button {
                            dm.pauseCollection(id: collection.id)
                            ToastCenter.shared.show("다운로드를 멈췄습니다")
                        } label: { Label("다운로드 멈춤", systemImage: "pause.circle") }
                    } else if !collection.isComplete {
                        Button {
                            dm.resumeCollection(id: collection.id)
                            ToastCenter.shared.show("이어받기를 시작합니다")
                        } label: { Label("이어받기", systemImage: "arrow.down.circle") }
                    }
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: { Label("다운로드 삭제", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("옵션")
            }
        }
        .alert("삭제", isPresented: $showDeleteConfirm) {
            Button("삭제", role: .destructive) {
                dm.delete(id: collection.id)
                ToastCenter.shared.show("삭제했습니다")
                dismiss()
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("'\(collection.title)' 다운로드를 삭제할까요?")
        }
    }

    @ViewBuilder
    private func albumGroupSection(_ group: DownloadAlbumGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.title + (group.year.map { " (\($0))" } ?? ""))
                .font(.system(size: 17.5, weight: .bold))
                .padding(.horizontal, 16)
            ForEach(group.trackIndices, id: \.self) { idx in
                artistTrackRow(collection.tracks[idx])
            }
        }
    }

    private func artistTrackRow(_ t: DTrack) -> some View {
        TrackRowView(
            track: t.toTrack(),
            trackNumber: t.trackNumber,
            showArtwork: false,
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

struct DownloadDetailView: View {
    let collection: DownloadCollection
    @State private var dm = DownloadManager.shared
    @State private var showDeleteConfirm = false
    @Environment(\.dismiss) private var dismiss

    private var liveCollection: DownloadCollection {
        dm.collections.first(where: { $0.id == collection.id }) ?? collection
    }

    var body: some View {
        let col = liveCollection
        let isActive = dm.activeCollectionId == col.id || dm.queuedIds.contains(col.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ShyniArtworkView(urlString: col.artworkUrl, localPath: dm.coverURL(for: col)?.path, title: col.title, cornerRadius: 12)
                        .frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(col.title).font(.system(size: 19, weight: .bold)).lineLimit(2)
                        let statusText: String = {
                            if col.isComplete { return "다운로드 완료 · \(col.tracks.count)곡" }
                            if isActive { return "다운로드 중 · \(col.doneCount)/\(col.tracks.count)" }
                            return "일시정지 · \(col.doneCount)/\(col.tracks.count)"
                        }()
                        Text(statusText)
                            .font(.system(size: 14.5)).foregroundStyle(ShyniTheme.text2)
                        HStack(spacing: 8) {
                            AccentCapsuleButton(title: "바로 재생", icon: "play.fill") {
                                play(from: 0)
                            }
                            if isActive {
                                Button {
                                    dm.pauseCollection(id: col.id)
                                    ToastCenter.shared.show("다운로드를 멈췄습니다")
                                } label: {
                                    Image(systemName: "pause.fill")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(ShyniTheme.text)
                                        .frame(width: 40, height: 40)
                                        .background(ShyniTheme.card, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("다운로드 멈춤")
                            } else if !col.isComplete {
                                Button {
                                    dm.resumeCollection(id: col.id)
                                    ToastCenter.shared.show("이어받기를 시작합니다")
                                } label: {
                                    Image(systemName: "arrow.down")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(ShyniTheme.text)
                                        .frame(width: 40, height: 40)
                                        .background(ShyniTheme.card, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("이어받기")
                            }
                            Button(role: .destructive) {
                                showDeleteConfirm = true
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(ShyniTheme.error)
                                    .frame(width: 40, height: 40)
                                    .background(ShyniTheme.card, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("다운로드 삭제")
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 16)

                LazyVStack(spacing: 0) {
                    ForEach(Array(col.tracks.enumerated()), id: \.element.id) { idx, t in
                        TrackRowView(
                            track: t.toTrack(),
                            trackNumber: t.trackNumber ?? idx + 1,
                            showArtwork: col.kind == .playlist,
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
            .padding(.top, 12)
            .shyniScrollBottomPadding(extra: 20)
        }
        .background(ShyniTheme.bg)
        .navigationTitle(col.title)
        .navigationBarTitleDisplayMode(.inline)
        .alert("삭제", isPresented: $showDeleteConfirm) {
            Button("삭제", role: .destructive) {
                dm.delete(id: col.id)
                ToastCenter.shared.show("삭제했습니다")
                dismiss()
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("'\(col.title)' 다운로드를 삭제할까요?")
        }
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

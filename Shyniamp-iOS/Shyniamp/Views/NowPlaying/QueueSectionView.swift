import SwiftUI

struct QueueSectionView: View {
    let colors: NpColors
    @State private var playback = PlaybackManager.shared
    @State private var prefs = PrefsStore.shared
    @State private var selectedTab: QueueTab = .next
    @State private var pickerTracks: [Track]? = nil

    private var availableTabs: [QueueTab] {
        prefs.radioAutoExtend ? [.prev, .next, .radio] : [.prev, .next]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Segmented tabs matching QueueTabs.java
            HStack(spacing: 8) {
                ForEach(availableTabs) { tab in
                    Button {
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedTab = tab
                        }
                        if tab == .radio && playback.radioItems.isEmpty && !playback.radioLoading && playback.currentIndex == playback.queue.count - 1 {
                            playback.triggerRadioFetch(manual: true)
                        }
                    } label: {
                        Text(tab.title)
                            .font(.system(size: 15, weight: selectedTab == tab ? .bold : .medium))
                            .foregroundStyle(selectedTab == tab ? ShyniTheme.accent : colors.btnOffText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                Capsule().fill(selectedTab == tab ? colors.pillBg : .clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(.horizontal, 18)

            // Queue rows
            switch selectedTab {
            case .prev:
                if playback.prevItems.isEmpty {
                    emptyLabel("이전 트랙이 없습니다")
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(playback.prevItems.reversed(), id: \.item.uid) { entry in
                            queueRow(entry.item, mediaIndex: entry.offset, isPast: true)
                        }
                    }
                }
            case .next:
                if playback.nextItems.isEmpty {
                    emptyLabel("대기열이 비어 있습니다")
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(playback.nextItems, id: \.item.uid) { entry in
                            queueRow(entry.item, mediaIndex: entry.offset, isPast: false)
                        }
                    }
                }
            case .radio:
                if playback.radioItems.isEmpty {
                    VStack(spacing: 12) {
                        if playback.radioLoading {
                            ProgressView()
                                .tint(.white)
                            Text("비슷한 곡을 찾는 중…")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(colors.header)
                        } else {
                            Text(playback.radioError ?? "비슷한 곡이 아직 없습니다")
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(playback.radioError != nil ? colors.error : colors.header)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                            Button {
                                playback.triggerRadioFetch(manual: true)
                            } label: {
                                Label(playback.radioError != nil ? "다시 시도" : "비슷한 곡 추천받기", systemImage: "dot.radiowaves.left.and.right")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(ShyniTheme.onAccent)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(ShyniTheme.accent, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(playback.radioItems, id: \.item.uid) { entry in
                            queueRow(entry.item, mediaIndex: entry.offset, isPast: false)
                        }
                        Button {
                            playback.triggerRadioFetch(manual: true)
                        } label: {
                            HStack(spacing: 6) {
                                if playback.radioLoading {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(.white)
                                } else {
                                    Image(systemName: "dot.radiowaves.left.and.right")
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                Text(playback.radioLoading ? "불러오는 중…" : "비슷한 곡 더 받기")
                                    .font(.system(size: 14.5, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(colors.pillBg, in: Capsule())
                        }
                        .disabled(playback.radioLoading)
                        .buttonStyle(.plain)
                        .padding(.top, 10)
                    }
                }
            }
        }
        .sheet(isPresented: Binding(get: { pickerTracks != nil }, set: { if !$0 { pickerTracks = nil } })) {
            if let tracks = pickerTracks {
                PlaylistPickerSheet(tracks: tracks)
            }
        }
    }

    private func emptyLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(colors.header)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
    }

    private func queueRow(_ item: QueueItem, mediaIndex: Int, isPast: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                ShyniArtworkView(urlString: item.artworkUrl, localPath: item.artworkFile, title: item.title, cornerRadius: 7)
                    .frame(width: 44, height: 44)
                if item.isRadio {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ShyniTheme.accent)
                        .padding(3)
                        .background(Circle().fill(Color.black.opacity(0.75)))
                        .frame(width: 44, height: 44, alignment: .topLeading)
                        .accessibilityLabel("라디오 추천곡")
                }
                if item.isDownloaded {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(ShyniTheme.accent)
                        .background(Circle().fill(Color.black.opacity(0.75)))
                        .frame(width: 44, height: 44, alignment: .bottomTrailing)
                        .accessibilityLabel("다운로드됨")
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(isPast ? colors.rowTitlePast : colors.rowTitle)
                    .lineLimit(1)
                let sub = [item.artist, item.album].filter { !$0.isEmpty }.joined(separator: " · ")
                Text(sub)
                    .font(.system(size: 13.5))
                    .foregroundStyle(isPast ? colors.rowSubPast : colors.rowSub)
                    .lineLimit(1)
            }
            Spacer()
            Text(formatDurationMs(item.durationMs))
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(colors.rowSub)

            Menu {
                if selectedTab == .prev {
                    Button {
                        playback.appendToQueue([item.toTrack()], playNext: true)
                    } label: { Label("다음에 재생", systemImage: "text.insert") }
                    Button {
                        playback.appendToQueue([item.toTrack()], playNext: false)
                    } label: { Label("대기열에 추가", systemImage: "text.append") }
                } else {
                    Button {
                        playback.moveNextQueueItem(from: mediaIndex, to: playback.currentIndex + 1)
                    } label: { Label("다음 곡으로 재생", systemImage: "text.insert") }
                    if mediaIndex > playback.currentIndex + 1 {
                        Button {
                            playback.moveNextQueueItem(from: mediaIndex, to: mediaIndex - 1)
                        } label: { Label("위로 이동", systemImage: "arrow.up") }
                    }
                    if mediaIndex < playback.queue.count - 1 {
                        Button {
                            playback.moveNextQueueItem(from: mediaIndex, to: mediaIndex + 1)
                        } label: { Label("아래로 이동", systemImage: "arrow.down") }
                    }
                    Button(role: .destructive) {
                        playback.removeQueueItem(at: mediaIndex)
                    } label: { Label("대기열에서 제거", systemImage: "minus.circle") }
                }
                Button {
                    pickerTracks = [item.toTrack()]
                } label: { Label("재생목록에 추가", systemImage: "plus.square.on.square") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15.5))
                    .foregroundStyle(colors.iconDim)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(item.title) 옵션")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            playback.jumpToQueueIndex(mediaIndex)
        }
    }
}

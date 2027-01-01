import SwiftUI
import AVKit
import UIKit

/// Sleek iPhone Now Playing screen faithfully porting NowPlayingFragment.java:
/// - Dynamic 3-stop extracted artwork gradient (0.45s crossfade)
/// - Damped swipe-down dismiss gesture
/// - Hero frame: Artwork <-> 5-mode Visualizer <-> Synced LRC / Plain Lyrics
/// - Dual-mode Waveform / Line SeekBar
/// - Quality badge (FLAC · 96kHz / 24bit, transcode, offline icon)
/// - Transport row (Prev / Play-Pause circle w/ spinner ring / Next / Heart bounce)
/// - 6-button action bar (Queue / Shuffle / Lyrics / EQ / Repeat / AirPlay)
/// - Inline scrollable Queue section (이전 트랙 / 다음 트랙 / 라디오)
struct NowPlayingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var playback = PlaybackManager.shared
    @State private var prefs = PrefsStore.shared
    @State private var eq = EqController.shared
    @State private var history = HistoryStore.shared

    private enum SwipeAxis { case none, horizontal, vertical }

    @State private var artBase: UIColor = ArtworkPalette.defaultBase
    @State private var artImage: UIImage? = nil
    @State private var dragOffsetY: CGFloat = 0
    @State private var swipeOffsetX: CGFloat = 0
    @State private var swipeAxis: SwipeAxis = .none
    @State private var didJustSwipe = false
    @State private var carouselWidth: CGFloat = UIScreen.main.bounds.width
    @State private var isTransitioningTrack = false
    @State private var isScrubbing = false
    @State private var scrubMs: Int64 = 0
    @State private var showEqSheet = false
    @State private var showVizPicker = false
    @State private var showLyrics = false
    @State private var showViz = false
    @State private var likeBounce = false

    // Lyrics state
    @State private var lyricsRaw: String? = nil
    @State private var lyricsLines: [LrcParser.Line] = []
    @State private var lyricsLoading = false
    @State private var lyricsUnavailable = false
    @State private var lastLyricsTrackKey = ""
    @State private var isUserScrollingLyrics = false
    @State private var lyricsResumeTask: Task<Void, Never>? = nil

    // Lyrics translation state (Apple Music-style Korean subtitles underneath lyrics)
    @State private var translatedLines: [Int: String] = [:]
    @State private var translationLoading = false
    @State private var translationAlreadyKorean = false
    @State private var translationNotice: String? = nil
    @State private var translateTask: Task<Void, Never>? = nil
    @State private var lyricsFromLrclib = false
    @State private var lrclibTask: Task<Void, Never>? = nil
    @State private var jumpingContext = false

    private var isDark: Bool { colorScheme == .dark }
    private var preset: AppThemePreset { ShyniTheme.activePreset }
    private var colors: NpColors { activeColors }

    private var vizMode: VisualizerMode {
        VisualizerMode(rawValue: prefs.vizMode) ?? .bars
    }

    @ViewBuilder
    private var themeAtmosphereOverlay: some View {
        switch preset {
        case .shyniamp:
            EmptyView()
        case .apple:
            LinearGradient(
                colors: [ShyniTheme.accent.opacity(0.14), .clear],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.42)
            )
        case .spotify:
            LinearGradient(
                colors: [.clear, Color(hex: 0x121212).opacity(0.62)],
                startPoint: UnitPoint(x: 0.5, y: 0.28),
                endPoint: .bottom
            )
        case .tidal:
            RadialGradient(
                colors: [ShyniTheme.accent.opacity(0.18), .clear],
                center: .top,
                startRadius: 10,
                endRadius: 380
            )
        case .youtube:
            LinearGradient(
                colors: [ShyniTheme.accent.opacity(0.20), .clear, Color.black.opacity(0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .midnight:
            LinearGradient(
                colors: [Color(hex: 0x2E1A5E).opacity(0.32), .clear, Color(hex: 0x120A26).opacity(0.40)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var useDarkAlbumChrome: Bool {
        true
    }

    private var activeColors: NpColors {
        NpColors(isLight: false)
    }

    var body: some View {
        ZStack {
            // Living animated blurred album-artwork background shared seamlessly by BOTH Now Playing & Lyrics
            AppleMusicAlbumBackdrop(image: artImage, baseColor: artBase, isAnimating: playback.isPlaying)
                .ignoresSafeArea()
                .overlay {
                    if !showLyrics {
                        themeAtmosphereOverlay
                            .ignoresSafeArea()
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.45), value: artBase)
                .animation(.easeInOut(duration: 0.35), value: showLyrics)
                .animation(.easeInOut(duration: 0.3), value: prefs.themePreset)

            if let item = playback.currentItem {
                Group {
                    if showLyrics {
                        appleMusicLyricsStage(item: item)
                            .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    } else {
                        normalNowPlayingContent(item: item)
                            .transition(.opacity)
                    }
                }
                .animation(.spring(response: 0.42, dampingFraction: 0.88), value: showLyrics)
                .task(id: item.uid) {
                    loadLyrics(for: item)
                    isUserScrollingLyrics = false
                    if let img = await ArtworkCache.shared.image(urlString: item.artworkUrl, localPath: item.artworkFile) {
                        withAnimation(.easeInOut(duration: 0.45)) {
                            artImage = img
                            artBase = ArtworkPalette.extractBase(from: img)
                        }
                    } else {
                        artImage = nil
                    }
                }
            }
        }
        .offset(y: max(0, dragOffsetY))
        .preferredColorScheme(useDarkAlbumChrome ? .dark : nil)
        .sheet(isPresented: $showEqSheet) {
            EqSheetView()
                .presentationDetents([.large])
        }
        .confirmationDialog("Visualization", isPresented: $showVizPicker, titleVisibility: .visible) {
            Button("끄기") {
                showViz = false
                showLyrics = false
                prefs.vizOn = false
            }
            ForEach(VisualizerMode.allCases) { m in
                Button(m.label) {
                    prefs.vizMode = m.rawValue
                    prefs.vizOn = true
                    showLyrics = false
                    showViz = true
                }
            }
            Button("가사") {
                showViz = false
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                    showLyrics = true
                }
            }
            Button("취소", role: .cancel) {}
        }
    }
    // MARK: Normal Now Playing Content

    @ViewBuilder
    private func normalNowPlayingContent(item: QueueItem) -> some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    // Top drag handle pill
                    Capsule()
                        .fill(colors.handle)
                        .frame(width: 44, height: 5)
                        .padding(.top, 12)
                        .padding(.bottom, 16)
                        .onTapGesture { dismiss() }

                    // Upper deck: Artwork Carousel + Metadata (horizontal swipe lives strictly here — NEVER on SeekBar or Queue!)
                    VStack(spacing: 0) {
                        // Hero area: Spotify-style 3-card Artwork Carousel / Visualizer
                        heroFrame(item: item)
                            .padding(.bottom, 26)

                        // Metadata + quality badge
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(colors.title)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                jumpToArtist(item: item)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(item.artist)
                                        .font(.system(size: 17.5, weight: .medium))
                                        .foregroundStyle(colors.artist)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(colors.artist.opacity(0.55))
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(jumpingContext)

                            if !item.album.isEmpty {
                                Button {
                                    jumpToAlbum(item: item)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(item.album)
                                            .font(.system(size: 15))
                                            .foregroundStyle(colors.album)
                                            .lineLimit(1)
                                        if jumpingContext {
                                            ProgressView()
                                                .controlSize(.mini)
                                                .tint(colors.album)
                                        } else {
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(colors.album.opacity(0.55))
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .disabled(jumpingContext)
                            }

                            // Format / Quality Badge row (theme-accented!)
                            HStack(spacing: 6) {
                                if !playback.activeCodecLabel.isEmpty {
                                    Text(playback.activeCodecLabel)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(ShyniTheme.accent)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(ShyniTheme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 5)
                                                .strokeBorder(ShyniTheme.accent.opacity(0.45), lineWidth: 0.75)
                                        )
                                }
                                if !playback.activeRateLabel.isEmpty {
                                    Text(playback.activeRateLabel)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(colors.meta)
                                }
                                if item.isDownloaded {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(ShyniTheme.accent)
                                }
                                Spacer()
                            }
                            .padding(.top, 4)
                        }
                        .offset(x: swipeOffsetX * 0.22)
                        .opacity(1.0 - min(0.55, abs(swipeOffsetX) / max(1, carouselWidth * 0.72)))
                        .padding(.horizontal, 26)
                        .padding(.bottom, 16)
                        .contentShape(Rectangle())
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 10, coordinateSpace: .local)
                            .onChanged { value in
                                handleUnifiedDragChanged(value, allowVerticalDismiss: false)
                            }
                            .onEnded { value in
                                handleUnifiedDragEnded(value, allowVerticalDismiss: false)
                            }
                    )

                            // Error banner (tap to retry)
                            if let err = playback.errorMessage {
                                Button {
                                    playback.retryCurrent()
                                } label: {
                                    Text(err)
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundStyle(colors.error)
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .frame(maxWidth: .infinity)
                                        .background(colors.pillBg, in: RoundedRectangle(cornerRadius: 12))
                                }
                                .padding(.horizontal, 26)
                                .padding(.bottom, 10)
                            }

                            // Dual-mode Waveform / Line SeekBar
                            DualSeekBar(
                                currentMs: isScrubbing ? scrubMs : playback.positionMs,
                                durationMs: playback.durationMs,
                                waveform: playback.activeWaveform,
                                colors: colors,
                                onEditingChanged: { editing, targetMs in
                                    isScrubbing = editing
                                    if editing {
                                        swipeAxis = .none
                                        swipeOffsetX = 0
                                    }
                                    scrubMs = targetMs
                                    if !editing {
                                        playback.seek(toMs: targetMs, immediate: false)
                                    }
                                }
                            )
                            .padding(.horizontal, 26)

                            HStack {
                                Text(formatDurationMs(isScrubbing ? scrubMs : playback.positionMs))
                                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                                    .foregroundStyle(colors.time)
                                Spacer()
                                Text(formatDurationMs(playback.durationMs))
                                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                                    .foregroundStyle(colors.time)
                            }
                            .padding(.horizontal, 26)
                            .padding(.top, 2)
                            .padding(.bottom, 20)

                            // Transport Row
                            HStack(spacing: 0) {
                                Spacer().frame(width: 44)
                                Spacer()
                                Button {
                                    playback.previous()
                                } label: {
                                    Image(systemName: "backward.fill")
                                        .font(.system(size: 30, weight: .medium))
                                        .foregroundStyle(colors.title)
                                        .frame(width: 56, height: 56)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("이전 곡")

                                Spacer()

                                Button {
                                    playback.togglePlayPause()
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(ShyniTheme.accent)
                                            .frame(width: 70, height: 70)
                                            .shadow(color: ShyniTheme.accent.opacity(0.45), radius: 14, y: 6)
                                        if playback.isBuffering {
                                            SpinnerRingView(color: ShyniTheme.accent, lineWidth: 3.5)
                                                .frame(width: 82, height: 82)
                                        }
                                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                                            .font(.system(size: 28, weight: .bold))
                                            .foregroundStyle(ShyniTheme.onAccent)
                                            .offset(x: playback.isPlaying ? 0 : 2)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(playback.isPlaying ? "일시정지" : "재생")

                                Spacer()

                                Button {
                                    playback.next(manual: true)
                                } label: {
                                    Image(systemName: "forward.fill")
                                        .font(.system(size: 30, weight: .medium))
                                        .foregroundStyle(colors.title.opacity(playback.hasNext ? 1 : 0.35))
                                        .frame(width: 56, height: 56)
                                        .contentShape(Rectangle())
                                }
                                .disabled(!playback.hasNext)
                                .buttonStyle(.plain)
                                .accessibilityLabel("다음 곡")

                                Spacer()

                                // Like Heart Button with bounce haptic
                                let liked = history.isLiked(originKey: item.originKey, lib: item.lib, itemId: item.itemId)
                                Button {
                                    Haptics.medium()
                                    _ = history.toggleLike(track: item.toTrack())
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.45)) {
                                        likeBounce = true
                                    }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                                        likeBounce = false
                                    }
                                } label: {
                                    Image(systemName: liked ? "heart.fill" : "heart")
                                        .font(.system(size: 24, weight: .medium))
                                        .foregroundStyle(liked ? ShyniTheme.accent : colors.iconDim)
                                        .scaleEffect(likeBounce ? 1.32 : 1.0)
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 18)
                            .padding(.bottom, 22)

                            // 6-button action row: Queue / Shuffle / Lyrics / EQ / Repeat / AirPlay
                            HStack(spacing: 0) {
                                actionIcon(symbol: "list.bullet", active: false) {
                                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                                        proxy.scrollTo("queue_anchor", anchor: .top)
                                    }
                                }
                                actionIcon(symbol: "shuffle", active: playback.shuffleEnabled) {
                                    playback.toggleShuffle()
                                }
                                actionIcon(symbol: showLyrics ? "quote.bubble.fill" : "quote.bubble", active: showLyrics, disabled: !showLyrics && lyricsUnavailable) {
                                    Haptics.selection()
                                    withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                                        showLyrics.toggle()
                                        if showLyrics {
                                            showViz = false
                                            isUserScrollingLyrics = false
                                        }
                                    }
                                }
                                actionIcon(symbol: "slider.vertical.3", active: eq.enabled) {
                                    Haptics.selection()
                                    showEqSheet = true
                                }
                                actionIcon(
                                    symbol: playback.repeatMode == .one ? "repeat.1" : "repeat",
                                    active: playback.repeatMode != .off
                                ) {
                                    playback.cycleRepeat()
                                }
                                AirPlayButton(tintColor: UIColor(colors.btnOffText))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                            }
                            .padding(.horizontal, 18)
                            .padding(.bottom, 18)

                            // Fold hint arrow
                            Button {
                                withAnimation {
                                    proxy.scrollTo("queue_anchor", anchor: .top)
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Image(systemName: "chevron.compact.up")
                                        .font(.system(size: 22, weight: .semibold))
                                        .foregroundStyle(colors.iconDim)
                                    Text("대기열")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(colors.header)
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(.bottom, 14)

                            // Inline Queue Section
                            QueueSectionView(colors: colors)
                                .id("queue_anchor")
                                .padding(.top, 12)
                                .padding(.bottom, 48)
                        }
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 20, coordinateSpace: .local)
                            .onChanged { value in
                                guard !isScrubbing, swipeAxis != .horizontal else { return }
                                if value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) * 1.4 {
                                    dragOffsetY = value.translation.height * 0.65
                                }
                            }
                            .onEnded { value in
                                guard !isScrubbing, swipeAxis != .horizontal else { return }
                                if value.translation.height > 110 || value.predictedEndTranslation.height > 260 {
                                    dismiss()
                                } else {
                                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                        dragOffsetY = 0
                                    }
                                }
                            }
                    )
                }
            }

    // MARK: Unified Axis-Locked Swipe (Dismiss + Quiet Spotify-Style Carousel)

    private func handleUnifiedDragChanged(_ value: DragGesture.Value, allowVerticalDismiss: Bool) {
        guard !isScrubbing, !isTransitioningTrack else { return }
        let dx = value.translation.width
        let dy = value.translation.height

        if swipeAxis == .none {
            if abs(dx) > 10 && abs(dx) > abs(dy) * 1.15 {
                swipeAxis = .horizontal
            } else if allowVerticalDismiss && dy > 10 && dy > abs(dx) * 1.25 {
                swipeAxis = .vertical
            } else {
                return
            }
        }

        if swipeAxis == .horizontal {
            let pageW = max(1, carouselWidth)
            let hasPrev = playback.previousItemForCarousel != nil
            let hasNext = playback.nextItemForCarousel != nil

            if dx < 0 {
                swipeOffsetX = hasNext ? max(-pageW, dx) : dx * 0.22
            } else {
                swipeOffsetX = hasPrev ? min(pageW, dx) : dx * 0.22
            }
        } else if swipeAxis == .vertical && dy > 0 {
            dragOffsetY = dy * 0.65
        }
    }

    private func handleUnifiedDragEnded(_ value: DragGesture.Value, allowVerticalDismiss: Bool) {
        let dx = value.translation.width
        let dy = value.translation.height
        let predictedDx = value.predictedEndTranslation.width
        let predictedDy = value.predictedEndTranslation.height
        let axis = swipeAxis

        swipeAxis = .none

        if axis == .horizontal {
            didJustSwipe = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                didJustSwipe = false
            }
            let pageW = max(1, carouselWidth)
            let distThreshold = pageW * 0.24
            let flickThreshold = pageW * 0.36
            let hasPrev = playback.previousItemForCarousel != nil
            let hasNext = playback.nextItemForCarousel != nil

            if (dx < -distThreshold || predictedDx < -flickThreshold) && hasNext {
                completeCarouselSkip(forward: true, pageW: pageW)
            } else if (dx > distThreshold || predictedDx > flickThreshold) && hasPrev {
                completeCarouselSkip(forward: false, pageW: pageW)
            } else {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    swipeOffsetX = 0
                }
            }
        } else if axis == .vertical && allowVerticalDismiss {
            if dy > 110 || predictedDy > 260 {
                dismiss()
            } else {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    dragOffsetY = 0
                }
            }
        } else if swipeOffsetX != 0 || dragOffsetY != 0 {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                swipeOffsetX = 0
                dragOffsetY = 0
            }
        }
    }

    private func completeCarouselSkip(forward: Bool, pageW: CGFloat) {
        guard !isTransitioningTrack else { return }
        isTransitioningTrack = true
        let targetOffset: CGFloat = forward ? -pageW : pageW
        withAnimation(.easeOut(duration: 0.24)) {
            swipeOffsetX = targetOffset
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if forward {
                    playback.next(manual: true)
                } else {
                    playback.previous(force: true)
                }
                swipeOffsetX = 0
            }
            isTransitioningTrack = false
        }
    }

    // MARK: Hero Frame (Spotify-Style 3-Card Artwork Carousel / Visualizer)

    @ViewBuilder
    private func carouselArtworkCard(for target: QueueItem, size: CGFloat, isCurrent: Bool) -> some View {
        ShyniArtworkView(
            urlString: target.artworkUrl,
            localPath: target.artworkFile,
            title: target.title,
            cornerRadius: 16,
            onImageLoaded: { img in
                guard isCurrent else { return }
                withAnimation(.easeInOut(duration: 0.45)) {
                    artImage = img
                    artBase = ArtworkPalette.extractBase(from: img)
                }
            }
        )
        .id(target.uid)
        .frame(width: size, height: size)
        .shadow(
            color: .black.opacity((isCurrent && playback.isPlaying) ? 0.42 : 0.22),
            radius: (isCurrent && playback.isPlaying) ? 26 : 12,
            y: (isCurrent && playback.isPlaying) ? 16 : 6
        )
        .scaleEffect((isCurrent && !playback.isPlaying && abs(swipeOffsetX) < 1) ? 0.80 : 1.0)
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: playback.isPlaying)
    }

    @ViewBuilder
    private func heroFrame(item: QueueItem) -> some View {
        let coverSize = min(360, max(240, carouselWidth - 52))
        let prevItem = playback.previousItemForCarousel
        let nextItem = playback.nextItemForCarousel

        GeometryReader { geo in
            let pageW = max(1, geo.size.width)
            let cardSize = min(360, max(240, pageW - 52))

            ZStack {
                if showViz && prefs.vizEnabled {
                    VisualizationView(mode: vizMode, isPlaying: playback.isPlaying)
                        .frame(width: cardSize, height: cardSize)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .offset(x: swipeOffsetX)
                        .transition(.opacity)
                } else {
                    if let prev = prevItem {
                        carouselArtworkCard(for: prev, size: cardSize, isCurrent: false)
                            .offset(x: -pageW + swipeOffsetX)
                    }

                    carouselArtworkCard(for: item, size: cardSize, isCurrent: true)
                        .offset(x: swipeOffsetX)

                    if let next = nextItem {
                        carouselArtworkCard(for: next, size: cardSize, isCurrent: false)
                            .offset(x: pageW + swipeOffsetX)
                    }
                }
            }
            .frame(width: pageW, height: cardSize + 10)
            .clipped()
            .contentShape(Rectangle())
            .onAppear {
                if pageW > 0 { carouselWidth = pageW }
            }
            .onChange(of: geo.size.width) { _, w in
                if w > 0 { carouselWidth = w }
            }
        }
        .frame(height: coverSize + 10)
        .onTapGesture {
            guard !didJustSwipe && abs(swipeOffsetX) < 6 && !isTransitioningTrack else { return }
            if prefs.vizEnabled {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showViz.toggle()
                    prefs.vizOn = showViz
                }
            }
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            guard swipeAxis == .none && abs(swipeOffsetX) < 6 && !isTransitioningTrack else { return }
            showVizPicker = true
        }
    }

    // MARK: Full-Screen Apple Music Lyrics Stage

    @ViewBuilder
    private func appleMusicLyricsStage(item: QueueItem) -> some View {
        VStack(spacing: 0) {
            // Top drag handle & mini track header (tap to return, swipe down to dismiss, swipe left/right to skip)
            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.white.opacity(0.36))
                    .frame(width: 40, height: 5)
                    .padding(.top, 10)
                    .padding(.bottom, 12)

                HStack(spacing: 12) {
                    HStack(spacing: 12) {
                        ShyniArtworkView(
                            urlString: item.artworkUrl,
                            localPath: item.artworkFile,
                            title: item.title,
                            cornerRadius: 8,
                            onImageLoaded: { img in
                                withAnimation(.easeInOut(duration: 0.45)) {
                                    artImage = img
                                    artBase = ArtworkPalette.extractBase(from: img)
                                }
                            }
                        )
                        .frame(width: 50, height: 50)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)

                        VStack(alignment: .leading, spacing: 2) {
                            MarqueeText(
                                text: item.title,
                                font: .system(size: 17.5, weight: .bold),
                                color: .white
                            )
                            Text(item.artist.isEmpty ? item.album : item.artist)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.72))
                                .lineLimit(1)
                        }
                    }
                    .offset(x: swipeOffsetX * 0.55)
                    .opacity(1.0 - min(0.55, abs(swipeOffsetX) / max(1, carouselWidth * 0.72)))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .clipped()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !didJustSwipe && abs(swipeOffsetX) < 6 && !isTransitioningTrack else { return }
                        Haptics.selection()
                        withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                            showLyrics = false
                        }
                    }

                    Spacer(minLength: 8)

                    let liked = history.isLiked(originKey: item.originKey, lib: item.lib, itemId: item.itemId)
                    Button {
                        Haptics.medium()
                        _ = history.toggleLike(track: item.toTrack())
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.45)) {
                            likeBounce = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                            likeBounce = false
                        }
                    } label: {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(liked ? Color.white : Color.white.opacity(0.75))
                            .scaleEffect(likeBounce && !reduceMotion ? 1.3 : 1.0)
                            .frame(width: 36, height: 36)
                            .background(Color.white.opacity(0.14), in: Circle())
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(liked ? "좋아요 취소" : "좋아요")
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 10)
            }
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .local)
                    .onChanged { value in
                        handleUnifiedDragChanged(value, allowVerticalDismiss: true)
                    }
                    .onEnded { value in
                        handleUnifiedDragEnded(value, allowVerticalDismiss: true)
                    }
            )

            // Full-height lyrics scroll area with Apple Music top/bottom fade & depth blur
            GeometryReader { geo in
                ZStack {
                    if lyricsLoading {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(1.1)
                            Text("가사를 불러오는 중…")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.72))
                        }
                    } else if !lyricsLines.isEmpty && !prefs.lyricsStaticMode {
                        let currentIdx = LrcParser.currentIndex(in: lyricsLines, positionMs: playback.positionMs)
                        ScrollViewReader { lProxy in
                            ScrollView(showsIndicators: false) {
                                LazyVStack(alignment: .leading, spacing: 20) {
                                    if currentIdx < 0 {
                                        IntroDotsView(isPlaying: playback.isPlaying)
                                            .padding(.bottom, 4)
                                            .id(-1)
                                            .onTapGesture {
                                                Haptics.selection()
                                                playback.seek(toMs: lyricsLines[0].timeMs, immediate: true)
                                            }
                                    }

                                    ForEach(Array(lyricsLines.enumerated()), id: \.element.id) { idx, line in
                                        let isActive = idx == currentIdx
                                        let isPast = currentIdx >= 0 && idx < currentIdx
                                        let dist = currentIdx >= 0 ? abs(idx - currentIdx) : idx + 1
                                        let lineOpacity = appleLyricOpacity(
                                            isActive: isActive,
                                            isPast: isPast,
                                            dist: dist,
                                            hasActive: currentIdx >= 0
                                        )
                                        let blurRadius = appleLyricBlur(
                                            dist: dist,
                                            hasActive: currentIdx >= 0,
                                            idx: idx
                                        )

                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(line.text)
                                                .font(.system(size: 28, weight: .heavy))
                                                .foregroundStyle(isActive ? Color.white : Color.white.opacity(lineOpacity))
                                                .lineSpacing(3)

                                            if prefs.lyricsTranslateOn, let tr = translatedLines[idx], !tr.isEmpty {
                                                Text(tr)
                                                    .font(.system(size: 17, weight: .semibold))
                                                    .foregroundStyle(Color.white.opacity(isActive ? 0.84 : max(0.14, lineOpacity * 0.78)))
                                                    .lineSpacing(2)
                                                    .transition(.opacity.combined(with: .move(edge: .top)))
                                            }
                                        }
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .scaleEffect(isActive ? 1.0 : (isUserScrollingLyrics ? 0.97 : 0.94), anchor: .leading)
                                        .blur(radius: isActive ? 0 : blurRadius)
                                        .shadow(color: isActive ? Color.black.opacity(0.28) : .clear, radius: 4, y: 1)
                                        .contentShape(Rectangle())
                                        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: currentIdx)
                                        .animation(.easeOut(duration: 0.22), value: isUserScrollingLyrics)
                                        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: prefs.lyricsTranslateOn)
                                        .id(idx)
                                        .onTapGesture {
                                            Haptics.selection()
                                            lyricsResumeTask?.cancel()
                                            isUserScrollingLyrics = false
                                            playback.seek(toMs: line.timeMs, immediate: true)
                                        }
                                    }
                                }
                                .padding(.horizontal, 26)
                                .padding(.top, 24)
                                .padding(.bottom, max(220, geo.size.height * 0.56))
                            }
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 10)
                                    .onChanged { _ in
                                        if !isUserScrollingLyrics {
                                            withAnimation(.easeOut(duration: 0.2)) {
                                                isUserScrollingLyrics = true
                                            }
                                        }
                                        lyricsResumeTask?.cancel()
                                    }
                                    .onEnded { _ in
                                        lyricsResumeTask?.cancel()
                                        lyricsResumeTask = Task { @MainActor in
                                            try? await Task.sleep(nanoseconds: 3_500_000_000)
                                            guard !Task.isCancelled else { return }
                                            withAnimation(.easeInOut(duration: 0.35)) {
                                                isUserScrollingLyrics = false
                                            }
                                            let idx = LrcParser.currentIndex(in: lyricsLines, positionMs: playback.positionMs)
                                            if idx >= 0 {
                                                withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) {
                                                    lProxy.scrollTo(idx, anchor: UnitPoint(x: 0.5, y: 0.28))
                                                }
                                            }
                                        }
                                    }
                            )
                            .onChange(of: currentIdx) { _, newIdx in
                                guard !isUserScrollingLyrics, newIdx >= 0 else { return }
                                withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) {
                                    lProxy.scrollTo(newIdx, anchor: UnitPoint(x: 0.5, y: 0.28))
                                }
                            }
                            .task(id: lyricsLines.count) {
                                let idx = LrcParser.currentIndex(in: lyricsLines, positionMs: playback.positionMs)
                                if idx >= 0 {
                                    try? await Task.sleep(nanoseconds: 80_000_000)
                                    withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) {
                                        lProxy.scrollTo(idx, anchor: UnitPoint(x: 0.5, y: 0.28))
                                    }
                                }
                            }
                        }
                    } else if let raw = lyricsRaw, LrcParser.hasWords(raw) {
                        let staticRows = lyricsLines.isEmpty ? plainLyricRows(raw) : lyricsLines.map(\.text)
                        ScrollView(showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(Array(staticRows.enumerated()), id: \.offset) { idx, row in
                                    if row.isEmpty {
                                        Spacer().frame(height: 8)
                                    } else {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(row)
                                                .font(.system(size: 21.5, weight: .semibold))
                                                .foregroundStyle(Color.white.opacity(0.95))
                                            if prefs.lyricsTranslateOn, let tr = translatedLines[idx], !tr.isEmpty {
                                                Text(tr)
                                                    .font(.system(size: 16, weight: .medium))
                                                    .foregroundStyle(Color.white.opacity(0.72))
                                                    .transition(.opacity)
                                            }
                                        }
                                    }
                                }
                                if lyricsFromLrclib {
                                    Text("싱크 가사 출처 · LRCLIB (기기 캐시)")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.42))
                                        .padding(.top, 10)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 26)
                            .padding(.top, 26)
                            .padding(.bottom, 64)
                            .animation(.spring(response: 0.34, dampingFraction: 0.86), value: prefs.lyricsTranslateOn)
                        }
                    } else {
                        VStack(spacing: 14) {
                            Image(systemName: "quote.bubble")
                                .font(.system(size: 36, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.42))
                            Text(lyricsUnavailable ? "가사가 없습니다" : "가사를 불러오지 못했습니다")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.72))
                            Button {
                                withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                                    showLyrics = false
                                }
                            } label: {
                                Text("앨범 커버로 돌아가기")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(Color.white.opacity(0.18), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Transient inline status pill (e.g. "이미 한국어 가사입니다" / error notice)
                    if let notice = translationNotice {
                        VStack {
                            Spacer()
                            Text(notice)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(.ultraThinMaterial, in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.75))
                                .padding(.bottom, 14)
                        }
                        .allowsHitTesting(false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.08),
                            .init(color: .black, location: 0.85),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }

            // Compact Apple Music bottom controls over the blurred album background
            VStack(spacing: 12) {
                AppleMusicSeekBar(
                    currentMs: isScrubbing ? scrubMs : playback.positionMs,
                    durationMs: playback.durationMs,
                    onEditingChanged: { editing, targetMs in
                        isScrubbing = editing
                        scrubMs = targetMs
                        if !editing {
                            playback.seek(toMs: targetMs, immediate: false)
                        }
                    }
                )
                .padding(.horizontal, 26)

                HStack {
                    Text(formatDurationMs(isScrubbing ? scrubMs : playback.positionMs))
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.66))
                    Spacer()
                    let remaining = max(0, playback.durationMs - (isScrubbing ? scrubMs : playback.positionMs))
                    Text("-\(formatDurationMs(remaining))")
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.66))
                }
                .padding(.horizontal, 26)
                .padding(.top, -8)

                // Clean white Apple Music transport controls
                HStack(spacing: 46) {
                    Button {
                        playback.previous()
                    } label: {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("이전 곡")

                    Button {
                        playback.togglePlayPause()
                    } label: {
                        ZStack {
                            if playback.isBuffering {
                                SpinnerRingView(color: .white, lineWidth: 3)
                                    .frame(width: 56, height: 56)
                            }
                            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 38, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: playback.isPlaying ? 0 : 2)
                        }
                        .frame(width: 58, height: 58)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(playback.isPlaying ? "일시정지" : "재생")

                    Button {
                        playback.next(manual: true)
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(Color.white.opacity(playback.hasNext ? 1 : 0.35))
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .disabled(!playback.hasNext)
                    .buttonStyle(.plain)
                    .accessibilityLabel("다음 곡")
                }
                .padding(.top, 2)

                // Bottom utility bar: Translation / EQ / AirPlay / Lyrics (highlighted pill)
                HStack {
                    Button {
                        toggleLyricsTranslation(for: item)
                    } label: {
                        ZStack {
                            if translationLoading {
                                ProgressView()
                                    .tint(.white)
                                    .scaleEffect(0.75)
                            } else {
                                translationIconView
                                    .font(.system(size: 17.5, weight: .semibold))
                                    .foregroundStyle(prefs.lyricsTranslateOn ? .white : Color.white.opacity(translationAlreadyKorean ? 0.38 : 0.78))
                            }
                        }
                        .frame(width: 44, height: 44)
                        .background(
                            (prefs.lyricsTranslateOn && !translationAlreadyKorean) || translationLoading
                                ? Color.white.opacity(0.28)
                                : .clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .contentShape(Rectangle())
                    }
                    .disabled(lyricsLoading || (lyricsLines.isEmpty && (lyricsRaw.map { !LrcParser.hasWords($0) } ?? true)))
                    .opacity(lyricsLoading || (lyricsLines.isEmpty && (lyricsRaw.map { !LrcParser.hasWords($0) } ?? true)) ? 0.35 : 1.0)
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("가사 번역")

                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            prefs.lyricsStaticMode.toggle()
                        }
                        showTransientTranslationNotice(prefs.lyricsStaticMode ? "일반 가사 고정 모드" : "흐르는 싱크 가사 모드")
                    } label: {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(prefs.lyricsStaticMode ? .white : Color.white.opacity(0.76))
                            .frame(width: 44, height: 44)
                            .background(
                                prefs.lyricsStaticMode ? Color.white.opacity(0.28) : .clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .disabled(lyricsLines.isEmpty)
                    .opacity(lyricsLines.isEmpty ? 0.32 : 1.0)
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(prefs.lyricsStaticMode ? "흐르는 가사로 전환" : "일반 가사로 고정")

                    Button {
                        Haptics.selection()
                        showEqSheet = true
                    } label: {
                        Image(systemName: "slider.vertical.3")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(eq.enabled ? .white : Color.white.opacity(0.72))
                            .frame(width: 44, height: 44)
                            .background(eq.enabled ? Color.white.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("이퀄라이저")

                    AirPlayButton(tintColor: UIColor.white.withAlphaComponent(0.78))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .accessibilityLabel("오디오 출력 장치 선택")

                    Button {
                        Haptics.selection()
                        lyricsResumeTask?.cancel()
                        isUserScrollingLyrics = false
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.88)) {
                            showLyrics = false
                        }
                    } label: {
                        Image(systemName: "quote.bubble.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("가사 닫기")
                }
                .padding(.horizontal, 26)
                .padding(.top, 2)
                .padding(.bottom, 16)
            }
            .padding(.top, 6)
        }
    }

    private func appleLyricOpacity(isActive: Bool, isPast: Bool, dist: Int, hasActive: Bool) -> Double {
        if isUserScrollingLyrics {
            return isActive ? 1.0 : 0.68
        }
        guard hasActive else {
            return dist == 1 ? 0.72 : max(0.20, 0.52 - Double(dist - 1) * 0.1)
        }
        if isActive { return 1.0 }
        let base: Double
        switch dist {
        case 1: base = 0.42
        case 2: base = 0.28
        case 3: base = 0.20
        default: base = 0.14
        }
        return isPast ? max(0.12, base * 0.85) : base
    }

    private func appleLyricBlur(dist: Int, hasActive: Bool, idx: Int) -> CGFloat {
        if isUserScrollingLyrics { return 0 }
        guard hasActive else {
            return idx <= 1 ? 0 : min(2.6, CGFloat(idx - 1) * 0.8)
        }
        switch dist {
        case 0: return 0
        case 1: return 0.6
        case 2: return 1.5
        case 3: return 2.4
        default: return 3.2
        }
    }

    // MARK: Lyrics Translation Helpers

    @ViewBuilder
    private var translationIconView: some View {
        if #available(iOS 17.4, *) {
            Image(systemName: "translate")
        } else {
            Image(systemName: "character.bubble")
        }
    }

    private func plainLyricRows(_ raw: String) -> [String] {
        LrcParser.plainText(raw).components(separatedBy: .newlines).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
    }

    private func currentLyricTextLines() -> [String] {
        if !lyricsLines.isEmpty {
            return lyricsLines.map(\.text)
        }
        if let raw = lyricsRaw, LrcParser.hasWords(raw) {
            return plainLyricRows(raw)
        }
        return []
    }

    private func toggleLyricsTranslation(for item: QueueItem) {
        Haptics.selection()
        if prefs.lyricsTranslateOn {
            translateTask?.cancel()
            translationLoading = false
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                prefs.lyricsTranslateOn = false
            }
            return
        }

        let lines = currentLyricTextLines()
        guard !lines.isEmpty else { return }
        if LyricsTranslator.isMostlyKorean(lines) {
            translationAlreadyKorean = true
            showTransientTranslationNotice("이미 한국어 가사입니다")
            return
        }

        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            prefs.lyricsTranslateOn = true
        }
        ensureTranslationLoaded(for: item, userInitiated: true)
    }

    private func ensureTranslationLoaded(for item: QueueItem, userInitiated: Bool) {
        guard prefs.lyricsTranslateOn else { return }
        let lines = currentLyricTextLines()
        guard !lines.isEmpty else { return }

        if LyricsTranslator.isMostlyKorean(lines) {
            translationAlreadyKorean = true
            translatedLines = [:]
            translationLoading = false
            if userInitiated {
                showTransientTranslationNotice("이미 한국어 가사입니다")
            }
            return
        }

        let expectedKey = item.trackIdentity
        translationAlreadyKorean = false
        translateTask?.cancel()
        translationLoading = true

        translateTask = Task {
            let status = await LyricsTranslator.shared.translateToKorean(trackKey: expectedKey, lines: lines)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.lastLyricsTrackKey == expectedKey else { return }
                self.translationLoading = false
                switch status {
                case .translated(let map):
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        self.translatedLines = map
                    }
                    self.translationAlreadyKorean = map.isEmpty
                    if map.isEmpty && userInitiated {
                        self.showTransientTranslationNotice("번역할 외국어 가사가 없습니다")
                    }
                case .alreadyKorean:
                    self.translatedLines = [:]
                    self.translationAlreadyKorean = true
                    if userInitiated {
                        self.showTransientTranslationNotice("이미 한국어 가사입니다")
                    }
                case .failed(let msg):
                    if userInitiated && msg != "cancelled" {
                        self.showTransientTranslationNotice(msg)
                    }
                }
            }
        }
    }

    private func showTransientTranslationNotice(_ text: String) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            translationNotice = text
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self.translationNotice == text {
                withAnimation(.easeOut(duration: 0.22)) {
                    self.translationNotice = nil
                }
            }
        }
    }

    private func jumpToAlbum(item: QueueItem) {
        if let aid = item.albumId, aid > 0 {
            let alb = Album(
                lib: item.lib,
                id: aid,
                title: item.album.isEmpty ? item.title : item.album,
                thumbUrl: item.artworkUrl,
                originKey: item.originKey,
                artistTitle: item.artist
            )
            openJump(.album(alb))
            return
        }
        guard !jumpingContext else { return }
        jumpingContext = true
        let ref = LibRef.from(lib: item.lib, originKey: item.originKey)
        Task {
            defer { Task { @MainActor in self.jumpingContext = false } }
            do {
                let ctx = try await ShyniApi.shared.fetchTrackContext(ref: ref, itemId: item.itemId)
                guard ctx.albumId > 0 else {
                    ToastCenter.shared.show("앨범 정보를 찾을 수 없습니다", isError: true)
                    return
                }
                let alb = Album(
                    lib: item.lib,
                    id: ctx.albumId,
                    title: ctx.albumTitle.isEmpty ? item.album : ctx.albumTitle,
                    thumbUrl: ctx.albumArt ?? item.artworkUrl,
                    originKey: item.originKey,
                    artistTitle: ctx.artistName.isEmpty ? item.artist : ctx.artistName
                )
                await MainActor.run {
                    self.openJump(.album(alb))
                }
            } catch {
                ToastCenter.shared.show("앨범 정보를 불러오지 못했습니다", isError: true)
            }
        }
    }

    private func jumpToArtist(item: QueueItem) {
        guard !jumpingContext else { return }
        jumpingContext = true
        let ref = LibRef.from(lib: item.lib, originKey: item.originKey)
        Task {
            defer { Task { @MainActor in self.jumpingContext = false } }
            do {
                let ctx = try await ShyniApi.shared.fetchTrackContext(ref: ref, itemId: item.itemId)
                guard ctx.artistId > 0 else {
                    ToastCenter.shared.show("아티스트 정보를 찾을 수 없습니다", isError: true)
                    return
                }
                let ar = Artist(
                    lib: item.lib,
                    id: ctx.artistId,
                    title: ctx.artistName.isEmpty ? item.artist : ctx.artistName,
                    originKey: item.originKey
                )
                await MainActor.run {
                    self.openJump(.artist(ar, ref))
                }
            } catch {
                ToastCenter.shared.show("아티스트 정보를 불러오지 못했습니다", isError: true)
            }
        }
    }

    private func openJump(_ dest: PlaybackManager.JumpDestination) {
        playback.showNowPlaying = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
            playback.pendingJump = dest
        }
    }

    private func loadLyrics(for item: QueueItem) {
        let key = item.trackIdentity
        guard key != lastLyricsTrackKey else { return }
        lastLyricsTrackKey = key
        translateTask?.cancel()
        lrclibTask?.cancel()
        lyricsRaw = nil
        lyricsLines = []
        lyricsFromLrclib = false
        translatedLines = [:]
        translationLoading = false
        translationAlreadyKorean = false
        lyricsUnavailable = false
        lyricsLoading = true

        Task {
            // 1. Check offline lyrics file first
            if let lPath = item.downloadLyrics,
               let raw = try? String(contentsOfFile: lPath, encoding: .utf8),
               LrcParser.hasWords(raw) {
                let parsed = LrcParser.parse(raw)
                await MainActor.run {
                    guard self.lastLyricsTrackKey == key else { return }
                    self.lyricsRaw = raw
                    self.lyricsLines = parsed
                    self.lyricsLoading = false
                    if self.prefs.lyricsTranslateOn {
                        self.ensureTranslationLoaded(for: item, userInitiated: false)
                    }
                    if parsed.isEmpty {
                        self.tryLrclibUpgrade(for: item, expectedKey: key, hadPlain: true)
                    }
                }
                return
            }

            // 2. Fetch from Shyni server
            do {
                let ref = LibRef.from(lib: item.lib, originKey: item.originKey)
                if let best = try await ShyniApi.shared.fetchBestLyrics(ref: ref, itemId: item.itemId) {
                    let parsed = LrcParser.parse(best.text)
                    await MainActor.run {
                        guard self.lastLyricsTrackKey == key else { return }
                        self.lyricsRaw = best.text
                        self.lyricsLines = parsed
                        self.lyricsLoading = false
                        if self.prefs.lyricsTranslateOn {
                            self.ensureTranslationLoaded(for: item, userInitiated: false)
                        }
                        // Never touch LRCLIB when server already provides synced .lrc (0ms overhead!)
                        if parsed.isEmpty {
                            self.tryLrclibUpgrade(for: item, expectedKey: key, hadPlain: true)
                        }
                    }
                } else {
                    await MainActor.run {
                        guard self.lastLyricsTrackKey == key else { return }
                        self.tryLrclibUpgrade(for: item, expectedKey: key, hadPlain: false)
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.lastLyricsTrackKey == key else { return }
                    self.tryLrclibUpgrade(for: item, expectedKey: key, hadPlain: false)
                }
            }
        }
    }

    private func tryLrclibUpgrade(for item: QueueItem, expectedKey: String, hadPlain: Bool) {
        lrclibTask?.cancel()
        let durMs = item.durationMs > 0 ? item.durationMs : playback.durationMs
        lrclibTask = Task {
            let synced = await LrclibClient.shared.fetchSyncedLyrics(
                title: item.title,
                artist: item.artist,
                album: item.album,
                durationMs: durMs
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.lastLyricsTrackKey == expectedKey else { return }
                if let synced, !LrcParser.parse(synced).isEmpty {
                    let parsed = LrcParser.parse(synced)
                    withAnimation(.easeInOut(duration: 0.25)) {
                        self.lyricsRaw = synced
                        self.lyricsLines = parsed
                        self.lyricsFromLrclib = true
                        self.lyricsUnavailable = false
                        self.lyricsLoading = false
                    }
                    if self.prefs.lyricsTranslateOn {
                        self.translatedLines = [:]
                        self.ensureTranslationLoaded(for: item, userInitiated: false)
                    }
                } else if !hadPlain {
                    self.lyricsUnavailable = true
                    self.lyricsLoading = false
                }
            }
        }
    }

    private func actionIcon(symbol: String, active: Bool, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 19.5, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? ShyniTheme.accent : colors.btnOffText)
                Circle()
                    .fill(active ? ShyniTheme.accent : .clear)
                    .frame(width: 4.5, height: 4.5)
            }
            .opacity(disabled ? 0.35 : 1.0)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
        }
        .disabled(disabled)
        .buttonStyle(.plain)
    }
}

// MARK: Dual-Mode Waveform / Line SeekBar (matches ProgressSeekBar.java)

private struct DualSeekBar: View {
    let currentMs: Int64
    let durationMs: Int64
    let waveform: [Float]?
    let colors: NpColors
    let onEditingChanged: (Bool, Int64) -> Void

    private var progress: CGFloat {
        guard durationMs > 0 else { return 0 }
        return CGFloat(max(0, min(1, Double(currentMs) / Double(durationMs))))
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .leading) {
                if let wf = waveform, !wf.isEmpty {
                    HStack(spacing: 1.5) {
                        ForEach(Array(wf.enumerated()), id: \.offset) { idx, level in
                            let frac = CGFloat(idx) / CGFloat(max(1, wf.count - 1))
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(frac <= progress ? ShyniTheme.accent : colors.seekRest)
                                .frame(maxWidth: .infinity)
                                .frame(height: max(3, CGFloat(level) * h * 0.92))
                        }
                    }
                    .frame(height: h, alignment: .center)
                } else {
                    Capsule()
                        .fill(colors.seekRest)
                        .frame(height: 5)
                    Capsule()
                        .fill(ShyniTheme.accent)
                        .frame(width: max(0, w * progress), height: 5)
                    Circle()
                        .fill(ShyniTheme.accent)
                        .frame(width: 15, height: 15)
                        .shadow(color: ShyniTheme.accent.opacity(0.45), radius: 5, y: 1)
                        .offset(x: max(0, min(w - 15, w * progress - 7.5)))
                }
            }
            .frame(height: h)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let frac = max(0, min(1, v.location.x / max(1, w)))
                        onEditingChanged(true, Int64(Double(frac) * Double(durationMs)))
                    }
                    .onEnded { v in
                        let frac = max(0, min(1, v.location.x / max(1, w)))
                        onEditingChanged(false, Int64(Double(frac) * Double(durationMs)))
                    }
            )
        }
        .frame(height: waveform != nil ? 38 : 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("재생 위치")
        .accessibilityValue("\(formatDurationMs(currentMs)) / \(formatDurationMs(durationMs))")
        .accessibilityAdjustableAction { direction in
            guard durationMs > 0 else { return }
            let delta: Int64 = direction == .increment ? 10_000 : -10_000
            let next = max(0, min(durationMs, currentMs + delta))
            onEditingChanged(false, next)
        }
    }
}

// MARK: Native AirPlay Picker Wrapper

private struct AirPlayButton: UIViewRepresentable {
    let tintColor: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = tintColor
        v.activeTintColor = UIColor(ShyniTheme.accent)
        v.prioritizesVideoDevices = false
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
    }
}

// MARK: Apple Music Animated Album-Color Backdrop

private struct AppleMusicAlbumBackdrop: View {
    let image: UIImage?
    let baseColor: UIColor
    let isAnimating: Bool

    @State private var drift = false

    private var baseGrad: (Color, Color, Color) {
        ArtworkPalette.chromeColors(from: baseColor, dark: true)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let dim = max(w, h) * 1.18

            ZStack {
                LinearGradient(
                    colors: [baseGrad.0, baseGrad.1, baseGrad.2],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let image {
                    ZStack {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: dim, height: dim)
                            .rotationEffect(.degrees(drift ? 16 : -10))
                            .offset(x: drift ? -w * 0.14 : w * 0.12, y: drift ? -h * 0.10 : h * 0.08)
                            .scaleEffect(drift ? 1.18 : 1.04)
                            .blur(radius: 68)
                            .saturation(1.55)
                            .opacity(0.92)
                            .animation(
                                isAnimating
                                    ? .easeInOut(duration: 16).repeatForever(autoreverses: true)
                                    : .easeOut(duration: 0.6),
                                value: drift
                            )

                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: dim * 0.9, height: dim * 0.9)
                            .rotationEffect(.degrees(drift ? -20 : 12))
                            .offset(x: drift ? w * 0.16 : -w * 0.14, y: drift ? h * 0.18 : -h * 0.10)
                            .scaleEffect(drift ? 1.08 : 1.24)
                            .blur(radius: 88)
                            .saturation(1.45)
                            .opacity(0.68)
                            .animation(
                                isAnimating
                                    ? .easeInOut(duration: 21).repeatForever(autoreverses: true)
                                    : .easeOut(duration: 0.6),
                                value: drift
                            )
                    }
                    .id(ObjectIdentifier(image))
                    .transition(.opacity)
                    .animation(.easeInOut(duration: 0.55), value: ObjectIdentifier(image))
                }

                // Deeper dark scrim so crisp white lyrics pop strongly even on bright/pastel album covers
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.38), location: 0.0),
                        .init(color: Color.black.opacity(0.30), location: 0.45),
                        .init(color: Color.black.opacity(0.48), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .onAppear {
            if isAnimating { drift = true }
        }
        .onChange(of: isAnimating) { _, playing in
            if playing {
                drift.toggle()
            }
        }
    }
}

// MARK: Apple Music Slim Expanding SeekBar

private struct AppleMusicSeekBar: View {
    let currentMs: Int64
    let durationMs: Int64
    let onEditingChanged: (Bool, Int64) -> Void

    @State private var isDragging = false

    private var progress: CGFloat {
        guard durationMs > 0 else { return 0 }
        return CGFloat(max(0, min(1, Double(currentMs) / Double(durationMs))))
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let barH: CGFloat = isDragging ? 9 : 5.5
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.26))
                    .frame(height: barH)
                Capsule()
                    .fill(Color.white.opacity(isDragging ? 0.95 : 0.78))
                    .frame(width: max(barH, w * progress), height: barH)
            }
            .frame(height: 22)
            .contentShape(Rectangle())
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isDragging)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !isDragging { isDragging = true }
                        let frac = max(0, min(1, v.location.x / max(1, w)))
                        onEditingChanged(true, Int64(Double(frac) * Double(durationMs)))
                    }
                    .onEnded { v in
                        isDragging = false
                        let frac = max(0, min(1, v.location.x / max(1, w)))
                        onEditingChanged(false, Int64(Double(frac) * Double(durationMs)))
                    }
            )
        }
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("재생 위치")
        .accessibilityValue("\(formatDurationMs(currentMs)) / \(formatDurationMs(durationMs))")
        .accessibilityAdjustableAction { direction in
            guard durationMs > 0 else { return }
            let delta: Int64 = direction == .increment ? 10_000 : -10_000
            let next = max(0, min(durationMs, currentMs + delta))
            onEditingChanged(false, next)
        }
    }
}

// MARK: Apple Music Intro / Instrumental Dots

private struct IntroDotsView: View {
    let isPlaying: Bool
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color.white.opacity(pulse ? 0.9 : 0.32))
                    .frame(width: 11, height: 11)
                    .scaleEffect(pulse ? 1.15 : 0.85)
                    .animation(
                        isPlaying
                            ? .easeInOut(duration: 0.75).repeatForever(autoreverses: true).delay(Double(i) * 0.18)
                            : .default,
                        value: pulse
                    )
            }
        }
        .padding(.vertical, 8)
        .onAppear {
            if isPlaying { pulse = true }
        }
        .onChange(of: isPlaying) { _, playing in
            pulse = playing
        }
    }
}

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

    @State private var playback = PlaybackManager.shared
    @State private var prefs = PrefsStore.shared
    @State private var eq = EqController.shared
    @State private var history = HistoryStore.shared

    @State private var artBase: UIColor = ArtworkPalette.defaultBase
    @State private var dragOffsetY: CGFloat = 0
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

    private var isDark: Bool { colorScheme == .dark }
    private var preset: AppThemePreset { ShyniTheme.activePreset }
    private var colors: NpColors { NpColors(isLight: !isDark) }
    private var gradStops: (Color, Color, Color) {
        ArtworkPalette.chromeColors(from: artBase, dark: isDark)
    }

    private var vizMode: VisualizerMode {
        VisualizerMode(rawValue: prefs.vizMode) ?? .bars
    }

    @ViewBuilder
    private var nowPlayingBackdrop: some View {
        switch preset {
        case .shyniamp:
            // Classic Shyniamp full 3-stop album-art adaptive gradient
            LinearGradient(
                colors: [gradStops.0, gradStops.1, gradStops.2],
                startPoint: .top,
                endPoint: .bottom
            )
        case .apple:
            // Apple Music: soft atmospheric tint with crimson ambient top glow
            ZStack {
                ShyniTheme.bg
                LinearGradient(
                    colors: [ShyniTheme.accent.opacity(isDark ? 0.36 : 0.22), gradStops.1.opacity(isDark ? 0.45 : 0.25), ShyniTheme.bg],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        case .spotify:
            // Iconic Spotify: album tint fading smoothly into signature deep charcoal #121212 (or crisp white)
            ZStack {
                ShyniTheme.bg
                LinearGradient(
                    colors: [gradStops.0.opacity(isDark ? 0.92 : 0.65), ShyniTheme.bg.opacity(0.95), ShyniTheme.bg],
                    startPoint: .top,
                    endPoint: UnitPoint(x: 0.5, y: 0.62)
                )
                RadialGradient(
                    colors: [ShyniTheme.accent.opacity(isDark ? 0.14 : 0.08), .clear],
                    center: .bottom,
                    startRadius: 20,
                    endRadius: 360
                )
            }
        case .tidal:
            // Tidal HiFi: razor-sharp OLED black/white with subtle electric cyan top aura
            ZStack {
                ShyniTheme.bg
                RadialGradient(
                    colors: [ShyniTheme.accent.opacity(isDark ? 0.24 : 0.16), .clear],
                    center: .top,
                    startRadius: 10,
                    endRadius: 420
                )
            }
        case .youtube:
            // YouTube Music: deep clean stage with vivid red top vignette
            ZStack {
                ShyniTheme.bg
                LinearGradient(
                    colors: [ShyniTheme.accent.opacity(isDark ? 0.32 : 0.18), ShyniTheme.bg.opacity(0.96), ShyniTheme.bg],
                    startPoint: .top,
                    endPoint: UnitPoint(x: 0.5, y: 0.55)
                )
            }
        case .midnight:
            // Midnight Purple: twilight indigo -> electric violet nebula
            LinearGradient(
                colors: [
                    Color(hex: isDark ? 0x2E1A5E : 0xEDE5FF),
                    Color(hex: isDark ? 0x160D30 : 0xF5F0FF),
                    ShyniTheme.bg
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var body: some View {
        ZStack {
            nowPlayingBackdrop
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.4), value: artBase)
                .animation(.easeInOut(duration: 0.3), value: prefs.themePreset)

            if let item = playback.currentItem {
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

                            // Hero area: Artwork / Visualizer / Lyrics
                            heroFrame(item: item)
                                .padding(.horizontal, 26)
                                .padding(.bottom, 26)

                            // Metadata + quality badge
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.system(size: 24, weight: .bold))
                                    .foregroundStyle(colors.title)
                                    .lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Text(item.artist)
                                    .font(.system(size: 17.5, weight: .medium))
                                    .foregroundStyle(colors.artist)
                                    .lineLimit(1)

                                if !item.album.isEmpty {
                                    Text(item.album)
                                        .font(.system(size: 15))
                                        .foregroundStyle(colors.album)
                                        .lineLimit(1)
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
                            .padding(.horizontal, 26)
                            .padding(.bottom, 16)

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
                                }
                                .buttonStyle(.plain)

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

                                Spacer()

                                Button {
                                    playback.next(manual: true)
                                } label: {
                                    Image(systemName: "forward.fill")
                                        .font(.system(size: 30, weight: .medium))
                                        .foregroundStyle(colors.title.opacity(playback.hasNext ? 1 : 0.35))
                                        .frame(width: 56, height: 56)
                                }
                                .disabled(!playback.hasNext)
                                .buttonStyle(.plain)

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
                                actionIcon(symbol: "quote.bubble", active: showLyrics, disabled: lyricsUnavailable) {
                                    Haptics.selection()
                                    withAnimation(.easeInOut(duration: 0.22)) {
                                        showLyrics.toggle()
                                        if showLyrics { showViz = false }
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
                        DragGesture(minimumDistance: 24)
                            .onChanged { value in
                                if value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) * 1.4 {
                                    dragOffsetY = value.translation.height * 0.65
                                }
                            }
                            .onEnded { value in
                                if value.translation.height > 110 || value.predictedEndTranslation.height > 260 {
                                    dismiss()
                                } else {
                                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                        dragOffsetY = 0
                                    }
                                }
                            }
                    )
                }
                .onChange(of: item.uid) { _, _ in
                    loadLyrics(for: item)
                }
                .onAppear {
                    loadLyrics(for: item)
                }
            }
        }
        .offset(y: max(0, dragOffsetY))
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
                showLyrics = true
            }
            Button("취소", role: .cancel) {}
        }
    }

    // MARK: Hero Frame (Artwork / Visualizer / Lyrics)

    @ViewBuilder
    private func heroFrame(item: QueueItem) -> some View {
        ZStack {
            if showLyrics {
                lyricsOverlay(item: item)
                    .transition(.opacity)
            } else if showViz && prefs.vizEnabled {
                VisualizationView(mode: vizMode, isPlaying: playback.isPlaying)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .background(Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .transition(.opacity)
            } else {
                ShyniArtworkView(
                    urlString: item.artworkUrl,
                    localPath: item.artworkFile,
                    title: item.title,
                    cornerRadius: 16,
                    onImageLoaded: { img in
                        withAnimation(.easeInOut(duration: 0.45)) {
                            artBase = ArtworkPalette.extractBase(from: img)
                        }
                    }
                )
                .shadow(color: .black.opacity(playback.isPlaying ? 0.42 : 0.24), radius: playback.isPlaying ? 26 : 14, y: playback.isPlaying ? 16 : 8)
                .scaleEffect(playback.isPlaying ? 1.0 : 0.88)
                .animation(.spring(response: 0.45, dampingFraction: 0.72), value: playback.isPlaying)
                .transition(.opacity)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 360)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !showLyrics else { return }
            if prefs.vizEnabled {
                Haptics.selection()
                withAnimation(.easeInOut(duration: 0.25)) {
                    showViz.toggle()
                    prefs.vizOn = showViz
                }
            }
        }
        .onLongPressGesture(minimumDuration: 0.45) {
            Haptics.medium()
            showVizPicker = true
        }
        .gesture(
            DragGesture(minimumDistance: 28)
                .onEnded { value in
                    guard !showLyrics else { return }
                    if value.translation.width < -65 && playback.hasNext {
                        playback.next(manual: true)
                    } else if value.translation.width > 65 && playback.hasPrevious {
                        playback.previous()
                    }
                }
        )
    }

    // MARK: Synced / Plain Lyrics Overlay

    @ViewBuilder
    private func lyricsOverlay(item: QueueItem) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(isDark ? 0.22 : 0.06))

            if lyricsLoading {
                Text("가사를 불러오는 중…")
                    .font(.system(size: 15.5))
                    .foregroundStyle(colors.meta)
            } else if !lyricsLines.isEmpty {
                let currentIdx = LrcParser.currentIndex(in: lyricsLines, positionMs: playback.positionMs)
                ScrollViewReader { lProxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(lyricsLines.enumerated()), id: \.element.id) { idx, line in
                                Text(line.text)
                                    .font(.system(size: idx == currentIdx ? 22 : 18.5, weight: idx == currentIdx ? .bold : .medium))
                                    .foregroundStyle(idx == currentIdx ? colors.lyricsCurrent : colors.lyricsOther)
                                    .scaleEffect(idx == currentIdx ? 1.02 : 1.0, anchor: .leading)
                                    .animation(.easeInOut(duration: 0.2), value: currentIdx)
                                    .id(idx)
                                    .onTapGesture {
                                        Haptics.selection()
                                        playback.seek(toMs: line.timeMs, immediate: true)
                                    }
                            }
                        }
                        .padding(20)
                    }
                    .onChange(of: currentIdx) { _, newIdx in
                        if newIdx >= 0 {
                            withAnimation(.easeInOut(duration: 0.35)) {
                                lProxy.scrollTo(newIdx, anchor: .center)
                            }
                        }
                    }
                }
            } else if let raw = lyricsRaw, LrcParser.hasWords(raw) {
                ScrollView(showsIndicators: false) {
                    Text(LrcParser.plainText(raw))
                        .font(.system(size: 19))
                        .lineSpacing(6)
                        .foregroundStyle(colors.lyricsCurrent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
                .onTapGesture {
                    withAnimation { showLyrics = false }
                }
            } else {
                Text(lyricsUnavailable ? "가사가 없습니다" : "가사를 불러오지 못했습니다")
                    .font(.system(size: 15.5))
                    .foregroundStyle(colors.meta)
                    .onTapGesture {
                        withAnimation { showLyrics = false }
                    }
            }
        }
    }

    private func loadLyrics(for item: QueueItem) {
        let key = item.trackIdentity
        guard key != lastLyricsTrackKey else { return }
        lastLyricsTrackKey = key
        lyricsRaw = nil
        lyricsLines = []
        lyricsUnavailable = false
        lyricsLoading = true

        Task {
            // Check offline lyrics file first
            if let lPath = item.downloadLyrics,
               let raw = try? String(contentsOfFile: lPath, encoding: .utf8),
               LrcParser.hasWords(raw) {
                await MainActor.run {
                    self.lyricsRaw = raw
                    self.lyricsLines = LrcParser.parse(raw)
                    self.lyricsLoading = false
                }
                return
            }
            do {
                let ref = LibRef.from(lib: item.lib, originKey: item.originKey)
                if let best = try await ShyniApi.shared.fetchBestLyrics(ref: ref, itemId: item.itemId) {
                    await MainActor.run {
                        self.lyricsRaw = best.text
                        self.lyricsLines = LrcParser.parse(best.text)
                        self.lyricsLoading = false
                    }
                } else {
                    await MainActor.run {
                        self.lyricsUnavailable = true
                        self.lyricsLoading = false
                    }
                }
            } catch {
                await MainActor.run {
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

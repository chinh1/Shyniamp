import SwiftUI
import UIKit

/// Main root shell: 6 tabs matching Shyniamp Android exactly + sleek floating frosted-glass mini-player
/// + floating playlist work pill + global toast + 2FA TOTP prompt + full-screen Now Playing sheet.
struct MainTabView: View {
    enum Tab: Int, CaseIterable, Identifiable {
        case home = 0
        case library = 1
        case search = 2
        case liked = 3
        case downloads = 4
        case settings = 5

        var id: Int { rawValue }
        var label: String {
            switch self {
            case .home: return "홈"
            case .library: return "라이브러리"
            case .search: return "검색"
            case .liked: return "좋아요"
            case .downloads: return "다운로드"
            case .settings: return "설정"
            }
        }
        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .library: return "square.stack.fill"
            case .search: return "magnifyingglass"
            case .liked: return "heart.fill"
            case .downloads: return "arrow.down.circle.fill"
            case .settings: return "gearshape.fill"
            }
        }
    }

    @State private var selectedTab: Tab = PrefsStore.shared.configured ? .home : .settings
    @State private var playback = PlaybackManager.shared
    @State private var work = PlaylistWorkState.shared
    @State private var toast = ToastCenter.shared
    @State private var prefs = PrefsStore.shared

    // 2FA TOTP prompt state
    @State private var totpMessage: String = ""
    @State private var totpSubMessage: String = ""
    @State private var totpCode: String = ""
    @State private var showTotpSheet = false
    @State private var totpContinuation: CheckedContinuation<String?, Never>?

    @State private var bottomBarHeight: CGFloat = 56
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder
    private var activeTabContent: some View {
        switch selectedTab {
        case .home:
            NavigationStack { HomeView(onOpenSettings: { selectedTab = .settings }) }
        case .library:
            NavigationStack { LibraryView() }
        case .search:
            NavigationStack { SearchView() }
        case .liked:
            NavigationStack { TracksView(mode: .liked) }
        case .downloads:
            NavigationStack { DownloadsView() }
        case .settings:
            NavigationStack { SettingsView() }
        }
    }

    private var floatingBottomBar: some View {
        VStack(spacing: 8) {
            if let label = work.runningLabel ?? work.lastNotice {
                PlaylistWorkPill(
                    label: label,
                    queuedCount: work.queuedCount,
                    isRunning: work.runningLabel != nil,
                    isSuccess: work.lastNoticeSuccess
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let item = playback.currentItem {
                FloatingMiniPlayer(item: item)
                    .padding(.horizontal, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            SleekTabBar(selected: $selectedTab)
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(key: BottomBarHeightKey.self, value: geo.size.height)
            }
        )
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.32, dampingFraction: 0.85), value: playback.currentItem != nil)
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.32, dampingFraction: 0.85), value: work.runningLabel)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ShyniTheme.bg.ignoresSafeArea()

            // Active tab content — receives exact measured floatingBottomBar height
            // via EnvironmentValues.shyniBottomInset so every root & pushed ScrollView
            // reserves real content space above the bar regardless of NavigationStack behavior.
            activeTabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.shyniBottomInset, bottomBarHeight)

            floatingBottomBar

            // Global toast overlay
            if let msg = toast.message {
                VStack {
                    Spacer()
                    ToastBannerView(message: msg, isError: toast.isError)
                        .padding(.horizontal, 20)
                        .padding(.bottom, bottomBarHeight + 14)
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(20)
            }
        }
        .onChange(of: toast.message) { _, msg in
            if let msg, !msg.isEmpty {
                UIAccessibility.post(notification: .announcement, argument: msg)
            }
        }
        .onPreferenceChange(BottomBarHeightKey.self) { h in
            if h > 0, abs(h - bottomBarHeight) > 0.5 {
                bottomBarHeight = h
            }
        }
        .fullScreenCover(isPresented: $playback.showNowPlaying) {
            NowPlayingView()
                .preferredColorScheme(prefs.preferredColorScheme)
        }
        .sheet(item: $playback.pendingJump) { dest in
            NavigationStack {
                Group {
                    switch dest {
                    case .album(let alb):
                        TracksView(mode: .album(alb))
                    case .artist(let ar, let ref):
                        ArtistAlbumsView(artist: ar, libraryRef: ref)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("닫기") {
                            playback.pendingJump = nil
                        }
                        .fontWeight(.semibold)
                    }
                }
            }
            .environment(\.shyniBottomInset, 0)
            .preferredColorScheme(prefs.preferredColorScheme)
        }
        .sheet(isPresented: $showTotpSheet, onDismiss: {
            if let cont = totpContinuation {
                totpContinuation = nil
                cont.resume(returning: nil)
            }
        }) {
            TotpPromptSheet(
                message: totpMessage,
                subMessage: totpSubMessage,
                code: $totpCode,
                onSubmit: {
                    let submitted = totpCode
                    totpCode = ""
                    showTotpSheet = false
                    if let cont = totpContinuation {
                        totpContinuation = nil
                        cont.resume(returning: submitted)
                    }
                },
                onCancel: {
                    totpCode = ""
                    showTotpSheet = false
                    if let cont = totpContinuation {
                        totpContinuation = nil
                        cont.resume(returning: nil)
                    }
                }
            )
            .presentationDetents([.height(280)])
        }
        .task {
            await ShyniApi.shared.setTotpPrompter { msg, sub in
                await withCheckedContinuation { cont in
                    self.totpMessage = msg
                    self.totpSubMessage = sub
                    self.totpCode = ""
                    self.totpContinuation = cont
                    self.showTotpSheet = true
                }
            }
        }
    }
}

// MARK: Sleek Frosted Tab Bar

private struct SleekTabBar: View {
    @Binding var selected: MainTabView.Tab
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(ShyniTheme.hairline.opacity(0.95))
                .frame(height: 0.5)
            HStack(spacing: 0) {
                ForEach(MainTabView.Tab.allCases) { tab in
                    Button {
                        if selected == tab {
                            popActiveNavToRoot()
                        } else {
                            Haptics.selection()
                            selected = tab
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 19, weight: selected == tab ? .semibold : .medium))
                                .scaleEffect(selected == tab ? 1.06 : 1.0)
                            Text(tab.label)
                                .font(.system(size: 11.5, weight: selected == tab ? .bold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(selected == tab ? ShyniTheme.accent : ShyniTheme.tabInactive)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 9)
                        .padding(.bottom, 6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.label)
                }
            }
        }
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                Rectangle().fill(ShyniTheme.bg.opacity(colorScheme == .dark ? 0.84 : 0.88))
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    private func popActiveNavToRoot() {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.keyWindow?.rootViewController else { return }
        if let nav = findDeepNavigationController(in: root), nav.viewControllers.count > 1 {
            nav.popToRootViewController(animated: true)
        }
    }

    private func findDeepNavigationController(in vc: UIViewController) -> UINavigationController? {
        if let presented = vc.presentedViewController,
           let nav = findDeepNavigationController(in: presented) {
            return nav
        }
        if let nav = vc as? UINavigationController, nav.viewControllers.count > 1 {
            return nav
        }
        for child in vc.children {
            if let nav = findDeepNavigationController(in: child) {
                return nav
            }
        }
        return vc as? UINavigationController
    }
}

// MARK: Floating Glass Mini-Player

private struct FloatingMiniPlayer: View {
    let item: QueueItem
    @State private var playback = PlaybackManager.shared
    @State private var artBase: UIColor = ArtworkPalette.defaultBase
    @State private var swipeOffsetX: CGFloat = 0
    @State private var swipeOffsetY: CGFloat = 0
    @State private var didJustSwipe = false
    @State private var miniDragAxis: Int = 0 // 0 none, 1 horizontal, 2 up(open), 3 down(dismiss)
    @State private var carouselWidth: CGFloat = 240
    @State private var isTransitioning = false
    @Environment(\.colorScheme) private var colorScheme

    private var progress: Double {
        guard playback.durationMs > 0 else { return 0 }
        return max(0, min(1, Double(playback.positionMs) / Double(playback.durationMs)))
    }

    private var tintColor: Color {
        if ShyniTheme.activePreset == .shyniamp {
            let cols = ArtworkPalette.chromeColors(from: artBase, dark: colorScheme == .dark)
            return cols.2.opacity(0.72)
        }
        return ShyniTheme.card.opacity(0.86)
    }

    @ViewBuilder
    private func miniTrackSlot(_ target: QueueItem, width: CGFloat, isCurrent: Bool) -> some View {
        HStack(spacing: 12) {
            ShyniArtworkView(
                urlString: target.artworkUrl,
                localPath: target.artworkFile,
                title: target.title,
                cornerRadius: 9,
                onImageLoaded: { img in
                    guard isCurrent else { return }
                    artBase = ArtworkPalette.extractBase(from: img)
                }
            )
            .id(target.uid)
            .frame(width: 48, height: 48)
            .shadow(color: .black.opacity(0.28), radius: 6, y: 3)

            VStack(alignment: .leading, spacing: 1) {
                if isCurrent {
                    MarqueeText(
                        text: target.title,
                        font: .system(size: 15.5, weight: .semibold),
                        color: ShyniTheme.text
                    )
                } else {
                    Text(target.title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(ShyniTheme.text)
                        .lineLimit(1)
                }
                Text(target.artist.isEmpty ? target.album : target.artist)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(ShyniTheme.text2)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: 48)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top 2.5pt accent progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule().fill(ShyniTheme.accent)
                        .frame(width: max(0, geo.size.width * progress))
                }
            }
            .frame(height: 2.5)
            .padding(.horizontal, 14)

            HStack(spacing: 4) {
                GeometryReader { geo in
                    let slotW = max(1, geo.size.width)
                    let prevItem = playback.previousItemForCarousel
                    let nextItem = playback.nextItemForCarousel

                    ZStack(alignment: .leading) {
                        if let prev = prevItem {
                            miniTrackSlot(prev, width: slotW, isCurrent: false)
                                .offset(x: -slotW + swipeOffsetX)
                        }

                        miniTrackSlot(item, width: slotW, isCurrent: true)
                            .offset(x: swipeOffsetX)

                        if let next = nextItem {
                            miniTrackSlot(next, width: slotW, isCurrent: false)
                                .offset(x: slotW + swipeOffsetX)
                        }
                    }
                    .frame(width: slotW, height: 48, alignment: .leading)
                    .clipped()
                    .onAppear {
                        if slotW > 0 { carouselWidth = slotW }
                    }
                    .onChange(of: geo.size.width) { _, w in
                        if w > 0 { carouselWidth = w }
                    }
                }
                .frame(height: 48)

                // Play / Pause with buffering ring
                Button {
                    playback.togglePlayPause()
                } label: {
                    ZStack {
                        if playback.isBuffering {
                            SpinnerRingView(color: ShyniTheme.accent, lineWidth: 2.5)
                                .frame(width: 26, height: 26)
                        }
                        Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18.5, weight: .semibold))
                            .foregroundStyle(ShyniTheme.text)
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playback.isPlaying ? "일시정지" : "재생")

                // Next track
                Button {
                    playback.next(manual: true)
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(ShyniTheme.text.opacity(playback.hasNext ? 1 : 0.32))
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!playback.hasNext)
                .buttonStyle(.plain)
                .accessibilityLabel("다음 곡")

                // Dismiss mini-player (stop & clear)
                Button {
                    withAnimation(.easeOut(duration: 0.22)) {
                        playback.dismissMiniPlayer()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(ShyniTheme.text2.opacity(0.85))
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("플레이어 닫기")
            }
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
            .clipped()
        }
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: ShyniTheme.miniPlayerCorner, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: ShyniTheme.miniPlayerCorner, style: .continuous)
                    .fill(tintColor)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: ShyniTheme.miniPlayerCorner, style: .continuous)
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.12 : 0.45), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.14), radius: 16, y: 6)
        .offset(y: swipeOffsetY)
        .opacity(max(0.22, 1.0 - Double(max(0, swipeOffsetY)) / 105.0))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !didJustSwipe && abs(swipeOffsetX) < 6 && abs(swipeOffsetY) < 6 && !isTransitioning else { return }
            playback.showNowPlaying = true
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .local)
                .onChanged { value in
                    guard !isTransitioning else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    if miniDragAxis == 0 {
                        if abs(dx) > 8 && abs(dx) > abs(dy) * 1.15 {
                            miniDragAxis = 1
                        } else if dy < -10 && abs(dy) > abs(dx) * 1.2 {
                            miniDragAxis = 2
                        } else if dy > 10 && abs(dy) > abs(dx) * 1.2 {
                            miniDragAxis = 3
                        } else {
                            return
                        }
                    }
                    if miniDragAxis == 1 {
                        let slotW = max(1, carouselWidth)
                        if dx < 0 {
                            swipeOffsetX = playback.nextItemForCarousel != nil ? max(-slotW, dx) : dx * 0.22
                        } else {
                            swipeOffsetX = playback.previousItemForCarousel != nil ? min(slotW, dx) : dx * 0.22
                        }
                    } else if miniDragAxis == 3 {
                        swipeOffsetY = max(0, min(110, dy))
                    }
                }
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    let predictedDx = value.predictedEndTranslation.width
                    let predictedDy = value.predictedEndTranslation.height
                    let axis = miniDragAxis
                    miniDragAxis = 0

                    if axis == 2 || (axis == 0 && dy < -35 && abs(dy) > abs(dx) * 1.2) {
                        playback.showNowPlaying = true
                    } else if axis == 3 {
                        didJustSwipe = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            didJustSwipe = false
                        }
                        if dy > 42 || predictedDy > 72 {
                            withAnimation(.easeOut(duration: 0.2)) {
                                swipeOffsetY = 120
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                                playback.dismissMiniPlayer()
                                swipeOffsetY = 0
                            }
                        } else {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                swipeOffsetY = 0
                            }
                        }
                    } else if axis == 1 {
                        didJustSwipe = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                            didJustSwipe = false
                        }
                        let slotW = max(1, carouselWidth)
                        if (dx < -slotW * 0.26 || predictedDx < -slotW * 0.42) && playback.nextItemForCarousel != nil {
                            completeMiniSkip(forward: true, slotW: slotW)
                        } else if (dx > slotW * 0.26 || predictedDx > slotW * 0.42) && playback.previousItemForCarousel != nil {
                            completeMiniSkip(forward: false, slotW: slotW)
                        } else {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                swipeOffsetX = 0
                            }
                        }
                    } else {
                        if swipeOffsetX != 0 || swipeOffsetY != 0 {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                swipeOffsetX = 0
                                swipeOffsetY = 0
                            }
                        }
                    }
                }
        )
    }

    private func completeMiniSkip(forward: Bool, slotW: CGFloat) {
        guard !isTransitioning else { return }
        isTransitioning = true
        let target: CGFloat = forward ? -slotW : slotW
        withAnimation(.easeOut(duration: 0.22)) {
            swipeOffsetX = target
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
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
            isTransitioning = false
        }
    }
}

private struct PlaylistWorkPill: View {
    let label: String
    let queuedCount: Int
    let isRunning: Bool
    let isSuccess: Bool

    var body: some View {
        HStack(spacing: 8) {
            if isRunning {
                ProgressView()
                    .controlSize(.small)
                    .tint(ShyniTheme.accent)
            } else {
                Image(systemName: isSuccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(isSuccess ? ShyniTheme.accent : ShyniTheme.error)
                    .font(.system(size: 15.5))
            }
            Text(queuedCount > 0 ? "\(label) · 대기 \(queuedCount)건" : label)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(ShyniTheme.text)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(ShyniTheme.hairline, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
    }
}

private struct TotpPromptSheet: View {
    let message: String
    let subMessage: String
    @Binding var code: String
    let onSubmit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("2단계 인증")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(ShyniTheme.text)
            Text(message)
                .font(.system(size: 15.5))
                .foregroundStyle(ShyniTheme.text)
            Text(subMessage)
                .font(.system(size: 14))
                .foregroundStyle(ShyniTheme.text2)

            TextField("인증번호 6자리", text: $code)
                .keyboardType(.numberPad)
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.center)
                .padding(.vertical, 12)
                .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 12))
                .onChange(of: code) { _, newVal in
                    let digits = newVal.filter(\.isNumber)
                    if digits != newVal { code = String(digits.prefix(6)) }
                    if digits.count == 6 {
                        onSubmit()
                    }
                }

            HStack(spacing: 12) {
                Button("취소", action: onCancel)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(ShyniTheme.card, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(ShyniTheme.text)
                Button("확인", action: onSubmit)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(ShyniTheme.accent, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(ShyniTheme.onAccent)
                    .fontWeight(.semibold)
            }
        }
        .padding(20)
        .background(ShyniTheme.bg)
    }
}

private struct BottomBarHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct ShyniBottomInsetKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Measured height of the floating bottom stack (work pill + mini-player + tab bar)
    /// above the hardware home-indicator safe area.
    var shyniBottomInset: CGFloat {
        get { self[ShyniBottomInsetKey.self] }
        set { self[ShyniBottomInsetKey.self] = newValue }
    }
}

struct ShyniBottomSpacer: View {
    var extra: CGFloat = 20
    @Environment(\.shyniBottomInset) private var bottomInset

    var body: some View {
        Color.clear.frame(height: bottomInset + extra)
    }
}

private struct ShyniScrollBottomPaddingModifier: ViewModifier {
    var extra: CGFloat
    @Environment(\.shyniBottomInset) private var bottomInset

    func body(content: Content) -> some View {
        content.padding(.bottom, bottomInset + extra)
    }
}

extension View {
    /// Reserves real scrollable content space above SleekTabBar / FloatingMiniPlayer
    /// inside a ScrollView, immune to NavigationStack safeAreaInset quirks.
    func shyniScrollBottomPadding(extra: CGFloat = 20) -> some View {
        modifier(ShyniScrollBottomPaddingModifier(extra: extra))
    }
}



import SwiftUI

@main
struct ShyniampApp: App {
    @State private var prefs = PrefsStore.shared
    @State private var playback = PlaybackManager.shared
    @State private var downloads = DownloadManager.shared
    @State private var history = HistoryStore.shared
    @State private var toast = ToastCenter.shared

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .preferredColorScheme(prefs.preferredColorScheme)
                .tint(ShyniTheme.accent)
                .animation(.easeInOut(duration: 0.25), value: prefs.themePreset)
        }
    }
}

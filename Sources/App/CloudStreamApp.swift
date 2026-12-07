import SwiftUI
import SwiftData
import AVFoundation

@main
struct CloudStreamApp: App {
    @StateObject private var registry = RepositoryManager()
    @StateObject private var downloads = OfflineDownloadManager()
    @StateObject private var syncManager = SyncAccountManager()

    init() {
        // Without the .playback category, audio is muted by the silent switch and
        // the "audio" background mode has no effect.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(registry)
                .environmentObject(downloads)
                .environmentObject(syncManager)
                .preferredColorScheme(.dark)
        }
        .modelContainer(for: [LibraryEntry.self, WatchProgress.self])
    }
}

struct RootTabView: View {
    var body: some View {
        TabView {
            HomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }

            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }

            LibraryView()
                .tabItem { Label("Library", systemImage: "bookmark.fill") }

            DownloadsView()
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle.fill") }

            ExtensionsSettingsView()
                .tabItem { Label("Extensions", systemImage: "puzzlepiece.extension.fill") }
        }
        .tint(AppTheme.accent)
    }
}

import Observation
import SwiftUI

@Observable
@MainActor
final class SessionStore {
    static let shared = SessionStore()

    private(set) var session: GoogleSession?
    private(set) var isSyncingAccount: Bool = false
    private(set) var syncRevision: Int = 0
    private(set) var importedHistoryCount: Int = 0

    var isSignedIn: Bool {
        session?.hasAuthCookie == true
    }

    init() {
        self.session = KeychainStore.loadSession()
    }

    func completeSignIn(cookie: String) async {
        let newSession = GoogleSession(cookie: cookie)
        await InnerTubeClient.shared.setSession(newSession)
        self.session = newSession
        await syncAccountData()
    }

    /// Refreshes Google avatar + account name and imports YouTube Music listening history & Liked Songs.
    func syncAccountData() async {
        guard var active = session, active.hasAuthCookie else { return }
        isSyncingAccount = true
        defer { isSyncingAccount = false }

        async let infoTask = try? InnerTubeClient.shared.fetchAccountInfo()
        async let historyTask = try? InnerTubeClient.shared.fetchAccountHistory()
        async let likedTask = try? InnerTubeClient.shared.fetchLikedSongs()

        if let info = await infoTask {
            if let name = info.name, !name.isEmpty {
                active.accountName = name
            }
            if let avatar = info.avatarURL {
                active.accountAvatarURL = avatar
            }
            await InnerTubeClient.shared.setSession(active)
            self.session = active
        }

        let remoteHistory = await historyTask ?? []
        let remoteLiked = (await likedTask)?.tracks ?? []

        if !remoteLiked.isEmpty {
            AudioPlayerManager.shared.syncLikedTracks(remoteLiked)
        }
        if !remoteHistory.isEmpty || !remoteLiked.isEmpty {
            ListeningHistoryStore.shared.importAccountHistory(
                historyTracks: remoteHistory,
                likedTracks: remoteLiked
            )
            importedHistoryCount = remoteHistory.count
            // Populate recommendations only if this launch has none yet; otherwise keep them stable until next reopen
            RecommendationEngine.shared.loadForAppLaunchIfNeeded(allowIfEmpty: true)
        }
        syncRevision += 1
    }

    func signOut() async {
        await InnerTubeClient.shared.signOut()
        self.session = nil
        self.importedHistoryCount = 0
        syncRevision += 1
    }
}

@main
struct AeriApp: App {
    @State private var player = AudioPlayerManager.shared
    @State private var downloads = DownloadManager.shared
    @State private var sessionStore = SessionStore.shared
    @State private var settings = SettingsStore.shared
    @State private var history = ListeningHistoryStore.shared
    @State private var recommendations = RecommendationEngine.shared
    @State private var searchHistory = SearchHistoryStore.shared
    @State private var savedPlaylists = SavedPlaylistsStore.shared
    @State private var startup = AppStartupManager.shared

    var body: some Scene {
        WindowGroup {
            ZStack {
                if startup.isFinished {
                    RootTabView()
                        .transition(.opacity)
                }

                if !startup.isFinished {
                    LaunchLoadingView(progress: startup.progress)
                        .transition(.opacity.combined(with: .scale(scale: 1.04)))
                        .zIndex(10)
                }
            }
            .animation(.easeOut(duration: 0.42), value: startup.isFinished)
            .environment(player)
            .environment(downloads)
            .environment(sessionStore)
            .environment(settings)
            .environment(history)
            .environment(recommendations)
            .environment(searchHistory)
            .environment(savedPlaylists)
            .environment(startup)
            .tint(settings.accentColor)
            .preferredColorScheme(.dark)
            .task {
                await startup.runStartup()
            }
        }
    }
}

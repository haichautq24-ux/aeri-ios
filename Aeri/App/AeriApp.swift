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

    func completeSignIn(payload: YouTubeLoginPayload) async {
        let newSession = GoogleSession(
            cookie: payload.cookie,
            accountName: payload.accountName,
            accountAvatarURL: payload.avatarURL
        )
        await InnerTubeClient.shared.setSession(newSession)
        self.session = newSession
        await syncAccountData(forceRefreshRecommendations: true)
    }

    /// Ensures existing signed-in sessions automatically populate the YouTube profile photo
    /// in the top-right toolbar if it was missing previously.
    func refreshAvatarIfMissing() async {
        guard var active = session, active.hasAuthCookie, active.accountAvatarURL == nil, !isSyncingAccount else { return }
        if let info = try? await InnerTubeClient.shared.fetchAccountInfo() {
            if let name = info.name, !name.isEmpty { active.accountName = name }
            if let avatar = info.avatarURL { active.accountAvatarURL = avatar }
            await InnerTubeClient.shared.setSession(active)
            self.session = active
        }
    }

    /// Refreshes YouTube avatar + account name and extracts YouTube Watch History & Liked Songs.
    /// When `forceRefreshRecommendations` is true (right after login or manual sync), immediately
    /// regenerates Spotify-style YouTube Music recommendation playlists & Home shelves.
    func syncAccountData(forceRefreshRecommendations: Bool = false) async {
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
            if forceRefreshRecommendations {
                await RecommendationEngine.shared.refreshNowFromHistory()
            } else {
                RecommendationEngine.shared.loadForAppLaunchIfNeeded(allowIfEmpty: true)
            }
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

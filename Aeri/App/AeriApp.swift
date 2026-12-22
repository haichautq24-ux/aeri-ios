import Observation
import SwiftUI

@Observable
@MainActor
final class SessionStore {
    static let shared = SessionStore()

    private(set) var session: SpotifySession?
    private(set) var isSyncingAccount: Bool = false
    private(set) var syncRevision: Int = 0
    private(set) var importedHistoryCount: Int = 0

    var isSignedIn: Bool {
        session?.hasValidAuth == true
    }

    init() {
        self.session = KeychainStore.loadSpotifySession()
    }

    func completeSignIn(session newSession: SpotifySession) async {
        await SpotifyClient.shared.setSession(newSession)
        self.session = newSession
        await syncAccountData()
        await RecommendationEngine.shared.loadFeaturedTrendingIfNeeded(force: true)
    }

    /// Refreshes Spotify profile (avatar + name + market) and imports Recently Played, Top Tracks & Liked Songs.
    func syncAccountData() async {
        guard var active = session, active.hasValidAuth else { return }
        isSyncingAccount = true
        defer { isSyncingAccount = false }

        async let profileTask = try? SpotifyClient.shared.fetchProfile()
        async let recentTask = try? SpotifyClient.shared.fetchRecentlyPlayed(limit: 50)
        async let topTask = try? SpotifyClient.shared.fetchTopTracks(timeRange: "short_term", limit: 30)
        async let likedTask = try? SpotifyClient.shared.fetchLikedSongs(limit: 50)

        if let profile = await profileTask {
            if let name = profile.name, !name.isEmpty {
                active.accountName = name
            }
            if let avatar = profile.avatarURL {
                active.accountAvatarURL = avatar
            }
            if let market = profile.market, !market.isEmpty {
                active.market = market
            }
            if let product = profile.product, !product.isEmpty {
                active.product = product
            }
            await SpotifyClient.shared.setSession(active)
            self.session = active
        }

        let recentTracks = await recentTask ?? []
        let topTracks = await topTask ?? []
        let remoteLiked = await likedTask ?? []
        let combinedHistory = RecommendationEngine.deduplicateTracks(recentTracks + topTracks)

        if !remoteLiked.isEmpty {
            AudioPlayerManager.shared.syncLikedTracks(remoteLiked)
        }
        if !combinedHistory.isEmpty || !remoteLiked.isEmpty {
            ListeningHistoryStore.shared.importAccountHistory(
                historyTracks: combinedHistory,
                likedTracks: remoteLiked
            )
            importedHistoryCount = combinedHistory.count
            // Rebuild recommendations when logging into Spotify so Spotify tracks & albums appear right away
            RecommendationEngine.shared.loadForAppLaunchIfNeeded(allowIfEmpty: true)
        }
        syncRevision += 1
    }

    func signOut() async {
        await SpotifyClient.shared.signOut()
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

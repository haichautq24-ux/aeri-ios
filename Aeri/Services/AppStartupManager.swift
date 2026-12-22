import Foundation
import Observation

/// Coordinates real app-boot work (local stores, recommendation seeding, Home feed preload,
/// trending charts, and optional Google account sync) and exposes live 0...1 launch progress
/// for `LaunchLoadingView`.
@Observable
@MainActor
final class AppStartupManager {
    static let shared = AppStartupManager()

    enum StartupMilestone: Hashable, CaseIterable {
        case localState
        case recommendations
        case homeFeed
        case trending
        case accountSync
    }

    private(set) var progress: Double = 0.04
    private(set) var isFinished: Bool = false
    private(set) var completedMilestones: Set<StartupMilestone> = []
    private(set) var preloadedHomeFeed: HomeFeed?

    private var hasStarted = false

    /// Pure progress calculator weighted by each real startup stage's cost.
    /// When signed out, `accountSync` is omitted from the denominator so active stages sum to 1.0.
    nonisolated static func computeProgress(
        completed: Set<StartupMilestone>,
        isSignedIn: Bool
    ) -> Double {
        let weights: [(StartupMilestone, Double)] = [
            (.localState, 0.16),
            (.recommendations, 0.18),
            (.homeFeed, 0.34),
            (.trending, 0.18),
            (.accountSync, isSignedIn ? 0.14 : 0.0)
        ]
        let total = weights.reduce(0.0) { $0 + $1.1 }
        guard total > 0 else { return 1.0 }
        let done = weights.reduce(0.0) { acc, entry in
            acc + (completed.contains(entry.0) ? entry.1 : 0.0)
        }
        return min(1.0, max(0.0, done / total))
    }

    /// Returns the Home feed preloaded during startup once so `HomeView` opens immediately
    /// without issuing a duplicate network request.
    func consumePreloadedHomeFeed() -> HomeFeed? {
        defer { preloadedHomeFeed = nil }
        return preloadedHomeFeed
    }

    func runStartup() async {
        guard !hasStarted else { return }
        hasStarted = true

        let startClock = ContinuousClock.now
        let isSignedIn = SessionStore.shared.isSignedIn

        // Stage 1: Touch local persistent stores (playback state, downloads, history, settings, network)
        _ = AudioPlayerManager.shared
        _ = DownloadManager.shared
        _ = ListeningHistoryStore.shared
        _ = SavedPlaylistsStore.shared
        _ = SearchHistoryStore.shared
        _ = NetworkMonitor.shared
        _ = SettingsStore.shared
        markCompleted(.localState, isSignedIn: isSignedIn)

        // Stage 2: Seed personalized mixes/shelves from local listening history
        RecommendationEngine.shared.loadForAppLaunchIfNeeded()
        markCompleted(.recommendations, isSignedIn: isSignedIn)

        // Stage 3: Execute real network boot work concurrently with a safety timeout so
        // slow/offline launches still transition cleanly into the app.
        let homeTask = Task { @MainActor in
            if isSignedIn, let feed = try? await SpotifyClient.shared.fetchHome(params: nil) {
                self.preloadedHomeFeed = feed
            } else if let feed = try? await InnerTubeClient.shared.fetchHome(params: nil) {
                self.preloadedHomeFeed = feed
            }
            self.markCompleted(.homeFeed, isSignedIn: isSignedIn)
        }

        let trendingTask = Task { @MainActor in
            await RecommendationEngine.shared.loadFeaturedTrendingIfNeeded()
            self.markCompleted(.trending, isSignedIn: isSignedIn)
        }

        let accountTask: Task<Void, Never>? = isSignedIn ? Task { @MainActor in
            await SessionStore.shared.syncAccountData()
            self.markCompleted(.accountSync, isSignedIn: isSignedIn)
        } : nil

        let workJoinTask = Task {
            await homeTask.value
            await trendingTask.value
            if let accountTask {
                await accountTask.value
            }
        }

        // Wait until real startup finishes or safety cap (5.5s) elapses
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await workJoinTask.value
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(5.5))
            }
            await group.next()
            group.cancelAll()
        }

        // Ensure smooth visual progression even if offline failed instantaneously
        let elapsed = ContinuousClock.now - startClock
        if elapsed < .milliseconds(650) {
            let remaining = Duration.milliseconds(650) - elapsed
            try? await Task.sleep(for: remaining)
        }

        progress = 1.0
        try? await Task.sleep(for: .milliseconds(260))
        isFinished = true
    }

    private func markCompleted(_ milestone: StartupMilestone, isSignedIn: Bool) {
        completedMilestones.insert(milestone)
        let computed = Self.computeProgress(completed: completedMilestones, isSignedIn: isSignedIn)
        progress = max(progress, computed)
    }
}

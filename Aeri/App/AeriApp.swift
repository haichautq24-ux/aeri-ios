import Observation
import SwiftUI

@Observable
@MainActor
final class SessionStore {
    static let shared = SessionStore()

    private(set) var session: GoogleSession?

    var isSignedIn: Bool {
        session?.hasAuthCookie == true
    }

    init() {
        self.session = KeychainStore.loadSession()
    }

    func completeSignIn(cookie: String) async {
        var newSession = GoogleSession(cookie: cookie)
        await InnerTubeClient.shared.setSession(newSession)
        if let info = try? await InnerTubeClient.shared.fetchAccountInfo() {
            newSession.accountName = info.name
            newSession.accountAvatarURL = info.avatarURL
            await InnerTubeClient.shared.setSession(newSession)
        }
        self.session = newSession
    }

    func signOut() async {
        await InnerTubeClient.shared.signOut()
        self.session = nil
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

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(player)
                .environment(downloads)
                .environment(sessionStore)
                .environment(settings)
                .environment(history)
                .environment(recommendations)
                .tint(settings.accentColor)
                .preferredColorScheme(.dark)
        }
    }
}

import Observation
import SwiftUI

enum AppTab: Hashable {
    case home
    case explore
    case library
    case search
}

@Observable
@MainActor
final class AppNavigationRouter {
    var selectedTab: AppTab = .home
    var homePath = NavigationPath()
    var explorePath = NavigationPath()
    var libraryPath = NavigationPath()
    var searchPath = NavigationPath()

    func open(_ target: BrowseTarget) {
        switch selectedTab {
        case .home:
            homePath.append(target)
        case .explore:
            explorePath.append(target)
        case .library:
            libraryPath.append(target)
        case .search:
            searchPath.append(target)
        }
    }
}

struct RootTabView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings
    @State private var showNowPlaying = false
    @State private var router = AppNavigationRouter()

    var body: some View {
        TabView(selection: $router.selectedTab) {
            Tab("Trang chủ", systemImage: "house.fill", value: AppTab.home) {
                NavigationStack(path: $router.homePath) {
                    HomeView()
                        .withBrowseDestinations()
                }
            }

            Tab("Khám phá", systemImage: "safari.fill", value: AppTab.explore) {
                NavigationStack(path: $router.explorePath) {
                    NewExploreView()
                        .withBrowseDestinations()
                }
            }

            Tab("Thư viện", systemImage: "music.note.list", value: AppTab.library) {
                NavigationStack(path: $router.libraryPath) {
                    LibraryView()
                        .withBrowseDestinations()
                }
            }

            Tab("Tìm kiếm", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                NavigationStack(path: $router.searchPath) {
                    SearchView()
                        .withBrowseDestinations()
                }
            }
        }
        .tint(settings.accentColor)
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayerView(showNowPlaying: $showNowPlaying)
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView { target in
                showNowPlaying = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(260))
                    router.open(target)
                }
            }
            .presentationDragIndicator(.hidden)
        }
    }
}

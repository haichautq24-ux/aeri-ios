import SwiftUI

struct RootTabView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings
    @State private var showNowPlaying = false

    var body: some View {
        TabView {
            Tab("Trang chủ", systemImage: "house.fill") {
                NavigationStack {
                    HomeView()
                        .withBrowseDestinations()
                }
            }

            Tab("Khám phá", systemImage: "safari.fill") {
                NavigationStack {
                    NewExploreView()
                        .withBrowseDestinations()
                }
            }

            Tab("Thư viện", systemImage: "music.note.list") {
                NavigationStack {
                    LibraryView()
                        .withBrowseDestinations()
                }
            }

            Tab("Tìm kiếm", systemImage: "magnifyingglass", role: .search) {
                NavigationStack {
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
            NowPlayingView()
                .presentationDragIndicator(.hidden)
        }
    }
}

import SwiftUI

struct RootTabView: View {
    @Environment(AudioPlayerManager.self) private var player
    @State private var showNowPlaying = false

    var body: some View {
        TabView {
            Tab("Home", systemImage: "house.fill") {
                NavigationStack {
                    HomeView()
                        .withBrowseDestinations()
                }
            }

            Tab("New", systemImage: "square.grid.2x2.fill") {
                NavigationStack {
                    NewExploreView()
                        .withBrowseDestinations()
                }
            }

            Tab("Library", systemImage: "square.stack.fill") {
                NavigationStack {
                    LibraryView()
                        .withBrowseDestinations()
                }
            }

            Tab("Search", systemImage: "magnifyingglass", role: .search) {
                NavigationStack {
                    SearchView()
                        .withBrowseDestinations()
                }
            }
        }
        .tint(Color.accentColor)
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

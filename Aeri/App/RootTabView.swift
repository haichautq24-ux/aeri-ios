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

            Tab("Library", systemImage: "music.note.list") {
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
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayerView(showNowPlaying: $showNowPlaying)
        }
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
                .presentationDragIndicator(.visible)
        }
    }
}

import SwiftUI

/// Portrait iPhone adaptation of Aeri's "Khám phá" screen:
/// Biểu đồ (Vietnam / Regional Charts), Đĩa nhạc mới, Dành cho bạn & Tâm trạng và khoảnh khắc (colored stripe cards).
struct NewExploreView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings
    @Environment(RecommendationEngine.self) private var recommendations
    @Environment(SessionStore.self) private var sessionStore

    @State private var charts: ChartsResult?
    @State private var newAlbums: [MediaCard] = []
    @State private var moodGroups: [MoodGroup] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    private let moodColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if isLoading && charts == nil && moodGroups.isEmpty {
                    ProgressView("Đang tải Khám phá...")
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                } else if let errorMessage, charts == nil && moodGroups.isEmpty {
                    ContentUnavailableView {
                        Label("Không tải được Khám phá", systemImage: "safari")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Thử lại") {
                            Task { await loadAll() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 40)
                } else {
                    // Danh sách phát nổi bật — ưu tiên Top Trending bài hát hiện nay (không chỉ riêng video)
                    let featuredMixes = recommendations.featuredTrendingPlaylists
                    let chartPlaylists = charts?.playlists ?? recommendations.chartPlaylists
                    if !featuredMixes.isEmpty || !chartPlaylists.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Danh sách phát nổi bật")
                                    .font(.title3.bold())
                                    .foregroundStyle(.white)
                                Text("Ưu tiên top bài hát thịnh hành hiện nay & bảng xếp hạng")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                            .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(featuredMixes) { mix in
                                        NavigationLink(value: BrowseTarget.autoPlaylist(id: mix.id)) {
                                            AutoPlaylistCardTile(playlist: mix, width: 156)
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    ForEach(chartPlaylists) { card in
                                        NavigationLink(value: card.target) {
                                            MediaCardTile(card: card, width: 152)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }

                    // Top Trending Audio Songs (expanded pool — prioritized ahead of video-only charts)
                    let combinedTrendingTracks = RecommendationEngine.deduplicateTracks(
                        recommendations.featuredTrendingTracks + (charts?.topTracks ?? [])
                    )
                    if !combinedTrendingTracks.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Top bài hát trending hiện nay")
                                        .font(.title3.bold())
                                        .foregroundStyle(.white)
                                    Text("\(combinedTrendingTracks.count) bài hát thịnh hành nổi bật")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.65))
                                }
                                Spacer()
                                Button {
                                    player.playQueue(combinedTrendingTracks, startAt: 0)
                                } label: {
                                    Text("Phát tất cả")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(.white.opacity(0.14), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal)

                            HorizontalTrackColumns(tracks: Array(combinedTrendingTracks.prefix(48)))
                        }
                    }

                    // Moods & Genres groups with left color stripes (Dành cho bạn, Tâm trạng và khoảnh khắc, Dòng nhạc)
                    ForEach(moodGroups) { group in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(group.title)
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal)

                            LazyVGrid(columns: moodColumns, spacing: 10) {
                                ForEach(Array(group.moods.enumerated()), id: \.element.id) { idx, mood in
                                    NavigationLink(value: BrowseTarget.mood(title: mood.title, params: mood.params)) {
                                        MoodStripeCard(mood: mood)
                                            .aeriArrive(index: idx, rise: 12)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    // Đĩa nhạc và đĩa đơn mới phát hành
                    if !newAlbums.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Đĩa nhạc & đĩa đơn mới")
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(newAlbums) { card in
                                        NavigationLink(value: card.target) {
                                            MediaCardTile(card: card, width: 146)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .aeriBackdrop()
        .navigationTitle("Khám phá")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AeriToolbarButtons()
            }
        }
        .refreshable {
            await loadAll()
        }
        .task(id: settings.contentLocale) {
            await loadAll()
        }
        .onChange(of: sessionStore.syncRevision) { _, _ in
            Task { await loadAll(forceTrending: true) }
        }
    }

    private func loadAll(forceTrending: Bool = false) async {
        isLoading = true
        errorMessage = nil
        let useSpotify = sessionStore.isSignedIn
        async let trendingTask: Void = recommendations.loadFeaturedTrendingIfNeeded(force: forceTrending)

        if useSpotify {
            async let c = SpotifyClient.shared.fetchCharts()
            async let m = SpotifyClient.shared.fetchMoodGroups()
            async let a = SpotifyClient.shared.fetchNewAlbums()

            await trendingTask
            charts = await c
            moodGroups = await m
            newAlbums = await a
        } else {
            async let c = try? InnerTubeClient.shared.fetchCharts()
            async let m = try? InnerTubeClient.shared.fetchMoodGroups()
            async let a = try? InnerTubeClient.shared.fetchNewAlbums()

            await trendingTask
            charts = await c
            moodGroups = await m ?? []
            newAlbums = await a ?? []
        }

        if charts == nil && moodGroups.isEmpty && newAlbums.isEmpty && recommendations.featuredTrendingPlaylists.isEmpty {
            errorMessage = useSpotify ? "Không thể kết nối Spotify." : "Không thể kết nối nguồn nhạc."
        }
        isLoading = false
    }
}

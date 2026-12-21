import SwiftUI

/// Portrait iPhone adaptation of Aeri's "Khám phá" screen:
/// Biểu đồ (Vietnam / Regional Charts), Đĩa nhạc mới, Dành cho bạn & Tâm trạng và khoảnh khắc (colored stripe cards).
struct NewExploreView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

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
                    // Biểu đồ (Charts playlists)
                    if let chartPlaylists = charts?.playlists, !chartPlaylists.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Biểu đồ")
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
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

                    // Top chart tracks if available
                    if let topTracks = charts?.topTracks, !topTracks.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text("Bài hát hàng đầu")
                                    .font(.title3.bold())
                                    .foregroundStyle(.white)
                                Spacer()
                                Button {
                                    player.playQueue(topTracks, startAt: 0)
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

                            HorizontalTrackColumns(tracks: topTracks)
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
    }

    private func loadAll() async {
        isLoading = true
        errorMessage = nil
        async let c = try? InnerTubeClient.shared.fetchCharts()
        async let m = try? InnerTubeClient.shared.fetchMoodGroups()
        async let a = try? InnerTubeClient.shared.fetchNewAlbums()

        charts = await c
        moodGroups = await m ?? []
        newAlbums = await a ?? []

        if charts == nil && moodGroups.isEmpty && newAlbums.isEmpty {
            errorMessage = "Không thể kết nối YouTube Music."
        }
        isLoading = false
    }
}

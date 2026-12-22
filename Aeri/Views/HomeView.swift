import SwiftUI

struct HomeView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings
    @Environment(ListeningHistoryStore.self) private var history
    @Environment(RecommendationEngine.self) private var recommendations
    @Environment(SessionStore.self) private var sessionStore
    @Environment(AppStartupManager.self) private var startup

    @State private var chips: [HomeChip] = []
    @State private var shelves: [MediaShelf] = []
    @State private var continuationToken: String?
    @State private var selectedParams: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                // Mood chips bar (Nạp năng lượng, Vui tươi, Thư giãn, Tập thể dục...)
                if !chips.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(chips) { chip in
                                Button {
                                    let nextParams = chip.isSelected ? nil : chip.params
                                    selectedParams = nextParams
                                    Task { await loadHome(params: nextParams) }
                                } label: {
                                    Text(chip.title)
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .foregroundStyle(chip.isSelected ? .black : .white)
                                        .background(
                                            chip.isSelected ? Color.white : Color.clear,
                                            in: Capsule()
                                        )
                                        .aeriLiquidGlass(
                                            in: Capsule(),
                                            tint: chip.isSelected ? .white.opacity(0.85) : nil,
                                            interactive: true
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                // 1. Personalized sections, Spotify-recommended Albums & Top Trending Featured Playlists
                if selectedParams == nil {
                    recentlyPlayedSection
                    featuredTrendingSection
                    recommendedAlbumsSection
                    autoGenreMixesSection
                    ForEach(Array(recommendations.personalizedShelves.enumerated()), id: \.element.id) { idx, pShelf in
                        personalizedTrackSection(pShelf)
                            .aeriArrive(index: idx, rise: 14)
                    }
                }

                // 2. Live YouTube Music Home shelves + continuation pages
                if isLoading && shelves.isEmpty {
                    ProgressView("Đang tải trang chủ...")
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else if let errorMessage, shelves.isEmpty {
                    ContentUnavailableView {
                        Label("Không tải được Trang chủ", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Thử lại") {
                            Task { await loadHome(params: selectedParams) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 30)
                } else {
                    ForEach(Array(shelves.enumerated()), id: \.element.id) { idx, shelf in
                        shelfSection(shelf)
                            .aeriArrive(index: min(idx, 6), rise: 16)
                            .onAppear {
                                if idx >= shelves.count - 2 {
                                    Task { await loadMoreShelvesIfNeeded() }
                                }
                            }
                    }

                    if isLoadingMore {
                        ProgressView()
                            .tint(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .aeriBackdrop()
        .navigationTitle("Trang chủ")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AeriToolbarButtons()
            }
        }
        .refreshable {
            await loadHome(params: selectedParams)
        }
        .task(id: settings.contentLocale) {
            recommendations.loadForAppLaunchIfNeeded()
            async let trendingTask: Void = recommendations.loadFeaturedTrendingIfNeeded()
            async let homeTask: Void = loadHome(params: selectedParams)
            await trendingTask
            await homeTask
        }
        .onChange(of: sessionStore.syncRevision) { _, _ in
            recommendations.loadForAppLaunchIfNeeded(allowIfEmpty: true)
            Task {
                await recommendations.loadFeaturedTrendingIfNeeded(force: true)
                await loadHome(params: selectedParams, forceRefresh: true)
            }
        }
    }

    @ViewBuilder
    private var recommendedAlbumsSection: some View {
        let alreadyInShelves = shelves.contains { $0.id == "sp-recommended-albums" }
        if !alreadyInShelves && !recommendations.recommendedAlbums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Đĩa nhạc đề xuất từ Spotify")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                    Text("Album & EP chọn lọc theo nghệ sĩ và gu nghe của bạn")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(recommendations.recommendedAlbums.enumerated()), id: \.element.id) { idx, card in
                            NavigationLink(value: card.target) {
                                MediaCardTile(card: card, width: 146)
                            }
                            .buttonStyle(.plain)
                            .aeriArrive(index: idx, rise: 14)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    // MARK: - Listening History & Personalized Mixes

    @ViewBuilder
    private var recentlyPlayedSection: some View {
        let items = Array(history.recentItems.prefix(12))
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nghe gần đây")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                        Text("Playlist hoặc bài hát bạn vừa nghe")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                }
                .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 13) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            Group {
                                switch item {
                                case let .track(track):
                                    Button {
                                        player.play(track: track)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ZStack(alignment: .bottomTrailing) {
                                                ArtworkImage(
                                                    url: track.highResArtworkURL ?? track.thumbnailURL,
                                                    size: 134,
                                                    cornerRadius: 12
                                                )
                                                .shadow(color: .black.opacity(0.24), radius: 8, y: 4)

                                                Image(systemName: "play.fill")
                                                    .font(.caption2.bold())
                                                    .foregroundStyle(.black)
                                                    .frame(width: 26, height: 26)
                                                    .background(.white.opacity(0.92), in: Circle())
                                                    .padding(8)
                                            }

                                            Text(track.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text(track.artistLine)
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.65))
                                                .lineLimit(1)
                                        }
                                        .frame(width: 134)
                                    }
                                    .buttonStyle(.plain)

                                case let .playlist(record):
                                    NavigationLink(value: record.browseTarget) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ZStack(alignment: .bottomLeading) {
                                                ArtworkImage(
                                                    url: record.highResArtworkURL,
                                                    size: 134,
                                                    cornerRadius: 12
                                                )
                                                .shadow(color: .black.opacity(0.24), radius: 8, y: 4)

                                                LinearGradient(
                                                    colors: [.clear, .black.opacity(0.72)],
                                                    startPoint: .center,
                                                    endPoint: .bottom
                                                )
                                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                                HStack(spacing: 4) {
                                                    Image(systemName: "music.note.list")
                                                        .font(.system(size: 9, weight: .bold))
                                                    Text(record.typeBadge)
                                                        .font(.system(size: 9, weight: .bold))
                                                }
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(.black.opacity(0.55), in: Capsule())
                                                .padding(8)
                                            }
                                            .frame(width: 134, height: 134)

                                            Text(record.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            Text(record.subtitle.isEmpty ? "\(record.tracks.count) bài hát" : record.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.65))
                                                .lineLimit(1)
                                        }
                                        .frame(width: 134)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .aeriArrive(index: idx, rise: 12)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    @ViewBuilder
    private var featuredTrendingSection: some View {
        let featuredPlaylists = recommendations.featuredTrendingPlaylists
        let trendingSongs = recommendations.featuredTrendingTracks

        if !featuredPlaylists.isEmpty || !trendingSongs.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if !featuredPlaylists.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Danh sách phát nổi bật")
                                    .font(.title3.bold())
                                    .foregroundStyle(.white)
                                Text("Ưu tiên các bài hát đang thuộc top trending hiện nay")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.65))
                            }
                            Spacer()
                        }
                        .padding(.horizontal)

                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(Array(featuredPlaylists.enumerated()), id: \.element.id) { idx, mix in
                                    NavigationLink(value: BrowseTarget.autoPlaylist(id: mix.id)) {
                                        AutoPlaylistCardTile(playlist: mix, width: 158)
                                    }
                                    .buttonStyle(.plain)
                                    .aeriArrive(index: idx, rise: 14)
                                }

                                ForEach(Array(recommendations.chartPlaylists.prefix(6).enumerated()), id: \.element.id) { idx, card in
                                    NavigationLink(value: card.target) {
                                        MediaCardTile(card: card, width: 158)
                                    }
                                    .buttonStyle(.plain)
                                    .aeriArrive(index: featuredPlaylists.count + idx, rise: 14)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }

                if !trendingSongs.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Top bài hát thịnh hành hiện nay")
                                    .font(.title3.bold())
                                    .foregroundStyle(.white)
                                Text("\(trendingSongs.count) bài hát đang dẫn đầu xu hướng")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                            Spacer()
                            Button {
                                player.playQueue(trendingSongs, startAt: 0)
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

                        HorizontalTrackColumns(tracks: Array(trendingSongs.prefix(36)))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var autoGenreMixesSection: some View {
        if !recommendations.autoPlaylists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mix dành riêng cho bạn")
                            .font(.title3.bold())
                            .foregroundStyle(.white)
                        Text("Tự động cập nhật mới mỗi lần mở lại ứng dụng")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.62))
                    }
                    Spacer()
                    if recommendations.isGenerating {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(recommendations.autoPlaylists.enumerated()), id: \.element.id) { idx, mix in
                            NavigationLink(value: BrowseTarget.autoPlaylist(id: mix.id)) {
                                AutoPlaylistCardTile(playlist: mix, width: 158)
                            }
                            .buttonStyle(.plain)
                            .aeriArrive(index: idx, rise: 14)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        } else if recommendations.isGenerating && !history.entries.isEmpty {
            HStack(spacing: 10) {
                ProgressView().tint(.white).controlSize(.small)
                Text("Đang tạo Mix đề xuất theo lịch sử nghe của bạn...")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal)
        }
    }

    private func personalizedTrackSection(_ shelf: PersonalizedTrackShelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shelf.title)
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let sub = shelf.subtitle {
                        Text(sub)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.62))
                    }
                }
                Spacer()
                Button {
                    player.playQueue(shelf.tracks, startAt: 0)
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

            HorizontalTrackColumns(tracks: shelf.tracks)
        }
    }

    // MARK: - Live YouTube Music Shelves

    @ViewBuilder
    private func shelfSection(_ shelf: MediaShelf) -> some View {
        let visibleTracks = settings.hideExplicit ? shelf.tracks.filter { !$0.isExplicit } : shelf.tracks

        if !shelf.cards.isEmpty || !visibleTracks.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center) {
                    Text(shelf.title)
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                    Spacer()
                    if !visibleTracks.isEmpty {
                        Button {
                            player.playQueue(visibleTracks, startAt: 0)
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
                }
                .padding(.horizontal)

                if !shelf.cards.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(Array(shelf.cards.enumerated()), id: \.element.id) { idx, card in
                                Group {
                                    switch card.target {
                                    case let .song(track):
                                        Button {
                                            player.play(track: track)
                                        } label: {
                                            MediaCardTile(card: card, width: 146)
                                        }
                                        .buttonStyle(.plain)
                                    case .album, .playlist, .artist, .mood, .autoPlaylist:
                                        NavigationLink(value: card.target) {
                                            MediaCardTile(card: card, width: 146)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .aeriArrive(index: idx, rise: 14)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if !visibleTracks.isEmpty {
                    HorizontalTrackColumns(tracks: visibleTracks)
                }
            }
        }
    }

    private func loadHome(params: String?, forceRefresh: Bool = false) async {
        if !forceRefresh, params == nil, shelves.isEmpty, let preloaded = startup.consumePreloadedHomeFeed() {
            chips = preloaded.chips
            shelves = preloaded.shelves
            continuationToken = preloaded.continuation
            isLoading = false
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let page: HomeFeed
            if sessionStore.isSignedIn {
                page = try await SpotifyClient.shared.fetchHome(params: params)
            } else {
                page = try await InnerTubeClient.shared.fetchHome(params: params)
            }
            chips = page.chips
            shelves = page.shelves
            continuationToken = page.continuation
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    private func loadMoreShelvesIfNeeded() async {
        guard !isLoadingMore, let token = continuationToken else { return }
        isLoadingMore = true
        if let more = try? await InnerTubeClient.shared.fetchHomeMore(continuation: token) {
            let offset = shelves.count
            let reindexed = more.shelves.enumerated().map { idx, s in
                MediaShelf(id: "more-\(offset + idx)-\(s.title)", title: s.title, cards: s.cards, tracks: s.tracks)
            }
            shelves.append(contentsOf: reindexed)
            continuationToken = more.continuation
        } else {
            continuationToken = nil
        }
        isLoadingMore = false
    }
}

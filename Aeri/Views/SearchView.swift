import SwiftUI

struct SearchView: View {
    enum FilterTab: String, CaseIterable, Identifiable {
        case all = "Tất cả"
        case songs = "Bài hát"
        case albums = "Đĩa nhạc"
        case artists = "Nghệ sĩ"
        case playlists = "Danh sách phát"

        var id: String { rawValue }
    }

    private struct QuickGenre: Identifiable {
        let id: String
        let title: String
        let query: String
        let color: Color
    }

    private let quickGenres: [QuickGenre] = [
        QuickGenre(id: "vpop", title: "V-Pop Thịnh Hành", query: "V-Pop thịnh hành", color: Color(red: 0.96, green: 0.22, blue: 0.34)),
        QuickGenre(id: "anime", title: "Anime & Game OST", query: "Persona OST anime soundtrack", color: Color(red: 0.20, green: 0.56, blue: 0.96)),
        QuickGenre(id: "chill", title: "Thư giãn & Chill", query: "Nhạc chill Việt Nam", color: Color(red: 0.14, green: 0.72, blue: 0.68)),
        QuickGenre(id: "rap", title: "Rap & Hip-Hop", query: "Rap Việt Hip-Hop", color: Color(red: 0.95, green: 0.52, blue: 0.14)),
        QuickGenre(id: "kpop", title: "K-Pop", query: "K-Pop hits", color: Color(red: 0.64, green: 0.30, blue: 0.95)),
        QuickGenre(id: "lofi", title: "Tập trung & Lo-Fi", query: "Lo-Fi beats study", color: Color(red: 0.36, green: 0.48, blue: 0.88)),
        QuickGenre(id: "ballad", title: "Ballad & Lãng mạn", query: "Nhạc ballad buồn lãng mạn", color: Color(red: 0.88, green: 0.28, blue: 0.56)),
        QuickGenre(id: "workout", title: "Tập thể dục", query: "Workout energy hits", color: Color(red: 0.20, green: 0.76, blue: 0.42))
    ]

    private let genreColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings
    @Environment(SearchHistoryStore.self) private var searchHistory
    @Environment(SessionStore.self) private var sessionStore

    @State private var query = ""
    @State private var selectedTab: FilterTab = .all
    @State private var results = SearchResults()
    @State private var suggestions = SearchSuggestionsResult()
    @State private var hasSubmittedFullSearch = false
    @State private var isSearching = false
    @State private var isLoadingSuggestions = false
    @State private var errorMessage: String?
    @State private var suggestionTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

                if hasSubmittedFullSearch && !results.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(FilterTab.allCases) { tab in
                                Button {
                                    selectedTab = tab
                                } label: {
                                    Text(tab.rawValue)
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .foregroundStyle(selectedTab == tab ? .black : .white)
                                        .background(
                                            selectedTab == tab ? Color.white : Color.white.opacity(0.14),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if isSearching {
                    ProgressView("Đang tìm kiếm...")
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 70)
                } else if let errorMessage, hasSubmittedFullSearch {
                    ContentUnavailableView("Tìm kiếm thất bại", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                        .padding(.top, 40)
                } else if trimmed.isEmpty {
                    recentSearchedSongsSection
                    browseQuickGrid
                } else if !hasSubmittedFullSearch {
                    liveSuggestionsContent
                } else if !results.isEmpty {
                    resultContent
                } else {
                    ContentUnavailableView(
                        "Không tìm thấy kết quả",
                        systemImage: "magnifyingglass",
                        description: Text("Thử từ khóa khác cho \"\(trimmed)\".")
                    )
                    .padding(.top, 50)
                }
            }
            .padding(.vertical, 12)
        }
        .aeriBackdrop()
        .navigationTitle("Tìm kiếm")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AeriToolbarButtons()
            }
        }
        .searchable(text: $query, prompt: "Gõ vài từ để nghe bài đề xuất ngay...")
        .onChange(of: query) { _, newValue in
            handleQueryTyped(newValue)
        }
        .onSubmit(of: .search) {
            Task { await performFullSearch() }
        }
    }

    // MARK: - Live Instant Song Suggestions (1-tap play while typing!)

    @ViewBuilder
    private var liveSuggestionsContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            if isLoadingSuggestions && suggestions.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().tint(.white).controlSize(.small)
                    Text("Đang tìm bài hát phù hợp...")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(.horizontal)
            }

            // Instant playable songs — tap to play immediately without finishing typing!
            if !suggestions.instantSongs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Bài hát đề xuất • Bấm để nghe ngay")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        if isLoadingSuggestions {
                            ProgressView().tint(.white).controlSize(.mini)
                        }
                    }
                    .padding(.horizontal)

                    VStack(spacing: 0) {
                        ForEach(Array(suggestions.instantSongs.enumerated()), id: \.element.id) { idx, track in
                            Button {
                                searchHistory.recordTappedSong(track)
                                player.playFromSearch(track: track)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 48, cornerRadius: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.title)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(player.currentTrack?.id == track.id ? settings.accentColor : .white)
                                            .lineLimit(1)
                                        Text(track.artistLine)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.68))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(settings.accentColor)
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if idx < suggestions.instantSongs.count - 1 {
                                Divider().background(.white.opacity(0.1)).padding(.leading, 72)
                            }
                        }
                    }
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal)
                }
            }

            // Direct artists / albums from YouTube suggestions
            if !suggestions.directCards.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Nghệ sĩ & Đĩa nhạc khớp nhanh")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal)

                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(suggestions.directCards) { card in
                                NavigationLink(value: card.target) {
                                    MediaCardTile(card: card, width: 128)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }

            // Query autocompletions
            if !suggestions.queries.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Gợi ý từ khóa")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal)

                    VStack(spacing: 0) {
                        ForEach(Array(suggestions.queries.prefix(6).enumerated()), id: \.offset) { idx, text in
                            Button {
                                query = text
                                Task { await performFullSearch(overrideQuery: text) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.6))
                                    Text(text)
                                        .font(.body)
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.left")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                                .padding(.vertical, 11)
                                .padding(.horizontal, 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if idx < min(suggestions.queries.count, 6) - 1 {
                                Divider().background(.white.opacity(0.1)).padding(.leading, 42)
                            }
                        }
                    }
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal)
                }
            }
        }
    }

    // MARK: - Recent Searched Songs (saved whenever user taps a song in Search)

    @ViewBuilder
    private var recentSearchedSongsSection: some View {
        if !searchHistory.recentTracks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Tìm kiếm gần đây")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Xóa tất cả") {
                        withAnimation(.easeOut(duration: 0.2)) {
                            searchHistory.clearAll()
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal)

                VStack(spacing: 0) {
                    ForEach(Array(searchHistory.recentTracks.prefix(10).enumerated()), id: \.element.id) { idx, track in
                        HStack(spacing: 12) {
                            Button {
                                searchHistory.recordTappedSong(track)
                                player.playFromSearch(track: track)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 46, cornerRadius: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(player.currentTrack?.id == track.id ? settings.accentColor : .white)
                                            .lineLimit(1)
                                        Text(track.artistLine)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.65))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    searchHistory.removeSong(id: track.id)
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.45))
                                    .frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 12)

                        if idx < min(searchHistory.recentTracks.count, 10) - 1 {
                            Divider().background(.white.opacity(0.1)).padding(.leading, 70)
                        }
                    }
                }
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal)
            }
        }
    }

    // MARK: - Quick Categories & Full Search Results

    private var browseQuickGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Khám phá nhanh")
                .font(.title3.bold())
                .foregroundStyle(.white)
                .padding(.horizontal)

            LazyVGrid(columns: genreColumns, spacing: 10) {
                ForEach(quickGenres) { genre in
                    Button {
                        query = genre.query
                        Task { await performFullSearch(overrideQuery: genre.query) }
                    } label: {
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(genre.color)
                                .frame(width: 5)
                            Text(genre.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 14)
                            Spacer(minLength: 4)
                        }
                        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                        .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
    }

    @ViewBuilder
    private var resultContent: some View {
        if selectedTab == .all, let top = results.topResult {
            VStack(alignment: .leading, spacing: 8) {
                Text("Kết quả hàng đầu")
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal)

                topResultRow(top)
                    .padding(.horizontal)
            }
        }

        let visibleSongs = settings.hideExplicit ? results.songs.filter { !$0.isExplicit } : results.songs
        if (selectedTab == .all || selectedTab == .songs) && !visibleSongs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bài hát")
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal)

                let list = selectedTab == .all ? Array(visibleSongs.prefix(6)) : visibleSongs
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(track: track) {
                            searchHistory.recordTappedSong(track)
                            player.playFromSearch(track: track)
                        }
                        if idx < list.count - 1 {
                            Divider().background(.white.opacity(0.1)).padding(.leading, 60)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }

        if (selectedTab == .all || selectedTab == .albums) && !results.albums.isEmpty {
            cardSection(title: "Đĩa nhạc", cards: results.albums)
        }

        if (selectedTab == .all || selectedTab == .artists) && !results.artists.isEmpty {
            cardSection(title: "Nghệ sĩ", cards: results.artists)
        }

        if (selectedTab == .all || selectedTab == .playlists) && !results.playlists.isEmpty {
            cardSection(title: "Danh sách phát", cards: results.playlists)
        }
    }

    @ViewBuilder
    private func topResultRow(_ card: MediaCard) -> some View {
        let content = HStack(spacing: 14) {
            ArtworkImage(url: card.highResArtworkURL ?? card.thumbnailURL, size: 62, cornerRadius: 10, isCircle: card.isRound)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !card.subtitle.isEmpty {
                    Text(card.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: isSong(card.target) ? "play.circle.fill" : "chevron.right")
                .font(.title2)
                .foregroundStyle(isSong(card.target) ? settings.accentColor : .white.opacity(0.6))
        }
        .padding(12)
        .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

        switch card.target {
        case let .song(track):
            Button {
                searchHistory.recordTappedSong(track)
                player.playFromSearch(track: track)
            } label: { content }
                .buttonStyle(.plain)
        case .album, .playlist, .artist, .mood, .autoPlaylist:
            NavigationLink(value: card.target) { content }
                .buttonStyle(.plain)
        }
    }

    private func isSong(_ target: BrowseTarget) -> Bool {
        if case .song = target { return true }
        return false
    }

    @ViewBuilder
    private func cardSection(title: String, cards: [MediaCard]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.bold())
                .foregroundStyle(.white)
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(cards) { card in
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

    // MARK: - Search & Live Suggestion Logic

    private func handleQueryTyped(_ newValue: String) {
        suggestionTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            suggestions = SearchSuggestionsResult()
            results = SearchResults()
            hasSubmittedFullSearch = false
            isLoadingSuggestions = false
            errorMessage = nil
            return
        }

        hasSubmittedFullSearch = false
        isLoadingSuggestions = true
        let hideExplicit = settings.hideExplicit

        suggestionTask = Task {
            // Short 220 ms debounce so suggestions pop in smoothly while typing
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }

            let capturedQuery = trimmed
            if sessionStore.isSignedIn {
                let spSugg = try? await SpotifyClient.shared.fetchSearchSuggestions(input: capturedQuery)
                guard !Task.isCancelled else { return }
                let songs = (spSugg?.songs ?? []).filter { !hideExplicit || !$0.isExplicit }
                suggestions = SearchSuggestionsResult(
                    queries: spSugg?.queries ?? [],
                    directCards: Array((spSugg?.cards ?? []).prefix(6)),
                    instantSongs: Array(songs.prefix(6))
                )
                isLoadingSuggestions = false
                return
            }

            async let suggPair = try? InnerTubeClient.shared.fetchSearchSuggestions(input: capturedQuery)
            async let quickSongs: [Track] = {
                guard capturedQuery.count >= 2 else { return [] }
                return (try? await InnerTubeClient.shared.searchSongsOnly(query: capturedQuery)) ?? []
            }()

            let resolvedSugg = await suggPair
            let resolvedSongs = await quickSongs
            guard !Task.isCancelled else { return }

            var directSongTracks: [Track] = []
            var nonSongCards: [MediaCard] = []
            for card in resolvedSugg?.cards ?? [] {
                if case let .song(t) = card.target {
                    directSongTracks.append(t)
                } else {
                    nonSongCards.append(card)
                }
            }

            let mergedSongs = RecommendationEngine.deduplicateTracks(directSongTracks + resolvedSongs)
                .filter { !hideExplicit || !$0.isExplicit }

            suggestions = SearchSuggestionsResult(
                queries: resolvedSugg?.queries ?? [],
                directCards: Array(nonSongCards.prefix(6)),
                instantSongs: Array(mergedSongs.prefix(6))
            )
            isLoadingSuggestions = false
        }
    }

    private func performFullSearch(overrideQuery: String? = nil) async {
        suggestionTask?.cancel()
        let trimmed = (overrideQuery ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        hasSubmittedFullSearch = true
        isLoadingSuggestions = false
        isSearching = true
        errorMessage = nil
        do {
            if sessionStore.isSignedIn {
                results = try await SpotifyClient.shared.search(query: trimmed)
            } else {
                results = try await InnerTubeClient.shared.search(query: trimmed)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }
}

import SwiftUI

struct SearchView: View {
    enum FilterTab: String, CaseIterable, Identifiable {
        case all = "Top Results"
        case songs = "Songs"
        case albums = "Albums"
        case artists = "Artists"
        case playlists = "Playlists"

        var id: String { rawValue }
    }

    private struct BrowseCategory: Identifiable {
        let id: String
        let title: String
        let query: String
        let colors: [Color]
    }

    private let categories: [BrowseCategory] = [
        BrowseCategory(id: "vpop", title: "V-Pop", query: "V-Pop hits", colors: [Color(red: 0.96, green: 0.16, blue: 0.28), Color(red: 0.99, green: 0.45, blue: 0.24)]),
        BrowseCategory(id: "pop", title: "Pop", query: "Pop hits", colors: [Color(red: 0.94, green: 0.22, blue: 0.56), Color(red: 0.58, green: 0.18, blue: 0.86)]),
        BrowseCategory(id: "chill", title: "Chill", query: "Chill vibes", colors: [Color(red: 0.11, green: 0.55, blue: 0.86), Color(red: 0.20, green: 0.78, blue: 0.75)]),
        BrowseCategory(id: "hiphop", title: "Hip-Hop", query: "Hip-Hop rap", colors: [Color(red: 0.86, green: 0.42, blue: 0.08), Color(red: 0.62, green: 0.14, blue: 0.18)]),
        BrowseCategory(id: "kpop", title: "K-Pop", query: "K-Pop top songs", colors: [Color(red: 0.50, green: 0.22, blue: 0.92), Color(red: 0.92, green: 0.25, blue: 0.52)]),
        BrowseCategory(id: "lofi", title: "Focus & Lo-Fi", query: "Lo-Fi beats study", colors: [Color(red: 0.16, green: 0.28, blue: 0.56), Color(red: 0.34, green: 0.46, blue: 0.78)]),
        BrowseCategory(id: "acoustic", title: "Acoustic", query: "Acoustic ballad", colors: [Color(red: 0.18, green: 0.64, blue: 0.44), Color(red: 0.10, green: 0.42, blue: 0.38)]),
        BrowseCategory(id: "workout", title: "Fitness", query: "Workout energy music", colors: [Color(red: 0.88, green: 0.14, blue: 0.22), Color(red: 0.44, green: 0.10, blue: 0.26)])
    ]

    private let categoryColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    @Environment(AudioPlayerManager.self) private var player

    @State private var query = ""
    @State private var selectedTab: FilterTab = .all
    @State private var results = SearchResults()
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !results.isEmpty {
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
                                        .foregroundStyle(selectedTab == tab ? .white : .primary)
                                        .background(
                                            selectedTab == tab ? Color.accentColor : Color.secondary.opacity(0.14),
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
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 70)
                } else if let errorMessage {
                    ContentUnavailableView("Search Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                        .padding(.top, 40)
                } else if results.isEmpty {
                    browseCategoriesGrid
                } else {
                    resultContent
                }
            }
            .padding(.vertical, 10)
        }
        .navigationTitle("Search")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AccountToolbarButton()
            }
        }
        .searchable(text: $query, prompt: "Artists, Songs, Lyrics, and More")
        .onChange(of: query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                results = SearchResults()
                errorMessage = nil
            }
        }
        .onSubmit(of: .search) {
            Task { await performSearch() }
        }
    }

    private var browseCategoriesGrid: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Browse Categories")
                .font(.title2.bold())
                .padding(.horizontal)

            LazyVGrid(columns: categoryColumns, spacing: 12) {
                ForEach(categories) { category in
                    Button {
                        query = category.query
                        Task { await performSearch() }
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            LinearGradient(
                                colors: category.colors,
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Text(category.title)
                                .font(.headline.bold())
                                .foregroundStyle(.white)
                                .padding(14)
                        }
                        .frame(height: 102)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                Text("Top Result")
                    .font(.title3.bold())
                    .padding(.horizontal)

                topResultRow(top)
                    .padding(.horizontal)
            }
        }

        if (selectedTab == .all || selectedTab == .songs) && !results.songs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Songs")
                    .font(.title3.bold())
                    .padding(.horizontal)

                let list = selectedTab == .all ? Array(results.songs.prefix(6)) : results.songs
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(track: track) {
                            player.play(track: track, inQueue: results.songs)
                        }
                        if idx < list.count - 1 {
                            Divider().padding(.leading, 60)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }

        if (selectedTab == .all || selectedTab == .albums) && !results.albums.isEmpty {
            cardSection(title: "Albums", cards: results.albums)
        }

        if (selectedTab == .all || selectedTab == .artists) && !results.artists.isEmpty {
            cardSection(title: "Artists", cards: results.artists)
        }

        if (selectedTab == .all || selectedTab == .playlists) && !results.playlists.isEmpty {
            cardSection(title: "Playlists", cards: results.playlists)
        }
    }

    @ViewBuilder
    private func topResultRow(_ card: MediaCard) -> some View {
        let content = HStack(spacing: 14) {
            ArtworkImage(url: card.highResArtworkURL ?? card.thumbnailURL, size: 64, cornerRadius: 10, isCircle: card.isRound)
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title)
                    .font(.headline)
                    .lineLimit(1)
                if !card.subtitle.isEmpty {
                    Text(card.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: isSong(card.target) ? "play.circle.fill" : "chevron.right")
                .font(.title2)
                .foregroundStyle(isSong(card.target) ? Color.accentColor : Color.secondary)
        }
        .padding(12)
        .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

        switch card.target {
        case let .song(track):
            Button { player.play(track: track) } label: { content }
                .buttonStyle(.plain)
        case .album, .playlist, .artist:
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
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(cards) { card in
                        NavigationLink(value: card.target) {
                            MediaCardTile(card: card, width: 150)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func performSearch() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        do {
            results = try await InnerTubeClient.shared.search(query: trimmed)
        } catch {
            errorMessage = error.localizedDescription
        }
        isSearching = false
    }
}

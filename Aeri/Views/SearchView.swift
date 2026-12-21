import SwiftUI

struct SearchView: View {
    enum FilterTab: String, CaseIterable, Identifiable {
        case all = "All"
        case songs = "Songs"
        case albums = "Albums"
        case artists = "Artists"
        case playlists = "Playlists"

        var id: String { rawValue }
    }

    @Environment(AudioPlayerManager.self) private var player

    @State private var query = ""
    @State private var selectedTab: FilterTab = .all
    @State private var results = SearchResults()
    @State private var isSearching = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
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
                                            selectedTab == tab ? Color.accentColor : Color.clear,
                                            in: Capsule()
                                        )
                                }
                                .glassEffect(.regular.interactive(), in: .capsule)
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if isSearching {
                    ProgressView("Searching...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 60)
                } else if let errorMessage {
                    ContentUnavailableView("Search Failed", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                        .padding(.top, 40)
                } else if results.isEmpty {
                    ContentUnavailableView(
                        "Search YouTube Music",
                        systemImage: "magnifyingglass",
                        description: Text("Find songs, albums, artists, and playlists.")
                    )
                    .padding(.top, 60)
                } else {
                    resultContent
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle("Search")
        .searchable(text: $query, prompt: "Songs, albums, artists, playlists")
        .onSubmit(of: .search) {
            Task { await performSearch() }
        }
    }

    @ViewBuilder
    private var resultContent: some View {
        if selectedTab == .all, let top = results.topResult {
            VStack(alignment: .leading, spacing: 10) {
                Text("Top Result")
                    .font(.headline)
                    .padding(.horizontal)

                topResultRow(top)
                    .padding(.horizontal)
            }
        }

        if (selectedTab == .all || selectedTab == .songs) && !results.songs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Songs")
                    .font(.headline)
                    .padding(.horizontal)

                let list = selectedTab == .all ? Array(results.songs.prefix(6)) : results.songs
                VStack(spacing: 10) {
                    ForEach(list) { track in
                        TrackRowView(track: track) {
                            player.play(track: track, inQueue: results.songs)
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
            ArtworkImage(url: card.highResArtworkURL ?? card.thumbnailURL, size: 68, cornerRadius: 12, isCircle: card.isRound)
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title)
                    .font(.headline)
                    .lineLimit(1)
                if !card.subtitle.isEmpty {
                    Text(card.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer()
            Image(systemName: isSong(card.target) ? "play.circle.fill" : "chevron.right")
                .font(.title2)
                .foregroundStyle(isSong(card.target) ? Color.accentColor : Color.secondary)
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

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
                .font(.headline)
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(cards) { card in
                        NavigationLink(value: card.target) {
                            MediaCardTile(card: card, width: 142)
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

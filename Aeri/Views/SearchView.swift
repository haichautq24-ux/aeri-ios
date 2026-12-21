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
                } else if let errorMessage {
                    ContentUnavailableView("Tìm kiếm thất bại", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                        .padding(.top, 40)
                } else if results.isEmpty {
                    browseQuickGrid
                } else {
                    resultContent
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
        .searchable(text: $query, prompt: "Tìm bài hát, album, nghệ sĩ...")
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
                        Task { await performSearch() }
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
                            player.play(track: track, inQueue: visibleSongs)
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
            Button { player.play(track: track) } label: { content }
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

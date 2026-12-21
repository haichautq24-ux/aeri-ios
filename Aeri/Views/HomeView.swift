import SwiftUI

struct HomeView: View {
    @Environment(AudioPlayerManager.self) private var player

    @State private var feed: HomeFeed?
    @State private var selectedParams: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if let chips = feed?.chips, !chips.isEmpty {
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
                                        .padding(.vertical, 7)
                                        .foregroundStyle(chip.isSelected ? .white : .primary)
                                        .background(
                                            chip.isSelected ? Color.accentColor : Color.secondary.opacity(0.14),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if isLoading && feed == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                } else if let errorMessage, feed == nil {
                    ContentUnavailableView {
                        Label("Unable to Load Home", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Try Again") {
                            Task { await loadHome(params: selectedParams) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 40)
                } else if let shelves = feed?.shelves {
                    let firstCardShelfId = shelves.first(where: { !$0.cards.isEmpty })?.id
                    ForEach(shelves) { shelf in
                        if shelf.id == firstCardShelfId {
                            editorialHeroSection(shelf)
                        } else {
                            standardShelfSection(shelf)
                        }
                    }
                }
            }
            .padding(.vertical, 10)
        }
        .navigationTitle("Home")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AccountToolbarButton()
            }
        }
        .refreshable {
            await loadHome(params: selectedParams)
        }
        .task {
            if feed == nil {
                await loadHome(params: nil)
            }
        }
    }

    /// Apple Music's signature "Top Picks for You" large vertical editorial shelf.
    @ViewBuilder
    private func editorialHeroSection(_ shelf: MediaShelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(shelf.title)
                .font(.title2.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(shelf.cards) { card in
                        switch card.target {
                        case let .song(track):
                            Button {
                                player.play(track: track)
                            } label: {
                                EditorialHeroCard(card: card, eyebrow: "Featured")
                            }
                            .buttonStyle(.plain)
                        case .album, .playlist, .artist:
                            NavigationLink(value: card.target) {
                                EditorialHeroCard(card: card, eyebrow: eyebrowLabel(for: card.target))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private func standardShelfSection(_ shelf: MediaShelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                Text(shelf.title)
                    .font(.title2.bold())
                Image(systemName: "chevron.right")
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            if !shelf.cards.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(shelf.cards) { card in
                            switch card.target {
                            case let .song(track):
                                Button {
                                    player.play(track: track)
                                } label: {
                                    MediaCardTile(card: card, width: 158)
                                }
                                .buttonStyle(.plain)
                            case .album, .playlist, .artist:
                                NavigationLink(value: card.target) {
                                    MediaCardTile(card: card, width: 158)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }

            if !shelf.tracks.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(shelf.tracks.enumerated()), id: \.element.id) { idx, track in
                        TrackRowView(track: track) {
                            player.play(track: track, inQueue: shelf.tracks)
                        }
                        if idx < shelf.tracks.count - 1 {
                            Divider().padding(.leading, 60)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func eyebrowLabel(for target: BrowseTarget) -> String {
        switch target {
        case .album: return "Album"
        case .playlist: return "Made for You"
        case .artist: return "Artist"
        case .song: return "Top Pick"
        }
    }

    private func loadHome(params: String?) async {
        isLoading = true
        errorMessage = nil
        do {
            feed = try await InnerTubeClient.shared.fetchHome(params: params)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

import SwiftUI

/// Mirrors Apple Music's "New" tab (new releases, charts, and trending shelves from YouTube Music Explore).
struct NewExploreView: View {
    @Environment(AudioPlayerManager.self) private var player

    @State private var feed: HomeFeed?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if isLoading && feed == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                } else if let errorMessage, feed == nil {
                    ContentUnavailableView {
                        Label("Unable to Load New Music", systemImage: "sparkles")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Try Again") {
                            Task { await loadExplore() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 40)
                } else if let shelves = feed?.shelves {
                    let firstCardShelfId = shelves.first(where: { !$0.cards.isEmpty })?.id
                    ForEach(shelves) { shelf in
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
                                    LazyHStack(alignment: .top, spacing: 14) {
                                        ForEach(shelf.cards) { card in
                                            switch card.target {
                                            case let .song(track):
                                                Button {
                                                    player.play(track: track)
                                                } label: {
                                                    if shelf.id == firstCardShelfId {
                                                        EditorialHeroCard(card: card, eyebrow: "New Release")
                                                    } else {
                                                        MediaCardTile(card: card, width: 158)
                                                    }
                                                }
                                                .buttonStyle(.plain)
                                            case .album, .playlist, .artist:
                                                NavigationLink(value: card.target) {
                                                    if shelf.id == firstCardShelfId {
                                                        EditorialHeroCard(card: card, eyebrow: "New Release")
                                                    } else {
                                                        MediaCardTile(card: card, width: 158)
                                                    }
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
                }
            }
            .padding(.vertical, 10)
        }
        .navigationTitle("New")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AccountToolbarButton()
            }
        }
        .refreshable {
            await loadExplore()
        }
        .task {
            if feed == nil {
                await loadExplore()
            }
        }
    }

    private func loadExplore() async {
        isLoading = true
        errorMessage = nil
        do {
            feed = try await InnerTubeClient.shared.fetchExplore()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

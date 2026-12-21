import SwiftUI

struct HomeView: View {
    @Environment(AudioPlayerManager.self) private var player

    @State private var feed: HomeFeed?
    @State private var selectedParams: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if let chips = feed?.chips, !chips.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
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
                                        .foregroundStyle(chip.isSelected ? .white : .primary)
                                        .background(
                                            chip.isSelected ? Color.accentColor : Color.clear,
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

                if isLoading && feed == nil {
                    ProgressView("Loading YouTube Music...")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                } else if let errorMessage, feed == nil {
                    ContentUnavailableView {
                        Label("Unable to Load Feed", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Retry") {
                            Task { await loadHome(params: selectedParams) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 40)
                } else if let shelves = feed?.shelves {
                    ForEach(shelves) { shelf in
                        shelfSection(shelf)
                    }
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle("Aeri")
        .refreshable {
            await loadHome(params: selectedParams)
        }
        .task {
            if feed == nil {
                await loadHome(params: nil)
            }
        }
    }

    @ViewBuilder
    private func shelfSection(_ shelf: MediaShelf) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(shelf.title)
                .font(.title3.bold())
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
                                    MediaCardTile(card: card)
                                }
                                .buttonStyle(.plain)
                            case .album, .playlist, .artist:
                                NavigationLink(value: card.target) {
                                    MediaCardTile(card: card)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
            }

            if !shelf.tracks.isEmpty {
                VStack(spacing: 10) {
                    ForEach(shelf.tracks) { track in
                        TrackRowView(track: track) {
                            player.play(track: track, inQueue: shelf.tracks)
                        }
                    }
                }
                .padding(.horizontal)
            }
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

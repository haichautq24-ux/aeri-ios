import SwiftUI

struct HomeView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    @State private var feed: HomeFeed?
    @State private var selectedParams: String?
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                // Mood chips bar (Nạp năng lượng, Vui tươi, Thư giãn, Tập thể dục...)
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
                                        .padding(.vertical, 8)
                                        .foregroundStyle(chip.isSelected ? .black : .white)
                                        .background(
                                            chip.isSelected ? Color.white : Color.white.opacity(0.13),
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
                    ProgressView("Đang tải trang chủ...")
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 90)
                } else if let errorMessage, feed == nil {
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
                    .padding(.top, 40)
                } else if let shelves = feed?.shelves {
                    ForEach(Array(shelves.enumerated()), id: \.element.id) { idx, shelf in
                        shelfSection(shelf)
                            .aeriArrive(index: idx, rise: 18)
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
            await loadHome(params: selectedParams)
        }
    }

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
                                    case .album, .playlist, .artist, .mood:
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

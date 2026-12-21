import SwiftUI

struct CollectionDetailView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads

    let id: String
    let isAlbum: Bool

    @State private var detail: CollectionDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if isLoading && detail == nil {
                ProgressView("Loading...")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 100)
            } else if let errorMessage, detail == nil {
                ContentUnavailableView("Failed to Load", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                    .padding(.top, 60)
            } else if let detail {
                VStack(spacing: 20) {
                    VStack(spacing: 12) {
                        ArtworkImage(url: detail.highResArtworkURL ?? detail.thumbnailURL, size: 220, cornerRadius: 18)
                            .shadow(color: .black.opacity(0.24), radius: 18, y: 10)

                        Text(detail.title)
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)

                        if !detail.subtitle.isEmpty {
                            Text(detail.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }

                        if !detail.tracks.isEmpty {
                            HStack(spacing: 12) {
                                Button {
                                    player.playQueue(detail.tracks, startAt: 0, shuffle: false)
                                } label: {
                                    Label("Play", systemImage: "play.fill")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .buttonStyle(.borderedProminent)

                                Button {
                                    player.playQueue(detail.tracks, startAt: 0, shuffle: true)
                                } label: {
                                    Label("Shuffle", systemImage: "shuffle")
                                        .font(.headline)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                                .buttonStyle(.bordered)
                            }
                            .padding(.horizontal)

                            Button {
                                Task {
                                    for track in detail.tracks {
                                        await downloads.download(track: track)
                                    }
                                }
                            } label: {
                                Label("Download All (.m4a)", systemImage: "arrow.down.circle")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                            }
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 8)

                    LazyVStack(spacing: 12) {
                        ForEach(Array(detail.tracks.enumerated()), id: \.element.id) { index, track in
                            TrackRowView(track: track) {
                                player.playQueue(detail.tracks, startAt: index)
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.bottom, 24)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadDetail()
        }
    }

    private func loadDetail() async {
        isLoading = true
        errorMessage = nil
        do {
            detail = try await InnerTubeClient.shared.fetchCollection(id: id, isAlbum: isAlbum)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

struct ArtistDetailView: View {
    @Environment(AudioPlayerManager.self) private var player

    let id: String

    @State private var artist: ArtistDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if isLoading && artist == nil {
                ProgressView("Loading artist...")
                    .frame(maxWidth: .infinity)
                    .padding(.top, 100)
            } else if let errorMessage, artist == nil {
                ContentUnavailableView("Failed to Load Artist", systemImage: "person.slash", description: Text(errorMessage))
                    .padding(.top, 60)
            } else if let artist {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(spacing: 12) {
                        ArtworkImage(url: artist.highResArtworkURL ?? artist.thumbnailURL, size: 170, isCircle: true)
                            .shadow(color: .black.opacity(0.22), radius: 14, y: 8)

                        Text(artist.name)
                            .font(.title.bold())
                            .multilineTextAlignment(.center)

                        if let subs = artist.subscribers, !subs.isEmpty {
                            Text(subs)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        if !artist.topSongs.isEmpty {
                            Button {
                                player.playQueue(artist.topSongs, startAt: 0)
                            } label: {
                                Label("Play Top Songs", systemImage: "play.fill")
                                    .font(.headline)
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    if !artist.topSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Top Songs")
                                .font(.title3.bold())
                                .padding(.horizontal)

                            VStack(spacing: 10) {
                                ForEach(Array(artist.topSongs.enumerated()), id: \.element.id) { idx, track in
                                    TrackRowView(track: track) {
                                        player.playQueue(artist.topSongs, startAt: idx)
                                    }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    ForEach(artist.shelves) { shelf in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(shelf.title)
                                .font(.title3.bold())
                                .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 14) {
                                    ForEach(shelf.cards) { card in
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

                    if let desc = artist.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("About")
                                .font(.title3.bold())
                            Text(desc)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(6)
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            errorMessage = nil
            do {
                artist = try await InnerTubeClient.shared.fetchArtist(id: id)
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}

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
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 110)
            } else if let errorMessage, detail == nil {
                ContentUnavailableView("Failed to Load", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                    .padding(.top, 60)
            } else if let detail {
                VStack(spacing: 18) {
                    // Apple Music Album / Playlist Hero Header
                    VStack(spacing: 12) {
                        ArtworkImage(url: detail.highResArtworkURL ?? detail.thumbnailURL, size: 248, cornerRadius: 12)
                            .shadow(color: .black.opacity(0.24), radius: 18, y: 10)

                        VStack(spacing: 4) {
                            Text(detail.title)
                                .font(.title2.bold())
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)

                            if !detail.subtitle.isEmpty {
                                Text(detail.subtitle)
                                    .font(.headline.weight(.regular))
                                    .foregroundStyle(Color.accentColor)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal)
                            }
                        }

                        if !detail.tracks.isEmpty {
                            // Iconic Apple Music side-by-side Play & Shuffle buttons
                            HStack(spacing: 14) {
                                Button {
                                    player.playQueue(detail.tracks, startAt: 0, shuffle: false)
                                } label: {
                                    Label("Play", systemImage: "play.fill")
                                        .font(.headline)
                                        .foregroundStyle(Color.accentColor)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 13)
                                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    player.playQueue(detail.tracks, startAt: 0, shuffle: true)
                                } label: {
                                    Label("Shuffle", systemImage: "shuffle")
                                        .font(.headline)
                                        .foregroundStyle(Color.accentColor)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 13)
                                        .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal)
                            .padding(.top, 4)
                        }

                        if let desc = detail.description, !desc.isEmpty {
                            Text(desc)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                        }
                    }
                    .padding(.top, 4)

                    // Track list with hairline separators (numbered for albums like Apple Music)
                    LazyVStack(spacing: 0) {
                        Divider().padding(.leading, isAlbum ? 36 : 60)
                        ForEach(Array(detail.tracks.enumerated()), id: \.element.id) { index, track in
                            TrackRowView(track: track, trackNumber: isAlbum ? index + 1 : nil) {
                                player.playQueue(detail.tracks, startAt: index)
                            }
                            Divider().padding(.leading, isAlbum ? 36 : 60)
                        }
                    }
                    .padding(.horizontal)

                    if !detail.tracks.isEmpty {
                        let totalSeconds = detail.tracks.compactMap(\.durationSeconds).reduce(0, +)
                        let mins = max(1, totalSeconds / 60)
                        Text("\(detail.tracks.count) songs\(totalSeconds > 0 ? ", \(mins) minutes" : "")")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)
                            .padding(.top, 2)
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let detail, !detail.tracks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            for track in detail.tracks {
                                await downloads.download(track: track)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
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
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 110)
            } else if let errorMessage, artist == nil {
                ContentUnavailableView("Failed to Load Artist", systemImage: "person.slash", description: Text(errorMessage))
                    .padding(.top, 60)
            } else if let artist {
                VStack(alignment: .leading, spacing: 26) {
                    // Apple Music full-width editorial artist banner with bottom name + pink-red play circle
                    ZStack(alignment: .bottom) {
                        AsyncImage(url: artist.highResArtworkURL ?? artist.thumbnailURL) { phase in
                            switch phase {
                            case let .success(image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            default:
                                LinearGradient(
                                    colors: [Color.accentColor.opacity(0.6), Color.black],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 310)
                        .clipped()

                        LinearGradient(
                            colors: [.clear, .black.opacity(0.3), .black.opacity(0.85)],
                            startPoint: .center,
                            endPoint: .bottom
                        )

                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(artist.name)
                                    .font(.largeTitle.bold())
                                    .foregroundStyle(.white)
                                if let subs = artist.subscribers, !subs.isEmpty {
                                    Text(subs)
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                            Spacer()
                            if !artist.topSongs.isEmpty {
                                Button {
                                    player.playQueue(artist.topSongs, startAt: 0)
                                } label: {
                                    Image(systemName: "play.fill")
                                        .font(.title3.bold())
                                        .foregroundStyle(.white)
                                        .frame(width: 48, height: 48)
                                        .background(Color.accentColor, in: Circle())
                                        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(20)
                    }

                    if !artist.topSongs.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Top Songs")
                                .font(.title2.bold())
                                .padding(.horizontal)

                            VStack(spacing: 0) {
                                ForEach(Array(artist.topSongs.enumerated()), id: \.element.id) { idx, track in
                                    TrackRowView(track: track) {
                                        player.playQueue(artist.topSongs, startAt: idx)
                                    }
                                    if idx < artist.topSongs.count - 1 {
                                        Divider().padding(.leading, 60)
                                    }
                                }
                            }
                            .padding(.horizontal)
                        }
                    }

                    ForEach(artist.shelves) { shelf in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(shelf.title)
                                .font(.title2.bold())
                                .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(shelf.cards) { card in
                                        NavigationLink(value: card.target) {
                                            MediaCardTile(card: card, width: 156)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }

                    if let desc = artist.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("About \(artist.name)")
                                .font(.title3.bold())
                            Text(desc)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(6)
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.bottom, 28)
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

import SwiftUI

struct LibraryView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(SessionStore.self) private var sessionStore

    @State private var showLoginSheet = false
    @State private var playlists: [MediaCard] = []
    @State private var albums: [MediaCard] = []
    @State private var artists: [MediaCard] = []
    @State private var isLoading = false

    private let gridColumns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                // Apple Music-style top category rows with pink-red icons
                VStack(spacing: 0) {
                    if sessionStore.isSignedIn {
                        NavigationLink {
                            LibraryCardCollectionView(title: "Playlists", cards: playlists)
                        } label: {
                            categoryRow(title: "Playlists", systemImage: "music.note.list", count: playlists.count)
                        }
                        Divider().padding(.leading, 52)

                        NavigationLink {
                            LibraryCardCollectionView(title: "Artists", cards: artists)
                        } label: {
                            categoryRow(title: "Artists", systemImage: "music.mic", count: artists.count)
                        }
                        Divider().padding(.leading, 52)

                        NavigationLink {
                            LibraryCardCollectionView(title: "Albums", cards: albums)
                        } label: {
                            categoryRow(title: "Albums", systemImage: "square.stack", count: albums.count)
                        }
                        Divider().padding(.leading, 52)

                        NavigationLink(value: BrowseTarget.playlist(id: "VLLM")) {
                            categoryRow(title: "Favorite Songs", systemImage: "star.fill", count: nil)
                        }
                        Divider().padding(.leading, 52)
                    }

                    NavigationLink {
                        DownloadedTracksView()
                    } label: {
                        categoryRow(title: "Downloaded", systemImage: "arrow.down.circle", count: downloads.downloads.count)
                    }
                    Divider().padding(.leading, 52)
                }
                .padding(.horizontal)

                if !sessionStore.isSignedIn {
                    signInPromptCard
                        .padding(.horizontal)
                }

                // Apple Music "Recently Added" 2-column grid
                let recentCards = Array((albums + playlists).prefix(12))
                if !recentCards.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Recently Added")
                            .font(.title2.bold())
                            .padding(.horizontal)

                        LazyVGrid(columns: gridColumns, spacing: 18) {
                            ForEach(recentCards) { card in
                                NavigationLink(value: card.target) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        GeometryReader { geo in
                                            ArtworkImage(
                                                url: card.highResArtworkURL ?? card.thumbnailURL,
                                                size: geo.size.width,
                                                cornerRadius: 10,
                                                isCircle: card.isRound
                                            )
                                        }
                                        .aspectRatio(1, contentMode: .fit)

                                        Text(card.title)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if !card.subtitle.isEmpty {
                                            Text(card.subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                } else if !downloads.downloads.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Recently Downloaded")
                            .font(.title2.bold())
                            .padding(.horizontal)

                        LazyVGrid(columns: gridColumns, spacing: 18) {
                            ForEach(downloads.downloads.prefix(10)) { item in
                                Button {
                                    player.play(track: item.track, inQueue: downloads.downloads.map(\.track))
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        GeometryReader { geo in
                                            ArtworkImage(
                                                url: item.track.highResArtworkURL ?? item.track.thumbnailURL,
                                                size: geo.size.width,
                                                cornerRadius: 10
                                            )
                                        }
                                        .aspectRatio(1, contentMode: .fit)

                                        Text(item.track.title)
                                            .font(.subheadline)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(item.track.artistLine)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                } else if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 30)
                }
            }
            .padding(.vertical, 8)
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AccountToolbarButton()
            }
        }
        .refreshable {
            await loadLibrary()
        }
        .sheet(isPresented: $showLoginSheet) {
            GoogleLoginView { cookie in
                showLoginSheet = false
                Task {
                    await sessionStore.completeSignIn(cookie: cookie)
                    await loadLibrary()
                }
            }
        }
        .task(id: sessionStore.isSignedIn) {
            if sessionStore.isSignedIn {
                await loadLibrary()
            } else {
                playlists = []
                albums = []
                artists = []
            }
        }
    }

    private func categoryRow(title: String, systemImage: String, count: Int?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)

            Text(title)
                .font(.title3)
                .foregroundStyle(.primary)

            Spacer()

            if let count, count > 0 {
                Text("\(count)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var signInPromptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sync Your YouTube Music Library")
                .font(.headline)
            Text("Sign in with Google to see your Playlists, Artists, Albums, and Favorite Songs here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                showLoginSheet = true
            } label: {
                Text("Sign In")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentColor)
        }
        .padding(16)
        .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func loadLibrary() async {
        guard sessionStore.isSignedIn else { return }
        isLoading = true
        async let p = try? InnerTubeClient.shared.fetchSavedPlaylists()
        async let a = try? InnerTubeClient.shared.fetchSavedAlbums()
        async let ar = try? InnerTubeClient.shared.fetchSubscribedArtists()

        playlists = await p ?? []
        albums = await a ?? []
        artists = await ar ?? []
        isLoading = false
    }
}

private struct LibraryCardCollectionView: View {
    let title: String
    let cards: [MediaCard]

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            if cards.isEmpty {
                ContentUnavailableView("No \(title)", systemImage: "music.note.list")
                    .padding(.top, 80)
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(cards) { card in
                        NavigationLink(value: card.target) {
                            VStack(alignment: card.isRound ? .center : .leading, spacing: 6) {
                                GeometryReader { geo in
                                    ArtworkImage(
                                        url: card.highResArtworkURL ?? card.thumbnailURL,
                                        size: geo.size.width,
                                        cornerRadius: 10,
                                        isCircle: card.isRound
                                    )
                                }
                                .aspectRatio(1, contentMode: .fit)

                                Text(card.title)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if !card.subtitle.isEmpty {
                                    Text(card.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        }
        .navigationTitle(title)
    }
}

private struct DownloadedTracksView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads

    var body: some View {
        List {
            if !downloads.downloads.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Button {
                            player.playQueue(downloads.downloads.map(\.track), startAt: 0, shuffle: false)
                        } label: {
                            Label("Play", systemImage: "play.fill")
                                .font(.headline)
                                .foregroundStyle(Color.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        Button {
                            player.playQueue(downloads.downloads.map(\.track), startAt: 0, shuffle: true)
                        } label: {
                            Label("Shuffle", systemImage: "shuffle")
                                .font(.headline)
                                .foregroundStyle(Color.accentColor)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    .listRowBackground(Color.clear)
                }

                Section {
                    ForEach(downloads.downloads) { entry in
                        TrackRowView(track: entry.track) {
                            player.play(track: entry.track, inQueue: downloads.downloads.map(\.track))
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                downloads.removeDownload(videoId: entry.track.id)
                            }
                        }
                    }
                } footer: {
                    Text("\(downloads.downloads.count) songs • \(ByteCountFormatter.string(fromByteCount: downloads.totalStorageBytes, countStyle: .file))")
                }
            } else {
                ContentUnavailableView(
                    "No Downloaded Music",
                    systemImage: "arrow.down.circle",
                    description: Text("Music you download (.m4a) will appear here for offline listening.")
                )
            }
        }
        .listStyle(.plain)
        .navigationTitle("Downloaded")
    }
}

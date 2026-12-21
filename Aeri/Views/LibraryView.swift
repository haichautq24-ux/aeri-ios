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
    @State private var errorMessage: String?

    var body: some View {
        List {
            accountSection
            offlineDownloadsSection

            if sessionStore.isSignedIn {
                Section("YouTube Music") {
                    NavigationLink(value: BrowseTarget.playlist(id: "VLLM")) {
                        Label("Liked Songs", systemImage: "heart.fill")
                            .foregroundStyle(.pink)
                    }
                }

                if isLoading && playlists.isEmpty && albums.isEmpty {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView("Loading library...")
                            Spacer()
                        }
                    }
                } else if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if !playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(playlists) { card in
                            NavigationLink(value: card.target) {
                                libraryCardRow(card)
                            }
                        }
                    }
                }

                if !albums.isEmpty {
                    Section("Albums") {
                        ForEach(albums) { card in
                            NavigationLink(value: card.target) {
                                libraryCardRow(card)
                            }
                        }
                    }
                }

                if !artists.isEmpty {
                    Section("Artists") {
                        ForEach(artists) { card in
                            NavigationLink(value: card.target) {
                                libraryCardRow(card)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Library")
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

    private var accountSection: some View {
        Section {
            if sessionStore.isSignedIn {
                HStack(spacing: 12) {
                    ArtworkImage(url: sessionStore.session?.accountAvatarURL, size: 46, isCircle: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sessionStore.session?.accountName ?? "Google Account")
                            .font(.headline)
                        Text("Signed in to YouTube Music")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Sign Out", role: .destructive) {
                        Task { await sessionStore.signOut() }
                    }
                    .font(.subheadline)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Sign in with Google")
                        .font(.headline)
                    Text("Access your Liked Songs, saved playlists, albums, and subscribed artists. Browsing, search, playback, and offline downloads work without signing in.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        showLoginSheet = true
                    } label: {
                        Label("Sign In to YouTube Music", systemImage: "person.crop.circle.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var offlineDownloadsSection: some View {
        Section {
            if downloads.downloads.isEmpty {
                Label("No offline songs yet. Tap ••• on any song to download (.m4a).", systemImage: "arrow.down.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Button {
                        let tracks = downloads.downloads.map(\.track)
                        player.playQueue(tracks, startAt: 0)
                    } label: {
                        Label("Play All (\(downloads.downloads.count))", systemImage: "play.fill")
                    }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: downloads.totalStorageBytes, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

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
            }
        } header: {
            Text("Offline Downloads")
        }
    }

    private func libraryCardRow(_ card: MediaCard) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: card.highResArtworkURL ?? card.thumbnailURL, size: 48, cornerRadius: 8, isCircle: card.isRound)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title)
                    .font(.body)
                    .lineLimit(1)
                if !card.subtitle.isEmpty {
                    Text(card.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func loadLibrary() async {
        guard sessionStore.isSignedIn else { return }
        isLoading = true
        errorMessage = nil
        async let p = try? InnerTubeClient.shared.fetchSavedPlaylists()
        async let a = try? InnerTubeClient.shared.fetchSavedAlbums()
        async let ar = try? InnerTubeClient.shared.fetchSubscribedArtists()

        playlists = await p ?? []
        albums = await a ?? []
        artists = await ar ?? []
        if playlists.isEmpty && albums.isEmpty && artists.isEmpty {
            errorMessage = "Could not fetch library items. Pull to refresh or sign in again."
        }
        isLoading = false
    }
}

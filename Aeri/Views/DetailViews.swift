import SwiftUI

struct CollectionDetailView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(SettingsStore.self) private var settings
    @Environment(SavedPlaylistsStore.self) private var savedPlaylists

    let id: String
    let isAlbum: Bool

    @State private var detail: CollectionDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private func makeRecord(from detail: CollectionDetail) -> SavedPlaylistRecord {
        SavedPlaylistRecord(
            id: detail.id,
            title: detail.title,
            subtitle: detail.subtitle,
            thumbnailURL: detail.highResArtworkURL ?? detail.thumbnailURL,
            isAlbum: detail.isAlbum,
            isAutoMix: false,
            tracks: detail.tracks
        )
    }

    var body: some View {
        ScrollView {
            if isLoading && detail == nil {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 110)
            } else if let errorMessage, detail == nil {
                ContentUnavailableView("Không thể tải danh sách", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                    .padding(.top, 60)
            } else if let detail {
                VStack(spacing: 18) {
                    VStack(spacing: 12) {
                        ArtworkImage(url: detail.highResArtworkURL ?? detail.thumbnailURL, size: 244, cornerRadius: 14)
                            .shadow(color: .black.opacity(0.35), radius: 20, y: 12)

                        VStack(spacing: 4) {
                            Text(detail.title)
                                .font(.title2.bold())
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)

                            if !detail.subtitle.isEmpty {
                                Text(detail.subtitle)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(settings.accentColor)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal)
                            }
                        }

                        if !detail.tracks.isEmpty {
                            let record = makeRecord(from: detail)
                            let isSaved = savedPlaylists.isSaved(id: detail.id)

                            VStack(spacing: 10) {
                                HStack(spacing: 12) {
                                    Button {
                                        player.playQueue(detail.tracks, startAt: 0, shuffle: false, sourcePlaylist: record)
                                    } label: {
                                        Label("Phát", systemImage: "play.fill")
                                            .font(.headline)
                                            .foregroundStyle(.black)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 13)
                                            .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        player.playQueue(detail.tracks, startAt: 0, shuffle: true, sourcePlaylist: record)
                                    } label: {
                                        Label("Trộn bài", systemImage: "shuffle")
                                            .font(.headline)
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 13)
                                            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }

                                Button {
                                    Task { await savedPlaylists.toggleSave(record) }
                                } label: {
                                    Label(
                                        isSaved ? "Đã lưu vào thư viện" : "Lưu vào thư viện",
                                        systemImage: isSaved ? "checkmark.circle.fill" : "plus.circle.fill"
                                    )
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(isSaved ? settings.accentColor : .white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(
                                        isSaved ? settings.accentColor.opacity(0.18) : Color.white.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal)
                            .padding(.top, 4)
                        }

                        if let desc = detail.description, !desc.isEmpty {
                            Text(desc)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                        }
                    }
                    .padding(.top, 6)

                    LazyVStack(spacing: 0) {
                        Divider().background(.white.opacity(0.12)).padding(.leading, isAlbum ? 36 : 60)
                        ForEach(Array(detail.tracks.enumerated()), id: \.element.id) { index, track in
                            TrackRowView(track: track, trackNumber: isAlbum ? index + 1 : nil) {
                                player.playQueue(detail.tracks, startAt: index, sourcePlaylist: makeRecord(from: detail))
                            }
                            Divider().background(.white.opacity(0.12)).padding(.leading, isAlbum ? 36 : 60)
                        }
                    }
                    .padding(.horizontal)

                    if !detail.tracks.isEmpty {
                        let totalSeconds = detail.tracks.compactMap(\.durationSeconds).reduce(0, +)
                        let mins = max(1, totalSeconds / 60)
                        Text("\(detail.tracks.count) bài hát\(totalSeconds > 0 ? " • \(mins) phút" : "")")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .aeriBackdrop()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let detail, !detail.tracks.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    let isSaved = savedPlaylists.isSaved(id: detail.id)
                    Button {
                        Task { await savedPlaylists.toggleSave(makeRecord(from: detail)) }
                    } label: {
                        Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(isSaved ? settings.accentColor : .white)
                    }

                    Button {
                        Task {
                            for track in detail.tracks {
                                await downloads.download(track: track)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(.white)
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
            if SpotifyClient.isSpotifyId(id) {
                detail = try await SpotifyClient.shared.fetchCollection(id: id, isAlbum: isAlbum)
            } else {
                detail = try await InnerTubeClient.shared.fetchCollection(id: id, isAlbum: isAlbum)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

struct ArtistDetailView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    let id: String

    @State private var artist: ArtistDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showAllTopSongs = false

    private let previewSongLimit = 6

    var body: some View {
        ScrollView {
            if isLoading && artist == nil {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 110)
            } else if let errorMessage, artist == nil {
                ContentUnavailableView("Không thể tải Nghệ sĩ", systemImage: "person.slash", description: Text(errorMessage))
                    .padding(.top, 60)
            } else if let artist {
                VStack(alignment: .leading, spacing: 24) {
                    ZStack(alignment: .bottom) {
                        Color.clear
                            .frame(maxWidth: .infinity)
                            .frame(height: 300)
                            .overlay {
                                AsyncImage(url: artist.highResArtworkURL ?? artist.thumbnailURL) { phase in
                                    switch phase {
                                    case let .success(image):
                                        image
                                            .resizable()
                                            .scaledToFill()
                                    default:
                                        LinearGradient(
                                            colors: [settings.accentColor.opacity(0.6), .black],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    }
                                }
                            }
                            .clipped()

                        LinearGradient(
                            colors: [.clear, .black.opacity(0.32), .black.opacity(0.88)],
                            startPoint: .center,
                            endPoint: .bottom
                        )
                        .frame(height: 300)

                        HStack(alignment: .bottom) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(artist.name)
                                    .font(.largeTitle.bold())
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                if let subs = artist.subscribers, !subs.isEmpty {
                                    Text(subs)
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                            Spacer(minLength: 12)
                            if !artist.topSongs.isEmpty {
                                Button {
                                    player.playQueue(artist.topSongs, startAt: 0)
                                } label: {
                                    Image(systemName: "play.fill")
                                        .font(.title3.bold())
                                        .foregroundStyle(.white)
                                        .frame(width: 48, height: 48)
                                        .background(settings.accentColor, in: Circle())
                                        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(20)
                    }
                    .frame(maxWidth: .infinity)
                    .clipped()

                    if !artist.topSongs.isEmpty {
                        let visibleTopSongs = showAllTopSongs
                            ? artist.topSongs
                            : Array(artist.topSongs.prefix(previewSongLimit))

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Bài hát nổi bật")
                                    .font(.title3.bold())
                                    .foregroundStyle(.white)
                                Spacer()
                                Button {
                                    player.playQueue(artist.topSongs, startAt: 0, shuffle: true)
                                } label: {
                                    Label("Trộn bài", systemImage: "shuffle")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(.white.opacity(0.14), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal)

                            LazyVStack(spacing: 0) {
                                ForEach(Array(visibleTopSongs.enumerated()), id: \.element.id) { idx, track in
                                    TrackRowView(track: track, trackNumber: idx + 1, showArtworkWithNumber: true) {
                                        player.playQueue(artist.topSongs, startAt: idx)
                                    }
                                    if idx < visibleTopSongs.count - 1 {
                                        Divider().background(.white.opacity(0.1)).padding(.leading, 88)
                                    }
                                }
                            }
                            .padding(.horizontal)

                            if artist.topSongs.count > previewSongLimit {
                                Button {
                                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                                        showAllTopSongs.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(showAllTopSongs ? "Thu gọn" : "Xem thêm (\(artist.topSongs.count) bài hát)")
                                            .font(.subheadline.weight(.semibold))
                                        Image(systemName: showAllTopSongs ? "chevron.up" : "chevron.down")
                                            .font(.caption.weight(.bold))
                                    }
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal)
                                .padding(.top, 2)
                            }
                        }
                    }

                    ForEach(artist.shelves) { shelf in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(shelf.title)
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 12) {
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
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Giới thiệu")
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                            Text(desc)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(6)
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .aeriBackdrop()
        .navigationBarTitleDisplayMode(.inline)
        .task {
            isLoading = true
            errorMessage = nil
            do {
                if SpotifyClient.isSpotifyId(id) {
                    artist = try await SpotifyClient.shared.fetchArtist(id: id)
                } else {
                    artist = try await InnerTubeClient.shared.fetchArtist(id: id)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}

/// Destination for tapping any Mood / Genre colored stripe card in "Khám phá".
struct MoodDetailView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SessionStore.self) private var sessionStore

    let title: String
    let params: String

    @State private var detail: MoodCategoryDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if isLoading && detail == nil {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 110)
            } else if let errorMessage, detail == nil {
                ContentUnavailableView("Không thể tải chủ đề", systemImage: "music.note.list", description: Text(errorMessage))
                    .padding(.top, 60)
            } else if let detail {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ForEach(detail.shelves) { shelf in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(shelf.title)
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal)

                            if !shelf.cards.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 14) {
                                        ForEach(shelf.cards) { card in
                                            switch card.target {
                                            case let .song(track):
                                                Button { player.play(track: track) } label: {
                                                    MediaCardTile(card: card, width: 146)
                                                }
                                                .buttonStyle(.plain)
                                            case .album, .playlist, .artist, .mood, .autoPlaylist:
                                                NavigationLink(value: card.target) {
                                                    MediaCardTile(card: card, width: 146)
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }
                                    }
                                    .padding(.horizontal)
                                }
                            }

                            if !shelf.tracks.isEmpty {
                                HorizontalTrackColumns(tracks: shelf.tracks)
                            }
                        }
                    }
                }
                .padding(.vertical, 12)
            }
        }
        .aeriBackdrop()
        .navigationTitle(detail?.title ?? title)
        .task {
            isLoading = true
            errorMessage = nil
            do {
                if sessionStore.isSignedIn {
                    detail = try await SpotifyClient.shared.fetchMoodDetail(params: params, fallbackTitle: title)
                } else {
                    detail = try await InnerTubeClient.shared.fetchMoodDetail(params: params, fallbackTitle: title)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}

/// Detail screen for auto-generated genre/artist Mix playlists from RecommendationEngine.
struct AutoPlaylistDetailView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(RecommendationEngine.self) private var recommendations
    @Environment(SettingsStore.self) private var settings
    @Environment(SavedPlaylistsStore.self) private var savedPlaylists
    @Environment(ListeningHistoryStore.self) private var history

    let playlistId: String

    private var playlist: AutoPlaylist? {
        if let active = recommendations.playlist(id: playlistId) {
            return active
        }
        if let saved = savedPlaylists.playlist(id: playlistId) {
            return saved.toAutoPlaylist()
        }
        return history.recentPlaylist(id: playlistId)?.toAutoPlaylist()
    }

    private func makeRecord(from playlist: AutoPlaylist) -> SavedPlaylistRecord {
        SavedPlaylistRecord(
            id: playlist.id,
            title: playlist.title,
            subtitle: playlist.subtitle,
            thumbnailURL: playlist.coverURLs.first,
            isAlbum: false,
            isAutoMix: true,
            tracks: playlist.tracks
        )
    }

    var body: some View {
        ScrollView {
            if let playlist {
                VStack(spacing: 18) {
                    VStack(spacing: 12) {
                        ZStack(alignment: .bottomLeading) {
                            AutoPlaylistArtworkCollage(playlist: playlist, size: 244, cornerRadius: 16)
                            LinearGradient(
                                colors: [.clear, playlist.gradientColors.last?.opacity(0.65) ?? .black.opacity(0.65)],
                                startPoint: .center,
                                endPoint: .bottom
                            )
                            if let genre = playlist.genre {
                                Label(genre.rawValue, systemImage: genre.symbolName)
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(.black.opacity(0.45), in: Capsule())
                                    .padding(12)
                            }
                        }
                        .frame(width: 244, height: 244)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.38), radius: 22, y: 12)

                        VStack(spacing: 4) {
                            Text(playlist.title)
                                .font(.title2.bold())
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                            Text(playlist.seedLabel)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.75))
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal)

                        let record = makeRecord(from: playlist)
                        let isSaved = savedPlaylists.isSaved(id: playlist.id)

                        VStack(spacing: 10) {
                            HStack(spacing: 12) {
                                Button {
                                    player.playQueue(playlist.tracks, startAt: 0, shuffle: false, sourcePlaylist: record)
                                } label: {
                                    Label("Phát", systemImage: "play.fill")
                                        .font(.headline)
                                        .foregroundStyle(.black)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 13)
                                        .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    player.playQueue(playlist.tracks, startAt: 0, shuffle: true, sourcePlaylist: record)
                                } label: {
                                    Label("Trộn bài", systemImage: "shuffle")
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 13)
                                        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }

                            Button {
                                Task { await savedPlaylists.toggleSave(record) }
                            } label: {
                                Label(
                                    isSaved ? "Đã lưu vào thư viện" : "Lưu vào thư viện",
                                    systemImage: isSaved ? "checkmark.circle.fill" : "plus.circle.fill"
                                )
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isSaved ? settings.accentColor : .white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(
                                    isSaved ? settings.accentColor.opacity(0.18) : Color.white.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal)
                        .padding(.top, 4)
                    }
                    .padding(.top, 8)

                    LazyVStack(spacing: 0) {
                        Divider().background(.white.opacity(0.12)).padding(.leading, 60)
                        ForEach(Array(playlist.tracks.enumerated()), id: \.element.id) { idx, track in
                            TrackRowView(track: track) {
                                player.playQueue(playlist.tracks, startAt: idx, sourcePlaylist: makeRecord(from: playlist))
                            }
                            Divider().background(.white.opacity(0.12)).padding(.leading, 60)
                        }
                    }
                    .padding(.horizontal)

                    Text("\(playlist.tracks.count) bài hát • Đề xuất tự động từ lịch sử nghe")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                }
                .padding(.bottom, 28)
            } else {
                ContentUnavailableView("Mix đã được cập nhật", systemImage: "sparkles")
                    .padding(.top, 80)
            }
        }
        .aeriBackdrop()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let playlist, !playlist.tracks.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    let isSaved = savedPlaylists.isSaved(id: playlist.id)
                    Button {
                        Task { await savedPlaylists.toggleSave(makeRecord(from: playlist)) }
                    } label: {
                        Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                            .foregroundStyle(isSaved ? settings.accentColor : .white)
                    }

                    Button {
                        Task {
                            for track in playlist.tracks {
                                await downloads.download(track: track)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }
}

import AVKit
import MediaPlayer
import SwiftUI

struct ArtworkImage: View {
    let url: URL?
    let size: CGFloat
    var cornerRadius: CGFloat = 10
    var isCircle: Bool = false

    @State private var loadedImage: UIImage?
    @State private var loadedURL: URL?

    var body: some View {
        // Synchronous NSCache lookup on frame 0 eliminates placeholder flicker & JPEG re-decode during 120fps scrolling
        let displayImage: UIImage? = {
            if let loadedImage, loadedURL == url { return loadedImage }
            if let url { return ImageCache.shared.cachedImage(for: url) }
            return nil
        }()

        Group {
            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
        .overlay {
            if isCircle {
                Circle().strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
            }
        }
        .task(id: url) {
            guard let url else {
                loadedImage = nil
                loadedURL = nil
                return
            }
            if let cached = ImageCache.shared.cachedImage(for: url) {
                loadedImage = cached
                loadedURL = url
                return
            }
            if let fetched = await ImageCache.shared.loadImage(from: url), !Task.isCancelled {
                loadedImage = fetched
                loadedURL = url
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: size * 0.34, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}

/// Top-right toolbar actions matching Aeri's header: Settings gear + Account avatar circle.
struct AeriToolbarButtons: View {
    @Environment(SessionStore.self) private var sessionStore
    @Environment(SettingsStore.self) private var settings
    @State private var showSettings = false

    var body: some View {
        HStack(spacing: 12) {
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.88))
            }

            Button {
                showSettings = true
            } label: {
                ZStack {
                    let fallbackInitial = String((sessionStore.session?.accountName ?? "V").prefix(1)).uppercased()
                    if let avatarURL = sessionStore.session?.accountAvatarURL {
                        AsyncImage(url: avatarURL) { phase in
                            switch phase {
                            case let .success(image):
                                image
                                    .resizable()
                                    .scaledToFill()
                            default:
                                Text(fallbackInitial)
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(settings.accentColor)
                            }
                        }
                        .id(avatarURL.absoluteString)
                        .frame(width: 32, height: 32)
                        .clipShape(Circle())
                        .overlay {
                            Circle().strokeBorder(.white.opacity(0.32), lineWidth: 1)
                        }
                    } else {
                        Text(fallbackInitial)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(settings.accentColor, in: Circle())
                    }

                    if sessionStore.isSyncingAccount {
                        Circle()
                            .fill(.black.opacity(0.45))
                            .frame(width: 32, height: 32)
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.65)
                    }
                }
            }
        }
        .task(id: sessionStore.isSignedIn) {
            if sessionStore.isSignedIn && sessionStore.session?.accountAvatarURL == nil {
                await sessionStore.refreshAvatarIfMissing()
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
    }
}

/// Song row matching Aeri + Apple Music portrait layout with optional track number, Like/Dislike & Download menu.
struct TrackRowView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(SettingsStore.self) private var settings

    let track: Track
    var trackNumber: Int? = nil
    var showArtworkWithNumber: Bool = false
    var compact: Bool = false
    let onTap: () -> Void

    private var isCurrent: Bool {
        player.currentTrack?.id == track.id
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if let trackNumber {
                    ZStack {
                        if isCurrent && !showArtworkWithNumber {
                            Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(settings.accentColor)
                                .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                        } else {
                            Text("\(trackNumber)")
                                .font(.subheadline.monospacedDigit().weight(isCurrent ? .bold : .medium))
                                .foregroundStyle(isCurrent ? settings.accentColor : .white.opacity(0.58))
                        }
                    }
                    .frame(width: 24, alignment: .center)
                }

                if trackNumber == nil || showArtworkWithNumber {
                    let imgSize: CGFloat = compact ? 44 : 48
                    ZStack {
                        ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: imgSize, cornerRadius: 7)
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(.black.opacity(0.45))
                                .frame(width: imgSize, height: imgSize)
                            Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                                .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(track.title)
                            .font(compact ? .subheadline.weight(.medium) : .body.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? settings.accentColor : .white)
                            .lineLimit(1)
                        if track.isExplicit {
                            Text("E")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 3))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }

                    HStack(spacing: 5) {
                        if downloads.isDownloaded(track.id) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        Text(track.artistLine)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if downloads.isDownloading(track.id) {
                    ProgressView()
                        .controlSize(.small)
                } else if !compact && !track.formattedDuration.isEmpty {
                    Text(track.formattedDuration)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                }

                Menu {
                    Button("Phát tiếp theo", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        player.playNext(track)
                    }
                    Button("Thêm vào hàng đợi", systemImage: "text.append") {
                        player.appendToQueue(track)
                    }
                    Divider()
                    if downloads.isDownloaded(track.id) {
                        Button("Xóa bản tải xuống", systemImage: "trash", role: .destructive) {
                            downloads.removeDownload(videoId: track.id)
                        }
                    } else {
                        Button("Tải nghe offline (.m4a)", systemImage: "arrow.down.circle") {
                            Task { await downloads.download(track: track) }
                        }
                    }
                    Divider()
                    Button(
                        player.likedTrackIds.contains(track.id) ? "Bỏ thích" : "Thích bài hát",
                        systemImage: player.likedTrackIds.contains(track.id) ? "heart.slash" : "heart"
                    ) {
                        Task { await player.toggleLike(track) }
                    }
                    Button(
                        player.dislikedTrackIds.contains(track.id) ? "Bỏ không thích" : "Không thích",
                        systemImage: "hand.thumbsdown"
                    ) {
                        Task { await player.toggleDislike(track) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 28, height: 28)
                }
            }
            .padding(.vertical, compact ? 4 : 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 4-row horizontally scrollable song stack matching Aeri's "Tuyển tập bài hát" / "Bài hát thịnh hành" on portrait phone.
struct HorizontalTrackColumns: View {
    @Environment(AudioPlayerManager.self) private var player

    let tracks: [Track]

    private var columns: [[Track]] {
        stride(from: 0, to: tracks.count, by: 4).map { idx in
            Array(tracks[idx..<min(idx + 4, tracks.count)])
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, group in
                    VStack(spacing: 4) {
                        ForEach(group) { track in
                            TrackRowView(track: track, compact: true) {
                                player.play(track: track, inQueue: tracks)
                            }
                        }
                    }
                    .frame(width: 304)
                }
            }
            .padding(.horizontal)
        }
    }
}

struct MediaCardTile: View {
    let card: MediaCard
    var width: CGFloat = 148

    var body: some View {
        VStack(alignment: card.isRound ? .center : .leading, spacing: 7) {
            ArtworkImage(
                url: card.highResArtworkURL ?? card.thumbnailURL,
                size: width,
                cornerRadius: 12,
                isCircle: card.isRound
            )

            VStack(alignment: card.isRound ? .center : .leading, spacing: 2) {
                Text(card.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(card.isRound ? .center : .leading)

                if !card.subtitle.isEmpty {
                    Text(card.subtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width)
    }
}

/// Mood / Genre card with left colored accent stripe matching Aeri's "Khám phá" screen.
struct MoodStripeCard: View {
    let mood: MoodItem

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(mood.stripeColor)
                .frame(width: 5)

            Text(mood.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)

            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 0.5)
        }
    }
}

struct AirPlayButton: UIViewRepresentable {
    var tintColor: UIColor = .white

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tintColor
        picker.activeTintColor = UIColor(named: "AccentColor") ?? .systemPink
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
    }
}

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// Auto-generated genre/artist Mix playlist card with 2x2 artwork collage + signature genre gradient overlay.
struct AutoPlaylistCardTile: View {
    let playlist: AutoPlaylist
    var width: CGFloat = 158

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                AutoPlaylistArtworkCollage(playlist: playlist, size: width, cornerRadius: 14)

                LinearGradient(
                    colors: [
                        playlist.gradientColors.first?.opacity(0.18) ?? .clear,
                        playlist.gradientColors.last?.opacity(0.75) ?? .black.opacity(0.75),
                        .black.opacity(0.86)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 3) {
                    if let genre = playlist.genre {
                        HStack(spacing: 4) {
                            Image(systemName: genre.symbolName)
                                .font(.system(size: 9, weight: .bold))
                            Text(genre.rawValue.uppercased())
                                .font(.system(size: 9, weight: .heavy))
                                .tracking(0.6)
                        }
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(.white.opacity(0.20), in: Capsule())
                    }

                    Text(playlist.title)
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                }
                .padding(11)
            }
            .frame(width: width, height: width)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(playlist.subtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
            }
        }
        .frame(width: width)
    }
}

struct AutoPlaylistArtworkCollage: View {
    let playlist: AutoPlaylist
    let size: CGFloat
    var cornerRadius: CGFloat = 14

    var body: some View {
        let urls = playlist.coverURLs
        Group {
            if urls.count >= 4 {
                let half = size / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ArtworkImage(url: urls[0], size: half, cornerRadius: 0)
                        ArtworkImage(url: urls[1], size: half, cornerRadius: 0)
                    }
                    HStack(spacing: 0) {
                        ArtworkImage(url: urls[2], size: half, cornerRadius: 0)
                        ArtworkImage(url: urls[3], size: half, cornerRadius: 0)
                    }
                }
            } else if let first = urls.first {
                ArtworkImage(url: first, size: size, cornerRadius: cornerRadius)
            } else {
                LinearGradient(
                    colors: playlist.gradientColors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func withBrowseDestinations() -> some View {
        navigationDestination(for: BrowseTarget.self) { target in
            switch target {
            case let .album(id):
                CollectionDetailView(id: id, isAlbum: true)
            case let .playlist(id):
                CollectionDetailView(id: id, isAlbum: false)
            case let .artist(id):
                ArtistDetailView(id: id)
            case let .mood(title, params):
                MoodDetailView(title: title, params: params)
            case let .autoPlaylist(id):
                AutoPlaylistDetailView(playlistId: id)
            case .song:
                EmptyView()
            }
        }
    }
}

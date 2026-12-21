import AVKit
import MediaPlayer
import SwiftUI

struct ArtworkImage: View {
    let url: URL?
    let size: CGFloat
    var cornerRadius: CGFloat = 8
    var isCircle: Bool = false

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case let .success(image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure, .empty:
                        placeholder
                    @unknown default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
        .overlay {
            if isCircle {
                Circle().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.secondary.opacity(0.22), Color.secondary.opacity(0.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "music.note")
                .font(.system(size: size * 0.34, weight: .medium))
                .foregroundStyle(.secondary.opacity(0.75))
        }
    }
}

/// Apple Music-style top-right profile button opening Google Sign-In / Account sheet.
struct AccountToolbarButton: View {
    @Environment(SessionStore.self) private var sessionStore
    @State private var showAccountSheet = false

    var body: some View {
        Button {
            showAccountSheet = true
        } label: {
            if let avatarURL = sessionStore.session?.accountAvatarURL {
                ArtworkImage(url: avatarURL, size: 32, isCircle: true)
            } else {
                Image(systemName: sessionStore.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
            }
        }
        .sheet(isPresented: $showAccountSheet) {
            AccountSheetView()
        }
    }
}

struct AccountSheetView: View {
    @Environment(SessionStore.self) private var sessionStore
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.dismiss) private var dismiss
    @State private var showGoogleLogin = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if sessionStore.isSignedIn {
                        HStack(spacing: 14) {
                            ArtworkImage(url: sessionStore.session?.accountAvatarURL, size: 54, isCircle: true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(sessionStore.session?.accountName ?? "Google Account")
                                    .font(.headline)
                                Text("Connected to YouTube Music")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)

                        Button("Sign Out", role: .destructive) {
                            Task { await sessionStore.signOut() }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Sign in with Google")
                                .font(.headline)
                            Text("Sync your Liked Songs, playlists, albums, and subscribed artists from YouTube Music.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button {
                                showGoogleLogin = true
                            } label: {
                                Text("Sign In to YouTube Music")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                        }
                        .padding(.vertical, 6)
                    }
                }

                Section("Storage") {
                    LabeledContent("Offline Songs", value: "\(downloads.downloads.count)")
                    LabeledContent(
                        "Downloaded Size",
                        value: ByteCountFormatter.string(fromByteCount: downloads.totalStorageBytes, countStyle: .file)
                    )
                }

                Section("About Aeri") {
                    LabeledContent("Engine", value: "InnerTube VISIONOS / HLS")
                    LabeledContent("Lyrics", value: "Better Lyrics, Unison, LRCLib")
                    LabeledContent("License", value: "GPL-3.0 (ytm-rs port)")
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .sheet(isPresented: $showGoogleLogin) {
                GoogleLoginView { cookie in
                    showGoogleLogin = false
                    Task { await sessionStore.completeSignIn(cookie: cookie) }
                }
            }
        }
    }
}

/// Apple Music-style song row: optional track number (for albums) or 48pt artwork, explicit pill, hairline divider & ellipsis menu.
struct TrackRowView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads

    let track: Track
    var trackNumber: Int? = nil
    let onTap: () -> Void

    private var isCurrent: Bool {
        player.currentTrack?.id == track.id
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if let trackNumber {
                    ZStack {
                        if isCurrent {
                            Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(Color.accentColor)
                                .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                        } else {
                            Text("\(trackNumber)")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 24, alignment: .center)
                } else {
                    ZStack {
                        ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 48, cornerRadius: 7)
                        if isCurrent {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(.black.opacity(0.42))
                                .frame(width: 48, height: 48)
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
                            .font(.body)
                            .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                            .lineLimit(1)
                        if track.isExplicit {
                            Text("E")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(Color.secondary.opacity(0.24), in: RoundedRectangle(cornerRadius: 3))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if trackNumber == nil || !track.artistLine.isEmpty {
                        HStack(spacing: 5) {
                            if downloads.isDownloaded(track.id) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(track.artistLine)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 8)

                if downloads.isDownloading(track.id) {
                    ProgressView()
                        .controlSize(.small)
                }

                Menu {
                    Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        player.playNext(track)
                    }
                    Button("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward") {
                        player.appendToQueue(track)
                    }
                    Divider()
                    if downloads.isDownloaded(track.id) {
                        Button("Remove Download", systemImage: "trash", role: .destructive) {
                            downloads.removeDownload(videoId: track.id)
                        }
                    } else {
                        Button("Download", systemImage: "arrow.down.circle") {
                            Task { await downloads.download(track: track) }
                        }
                    }
                    Button(
                        player.likedTrackIds.contains(track.id) ? "Undo Favorite" : "Favorite",
                        systemImage: player.likedTrackIds.contains(track.id) ? "star.slash" : "star"
                    ) {
                        Task { await player.toggleLike(track) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Apple Music-style square or circular album/playlist/artist card.
struct MediaCardTile: View {
    let card: MediaCard
    var width: CGFloat = 160

    var body: some View {
        VStack(alignment: card.isRound ? .center : .leading, spacing: 6) {
            ArtworkImage(
                url: card.highResArtworkURL ?? card.thumbnailURL,
                size: width,
                cornerRadius: 10,
                isCircle: card.isRound
            )
            .shadow(color: .black.opacity(0.1), radius: 5, y: 2)

            VStack(alignment: card.isRound ? .center : .leading, spacing: 1) {
                Text(card.title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .multilineTextAlignment(card.isRound ? .center : .leading)

                if !card.subtitle.isEmpty {
                    Text(card.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(width: width)
    }
}

/// Apple Music "Top Picks for You" large vertical editorial card with blurred bottom caption.
struct EditorialHeroCard: View {
    let card: MediaCard
    var eyebrow: String = "TOP PICK"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(eyebrow.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .tracking(0.5)

            ZStack(alignment: .bottom) {
                AsyncImage(url: card.highResArtworkURL ?? card.thumbnailURL) { phase in
                    switch phase {
                    case let .success(image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.65), Color.purple.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                }
                .frame(width: 256, height: 320)
                .clipped()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.25), .black.opacity(0.82)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title)
                        .font(.headline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if !card.subtitle.isEmpty {
                        Text(card.subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.ultraThinMaterial.opacity(0.55))
            }
            .frame(width: 256, height: 320)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.16), radius: 10, y: 5)
        }
        .frame(width: 256)
    }
}

struct AirPlayButton: UIViewRepresentable {
    var tintColor: UIColor = .label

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

/// Native iOS hardware volume bar for Now Playing, matching Apple Music's volume slider.
struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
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
            case .song:
                EmptyView()
            }
        }
    }
}

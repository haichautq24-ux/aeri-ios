import AVKit
import SwiftUI

struct ArtworkImage: View {
    let url: URL?
    let size: CGFloat
    var cornerRadius: CGFloat = 10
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
    }

    private var placeholder: some View {
        ZStack {
            Color.secondary.opacity(0.18)
            Image(systemName: "music.note")
                .font(.system(size: size * 0.36))
                .foregroundStyle(.secondary)
        }
    }
}

struct TrackRowView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads

    let track: Track
    let onTap: () -> Void

    private var isCurrent: Bool {
        player.currentTrack?.id == track.id
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                ZStack {
                    ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 50, cornerRadius: 8)
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.black.opacity(0.45))
                            .frame(width: 50, height: 50)
                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(track.title)
                            .font(.body.weight(isCurrent ? .semibold : .regular))
                            .foregroundStyle(isCurrent ? Color.accentColor : Color.primary)
                            .lineLimit(1)
                        if track.isExplicit {
                            Text("E")
                                .font(.caption2.bold())
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.22), in: RoundedRectangle(cornerRadius: 3))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 6) {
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

                Spacer(minLength: 8)

                if downloads.isDownloading(track.id) {
                    ProgressView()
                        .controlSize(.small)
                } else if !track.formattedDuration.isEmpty {
                    Text(track.formattedDuration)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Menu {
                    Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") {
                        player.playNext(track)
                    }
                    Button("Add to Queue", systemImage: "text.append") {
                        player.appendToQueue(track)
                    }
                    Divider()
                    if downloads.isDownloaded(track.id) {
                        Button("Remove Download", systemImage: "trash", role: .destructive) {
                            downloads.removeDownload(videoId: track.id)
                        }
                    } else {
                        Button("Download (.m4a)", systemImage: "arrow.down.circle") {
                            Task { await downloads.download(track: track) }
                        }
                    }
                    Button(
                        player.likedTrackIds.contains(track.id) ? "Remove Like" : "Like Song",
                        systemImage: player.likedTrackIds.contains(track.id) ? "heart.slash" : "heart"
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct MediaCardTile: View {
    let card: MediaCard
    var width: CGFloat = 152

    var body: some View {
        VStack(alignment: card.isRound ? .center : .leading, spacing: 8) {
            ArtworkImage(
                url: card.highResArtworkURL ?? card.thumbnailURL,
                size: width,
                cornerRadius: 14,
                isCircle: card.isRound
            )
            .shadow(color: .black.opacity(0.12), radius: 6, y: 3)

            VStack(alignment: card.isRound ? .center : .leading, spacing: 2) {
                Text(card.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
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

struct AirPlayButton: UIViewRepresentable {
    var tintColor: UIColor = .label

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tintColor
        picker.activeTintColor = UIColor(named: "AccentColor") ?? .systemRed
        picker.prioritizesVideoDevices = false
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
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
            case .song:
                EmptyView()
            }
        }
    }
}

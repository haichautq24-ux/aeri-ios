import SwiftUI

struct MiniPlayerView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Binding var showNowPlaying: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let track = player.currentTrack {
                ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: placement == .inline ? 32 : 40, cornerRadius: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if placement != .inline {
                        Text(track.artistLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if player.isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                }

                if placement != .inline {
                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .frame(width: 30, height: 32)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Image(systemName: "music.note")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("Not Playing")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            if player.currentTrack != nil {
                showNowPlaying = true
            }
        }
    }
}

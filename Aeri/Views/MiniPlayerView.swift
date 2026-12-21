import SwiftUI

struct MiniPlayerView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Binding var showNowPlaying: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let track = player.currentTrack {
                CrossfadingCoverView(
                    url: track.highResArtworkURL ?? track.thumbnailURL,
                    size: placement == .inline ? 32 : 40,
                    cornerRadius: 7
                )
                .shadow(color: .black.opacity(0.22), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if placement != .inline {
                        Text(track.artistLine)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if player.isLoading {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                        .frame(width: 32, height: 32)
                } else {
                    Button {
                        player.togglePlayPause()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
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
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 32)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ArtworkImage(url: nil, size: placement == .inline ? 30 : 38, cornerRadius: 7)
                Text("Chưa phát nhạc")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Image(systemName: "play.fill")
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.trailing, 4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            if player.currentTrack != nil {
                showNowPlaying = true
            }
        }
    }
}

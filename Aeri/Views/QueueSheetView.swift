import SwiftUI

/// Apple Music-style inline "Playing Next" queue rendered directly over the blurred Now Playing backdrop.
struct InlineQueueView: View {
    @Environment(AudioPlayerManager.self) private var player

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Playing Next")
                    .font(.headline.bold())
                    .foregroundStyle(.white)

                Spacer()

                Button {
                    player.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(player.isShuffled ? .black : .white)
                        .frame(width: 42, height: 32)
                        .background(player.isShuffled ? Color.white : .white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    player.cycleRepeatMode()
                } label: {
                    Image(systemName: player.repeatMode.symbolName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(player.repeatMode != .off ? .black : .white)
                        .frame(width: 42, height: 32)
                        .background(player.repeatMode != .off ? Color.white : .white.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 10) {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { index, track in
                        let isCurrent = (index == player.currentIndex)
                        Button {
                            player.jumpToQueueIndex(index)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 46, cornerRadius: 7)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.subheadline.weight(isCurrent ? .bold : .medium))
                                        .foregroundStyle(isCurrent ? Color.accentColor : .white)
                                        .lineLimit(1)
                                    Text(track.artistLine)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.68))
                                        .lineLimit(1)
                                }
                                Spacer()
                                if isCurrent {
                                    Image(systemName: "waveform")
                                        .font(.subheadline)
                                        .foregroundStyle(Color.accentColor)
                                } else {
                                    Image(systemName: "line.3.horizontal")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.35))
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 20)
            }
        }
    }
}

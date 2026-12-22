import SwiftUI

/// Inline "Hàng đợi" queue matching Screenshot 8:
/// top checkmark toggle "Tự động phát các bài hát tương tự" + frosted active track highlight + track durations.
struct InlineQueueView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                settings.autoplay.toggle()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: settings.autoplay ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(settings.autoplay ? .white : .white.opacity(0.5))
                    Text("Phát tiếp vô hạn theo thể loại đang nghe")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.9))
                    Spacer()
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 6) {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { index, track in
                        let isCurrent = (index == player.currentIndex)
                        Button {
                            player.jumpToQueueIndex(index)
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 44, cornerRadius: 7)
                                    if isCurrent {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(.black.opacity(0.42))
                                            .frame(width: 44, height: 44)
                                        Image(systemName: player.isPlaying ? "waveform" : "pause.fill")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                                    }
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(track.title)
                                        .font(.subheadline.weight(isCurrent ? .bold : .medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(track.artistLine)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.68))
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 8)

                                if !track.formattedDuration.isEmpty {
                                    Text(track.formattedDuration)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.62))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                isCurrent ? Color.white.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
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

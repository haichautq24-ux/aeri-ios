import SwiftUI

struct QueueSheetView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.offset) { index, track in
                    HStack(spacing: 12) {
                        ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 44, cornerRadius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.body.weight(index == player.currentIndex ? .semibold : .regular))
                                .foregroundStyle(index == player.currentIndex ? Color.accentColor : Color.primary)
                                .lineLimit(1)
                            Text(track.artistLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if index == player.currentIndex {
                            Image(systemName: "waveform")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        player.jumpToQueueIndex(index)
                    }
                }
                .onDelete { offsets in
                    player.removeFromQueue(at: offsets)
                }
                .onMove { from, to in
                    player.moveInQueue(from: from, to: to)
                }
            }
            .navigationTitle("Up Next (\(player.queue.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

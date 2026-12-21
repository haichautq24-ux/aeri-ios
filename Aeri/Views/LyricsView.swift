import SwiftUI

struct LyricsView: View {
    @Environment(AudioPlayerManager.self) private var player

    var body: some View {
        Group {
            if player.isLoadingLyrics {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Fetching synced lyrics...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if let lyrics = player.currentLyrics {
                let currentMs = Int(player.currentTime * 1000)
                let activeIdx = activeLineIndex(in: lyrics, atMs: currentMs)

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 20) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                                let isActive = (lyrics.syncKind != .unsynced && index == activeIdx)
                                lyricLineView(line: line, isActive: isActive, syncKind: lyrics.syncKind, currentMs: currentMs)
                                    .id(line.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if lyrics.syncKind != .unsynced {
                                            player.seek(to: Double(line.startMs) / 1000.0)
                                        }
                                    }
                            }

                            Text("Lyrics via \(lyrics.providerName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 16)
                        }
                        .padding(.vertical, 40)
                    }
                    .onChange(of: activeIdx) { _, newIndex in
                        guard let newIndex, lyrics.lines.indices.contains(newIndex) else { return }
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo(lyrics.lines[newIndex].id, anchor: .center)
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "No Lyrics Available",
                    systemImage: "quote.bubble",
                    description: Text("No synced or plain lyrics were found for this track.")
                )
            }
        }
    }

    @ViewBuilder
    private func lyricLineView(line: LyricLine, isActive: Bool, syncKind: LyricsSyncKind, currentMs: Int) -> some View {
        if syncKind == .word && !line.words.isEmpty && isActive {
            Text(wordSyncedAttributedString(words: line.words, currentMs: currentMs))
                .font(.title2.bold())
                .lineSpacing(4)
                .scaleEffect(1.02, anchor: .leading)
        } else {
            Text(line.text)
                .font(isActive ? .title2.bold() : .title3.weight(.semibold))
                .foregroundStyle(isActive || syncKind == .unsynced ? Color.white : Color.white.opacity(0.42))
                .lineSpacing(4)
                .scaleEffect(isActive ? 1.02 : 1.0, anchor: .leading)
                .animation(.easeOut(duration: 0.2), value: isActive)
        }
    }

    private func wordSyncedAttributedString(words: [LyricWord], currentMs: Int) -> AttributedString {
        var result = AttributedString()
        for word in words {
            var part = AttributedString(word.text)
            let isSung = currentMs >= word.startMs
            part.foregroundColor = isSung ? .white : .white.opacity(0.38)
            result.append(part)
        }
        return result
    }

    private func activeLineIndex(in lyrics: LyricsResult, atMs ms: Int) -> Int? {
        guard lyrics.syncKind != .unsynced else { return nil }
        return lyrics.lines.lastIndex(where: { $0.startMs <= ms + 150 })
    }
}

import SwiftUI

/// Apple Music Sing-style full-screen synced karaoke lyrics with blurred inactive lines and smooth fade edges.
struct LyricsView: View {
    @Environment(AudioPlayerManager.self) private var player

    var body: some View {
        Group {
            if player.isLoadingLyrics {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                    Text("Loading Lyrics...")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else if let lyrics = player.currentLyrics {
                let currentMs = Int(player.currentTime * 1000)
                let activeIdx = activeLineIndex(in: lyrics, atMs: currentMs)

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                                let isActive = (lyrics.syncKind != .unsynced && index == activeIdx)
                                let distance = activeIdx.map { abs(index - $0) } ?? 0
                                lyricLineView(
                                    line: line,
                                    isActive: isActive,
                                    distance: distance,
                                    syncKind: lyrics.syncKind,
                                    currentMs: currentMs
                                )
                                .id(line.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if lyrics.syncKind != .unsynced {
                                        player.seek(to: Double(line.startMs) / 1000.0)
                                    }
                                }
                            }

                            Text("Lyrics provided by \(lyrics.providerName)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(.top, 20)
                        }
                        .padding(.vertical, 72)
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.12),
                                .init(color: .black, location: 0.88),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .onChange(of: activeIdx) { _, newIndex in
                        guard let newIndex, lyrics.lines.indices.contains(newIndex) else { return }
                        withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) {
                            proxy.scrollTo(lyrics.lines[newIndex].id, anchor: .center)
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "No Lyrics Available",
                    systemImage: "quote.bubble",
                    description: Text("No synced or plain lyrics were found for this song.")
                )
            }
        }
    }

    @ViewBuilder
    private func lyricLineView(
        line: LyricLine,
        isActive: Bool,
        distance: Int,
        syncKind: LyricsSyncKind,
        currentMs: Int
    ) -> some View {
        let shouldBlur = (syncKind != .unsynced && !isActive && distance >= 2)
        if syncKind == .word && !line.words.isEmpty && isActive {
            Text(wordSyncedAttributedString(words: line.words, currentMs: currentMs))
                .font(.system(size: 27, weight: .bold))
                .lineSpacing(5)
                .shadow(color: .white.opacity(0.25), radius: 8)
                .scaleEffect(1.03, anchor: .leading)
        } else {
            Text(line.text)
                .font(.system(size: isActive ? 27 : 25, weight: .bold))
                .foregroundStyle(isActive || syncKind == .unsynced ? Color.white : Color.white.opacity(0.36))
                .lineSpacing(5)
                .blur(radius: shouldBlur ? 1.1 : 0)
                .scaleEffect(isActive ? 1.03 : 1.0, anchor: .leading)
                .animation(.easeOut(duration: 0.25), value: isActive)
        }
    }

    private func wordSyncedAttributedString(words: [LyricWord], currentMs: Int) -> AttributedString {
        var result = AttributedString()
        for word in words {
            var part = AttributedString(word.text)
            let isSung = currentMs >= word.startMs
            part.foregroundColor = isSung ? .white : .white.opacity(0.36)
            result.append(part)
        }
        return result
    }

    private func activeLineIndex(in lyrics: LyricsResult, atMs ms: Int) -> Int? {
        guard lyrics.syncKind != .unsynced else { return nil }
        return lyrics.lines.lastIndex(where: { $0.startMs <= ms + 150 })
    }
}

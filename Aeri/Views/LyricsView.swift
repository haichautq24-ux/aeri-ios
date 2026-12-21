import SwiftUI

/// Karaoke synced lyrics matching Aeri's Apple Music theme (Screenshot 7):
/// active words glow bright white while inactive lines softly blur out for cinematic focus.
struct LyricsView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        Group {
            if player.isLoadingLyrics {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                    Text("Đang tìm lời bài hát...")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else if let lyrics = player.currentLyrics {
                let currentMs = Int((player.currentTime + settings.lyricsOffsetSeconds) * 1000)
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
                                        let targetSec = Double(line.startMs) / 1000.0 - settings.lyricsOffsetSeconds
                                        player.seek(to: max(0, targetSec))
                                    }
                                }
                            }

                            Text("Nguồn lời bài hát: \(lyrics.providerName)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.45))
                                .padding(.top, 20)
                        }
                        .padding(.vertical, 76)
                    }
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.14),
                                .init(color: .black, location: 0.86),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .onChange(of: activeIdx) { _, newIndex in
                        guard let newIndex, lyrics.lines.indices.contains(newIndex) else { return }
                        withAnimation(.spring(response: 0.52, dampingFraction: 0.86)) {
                            proxy.scrollTo(lyrics.lines[newIndex].id, anchor: .center)
                        }
                    }
                }
            } else {
                ContentUnavailableView(
                    "Chưa có lời bài hát",
                    systemImage: "quote.bubble",
                    description: Text("Không tìm thấy lời đồng bộ hoặc lời thường cho bài hát này.")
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
        let activeSize = settings.lyricsFontScale.activeSize
        let inactiveSize = settings.lyricsFontScale.inactiveSize
        let blurRadius: CGFloat = {
            guard settings.blurInactiveLyrics, syncKind != .unsynced, !isActive else { return 0 }
            return distance <= 1 ? 1.8 : 3.2
        }()

        if syncKind == .word && !line.words.isEmpty && isActive {
            Text(wordSyncedAttributedString(words: line.words, currentMs: currentMs))
                .font(.system(size: activeSize, weight: .bold))
                .lineSpacing(5)
                .shadow(color: settings.lyricsWordGlow ? .white.opacity(0.55) : .clear, radius: 10)
                .scaleEffect(1.03, anchor: .leading)
        } else {
            Text(line.text)
                .font(.system(size: isActive ? activeSize : inactiveSize, weight: .bold))
                .foregroundStyle(isActive || syncKind == .unsynced ? Color.white : Color.white.opacity(0.32))
                .lineSpacing(5)
                .shadow(color: (isActive && settings.lyricsWordGlow) ? .white.opacity(0.45) : .clear, radius: 10)
                .blur(radius: blurRadius)
                .scaleEffect(isActive ? 1.03 : 1.0, anchor: .leading)
                .animation(.easeOut(duration: 0.25), value: isActive)
        }
    }

    private func wordSyncedAttributedString(words: [LyricWord], currentMs: Int) -> AttributedString {
        var result = AttributedString()
        for word in words {
            var part = AttributedString(word.text)
            let isSung = currentMs >= word.startMs
            part.foregroundColor = isSung ? .white : .white.opacity(0.34)
            result.append(part)
        }
        return result
    }

    private func activeLineIndex(in lyrics: LyricsResult, atMs ms: Int) -> Int? {
        guard lyrics.syncKind != .unsynced else { return nil }
        return lyrics.lines.lastIndex(where: { $0.startMs <= ms + 150 })
    }
}

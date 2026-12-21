import SwiftUI

/// Authentic SwiftUI port of Aeri Windows' Better Lyrics / Apple Music Karaoke renderer (`ytm-rs/src/ui/karaoke.rs`):
/// - +150 ms richsync lead / +115 ms line-sync lead
/// - 60 fps left-to-right soft-edge gradient sweep per word (`SWIPE_LEAD = 0.1`, `SWIPE_DURATION = 1.6`)
/// - Smooth -3 pt vertical word lift + decaying white glow bloom + long-word swell (> 1.5 s)
/// - 6-step Apple Music depth blur (`[2.0, 3.5, 5.0, 6.5, 8.0, 9.5]`) & `cubic-bezier(0.86, 0, 0.2, 1)` scroll easing
/// - 3-dot sequential filling instrumental breaks (`paint_break`)
struct LyricsView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    // Exact constants from `ytm-rs/src/ui/karaoke.rs` & `apple-music.json`
    private static let richSyncLeadSec: Double = 0.150
    private static let lineSyncLeadSec: Double = 0.115
    private static let upcomingBlurSteps: [CGFloat] = [2.0, 3.5, 5.0, 6.5, 8.0, 9.5]

    var body: some View {
        Group {
            if player.isLoadingLyrics {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                    Text("Đang tải lời bài hát...")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else if let lyrics = player.currentLyrics {
                let paused = !player.isPlaying || settings.reduceAnimations
                TimelineView(.animation(paused: paused)) { _ in
                    let lead = (lyrics.syncKind == .word) ? Self.richSyncLeadSec : Self.lineSyncLeadSec
                    let clockSec = player.livePlaybackTime() + settings.lyricsOffsetSeconds + lead
                    let clockMs = Int(clockSec * 1000)
                    let activeIdx = activeLineIndex(in: lyrics, atMs: clockMs)

                    lyricsScrollContent(lyrics: lyrics, clockSec: clockSec, activeIdx: activeIdx)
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

    private func lyricsScrollContent(lyrics: LyricsResult, clockSec: Double, activeIdx: Int?) -> some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 26) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        let isActive = (lyrics.syncKind != .unsynced && index == activeIdx)
                        let signedDelta = activeIdx.map { index - $0 } ?? 0
                        lyricRow(
                            line: line,
                            isActive: isActive,
                            signedDelta: signedDelta,
                            syncKind: lyrics.syncKind,
                            clockSec: clockSec
                        )
                        .id(line.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if lyrics.syncKind != .unsynced {
                                let target = Double(line.startMs) / 1000.0 - settings.lyricsOffsetSeconds
                                player.seek(to: max(0, target))
                            }
                        }
                    }

                    Text("Nguồn lời bài hát: \(lyrics.providerName)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.top, 20)
                }
                .padding(.vertical, 88)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.14),
                        .init(color: .black, location: 0.84),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .onChange(of: activeIdx) { _, newIndex in
                guard let newIndex, lyrics.lines.indices.contains(newIndex) else { return }
                let scrollDur = (settings.themeStyle == .appleMusic ? 0.45 : 0.72) / max(settings.animationSpeed, 0.25)
                let curve: Animation = settings.reduceAnimations
                    ? .easeOut(duration: 0.15)
                    : .timingCurve(0.86, 0.0, 0.2, 1.0, duration: scrollDur) // `SCROLL_EASE` from `karaoke.rs:94`
                withAnimation(curve) {
                    proxy.scrollTo(lyrics.lines[newIndex].id, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func lyricRow(
        line: LyricLine,
        isActive: Bool,
        signedDelta: Int,
        syncKind: LyricsSyncKind,
        clockSec: Double
    ) -> some View {
        let blur = blurRadius(isActive: isActive, signedDelta: signedDelta, syncKind: syncKind)
        let lineScale: CGFloat = (syncKind == .unsynced || isActive) ? 1.0 : 0.95 // `karaoke.rs:17` 0.95 -> 1.0
        let scaleDur = 0.166 / max(settings.animationSpeed, 0.25)

        Group {
            if line.isInstrumental {
                InstrumentalDotsRow(
                    line: line,
                    isActive: isActive,
                    clockSec: clockSec,
                    blur: blur
                )
            } else if syncKind == .word && !line.words.isEmpty && isActive {
                WordWrapFlowLayout(horizontalSpacing: 0, verticalSpacing: 4) {
                    ForEach(line.words) { word in
                        KaraokeWordSpan(
                            word: word,
                            clockSec: clockSec,
                            fontSize: settings.lyricsFontScale.activeSize,
                            enableGlow: settings.lyricsWordGlow,
                            reduceMotion: settings.reduceAnimations
                        )
                    }
                }
            } else {
                let isPast = signedDelta < 0
                let opacity: Double = {
                    if syncKind == .unsynced || isActive { return 1.0 }
                    return isPast ? 0.22 : 0.34
                }()

                Text(line.text)
                    .font(.system(size: isActive ? settings.lyricsFontScale.activeSize : settings.lyricsFontScale.inactiveSize, weight: .bold))
                    .foregroundStyle(.white.opacity(opacity))
                    .lineSpacing(5)
                    .shadow(
                        color: (isActive && settings.lyricsWordGlow) ? .white.opacity(0.45) : .clear,
                        radius: 10
                    )
                    .blur(radius: blur)
            }
        }
        .scaleEffect(lineScale, anchor: .leading)
        .animation(settings.reduceAnimations ? nil : .easeOut(duration: scaleDur), value: isActive)
    }

    /// 6-step Apple Music / Aeri depth blur (`apple-music.json:56-87`).
    private func blurRadius(isActive: Bool, signedDelta: Int, syncKind: LyricsSyncKind) -> CGFloat {
        guard settings.blurInactiveLyrics, syncKind != .unsynced, !isActive else { return 0 }
        if signedDelta < 0 {
            return 4.5
        }
        let stepIdx = min(max(signedDelta - 1, 0), Self.upcomingBlurSteps.count - 1)
        return Self.upcomingBlurSteps[stepIdx] * 0.65
    }

    private func activeLineIndex(in lyrics: LyricsResult, atMs ms: Int) -> Int? {
        guard lyrics.syncKind != .unsynced else { return nil }
        return lyrics.lines.lastIndex(where: { $0.startMs <= ms })
    }
}

/// Renders one timed karaoke word with Aeri's exact left-to-right soft gradient sweep,
/// `-3 pt` upward lift (`word_rise_px`), long-word swell (`> 1.5 s`), and decaying bloom shadow.
private struct KaraokeWordSpan: View {
    let word: LyricWord
    let clockSec: Double
    let fontSize: CGFloat
    let enableGlow: Bool
    let reduceMotion: Bool

    var body: some View {
        let start = Double(word.startMs) / 1000.0
        let dur = max(Double(word.durationMs) / 1000.0, 0.08)

        // Exact swipe math from `ytm-rs/src/ui/karaoke.rs:105-110`
        let lead = dur * 0.1
        let swipeDur = max(dur * 1.6, 0.14)
        let swipeProgress = min(max((clockSec - (start - lead)) / swipeDur, 0.0), 1.0)

        // Linear sweep from -0.2..-0.1 to 1.4..1.5 mapped to gradient stops [0, 1]
        let edgeStart = -0.2 + 1.6 * swipeProgress
        let edgeEnd = -0.1 + 1.6 * swipeProgress
        let stop0 = min(max(edgeStart, 0.0), 1.0)
        let stop1 = min(max(edgeEnd, stop0 + 0.001), 1.0)

        // Word rise (`word_rise_px: 3.0`, `word_rise_secs: 0.2`) & long-word swell (`LONG_WORD = 1.5s`)
        let elapsedSinceStart = clockSec - start
        let riseT = min(max(elapsedSinceStart / 0.20, 0.0), 1.0)
        let easedRise = 1.0 - pow(1.0 - riseT, 3.0)
        let liftY: CGFloat = reduceMotion ? 0 : CGFloat(-3.0 * easedRise)
        let isLongWord = dur >= 1.5 && elapsedSinceStart > 0 && elapsedSinceStart < dur * 1.2
        let wordScale: CGFloat = (isLongWord && !reduceMotion) ? CGFloat(1.0 + 0.045 * sin(min(elapsedSinceStart / dur, 1.0) * .pi)) : 1.0

        // Decaying white glow over `max(1.2 * dur, 1.2s)` (`karaoke.rs:15-16`)
        let glowDuration = max(dur * 1.2, 1.2)
        let glowDecay = elapsedSinceStart >= 0 ? max(0.0, 1.0 - (elapsedSinceStart / glowDuration)) : 0.0
        let glowOpacity = enableGlow ? (0.62 * glowDecay * (swipeProgress > 0.02 ? 1.0 : 0.0)) : 0.0

        let effectiveSize = word.isBackground ? fontSize * 0.72 : fontSize

        ZStack(alignment: .leading) {
            // Unsung dim copy
            Text(word.text)
                .font(.system(size: effectiveSize, weight: .bold))
                .foregroundStyle(.white.opacity(0.28))

            // Lit copy revealed by sweeping soft-edge gradient mask
            Text(word.text)
                .font(.system(size: effectiveSize, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .white.opacity(glowOpacity), radius: 10)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .white, location: 0.0),
                            .init(color: .white, location: stop0),
                            .init(color: .clear, location: stop1),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
        }
        .scaleEffect(wordScale)
        .offset(y: liftY)
        .drawingGroup()
    }
}

/// Instrumental interlude: 3 dots filling sequentially left-to-right (`ytm-rs/src/ui/karaoke.rs:3205-3218`).
private struct InstrumentalDotsRow: View {
    let line: LyricLine
    let isActive: Bool
    let clockSec: Double
    let blur: CGFloat

    var body: some View {
        let start = Double(line.startMs) / 1000.0
        let dur = max(Double(line.durationMs) / 1000.0, 0.5)
        let progress = isActive ? min(max((clockSec - start) / dur, 0.0), 1.0) : 0.0

        HStack(spacing: 11) {
            ForEach(0..<3, id: \.self) { i in
                let fill = isActive ? min(max(progress * 3.0 - Double(i), 0.0), 1.0) : 0.0
                let dotScale = 0.85 + 0.25 * fill
                Circle()
                    .fill(.white.opacity(0.25 + 0.75 * fill))
                    .frame(width: 11, height: 11)
                    .scaleEffect(dotScale)
                    .shadow(color: .white.opacity(fill * 0.65), radius: 7)
            }
        }
        .padding(.vertical, 6)
        .blur(radius: blur)
    }
}

/// Flow layout wrapping karaoke word spans left-to-right without line-clipping glitches on portrait screens.
private struct WordWrapFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 0
    var verticalSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

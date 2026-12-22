import SwiftUI

/// Ultra-smooth 120fps Apple Music Karaoke renderer:
/// - Only the single active line runs a 120fps `TimelineView`, leaving all inactive lines static until active line changes.
/// - Precomputed stable word spans ensure zero per-frame allocations and zero view identity churn.
/// - Subtle, always-legible blur on inactive lines, automatically clearing to 0 blur when scrolling to tap-to-seek.
struct LyricsView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    @State private var isUserBrowsing = false
    @State private var resumeAutoScrollTask: Task<Void, Never>?

    private static let richSyncLeadSec: Double = 0.075
    private static let lineSyncLeadSec: Double = 0.045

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
                let lead = (lyrics.syncKind == .word) ? Self.richSyncLeadSec : Self.lineSyncLeadSec
                let clockMs = Int((player.currentTime + settings.lyricsOffsetSeconds + lead) * 1000)
                let activeIdx = activeLineIndex(in: lyrics, atMs: clockMs)

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 24) {
                            ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                                let isActive = (lyrics.syncKind != .unsynced && index == activeIdx)
                                let signedDelta = activeIdx.map { index - $0 } ?? 0

                                lyricRow(
                                    line: line,
                                    isActive: isActive,
                                    signedDelta: signedDelta,
                                    syncKind: lyrics.syncKind,
                                    leadSec: lead
                                )
                                .id(line.id)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    guard lyrics.syncKind != .unsynced else { return }
                                    resumeAutoScrollTask?.cancel()
                                    isUserBrowsing = false
                                    let target = Double(line.startMs) / 1000.0 - settings.lyricsOffsetSeconds
                                    player.seek(to: max(0, target))
                                    withAnimation(.spring(response: 0.45, dampingFraction: 0.88)) {
                                        proxy.scrollTo(line.id, anchor: .center)
                                    }
                                }
                            }

                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Text("Nguồn: \(lyrics.providerName)")
                                    Text("•")
                                    Text(syncLabel(for: lyrics.syncKind))
                                }
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.54))

                                if lyrics.syncKind != .unsynced {
                                    HStack(spacing: 10) {
                                        Text("Chỉnh khớp lời:")
                                            .font(.caption2)
                                            .foregroundStyle(.white.opacity(0.55))

                                        Button("-0.5s") {
                                            settings.lyricsOffsetSeconds = max(-5.0, (settings.lyricsOffsetSeconds - 0.5).rounded(toPlaces: 1))
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(.white.opacity(0.14), in: Capsule())

                                        Button(String(format: "%+.1fs", settings.lyricsOffsetSeconds)) {
                                            settings.lyricsOffsetSeconds = 0.0
                                        }
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(abs(settings.lyricsOffsetSeconds) > 0.05 ? settings.accentColor : .white.opacity(0.85))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(.white.opacity(0.10), in: Capsule())

                                        Button("+0.5s") {
                                            settings.lyricsOffsetSeconds = min(5.0, (settings.lyricsOffsetSeconds + 0.5).rounded(toPlaces: 1))
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(.white.opacity(0.14), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.top, 20)
                        }
                        .padding(.vertical, 76)
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { _ in
                                beginUserBrowsing()
                            }
                    )
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.10),
                                .init(color: .black, location: 0.90),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .onAppear {
                        if let activeIdx, lyrics.lines.indices.contains(activeIdx) {
                            proxy.scrollTo(lyrics.lines[activeIdx].id, anchor: .center)
                        }
                    }
                    .onChange(of: activeIdx) { _, newIndex in
                        guard !isUserBrowsing, let newIndex, lyrics.lines.indices.contains(newIndex) else { return }
                        let anim: Animation = settings.reduceAnimations
                            ? .easeOut(duration: 0.15)
                            : .spring(response: 0.50 / max(settings.animationSpeed, 0.25), dampingFraction: 0.88)
                        withAnimation(anim) {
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
    private func lyricRow(
        line: LyricLine,
        isActive: Bool,
        signedDelta: Int,
        syncKind: LyricsSyncKind,
        leadSec: Double
    ) -> some View {
        let blur = blurRadius(isActive: isActive, signedDelta: signedDelta, syncKind: syncKind)
        let lineScale: CGFloat = (syncKind == .unsynced || isActive) ? 1.0 : 0.96

        Group {
            if line.isInstrumental {
                ActiveInstrumentalRow(
                    line: line,
                    isActive: isActive,
                    leadSec: leadSec,
                    blur: blur
                )
            } else if isActive && syncKind != .unsynced {
                ActiveKaraokeLineView(
                    line: line,
                    leadSec: leadSec
                )
            } else {
                let isPast = signedDelta < 0
                let opacity: Double = {
                    if syncKind == .unsynced { return 0.92 }
                    if isUserBrowsing { return 0.74 }
                    let dist = abs(signedDelta)
                    if dist <= 1 { return isPast ? 0.44 : 0.56 }
                    if dist == 2 { return isPast ? 0.38 : 0.48 }
                    return isPast ? 0.34 : 0.40
                }()

                Text(line.text)
                    .font(.system(size: settings.lyricsFontScale.inactiveSize, weight: .bold))
                    .foregroundStyle(.white.opacity(opacity))
                    .lineSpacing(5)
                    .blur(radius: blur)
            }
        }
        .scaleEffect(lineScale, anchor: .leading)
        .animation(
            settings.reduceAnimations ? nil : .spring(response: 0.32, dampingFraction: 0.86),
            value: isActive
        )
        .animation(.easeOut(duration: 0.22), value: isUserBrowsing)
    }

    /// Subtle, always-legible blur so users can easily read and tap any line to seek.
    /// Automatically clears to 0 blur whenever the user scrolls the lyrics.
    private func blurRadius(isActive: Bool, signedDelta: Int, syncKind: LyricsSyncKind) -> CGFloat {
        guard settings.blurInactiveLyrics, !isUserBrowsing, syncKind != .unsynced, !isActive else {
            return 0
        }
        let dist = abs(signedDelta)
        if dist <= 1 { return 0.0 }
        if dist == 2 { return 0.45 }
        return 0.9
    }

    private func beginUserBrowsing() {
        if !isUserBrowsing {
            isUserBrowsing = true
        }
        resumeAutoScrollTask?.cancel()
        resumeAutoScrollTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4.0))
            guard !Task.isCancelled else { return }
            isUserBrowsing = false
        }
    }

    private func syncLabel(for kind: LyricsSyncKind) -> String {
        switch kind {
        case .word: return "Đồng bộ từng chữ"
        case .line: return "Đồng bộ thời gian thực"
        case .unsynced: return "Lời văn bản"
        }
    }

    private func activeLineIndex(in lyrics: LyricsResult, atMs ms: Int) -> Int? {
        guard lyrics.syncKind != .unsynced else { return nil }
        return lyrics.lines.lastIndex(where: { $0.startMs <= ms })
    }

    nonisolated static func synthesizeWordTimings(for line: LyricLine) -> [LyricWord] {
        LyricsService.synthesizeWordTimings(for: line)
    }
}

/// Isolated 120fps active line renderer — only this single line updates per frame during playback.
private struct ActiveKaraokeLineView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    let line: LyricLine
    let leadSec: Double

    private var wordSpans: [LyricWord] {
        line.words.isEmpty ? LyricsService.synthesizeWordTimings(for: line) : line.words
    }

    var body: some View {
        // Keep real-time playback clock ticking whenever audio is playing (even if reduceAnimations is enabled)
        let paused = !player.isPlaying
        let spans = wordSpans
        TimelineView(.animation(paused: paused)) { _ in
            let clockSec = player.livePlaybackTime() + settings.lyricsOffsetSeconds + leadSec
            WordWrapFlowLayout(horizontalSpacing: 0, verticalSpacing: 4) {
                ForEach(spans) { word in
                    KaraokeWordSpan(
                        word: word,
                        clockSec: clockSec,
                        fontSize: settings.lyricsFontScale.activeSize,
                        enableGlow: settings.lyricsWordGlow,
                        reduceMotion: settings.reduceAnimations
                    )
                }
            }
        }
    }
}

/// Single timed karaoke word with butter-smooth 120fps gradient sweep, subtle upward float, and soft glow.
private struct KaraokeWordSpan: View {
    let word: LyricWord
    let clockSec: Double
    let fontSize: CGFloat
    let enableGlow: Bool
    let reduceMotion: Bool

    var body: some View {
        let start = Double(word.startMs) / 1000.0
        let dur = max(Double(word.durationMs) / 1000.0, 0.08)

        let lead = dur * 0.04
        let swipeDur = max(dur * 1.08, 0.12)
        let swipeProgress = min(max((clockSec - (start - lead)) / swipeDur, 0.0), 1.0)

        let edgeStart = -0.16 + 1.48 * swipeProgress
        let edgeEnd = -0.04 + 1.48 * swipeProgress
        let stop0 = min(max(edgeStart, 0.0), 1.0)
        let stop1 = min(max(edgeEnd, stop0 + 0.001), 1.0)

        let elapsedSinceStart = clockSec - start
        let riseT = min(max(elapsedSinceStart / 0.22, 0.0), 1.0)
        let easedRise = 1.0 - pow(1.0 - riseT, 3.0)
        let liftY: CGFloat = reduceMotion ? 0 : CGFloat(-3.0 * easedRise)

        let isLongWord = dur >= 1.5 && elapsedSinceStart > 0 && elapsedSinceStart < dur * 1.2
        let wordScale: CGFloat = (isLongWord && !reduceMotion)
            ? CGFloat(1.0 + 0.04 * sin(min(elapsedSinceStart / dur, 1.0) * .pi))
            : 1.0

        let glowDuration = max(dur * 1.15, 1.1)
        let glowDecay = elapsedSinceStart >= 0 ? max(0.0, 1.0 - (elapsedSinceStart / glowDuration)) : 0.0
        let glowOpacity = enableGlow ? (0.58 * glowDecay * (swipeProgress > 0.02 ? 1.0 : 0.0)) : 0.0

        let effectiveSize = word.isBackground ? fontSize * 0.72 : fontSize

        ZStack(alignment: .leading) {
            Text(word.text)
                .font(.system(size: effectiveSize, weight: .bold))
                .foregroundStyle(.white.opacity(0.32))

            Text(word.text)
                .font(.system(size: effectiveSize, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .white.opacity(glowOpacity), radius: 9)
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
    }
}

/// Isolated 120fps instrumental 3-dot row — animates only while this interlude is active.
private struct ActiveInstrumentalRow: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    let line: LyricLine
    let isActive: Bool
    let leadSec: Double
    let blur: CGFloat

    var body: some View {
        if isActive {
            let paused = !player.isPlaying
            TimelineView(.animation(paused: paused)) { _ in
                let clockSec = player.livePlaybackTime() + settings.lyricsOffsetSeconds + leadSec
                dotsContent(clockSec: clockSec)
            }
        } else {
            dotsContent(clockSec: 0)
        }
    }

    private func dotsContent(clockSec: Double) -> some View {
        let start = Double(line.startMs) / 1000.0
        let dur = max(Double(line.durationMs) / 1000.0, 0.5)
        let progress = isActive ? min(max((clockSec - start) / dur, 0.0), 1.0) : 0.0

        return HStack(spacing: 11) {
            ForEach(0..<3, id: \.self) { i in
                let fill = isActive ? min(max(progress * 3.0 - Double(i), 0.0), 1.0) : 0.0
                let dotScale = 0.85 + 0.25 * fill
                Circle()
                    .fill(.white.opacity(0.28 + 0.72 * fill))
                    .frame(width: 11, height: 11)
                    .scaleEffect(dotScale)
                    .shadow(color: .white.opacity(fill * 0.6), radius: 6)
            }
        }
        .padding(.vertical, 6)
        .blur(radius: blur)
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (self * factor).rounded() / factor
    }
}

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

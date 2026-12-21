import SwiftUI
import UIKit

/// High-efficiency 120fps Apple Music Karaoke lyrics view:
/// - Light, always-readable depth blur (0.4 – 1.4 pt) that clears to 0 pt instantly when scrolling so
///   the listener can read and tap any line to seek effortlessly.
/// - Isolates 120fps `TimelineView(.animation)` strictly to the SINGLE active singing line with stable
///   word indices (zero per-frame UUID churn, zero full-ScrollView re-renders).
struct LyricsView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    private static let richSyncLeadSec: Double = 0.150
    private static let lineSyncLeadSec: Double = 0.115

    /// True while the user is manually scrolling/browsing to find a line to tap & seek.
    @State private var isUserBrowsing = false
    @State private var resumeAutoScrollTask: Task<Void, Never>?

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
                let activeIdx = activeLineIndex(
                    in: lyrics,
                    atMs: Int((player.currentTime + settings.lyricsOffsetSeconds + lead) * 1000)
                )
                lyricsScrollContent(lyrics: lyrics, leadSec: lead, activeIdx: activeIdx)
            } else {
                ContentUnavailableView(
                    "Chưa có lời bài hát",
                    systemImage: "quote.bubble",
                    description: Text("Không tìm thấy lời đồng bộ hoặc lời thường cho bài hát này.")
                )
            }
        }
        .onDisappear {
            resumeAutoScrollTask?.cancel()
        }
    }

    private func lyricsScrollContent(lyrics: LyricsResult, leadSec: Double, activeIdx: Int?) -> some View {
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
                            leadSec: leadSec
                        )
                        .id(line.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard lyrics.syncKind != .unsynced else { return }
                            let feedback = UIImpactFeedbackGenerator(style: .light)
                            feedback.impactOccurred()

                            resumeAutoScrollTask?.cancel()
                            withAnimation(.easeOut(duration: 0.22)) {
                                isUserBrowsing = false
                            }
                            let target = Double(line.startMs) / 1000.0 - settings.lyricsOffsetSeconds
                            player.seek(to: max(0, target))

                            withAnimation(.spring(response: 0.48, dampingFraction: 0.88)) {
                                proxy.scrollTo(line.id, anchor: .center)
                            }
                        }
                    }

                    Text("Nguồn lời bài hát: \(lyrics.providerName)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.top, 18)
                }
                .padding(.vertical, 84)
            }
            .onScrollPhaseChange { _, newPhase in
                switch newPhase {
                case .interacting, .decelerating:
                    resumeAutoScrollTask?.cancel()
                    if !isUserBrowsing {
                        withAnimation(.easeOut(duration: 0.2)) {
                            isUserBrowsing = true
                        }
                    }
                case .idle:
                    if isUserBrowsing {
                        scheduleAutoScrollResume(proxy: proxy, lyrics: lyrics, activeIdx: activeIdx)
                    }
                default:
                    break
                }
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.11),
                        .init(color: .black, location: 0.89),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .onChange(of: activeIdx) { _, newIndex in
                guard !isUserBrowsing, let newIndex, lyrics.lines.indices.contains(newIndex) else { return }
                let scrollAnimation: Animation = settings.reduceAnimations
                    ? .easeOut(duration: 0.15)
                    : .spring(response: 0.56 / max(settings.animationSpeed, 0.25), dampingFraction: 0.88)
                withAnimation(scrollAnimation) {
                    proxy.scrollTo(lyrics.lines[newIndex].id, anchor: .center)
                }
            }
        }
    }

    private func scheduleAutoScrollResume(proxy: ScrollViewProxy, lyrics: LyricsResult, activeIdx: Int?) {
        resumeAutoScrollTask?.cancel()
        resumeAutoScrollTask = Task {
            try? await Task.sleep(for: .seconds(4.0))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                isUserBrowsing = false
            }
            if let idx = activeIdx, lyrics.lines.indices.contains(idx) {
                withAnimation(.spring(response: 0.56, dampingFraction: 0.88)) {
                    proxy.scrollTo(lyrics.lines[idx].id, anchor: .center)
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
        leadSec: Double
    ) -> some View {
        let blur = Self.computeBlurRadius(
            isActive: isActive,
            signedDelta: signedDelta,
            syncKind: syncKind,
            blurEnabled: settings.blurInactiveLyrics,
            isUserBrowsing: isUserBrowsing
        )
        let lineScale: CGFloat = (syncKind == .unsynced || isActive || isUserBrowsing) ? 1.0 : 0.96

        Group {
            if line.isInstrumental {
                if isActive {
                    ActiveInstrumentalDotsView(line: line, leadSec: leadSec)
                } else {
                    StaticInstrumentalDotsView(blur: blur, isUserBrowsing: isUserBrowsing)
                }
            } else if isActive && syncKind != .unsynced {
                ActiveKaraokeLineView(
                    line: line,
                    syncKind: syncKind,
                    leadSec: leadSec
                )
            } else {
                let opacity = Self.computeInactiveOpacity(
                    isActive: isActive,
                    signedDelta: signedDelta,
                    syncKind: syncKind,
                    isUserBrowsing: isUserBrowsing
                )
                Text(line.text)
                    .font(.system(size: settings.lyricsFontScale.inactiveSize, weight: .bold))
                    .foregroundStyle(.white.opacity(opacity))
                    .lineSpacing(5)
                    .blur(radius: blur)
            }
        }
        .scaleEffect(lineScale, anchor: .leading)
        .animation(
            settings.reduceAnimations ? nil : .spring(response: 0.34 / max(settings.animationSpeed, 0.25), dampingFraction: 0.86),
            value: isActive
        )
        .animation(.easeOut(duration: 0.22), value: isUserBrowsing)
    }

    /// Subtle, always-legible depth blur (capped at 1.4 pt) that drops immediately to 0 pt while scrolling.
    nonisolated static func computeBlurRadius(
        isActive: Bool,
        signedDelta: Int,
        syncKind: LyricsSyncKind,
        blurEnabled: Bool,
        isUserBrowsing: Bool
    ) -> CGFloat {
        guard blurEnabled, syncKind != .unsynced, !isActive, !isUserBrowsing else { return 0 }
        let dist = abs(signedDelta)
        switch dist {
        case 0: return 0
        case 1: return 0.45
        case 2: return 0.95
        default: return 1.35
        }
    }

    nonisolated static func computeInactiveOpacity(
        isActive: Bool,
        signedDelta: Int,
        syncKind: LyricsSyncKind,
        isUserBrowsing: Bool
    ) -> Double {
        if syncKind == .unsynced || isActive { return 1.0 }
        if isUserBrowsing { return 0.86 }
        let dist = abs(signedDelta)
        if signedDelta < 0 {
            return dist == 1 ? 0.50 : 0.40
        }
        switch dist {
        case 1: return 0.62
        case 2: return 0.52
        default: return 0.42
        }
    }

    /// Synthesizes smooth character-weighted word timings for line-synced (LRC) lyrics.
    nonisolated static func synthesizeWordTimings(for line: LyricLine) -> [LyricWord] {
        let tokens = line.text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !tokens.isEmpty else { return [] }

        let totalChars = max(tokens.reduce(0) { $0 + max($1.count, 1) }, 1)
        let naturalSingMs = max(1400, min(line.durationMs, totalChars * 95))
        let activeWindowMs = max(500, min(line.durationMs, naturalSingMs))

        var cursorMs = line.startMs
        var words: [LyricWord] = []
        words.reserveCapacity(tokens.count)

        for (idx, token) in tokens.enumerated() {
            let weight = Double(max(token.count, 1)) / Double(totalChars)
            let wordDur = max(120, Int((Double(activeWindowMs) * weight).rounded()))
            let suffix = idx < tokens.count - 1 ? " " : ""
            words.append(
                LyricWord(
                    startMs: cursorMs,
                    durationMs: wordDur,
                    text: token + suffix,
                    isBackground: false
                )
            )
            cursorMs += wordDur
        }
        return words
    }

    private func activeLineIndex(in lyrics: LyricsResult, atMs ms: Int) -> Int? {
        guard lyrics.syncKind != .unsynced else { return nil }
        return lyrics.lines.lastIndex(where: { $0.startMs <= ms })
    }
}

/// Owns the 120fps `TimelineView` exclusively for the ONE active singing line,
/// precomputing stable word spans once per line for butter-smooth zero-jank animation.
private struct ActiveKaraokeLineView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    let line: LyricLine
    let syncKind: LyricsSyncKind
    let leadSec: Double

    private let words: [LyricWord]

    init(line: LyricLine, syncKind: LyricsSyncKind, leadSec: Double) {
        self.line = line
        self.syncKind = syncKind
        self.leadSec = leadSec
        if syncKind == .word && !line.words.isEmpty {
            self.words = line.words
        } else {
            self.words = LyricsView.synthesizeWordTimings(for: line)
        }
    }

    var body: some View {
        let paused = !player.isPlaying || settings.reduceAnimations
        TimelineView(.animation(paused: paused)) { _ in
            let clockSec = player.livePlaybackTime() + settings.lyricsOffsetSeconds + leadSec

            WordWrapFlowLayout(horizontalSpacing: 0, verticalSpacing: 5) {
                ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                    KaraokeWordSpan(
                        word: word,
                        clockSec: clockSec,
                        fontSize: settings.lyricsFontScale.activeSize,
                        enableGlow: settings.lyricsWordGlow,
                        reduceMotion: settings.reduceAnimations
                    )
                }
            }
            .compositingGroup()
        }
    }
}

/// Renders one timed karaoke word with silky smoothstep gradient sweep (18% feathered edge),
/// gentle -2.5 pt float lift, long-word swell, and soft decaying bloom glow at 120fps.
private struct KaraokeWordSpan: View {
    let word: LyricWord
    let clockSec: Double
    let fontSize: CGFloat
    let enableGlow: Bool
    let reduceMotion: Bool

    var body: some View {
        let start = Double(word.startMs) / 1000.0
        let dur = max(Double(word.durationMs) / 1000.0, 0.10)

        let lead = dur * 0.08
        let swipeDur = max(dur * 1.35, 0.16)
        let rawProgress = min(max((clockSec - (start - lead)) / swipeDur, 0.0), 1.0)
        // Smoothstep easing prevents harsh linear starts/stops
        let smoothProgress = rawProgress * rawProgress * (3.0 - 2.0 * rawProgress)

        // Wide 18% soft feathered edge sweeping smoothly from left to right
        let edgeStart = -0.22 + 1.44 * smoothProgress
        let edgeEnd = -0.04 + 1.44 * smoothProgress
        let stop0 = min(max(edgeStart, 0.0), 1.0)
        let stop1 = min(max(edgeEnd, stop0 + 0.001), 1.0)

        let elapsedSinceStart = clockSec - start
        let riseT = min(max(elapsedSinceStart / 0.26, 0.0), 1.0)
        let easedRise = 1.0 - pow(1.0 - riseT, 3.0)
        let liftY: CGFloat = reduceMotion ? 0 : CGFloat(-2.5 * easedRise)
        let isLongWord = dur >= 1.5 && elapsedSinceStart > 0 && elapsedSinceStart < dur * 1.2
        let wordScale: CGFloat = (isLongWord && !reduceMotion)
            ? CGFloat(1.0 + 0.035 * sin(min(elapsedSinceStart / dur, 1.0) * .pi))
            : 1.0

        let glowDuration = max(dur * 1.25, 1.2)
        let glowDecay = elapsedSinceStart >= 0 ? max(0.0, 1.0 - (elapsedSinceStart / glowDuration)) : 0.0
        let glowOpacity = enableGlow ? (0.58 * glowDecay * (smoothProgress > 0.02 ? 1.0 : 0.0)) : 0.0

        let effectiveSize = word.isBackground ? fontSize * 0.72 : fontSize

        ZStack(alignment: .leading) {
            Text(word.text)
                .font(.system(size: effectiveSize, weight: .bold))
                .foregroundStyle(.white.opacity(0.32))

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
    }
}

private struct ActiveInstrumentalDotsView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    let line: LyricLine
    let leadSec: Double

    var body: some View {
        let paused = !player.isPlaying || settings.reduceAnimations
        TimelineView(.animation(paused: paused)) { _ in
            let clockSec = player.livePlaybackTime() + settings.lyricsOffsetSeconds + leadSec
            let start = Double(line.startMs) / 1000.0
            let dur = max(Double(line.durationMs) / 1000.0, 0.5)
            let progress = min(max((clockSec - start) / dur, 0.0), 1.0)

            HStack(spacing: 11) {
                ForEach(0..<3, id: \.self) { i in
                    let fill = min(max(progress * 3.0 - Double(i), 0.0), 1.0)
                    let dotScale = 0.85 + 0.25 * fill
                    Circle()
                        .fill(.white.opacity(0.28 + 0.72 * fill))
                        .frame(width: 11, height: 11)
                        .scaleEffect(dotScale)
                        .shadow(color: .white.opacity(fill * 0.65), radius: 7)
                }
            }
            .padding(.vertical, 6)
        }
    }
}

private struct StaticInstrumentalDotsView: View {
    let blur: CGFloat
    let isUserBrowsing: Bool

    var body: some View {
        HStack(spacing: 11) {
            ForEach(0..<3, id: \.self) { _ in
                Circle()
                    .fill(.white.opacity(isUserBrowsing ? 0.55 : 0.28))
                    .frame(width: 10, height: 10)
            }
        }
        .padding(.vertical, 6)
        .blur(radius: blur)
    }
}

private struct WordWrapFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 0
    var verticalSpacing: CGFloat = 5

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

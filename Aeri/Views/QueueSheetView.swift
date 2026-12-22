import SwiftUI
import UIKit

/// Inline "Hàng đợi" queue with bulletproof UIKit-backed horizontal swipe physics:
/// - Vertical scrolling never fights horizontal swipes (`UIPanGestureRecognizer` angle check).
/// - Light swipe left sequentially reveals 3 Liquid Glass action buttons (Thích · Tiếp theo · Xóa).
/// - Strong swipe left triggers a bold crimson danger state ("Thả để xóa" + warning haptic) and deletes on release.
/// - Deleting presents an animated floating iOS 26 Liquid Glass toast ("Đã xóa bài hát khỏi hàng chờ") with "Hoàn tác".
struct InlineQueueView: View {
    private struct DeletedQueueEntry: Equatable {
        let id = UUID()
        let track: Track
        let originalIndex: Int
    }

    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    @State private var openRowKey: String?
    @State private var deletedToast: DeletedQueueEntry?
    @State private var toastHideTask: Task<Void, Never>?
    @State private var toastBounceToken: Int = 0

    var body: some View {
        ZStack(alignment: .bottom) {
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
                            let rowKey = "\(index)-\(track.id)"
                            let isLiked = player.likedTrackIds.contains(track.id)

                            SwipeableQueueRow(
                                rowKey: rowKey,
                                track: track,
                                isCurrent: isCurrent,
                                isPlaying: player.isPlaying,
                                isLiked: isLiked,
                                accentColor: settings.accentColor,
                                openRowKey: $openRowKey,
                                onTap: {
                                    openRowKey = nil
                                    player.jumpToQueueIndex(index)
                                },
                                onToggleLike: {
                                    Task { await player.toggleLike(track) }
                                },
                                onPrioritizeNext: {
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                        player.prioritizeNextInQueue(at: index)
                                    }
                                },
                                onDelete: {
                                    handleDelete(at: index)
                                }
                            )
                        }
                    }
                    .padding(.bottom, deletedToast != nil ? 82 : 20)
                }
            }

            // Bottom-centered floating Liquid Glass Undo toast with spring entrance/exit animation
            if let entry = deletedToast {
                HStack(spacing: 10) {
                    Image(systemName: "trash.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color(red: 1.0, green: 0.36, blue: 0.38))
                        .symbolEffect(.bounce, value: toastBounceToken)

                    Text("Đã xóa bài hát khỏi hàng chờ")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Button {
                        handleUndo(entry)
                    } label: {
                        Text("Hoàn tác")
                            .font(.footnote.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .aeriLiquidGlass(
                                in: Capsule(),
                                tint: settings.accentColor.opacity(0.42),
                                interactive: true
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .aeriLiquidGlass(
                    in: Capsule(),
                    tint: Color.white.opacity(0.08),
                    interactive: true
                )
                .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
                .id(entry.id)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .bottom)
                            .combined(with: .scale(scale: 0.84, anchor: .bottom))
                            .combined(with: .opacity),
                        removal: .move(edge: .bottom)
                            .combined(with: .scale(scale: 0.90, anchor: .bottom))
                            .combined(with: .opacity)
                    )
                )
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: deletedToast)
    }

    private func handleDelete(at index: Int) {
        openRowKey = nil
        var removedResult: (track: Track, originalIndex: Int)?
        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
            removedResult = player.removeTrackFromQueue(at: index)
        }
        guard let removed = removedResult else { return }

        let entry = DeletedQueueEntry(track: removed.track, originalIndex: removed.originalIndex)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.74)) {
            deletedToast = entry
            toastBounceToken += 1
        }
        toastHideTask?.cancel()
        toastHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5.0))
            guard !Task.isCancelled, deletedToast?.id == entry.id else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                deletedToast = nil
            }
        }
    }

    private func handleUndo(_ entry: DeletedQueueEntry) {
        toastHideTask?.cancel()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
            player.restoreRemovedTrack(entry.track, at: entry.originalIndex)
            deletedToast = nil
        }
    }

    /// Computes normalized 0...1 reveal progress for each sequential action button based on swipe distance.
    nonisolated static func buttonRevealProgress(revealWidth: CGFloat, startAt: CGFloat, fullAt: CGFloat) -> CGFloat {
        guard fullAt > startAt else { return revealWidth >= startAt ? 1 : 0 }
        return min(max((revealWidth - startAt) / (fullAt - startAt), 0), 1)
    }
}

private struct SwipeableQueueRow: View {
    let rowKey: String
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool
    let isLiked: Bool
    let accentColor: Color
    @Binding var openRowKey: String?
    let onTap: () -> Void
    let onToggleLike: () -> Void
    let onPrioritizeNext: () -> Void
    let onDelete: () -> Void

    @State private var offsetX: CGFloat = 0
    @State private var baseOffsetX: CGFloat = 0
    @State private var isDraggingHorizontally = false
    @State private var isArmedToDelete = false
    @State private var isSnappedOpen = false
    @State private var cascadeStage: Int = 0
    @State private var cascadeTask: Task<Void, Never>?

    private var openSnapWidth: CGFloat { isCurrent ? 70 : 196 }
    private let deleteThreshold: CGFloat = 216

    var body: some View {
        ZStack(alignment: .trailing) {
            // Trailing action area revealed sequentially on swipe left
            trailingActionsTray

            // Main foreground queue track row with UIKit horizontal pan + tap overlay
            rowContent
                .overlay {
                    HorizontalSwipePanCatcher(
                        isOpen: offsetX < -8,
                        onTap: {
                            if offsetX < -8 {
                                closeRow()
                            } else {
                                onTap()
                            }
                        },
                        onPanBegan: {
                            isDraggingHorizontally = true
                            baseOffsetX = offsetX
                            if openRowKey != rowKey {
                                openRowKey = rowKey
                            }
                        },
                        onPanChanged: { dx in
                            let rawTarget = baseOffsetX + dx
                            let maxPull: CGFloat = isCurrent ? (openSnapWidth + 24) : 295
                            let clamped = min(0, max(-maxPull, rawTarget))
                            offsetX = clamped

                            if !isCurrent {
                                let shouldArm = (-clamped >= deleteThreshold)
                                if shouldArm != isArmedToDelete {
                                    isArmedToDelete = shouldArm
                                    if shouldArm {
                                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                    } else {
                                        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                                    }
                                }
                            }
                        },
                        onPanEnded: { dx, vx in
                            isDraggingHorizontally = false
                            let currentLeft = -offsetX
                            let projectedLeft = -(baseOffsetX + dx + vx * 0.14)

                            // Strong swipe deletes automatically with unmistakable warning state
                            if !isCurrent && (isArmedToDelete || (currentLeft > openSnapWidth * 0.85 && projectedLeft >= deleteThreshold + 65)) {
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                                withAnimation(.easeIn(duration: 0.16)) {
                                    offsetX = -350
                                }
                                isArmedToDelete = false
                                isSnappedOpen = false
                                baseOffsetX = 0
                                Task { @MainActor in
                                    try? await Task.sleep(for: .milliseconds(140))
                                    offsetX = 0
                                    onDelete()
                                }
                                return
                            }

                            // Light swipe snaps open cleanly and triggers sequential 1 -> 2 -> 3 button entrance
                            isArmedToDelete = false
                            if currentLeft >= 36 || projectedLeft >= 85 {
                                openRowKey = rowKey
                                isSnappedOpen = true
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.80)) {
                                    offsetX = -openSnapWidth
                                    baseOffsetX = -openSnapWidth
                                }
                                startSequentialButtonCascade()
                            } else {
                                closeRow()
                            }
                        }
                    )
                }
                .offset(x: offsetX)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onChange(of: openRowKey) { _, newKey in
            if newKey != rowKey && offsetX != 0 && !isDraggingHorizontally {
                cascadeTask?.cancel()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    offsetX = 0
                    baseOffsetX = 0
                    isArmedToDelete = false
                    isSnappedOpen = false
                    cascadeStage = 0
                }
            }
        }
        .onChange(of: track.id) { _, _ in
            cascadeTask?.cancel()
            offsetX = 0
            baseOffsetX = 0
            isArmedToDelete = false
            isSnappedOpen = false
            cascadeStage = 0
            isDraggingHorizontally = false
        }
    }

    @ViewBuilder
    private var trailingActionsTray: some View {
        let revealWidth = max(0, -offsetX)
        if revealWidth > 2 {
            if !isCurrent && isArmedToDelete {
                // High-visibility destructive warning bar so user never confuses strong swipe with light swipe
                HStack(spacing: 8) {
                    Spacer(minLength: 8)
                    Image(systemName: "trash.fill")
                        .font(.headline.bold())
                        .scaleEffect(1.24)
                    Text("Thả để xóa")
                        .font(.subheadline.bold())
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(width: revealWidth, alignment: .trailing)
                .frame(maxHeight: .infinity)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.98, green: 0.16, blue: 0.22),
                            Color(red: 0.78, green: 0.05, blue: 0.14)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(red: 1.0, green: 0.58, blue: 0.58), lineWidth: 1.6)
                }
                .animation(.spring(response: 0.22, dampingFraction: 0.76), value: isArmedToDelete)
            } else {
                // Physical right-to-left uncover while dragging + crisp 1 -> 2 -> 3 sequential spring pop-in when snapped open
                let dragDeleteP = InlineQueueView.buttonRevealProgress(revealWidth: revealWidth, startAt: 10, fullAt: 66)
                let dragNextP = InlineQueueView.buttonRevealProgress(revealWidth: revealWidth, startAt: 60, fullAt: 130)
                let dragLikeP = isCurrent
                    ? InlineQueueView.buttonRevealProgress(revealWidth: revealWidth, startAt: 10, fullAt: 64)
                    : InlineQueueView.buttonRevealProgress(revealWidth: revealWidth, startAt: 118, fullAt: 190)

                let likeShown = isSnappedOpen ? (cascadeStage >= 1 ? 1.0 : 0.0) : Double(dragLikeP)
                let nextShown = isSnappedOpen ? (cascadeStage >= 2 ? 1.0 : 0.0) : Double(dragNextP)
                let deleteShown = isSnappedOpen ? (cascadeStage >= 3 ? 1.0 : 0.0) : Double(dragDeleteP)

                HStack(spacing: 6) {
                    // 1. Tim bài hát (pops in 1st in sequential cascade)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onToggleLike()
                        closeRow()
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: isLiked ? "heart.fill" : "heart")
                                .font(.subheadline.bold())
                            Text("Thích")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(width: 58)
                        .frame(maxHeight: .infinity)
                        .aeriLiquidGlass(
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous),
                            tint: Color(red: 0.96, green: 0.22, blue: 0.44).opacity(0.68),
                            interactive: true
                        )
                    }
                    .buttonStyle(.plain)
                    .opacity(likeShown)
                    .scaleEffect(0.66 + 0.34 * CGFloat(likeShown))
                    .offset(y: (1.0 - CGFloat(likeShown)) * 10)
                    .animation(.spring(response: 0.30, dampingFraction: 0.72), value: cascadeStage)

                    if !isCurrent {
                        // 2. Ưu tiên phát tiếp theo (pops in 2nd)
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onPrioritizeNext()
                            closeRow()
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: "text.line.first.and.arrowtriangle.forward")
                                    .font(.subheadline.bold())
                                Text("Tiếp theo")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(width: 60)
                            .frame(maxHeight: .infinity)
                            .aeriLiquidGlass(
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous),
                                tint: Color(red: 0.14, green: 0.54, blue: 0.98).opacity(0.68),
                                interactive: true
                            )
                        }
                        .buttonStyle(.plain)
                        .opacity(nextShown)
                        .scaleEffect(0.66 + 0.34 * CGFloat(nextShown))
                        .offset(y: (1.0 - CGFloat(nextShown)) * 10)
                        .animation(.spring(response: 0.30, dampingFraction: 0.72), value: cascadeStage)

                        // 3. Xóa khỏi hàng chờ (pops in 3rd)
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onDelete()
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: "trash.fill")
                                    .font(.subheadline.bold())
                                Text("Xóa")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(width: 58)
                            .frame(maxHeight: .infinity)
                            .aeriLiquidGlass(
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous),
                                tint: Color(red: 0.94, green: 0.18, blue: 0.22).opacity(0.74),
                                interactive: true
                            )
                        }
                        .buttonStyle(.plain)
                        .opacity(deleteShown)
                        .scaleEffect(0.66 + 0.34 * CGFloat(deleteShown))
                        .offset(y: (1.0 - CGFloat(deleteShown)) * 10)
                        .animation(.spring(response: 0.30, dampingFraction: 0.72), value: cascadeStage)
                    }
                }
                .padding(.leading, 6)
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var rowContent: some View {
        HStack(spacing: 12) {
            ZStack {
                ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 44, cornerRadius: 7)
                if isCurrent {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(.black.opacity(0.42))
                        .frame(width: 44, height: 44)
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(track.title)
                        .font(.subheadline.weight(isCurrent ? .bold : .medium))
                        .foregroundStyle(isCurrent ? accentColor : .white)
                        .lineLimit(1)
                    if isLiked {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(red: 0.98, green: 0.30, blue: 0.48))
                    }
                }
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
            isArmedToDelete
                ? Color(red: 0.85, green: 0.14, blue: 0.18).opacity(0.34)
                : (isCurrent ? Color.white.opacity(0.14) : Color.white.opacity(0.05)),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .opacity(isArmedToDelete ? 0.78 : 1.0)
    }

    private func startSequentialButtonCascade() {
        cascadeTask?.cancel()
        cascadeStage = 0
        cascadeTask = Task { @MainActor in
            cascadeStage = 1
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled, isSnappedOpen else { return }
            cascadeStage = 2
            try? await Task.sleep(for: .milliseconds(65))
            guard !Task.isCancelled, isSnappedOpen else { return }
            cascadeStage = 3
        }
    }

    private func closeRow() {
        cascadeTask?.cancel()
        if openRowKey == rowKey {
            openRowKey = nil
        }
        isSnappedOpen = false
        cascadeStage = 0
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            offsetX = 0
            baseOffsetX = 0
            isArmedToDelete = false
        }
    }
}

/// Native UIKit horizontal pan + tap gesture overlay so horizontal swipes inside a SwiftUI `ScrollView`
/// inside a `.sheet` never get stolen or cancelled by vertical scroll/sheet dismissal.
private struct HorizontalSwipePanCatcher: UIViewRepresentable {
    var isOpen: Bool
    var onTap: () -> Void
    var onPanBegan: () -> Void
    var onPanChanged: (CGFloat) -> Void
    var onPanEnded: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = true
        view.addGestureRecognizer(pan)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.require(toFail: pan)
        view.addGestureRecognizer(tap)

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: HorizontalSwipePanCatcher

        init(parent: HorizontalSwipePanCatcher) {
            self.parent = parent
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            if recognizer.state == .ended {
                parent.onTap()
            }
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let translation = recognizer.translation(in: recognizer.view)
            let velocity = recognizer.velocity(in: recognizer.view)
            switch recognizer.state {
            case .began:
                parent.onPanBegan()
                parent.onPanChanged(translation.x)
            case .changed:
                parent.onPanChanged(translation.x)
            case .ended, .cancelled, .failed:
                parent.onPanEnded(translation.x, velocity.x)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else { return true }
            let vel = pan.velocity(in: view)
            // Begin ONLY when gesture is clearly horizontal and either swiping left or closing an open row
            guard abs(vel.x) > abs(vel.y) * 1.1 else { return false }
            return vel.x < 0 || parent.isOpen
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Once our horizontal pan begins, prevent ScrollView / sheet dismissal from stealing it
            false
        }
    }
}

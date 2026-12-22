import SwiftUI
import UIKit

/// Inline "Hàng đợi" queue with native UIKit-backed horizontal swipe & long-press drag reordering:
/// - Horizontal swipe (via `UIPanGestureRecognizer` delegate) works 100% reliably inside `ScrollView` without vertical scroll conflict:
///   - Light swipe reveals 3 staggered sequential buttons: Thích · Tiếp theo · Xóa.
///   - Strong swipe triggers a bold crimson warning state ("Thả để xóa" + warning haptic) and deletes on release.
/// - Deleting shows a pure iOS 26 Liquid Glass toast at the bottom center ("Đã xóa bài hát khỏi hàng chờ" + "Hoàn tác") with spring entrance/exit.
/// - Long-pressing (~0.3s) buzzes with haptic feedback, lifts the row, and lets the user drag it smoothly to any position in the queue.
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

    // Live long-press reorder state
    @State private var draggingIndex: Int?
    @State private var dragAnchorWindowY: CGFloat = 0
    @State private var dragOffsetY: CGFloat = 0

    private let rowStride: CGFloat = 66

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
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
                            let isBeingDragged = (draggingIndex == index)

                            SwipeableQueueRow(
                                rowKey: rowKey,
                                track: track,
                                isCurrent: isCurrent,
                                isPlaying: player.isPlaying,
                                isLiked: isLiked,
                                isBeingDragged: isBeingDragged,
                                isAnyRowReordering: draggingIndex != nil,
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
                                },
                                onReorderBegan: { windowY in
                                    openRowKey = nil
                                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                        draggingIndex = index
                                        dragAnchorWindowY = windowY
                                        dragOffsetY = 0
                                    }
                                },
                                onReorderChanged: { windowY in
                                    handleReorderDrag(windowY: windowY)
                                },
                                onReorderEnded: {
                                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                        draggingIndex = nil
                                        dragOffsetY = 0
                                    }
                                }
                            )
                            .offset(y: isBeingDragged ? dragOffsetY : 0)
                            .scaleEffect(isBeingDragged ? 1.03 : 1.0)
                            .zIndex(isBeingDragged ? 50 : 0)
                        }
                    }
                    .padding(.bottom, deletedToast != nil ? 80 : 20)
                }
                .scrollDisabled(draggingIndex != nil)
            }

            // Pure iOS 26 Liquid Glass Undo Toast centered at the bottom
            if let entry = deletedToast {
                HStack(spacing: 10) {
                    Image(systemName: "trash.circle.fill")
                        .font(.body)
                        .foregroundStyle(Color(red: 1.0, green: 0.38, blue: 0.38))

                    Text("Đã xóa bài hát khỏi hàng chờ")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Button {
                        handleUndo(entry)
                    } label: {
                        Text("Hoàn tác")
                            .font(.footnote.bold())
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.95), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .aeriLiquidGlass(in: Capsule(), tint: Color.white.opacity(0.08), interactive: true)
                .shadow(color: .black.opacity(0.32), radius: 18, y: 8)
                .padding(.bottom, 10)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: .bottom)
                            .combined(with: .scale(scale: 0.86, anchor: .bottom))
                            .combined(with: .opacity),
                        removal: .move(edge: .bottom)
                            .combined(with: .scale(scale: 0.92, anchor: .bottom))
                            .combined(with: .opacity)
                    )
                )
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.80), value: deletedToast)
    }

    private func handleReorderDrag(windowY: CGFloat) {
        guard let activeIdx = draggingIndex else { return }
        let delta = windowY - dragAnchorWindowY
        dragOffsetY = delta

        if delta >= rowStride, activeIdx + 1 < player.queue.count {
            let nextIdx = activeIdx + 1
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                player.moveQueueItem(from: activeIdx, to: nextIdx)
                draggingIndex = nextIdx
                dragAnchorWindowY += rowStride
                dragOffsetY = windowY - dragAnchorWindowY
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } else if delta <= -rowStride, activeIdx > 0 {
            let prevIdx = activeIdx - 1
            withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                player.moveQueueItem(from: activeIdx, to: prevIdx)
                draggingIndex = prevIdx
                dragAnchorWindowY -= rowStride
                dragOffsetY = windowY - dragAnchorWindowY
            }
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func handleDelete(at index: Int) {
        openRowKey = nil
        var removedResult: (track: Track, originalIndex: Int)?
        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
            removedResult = player.removeTrackFromQueue(at: index)
        }
        guard let removed = removedResult else { return }

        let entry = DeletedQueueEntry(track: removed.track, originalIndex: removed.originalIndex)
        withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
            deletedToast = entry
        }
        toastHideTask?.cancel()
        toastHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5.0))
            guard !Task.isCancelled, deletedToast?.id == entry.id else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                deletedToast = nil
            }
        }
    }

    private func handleUndo(_ entry: DeletedQueueEntry) {
        toastHideTask?.cancel()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            player.restoreRemovedTrack(entry.track, at: entry.originalIndex)
            deletedToast = nil
        }
    }
}

// MARK: - Swipeable & Long-Press-Reorderable Queue Row

private struct SwipeableQueueRow: View {
    let rowKey: String
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool
    let isLiked: Bool
    let isBeingDragged: Bool
    let isAnyRowReordering: Bool
    let accentColor: Color
    @Binding var openRowKey: String?
    let onTap: () -> Void
    let onToggleLike: () -> Void
    let onPrioritizeNext: () -> Void
    let onDelete: () -> Void
    let onReorderBegan: (CGFloat) -> Void
    let onReorderChanged: (CGFloat) -> Void
    let onReorderEnded: () -> Void

    @State private var offsetX: CGFloat = 0
    @State private var baseOffsetX: CGFloat = 0
    @State private var isPanning = false
    @State private var isArmedToDelete = false
    @State private var buttonsVisible = false

    private var openSnapWidth: CGFloat { isCurrent ? 70 : 196 }
    private let deleteThreshold: CGFloat = 216

    var body: some View {
        ZStack(alignment: .trailing) {
            trailingActionsTray

            rowContent
                .offset(x: offsetX)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !isAnyRowReordering else { return }
                    if offsetX < -8 {
                        closeRow()
                    } else {
                        onTap()
                    }
                }
                .gesture(
                    QueueHorizontalSwipeGesture(
                        isEnabled: !isAnyRowReordering,
                        allowRightSwipe: baseOffsetX < -4,
                        onBegan: {
                            isPanning = true
                            if openRowKey != rowKey {
                                openRowKey = rowKey
                            }
                        },
                        onChanged: { dx in
                            handlePanChanged(dx: dx)
                        },
                        onEnded: { dx, vx in
                            handlePanEnded(dx: dx, vx: vx)
                        }
                    )
                )
                .simultaneousGesture(
                    QueueLongPressReorderGesture(
                        isEnabled: offsetX > -8 && !isPanning,
                        onBegan: onReorderBegan,
                        onChanged: onReorderChanged,
                        onEnded: onReorderEnded
                    )
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: isBeingDragged ? .black.opacity(0.45) : .clear, radius: 14, y: 6)
        .onChange(of: openRowKey) { _, newKey in
            if newKey != rowKey && offsetX != 0 && !isPanning {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    offsetX = 0
                    baseOffsetX = 0
                    isArmedToDelete = false
                    buttonsVisible = false
                }
            }
        }
        .onChange(of: track.id) { _, _ in
            offsetX = 0
            baseOffsetX = 0
            isArmedToDelete = false
            isPanning = false
            buttonsVisible = false
        }
    }

    // MARK: - Sequential Staggered 3 Action Buttons & Destructive Warning Bar

    @ViewBuilder
    private var trailingActionsTray: some View {
        let revealWidth = max(0, -offsetX)
        if revealWidth > 2 {
            if !isCurrent && isArmedToDelete {
                // Unmistakable crimson full-swipe warning banner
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
                            Color(red: 0.98, green: 0.16, blue: 0.20),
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
                .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isArmedToDelete)
            } else {
                HStack(spacing: 5) {
                    // Button 1: Thích (appears 1st)
                    staggeredActionButton(
                        title: isLiked ? "Đã thích" : "Thích",
                        systemImage: isLiked ? "heart.fill" : "heart",
                        color: Color(red: 0.94, green: 0.24, blue: 0.44),
                        width: 60,
                        order: 0
                    ) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onToggleLike()
                        closeRow()
                    }

                    if !isCurrent {
                        // Button 2: Ưu tiên phát tiếp theo (appears 2nd)
                        staggeredActionButton(
                            title: "Phát tiếp",
                            systemImage: "text.line.first.and.arrowtriangle.forward",
                            color: Color(red: 0.14, green: 0.52, blue: 0.96),
                            width: 62,
                            order: 1
                        ) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onPrioritizeNext()
                            closeRow()
                        }

                        // Button 3: Xóa khỏi danh sách chờ (appears 3rd)
                        staggeredActionButton(
                            title: "Xóa",
                            systemImage: "trash.fill",
                            color: Color(red: 0.90, green: 0.20, blue: 0.22),
                            width: 58,
                            order: 2
                        ) {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onDelete()
                        }
                    }
                }
                .padding(.leading, 6)
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func staggeredActionButton(
        title: String,
        systemImage: String,
        color: Color,
        width: CGFloat,
        order: Int,
        action: @escaping () -> Void
    ) -> some View {
        let shown = buttonsVisible
        return Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.subheadline.bold())
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(color.opacity(0.92), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .scaleEffect(shown ? 1.0 : 0.62)
            .offset(x: shown ? 0 : 18)
            .opacity(shown ? 1.0 : 0.0)
            .animation(
                .spring(response: 0.30, dampingFraction: 0.74).delay(Double(order) * 0.055),
                value: shown
            )
        }
        .buttonStyle(.plain)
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

            if isBeingDragged {
                Image(systemName: "line.3.horizontal")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
            } else if !track.formattedDuration.isEmpty {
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
                : (isBeingDragged
                    ? Color.white.opacity(0.24)
                    : (isCurrent ? Color.white.opacity(0.14) : Color.white.opacity(0.06))),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            if isBeingDragged {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.42), lineWidth: 1.2)
            }
        }
        .opacity(isArmedToDelete ? 0.78 : 1.0)
    }

    // MARK: - Pan State Machine

    private func handlePanChanged(dx: CGFloat) {
        let rawTarget = baseOffsetX + dx
        let maxPull: CGFloat = isCurrent ? (openSnapWidth + 24) : 296
        let clamped = min(0, max(-maxPull, rawTarget))
        offsetX = clamped

        let shouldShowButtons = (-clamped >= 22)
        if shouldShowButtons != buttonsVisible {
            buttonsVisible = shouldShowButtons
        }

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
    }

    private func handlePanEnded(dx: CGFloat, vx: CGFloat) {
        isPanning = false
        let currentLeft = -offsetX
        let fastSwipeLeft = vx < -950

        // Strong swipe deletes automatically
        if !isCurrent && (isArmedToDelete || (currentLeft > openSnapWidth * 0.82 && fastSwipeLeft)) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.easeIn(duration: 0.16)) {
                offsetX = -340
            }
            isArmedToDelete = false
            buttonsVisible = false
            baseOffsetX = 0
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(140))
                offsetX = 0
                onDelete()
            }
            return
        }

        // Light swipe snaps open cleanly so all 3 buttons appear sequentially
        isArmedToDelete = false
        if currentLeft >= 40 || (vx < -280 && currentLeft > 16) {
            openRowKey = rowKey
            buttonsVisible = true
            withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                offsetX = -openSnapWidth
                baseOffsetX = -openSnapWidth
            }
        } else {
            closeRow()
        }
    }

    private func closeRow() {
        if openRowKey == rowKey {
            openRowKey = nil
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            offsetX = 0
            baseOffsetX = 0
            isArmedToDelete = false
            buttonsVisible = false
        }
    }
}

// MARK: - Native UIKit Gestures (Zero ScrollView Conflict on iOS 26)

private struct QueueHorizontalSwipeGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    var allowRightSwipe: Bool
    var onBegan: () -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: (CGFloat, CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(isEnabled: isEnabled, allowRightSwipe: allowRightSwipe)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.cancelsTouchesInView = true
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.allowRightSwipe = allowRightSwipe
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let tx = recognizer.translation(in: recognizer.view).x
        let vx = recognizer.velocity(in: recognizer.view).x
        switch recognizer.state {
        case .began:
            onBegan()
            onChanged(tx)
        case .changed:
            onChanged(tx)
        case .ended, .cancelled, .failed:
            onEnded(tx, vx)
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled: Bool
        var allowRightSwipe: Bool

        init(isEnabled: Bool, allowRightSwipe: Bool) {
            self.isEnabled = isEnabled
            self.allowRightSwipe = allowRightSwipe
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else { return false }
            let v = pan.velocity(in: view)
            // Must be clearly horizontal so vertical ScrollView scrolling is never hindered
            guard abs(v.x) > abs(v.y) * 1.2 && abs(v.x) > 8 else { return false }
            // Only open on left swipe unless row is already open and user is closing it right
            return v.x < 0 || allowRightSwipe
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }
}

private struct QueueLongPressReorderGesture: UIGestureRecognizerRepresentable {
    var isEnabled: Bool
    var onBegan: (CGFloat) -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.30
        press.allowableMovement = 14
        return press
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let windowY = recognizer.location(in: nil).y
        switch recognizer.state {
        case .began:
            onBegan(windowY)
        case .changed:
            onChanged(windowY)
        case .ended, .cancelled, .failed:
            onEnded()
        default:
            break
        }
    }
}

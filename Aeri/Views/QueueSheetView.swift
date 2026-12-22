import SwiftUI
import UIKit

/// Inline "Hàng đợi" queue with native UIKit-backed horizontal swipe & long-press drag reordering:
/// - Horizontal swipe (via `UIPanGestureRecognizer` delegate) works 100% reliably inside `ScrollView` without vertical scroll conflict:
///   - Light swipe reveals 3 staggered sequential buttons: Thích · Tiếp theo · Xóa.
///   - Strong swipe triggers a bold crimson warning state ("Thả để xóa" + warning haptic) and deletes on release.
/// - Deleting shows a pure iOS 26 Liquid Glass toast at the bottom center ("Đã xóa bài hát khỏi hàng chờ" + "Hoàn tác") with spring entrance/exit.
/// - Long-pressing (~0.3s) buzzes with haptic feedback, lifts the row, and lets the user drag it smoothly to any position in the queue.
struct InlineQueueView: View {
    private enum QueueToastState: Equatable {
        case deleted(id: UUID, track: Track, originalIndex: Int)
        case info(id: UUID, icon: String, tint: Color, message: String)

        var id: UUID {
            switch self {
            case let .deleted(id, _, _), let .info(id, _, _, _):
                return id
            }
        }
    }

    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    @State private var openRowKey: String?
    @State private var activeToast: QueueToastState?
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

                GeometryReader { listGeo in
                    ScrollViewReader { proxy in
                        let remainingCount = max(1, player.queue.count - max(0, player.currentIndex))
                        let remainingHeight = CGFloat(remainingCount) * rowStride
                        let extraBottomForTopPin: CGFloat = player.currentIndex > 0
                            ? max(0, listGeo.size.height - remainingHeight - 4)
                            : 0
                        let bottomPadding = max(activeToast != nil ? 86 : 24, extraBottomForTopPin + 24)

                        ScrollView(showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                // Small "Đã phát" caption at the top whenever there are already-played songs above current
                                if player.currentIndex > 0 {
                                    HStack(spacing: 5) {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .font(.caption2.weight(.semibold))
                                        Text("Đã phát")
                                            .font(.caption.weight(.semibold))
                                    }
                                    .foregroundStyle(.white.opacity(0.54))
                                    .padding(.horizontal, 4)
                                    .padding(.top, 2)
                                    .padding(.bottom, 2)
                                }

                                ForEach(Array(player.queue.enumerated()), id: \.offset) { index, track in
                                    let isCurrent = (index == player.currentIndex)
                                    let isPlayed = (index < player.currentIndex)
                                    let rowKey = "\(index)-\(track.id)"
                                    let isLiked = player.likedTrackIds.contains(track.id)
                                    let isBeingDragged = (draggingIndex == index)

                                    SwipeableQueueRow(
                                        rowKey: rowKey,
                                        track: track,
                                        isCurrent: isCurrent,
                                        isPlayed: isPlayed,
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
                                            handleToggleLike(track)
                                        },
                                        onPrioritizeNext: {
                                            handlePrioritizeNext(at: index)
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
                                    .id("queue-row-\(index)")
                                    .offset(y: isBeingDragged ? dragOffsetY : 0)
                                    .scaleEffect(isBeingDragged ? 1.03 : 1.0)
                                    .zIndex(isBeingDragged ? 50 : 0)
                                }
                            }
                            .padding(.bottom, bottomPadding)
                        }
                        .scrollDisabled(draggingIndex != nil)
                        .onAppear {
                            scrollToCurrentTrack(proxy: proxy, animated: false)
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(80))
                                scrollToCurrentTrack(proxy: proxy, animated: false)
                            }
                        }
                        .onChange(of: player.currentIndex) { _, _ in
                            guard draggingIndex == nil else { return }
                            Task { @MainActor in
                                await Task.yield()
                                scrollToCurrentTrack(proxy: proxy, animated: true)
                            }
                        }
                        .onChange(of: player.currentTrack?.id) { _, _ in
                            guard draggingIndex == nil else { return }
                            Task { @MainActor in
                                await Task.yield()
                                scrollToCurrentTrack(proxy: proxy, animated: true)
                            }
                        }
                    }
                }
            }

            // Pure iOS 26 Liquid Glass Toast centered at the bottom
            if let toast = activeToast {
                toastBanner(for: toast)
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
        .animation(.spring(response: 0.36, dampingFraction: 0.80), value: activeToast)
    }

    @ViewBuilder
    private func toastBanner(for toast: QueueToastState) -> some View {
        switch toast {
        case let .deleted(_, track, originalIndex):
            HStack(spacing: 10) {
                Image(systemName: "trash.circle.fill")
                    .font(.body)
                    .foregroundStyle(Color(red: 1.0, green: 0.38, blue: 0.38))

                Text("Đã xóa bài hát khỏi hàng chờ")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Button {
                    handleUndo(track: track, originalIndex: originalIndex)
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

        case let .info(_, icon, tint, message):
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.bold())
                    .foregroundStyle(tint)
                Text(message)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .aeriLiquidGlass(in: Capsule(), tint: Color.white.opacity(0.08), interactive: false)
            .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        }
    }

    private func scrollToCurrentTrack(proxy: ScrollViewProxy, animated: Bool) {
        let idx = player.currentIndex
        guard idx >= 0, idx < player.queue.count else { return }
        let targetId = "queue-row-\(idx)"
        if animated {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                proxy.scrollTo(targetId, anchor: .top)
            }
        } else {
            proxy.scrollTo(targetId, anchor: .top)
        }
    }

    private func showToast(_ toast: QueueToastState, duration: Double) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
            activeToast = toast
        }
        toastHideTask?.cancel()
        toastHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled, activeToast?.id == toast.id else { return }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                activeToast = nil
            }
        }
    }

    private func handleToggleLike(_ track: Track) {
        let willLike = !player.likedTrackIds.contains(track.id)
        Task { await player.toggleLike(track) }
        showToast(
            .info(
                id: UUID(),
                icon: willLike ? "heart.fill" : "heart.slash",
                tint: Color(red: 0.98, green: 0.30, blue: 0.48),
                message: willLike ? "Đã thêm vào Bài hát đã thích" : "Đã bỏ khỏi Bài hát đã thích"
            ),
            duration: 2.2
        )
    }

    private func handlePrioritizeNext(at index: Int) {
        openRowKey = nil
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            player.prioritizeNextInQueue(at: index)
        }
        showToast(
            .info(
                id: UUID(),
                icon: "text.line.first.and.arrowtriangle.forward",
                tint: Color(red: 0.34, green: 0.68, blue: 1.0),
                message: "Đã đẩy lên ưu tiên phát tiếp theo"
            ),
            duration: 2.2
        )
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
        showToast(
            .deleted(id: UUID(), track: removed.track, originalIndex: removed.originalIndex),
            duration: 5.0
        )
    }

    private func handleUndo(track: Track, originalIndex: Int) {
        toastHideTask?.cancel()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            player.restoreRemovedTrack(track, at: originalIndex)
            activeToast = nil
        }
    }
}

// MARK: - Swipeable & Long-Press-Reorderable Queue Row

private struct SwipeableQueueRow: View {
    let rowKey: String
    let track: Track
    let isCurrent: Bool
    let isPlayed: Bool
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
        let revealWidth = max(0, -offsetX)

        rowContent
            .contentShape(Rectangle())
            .offset(x: offsetX)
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
            .gesture(
                QueueLongPressReorderGesture(
                    isEnabled: offsetX > -8 && !isPanning,
                    onBegan: onReorderBegan,
                    onChanged: onReorderChanged,
                    onEnded: onReorderEnded
                )
            )
            .overlay(alignment: .trailing) {
                // Rendered ON TOP strictly inside the revealed right strip so tapping
                // Thích / Phát tiếp / Xóa always hits the buttons directly without being
                // intercepted by rowContent's tap or pan gestures.
                if revealWidth > 2 {
                    trailingActionsTray(revealWidth: revealWidth)
                        .frame(width: revealWidth, alignment: .trailing)
                        .frame(maxHeight: .infinity)
                        .clipped()
                        .allowsHitTesting(!isPanning && !isArmedToDelete)
                }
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
                resetSwipeImmediately()
            }
    }

    // MARK: - Sequential Staggered 3 Action Buttons & Destructive Warning Bar

    @ViewBuilder
    private func trailingActionsTray(revealWidth: CGFloat) -> some View {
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
                        resetSwipeImmediately()
                        onPrioritizeNext()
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
                        resetSwipeImmediately()
                        onDelete()
                    }
                }
            }
            .padding(.leading, 6)
            .frame(maxHeight: .infinity)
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
            .background(color.opacity(0.94), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
        .opacity(isArmedToDelete ? 0.78 : (isPlayed && !isBeingDragged && offsetX == 0 ? 0.68 : 1.0))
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

    private func resetSwipeImmediately() {
        if openRowKey == rowKey {
            openRowKey = nil
        }
        offsetX = 0
        baseOffsetX = 0
        isArmedToDelete = false
        isPanning = false
        buttonsVisible = false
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

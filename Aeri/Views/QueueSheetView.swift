import SwiftUI
import UIKit

/// Inline "Hàng đợi" queue inside NowPlayingView:
/// - Gentle left swipe on any song reveals 3 actions: Heart (Tim), Prioritize Play Next (Phát tiếp), Delete (Xóa).
/// - Hard left swipe highlights a bold vivid-red full-width "Thả để xóa" danger bar with haptic warning before deleting.
/// - Deleting displays a bottom-center Liquid Glass toast: "Đã xóa bài hát khỏi hàng chờ" with a working "Hoàn tác" button.
struct InlineQueueView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    @State private var openedRowKey: String?
    @State private var lastRemovedItem: AudioPlayerManager.RemovedQueueItem?
    @State private var infoToastMessage: String?
    @State private var toastDismissTask: Task<Void, Never>?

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
                            let rowKey = "\(index)-\(track.id)"
                            let isCurrent = (index == player.currentIndex)
                            let isLiked = player.likedTrackIds.contains(track.id)
                            let canDelete = player.queue.count > 1

                            SwipeableQueueRow(
                                rowKey: rowKey,
                                track: track,
                                isCurrent: isCurrent,
                                isPlaying: player.isPlaying,
                                isLiked: isLiked,
                                canPrioritizeNext: !isCurrent && index != player.currentIndex + 1,
                                canDelete: canDelete,
                                accentColor: settings.accentColor,
                                openedRowKey: $openedRowKey,
                                onTap: {
                                    openedRowKey = nil
                                    player.jumpToQueueIndex(index)
                                },
                                onToggleLike: {
                                    Task { await player.toggleLike(track) }
                                    showInfoToast(isLiked ? "Đã bỏ tim bài hát" : "Đã thả tim bài hát")
                                },
                                onPrioritizeNext: {
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                        player.prioritizeNextInQueue(fromIndex: index)
                                    }
                                    showInfoToast("Đã ưu tiên phát tiếp theo")
                                },
                                onDelete: {
                                    deleteRow(at: index)
                                }
                            )
                        }
                    }
                    .padding(.bottom, (lastRemovedItem != nil || infoToastMessage != nil) ? 72 : 20)
                }
            }

            // Bottom-center Undo toast (delete) or subtle action feedback pill
            if let removed = lastRemovedItem {
                undoDeleteToast(for: removed)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
            } else if let info = infoToastMessage {
                Text(info)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .aeriLiquidGlass(in: Capsule())
                    .shadow(color: .black.opacity(0.32), radius: 12, y: 5)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(10)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: lastRemovedItem)
        .animation(.easeOut(duration: 0.22), value: infoToastMessage)
    }

    private func undoDeleteToast(for removed: AudioPlayerManager.RemovedQueueItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.circle.fill")
                .font(.body)
                .foregroundStyle(Color(red: 1.0, green: 0.34, blue: 0.34))

            Text("Đã xóa bài hát khỏi hàng chờ")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Button {
                toastDismissTask?.cancel()
                let haptic = UIImpactFeedbackGenerator(style: .light)
                haptic.impactOccurred()
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                    player.undoRemoveFromQueue(removed)
                    lastRemovedItem = nil
                }
            } label: {
                Text("Hoàn tác")
                    .font(.caption.bold())
                    .foregroundStyle(settings.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .aeriLiquidGlass(in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.40), radius: 16, y: 6)
    }

    private func deleteRow(at index: Int) {
        openedRowKey = nil
        var removed: AudioPlayerManager.RemovedQueueItem?
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            removed = player.removeTrackFromQueue(at: index)
        }
        guard let removed else { return }

        infoToastMessage = nil
        lastRemovedItem = removed
        scheduleToastDismiss(seconds: 5.0)
    }

    private func showInfoToast(_ text: String) {
        lastRemovedItem = nil
        infoToastMessage = text
        scheduleToastDismiss(seconds: 2.2)
    }

    private func scheduleToastDismiss(seconds: Double) {
        toastDismissTask?.cancel()
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.24)) {
                lastRemovedItem = nil
                infoToastMessage = nil
            }
        }
    }
}

/// Interactive 120fps swipeable queue row:
/// - Gentle left swipe reveals 3 pill actions (Tim · Phát tiếp · Xóa).
/// - Deep left swipe arms a vivid expanding crimson danger highlight ("Thả để xóa") with tactile haptic warning.
private struct SwipeableQueueRow: View {
    let rowKey: String
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool
    let isLiked: Bool
    let canPrioritizeNext: Bool
    let canDelete: Bool
    let accentColor: Color
    @Binding var openedRowKey: String?
    let onTap: () -> Void
    let onToggleLike: () -> Void
    let onPrioritizeNext: () -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var baseOffset: CGFloat = 0
    @State private var isDraggingHorizontally = false
    @State private var isDeleteArmed = false

    private let actionsWidth: CGFloat = 198
    private let openSnapThreshold: CGFloat = -56
    private let fullDeleteThreshold: CGFloat = -210

    private var revealedWidth: CGFloat {
        max(0, -dragOffset)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Trailing action tray (3 buttons on gentle swipe -> vivid red danger bar on hard swipe)
            if revealedWidth > 2 {
                trailingActionTray
            }

            // Foreground song row
            HStack(spacing: 12) {
                ZStack {
                    ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 44, cornerRadius: 7)
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(.black.opacity(0.45))
                            .frame(width: 44, height: 44)
                        Image(systemName: isPlaying ? "waveform" : "pause.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .symbolEffect(.variableColor.iterative, isActive: isPlaying)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(isCurrent ? .bold : .medium))
                        .foregroundStyle(isCurrent ? accentColor : .white)
                        .lineLimit(1)
                    Text(track.artistLine)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isLiked {
                    Image(systemName: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(Color(red: 1.0, green: 0.27, blue: 0.44))
                }

                if !track.formattedDuration.isEmpty {
                    Text(track.formattedDuration)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.62))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isDeleteArmed
                    ? Color.red.opacity(0.26)
                    : (isCurrent ? Color.white.opacity(0.14) : Color.white.opacity(0.04)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                if isDeleteArmed {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.85), lineWidth: 1.2)
                }
            }
            .contentShape(Rectangle())
            .offset(x: dragOffset)
            .onTapGesture {
                if dragOffset < -10 {
                    closeRow()
                } else {
                    onTap()
                }
            }
            .highPriorityGesture(swipeGesture)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onChange(of: openedRowKey) { _, newKey in
            if newKey != rowKey && dragOffset != 0 {
                closeRow()
            }
        }
        .onChange(of: track.id) { _, _ in
            dragOffset = 0
            baseOffset = 0
            isDeleteArmed = false
            isDraggingHorizontally = false
        }
    }

    @ViewBuilder
    private var trailingActionTray: some View {
        if isDeleteArmed && canDelete {
            // Unmistakable full-swipe destructive danger state
            HStack(spacing: 8) {
                Spacer()
                Image(systemName: "trash.fill")
                    .font(.body.bold())
                    .scaleEffect(1.18)
                Text("Thả để xóa")
                    .font(.caption.bold())
                Spacer()
            }
            .foregroundStyle(.white)
            .frame(width: max(actionsWidth, revealedWidth))
            .frame(maxHeight: .infinity)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.96, green: 0.16, blue: 0.22), Color(red: 0.78, green: 0.08, blue: 0.14)],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .transition(.opacity)
        } else {
            HStack(spacing: 5) {
                // 1. Tim bài hát (Heart)
                Button {
                    let haptic = UIImpactFeedbackGenerator(style: .light)
                    haptic.impactOccurred()
                    closeRow()
                    onToggleLike()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isLiked ? "heart.slash.fill" : "heart.fill")
                            .font(.subheadline.weight(.semibold))
                        Text(isLiked ? "Bỏ tim" : "Tim")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 62)
                    .frame(maxHeight: .infinity)
                    .background(Color(red: 0.96, green: 0.22, blue: 0.42), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                // 2. Ưu tiên phát tiếp theo (Play Next)
                Button {
                    let haptic = UIImpactFeedbackGenerator(style: .light)
                    haptic.impactOccurred()
                    closeRow()
                    if canPrioritizeNext {
                        onPrioritizeNext()
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                            .font(.subheadline.weight(.semibold))
                        Text("Phát tiếp")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(canPrioritizeNext ? 1.0 : 0.45))
                    .frame(width: 64)
                    .frame(maxHeight: .infinity)
                    .background(
                        Color(red: 0.12, green: 0.50, blue: 0.96).opacity(canPrioritizeNext ? 1.0 : 0.45),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canPrioritizeNext)

                // 3. Xóa khỏi hàng chờ (Remove)
                Button {
                    let haptic = UINotificationFeedbackGenerator()
                    haptic.notificationOccurred(.warning)
                    closeRow()
                    onDelete()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "trash.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("Xóa")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(canDelete ? 1.0 : 0.45))
                    .frame(width: 62)
                    .frame(maxHeight: .infinity)
                    .background(
                        Color(red: 0.92, green: 0.20, blue: 0.24).opacity(canDelete ? 1.0 : 0.45),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canDelete)
            }
            .padding(.leading, 4)
            .frame(width: min(actionsWidth, max(revealedWidth, 0)), alignment: .trailing)
            .clipped()
        }
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !isDraggingHorizontally {
                    guard abs(dx) > abs(dy) * 1.15 else { return }
                    isDraggingHorizontally = true
                    baseOffset = dragOffset
                    if openedRowKey != rowKey {
                        openedRowKey = rowKey
                    }
                }

                let proposed = baseOffset + dx
                if proposed > 0 {
                    // Slight resistance when pulling right past closed
                    dragOffset = proposed * 0.15
                } else if !canDelete {
                    dragOffset = max(-actionsWidth, proposed)
                } else {
                    dragOffset = max(-310, proposed)
                }

                let shouldArmDelete = canDelete && dragOffset <= fullDeleteThreshold
                if shouldArmDelete != isDeleteArmed {
                    let haptic = UIImpactFeedbackGenerator(style: shouldArmDelete ? .medium : .light)
                    haptic.impactOccurred()
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.80)) {
                        isDeleteArmed = shouldArmDelete
                    }
                }
            }
            .onEnded { value in
                guard isDraggingHorizontally else { return }
                isDraggingHorizontally = false

                let predicted = baseOffset + value.predictedEndTranslation.width
                let committedFullDelete = canDelete && (isDeleteArmed || (dragOffset < -150 && predicted < -275))

                if committedFullDelete {
                    let haptic = UINotificationFeedbackGenerator()
                    haptic.notificationOccurred(.warning)
                    withAnimation(.easeIn(duration: 0.16)) {
                        dragOffset = -360
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(140))
                        dragOffset = 0
                        baseOffset = 0
                        isDeleteArmed = false
                        onDelete()
                    }
                } else if dragOffset <= openSnapThreshold || predicted <= -115 {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                        dragOffset = -actionsWidth
                        baseOffset = -actionsWidth
                        isDeleteArmed = false
                    }
                    openedRowKey = rowKey
                } else {
                    closeRow()
                }
            }
    }

    private func closeRow() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            dragOffset = 0
            baseOffset = 0
            isDeleteArmed = false
        }
        if openedRowKey == rowKey {
            openedRowKey = nil
        }
    }
}

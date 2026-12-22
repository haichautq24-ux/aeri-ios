import SwiftUI
import UIKit

/// Inline "Hàng đợi" queue with 2-stage horizontal swipe actions:
/// - Gentle left swipe reveals 3 action buttons: Tim bài hát, Ưu tiên phát tiếp, Xóa khỏi danh sách chờ.
/// - Deep/strong left swipe triggers a prominent red destructive preview + warning haptic and deletes on release,
///   displaying a bottom-center Undo toast ("Đã xóa bài hát khỏi hàng chờ" + "Hoàn tác").
struct InlineQueueView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    @State private var openRowKey: String?
    @State private var lastRemoved: AudioPlayerManager.RemovedQueueItem?
    @State private var showUndoToast = false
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

                            SwipeableQueueRow(
                                track: track,
                                isCurrent: isCurrent,
                                isPlaying: player.isPlaying,
                                isLiked: isLiked,
                                accentColor: settings.accentColor,
                                isOpen: openRowKey == rowKey,
                                onOpenChanged: { opened in
                                    openRowKey = opened ? rowKey : (openRowKey == rowKey ? nil : openRowKey)
                                },
                                onTap: {
                                    if openRowKey != nil {
                                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                            openRowKey = nil
                                        }
                                    } else {
                                        player.jumpToQueueIndex(index)
                                    }
                                },
                                onToggleLike: {
                                    openRowKey = nil
                                    Task { await player.toggleLike(track) }
                                },
                                onPrioritizeNext: {
                                    openRowKey = nil
                                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                        player.prioritizeNextInQueue(from: index)
                                    }
                                },
                                onDelete: {
                                    openRowKey = nil
                                    deleteTrackWithUndo(at: index)
                                }
                            )
                        }
                    }
                    .padding(.bottom, showUndoToast ? 78 : 24)
                }
            }

            if showUndoToast, let removed = lastRemoved {
                undoToastBanner(for: removed)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, 8)
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: showUndoToast)
    }

    private func deleteTrackWithUndo(at index: Int) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
            guard let removed = player.removeTrackFromQueue(at: index) else { return }
            lastRemoved = removed
            showUndoToast = true
        }
        toastDismissTask?.cancel()
        toastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5.0))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                showUndoToast = false
            }
        }
    }

    private func undoLastDelete() {
        guard let item = lastRemoved else { return }
        toastDismissTask?.cancel()
        let haptic = UINotificationFeedbackGenerator()
        haptic.notificationOccurred(.success)
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            player.restoreRemovedQueueItem(item)
            showUndoToast = false
            lastRemoved = nil
        }
    }

    private func undoToastBanner(for item: AudioPlayerManager.RemovedQueueItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "trash.circle.fill")
                .font(.body)
                .foregroundStyle(.red.opacity(0.95))

            Text("Đã xóa bài hát khỏi hàng chờ")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                undoLastDelete()
            } label: {
                Text("Hoàn tác")
                    .font(.caption.bold())
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.black.opacity(0.65), in: Capsule())
        .aeriLiquidGlass(in: Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        .padding(.horizontal, 6)
    }
}

/// Interactive queue row supporting gentle swipe (3 action buttons) and deep swipe (highlighted red auto-delete).
private struct SwipeableQueueRow: View {
    let track: Track
    let isCurrent: Bool
    let isPlaying: Bool
    let isLiked: Bool
    let accentColor: Color
    let isOpen: Bool
    let onOpenChanged: (Bool) -> Void
    let onTap: () -> Void
    let onToggleLike: () -> Void
    let onPrioritizeNext: () -> Void
    let onDelete: () -> Void

    @State private var dragOffset: CGFloat = 0
    @State private var isHorizontalDragging = false
    @State private var crossedDeleteThreshold = false

    private let actionTrayWidth: CGFloat = 192
    private let fullDeleteThreshold: CGFloat = -205

    private var effectiveOffset: CGFloat {
        isHorizontalDragging ? dragOffset : (isOpen ? -actionTrayWidth : 0)
    }

    private var isDeleteArmed: Bool {
        !isCurrent && effectiveOffset <= fullDeleteThreshold
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            // Trailing action tray revealed when swiping left
            if effectiveOffset < -2 {
                trailingActionsTray
            }

            // Main track row card
            rowContent
                .background(
                    isCurrent ? Color.white.opacity(0.16) : Color.white.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    if isDeleteArmed {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.red.opacity(0.9), lineWidth: 1.8)
                    }
                }
                .offset(x: effectiveOffset)
                .contentShape(Rectangle())
                .onTapGesture {
                    if isOpen {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            onOpenChanged(false)
                        }
                    } else {
                        onTap()
                    }
                }
                .simultaneousGesture(swipeGesture)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onChange(of: track.id) { _, _ in
            dragOffset = 0
            isHorizontalDragging = false
            crossedDeleteThreshold = false
        }
        .onChange(of: isOpen) { _, nowOpen in
            if !isHorizontalDragging {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                    dragOffset = nowOpen ? -actionTrayWidth : 0
                }
            }
        }
    }

    private var rowContent: some View {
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
                HStack(spacing: 5) {
                    Text(track.title)
                        .font(.subheadline.weight(isCurrent ? .bold : .medium))
                        .foregroundStyle(isCurrent ? accentColor : .white)
                        .lineLimit(1)
                    if isLiked {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(accentColor)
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
    }

    @ViewBuilder
    private var trailingActionsTray: some View {
        let revealedWidth = max(0, -effectiveOffset)

        if isDeleteArmed {
            // Prominent red destructive highlight so user clearly sees strong swipe will remove the song
            HStack(spacing: 8) {
                Spacer()
                Image(systemName: "trash.fill")
                    .font(.body.bold())
                    .scaleEffect(1.18)
                Text("Thả để xóa")
                    .font(.caption.bold())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(width: revealedWidth, height: 60)
            .background(
                LinearGradient(
                    colors: [Color.red.opacity(0.95), Color(red: 0.78, green: 0.08, blue: 0.14)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .transition(.opacity)
        } else {
            // 3 crisp swipe options: Tim bài hát · Ưu tiên phát tiếp · Xóa khỏi hàng chờ
            HStack(spacing: 0) {
                Button {
                    let haptic = UIImpactFeedbackGenerator(style: .light)
                    haptic.impactOccurred()
                    onToggleLike()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isLiked ? "heart.fill" : "heart")
                            .font(.subheadline.weight(.semibold))
                        Text(isLiked ? "Bỏ tim" : "Tim")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 60)
                    .background(Color.pink.opacity(0.88))
                }
                .buttonStyle(.plain)

                Button {
                    let haptic = UIImpactFeedbackGenerator(style: .light)
                    haptic.impactOccurred()
                    onPrioritizeNext()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "text.line.first.and.arrowtriangle.forward")
                            .font(.subheadline.weight(.semibold))
                        Text("Phát tiếp")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 60)
                    .background(Color.indigo.opacity(isCurrent ? 0.40 : 0.90))
                }
                .buttonStyle(.plain)
                .disabled(isCurrent)

                Button {
                    let haptic = UINotificationFeedbackGenerator()
                    haptic.notificationOccurred(.warning)
                    onDelete()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "trash.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("Xóa")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 60)
                    .background(Color.red.opacity(isCurrent ? 0.35 : 0.92))
                }
                .buttonStyle(.plain)
                .disabled(isCurrent)
            }
            .frame(width: min(actionTrayWidth, max(actionTrayWidth, revealedWidth)), alignment: .trailing)
        }
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !isHorizontalDragging {
                    guard abs(dx) > abs(dy) * 1.25 else { return }
                    isHorizontalDragging = true
                }

                let base: CGFloat = isOpen ? -actionTrayWidth : 0
                let raw = base + dx
                let minAllowed: CGFloat = isCurrent ? -actionTrayWidth : -300
                let clamped = min(0, max(minAllowed, raw))
                dragOffset = clamped

                // Distinct warning haptic right as the finger crosses the auto-delete threshold
                let armedNow = !isCurrent && clamped <= fullDeleteThreshold
                if armedNow != crossedDeleteThreshold {
                    crossedDeleteThreshold = armedNow
                    if armedNow {
                        let warning = UINotificationFeedbackGenerator()
                        warning.notificationOccurred(.warning)
                    } else {
                        let tick = UIImpactFeedbackGenerator(style: .light)
                        tick.impactOccurred()
                    }
                }
            }
            .onEnded { value in
                guard isHorizontalDragging else { return }
                isHorizontalDragging = false
                crossedDeleteThreshold = false

                let predictedX = (isOpen ? -actionTrayWidth : 0) + value.predictedEndTranslation.width
                let shouldAutoDelete = !isCurrent && (dragOffset <= fullDeleteThreshold || predictedX <= -285)

                if shouldAutoDelete {
                    withAnimation(.easeIn(duration: 0.16)) {
                        dragOffset = -340
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(140))
                        dragOffset = 0
                        onDelete()
                    }
                } else if dragOffset < -58 || (value.translation.width < -45 && !isOpen) {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        dragOffset = -actionTrayWidth
                        onOpenChanged(true)
                    }
                } else {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        dragOffset = 0
                        onOpenChanged(false)
                    }
                }
            }
    }
}

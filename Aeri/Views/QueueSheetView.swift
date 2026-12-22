import SwiftUI
import UIKit

/// Inline "Hàng đợi" queue with interactive swipe actions:
/// - Light swipe left reveals 3 actions: Tim bài hát, Ưu tiên phát tiếp theo, Xóa khỏi hàng chờ.
/// - Strong swipe left triggers a bold crimson warning state ("Thả để xóa" + warning haptic) and deletes on release.
/// - Deleting displays a bottom-centered toast ("Đã xóa bài hát khỏi hàng chờ") with a working "Hoàn tác" button.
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
                    .padding(.bottom, deletedToast != nil ? 76 : 20)
                }
            }

            // Bottom-centered Undo toast after deleting a song from the queue
            if let entry = deletedToast {
                HStack(spacing: 10) {
                    Image(systemName: "trash.circle.fill")
                        .font(.body)
                        .foregroundStyle(Color(red: 1.0, green: 0.36, blue: 0.36))

                    Text("Đã xóa bài hát khỏi hàng chờ")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Button {
                        handleUndo(entry)
                    } label: {
                        Text("Hoàn tác")
                            .font(.footnote.bold())
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.black.opacity(0.76))
                )
                .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 0.7)
                }
                .shadow(color: .black.opacity(0.42), radius: 14, y: 6)
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.84), value: deletedToast)
    }

    private func handleDelete(at index: Int) {
        openRowKey = nil
        var removedResult: (track: Track, originalIndex: Int)?
        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
            removedResult = player.removeTrackFromQueue(at: index)
        }
        guard let removed = removedResult else { return }

        let entry = DeletedQueueEntry(track: removed.track, originalIndex: removed.originalIndex)
        deletedToast = entry
        toastHideTask?.cancel()
        toastHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5.0))
            guard !Task.isCancelled, deletedToast?.id == entry.id else { return }
            withAnimation(.easeOut(duration: 0.24)) {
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

    private var openSnapWidth: CGFloat { isCurrent ? 68 : 192 }
    private let deleteThreshold: CGFloat = 212

    var body: some View {
        ZStack(alignment: .trailing) {
            // Trailing action area revealed on swipe left
            trailingActionsTray

            // Main foreground queue track row
            rowContent
                .offset(x: offsetX)
                .contentShape(Rectangle())
                .onTapGesture {
                    if offsetX < -8 {
                        closeRow()
                    } else {
                        onTap()
                    }
                }
                .simultaneousGesture(swipeGesture)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onChange(of: openRowKey) { _, newKey in
            if newKey != rowKey && offsetX != 0 && !isDraggingHorizontally {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    offsetX = 0
                    baseOffsetX = 0
                    isArmedToDelete = false
                }
            }
        }
        .onChange(of: track.id) { _, _ in
            offsetX = 0
            baseOffsetX = 0
            isArmedToDelete = false
            isDraggingHorizontally = false
        }
    }

    @ViewBuilder
    private var trailingActionsTray: some View {
        let revealWidth = max(0, -offsetX)
        if revealWidth > 2 {
            if !isCurrent && isArmedToDelete {
                // High-visibility destructive warning bar so user immediately sees strong swipe will delete
                HStack(spacing: 8) {
                    Spacer(minLength: 8)
                    Image(systemName: "trash.fill")
                        .font(.headline.bold())
                        .scaleEffect(1.22)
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
                            Color(red: 0.96, green: 0.16, blue: 0.20),
                            Color(red: 0.78, green: 0.06, blue: 0.14)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color(red: 1.0, green: 0.55, blue: 0.55), lineWidth: 1.5)
                }
                .animation(.spring(response: 0.22, dampingFraction: 0.78), value: isArmedToDelete)
            } else {
                HStack(spacing: 5) {
                    // 1. Tim bài hát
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
                        .background(
                            Color(red: 0.94, green: 0.24, blue: 0.44).opacity(0.92),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)

                    if !isCurrent {
                        // 2. Ưu tiên phát tiếp theo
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
                            .background(
                                Color(red: 0.14, green: 0.52, blue: 0.96).opacity(0.92),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)

                        // 3. Xóa khỏi danh sách chờ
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
                            .background(
                                Color(red: 0.90, green: 0.20, blue: 0.22).opacity(0.94),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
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
                ? Color(red: 0.85, green: 0.14, blue: 0.18).opacity(0.32)
                : (isCurrent ? Color.white.opacity(0.14) : Color.white.opacity(0.05)),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .opacity(isArmedToDelete ? 0.78 : 1.0)
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height

                if !isDraggingHorizontally {
                    // Only capture deliberate horizontal gestures so vertical queue scrolling stays smooth
                    guard abs(dx) > abs(dy) * 1.35 else { return }
                    guard dx < 0 || baseOffsetX < 0 else { return }
                    isDraggingHorizontally = true
                    if openRowKey != rowKey {
                        openRowKey = rowKey
                    }
                }

                let rawTarget = baseOffsetX + dx
                let maxPull: CGFloat = isCurrent ? (openSnapWidth + 24) : 290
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
            }
            .onEnded { value in
                guard isDraggingHorizontally else { return }
                isDraggingHorizontally = false

                let predictedLeft = -(baseOffsetX + value.predictedEndTranslation.width)
                let currentLeft = -offsetX

                // Strong swipe deletes automatically with unmistakable visual confirmation
                if !isCurrent && (isArmedToDelete || (currentLeft > openSnapWidth * 0.88 && predictedLeft >= deleteThreshold + 75)) {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    withAnimation(.easeIn(duration: 0.16)) {
                        offsetX = -340
                    }
                    isArmedToDelete = false
                    baseOffsetX = 0
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(140))
                        offsetX = 0
                        onDelete()
                    }
                    return
                }

                // Light swipe snaps open cleanly to reveal the 3 action buttons
                isArmedToDelete = false
                if currentLeft >= 44 || predictedLeft >= 95 {
                    openRowKey = rowKey
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        offsetX = -openSnapWidth
                        baseOffsetX = -openSnapWidth
                    }
                } else {
                    closeRow()
                }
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
        }
    }
}

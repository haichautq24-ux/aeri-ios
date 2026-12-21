import SwiftUI
import UIKit

struct NowPlayingView: View {
    private enum DisplayMode {
        case artwork
        case lyrics
        case queue
    }

    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var mode: DisplayMode = .artwork
    @State private var showSettings = false
    @Namespace private var coverNamespace

    var body: some View {
        ZStack {
            AmbientBackdropView(isNowPlaying: true)

            VStack(spacing: 0) {
                topBar
                    .padding(.top, 8)
                    .padding(.bottom, mode == .artwork ? 12 : 10)

                if let track = player.currentTrack {
                    if mode == .artwork {
                        artworkModeBody(track)
                    } else {
                        compactHeaderRow(track)
                            .padding(.bottom, 12)

                        if mode == .lyrics {
                            LyricsView()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            InlineQueueView()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }

                    VStack(spacing: mode == .artwork ? 18 : 12) {
                        if mode == .artwork {
                            trackMetaRow(track)
                        }

                        AppleMusicScrubber(
                            currentTime: player.currentTime,
                            duration: max(player.duration, 1),
                            badgeText: statusBadge(for: track)
                        ) { targetSeconds in
                            player.seek(to: targetSeconds)
                        }

                        transportControls

                        if mode == .artwork {
                            volumeRow
                        }

                        bottomUtilityBar
                    }
                    .padding(.top, mode == .artwork ? 12 : 10)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
    }

    // MARK: - Top Bar (Matches Aeri screenshots: collapse chevron + grabber + ••• menu)

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            Capsule()
                .fill(.white.opacity(0.32))
                .frame(width: 38, height: 5)

            Spacer()

            if let track = player.currentTrack {
                moreMenuButton(track)
            } else {
                Color.clear.frame(width: 34, height: 34)
            }
        }
    }

    // MARK: - Artwork Hero Mode (Portrait adaptation of Screenshot 6)

    private func artworkModeBody(_ track: Track) -> some View {
        VStack(spacing: 12) {
            Spacer(minLength: 4)
            CrossfadingCoverView(
                url: track.highResArtworkURL ?? track.thumbnailURL,
                size: 312,
                cornerRadius: 14
            )
            .background {
                if settings.ambientModeEnabled {
                    YouTubeAmbientHalo(
                        image: player.currentCoverImage,
                        fallbackColor: player.processedArt?.primaryColor ?? settings.accentColor,
                        artRevision: player.artRevision,
                        isPlaying: player.isPlaying,
                        reduceAnimations: settings.reduceAnimations
                    )
                }
            }
            .matchedGeometryEffect(id: "np-cover", in: coverNamespace)
            .scaleEffect(player.isPlaying ? 1.0 : 0.86)
            .shadow(
                color: .black.opacity(player.isPlaying ? 0.55 : 0.25),
                radius: player.isPlaying ? 30 : 12,
                y: player.isPlaying ? 16 : 6
            )
            .animation(
                settings.reduceAnimations ? nil : .spring(response: 0.48 / max(settings.animationSpeed, 0.25), dampingFraction: 0.74),
                value: player.isPlaying
            )

            if let err = player.playbackError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.red.opacity(0.7), in: Capsule())
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
        }
    }

    // MARK: - Compact Header (Lyrics & Queue modes)

    private func compactHeaderRow(_ track: Track) -> some View {
        HStack(spacing: 12) {
            CrossfadingCoverView(url: track.highResArtworkURL ?? track.thumbnailURL, size: 50, cornerRadius: 8)
                .matchedGeometryEffect(id: "np-cover", in: coverNamespace)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                .onTapGesture {
                    withAnimation(settings.reduceAnimations ? nil : .spring(response: 0.38 / max(settings.animationSpeed, 0.25), dampingFraction: 0.84)) {
                        mode = .artwork
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(track.artistLine)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
            likeDislikeButtons(track)
        }
    }

    // MARK: - Track Title + Heart & Thumbs Down (Matches Aeri bottom bar)

    private func trackMetaRow(_ track: Track) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(track.artistLine)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            likeDislikeButtons(track)
        }
    }

    private func likeDislikeButtons(_ track: Track) -> some View {
        let isLiked = player.likedTrackIds.contains(track.id)
        let isDisliked = player.dislikedTrackIds.contains(track.id)
        return HStack(spacing: 8) {
            Button {
                Task { await player.toggleLike(track) }
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isLiked ? settings.accentColor : .white.opacity(0.88))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)

            Button {
                Task { await player.toggleDislike(track) }
            } label: {
                Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isDisliked ? .white : .white.opacity(0.75))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private func moreMenuButton(_ track: Track) -> some View {
        Menu {
            if downloads.isDownloaded(track.id) {
                Button("Xóa bản tải xuống", systemImage: "trash", role: .destructive) {
                    downloads.removeDownload(videoId: track.id)
                }
            } else {
                Button("Tải nghe offline (.m4a)", systemImage: "arrow.down.circle") {
                    Task { await downloads.download(track: track) }
                }
            }
            Menu("Hẹn giờ ngủ", systemImage: "moon.zzz") {
                Button("Tắt hẹn giờ") { player.setSleepTimer(minutes: nil) }
                Button("15 phút") { player.setSleepTimer(minutes: 15) }
                Button("30 phút") { player.setSleepTimer(minutes: 30) }
                Button("45 phút") { player.setSleepTimer(minutes: 45) }
                Button("60 phút") { player.setSleepTimer(minutes: 60) }
            }
            Divider()
            Button {
                settings.ambientModeEnabled.toggle()
            } label: {
                Label(
                    settings.ambientModeEnabled ? "Tắt chế độ xung quanh" : "Bật chế độ xung quanh",
                    systemImage: settings.ambientModeEnabled ? "sun.max.fill" : "sun.max"
                )
            }
            Button("Cài đặt Aeri", systemImage: "gearshape") {
                showSettings = true
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white.opacity(0.88))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.12), in: Circle())
        }
    }

    // MARK: - Transport Controls (Shuffle · Prev · White Circle Play/Pause · Next · Repeat)

    private var transportControls: some View {
        HStack(spacing: 24) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(player.isShuffled ? settings.accentColor : .white.opacity(0.72))
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(.white)
                        .frame(width: 62, height: 62)
                        .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
                    if player.isLoading {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2.bold())
                            .foregroundStyle(.black)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
            }
            .buttonStyle(.plain)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                player.cycleRepeatMode()
            } label: {
                Image(systemName: player.repeatMode.symbolName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.72) : settings.accentColor)
            }
            .buttonStyle(.plain)
        }
    }

    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
            SystemVolumeSlider()
                .frame(height: 24)
            Image(systemName: "speaker.wave.3.fill")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
        }
    }

    // MARK: - Bottom Utility Bar (Lyrics · AirPlay · Queue)

    private var bottomUtilityBar: some View {
        HStack {
            Spacer()

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    mode = (mode == .lyrics) ? .artwork : .lyrics
                }
            } label: {
                Image(systemName: mode == .lyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(mode == .lyrics ? .black : .white.opacity(0.84))
                    .frame(width: 46, height: 34)
                    .background(mode == .lyrics ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)

            Spacer()

            AirPlayButton(tintColor: UIColor.white.withAlphaComponent(0.84))
                .frame(width: 46, height: 34)

            Spacer()

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    mode = (mode == .queue) ? .artwork : .queue
                }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(mode == .queue ? .black : .white.opacity(0.84))
                    .frame(width: 46, height: 34)
                    .background(mode == .queue ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)

            Spacer()
        }
    }

    private func statusBadge(for track: Track) -> String {
        if let rem = player.sleepTimerRemainingSeconds {
            return "NGỦ \(Track.formatTime(Double(rem)))"
        }
        if downloads.isDownloaded(track.id) {
            return "OFFLINE M4A"
        }
        if player.usedDataSaverForCurrentTrack {
            return "4G · TIẾT KIỆM"
        }
        return player.currentStreamQuality.badgeText
    }
}

/// YouTube-style Ambient Mode ("Chế độ xung quanh"): feathered edge-color glow radiating smoothly
/// from the album artwork into the dark backdrop without running any continuous per-frame shader loop.
private struct YouTubeAmbientHalo: View {
    let image: UIImage?
    let fallbackColor: Color
    let artRevision: Int
    let isPlaying: Bool
    let reduceAnimations: Bool

    var body: some View {
        ZStack {
            if let image {
                // Wide atmospheric color bleed spreading outward past the cover frame
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 356, height: 356)
                    .saturation(1.75)
                    .brightness(0.08)
                    .blur(radius: 54)
                    .opacity(isPlaying ? 0.70 : 0.36)
                    .mask(
                        RadialGradient(
                            colors: [.white, .white.opacity(0.65), .clear],
                            center: .center,
                            startRadius: 95,
                            endRadius: 245
                        )
                    )

                // Tight luminous edge bleed right behind the artwork borders
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 326, height: 326)
                    .saturation(1.45)
                    .brightness(0.04)
                    .blur(radius: 26)
                    .opacity(isPlaying ? 0.52 : 0.22)
            } else {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [fallbackColor.opacity(isPlaying ? 0.55 : 0.28), .clear],
                            center: .center,
                            startRadius: 60,
                            endRadius: 230
                        )
                    )
                    .frame(width: 440, height: 440)
            }
        }
        .frame(width: 480, height: 480)
        .drawingGroup()
        .allowsHitTesting(false)
        .scaleEffect(isPlaying ? 1.0 : 0.90)
        .animation(reduceAnimations ? nil : .easeInOut(duration: 0.65), value: artRevision)
        .animation(reduceAnimations ? nil : .easeInOut(duration: 0.45), value: isPlaying)
    }
}

/// Thin translucent Apple Music / Aeri scrubber bar (thickens smoothly while dragging).
private struct AppleMusicScrubber: View {
    let currentTime: Double
    let duration: Double
    let badgeText: String
    let onSeek: (Double) -> Void

    @State private var isDragging = false
    @State private var dragProgress: Double = 0

    private var displayedProgress: Double {
        if isDragging { return dragProgress }
        guard duration > 0 else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    private var displayedTime: Double {
        displayedProgress * duration
    }

    var body: some View {
        VStack(spacing: 7) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.24))
                    Capsule()
                        .fill(.white.opacity(isDragging ? 1.0 : 0.90))
                        .frame(width: width * displayedProgress)
                }
                .frame(height: isDragging ? 9 : 5)
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    isDragging = true
                                }
                            }
                            dragProgress = min(max(value.location.x / width, 0), 1)
                        }
                        .onEnded { value in
                            let finalProgress = min(max(value.location.x / width, 0), 1)
                            onSeek(finalProgress * duration)
                            withAnimation(.easeOut(duration: 0.18)) {
                                isDragging = false
                            }
                        }
                )
            }
            .frame(height: 16)

            HStack {
                Text(Track.formatTime(displayedTime))
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white.opacity(0.68))

                Spacer()

                Text(badgeText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                Spacer()

                let remaining = max(0, duration - displayedTime)
                Text("-\(Track.formatTime(remaining))")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white.opacity(0.68))
            }
        }
    }
}

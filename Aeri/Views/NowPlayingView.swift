import SwiftUI

struct NowPlayingView: View {
    private enum DisplayMode {
        case artwork
        case lyrics
        case queue
    }

    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.dismiss) private var dismiss

    @State private var mode: DisplayMode = .artwork
    @State private var backdropRotation: Double = 0

    var body: some View {
        ZStack {
            ambientBackdrop

            VStack(spacing: 0) {
                // Apple Music top drag grabber
                Capsule()
                    .fill(.white.opacity(0.36))
                    .frame(width: 38, height: 5)
                    .padding(.top, 10)
                    .padding(.bottom, mode == .artwork ? 16 : 12)
                    .onTapGesture { dismiss() }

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

                    // Bottom controls stay anchored across all modes
                    VStack(spacing: mode == .artwork ? 20 : 12) {
                        if mode == .artwork {
                            trackMetaRow(track)
                        }

                        AppleMusicScrubber(
                            currentTime: player.currentTime,
                            duration: max(player.duration, 1),
                            badgeText: downloads.isDownloaded(track.id) ? "OFFLINE M4A" : "AAC · HLS"
                        ) { targetSeconds in
                            player.seek(to: targetSeconds)
                        }

                        transportControls

                        if mode == .artwork {
                            volumeRow
                        }

                        bottomUtilityBar
                    }
                    .padding(.top, mode == .artwork ? 16 : 10)
                }
            }
            .padding(.horizontal, 26)
            .padding(.bottom, 18)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            withAnimation(.linear(duration: 28).repeatForever(autoreverses: false)) {
                backdropRotation = 360
            }
        }
    }

    // MARK: - Dynamic Ambient Blurred Artwork Backdrop

    private var ambientBackdrop: some View {
        ZStack {
            Color(red: 0.08, green: 0.08, blue: 0.1).ignoresSafeArea()
            if let url = player.currentTrack?.highResArtworkURL {
                AsyncImage(url: url) { phase in
                    if case let .success(image) = phase {
                        ZStack {
                            image
                                .resizable()
                                .scaledToFill()
                                .scaleEffect(1.6)
                                .rotationEffect(.degrees(backdropRotation))
                                .blur(radius: 72)
                                .saturation(1.65)
                                .opacity(0.68)

                            image
                                .resizable()
                                .scaledToFill()
                                .scaleEffect(1.3)
                                .rotationEffect(.degrees(-backdropRotation * 0.6))
                                .blur(radius: 90)
                                .blendMode(.plusLighter)
                                .opacity(0.28)
                        }
                        .ignoresSafeArea()
                    }
                }
            }
            LinearGradient(
                colors: [.black.opacity(0.22), .black.opacity(0.42), .black.opacity(0.68)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    // MARK: - Artwork Hero Mode

    private func artworkModeBody(_ track: Track) -> some View {
        VStack(spacing: 12) {
            Spacer(minLength: 4)
            ArtworkImage(
                url: track.highResArtworkURL ?? track.thumbnailURL,
                size: 320,
                cornerRadius: 14
            )
            .scaleEffect(player.isPlaying ? 1.0 : 0.82)
            .shadow(
                color: .black.opacity(player.isPlaying ? 0.48 : 0.25),
                radius: player.isPlaying ? 28 : 12,
                y: player.isPlaying ? 18 : 6
            )
            .animation(.spring(response: 0.5, dampingFraction: 0.72), value: player.isPlaying)

            if let err = player.playbackError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.red.opacity(0.65), in: Capsule())
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
        }
    }

    // MARK: - Compact Header (for Lyrics & Playing Next modes, exact Apple Music layout)

    private func compactHeaderRow(_ track: Track) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 52, cornerRadius: 8)
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                .onTapGesture {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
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
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            favoriteButton(track)
            moreMenuButton(track)
        }
    }

    // MARK: - Title + Favorite Star + Ellipsis Menu

    private func trackMetaRow(_ track: Track) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(track.title)
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(track.artistLine)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            favoriteButton(track)
            moreMenuButton(track)
        }
    }

    private func favoriteButton(_ track: Track) -> some View {
        let isFav = player.likedTrackIds.contains(track.id)
        return Button {
            Task { await player.toggleLike(track) }
        } label: {
            Image(systemName: isFav ? "star.fill" : "star")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isFav ? Color.accentColor : .white)
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.16), in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func moreMenuButton(_ track: Track) -> some View {
        Menu {
            if downloads.isDownloaded(track.id) {
                Button("Remove Download", systemImage: "trash", role: .destructive) {
                    downloads.removeDownload(videoId: track.id)
                }
            } else {
                Button("Download (.m4a)", systemImage: "arrow.down.circle") {
                    Task { await downloads.download(track: track) }
                }
            }
            Button(player.isShuffled ? "Turn Off Shuffle" : "Shuffle Queue", systemImage: "shuffle") {
                player.toggleShuffle()
            }
            Button("Repeat: \(player.repeatMode.rawValue.capitalized)", systemImage: player.repeatMode.symbolName) {
                player.cycleRepeatMode()
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.16), in: Circle())
        }
    }

    // MARK: - Transport Controls & System Volume

    private var transportControls: some View {
        HStack(spacing: 48) {
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    if player.isLoading {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 44, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 56, height: 56)
            }
            .buttonStyle(.plain)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 2)
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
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

    // MARK: - Apple Music Bottom 3-Icon Utility Bar (Lyrics · AirPlay · Queue)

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
                    .foregroundStyle(mode == .lyrics ? .black : .white.opacity(0.82))
                    .frame(width: 44, height: 34)
                    .background(mode == .lyrics ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            Spacer()

            AirPlayButton(tintColor: UIColor.white.withAlphaComponent(0.82))
                .frame(width: 44, height: 34)

            Spacer()

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    mode = (mode == .queue) ? .artwork : .queue
                }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(mode == .queue ? .black : .white.opacity(0.82))
                    .frame(width: 44, height: 34)
                    .background(mode == .queue ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            Spacer()
        }
    }
}

/// Signature Apple Music thin translucent scrubber bar (no thumb knob, thickens smoothly while dragging).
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
        VStack(spacing: 8) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.24))
                    Capsule()
                        .fill(.white.opacity(isDragging ? 1.0 : 0.86))
                        .frame(width: width * displayedProgress)
                }
                .frame(height: isDragging ? 10 : 6)
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                withAnimation(.easeOut(duration: 0.15)) {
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
                    .foregroundStyle(.white.opacity(0.65))

                Spacer()

                Text(badgeText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))

                Spacer()

                let remaining = max(0, duration - displayedTime)
                Text("-\(Track.formatTime(remaining))")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
        }
    }
}

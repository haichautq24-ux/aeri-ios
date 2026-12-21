import SwiftUI

struct NowPlayingView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.dismiss) private var dismiss

    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var isScrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        ZStack {
            backdropLayer

            VStack(spacing: 20) {
                topBar

                if showLyrics {
                    LyricsView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                } else {
                    artworkHero
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }

                if let track = player.currentTrack {
                    trackMetaRow(track)
                    scrubberBar
                    transportControls
                    bottomActionRow(track)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showQueue) {
            QueueSheetView()
                .presentationDetents([.medium, .large])
        }
    }

    private var backdropLayer: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let url = player.currentTrack?.highResArtworkURL {
                AsyncImage(url: url) { phase in
                    if case let .success(image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 64)
                            .opacity(0.45)
                            .ignoresSafeArea()
                    }
                }
            }
            LinearGradient(
                colors: [.black.opacity(0.35), .black.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.headline)
                    .frame(width: 36, height: 36)
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .buttonStyle(.plain)

            Spacer()

            Text(showLyrics ? "Lyrics" : "Now Playing")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer()

            AirPlayButton(tintColor: .white)
                .frame(width: 36, height: 36)
        }
    }

    private var artworkHero: some View {
        VStack(spacing: 12) {
            ArtworkImage(
                url: player.currentTrack?.highResArtworkURL ?? player.currentTrack?.thumbnailURL,
                size: 310,
                cornerRadius: 22
            )
            .scaleEffect(player.isPlaying ? 1.0 : 0.93)
            .shadow(color: .black.opacity(0.45), radius: 24, y: 14)
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: player.isPlaying)

            if let err = player.playbackError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
    }

    private func trackMetaRow(_ track: Track) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(track.title)
                    .font(.title3.bold())
                    .lineLimit(1)
                Text(track.artistLine)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                Task { await player.toggleLike(track) }
            } label: {
                let liked = player.likedTrackIds.contains(track.id)
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(liked ? .pink : .white)
                    .frame(width: 40, height: 40)
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .buttonStyle(.plain)
        }
    }

    private var scrubberBar: some View {
        VStack(spacing: 6) {
            let maxDur = max(player.duration, 1)
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubValue : min(player.currentTime, maxDur) },
                    set: { scrubValue = $0 }
                ),
                in: 0...maxDur,
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        player.seek(to: scrubValue)
                    }
                }
            )
            .tint(.white)

            HStack {
                Text(Track.formatTime(isScrubbing ? scrubValue : player.currentTime))
                Spacer()
                Text(Track.formatTime(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var transportControls: some View {
        HStack(spacing: 28) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.title3)
                    .foregroundStyle(player.isShuffled ? Color.accentColor : .white.opacity(0.75))
            }
            .buttonStyle(.plain)

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.title)
            }
            .buttonStyle(.plain)

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(.white)
                        .frame(width: 68, height: 68)
                    if player.isLoading {
                        ProgressView()
                            .tint(.black)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title.bold())
                            .foregroundStyle(.black)
                    }
                }
            }
            .buttonStyle(.plain)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.title)
            }
            .buttonStyle(.plain)

            Button {
                player.cycleRepeatMode()
            } label: {
                Image(systemName: player.repeatMode.symbolName)
                    .font(.title3)
                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.75) : Color.accentColor)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
    }

    private func bottomActionRow(_ track: Track) -> some View {
        HStack(spacing: 20) {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) {
                    showLyrics.toggle()
                }
            } label: {
                Label("Lyrics", systemImage: showLyrics ? "quote.bubble.fill" : "quote.bubble")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .foregroundStyle(showLyrics ? Color.accentColor : .white)
            }
            .glassEffect(.regular.interactive(), in: .capsule)
            .buttonStyle(.plain)

            Spacer()

            Button {
                if downloads.isDownloaded(track.id) {
                    downloads.removeDownload(videoId: track.id)
                } else {
                    Task { await downloads.download(track: track) }
                }
            } label: {
                if downloads.isDownloading(track.id) {
                    ProgressView()
                        .frame(width: 40, height: 40)
                } else {
                    Image(systemName: downloads.isDownloaded(track.id) ? "checkmark.circle.fill" : "arrow.down.circle")
                        .font(.title3)
                        .foregroundStyle(downloads.isDownloaded(track.id) ? .green : .white)
                        .frame(width: 40, height: 40)
                }
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .buttonStyle(.plain)

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .frame(width: 40, height: 40)
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .buttonStyle(.plain)
        }
    }
}

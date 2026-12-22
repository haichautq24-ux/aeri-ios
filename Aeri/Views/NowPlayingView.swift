import SwiftUI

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

    var onNavigate: ((BrowseTarget) -> Void)? = nil

    @State private var mode: DisplayMode = .artwork
    @State private var showSettings = false
    @State private var showCreditsSheet = false
    @State private var trackCredits: TrackCreditsInfo?
    @State private var isLoadingCredits = false
    @State private var resolvingArtistName: String?
    @State private var swipeOffset: CGFloat = 0
    @State private var isHorizontalSwiping = false
    @Namespace private var coverNamespace

    var body: some View {
        GeometryReader { geo in
            let safeWidth = max(geo.size.width, 320)
            let coverSize = min(safeWidth - 52, geo.size.height * 0.39, 324)
            let isCompactHeight = geo.size.height < 740

            VStack(spacing: 0) {
                grabberHeader
                    .padding(.top, 10)
                    .padding(.bottom, mode == .artwork ? (isCompactHeight ? 6 : 12) : 10)

                if let track = player.currentTrack {
                    if mode == .artwork {
                        artworkModeBody(track, coverSize: coverSize, containerWidth: safeWidth)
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

                    VStack(spacing: mode == .artwork ? (isCompactHeight ? 14 : 18) : 12) {
                        if mode == .artwork {
                            appleMusicMetaRow(track)
                        }

                        AppleMusicScrubber(
                            currentTime: player.currentTime,
                            duration: max(player.duration, 1),
                            badgeText: statusBadge(for: track)
                        ) { targetSeconds in
                            player.seek(to: targetSeconds)
                        }

                        appleMusicTransportControls

                        if mode == .artwork {
                            volumeRow
                        }

                        bottomUtilityBar
                    }
                    .padding(.top, mode == .artwork ? (isCompactHeight ? 8 : 14) : 10)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, max(14, geo.safeAreaInsets.bottom > 0 ? 10 : 18))
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .clipped()
        }
        .background {
            AmbientBackdropView(isNowPlaying: true)
        }
        .preferredColorScheme(.dark)
        .task(id: player.currentTrack?.id) {
            await loadCreditsForCurrentTrack()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showCreditsSheet) {
            if let track = player.currentTrack {
                TrackCreditsSheetView(
                    track: track,
                    credits: trackCredits,
                    isLoading: isLoadingCredits,
                    resolvingArtistName: resolvingArtistName,
                    onSelectArtist: { artist in
                        Task { await navigateToArtist(artist) }
                    },
                    onSelectAlbum: { album in
                        navigateAndDismiss(to: .album(id: album.id))
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(.ultraThinMaterial)
            }
        }
    }

    // MARK: - Top Grabber (Clean Apple Music Header)

    private var grabberHeader: some View {
        Button {
            dismiss()
        } label: {
            Capsule()
                .fill(.white.opacity(0.38))
                .frame(width: 40, height: 5)
                .padding(.vertical, 6)
                .padding(.horizontal, 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Apple Music Hero Artwork + YouTube Ambient Mode Glow + Swipe to Skip (Portrait-Fit)

    private func artworkModeBody(_ track: Track, coverSize: CGFloat, containerWidth: CGFloat) -> some View {
        let swipeProgress = min(abs(swipeOffset) / 90.0, 1.0)
        return VStack(spacing: 10) {
            Spacer(minLength: 4)

            ZStack {
                // Subtle directional indicator peeking behind artwork during horizontal swipe
                if abs(swipeOffset) > 12 {
                    HStack {
                        if swipeOffset > 12 {
                            Image(systemName: "backward.fill")
                                .font(.title2.bold())
                                .foregroundStyle(.white.opacity(0.35 + 0.55 * swipeProgress))
                                .padding(.leading, 8)
                            Spacer()
                        } else {
                            Spacer()
                            Image(systemName: "forward.fill")
                                .font(.title2.bold())
                                .foregroundStyle(.white.opacity(0.35 + 0.55 * swipeProgress))
                                .padding(.trailing, 8)
                        }
                    }
                    .frame(width: coverSize)
                    .allowsHitTesting(false)
                }

                CrossfadingCoverView(
                    url: track.highResArtworkURL ?? track.thumbnailURL,
                    size: coverSize,
                    cornerRadius: 14
                )
                .background {
                    if settings.ambientModeEnabled {
                        ambientGlowHalo(coverSize: coverSize)
                    }
                }
                .matchedGeometryEffect(id: "np-cover", in: coverNamespace)
                .scaleEffect(player.isPlaying ? 1.0 : 0.85)
                .offset(x: swipeOffset)
                .rotationEffect(.degrees(Double(swipeOffset) / 38.0))
                .opacity(1.0 - 0.18 * swipeProgress)
                .shadow(
                    color: .black.opacity(player.isPlaying ? 0.50 : 0.24),
                    radius: player.isPlaying ? 28 : 12,
                    y: player.isPlaying ? 16 : 6
                )
                .animation(
                    settings.reduceAnimations ? nil : .spring(response: 0.46 / max(settings.animationSpeed, 0.25), dampingFraction: 0.76),
                    value: player.isPlaying
                )
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(horizontalTrackSwipeGesture(containerWidth: containerWidth))

            if let err = player.playbackError {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.red.opacity(0.75), in: Capsule())
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
        }
    }

    /// Horizontal swipe gesture on the artwork stage to skip to next/previous song
    /// without interfering with vertical sheet dismissal.
    private func horizontalTrackSwipeGesture(containerWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if !isHorizontalSwiping {
                    guard abs(dx) > abs(dy) * 1.15 else { return }
                    isHorizontalSwiping = true
                }
                // Soft rubber-band damping for smooth physical feel
                swipeOffset = max(-containerWidth * 0.45, min(containerWidth * 0.45, dx * 0.78))
            }
            .onEnded { value in
                guard isHorizontalSwiping else {
                    swipeOffset = 0
                    return
                }
                isHorizontalSwiping = false
                let dx = value.translation.width
                let predicted = value.predictedEndTranslation.width
                let triggerNext = dx < -60 || predicted < -115
                let triggerPrev = dx > 60 || predicted > 115

                if triggerNext || triggerPrev {
                    let haptic = UIImpactFeedbackGenerator(style: .light)
                    haptic.impactOccurred()

                    let exitX: CGFloat = triggerNext ? -containerWidth * 0.55 : containerWidth * 0.55
                    let entryX: CGFloat = triggerNext ? containerWidth * 0.28 : -containerWidth * 0.28

                    withAnimation(.easeIn(duration: 0.14)) {
                        swipeOffset = exitX
                    }
                    if triggerNext {
                        player.next()
                    } else {
                        player.previous()
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(130))
                        swipeOffset = entryX
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                            swipeOffset = 0
                        }
                    }
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                        swipeOffset = 0
                    }
                }
            }
    }

    /// YouTube-style Ambient Mode halo scaled proportionally to fit portrait phone screens cleanly.
    @ViewBuilder
    private func ambientGlowHalo(coverSize: CGFloat) -> some View {
        let glowOpacity: Double = player.isPlaying ? 0.74 : 0.44
        let glowScale: CGFloat = player.isPlaying ? 1.0 : 0.88
        let imageFrame = coverSize * 1.12
        let outerFrame = coverSize * 1.32

        Group {
            if let cover = player.currentCoverImage {
                Image(uiImage: cover)
                    .resizable()
                    .scaledToFill()
                    .frame(width: imageFrame, height: imageFrame)
                    .clipped()
                    .saturation(1.65)
                    .brightness(0.06)
                    .blur(radius: 48)
                    .opacity(glowOpacity)
                    .mask(
                        RadialGradient(
                            stops: [
                                .init(color: .white, location: 0.22),
                                .init(color: .white.opacity(0.60), location: 0.58),
                                .init(color: .clear, location: 1.0)
                            ],
                            center: .center,
                            startRadius: coverSize * 0.12,
                            endRadius: outerFrame * 0.50
                        )
                    )
                    .frame(width: outerFrame, height: outerFrame)
                    .id(player.artRevision)
                    .transition(.opacity)
            } else if let art = player.processedArt {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                art.accentColor.opacity(0.55),
                                art.primaryColor.opacity(0.32),
                                .clear
                            ],
                            center: .center,
                            startRadius: 16,
                            endRadius: outerFrame * 0.48
                        )
                    )
                    .frame(width: outerFrame, height: outerFrame)
            }
        }
        .scaleEffect(glowScale)
        .allowsHitTesting(false)
        .animation(settings.reduceAnimations ? nil : .easeInOut(duration: 0.65), value: player.artRevision)
        .animation(settings.reduceAnimations ? nil : .easeInOut(duration: 0.45), value: player.isPlaying)
    }

    // MARK: - Compact Header (Lyrics & Queue modes, Apple Music style)

    private func compactHeaderRow(_ track: Track) -> some View {
        HStack(spacing: 12) {
            CrossfadingCoverView(url: track.highResArtworkURL ?? track.thumbnailURL, size: 52, cornerRadius: 8)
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

                Button {
                    showCreditsSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(creditsSubtitle(for: track))
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 8)
            appleMusicActionButtons(track)
        }
    }

    // MARK: - Apple Music Title + Tappable Artist/Album Credits Link + Liquid Glass Buttons

    private func appleMusicMetaRow(_ track: Track) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(track.title)
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if track.isExplicit {
                        Text("E")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 3.5))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                }

                // Tappable link to related people (artists/collaborators) & album
                Button {
                    showCreditsSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Text(creditsSubtitle(for: track))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 6)
            appleMusicActionButtons(track)
        }
    }

    private func creditsSubtitle(for track: Track) -> String {
        let artistsText: String = {
            if let artists = trackCredits?.artists, !artists.isEmpty {
                return artists.map(\.name).joined(separator: ", ")
            }
            return track.artistLine
        }()
        if let albumTitle = trackCredits?.album?.title ?? track.albumTitle,
           !albumTitle.isEmpty,
           albumTitle.lowercased() != track.title.lowercased() {
            return "\(artistsText) — \(albumTitle)"
        }
        return artistsText
    }

    private func appleMusicActionButtons(_ track: Track) -> some View {
        let isLiked = player.likedTrackIds.contains(track.id)
        return HStack(spacing: 10) {
            Button {
                Task { await player.toggleLike(track) }
            } label: {
                Image(systemName: isLiked ? "heart.fill" : "heart")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isLiked ? settings.accentColor : .white.opacity(0.92))
                    .frame(width: 34, height: 34)
                    .aeriLiquidGlass(in: Circle(), tint: isLiked ? settings.accentColor.opacity(0.22) : nil, interactive: true)
            }
            .buttonStyle(.plain)

            moreMenuButton(track)
        }
    }

    private func moreMenuButton(_ track: Track) -> some View {
        let isDisliked = player.dislikedTrackIds.contains(track.id)
        return Menu {
            Button("Nghệ sĩ & Đĩa nhạc liên quan", systemImage: "person.2.wave.2") {
                showCreditsSheet = true
            }

            if let firstArtist = (trackCredits?.artists ?? track.artists).first {
                Button("Đi tới \(firstArtist.name)", systemImage: "music.mic") {
                    Task { await navigateToArtist(firstArtist) }
                }
            }

            if let album = trackCredits?.album {
                Button("Đi tới đĩa nhạc: \(album.title)", systemImage: "square.stack") {
                    navigateAndDismiss(to: .album(id: album.id))
                }
            }

            Divider()

            Button(
                isDisliked ? "Bỏ không thích" : "Đề xuất ít bài giống vậy",
                systemImage: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown"
            ) {
                Task { await player.toggleDislike(track) }
            }

            if downloads.isDownloaded(track.id) {
                Button("Xóa bản tải xuống", systemImage: "trash", role: .destructive) {
                    downloads.removeDownload(videoId: track.id)
                }
            } else {
                Button("Tải nghe offline (.m4a)", systemImage: "arrow.down.circle") {
                    Task { await downloads.download(track: track) }
                }
            }

            Divider()

            Button(
                settings.ambientModeEnabled ? "Tắt chế độ xung quanh" : "Bật chế độ xung quanh",
                systemImage: settings.ambientModeEnabled ? "sun.max.fill" : "sun.max"
            ) {
                settings.ambientModeEnabled.toggle()
            }

            Menu("Hẹn giờ ngủ", systemImage: "moon.zzz") {
                Button("Tắt hẹn giờ") { player.setSleepTimer(minutes: nil) }
                Button("15 phút") { player.setSleepTimer(minutes: 15) }
                Button("30 phút") { player.setSleepTimer(minutes: 30) }
                Button("45 phút") { player.setSleepTimer(minutes: 45) }
                Button("60 phút") { player.setSleepTimer(minutes: 60) }
            }

            Divider()

            Button("Cài đặt Vybe", systemImage: "gearshape") {
                showSettings = true
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 34, height: 34)
                .aeriLiquidGlass(in: Circle(), interactive: true)
        }
    }

    // MARK: - Apple Music Transport Controls

    private var appleMusicTransportControls: some View {
        HStack(spacing: 16) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(player.isShuffled ? settings.accentColor : .white.opacity(0.72))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    if player.isLoading {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.15)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40, weight: .bold))
                            .foregroundStyle(.white)
                            .contentTransition(.symbolEffect(.replace))
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .frame(width: 68, height: 68)
                .aeriLiquidGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                player.cycleRepeatMode()
            } label: {
                Image(systemName: player.repeatMode.symbolName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(player.repeatMode == .off ? .white.opacity(0.72) : settings.accentColor)
                    .frame(width: 34, height: 34)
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

    // MARK: - Apple Music Bottom Utility Bar (Lyrics · AirPlay · Queue)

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
                    .frame(width: 48, height: 36)
                    .background(
                        mode == .lyrics ? Color.white.opacity(0.92) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
            }
            .buttonStyle(.plain)

            Spacer()

            AirPlayButton(tintColor: UIColor.white.withAlphaComponent(0.84))
                .frame(width: 48, height: 36)

            Spacer()

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    mode = (mode == .queue) ? .artwork : .queue
                }
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(mode == .queue ? .black : .white.opacity(0.84))
                    .frame(width: 48, height: 36)
                    .background(
                        mode == .queue ? Color.white.opacity(0.92) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
            }
            .buttonStyle(.plain)

            Spacer()
        }
    }

    // MARK: - Credits & Navigation Helpers

    private func loadCreditsForCurrentTrack() async {
        guard let track = player.currentTrack else {
            trackCredits = nil
            return
        }
        isLoadingCredits = true
        let fetched: TrackCreditsInfo
        if SpotifyClient.isSpotifyId(track.id) {
            fetched = await SpotifyClient.shared.fetchTrackCredits(for: track)
        } else {
            fetched = await InnerTubeClient.shared.fetchTrackCredits(for: track)
        }
        guard !Task.isCancelled, player.currentTrack?.id == track.id else { return }
        trackCredits = fetched
        isLoadingCredits = false
    }

    private func navigateToArtist(_ artist: ArtistLink) async {
        if let browseId = artist.browseId, !browseId.isEmpty {
            navigateAndDismiss(to: .artist(id: browseId))
            return
        }
        resolvingArtistName = artist.name
        let resolvedId: String?
        if SessionStore.shared.isSignedIn {
            if let spId = await SpotifyClient.shared.resolveArtistId(named: artist.name) {
                resolvedId = spId
            } else {
                resolvedId = await InnerTubeClient.shared.resolveArtistBrowseId(named: artist.name)
            }
        } else {
            resolvedId = await InnerTubeClient.shared.resolveArtistBrowseId(named: artist.name)
        }
        resolvingArtistName = nil
        if let resolvedId, !resolvedId.isEmpty {
            navigateAndDismiss(to: .artist(id: resolvedId))
        }
    }

    private func navigateAndDismiss(to target: BrowseTarget) {
        showCreditsSheet = false
        if let onNavigate {
            onNavigate(target)
        } else {
            dismiss()
        }
    }

    private func statusBadge(for track: Track) -> String {
        if let rem = player.sleepTimerRemainingSeconds {
            return "NGỦ \(Track.formatTime(Double(rem)))"
        }
        if downloads.isDownloaded(track.id) {
            return "OFFLINE M4A"
        }
        return player.activeStreamBadge
    }
}

// MARK: - Apple Music-Style Related Artists & Album Sheet

private struct TrackCreditsSheetView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    let track: Track
    let credits: TrackCreditsInfo?
    let isLoading: Bool
    let resolvingArtistName: String?
    let onSelectArtist: (ArtistLink) -> Void
    let onSelectAlbum: (AlbumLink) -> Void

    private var displayedArtists: [ArtistLink] {
        let list = credits?.artists ?? track.artists
        if !list.isEmpty { return list }
        let fallback = track.artistLine
        if !fallback.isEmpty && fallback != "Nghệ sĩ không rõ" {
            return [ArtistLink(name: fallback, browseId: nil)]
        }
        return []
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Track summary header
                    HStack(spacing: 14) {
                        ArtworkImage(url: track.highResArtworkURL ?? track.thumbnailURL, size: 64, cornerRadius: 10)
                            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                Text(track.artistLine)
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(1)
                                if let year = credits?.yearOrMeta {
                                    Text("• \(year)")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.55))
                                }
                            }
                        }
                        Spacer()
                    }
                    .padding(14)
                    .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                    // Related Artists / Collaborators section
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Nghệ sĩ & Người liên quan")
                                .font(.headline)
                                .foregroundStyle(.white)
                            Spacer()
                            if isLoading {
                                ProgressView()
                                    .tint(.white)
                                    .controlSize(.small)
                            }
                        }

                        if displayedArtists.isEmpty {
                            Text("Chưa có thông tin nghệ sĩ liên kết cho bài hát này.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.6))
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else {
                            VStack(spacing: 8) {
                                ForEach(displayedArtists) { artist in
                                    Button {
                                        onSelectArtist(artist)
                                    } label: {
                                        HStack(spacing: 12) {
                                            Image(systemName: "music.mic.circle.fill")
                                                .font(.title2)
                                                .foregroundStyle(settings.accentColor)
                                                .frame(width: 40, height: 40)

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(artist.name)
                                                    .font(.body.weight(.semibold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                Text("Nghệ sĩ thực hiện • Xem trang nghệ sĩ")
                                                    .font(.caption)
                                                    .foregroundStyle(.white.opacity(0.62))
                                            }

                                            Spacer()

                                            if resolvingArtistName == artist.name {
                                                ProgressView()
                                                    .tint(.white)
                                                    .controlSize(.small)
                                            } else {
                                                Image(systemName: "chevron.right")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.white.opacity(0.5))
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .contentShape(Rectangle())
                                        .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Album containing the currently playing song
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Đĩa nhạc (Album)")
                            .font(.headline)
                            .foregroundStyle(.white)

                        if let album = credits?.album {
                            Button {
                                onSelectAlbum(album)
                            } label: {
                                HStack(spacing: 12) {
                                    ArtworkImage(
                                        url: album.highResArtworkURL ?? track.highResArtworkURL ?? track.thumbnailURL,
                                        size: 54,
                                        cornerRadius: 10
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(album.title)
                                            .font(.body.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(2)
                                        Text("Mở toàn bộ đĩa nhạc")
                                            .font(.caption)
                                            .foregroundStyle(settings.accentColor)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.5))
                                }
                                .padding(12)
                                .contentShape(Rectangle())
                                .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
                            }
                            .buttonStyle(.plain)
                        } else if isLoading {
                            HStack(spacing: 10) {
                                ProgressView().tint(.white).controlSize(.small)
                                Text("Đang tìm đĩa nhạc chứa bài hát này...")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.68))
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else {
                            Text("Bài hát phát hành dạng đĩa đơn hoặc chưa gắn với album công khai.")
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.6))
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    // Playback technical badge info
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Thông tin phát")
                            .font(.headline)
                            .foregroundStyle(.white)
                        HStack {
                            Label(player.activeStreamBadge, systemImage: "waveform")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.82))
                            Spacer()
                            if let provider = player.currentLyrics?.providerName {
                                Text("Lời: \(provider)")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.62))
                            }
                        }
                        .padding(14)
                        .aeriLiquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(18)
            }
            .navigationTitle("Chi tiết bài hát")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Xong") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

/// Thin translucent Apple Music scrubber bar (thickens smoothly while dragging).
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
                        .fill(.white.opacity(isDragging ? 1.0 : 0.92))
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
                    .foregroundStyle(.white.opacity(0.72))

                Spacer()

                Text(badgeText)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.84))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .aeriLiquidGlass(in: Capsule())

                Spacer()

                let remaining = max(0, duration - displayedTime)
                Text("-\(Track.formatTime(remaining))")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
    }
}

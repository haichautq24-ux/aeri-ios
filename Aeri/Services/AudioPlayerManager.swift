import AVFoundation
import Foundation
import MediaPlayer
import Observation
import UIKit

@Observable
@MainActor
final class AudioPlayerManager {
    static let shared = AudioPlayerManager()

    private(set) var queue: [Track] = []
    private(set) var currentIndex: Int = -1
    private(set) var isPlaying: Bool = false
    private(set) var isLoading: Bool = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var isShuffled: Bool = false
    private(set) var repeatMode: RepeatMode = .off
    private(set) var currentLyrics: LyricsResult?
    private(set) var isLoadingLyrics: Bool = false
    private(set) var likedTracks: [Track] = []
    private(set) var likedTrackIds: Set<String> = []
    private(set) var dislikedTrackIds: Set<String> = []
    private(set) var sleepTimerRemainingSeconds: Int?
    private(set) var processedArt: ProcessedArt?
    private(set) var artRevision: Int = 0
    private(set) var currentCoverImage: UIImage?
    private(set) var activeStreamBadge: String = AudioQuality.high.badgeLabel
    var playbackError: String?

    /// Frame-accurate playback clock for 60/120fps Karaoke word sweeps (`karaoke.rs`).
    func livePlaybackTime() -> Double {
        guard player.currentItem != nil else { return currentTime }
        let sec = player.currentTime().seconds
        if sec.isFinite && sec >= 0 {
            return sec
        }
        return currentTime
    }

    var currentTrack: Track? {
        guard currentIndex >= 0, currentIndex < queue.count else { return nil }
        return queue[currentIndex]
    }

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var playTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var currentArtwork: MPMediaItemArtwork?
    private var didTriggerCrossfade = false
    private var lastCheckpointDate: Date = .distantPast
    private var pendingResumeOffset: Double = 0
    private var activeSourcePlaylist: SavedPlaylistRecord?
    private var playlistOriginalCount: Int?
    private var upNextTask: Task<Void, Never>?
    private var infiniteExpansionCount: Int = 0
    private var isExpandingInfiniteQueue: Bool = false

    private struct SavedPlaybackState: Codable {
        let queue: [Track]
        let index: Int
        let position: Double
        let duration: Double?
    }

    init() {
        configureAudioSession()
        configureRemoteCommands()
        installTimeObserver()
        observeInterruptions()
        observeAppLifecycle()
        loadLikedTracks()
        restoreSavedPlaybackIfEnabled()
    }

    // MARK: - Playback Controls

    func play(track: Track, inQueue tracks: [Track]? = nil, sourcePlaylist: SavedPlaylistRecord? = nil) {
        if player.currentItem == nil, currentTrack?.id == track.id, pendingResumeOffset > 0.2 {
            let resume = pendingResumeOffset
            pendingResumeOffset = 0
            startCurrentTrack(resumeAt: resume)
            return
        }
        pendingResumeOffset = 0
        activeSourcePlaylist = sourcePlaylist
        playlistOriginalCount = sourcePlaylist != nil ? tracks?.count : nil
        infiniteExpansionCount = 0
        isExpandingInfiniteQueue = false
        upNextTask?.cancel()
        let settings = SettingsStore.shared
        if let tracks, !tracks.isEmpty {
            let filtered = settings.hideExplicit ? tracks.filter { !$0.isExplicit || $0.id == track.id } : tracks
            queue = filtered
            if let idx = filtered.firstIndex(where: { $0.id == track.id }) {
                currentIndex = idx
            } else {
                queue.insert(track, at: 0)
                currentIndex = 0
            }
            if sourcePlaylist != nil {
                playlistOriginalCount = queue.count
            }
        } else {
            queue = [track]
            currentIndex = 0
            if settings.autoplay {
                upNextTask = Task { await expandInfiniteQueue(seed: track) }
            }
        }
        startCurrentTrack()
    }

    /// Plays a track selected from Search and builds an infinite Spotify-style Up Next queue
    /// right behind it (explicitly keeping remixes and covers).
    func playFromSearch(track: Track) {
        pendingResumeOffset = 0
        activeSourcePlaylist = nil
        playlistOriginalCount = nil
        infiniteExpansionCount = 0
        isExpandingInfiniteQueue = false
        upNextTask?.cancel()
        queue = [track]
        currentIndex = 0
        startCurrentTrack()
        upNextTask = Task { await expandInfiniteQueue(seed: track) }
    }

    func playQueue(_ tracks: [Track], startAt index: Int = 0, shuffle: Bool = false, sourcePlaylist: SavedPlaylistRecord? = nil) {
        let settings = SettingsStore.shared
        let source = settings.hideExplicit ? tracks.filter { !$0.isExplicit } : tracks
        guard !source.isEmpty else { return }
        pendingResumeOffset = 0
        activeSourcePlaylist = sourcePlaylist
        playlistOriginalCount = sourcePlaylist != nil ? source.count : nil
        infiniteExpansionCount = 0
        isExpandingInfiniteQueue = false
        upNextTask?.cancel()

        if shuffle {
            queue = source.shuffled()
            isShuffled = true
            currentIndex = 0
            if settings.smartShuffle, let first = queue.first {
                upNextTask = Task { await mixSmartShuffleRecommendations(seed: first) }
            }
        } else {
            queue = source
            isShuffled = false
            currentIndex = max(0, min(index, source.count - 1))
        }
        startCurrentTrack()
    }

    func playNext(_ track: Track) {
        guard !queue.isEmpty else {
            play(track: track)
            return
        }
        let insertIdx = min(currentIndex + 1, queue.count)
        queue.insert(track, at: insertIdx)
    }

    func appendToQueue(_ track: Track) {
        if queue.isEmpty {
            play(track: track)
        } else {
            queue.append(track)
        }
    }

    func jumpToQueueIndex(_ index: Int) {
        guard index >= 0, index < queue.count else { return }
        currentIndex = index
        startCurrentTrack()
    }

    func removeFromQueue(at offsets: IndexSet) {
        for idx in offsets.sorted(by: >) {
            guard idx != currentIndex, idx < queue.count else { continue }
            queue.remove(at: idx)
            if idx < currentIndex { currentIndex -= 1 }
        }
    }

    /// Removes a single non-active track from the queue and returns it with its original index for Undo.
    @discardableResult
    func removeTrackFromQueue(at index: Int) -> (track: Track, originalIndex: Int)? {
        guard let result = Self.queueAfterRemoving(queue: queue, currentIndex: currentIndex, removeIndex: index) else {
            return nil
        }
        queue = result.queue
        currentIndex = result.currentIndex
        persistPlaybackState()
        ensureInfiniteQueueIfNeeded()
        return (result.removed, index)
    }

    /// Restores a previously deleted track back to its exact original queue position (Undo action).
    func restoreRemovedTrack(_ track: Track, at originalIndex: Int) {
        let result = Self.queueAfterRestoring(
            queue: queue,
            currentIndex: currentIndex,
            track: track,
            originalIndex: originalIndex
        )
        queue = result.queue
        currentIndex = result.currentIndex
        persistPlaybackState()
    }

    /// Moves an existing track in the queue directly after the currently playing song (`currentIndex + 1`).
    func prioritizeNextInQueue(at index: Int) {
        guard let result = Self.queueAfterPrioritizingNext(
            queue: queue,
            currentIndex: currentIndex,
            targetIndex: index
        ) else { return }
        queue = result.queue
        currentIndex = result.currentIndex
        persistPlaybackState()
    }

    nonisolated static func queueAfterRemoving(
        queue: [Track],
        currentIndex: Int,
        removeIndex: Int
    ) -> (queue: [Track], currentIndex: Int, removed: Track)? {
        guard removeIndex >= 0, removeIndex < queue.count, removeIndex != currentIndex else {
            return nil
        }
        var copy = queue
        let removed = copy.remove(at: removeIndex)
        let newCurrent = removeIndex < currentIndex ? currentIndex - 1 : currentIndex
        return (copy, newCurrent, removed)
    }

    nonisolated static func queueAfterRestoring(
        queue: [Track],
        currentIndex: Int,
        track: Track,
        originalIndex: Int
    ) -> (queue: [Track], currentIndex: Int) {
        var copy = queue
        let insertIdx = max(0, min(originalIndex, copy.count))
        copy.insert(track, at: insertIdx)
        let newCurrent = (currentIndex >= 0 && insertIdx <= currentIndex) ? currentIndex + 1 : currentIndex
        return (copy, newCurrent)
    }

    nonisolated static func queueAfterPrioritizingNext(
        queue: [Track],
        currentIndex: Int,
        targetIndex: Int
    ) -> (queue: [Track], currentIndex: Int)? {
        guard currentIndex >= 0, currentIndex < queue.count,
              targetIndex >= 0, targetIndex < queue.count,
              targetIndex != currentIndex else {
            return nil
        }
        var copy = queue
        let track = copy.remove(at: targetIndex)
        let adjustedCurrent = targetIndex < currentIndex ? currentIndex - 1 : currentIndex
        let insertIdx = min(adjustedCurrent + 1, copy.count)
        copy.insert(track, at: insertIdx)
        return (copy, adjustedCurrent)
    }

    func moveInQueue(from source: IndexSet, to destination: Int) {
        let activeId = currentTrack?.id
        queue.move(fromOffsets: source, toOffset: destination)
        if let activeId, let newIdx = queue.firstIndex(where: { $0.id == activeId }) {
            currentIndex = newIdx
        }
        persistPlaybackState()
    }

    /// Moves a single track inside the queue (used by live long-press drag reordering)
    /// while keeping `currentIndex` accurately pinned to the playing song.
    func moveQueueItem(from sourceIndex: Int, to destinationIndex: Int) {
        guard let result = Self.queueAfterMoving(
            queue: queue,
            currentIndex: currentIndex,
            from: sourceIndex,
            to: destinationIndex
        ) else { return }
        queue = result.queue
        currentIndex = result.currentIndex
        persistPlaybackState()
    }

    nonisolated static func queueAfterMoving(
        queue: [Track],
        currentIndex: Int,
        from sourceIndex: Int,
        to destinationIndex: Int
    ) -> (queue: [Track], currentIndex: Int)? {
        guard sourceIndex >= 0, sourceIndex < queue.count,
              destinationIndex >= 0, destinationIndex < queue.count,
              sourceIndex != destinationIndex else {
            return nil
        }
        var copy = queue
        let moved = copy.remove(at: sourceIndex)
        copy.insert(moved, at: destinationIndex)

        let newCurrent: Int
        if sourceIndex == currentIndex {
            newCurrent = destinationIndex
        } else if sourceIndex < currentIndex && destinationIndex >= currentIndex {
            newCurrent = currentIndex - 1
        } else if sourceIndex > currentIndex && destinationIndex <= currentIndex {
            newCurrent = currentIndex + 1
        } else {
            newCurrent = currentIndex
        }
        return (copy, newCurrent)
    }

    func togglePlayPause() {
        guard currentTrack != nil else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            let exact = livePlaybackTime()
            if exact > 0 { currentTime = exact }
            persistPlaybackState(forceSync: true)
        } else {
            if player.currentItem == nil {
                let resumePosition = max(pendingResumeOffset, currentTime)
                pendingResumeOffset = 0
                startCurrentTrack(resumeAt: resumePosition)
                return
            }
            try? AVAudioSession.sharedInstance().setActive(true)
            player.playImmediately(atRate: Float(SettingsStore.shared.playbackSpeed))
            isPlaying = true
            persistPlaybackState()
        }
        updateNowPlayingInfo()
    }

    func applyPlaybackSpeed(_ speed: Double) {
        if isPlaying {
            player.rate = Float(speed)
            updateNowPlayingInfo()
        }
    }

    func next() {
        guard !queue.isEmpty else { return }
        if repeatMode == .one {
            seek(to: 0)
            player.playImmediately(atRate: Float(SettingsStore.shared.playbackSpeed))
            isPlaying = true
            return
        }
        if currentIndex + 1 < queue.count {
            currentIndex += 1
            startCurrentTrack()
        } else if repeatMode == .all {
            currentIndex = 0
            startCurrentTrack()
        } else if SettingsStore.shared.autoplay, let current = currentTrack {
            Task {
                if let activeTask = upNextTask {
                    await activeTask.value
                }
                if currentIndex + 1 >= queue.count {
                    await expandInfiniteQueue(seed: current)
                }
                if currentIndex + 1 < queue.count {
                    currentIndex += 1
                    startCurrentTrack()
                }
            }
        }
    }

    func previous() {
        if currentTime > 3.0 {
            seek(to: 0)
            return
        }
        guard !queue.isEmpty else { return }
        if currentIndex > 0 {
            currentIndex -= 1
            startCurrentTrack()
        } else if repeatMode == .all {
            currentIndex = queue.count - 1
            startCurrentTrack()
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(duration, 1)))
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
        persistPlaybackState()
        updateNowPlayingInfo()
    }

    func toggleShuffle() {
        isShuffled.toggle()
        guard isShuffled, let active = currentTrack, queue.count > 2 else { return }
        let settings = SettingsStore.shared
        if settings.shuffleOnlyUnplayed {
            let playedAndCurrent = Array(queue[...currentIndex])
            let upcoming = Array(queue[(currentIndex + 1)...]).shuffled()
            queue = playedAndCurrent + upcoming
        } else {
            var rest = queue
            rest.remove(at: currentIndex)
            rest.shuffle()
            queue = [active] + rest
            currentIndex = 0
        }
        if settings.smartShuffle {
            Task { await mixSmartShuffleRecommendations(seed: active) }
        }
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next
    }

    // MARK: - Like / Dislike (persisted locally + synced to YouTube Music when signed in)

    private var likedTracksFileURL: URL {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let dir = appSupport.appendingPathComponent("Aeri", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("liked_tracks.json")
    }

    private func loadLikedTracks() {
        guard let data = try? Data(contentsOf: likedTracksFileURL),
              let decoded = try? JSONDecoder().decode([Track].self, from: data) else {
            return
        }
        likedTracks = decoded
        likedTrackIds = Set(decoded.map(\.id))
    }

    private func saveLikedTracks() {
        let snapshot = likedTracks
        let targetURL = likedTracksFileURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: targetURL, options: .atomic)
            }
        }
    }

    func syncLikedTrackIds(_ ids: [String]) {
        likedTrackIds.formUnion(ids)
    }

    func syncLikedTracks(_ tracks: [Track]) {
        let merged = RecommendationEngine.deduplicateTracks(likedTracks + tracks)
        likedTracks = merged
        likedTrackIds = Set(merged.map(\.id))
        saveLikedTracks()
    }

    func toggleLike(_ track: Track) async {
        let willLike = !likedTrackIds.contains(track.id)
        if willLike {
            likedTrackIds.insert(track.id)
            dislikedTrackIds.remove(track.id)
            likedTracks.removeAll { $0.id == track.id }
            likedTracks.insert(track, at: 0)
        } else {
            likedTrackIds.remove(track.id)
            likedTracks.removeAll { $0.id == track.id }
        }
        saveLikedTracks()

        // Sync to Spotify Liked Songs in background when signed in without reverting local Liked Songs
        if SessionStore.shared.isSignedIn, SpotifyClient.isSpotifyId(track.id) {
            try? await SpotifyClient.shared.setTrackLiked(trackId: track.id, liked: willLike)
        }
    }

    func toggleDislike(_ track: Track) async {
        let willDislike = !dislikedTrackIds.contains(track.id)
        if willDislike {
            dislikedTrackIds.insert(track.id)
            likedTrackIds.remove(track.id)
            likedTracks.removeAll { $0.id == track.id }
            saveLikedTracks()
        } else {
            dislikedTrackIds.remove(track.id)
        }
        if SessionStore.shared.isSignedIn, SpotifyClient.isSpotifyId(track.id), willDislike {
            try? await SpotifyClient.shared.setTrackLiked(trackId: track.id, liked: false)
        }
    }

    // MARK: - Sleep Timer (Hẹn giờ ngủ)

    func setSleepTimer(minutes: Int?) {
        sleepTimerTask?.cancel()
        guard let minutes, minutes > 0 else {
            sleepTimerRemainingSeconds = nil
            return
        }
        sleepTimerRemainingSeconds = minutes * 60
        sleepTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, let remaining = self.sleepTimerRemainingSeconds else { return }
                if remaining <= 1 {
                    self.sleepTimerRemainingSeconds = nil
                    if self.isPlaying {
                        self.togglePlayPause()
                    }
                    return
                } else {
                    self.sleepTimerRemainingSeconds = remaining - 1
                }
            }
        }
    }

    // MARK: - Internal Track Loading

    private func startCurrentTrack(resumeAt startOffset: Double = 0) {
        guard let track = currentTrack else { return }
        playTask?.cancel()
        lyricsTask?.cancel()
        artworkTask?.cancel()

        player.pause()
        isPlaying = false
        isLoading = true
        didTriggerCrossfade = false
        currentTime = startOffset
        duration = Double(track.durationSeconds ?? 0)
        playbackError = nil
        currentLyrics = nil
        currentArtwork = nil
        updateNowPlayingInfo()

        loadArtwork(for: track)
        let initialKnownDur = track.durationSeconds ?? 0
        if initialKnownDur > 0 {
            loadLyrics(for: track, resolvedDurationSeconds: initialKnownDur)
        } else {
            isLoadingLyrics = true
        }
        if startOffset < 0.2 {
            // Once playback moves beyond the original playlist tracks into infinite continuation, clear playlist tag
            if let boundary = playlistOriginalCount, currentIndex >= boundary {
                activeSourcePlaylist = nil
                playlistOriginalCount = nil
            }
            ListeningHistoryStore.shared.recordPlay(track: track, sourcePlaylist: activeSourcePlaylist)
        }
        ensureInfiniteQueueIfNeeded()

        let settings = SettingsStore.shared
        let effectiveQuality = settings.effectiveAudioQuality
        let isDataSaverCellular = settings.isCellularDataSaverActive

        playTask = Task { [weak self] in
            guard let self else { return }
            do {
                let item: AVPlayerItem
                if let localURL = DownloadManager.shared.localFileURL(for: track.id) {
                    item = AVPlayerItem(url: localURL)
                    self.activeStreamBadge = "OFFLINE M4A"
                    if initialKnownDur == 0 {
                        self.loadLyrics(for: track, resolvedDurationSeconds: nil)
                    }
                } else {
                    let streamVideoId: String
                    if SpotifyClient.isSpotifyId(track.id) {
                        streamVideoId = try await SpotifyClient.shared.resolveAudioVideoId(for: track)
                    } else {
                        streamVideoId = track.id
                    }
                    if Task.isCancelled { return }
                    let source = try await InnerTubeClient.shared.resolvePlayableStream(
                        videoId: streamVideoId,
                        quality: effectiveQuality
                    )
                    if Task.isCancelled { return }
                    let resolvedDur = source.durationSeconds.map { Int($0.rounded()) } ?? 0
                    if let sourceDur = source.durationSeconds, sourceDur > 0 {
                        self.duration = sourceDur
                    }
                    // Fetch (or re-sync) lyrics using the exact playing audio stream's duration so
                    // Musixmatch & LRCLib match the exact studio vs MV version for Vietnamese songs.
                    if initialKnownDur == 0 || (resolvedDur > 0 && abs(resolvedDur - initialKnownDur) >= 3) {
                        self.loadLyrics(for: track, resolvedDurationSeconds: resolvedDur > 0 ? resolvedDur : nil)
                    }
                    self.activeStreamBadge = isDataSaverCellular ? "TIẾT KIỆM 4G" : effectiveQuality.badgeLabel
                    let asset = AVURLAsset(
                        url: source.url,
                        options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": source.userAgent]]
                    )
                    item = AVPlayerItem(asset: asset)
                }

                if Task.isCancelled { return }
                self.attachItem(item)
                if startOffset > 0.2 {
                    // Wait for AVPlayerItem to become readyToPlay so HLS streams honor exact resume seek
                    await self.waitUntilReady(item: item, timeoutSeconds: 6.0)
                    if Task.isCancelled { return }
                    let target = CMTime(seconds: startOffset, preferredTimescale: 600)
                    await self.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
                    self.currentTime = startOffset
                }
                if Task.isCancelled { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                self.player.volume = SettingsStore.shared.crossfadeEnabled ? 0.15 : 1.0
                self.player.playImmediately(atRate: Float(SettingsStore.shared.playbackSpeed))
                if SettingsStore.shared.crossfadeEnabled {
                    self.rampVolume(to: 1.0, over: min(SettingsStore.shared.crossfadeSeconds * 0.5, 2.0))
                }
                self.isPlaying = true
                self.isLoading = false
                self.persistPlaybackState(forceSync: true)
                self.updateNowPlayingInfo()
            } catch {
                if Task.isCancelled { return }
                self.isLoading = false
                self.isPlaying = false
                self.playbackError = error.localizedDescription
            }
        }
    }

    private func rampVolume(to target: Float, over seconds: Double) {
        let steps = 12
        let startVol = player.volume
        let delta = (target - startVol) / Float(steps)
        let stepNs = UInt64((max(seconds, 0.2) / Double(steps)) * 1_000_000_000)
        Task { @MainActor [weak self] in
            for i in 1...steps {
                try? await Task.sleep(nanoseconds: stepNs)
                guard let self else { return }
                self.player.volume = min(max(startVol + delta * Float(i), 0), 1)
            }
        }
    }

    private func attachItem(_ item: AVPlayerItem) {
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        player.replaceCurrentItem(with: item)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleTrackFinished()
            }
        }
    }

    private func handleTrackFinished() {
        if repeatMode == .one {
            seek(to: 0)
            player.playImmediately(atRate: Float(SettingsStore.shared.playbackSpeed))
            isPlaying = true
        } else {
            next()
        }
    }

    /// Proactively prefetches the next infinite genre-matched batch whenever 2 or fewer songs remain
    /// so reaching the end of any playlist or queue transitions seamlessly without stopping.
    private func ensureInfiniteQueueIfNeeded() {
        guard SettingsStore.shared.autoplay,
              repeatMode == .off,
              !isExpandingInfiniteQueue,
              !queue.isEmpty else { return }

        let remaining = queue.count - 1 - currentIndex
        guard remaining <= 2 else { return }

        let seed = queue.last ?? currentTrack
        guard let seed else { return }
        upNextTask = Task { [weak self] in
            await self?.expandInfiniteQueue(seed: seed)
        }
    }

    /// Expands the queue infinitely with songs matching both the current track (keeping remixes/covers)
    /// and the dominant genres of the playlist / recent tracks played right before.
    private func expandInfiniteQueue(seed: Track) async {
        guard !isExpandingInfiniteQueue else { return }
        isExpandingInfiniteQueue = true
        defer { isExpandingInfiniteQueue = false }

        let windowStart = max(0, currentIndex - 5)
        let windowEnd = min(queue.count - 1, max(currentIndex, windowStart))
        let contextTracks: [Track] = queue.indices.contains(windowStart) && windowStart <= windowEnd
            ? Array(queue[windowStart...windowEnd])
            : [seed]
        let dominantGenres = RecommendationEngine.dominantGenres(for: contextTracks, limit: 2)
        let iteration = infiniteExpansionCount

        let fetched: (radio: [Track], related: [Track], genreTracks: [Track])
        if SessionStore.shared.isSignedIn {
            fetched = await SpotifyClient.shared.fetchInfiniteContinuation(
                seed: seed,
                dominantGenres: dominantGenres,
                iteration: iteration,
                limit: 35
            )
        } else {
            fetched = await InnerTubeClient.shared.fetchInfiniteContinuation(
                seed: seed,
                dominantGenres: dominantGenres,
                iteration: iteration,
                limit: 35
            )
        }
        guard !Task.isCancelled else { return }

        let hideExplicit = SettingsStore.shared.hideExplicit
        let existingIds = Set(queue.map(\.id))
        let recentIds = Set(ListeningHistoryStore.shared.recentTracks(limit: 16).map(\.id))

        let fresh = RecommendationEngine.buildInfiniteNextBatch(
            seed: seed,
            dominantGenres: dominantGenres,
            radioTracks: fetched.radio,
            relatedTracks: fetched.related,
            genreTracks: fetched.genreTracks,
            existingQueueIds: existingIds,
            recentTrackIds: recentIds,
            hideExplicit: hideExplicit,
            limit: 25
        )
        if !fresh.isEmpty {
            queue.append(contentsOf: fresh)
            infiniteExpansionCount += 1

            // Bound memory during multi-hour infinite sessions by trimming very old played items
            if queue.count > 240 && currentIndex > 80 {
                let trim = 60
                queue.removeFirst(trim)
                currentIndex -= trim
                if let boundary = playlistOriginalCount {
                    playlistOriginalCount = max(0, boundary - trim)
                }
            }
        }
    }

    /// Smart shuffle: interleave one similar Spotify/radio song after every 3 queued tracks.
    private func mixSmartShuffleRecommendations(seed: Track) async {
        let radioTracks: [Track]
        if SessionStore.shared.isSignedIn {
            radioTracks = await SpotifyClient.shared.fetchRecommendedTracks(seedTrack: seed, limit: 10)
        } else {
            radioTracks = (try? await InnerTubeClient.shared.fetchRadio(videoId: seed.id, limit: 8)) ?? []
        }
        guard !radioTracks.isEmpty else { return }
        let existingIds = Set(queue.map(\.id))
        let candidates = radioTracks.filter { !existingIds.contains($0.id) }
        guard !candidates.isEmpty else { return }

        var offset = currentIndex + 3
        for rec in candidates.prefix(4) {
            guard offset <= queue.count else { break }
            queue.insert(rec, at: offset)
            offset += 4
        }
    }

    private func loadLyrics(for track: Track, resolvedDurationSeconds: Int? = nil) {
        lyricsTask?.cancel()
        isLoadingLyrics = true
        lyricsTask = Task { [weak self] in
            let result = await LyricsService.shared.fetchLyrics(
                for: track,
                resolvedDurationSeconds: resolvedDurationSeconds
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.currentLyrics = result
                self?.isLoadingLyrics = false
            }
        }
    }

    private func loadArtwork(for track: Track) {
        guard let url = track.highResArtworkURL else { return }
        artworkTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data),
                  !Task.isCancelled else { return }
            let processed = await Task.detached(priority: .userInitiated) {
                ArtProcessor.process(image: image)
            }.value
            guard !Task.isCancelled else { return }
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            await MainActor.run {
                guard let self else { return }
                self.currentArtwork = artwork
                self.currentCoverImage = image
                if let processed {
                    self.processedArt = processed
                    self.artRevision += 1
                    SettingsStore.shared.updateCoverAccent(processed.accentColor)
                }
                self.updateNowPlayingInfo()
            }
        }
    }

    private func waitUntilReady(item: AVPlayerItem, timeoutSeconds: Double) async {
        if item.status == .readyToPlay || item.status == .failed {
            return
        }
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while item.status == .unknown && Date() < deadline && !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    func persistPlaybackState(forceSync: Bool = false) {
        guard SettingsStore.shared.resumeOnLaunch, !queue.isEmpty, currentIndex >= 0 else { return }
        let livePos = (player.currentItem != nil) ? livePlaybackTime() : currentTime
        let positionToSave = livePos.isFinite && livePos >= 0 ? livePos : currentTime
        let snapshot = SavedPlaybackState(
            queue: Array(queue.prefix(30)),
            index: min(currentIndex, max(0, min(queue.count, 30) - 1)),
            position: positionToSave,
            duration: duration > 0 ? duration : nil
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            UserDefaults.standard.set(data, forKey: "aeri.savedPlayback")
            if forceSync {
                UserDefaults.standard.synchronize()
            }
            lastCheckpointDate = Date()
        }
    }

    private func observeAppLifecycle() {
        let names: [Notification.Name] = [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
            UIApplication.willTerminateNotification
        ]
        for name in names {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.persistPlaybackState(forceSync: true)
                }
            }
        }
    }

    private func restoreSavedPlaybackIfEnabled() {
        guard SettingsStore.shared.resumeOnLaunch,
              let data = UserDefaults.standard.data(forKey: "aeri.savedPlayback"),
              let saved = try? JSONDecoder().decode(SavedPlaybackState.self, from: data),
              !saved.queue.isEmpty else {
            return
        }
        queue = saved.queue
        currentIndex = max(0, min(saved.index, saved.queue.count - 1))
        currentTime = max(0, saved.position)
        pendingResumeOffset = max(0, saved.position)
        if let track = currentTrack {
            duration = saved.duration ?? Double(track.durationSeconds ?? 0)
            loadArtwork(for: track)
            loadLyrics(for: track)
            updateNowPlayingInfo()
        }
    }

    // MARK: - AVAudioSession & Lock Screen Controls

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio)
            try session.setActive(true)
        } catch {
            playbackError = error.localizedDescription
        }
    }

    private func observeInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch type {
                case .began:
                    self.player.pause()
                    self.isPlaying = false
                    self.updateNowPlayingInfo()
                case .ended:
                    if let rawOpt = info[AVAudioSessionInterruptionOptionKey] as? UInt,
                       AVAudioSession.InterruptionOptions(rawValue: rawOpt).contains(.shouldResume) {
                        self.player.playImmediately(atRate: Float(SettingsStore.shared.playbackSpeed))
                        self.isPlaying = true
                        self.updateNowPlayingInfo()
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    private func installTimeObserver() {
        // 60 Hz UI state updates while TimelineView reads livePlaybackTime() at native 120 Hz ProMotion
        let interval = CMTime(seconds: 1.0 / 60.0, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                }
                if let itemDur = self.player.currentItem?.duration.seconds, itemDur.isFinite && itemDur > 0 {
                    self.duration = itemDur
                }

                // Periodically checkpoint exact timestamp every 2 s so sudden force-close preserves position
                if self.isPlaying && Date().timeIntervalSince(self.lastCheckpointDate) >= 2.0 {
                    self.persistPlaybackState()
                }

                // Crossfade fade-out approaching track end
                let settings = SettingsStore.shared
                if settings.crossfadeEnabled && self.isPlaying && !self.didTriggerCrossfade && self.duration > 15 {
                    let remaining = self.duration - self.currentTime
                    let fadeWindow = max(1.0, min(settings.crossfadeSeconds, 12.0))
                    if remaining > 0 && remaining <= fadeWindow && (self.currentIndex + 1 < self.queue.count || self.repeatMode == .all) {
                        self.didTriggerCrossfade = true
                        self.rampVolume(to: 0.05, over: remaining)
                    }
                }
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isPlaying else { return }
                self.togglePlayPause()
            }
            return .success
        }

        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isPlaying else { return }
                self.togglePlayPause()
            }
            return .success
        }

        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.togglePlayPause()
            }
            return .success
        }

        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.next()
            }
            return .success
        }

        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.previous()
            }
            return .success
        }

        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor [weak self] in
                self?.seek(to: posEvent.positionTime)
            }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artistLine,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? SettingsStore.shared.playbackSpeed : 0.0
        ]
        if let album = track.albumTitle {
            info[MPMediaItemPropertyAlbumTitle] = album
        }
        if let artwork = currentArtwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

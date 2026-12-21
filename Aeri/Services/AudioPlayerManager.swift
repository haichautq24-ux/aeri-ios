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
    private(set) var likedTrackIds: Set<String> = []
    var playbackError: String?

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
    private var currentArtwork: MPMediaItemArtwork?

    init() {
        configureAudioSession()
        configureRemoteCommands()
        installTimeObserver()
        observeInterruptions()
    }

    // MARK: - Playback Controls

    func play(track: Track, inQueue tracks: [Track]? = nil) {
        if let tracks, !tracks.isEmpty {
            queue = tracks
            if let idx = tracks.firstIndex(where: { $0.id == track.id }) {
                currentIndex = idx
            } else {
                queue.insert(track, at: 0)
                currentIndex = 0
            }
        } else {
            queue = [track]
            currentIndex = 0
            Task { await loadRadioAfter(track: track) }
        }
        startCurrentTrack()
    }

    func playQueue(_ tracks: [Track], startAt index: Int = 0, shuffle: Bool = false) {
        guard !tracks.isEmpty else { return }
        if shuffle {
            queue = tracks.shuffled()
            isShuffled = true
            currentIndex = 0
        } else {
            queue = tracks
            isShuffled = false
            currentIndex = max(0, min(index, tracks.count - 1))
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

    func moveInQueue(from source: IndexSet, to destination: Int) {
        let activeId = currentTrack?.id
        queue.move(fromOffsets: source, toOffset: destination)
        if let activeId, let newIdx = queue.firstIndex(where: { $0.id == activeId }) {
            currentIndex = newIdx
        }
    }

    func togglePlayPause() {
        guard currentTrack != nil else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
            isPlaying = true
        }
        updateNowPlayingInfo()
    }

    func next() {
        guard !queue.isEmpty else { return }
        if repeatMode == .one {
            seek(to: 0)
            player.play()
            isPlaying = true
            return
        }
        if currentIndex + 1 < queue.count {
            currentIndex += 1
            startCurrentTrack()
        } else if repeatMode == .all {
            currentIndex = 0
            startCurrentTrack()
        } else if let current = currentTrack {
            Task {
                await loadRadioAfter(track: current)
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
        updateNowPlayingInfo()
    }

    func toggleShuffle() {
        isShuffled.toggle()
        guard isShuffled, let active = currentTrack, queue.count > 2 else { return }
        var rest = queue
        rest.remove(at: currentIndex)
        rest.shuffle()
        queue = [active] + rest
        currentIndex = 0
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next
    }

    func toggleLike(_ track: Track) async {
        let willLike = !likedTrackIds.contains(track.id)
        if willLike {
            likedTrackIds.insert(track.id)
        } else {
            likedTrackIds.remove(track.id)
        }
        do {
            try await InnerTubeClient.shared.setLike(videoId: track.id, liked: willLike)
        } catch {
            if willLike {
                likedTrackIds.remove(track.id)
            } else {
                likedTrackIds.insert(track.id)
            }
            playbackError = error.localizedDescription
        }
    }

    // MARK: - Internal Track Loading

    private func startCurrentTrack() {
        guard let track = currentTrack else { return }
        playTask?.cancel()
        lyricsTask?.cancel()
        artworkTask?.cancel()

        player.pause()
        isPlaying = false
        isLoading = true
        currentTime = 0
        duration = Double(track.durationSeconds ?? 0)
        playbackError = nil
        currentLyrics = nil
        currentArtwork = nil
        updateNowPlayingInfo()

        loadArtwork(for: track)
        loadLyrics(for: track)

        playTask = Task { [weak self] in
            guard let self else { return }
            do {
                let item: AVPlayerItem
                if let localURL = DownloadManager.shared.localFileURL(for: track.id) {
                    item = AVPlayerItem(url: localURL)
                } else {
                    let source = try await InnerTubeClient.shared.resolvePlayableStream(videoId: track.id)
                    if Task.isCancelled { return }
                    if let sourceDur = source.durationSeconds, sourceDur > 0 {
                        self.duration = sourceDur
                    }
                    let asset = AVURLAsset(
                        url: source.url,
                        options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": source.userAgent]]
                    )
                    item = AVPlayerItem(asset: asset)
                }

                if Task.isCancelled { return }
                self.attachItem(item)
                try? AVAudioSession.sharedInstance().setActive(true)
                self.player.play()
                self.isPlaying = true
                self.isLoading = false
                self.updateNowPlayingInfo()
            } catch {
                if Task.isCancelled { return }
                self.isLoading = false
                self.isPlaying = false
                self.playbackError = error.localizedDescription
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
            player.play()
            isPlaying = true
        } else {
            next()
        }
    }

    private func loadRadioAfter(track: Track) async {
        guard let radioTracks = try? await InnerTubeClient.shared.fetchRadio(videoId: track.id) else { return }
        let existingIds = Set(queue.map(\.id))
        let fresh = radioTracks.filter { !existingIds.contains($0.id) }
        if !fresh.isEmpty {
            queue.append(contentsOf: fresh)
        }
    }

    private func loadLyrics(for track: Track) {
        isLoadingLyrics = true
        lyricsTask = Task { [weak self] in
            let result = await LyricsService.shared.fetchLyrics(for: track)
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
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            await MainActor.run {
                self?.currentArtwork = artwork
                self?.updateNowPlayingInfo()
            }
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
                        self.player.play()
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
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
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
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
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

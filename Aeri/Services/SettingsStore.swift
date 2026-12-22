import Foundation
import Observation
import SwiftUI

/// Persistent app settings matching Aeri's Settings panel (Playback, Sound, EQ, Lyrics, Theme, Content).
@Observable
@MainActor
final class SettingsStore {
    static let shared = SettingsStore()

    private let defaults = UserDefaults.standard

    // MARK: - Phát nhạc (Playback)
    var autoplay: Bool { didSet { defaults.set(autoplay, forKey: "set.autoplay") } }
    var resumeOnLaunch: Bool { didSet { defaults.set(resumeOnLaunch, forKey: "set.resumeOnLaunch") } }
    var shuffleOnlyUnplayed: Bool { didSet { defaults.set(shuffleOnlyUnplayed, forKey: "set.shuffleOnlyUnplayed") } }
    var smartShuffle: Bool { didSet { defaults.set(smartShuffle, forKey: "set.smartShuffle") } }
    var gaplessPlayback: Bool { didSet { defaults.set(gaplessPlayback, forKey: "set.gaplessPlayback") } }
    var crossfadeEnabled: Bool { didSet { defaults.set(crossfadeEnabled, forKey: "set.crossfadeEnabled") } }
    var crossfadeSeconds: Double { didSet { defaults.set(crossfadeSeconds, forKey: "set.crossfadeSeconds") } }

    // MARK: - Âm thanh & Bộ chỉnh âm (Sound & EQ)
    var audioQuality: AudioQuality { didSet { defaults.set(audioQuality.rawValue, forKey: "set.audioQuality") } }
    var dataSaverEnabled: Bool { didSet { defaults.set(dataSaverEnabled, forKey: "set.dataSaverEnabled") } }
    var normalizeVolume: Bool { didSet { defaults.set(normalizeVolume, forKey: "set.normalizeVolume") } }
    var playbackSpeed: Double { didSet { defaults.set(playbackSpeed, forKey: "set.playbackSpeed") } }
    var eqEnabled: Bool { didSet { defaults.set(eqEnabled, forKey: "set.eqEnabled") } }
    var eqPreset: EQPreset { didSet { defaults.set(eqPreset.rawValue, forKey: "set.eqPreset") } }
    var eqBands: [Double] { didSet { defaults.set(eqBands, forKey: "set.eqBands") } }

    /// Effective audio quality applied to the next track: forces `.low` on cellular when Data Saver is enabled.
    var effectiveAudioQuality: AudioQuality {
        Self.resolvedAudioQuality(
            preferred: audioQuality,
            dataSaverEnabled: dataSaverEnabled,
            isCellular: NetworkMonitor.shared.isCellular
        )
    }

    var isCellularDataSaverActive: Bool {
        dataSaverEnabled && NetworkMonitor.shared.isCellular
    }

    nonisolated static func resolvedAudioQuality(
        preferred: AudioQuality,
        dataSaverEnabled: Bool,
        isCellular: Bool
    ) -> AudioQuality {
        if dataSaverEnabled && isCellular {
            return .low
        }
        return preferred
    }

    // MARK: - Lời bài hát (Lyrics)
    var blurInactiveLyrics: Bool { didSet { defaults.set(blurInactiveLyrics, forKey: "set.blurInactiveLyrics") } }
    var lyricsWordGlow: Bool { didSet { defaults.set(lyricsWordGlow, forKey: "set.lyricsWordGlow") } }
    var lyricsFontScale: LyricsFontScale { didSet { defaults.set(lyricsFontScale.rawValue, forKey: "set.lyricsFontScale") } }
    var lyricsOffsetSeconds: Double { didSet { defaults.set(lyricsOffsetSeconds, forKey: "set.lyricsOffsetSeconds") } }

    // MARK: - Giao diện & Chủ đề (Appearance)
    var animatedAmbientBackground: Bool { didSet { defaults.set(animatedAmbientBackground, forKey: "set.animatedAmbientBackground") } }
    var ambientModeEnabled: Bool { didSet { defaults.set(ambientModeEnabled, forKey: "set.ambientModeEnabled") } }
    var themeStyle: AppThemeStyle { didSet { defaults.set(themeStyle.rawValue, forKey: "set.themeStyle") } }
    var accentPreset: AccentPreset { didSet { defaults.set(accentPreset.rawValue, forKey: "set.accentPreset") } }
    var animationSpeed: Double { didSet { defaults.set(animationSpeed, forKey: "set.animationSpeed") } }
    var reduceAnimations: Bool { didSet { defaults.set(reduceAnimations, forKey: "set.reduceAnimations") } }
    var dynamicCoverAccent: Color = AccentPreset.cover.color

    // MARK: - Nội dung & Xếp hạng (Content)
    var hideExplicit: Bool { didSet { defaults.set(hideExplicit, forKey: "set.hideExplicit") } }
    var contentLocale: ContentLocale {
        didSet {
            defaults.set(contentLocale.rawValue, forKey: "set.contentLocale")
            Task {
                await SpotifyClient.shared.setContentLocale(contentLocale)
                await InnerTubeClient.shared.setContentLocale(contentLocale)
            }
        }
    }

    var accentColor: Color {
        if accentPreset == .cover {
            return dynamicCoverAccent
        }
        return accentPreset.color
    }

    func updateCoverAccent(_ color: Color) {
        dynamicCoverAccent = color
    }

    static let eqBandLabels = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    init() {
        let d = UserDefaults.standard
        self.autoplay = d.object(forKey: "set.autoplay") as? Bool ?? true
        self.resumeOnLaunch = d.object(forKey: "set.resumeOnLaunch") as? Bool ?? true
        self.shuffleOnlyUnplayed = d.object(forKey: "set.shuffleOnlyUnplayed") as? Bool ?? false
        self.smartShuffle = d.object(forKey: "set.smartShuffle") as? Bool ?? true
        self.gaplessPlayback = d.object(forKey: "set.gaplessPlayback") as? Bool ?? false
        self.crossfadeEnabled = d.object(forKey: "set.crossfadeEnabled") as? Bool ?? true
        self.crossfadeSeconds = d.object(forKey: "set.crossfadeSeconds") as? Double ?? 3.0

        self.audioQuality = AudioQuality(rawValue: d.string(forKey: "set.audioQuality") ?? "") ?? .high
        self.dataSaverEnabled = d.object(forKey: "set.dataSaverEnabled") as? Bool ?? false
        self.normalizeVolume = d.object(forKey: "set.normalizeVolume") as? Bool ?? true
        self.playbackSpeed = d.object(forKey: "set.playbackSpeed") as? Double ?? 1.0
        self.eqEnabled = d.object(forKey: "set.eqEnabled") as? Bool ?? false
        self.eqPreset = EQPreset(rawValue: d.string(forKey: "set.eqPreset") ?? "") ?? .flat
        let savedBands = d.array(forKey: "set.eqBands") as? [Double]
        self.eqBands = (savedBands?.count == 10) ? savedBands! : EQPreset.flat.gains

        self.blurInactiveLyrics = d.object(forKey: "set.blurInactiveLyrics") as? Bool ?? true
        self.lyricsWordGlow = d.object(forKey: "set.lyricsWordGlow") as? Bool ?? true
        self.lyricsFontScale = LyricsFontScale(rawValue: d.string(forKey: "set.lyricsFontScale") ?? "") ?? .medium
        self.lyricsOffsetSeconds = d.object(forKey: "set.lyricsOffsetSeconds") as? Double ?? 0.0

        self.animatedAmbientBackground = d.object(forKey: "set.animatedAmbientBackground") as? Bool ?? true
        self.ambientModeEnabled = d.object(forKey: "set.ambientModeEnabled") as? Bool ?? true
        self.themeStyle = AppThemeStyle(rawValue: d.string(forKey: "set.themeStyle") ?? "") ?? .aeriGlass
        self.accentPreset = AccentPreset(rawValue: d.string(forKey: "set.accentPreset") ?? "") ?? .cover
        self.animationSpeed = d.object(forKey: "set.animationSpeed") as? Double ?? 1.0
        self.reduceAnimations = d.object(forKey: "set.reduceAnimations") as? Bool ?? false

        self.hideExplicit = d.object(forKey: "set.hideExplicit") as? Bool ?? false
        self.contentLocale = ContentLocale(rawValue: d.string(forKey: "set.contentLocale") ?? "") ?? .vietnam

        let initialLocale = self.contentLocale
        Task {
            await SpotifyClient.shared.setContentLocale(initialLocale)
            await InnerTubeClient.shared.setContentLocale(initialLocale)
        }
    }

    func applyEQPreset(_ preset: EQPreset) {
        eqPreset = preset
        eqBands = preset.gains
    }
}

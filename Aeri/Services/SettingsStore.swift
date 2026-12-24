import Foundation
import Observation
import SwiftUI

/// Persistent app settings — contains only real, functional controls backed by live playback, lyrics, UI, and network behavior.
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
    var crossfadeEnabled: Bool { didSet { defaults.set(crossfadeEnabled, forKey: "set.crossfadeEnabled") } }
    var crossfadeSeconds: Double { didSet { defaults.set(crossfadeSeconds, forKey: "set.crossfadeSeconds") } }

    // MARK: - Âm thanh (Audio)
    var audioQuality: AudioQuality { didSet { defaults.set(audioQuality.rawValue, forKey: "set.audioQuality") } }
    var dataSaverEnabled: Bool { didSet { defaults.set(dataSaverEnabled, forKey: "set.dataSaverEnabled") } }
    var playbackSpeed: Double { didSet { defaults.set(playbackSpeed, forKey: "set.playbackSpeed") } }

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

    // MARK: - Giao diện (Appearance)
    var animatedAmbientBackground: Bool { didSet { defaults.set(animatedAmbientBackground, forKey: "set.animatedAmbientBackground") } }
    var themeStyle: AppThemeStyle { didSet { defaults.set(themeStyle.rawValue, forKey: "set.themeStyle") } }
    var accentPreset: AccentPreset { didSet { defaults.set(accentPreset.rawValue, forKey: "set.accentPreset") } }
    var animationSpeed: Double { didSet { defaults.set(animationSpeed, forKey: "set.animationSpeed") } }
    var reduceAnimations: Bool { didSet { defaults.set(reduceAnimations, forKey: "set.reduceAnimations") } }
    var dynamicCoverAccent: Color = AccentPreset.cover.color

    // MARK: - Nội dung & Khu vực (Content & Region)
    var hideExplicit: Bool { didSet { defaults.set(hideExplicit, forKey: "set.hideExplicit") } }
    var contentLocale: ContentLocale {
        didSet {
            defaults.set(contentLocale.rawValue, forKey: "set.contentLocale")
            Task { await InnerTubeClient.shared.setContentLocale(contentLocale) }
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

    init() {
        let d = UserDefaults.standard
        self.autoplay = d.object(forKey: "set.autoplay") as? Bool ?? true
        self.resumeOnLaunch = d.object(forKey: "set.resumeOnLaunch") as? Bool ?? true
        self.shuffleOnlyUnplayed = d.object(forKey: "set.shuffleOnlyUnplayed") as? Bool ?? false
        self.smartShuffle = d.object(forKey: "set.smartShuffle") as? Bool ?? true
        self.crossfadeEnabled = d.object(forKey: "set.crossfadeEnabled") as? Bool ?? true
        self.crossfadeSeconds = d.object(forKey: "set.crossfadeSeconds") as? Double ?? 3.0

        self.audioQuality = AudioQuality(rawValue: d.string(forKey: "set.audioQuality") ?? "") ?? .high
        self.dataSaverEnabled = d.object(forKey: "set.dataSaverEnabled") as? Bool ?? false
        self.playbackSpeed = d.object(forKey: "set.playbackSpeed") as? Double ?? 1.0

        self.blurInactiveLyrics = d.object(forKey: "set.blurInactiveLyrics") as? Bool ?? true
        self.lyricsWordGlow = d.object(forKey: "set.lyricsWordGlow") as? Bool ?? true
        self.lyricsFontScale = LyricsFontScale(rawValue: d.string(forKey: "set.lyricsFontScale") ?? "") ?? .medium
        self.lyricsOffsetSeconds = d.object(forKey: "set.lyricsOffsetSeconds") as? Double ?? 0.0

        self.animatedAmbientBackground = d.object(forKey: "set.animatedAmbientBackground") as? Bool ?? true
        self.themeStyle = AppThemeStyle(rawValue: d.string(forKey: "set.themeStyle") ?? "") ?? .aeriGlass
        self.accentPreset = AccentPreset(rawValue: d.string(forKey: "set.accentPreset") ?? "") ?? .cover
        self.animationSpeed = d.object(forKey: "set.animationSpeed") as? Double ?? 1.0
        self.reduceAnimations = d.object(forKey: "set.reduceAnimations") as? Bool ?? false

        self.hideExplicit = d.object(forKey: "set.hideExplicit") as? Bool ?? false
        self.contentLocale = ContentLocale(rawValue: d.string(forKey: "set.contentLocale") ?? "") ?? .vietnam

        let initialLocale = self.contentLocale
        Task { await InnerTubeClient.shared.setContentLocale(initialLocale) }
    }
}

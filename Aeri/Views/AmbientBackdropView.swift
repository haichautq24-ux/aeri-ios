import SwiftUI

/// Zero-overhead static dark gradient backdrop tinted seamlessly to match the playing song's cover art.
/// Eliminates continuous background GPU shaders so scrolling, transitions, and 120fps Karaoke run effortlessly.
struct AmbientBackdropView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    var isNowPlaying: Bool = false

    private static let defaultPrimary = Color(red: 0.09, green: 0.15, blue: 0.23)
    private static let defaultSecondary = Color(red: 0.08, green: 0.09, blue: 0.14)
    private static let deepBase = Color(red: 0.045, green: 0.045, blue: 0.06)

    var body: some View {
        ZStack {
            if settings.themeStyle == .oledDark {
                Color.black.ignoresSafeArea()
            } else {
                let primary = resolvedPrimary
                let secondary = resolvedSecondary
                let washStrength: Double = isNowPlaying ? 0.92 : 0.76

                Self.deepBase.ignoresSafeArea()

                // Soft dark top-left primary glow + bottom-right secondary wash, purely static between song changes
                RadialGradient(
                    colors: [
                        primary.opacity(washStrength),
                        primary.opacity(washStrength * 0.42),
                        .clear
                    ],
                    center: .topLeading,
                    startRadius: 20,
                    endRadius: isNowPlaying ? 520 : 460
                )
                .ignoresSafeArea()

                RadialGradient(
                    colors: [
                        secondary.opacity(washStrength * 0.85),
                        secondary.opacity(washStrength * 0.28),
                        .clear
                    ],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: isNowPlaying ? 480 : 420
                )
                .ignoresSafeArea()

                LinearGradient(
                    colors: [
                        Color.black.opacity(isNowPlaying ? 0.16 : 0.26),
                        Color.black.opacity(isNowPlaying ? 0.34 : 0.44),
                        Color.black.opacity(isNowPlaying ? 0.56 : 0.64)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
        }
        .animation(
            settings.reduceAnimations ? nil : .easeInOut(duration: 0.65),
            value: player.artRevision
        )
    }

    private var resolvedPrimary: Color {
        guard settings.animatedAmbientBackground, let art = player.processedArt else {
            return Self.defaultPrimary
        }
        return art.primaryColor
    }

    private var resolvedSecondary: Color {
        guard settings.animatedAmbientBackground, let art = player.processedArt else {
            return Self.defaultSecondary
        }
        return art.secondaryColor
    }
}

extension View {
    func aeriBackdrop(isNowPlaying: Bool = false) -> some View {
        background {
            AmbientBackdropView(isNowPlaying: isNowPlaying)
        }
    }
}

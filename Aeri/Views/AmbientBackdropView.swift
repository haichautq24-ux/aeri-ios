import SwiftUI

/// Full-screen edge-to-edge color-wash backdrop paired with an iOS 26 Liquid Glass frosted veil,
/// automatically synced to the playing song's cover art.
/// Completely static between track changes (crossfades smoothly only on `artRevision`) so scrolling
/// and 120fps Karaoke stay buttery-smooth with zero continuous GPU shader overhead.
struct AmbientBackdropView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    var isNowPlaying: Bool = false

    private static let defaultPrimary = Color(red: 0.13, green: 0.22, blue: 0.36)
    private static let defaultSecondary = Color(red: 0.14, green: 0.12, blue: 0.24)
    private static let defaultAccent = Color(red: 0.24, green: 0.34, blue: 0.56)

    var body: some View {
        ZStack {
            if settings.themeStyle == .oledDark {
                Color.black.ignoresSafeArea()
            } else {
                let primary = resolvedPrimary
                let secondary = resolvedSecondary
                let accent = resolvedAccent

                // 1. Base edge-to-edge diagonal color wash filling the entire screen
                LinearGradient(
                    colors: [
                        primary,
                        secondary.opacity(0.95),
                        primary.opacity(0.75)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                // 2. Full-screen blurred cover art color bleed when a song is loaded
                if settings.animatedAmbientBackground, let cover = player.currentCoverImage {
                    GeometryReader { geo in
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width * 1.25, height: geo.size.height * 1.25)
                            .position(x: geo.size.width / 2, y: geo.size.height / 2)
                            .saturation(isNowPlaying ? 1.55 : 1.45)
                            .brightness(isNowPlaying ? -0.06 : -0.10)
                            .blur(radius: isNowPlaying ? 84 : 92)
                            .opacity(isNowPlaying ? 0.88 : 0.72)
                    }
                    .clipped()
                    .ignoresSafeArea()
                    .id(player.artRevision)
                    .transition(.opacity)
                }

                // 3. Multi-point full-screen color bloom for lush edge-to-edge depth
                RadialGradient(
                    colors: [
                        accent.opacity(isNowPlaying ? 0.42 : 0.34),
                        primary.opacity(isNowPlaying ? 0.22 : 0.18),
                        .clear
                    ],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 560
                )
                .ignoresSafeArea()

                RadialGradient(
                    colors: [
                        secondary.opacity(isNowPlaying ? 0.55 : 0.46),
                        .clear
                    ],
                    center: .bottomLeading,
                    startRadius: 20,
                    endRadius: 520
                )
                .ignoresSafeArea()

                // 4. Frosted Liquid Glass veil (translucent material + soft top specular sheen)
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(isNowPlaying ? 0.46 : 0.62)
                    .ignoresSafeArea()

                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(isNowPlaying ? 0.08 : 0.06), location: 0.0),
                        .init(color: .clear, location: 0.26),
                        .init(color: .black.opacity(isNowPlaying ? 0.24 : 0.34), location: 0.72),
                        .init(color: .black.opacity(isNowPlaying ? 0.48 : 0.52), location: 1.0)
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

    private var resolvedAccent: Color {
        guard settings.animatedAmbientBackground, let art = player.processedArt else {
            return Self.defaultAccent
        }
        return art.accentColor
    }
}

extension View {
    func aeriBackdrop(isNowPlaying: Bool = false) -> some View {
        background {
            AmbientBackdropView(isNowPlaying: isNowPlaying)
        }
    }

    /// Native iOS 26 Liquid Glass surface synced with optional accent tint and tactile interactivity.
    @ViewBuilder
    func aeriLiquidGlass<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if let tint {
            if interactive {
                self.glassEffect(.regular.tint(tint).interactive(), in: shape)
            } else {
                self.glassEffect(.regular.tint(tint), in: shape)
            }
        } else {
            if interactive {
                self.glassEffect(.regular.interactive(), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        }
    }
}

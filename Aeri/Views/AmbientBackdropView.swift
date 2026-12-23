import SwiftUI

/// Full-screen edge-to-edge color-wash backdrop synced to the playing song's cover art.
/// Uses a pre-blurred 120x120 CoreImage texture rasterized into a single Metal layer (`.drawingGroup()`)
/// with zero live per-frame Gaussian blur or material re-sampling so scrolling stays locked at 120fps.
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
                Color.black
            } else {
                let primary = resolvedPrimary
                let secondary = resolvedSecondary
                let accent = resolvedAccent

                // 1. Base edge-to-edge diagonal color wash
                LinearGradient(
                    colors: [
                        primary,
                        secondary.opacity(0.95),
                        primary.opacity(0.75)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                // 2. Pre-blurred cover art wash (computed once off-main-thread per track change — 0ms blur cost during 120Hz scroll)
                if settings.animatedAmbientBackground, let blurred = player.processedArt?.blurredBackdrop {
                    Color.clear
                        .overlay {
                            Image(uiImage: blurred)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFill()
                                .opacity(isNowPlaying ? 0.86 : 0.72)
                        }
                        .clipped()
                        .id(player.artRevision)
                        .transition(.opacity)
                }

                // 3. Multi-point edge-to-edge depth glow
                RadialGradient(
                    colors: [
                        accent.opacity(isNowPlaying ? 0.38 : 0.30),
                        primary.opacity(isNowPlaying ? 0.18 : 0.14),
                        .clear
                    ],
                    center: .topTrailing,
                    startRadius: 20,
                    endRadius: 560
                )

                RadialGradient(
                    colors: [
                        secondary.opacity(isNowPlaying ? 0.50 : 0.42),
                        .clear
                    ],
                    center: .bottomLeading,
                    startRadius: 20,
                    endRadius: 520
                )

                // 4. Lightweight frosted glass tone veil (pre-composited into the same Metal layer — no live blur pass)
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(isNowPlaying ? 0.10 : 0.08), location: 0.0),
                        .init(color: .black.opacity(isNowPlaying ? 0.16 : 0.26), location: 0.32),
                        .init(color: .black.opacity(isNowPlaying ? 0.34 : 0.44), location: 0.74),
                        .init(color: .black.opacity(isNowPlaying ? 0.56 : 0.60), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .drawingGroup()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(
            settings.reduceAnimations ? nil : .easeInOut(duration: 0.55),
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
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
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

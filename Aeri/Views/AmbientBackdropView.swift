import SwiftUI

/// Dynamic ambient backdrop matching Aeri's desktop aesthetic:
/// washes the entire app behind frosted glass surfaces with blurred colors from the current song's artwork.
struct AmbientBackdropView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    var intensity: Double = 0.56
    @State private var drift = false

    var body: some View {
        ZStack {
            if settings.themeStyle == .oledDark {
                Color.black.ignoresSafeArea()
            } else {
                // Calm deep slate-blue base (visible when nothing is playing)
                LinearGradient(
                    colors: [
                        Color(red: 0.08, green: 0.14, blue: 0.21),
                        Color(red: 0.09, green: 0.11, blue: 0.15),
                        Color(red: 0.11, green: 0.09, blue: 0.13)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                if settings.animatedAmbientBackground,
                   let url = player.currentTrack?.highResArtworkURL ?? player.currentTrack?.thumbnailURL {
                    AsyncImage(url: url) { phase in
                        if case let .success(image) = phase {
                            ZStack {
                                image
                                    .resizable()
                                    .scaledToFill()
                                    .scaleEffect(drift ? 1.55 : 1.4)
                                    .rotationEffect(.degrees(drift ? 14 : -10))
                                    .blur(radius: 82)
                                    .saturation(1.6)
                                    .opacity(intensity)
                                    .animation(.easeInOut(duration: 18).repeatForever(autoreverses: true), value: drift)

                                image
                                    .resizable()
                                    .scaledToFill()
                                    .scaleEffect(drift ? 1.25 : 1.45)
                                    .offset(x: drift ? 36 : -36, y: drift ? -24 : 24)
                                    .blur(radius: 95)
                                    .blendMode(.plusLighter)
                                    .opacity(intensity * 0.35)
                                    .animation(.easeInOut(duration: 22).repeatForever(autoreverses: true), value: drift)
                            }
                            .ignoresSafeArea()
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeInOut(duration: 0.9), value: url)
                }

                LinearGradient(
                    colors: [
                        Color.black.opacity(0.24),
                        Color.black.opacity(0.40),
                        Color.black.opacity(0.58)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
        }
        .onAppear { drift = true }
    }
}

extension View {
    func aeriBackdrop(intensity: Double = 0.56) -> some View {
        background {
            AmbientBackdropView(intensity: intensity)
        }
    }
}

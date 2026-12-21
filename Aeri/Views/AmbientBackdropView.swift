import SwiftUI

/// Real Kawarp GPU-warped album-art backdrop ported directly from Aeri Windows (`shader.rs` + `art.rs`).
/// Uses Metal `ShaderLibrary.kawarpEffect` with smooth track crossfades and per-cover brightness dimming.
struct AmbientBackdropView: View {
    @Environment(AudioPlayerManager.self) private var player
    @Environment(SettingsStore.self) private var settings

    /// True in Now Playing (full strength), false behind main pages (calmer, matching `shell.rs:330`).
    var isNowPlaying: Bool = false

    @State private var currentArt: ProcessedArt?
    @State private var previousArt: ProcessedArt?
    @State private var blend: Double = 1.0
    @State private var startDate = Date()

    var body: some View {
        ZStack {
            if settings.themeStyle == .oledDark {
                Color.black.ignoresSafeArea()
            } else {
                // Base dark surface under the animated background (`theme.rs:10`)
                Color(red: 12.0 / 255.0, green: 10.0 / 255.0, blue: 14.0 / 255.0)
                    .ignoresSafeArea()

                if settings.animatedAmbientBackground, let art = currentArt {
                    let animateMotion = !settings.reduceAnimations
                    let paused = !animateMotion
                    // Uncapped TimelineView runs at native 120Hz on ProMotion iPhones (`CADisableMinimumFrameDurationOnPhone`)
                    TimelineView(.animation(paused: paused)) { timeline in
                        let elapsed = animateMotion
                            ? Float(timeline.date.timeIntervalSince(startDate)) * Float(settings.animationSpeed)
                            : 0.0
                        kawarpLayerStack(current: art, previous: previousArt, elapsed: elapsed)
                    }
                    .drawingGroup(opaque: true)
                    .ignoresSafeArea()
                } else {
                    // Calm ambient slate fallback before first song plays
                    LinearGradient(
                        colors: [
                            Color(red: 0.08, green: 0.14, blue: 0.21),
                            Color(red: 0.07, green: 0.09, blue: 0.13),
                            Color(red: 0.09, green: 0.07, blue: 0.11)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .ignoresSafeArea()
                }

                // Scrim matching `aeri.json` (`scrim: 0.30`) and `apple-music.json`
                LinearGradient(
                    colors: [
                        Color.black.opacity(isNowPlaying ? 0.18 : 0.28),
                        Color.black.opacity(isNowPlaying ? 0.28 : 0.42),
                        Color.black.opacity(isNowPlaying ? 0.46 : 0.56)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
            }
        }
        .onAppear {
            if currentArt == nil {
                currentArt = player.processedArt
            }
        }
        .onChange(of: player.artRevision) { _, _ in
            guard let next = player.processedArt else { return }
            if currentArt == nil || settings.reduceAnimations {
                previousArt = nil
                currentArt = next
                blend = 1.0
                return
            }
            previousArt = currentArt
            currentArt = next
            blend = 0.0
            let fadeDuration = (settings.themeStyle == .appleMusic ? 1.0 : 0.85) / max(settings.animationSpeed, 0.25)
            withAnimation(.easeInOut(duration: fadeDuration)) {
                blend = 1.0
            }
        }
    }

    @ViewBuilder
    private func kawarpLayerStack(current: ProcessedArt, previous: ProcessedArt?, elapsed: Float) -> some View {
        let isAM = settings.themeStyle == .appleMusic
        let baseIntensity: Float = settings.reduceAnimations ? 0.0 : (isNowPlaying ? 1.0 : 0.88)
        let saturation: Float = isAM ? (isNowPlaying ? 1.95 : 1.65) : (isNowPlaying ? 1.55 : 1.38)
        let scale: Float = isAM ? 1.25 : 1.20
        let contrast: Float = isNowPlaying ? 1.04 : 1.0

        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if let previous, blend < 0.999 {
                    kawarpImage(
                        image: previous.blurredImage,
                        size: size,
                        elapsed: elapsed,
                        intensity: baseIntensity,
                        scale: scale,
                        saturation: saturation,
                        dim: dimFactor(for: previous.brightness, isAM: isAM),
                        contrast: contrast
                    )
                    .opacity(1.0 - blend)
                }

                kawarpImage(
                    image: current.blurredImage,
                    size: size,
                    elapsed: elapsed,
                    intensity: baseIntensity,
                    scale: scale,
                    saturation: saturation,
                    dim: dimFactor(for: current.brightness, isAM: isAM),
                    contrast: contrast
                )
                .opacity(blend)
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func kawarpImage(
        image: UIImage,
        size: CGSize,
        elapsed: Float,
        intensity: Float,
        scale: Float,
        saturation: Float,
        dim: Float,
        contrast: Float
    ) -> some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: size.width, height: size.height)
            .layerEffect(
                ShaderLibrary.kawarpEffect(
                    .float2(Float(size.width), Float(size.height)),
                    .float(elapsed),
                    .float(intensity),
                    .float(scale),
                    .float(saturation),
                    .float(dim),
                    .float(contrast),
                    .float(0.004)
                ),
                maxSampleOffset: CGSize(width: size.width * 0.4, height: size.height * 0.4)
            )
    }

    /// Auto-dim bright album covers so white lyrics/UI stay legible (`nowplaying.rs:143-151`).
    private func dimFactor(for brightness: Float, isAM: Bool) -> Float {
        let baseDim: Float = isNowPlaying ? (isAM ? 0.62 : 0.82) : (isAM ? 0.48 : 0.60)
        let over = max(0, (brightness - 0.55) / 0.45)
        return max(0.32, baseDim * (1.0 - 0.35 * over))
    }
}

extension View {
    func aeriBackdrop(isNowPlaying: Bool = false) -> some View {
        background {
            AmbientBackdropView(isNowPlaying: isNowPlaying)
        }
    }
}

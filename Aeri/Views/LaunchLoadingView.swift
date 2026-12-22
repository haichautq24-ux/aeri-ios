import SwiftUI

/// Animated midnight-sapphire Liquid Glass launch screen modeled after the Vybe splash artwork:
/// - 120fps animated luminous cobalt water waves (top-left crest, sweeping interlocking lower ribbons, bottom swell)
/// - Floating & rising 3D glass water bubbles with specular glints and glowing bottom caustics
/// - Center 7-bar sapphire Liquid Glass Vybe waveform emblem with gentle alive glow
/// - Slim glowing cyan-sapphire progress bar driven by real `AppStartupManager` launch progress
struct LaunchLoadingView: View {
    let progress: Double

    @State private var appeared = false

    private struct BubbleSpec {
        let x: CGFloat          // normalized 0...1
        let baseY: CGFloat      // normalized 0...1
        let radius: CGFloat     // pt
        let swayAmp: CGFloat    // pt
        let bobAmp: CGFloat     // pt
        let speed: Double
        let phase: Double
        let rising: Bool
        let riseSpeed: Double
    }

    // 4 signature hero bubbles matching the splash layout + 10 ambient rising micro-bubbles
    private static let bubbles: [BubbleSpec] = [
        // Hero bubbles (exact composition: top-right, mid-left, bottom-left large, bottom-right small)
        BubbleSpec(x: 0.885, baseY: 0.205, radius: 15.5, swayAmp: 5.5, bobAmp: 9.0, speed: 0.85, phase: 0.4, rising: false, riseSpeed: 0),
        BubbleSpec(x: 0.125, baseY: 0.525, radius: 10.5, swayAmp: 4.5, bobAmp: 7.5, speed: 0.95, phase: 2.1, rising: false, riseSpeed: 0),
        BubbleSpec(x: 0.145, baseY: 0.855, radius: 28.5, swayAmp: 7.0, bobAmp: 11.0, speed: 0.72, phase: 1.3, rising: false, riseSpeed: 0),
        BubbleSpec(x: 0.805, baseY: 0.895, radius: 9.5, swayAmp: 4.0, bobAmp: 6.5, speed: 1.05, phase: 3.7, rising: false, riseSpeed: 0),

        // Ambient rising crystal micro-bubbles emerging gently from the lower waves
        BubbleSpec(x: 0.24, baseY: 0.96, radius: 4.2, swayAmp: 8.0, bobAmp: 0, speed: 1.20, phase: 0.2, rising: true, riseSpeed: 0.055),
        BubbleSpec(x: 0.39, baseY: 0.82, radius: 5.5, swayAmp: 10.0, bobAmp: 0, speed: 0.95, phase: 1.6, rising: true, riseSpeed: 0.048),
        BubbleSpec(x: 0.54, baseY: 0.91, radius: 3.8, swayAmp: 7.0, bobAmp: 0, speed: 1.35, phase: 2.8, rising: true, riseSpeed: 0.062),
        BubbleSpec(x: 0.67, baseY: 0.76, radius: 6.2, swayAmp: 9.5, bobAmp: 0, speed: 0.88, phase: 4.1, rising: true, riseSpeed: 0.044),
        BubbleSpec(x: 0.75, baseY: 0.64, radius: 4.5, swayAmp: 8.5, bobAmp: 0, speed: 1.12, phase: 5.0, rising: true, riseSpeed: 0.052),
        BubbleSpec(x: 0.90, baseY: 0.72, radius: 5.0, swayAmp: 6.5, bobAmp: 0, speed: 1.02, phase: 0.9, rising: true, riseSpeed: 0.046),
        BubbleSpec(x: 0.08, baseY: 0.68, radius: 4.0, swayAmp: 6.0, bobAmp: 0, speed: 1.18, phase: 3.2, rising: true, riseSpeed: 0.050),
        BubbleSpec(x: 0.46, baseY: 0.58, radius: 3.4, swayAmp: 7.5, bobAmp: 0, speed: 1.28, phase: 2.3, rising: true, riseSpeed: 0.058),
        BubbleSpec(x: 0.62, baseY: 0.34, radius: 4.0, swayAmp: 8.0, bobAmp: 0, speed: 1.08, phase: 4.7, rising: true, riseSpeed: 0.042),
        BubbleSpec(x: 0.28, baseY: 0.28, radius: 3.5, swayAmp: 6.5, bobAmp: 0, speed: 1.15, phase: 1.9, rising: true, riseSpeed: 0.045)
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: false)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate

            GeometryReader { geo in
                let size = geo.size
                let logoWidth = min(size.width * 0.64, 248)

                ZStack {
                    // 1. Live GPU Canvas: Abyssal backdrop + undulating liquid waves + crystal water bubbles
                    Canvas { context, canvasSize in
                        drawBackdrop(in: &context, size: canvasSize, time: t)
                        drawTopLeftWave(in: &context, size: canvasSize, time: t)
                        drawLowerLiquidWaves(in: &context, size: canvasSize, time: t)
                        drawBubbles(in: &context, size: canvasSize, time: t)
                    }
                    .ignoresSafeArea()

                    // 2. Center Vybe 7-bar Liquid Glass waveform emblem (slightly above vertical center, matching mockup)
                    VybeSplashEmblem(width: logoWidth, time: t)
                        .scaleEffect(appeared ? 1.0 : 0.92)
                        .opacity(appeared ? 1.0 : 0.0)
                        .position(x: size.width * 0.5, y: size.height * 0.415)

                    // 3. Slim glowing real-time startup progress bar directly below the emblem
                    loadingProgressBar(trackWidth: min(size.width * 0.32, 132))
                        .opacity(appeared ? 1.0 : 0.0)
                        .position(x: size.width * 0.5, y: size.height * 0.608)
                }
                .frame(width: size.width, height: size.height)
            }
            .ignoresSafeArea()
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.45)) {
                appeared = true
            }
        }
    }

    // MARK: - Real Progress Bar

    private func loadingProgressBar(trackWidth: CGFloat) -> some View {
        let clamped = min(1.0, max(0.05, progress))
        let fillWidth = max(10, trackWidth * clamped)

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.white.opacity(0.14))
                .frame(width: trackWidth, height: 4)

            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.14, green: 0.48, blue: 1.0),
                            Color(red: 0.38, green: 0.80, blue: 1.0),
                            Color(red: 0.80, green: 0.96, blue: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: fillWidth, height: 4)
                .shadow(color: Color(red: 0.24, green: 0.72, blue: 1.0).opacity(0.85), radius: 8, x: 0, y: 0)
                .shadow(color: Color(red: 0.12, green: 0.46, blue: 1.0).opacity(0.55), radius: 14, x: 0, y: 0)
        }
        .animation(.easeOut(duration: 0.32), value: progress)
    }

    // MARK: - Canvas Rendering: Backdrop & Animated Liquid Waves

    private func drawBackdrop(in context: inout GraphicsContext, size: CGSize, time t: Double) {
        let rect = CGRect(origin: .zero, size: size)
        let bgGradient = Gradient(stops: [
            .init(color: Color(red: 0.004, green: 0.014, blue: 0.055), location: 0.0),
            .init(color: Color(red: 0.008, green: 0.028, blue: 0.105), location: 0.42),
            .init(color: Color(red: 0.012, green: 0.052, blue: 0.175), location: 0.74),
            .init(color: Color(red: 0.025, green: 0.125, blue: 0.380), location: 1.0)
        ])
        context.fill(
            Path(rect),
            with: .linearGradient(
                bgGradient,
                startPoint: CGPoint(x: size.width * 0.5, y: 0),
                endPoint: CGPoint(x: size.width * 0.5, y: size.height)
            )
        )

        // Subtle breathing underwater sapphire bloom behind the center emblem
        let pulse = 0.08 + 0.03 * sin(t * 1.4)
        let centerGlowCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.415)
        context.fill(
            Path(ellipseIn: CGRect(
                x: centerGlowCenter.x - size.width * 0.45,
                y: centerGlowCenter.y - size.width * 0.35,
                width: size.width * 0.90,
                height: size.width * 0.70
            )),
            with: .radialGradient(
                Gradient(colors: [
                    Color(red: 0.06, green: 0.36, blue: 0.95).opacity(pulse),
                    .clear
                ]),
                center: centerGlowCenter,
                startRadius: 8,
                endRadius: size.width * 0.44
            )
        )

        // Lower abyssal cobalt glow pool beneath the sweeping waves
        let lowerCenter = CGPoint(x: size.width * (0.52 + 0.05 * sin(t * 0.55)), y: size.height * 0.88)
        context.fill(
            Path(ellipseIn: CGRect(
                x: -size.width * 0.2,
                y: size.height * 0.56,
                width: size.width * 1.4,
                height: size.height * 0.65
            )),
            with: .radialGradient(
                Gradient(colors: [
                    Color(red: 0.04, green: 0.32, blue: 0.92).opacity(0.42),
                    Color(red: 0.02, green: 0.16, blue: 0.55).opacity(0.18),
                    .clear
                ]),
                center: lowerCenter,
                startRadius: 10,
                endRadius: size.width * 0.72
            )
        )
    }

    private func drawTopLeftWave(in context: inout GraphicsContext, size: CGSize, time t: Double) {
        let w = size.width
        let h = size.height
        let dx1 = CGFloat(sin(t * 0.85)) * 14
        let dy1 = CGFloat(cos(t * 0.72)) * 10
        let dy2 = CGFloat(sin(t * 0.62 + 1.1)) * 12

        // Translucent liquid dome emerging from top-left
        var crest = Path()
        crest.move(to: CGPoint(x: -20, y: -20))
        crest.addLine(to: CGPoint(x: w * 0.62 + dx1, y: -20))
        crest.addCurve(
            to: CGPoint(x: w * 0.24 + dx1 * 0.5, y: h * 0.13 + dy1),
            control1: CGPoint(x: w * 0.56 + dx1, y: h * 0.09 + dy2),
            control2: CGPoint(x: w * 0.39, y: h * 0.135 + dy1)
        )
        crest.addCurve(
            to: CGPoint(x: -20, y: h * 0.165 + dy2 * 0.7),
            control1: CGPoint(x: w * 0.11, y: h * 0.125 + dy1),
            control2: CGPoint(x: w * 0.03, y: h * 0.14 + dy2)
        )
        crest.closeSubpath()

        context.fill(
            crest,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(red: 0.02, green: 0.09, blue: 0.28).opacity(0.65), location: 0.0),
                    .init(color: Color(red: 0.07, green: 0.28, blue: 0.76).opacity(0.42), location: 0.72),
                    .init(color: Color(red: 0.28, green: 0.68, blue: 1.0).opacity(0.28), location: 1.0)
                ]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: w * 0.55, y: h * 0.15)
            )
        )

        // Luminous specular edge along the top-left liquid crest
        var rim = Path()
        rim.move(to: CGPoint(x: w * 0.61 + dx1, y: -6))
        rim.addCurve(
            to: CGPoint(x: w * 0.24 + dx1 * 0.5, y: h * 0.13 + dy1),
            control1: CGPoint(x: w * 0.55 + dx1, y: h * 0.088 + dy2),
            control2: CGPoint(x: w * 0.39, y: h * 0.135 + dy1)
        )
        rim.addCurve(
            to: CGPoint(x: -10, y: h * 0.162 + dy2 * 0.7),
            control1: CGPoint(x: w * 0.11, y: h * 0.125 + dy1),
            control2: CGPoint(x: w * 0.03, y: h * 0.14 + dy2)
        )

        context.stroke(
            rim,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.62, green: 0.88, blue: 1.0).opacity(0.55),
                    Color(red: 0.22, green: 0.60, blue: 1.0).opacity(0.24),
                    Color(red: 0.14, green: 0.42, blue: 0.90).opacity(0.10)
                ]),
                startPoint: CGPoint(x: w * 0.58, y: 0),
                endPoint: CGPoint(x: 0, y: h * 0.16)
            ),
            lineWidth: 6
        )
        context.stroke(
            rim,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.82, green: 0.96, blue: 1.0).opacity(0.88),
                    Color(red: 0.38, green: 0.74, blue: 1.0).opacity(0.45),
                    Color(red: 0.16, green: 0.48, blue: 0.96).opacity(0.18)
                ]),
                startPoint: CGPoint(x: w * 0.58, y: 0),
                endPoint: CGPoint(x: 0, y: h * 0.16)
            ),
            lineWidth: 1.4
        )
    }

    private func drawLowerLiquidWaves(in context: inout GraphicsContext, size: CGSize, time t: Double) {
        let w = size.width
        let h = size.height

        // Organic harmonic offsets for living silk-water motion
        let s1 = CGFloat(sin(t * 0.95))
        let c1 = CGFloat(cos(t * 0.78))
        let s2 = CGFloat(sin(t * 1.18 + 1.4))
        let c2 = CGFloat(cos(t * 0.65 + 0.7))

        // Layer A: Soft ghostly deep-water ribbon rising gently on the mid-right
        var backRibbon = Path()
        backRibbon.move(to: CGPoint(x: -20, y: h * 0.675 + s2 * 8))
        backRibbon.addCurve(
            to: CGPoint(x: w * 0.60, y: h * 0.715 + c1 * 12),
            control1: CGPoint(x: w * 0.22, y: h * 0.645 + c2 * 10),
            control2: CGPoint(x: w * 0.42, y: h * 0.76 + s1 * 12)
        )
        backRibbon.addCurve(
            to: CGPoint(x: w + 20, y: h * 0.51 + s1 * 10),
            control1: CGPoint(x: w * 0.78, y: h * 0.67 + s2 * 10),
            control2: CGPoint(x: w * 0.90, y: h * 0.54 + c1 * 8)
        )
        backRibbon.addLine(to: CGPoint(x: w + 20, y: h + 20))
        backRibbon.addLine(to: CGPoint(x: -20, y: h + 20))
        backRibbon.closeSubpath()

        context.fill(
            backRibbon,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(red: 0.08, green: 0.40, blue: 0.96).opacity(0.26), location: 0.0),
                    .init(color: Color(red: 0.03, green: 0.17, blue: 0.58).opacity(0.18), location: 0.45),
                    .init(color: Color(red: 0.01, green: 0.06, blue: 0.24).opacity(0.05), location: 1.0)
                ]),
                startPoint: CGPoint(x: w * 0.85, y: h * 0.52),
                endPoint: CGPoint(x: w * 0.25, y: h * 0.95)
            )
        )

        // Layer B: Sweeping luminous upper-crossing liquid glass wave (sweeps up toward mid-right edge)
        let wave1Top: (Path) = {
            var p = Path()
            p.move(to: CGPoint(x: -20, y: h * 0.765 + c1 * 10))
            p.addCurve(
                to: CGPoint(x: w * 0.52, y: h * 0.785 + s1 * 12),
                control1: CGPoint(x: w * 0.16, y: h * 0.745 + s2 * 10),
                control2: CGPoint(x: w * 0.34, y: h * 0.845 + c2 * 12)
            )
            p.addCurve(
                to: CGPoint(x: w + 24, y: h * 0.595 + c2 * 10),
                control1: CGPoint(x: w * 0.69, y: h * 0.725 + s1 * 10),
                control2: CGPoint(x: w * 0.82, y: h * 0.605 + s2 * 10)
            )
            return p
        }()

        var wave1Body = wave1Top
        wave1Body.addLine(to: CGPoint(x: w + 24, y: h * 0.77 + s1 * 10))
        wave1Body.addCurve(
            to: CGPoint(x: w * 0.44, y: h * 0.865 + c1 * 10),
            control1: CGPoint(x: w * 0.82, y: h * 0.82 + c2 * 8),
            control2: CGPoint(x: w * 0.64, y: h * 0.895 + s2 * 10)
        )
        wave1Body.addCurve(
            to: CGPoint(x: -20, y: h * 0.875 + s1 * 8),
            control1: CGPoint(x: w * 0.24, y: h * 0.835 + s1 * 8),
            control2: CGPoint(x: w * 0.08, y: h * 0.855 + c1 * 8)
        )
        wave1Body.closeSubpath()

        context.fill(
            wave1Body,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(red: 0.42, green: 0.84, blue: 1.0).opacity(0.46), location: 0.0),
                    .init(color: Color(red: 0.08, green: 0.48, blue: 1.0).opacity(0.42), location: 0.34),
                    .init(color: Color(red: 0.03, green: 0.20, blue: 0.72).opacity(0.28), location: 0.75),
                    .init(color: Color(red: 0.02, green: 0.10, blue: 0.40).opacity(0.06), location: 1.0)
                ]),
                startPoint: CGPoint(x: w * 0.78, y: h * 0.60),
                endPoint: CGPoint(x: w * 0.35, y: h * 0.88)
            )
        )

        // Glowing caustic rim on wave 1
        context.stroke(
            wave1Top,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.26, green: 0.72, blue: 1.0).opacity(0.24),
                    Color(red: 0.54, green: 0.88, blue: 1.0).opacity(0.55),
                    Color(red: 0.78, green: 0.96, blue: 1.0).opacity(0.46)
                ]),
                startPoint: CGPoint(x: 0, y: h * 0.78),
                endPoint: CGPoint(x: w, y: h * 0.60)
            ),
            lineWidth: 9
        )
        context.stroke(
            wave1Top,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.46, green: 0.82, blue: 1.0).opacity(0.65),
                    Color(red: 0.82, green: 0.96, blue: 1.0).opacity(0.95),
                    Color(red: 0.66, green: 0.92, blue: 1.0).opacity(0.88)
                ]),
                startPoint: CGPoint(x: 0, y: h * 0.78),
                endPoint: CGPoint(x: w, y: h * 0.60)
            ),
            lineWidth: 1.9
        )

        // Layer C: Hero crossing foreground liquid wave (sweeps from left crest down through lower-center & rises right)
        let wave2Crest: (Path) = {
            var p = Path()
            p.move(to: CGPoint(x: -20, y: h * 0.752 + s1 * 9))
            p.addCurve(
                to: CGPoint(x: w * 0.58, y: h * 0.838 + c2 * 11),
                control1: CGPoint(x: w * 0.18, y: h * 0.735 + c1 * 10),
                control2: CGPoint(x: w * 0.34, y: h * 0.862 + s2 * 10)
            )
            p.addCurve(
                to: CGPoint(x: w + 24, y: h * 0.695 + s2 * 10),
                control1: CGPoint(x: w * 0.77, y: h * 0.818 + c1 * 9),
                control2: CGPoint(x: w * 0.89, y: h * 0.738 + s1 * 8)
            )
            return p
        }()

        var wave2Fill = wave2Crest
        wave2Fill.addLine(to: CGPoint(x: w + 24, y: h + 20))
        wave2Fill.addLine(to: CGPoint(x: -20, y: h + 20))
        wave2Fill.closeSubpath()

        context.fill(
            wave2Fill,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: Color(red: 0.14, green: 0.56, blue: 1.0).opacity(0.40), location: 0.0),
                    .init(color: Color(red: 0.04, green: 0.26, blue: 0.82).opacity(0.46), location: 0.38),
                    .init(color: Color(red: 0.02, green: 0.13, blue: 0.48).opacity(0.68), location: 1.0)
                ]),
                startPoint: CGPoint(x: w * 0.5, y: h * 0.72),
                endPoint: CGPoint(x: w * 0.5, y: h)
            )
        )

        // Bright liquid-glass specular ribbon on hero wave 2
        context.stroke(
            wave2Crest,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.34, green: 0.78, blue: 1.0).opacity(0.32),
                    Color(red: 0.62, green: 0.92, blue: 1.0).opacity(0.58),
                    Color(red: 0.42, green: 0.82, blue: 1.0).opacity(0.38)
                ]),
                startPoint: CGPoint(x: 0, y: h * 0.75),
                endPoint: CGPoint(x: w, y: h * 0.70)
            ),
            lineWidth: 11
        )
        context.stroke(
            wave2Crest,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.70, green: 0.92, blue: 1.0).opacity(0.85),
                    Color.white.opacity(0.95),
                    Color(red: 0.64, green: 0.90, blue: 1.0).opacity(0.86)
                ]),
                startPoint: CGPoint(x: 0, y: h * 0.75),
                endPoint: CGPoint(x: w, y: h * 0.70)
            ),
            lineWidth: 2.1
        )

        // Layer D: Smooth curved foreground dome swell hugging the very bottom edge
        var bottomDome = Path()
        let domePeakY = h * 0.928 + c1 * 6
        bottomDome.move(to: CGPoint(x: w * 0.14, y: h + 16))
        bottomDome.addQuadCurve(
            to: CGPoint(x: w + 18, y: h * 0.975 + s1 * 5),
            control: CGPoint(x: w * 0.62, y: domePeakY - h * 0.03)
        )
        bottomDome.addLine(to: CGPoint(x: w + 18, y: h + 16))
        bottomDome.closeSubpath()

        context.fill(
            bottomDome,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.16, green: 0.54, blue: 1.0).opacity(0.38),
                    Color(red: 0.03, green: 0.18, blue: 0.60).opacity(0.55)
                ]),
                startPoint: CGPoint(x: w * 0.62, y: domePeakY),
                endPoint: CGPoint(x: w * 0.62, y: h)
            )
        )

        var bottomRim = Path()
        bottomRim.move(to: CGPoint(x: w * 0.18, y: h + 4))
        bottomRim.addQuadCurve(
            to: CGPoint(x: w + 10, y: h * 0.975 + s1 * 5),
            control: CGPoint(x: w * 0.62, y: domePeakY - h * 0.03)
        )
        context.stroke(
            bottomRim,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.30, green: 0.72, blue: 1.0).opacity(0.22),
                    Color(red: 0.72, green: 0.94, blue: 1.0).opacity(0.75),
                    Color(red: 0.42, green: 0.80, blue: 1.0).opacity(0.45)
                ]),
                startPoint: CGPoint(x: w * 0.2, y: h),
                endPoint: CGPoint(x: w, y: h * 0.96)
            ),
            lineWidth: 1.6
        )
    }

    // MARK: - Canvas Rendering: Animated 3D Glass Water Bubbles

    private func drawBubbles(in context: inout GraphicsContext, size: CGSize, time t: Double) {
        for spec in Self.bubbles {
            let center: CGPoint
            let alpha: Double
            let breathe = 1.0 + 0.035 * sin(t * spec.speed * 1.3 + spec.phase)

            if spec.rising {
                // Smoothly wrap rising micro-bubbles from bottom waves upward
                let rawProgress = (1.0 - spec.baseY + t * spec.riseSpeed).truncatingRemainder(dividingBy: 0.92)
                let normalizedY = 1.03 - (rawProgress < 0 ? rawProgress + 0.92 : rawProgress)
                let swayX = CGFloat(sin(t * spec.speed + spec.phase)) * spec.swayAmp
                center = CGPoint(x: size.width * spec.x + swayX, y: size.height * normalizedY)

                // Soft fade-in near bottom and fade-out near top
                let fadeIn = min(1.0, max(0.0, (1.03 - normalizedY) / 0.12))
                let fadeOut = min(1.0, max(0.0, (normalizedY - 0.11) / 0.16))
                alpha = 0.72 * fadeIn * fadeOut
            } else {
                // Hero bubbles float buoyantly around their exact mockup positions
                let swayX = CGFloat(sin(t * spec.speed + spec.phase)) * spec.swayAmp
                let bobY = CGFloat(cos(t * spec.speed * 0.82 + spec.phase * 0.7)) * spec.bobAmp
                center = CGPoint(x: size.width * spec.x + swayX, y: size.height * spec.baseY + bobY)
                alpha = 1.0
            }

            guard alpha > 0.02 else { continue }
            drawWaterBubble(
                in: &context,
                center: center,
                radius: spec.radius * CGFloat(breathe),
                phase: t * spec.speed + spec.phase,
                alpha: alpha
            )
        }
    }

    private func drawWaterBubble(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius r: CGFloat,
        phase: Double,
        alpha: Double
    ) {
        let bubbleRect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
        let circlePath = Path(ellipseIn: bubbleRect)

        // 1. Soft translucent glass sphere interior (clear center, sapphire refraction toward rim)
        context.fill(
            circlePath,
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: Color(red: 0.04, green: 0.16, blue: 0.45).opacity(0.14 * alpha), location: 0.0),
                    .init(color: Color(red: 0.08, green: 0.34, blue: 0.82).opacity(0.24 * alpha), location: 0.62),
                    .init(color: Color(red: 0.32, green: 0.74, blue: 1.0).opacity(0.56 * alpha), location: 0.90),
                    .init(color: Color(red: 0.78, green: 0.95, blue: 1.0).opacity(0.76 * alpha), location: 1.0)
                ]),
                center: CGPoint(x: center.x - r * 0.14, y: center.y - r * 0.16),
                startRadius: r * 0.05,
                endRadius: r
            )
        )

        // 2. Luminous bottom-right inner caustic refraction glow
        let causticCenter = CGPoint(x: center.x + r * 0.12, y: center.y + r * 0.34)
        context.fill(
            circlePath,
            with: .radialGradient(
                Gradient(colors: [
                    Color(red: 0.58, green: 0.92, blue: 1.0).opacity(0.46 * alpha),
                    .clear
                ]),
                center: causticCenter,
                startRadius: 0,
                endRadius: r * 0.72
            )
        )

        // 3. Crisp glass outer rim highlight
        context.stroke(
            circlePath,
            with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.85, green: 0.97, blue: 1.0).opacity(0.86 * alpha),
                    Color(red: 0.20, green: 0.56, blue: 1.0).opacity(0.38 * alpha),
                    Color(red: 0.74, green: 0.95, blue: 1.0).opacity(0.82 * alpha)
                ]),
                startPoint: CGPoint(x: center.x - r, y: center.y - r),
                endPoint: CGPoint(x: center.x + r, y: center.y + r)
            ),
            lineWidth: max(0.85, r * 0.065)
        )

        // 4. Shimmering top-left specular glass reflection spot
        let glintPulse = 0.78 + 0.22 * sin(phase * 1.4)
        let spotW = r * 0.42
        let spotH = r * 0.24
        let spotCenter = CGPoint(x: center.x - r * 0.34, y: center.y - r * 0.36)
        let spotRect = CGRect(x: spotCenter.x - spotW * 0.5, y: spotCenter.y - spotH * 0.5, width: spotW, height: spotH)
        let rotatedSpot = Path(ellipseIn: spotRect).applying(
            CGAffineTransform(translationX: spotCenter.x, y: spotCenter.y)
                .rotated(by: -0.58)
                .translatedBy(x: -spotCenter.x, y: -spotCenter.y)
        )
        context.fill(
            rotatedSpot,
            with: .color(Color.white.opacity(0.86 * alpha * glintPulse))
        )

        // Tiny secondary dot highlight for larger hero bubbles
        if r >= 12 {
            let dotR = r * 0.08
            let dotRect = CGRect(
                x: center.x - r * 0.08 - dotR,
                y: center.y - r * 0.58 - dotR,
                width: dotR * 2,
                height: dotR * 2
            )
            context.fill(Path(ellipseIn: dotRect), with: .color(Color.white.opacity(0.65 * alpha)))
        }
    }
}

// MARK: - Center Vybe 7-Bar Liquid Glass Waveform Emblem

private struct VybeSplashEmblem: View {
    let width: CGFloat
    let time: Double

    // Symmetric 7-capsule silhouette matching the sapphire Vybe Liquid Glass logo
    private static let heightRatios: [CGFloat] = [0.165, 0.34, 0.58, 1.0, 0.58, 0.34, 0.165]

    var body: some View {
        let maxHeight = width * 0.72
        let spacing = width * 0.036
        let barWidth = (width - spacing * 6) / 7.0
        let centerBarWidth = barWidth * 1.24
        let sideBarWidth = (width - centerBarWidth - spacing * 6) / 6.0

        HStack(alignment: .center, spacing: spacing) {
            ForEach(0..<7, id: \.self) { idx in
                let isCenter = (idx == 3)
                let w = isCenter ? centerBarWidth : sideBarWidth
                let waveBreath = 1.0 + 0.025 * sin(time * 2.1 + Double(idx) * 0.65)
                let baseH = max(w, maxHeight * Self.heightRatios[idx])
                let h = (idx == 0 || idx == 6) ? w : baseH * CGFloat(waveBreath)
                let shimmerPhase = CGFloat(sin(time * 1.5 + Double(idx) * 0.45))

                liquidGlassCapsule(width: w, height: h, index: idx, shimmer: shimmerPhase)
            }
        }
        .frame(width: width, height: maxHeight)
        .shadow(color: Color(red: 0.08, green: 0.48, blue: 1.0).opacity(0.58), radius: 22, y: 2)
        .shadow(color: Color(red: 0.32, green: 0.80, blue: 1.0).opacity(0.32), radius: 10, y: 0)
    }

    private func liquidGlassCapsule(width: CGFloat, height: CGFloat, index: Int, shimmer: CGFloat) -> some View {
        let shape = Capsule()
        return ZStack {
            // Core sapphire-to-electric-cyan glass volume
            shape
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: Color(red: 0.02, green: 0.24, blue: 0.92), location: 0.0),
                            .init(color: Color(red: 0.09, green: 0.48, blue: 1.0), location: 0.45),
                            .init(color: Color(red: 0.36, green: 0.82, blue: 1.0), location: 0.84),
                            .init(color: Color(red: 0.72, green: 0.95, blue: 1.0), location: 1.0)
                        ],
                        startPoint: UnitPoint(x: 0.35, y: 0.0),
                        endPoint: UnitPoint(x: 0.65, y: 1.0)
                    )
                )

            // Internal liquid S-wave glossy refraction sheen inside each glass pill
            GeometryReader { barGeo in
                let bw = barGeo.size.width
                let bh = barGeo.size.height
                Path { p in
                    let midY = bh * (0.48 + shimmer * 0.04)
                    p.move(to: CGPoint(x: -4, y: midY + bh * 0.14))
                    p.addCurve(
                        to: CGPoint(x: bw + 4, y: midY - bh * 0.14),
                        control1: CGPoint(x: bw * 0.34, y: midY - bh * 0.05),
                        control2: CGPoint(x: bw * 0.66, y: midY + bh * 0.08)
                    )
                    p.addLine(to: CGPoint(x: bw + 4, y: bh + 4))
                    p.addLine(to: CGPoint(x: -4, y: bh + 4))
                    p.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.68, green: 0.94, blue: 1.0).opacity(0.42),
                            Color(red: 0.10, green: 0.48, blue: 1.0).opacity(0.18),
                            Color(red: 0.56, green: 0.90, blue: 1.0).opacity(0.36)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

                // Top specular glass highlight cap
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.68),
                                Color.white.opacity(0.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: bw * 0.66, height: min(bh * 0.32, bw * 0.9))
                    .position(x: bw * 0.5, y: min(bh * 0.22, bw * 0.52))
            }
            .clipShape(shape)

            // Crisp luminous glass rim border
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.84, green: 0.97, blue: 1.0).opacity(0.92),
                            Color(red: 0.24, green: 0.68, blue: 1.0).opacity(0.55),
                            Color(red: 0.72, green: 0.95, blue: 1.0).opacity(0.88)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: index == 3 ? 1.5 : 1.2
                )
        }
        .frame(width: width, height: height)
    }
}

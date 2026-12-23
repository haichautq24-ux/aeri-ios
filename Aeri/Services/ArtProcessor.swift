import CoreGraphics
import CoreImage
import Foundation
import SwiftUI
import UIKit

/// Extracted dark atmospheric gradient palette, readable accent color, and pre-blurred GPU backdrop
/// from the current song's cover art (computed once off-main-thread per track change for 120fps scrolling).
struct ProcessedArt: @unchecked Sendable {
    let primaryColor: Color
    let secondaryColor: Color
    let accentColor: Color
    let brightness: Float
    let blurredBackdrop: UIImage?
}

enum ArtProcessor {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let sampleSize = 48
    private static let vividScoreThreshold: Float = 0.05
    private static let vividMinShare: Float = 0.015
    private static let hueBins = 12
    private static let minAccentLuma: Float = 96.0
    private static let greyscaleThreshold: Float = 0.05

    static func process(image: UIImage) -> ProcessedArt? {
        guard let cgImage = image.cgImage else { return nil }
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }

        let side = min(w, h)
        let cropRect = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
        let cropped = cgImage.cropping(to: cropRect) ?? cgImage

        let n = sampleSize
        var rgba = [UInt8](repeating: 0, count: n * n * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: n,
            height: n,
            bitsPerComponent: 8,
            bytesPerRow: n * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: n, height: n))

        var px = [(Float, Float, Float)]()
        px.reserveCapacity(n * n)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            px.append((Float(rgba[i]), Float(rgba[i + 1]), Float(rgba[i + 2])))
        }

        let palette = analysePalette(px)
        let brightness = px.reduce(Float(0)) { acc, p in
            acc + (0.299 * p.0 + 0.587 * p.1 + 0.114 * p.2) / 255.0
        } / Float(max(px.count, 1))

        let liftedAccent = liftReadableAccent(palette.accent, colourfulness: palette.colourfulness)
        let richPrimary = makeDarkWash(palette.accent, targetMaxLuma: 102.0, colourfulness: palette.colourfulness)
        let richSecondary = makeDarkWash(palette.secondary, targetMaxLuma: 76.0, colourfulness: palette.colourfulness)
        let blurredBackdrop = makePreblurredBackdrop(from: cropped)

        return ProcessedArt(
            primaryColor: rgbColor(richPrimary),
            secondaryColor: rgbColor(richSecondary),
            accentColor: rgbColor(liftedAccent),
            brightness: brightness,
            blurredBackdrop: blurredBackdrop
        )
    }

    /// Generates a silky pre-blurred 120x120 atmospheric wash bitmap off the main thread once per song.
    /// Stretching this tiny pre-blurred texture replaces expensive per-frame 92pt live SwiftUI Gaussian blur
    /// behind scrolling views so scrolling stays locked at 120fps.
    private static func makePreblurredBackdrop(from cgImage: CGImage) -> UIImage? {
        let targetSide = 120
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetSide,
            height: targetSide,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetSide, height: targetSide))
        guard let tiny = ctx.makeImage() else { return nil }

        let ciInput = CIImage(cgImage: tiny).clampedToExtent()
        let extent = CGRect(x: 0, y: 0, width: targetSide, height: targetSide)

        let saturated = ciInput.applyingFilter("CIColorControls", parameters: [
            kCIInputSaturationKey: 1.52,
            kCIInputBrightnessKey: -0.08
        ])
        let blurred = saturated.applyingFilter("CIGaussianBlur", parameters: [
            kCIInputRadiusKey: 18.0
        ])
        guard let outputCG = ciContext.createCGImage(blurred, from: extent) else {
            return UIImage(cgImage: tiny)
        }
        return UIImage(cgImage: outputCG)
    }

    /// 12-hue-bin vividness scorer returning the top primary and secondary colors from cover pixels.
    static func analysePalette(_ px: [(Float, Float, Float)]) -> (
        accent: (Float, Float, Float),
        secondary: (Float, Float, Float),
        colourfulness: Float
    ) {
        struct Bin {
            var index: Int
            var weight: Float = 0
            var r: Float = 0
            var g: Float = 0
            var b: Float = 0
        }

        var bins = (0..<hueBins).map { Bin(index: $0) }
        var vividCount = 0
        var totalChroma: Float = 0

        for p in px {
            let r = p.0 / 255.0
            let g = p.1 / 255.0
            let b = p.2 / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            totalChroma += delta

            let score = delta * maxC
            guard score > vividScoreThreshold, delta > 0.001 else { continue }
            vividCount += 1

            var hue: Float
            if maxC == r {
                hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
            } else if maxC == g {
                hue = ((b - r) / delta) + 2.0
            } else {
                hue = ((r - g) / delta) + 4.0
            }
            if hue < 0 { hue += 6.0 }
            let binIdx = min(hueBins - 1, Int(hue / 6.0 * Float(hueBins)))
            bins[binIdx].weight += score
            bins[binIdx].r += p.0 * score
            bins[binIdx].g += p.1 * score
            bins[binIdx].b += p.2 * score
        }

        let avgChroma = totalChroma / Float(max(px.count, 1))
        let colourfulness = min(max((avgChroma - greyscaleThreshold) / 0.25, 0.0), 1.0)
        let vividShare = Float(vividCount) / Float(max(px.count, 1))

        let ranked = bins.filter { $0.weight > 0 }.sorted { $0.weight > $1.weight }
        guard colourfulness > 0.01, vividShare >= vividMinShare, let best = ranked.first else {
            return ((150, 155, 168), (85, 90, 102), 0.0)
        }

        let primaryRGB = (best.r / best.weight, best.g / best.weight, best.b / best.weight)

        // Pick a second distinct hue bin (>= 2 bins away) for rich two-tone dark wash
        let distinctSecond = ranked.dropFirst().first { bin in
            let dist = abs(bin.index - best.index)
            let circular = min(dist, hueBins - dist)
            return circular >= 2 && bin.weight >= best.weight * 0.18
        }
        let secondaryRGB: (Float, Float, Float)
        if let second = distinctSecond {
            secondaryRGB = (second.r / second.weight, second.g / second.weight, second.b / second.weight)
        } else {
            secondaryRGB = (primaryRGB.0 * 0.62, primaryRGB.1 * 0.62, primaryRGB.2 * 0.72)
        }

        return (primaryRGB, secondaryRGB, colourfulness)
    }

    private static func makeDarkWash(
        _ rgb: (Float, Float, Float),
        targetMaxLuma: Float,
        colourfulness: Float
    ) -> (Float, Float, Float) {
        guard colourfulness > 0.01 else {
            return (42, 46, 56)
        }
        let luma = max(0.299 * rgb.0 + 0.587 * rgb.1 + 0.114 * rgb.2, 1.0)
        let scale = min(targetMaxLuma / luma, 0.78)
        let r = min(max(rgb.0 * scale, 18), 165)
        let g = min(max(rgb.1 * scale, 18), 165)
        let b = min(max(rgb.2 * scale, 22), 178)
        return (r, g, b)
    }

    private static func liftReadableAccent(_ rgb: (Float, Float, Float), colourfulness: Float) -> (Float, Float, Float) {
        guard colourfulness > 0.01 else { return (188, 190, 198) }
        let luma = 0.299 * rgb.0 + 0.587 * rgb.1 + 0.114 * rgb.2
        if luma >= minAccentLuma { return rgb }
        let boost = (minAccentLuma - luma) / max(255.0 - luma, 1.0)
        return (
            min(255, rgb.0 + (255 - rgb.0) * boost * 0.78),
            min(255, rgb.1 + (255 - rgb.1) * boost * 0.78),
            min(255, rgb.2 + (255 - rgb.2) * boost * 0.78)
        )
    }

    private static func rgbColor(_ rgb: (Float, Float, Float)) -> Color {
        Color(
            red: Double(rgb.0) / 255.0,
            green: Double(rgb.1) / 255.0,
            blue: Double(rgb.2) / 255.0
        )
    }
}

import CoreGraphics
import Foundation
import SwiftUI
import UIKit

/// Processed 64x64 Kawarp album art + extracted vivid accent color & brightness,
/// ported directly from Aeri Windows (`ytm-rs/src/art.rs`).
struct ProcessedArt: @unchecked Sendable {
    let blurredImage: UIImage
    let accentColor: Color
    let brightness: Float
}

enum ArtProcessor {
    private static let size = 64
    private static let tintStrength: Float = 0.45
    private static let tintMaxLuma: Float = 110.0
    private static let vividScoreThreshold: Float = 0.05
    private static let vividMinShare: Float = 0.015
    private static let hueBins = 12
    private static let minAccentLuma: Float = 90.0
    private static let greyscaleThreshold: Float = 0.05

    static func process(image: UIImage) -> ProcessedArt? {
        guard let cgImage = image.cgImage else { return nil }
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }

        // Center square crop matching `ytm-rs/src/model.rs:square_crop_px`
        let side = min(w, h)
        let cropRect = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
        let cropped = cgImage.cropping(to: cropRect) ?? cgImage

        let n = size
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
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: n, height: n))

        var px = [(Float, Float, Float)]()
        px.reserveCapacity(n * n)
        for i in stride(from: 0, to: rgba.count, by: 4) {
            px.append((Float(rgba[i]), Float(rgba[i + 1]), Float(rgba[i + 2])))
        }

        let (rawAccent, colourfulness) = analysePalette(px)
        let brightness = px.reduce(Float(0)) { acc, p in
            acc + (0.299 * p.0 + 0.587 * p.1 + 0.114 * p.2) / 255.0
        } / Float(max(px.count, 1))

        // Kawarp tint pass: pull dark regions toward dimmed accent (`art.rs:144-171`)
        let level = px.reduce(Float(0)) { $0 + max($1.0, max($1.1, $1.2)) } / Float(max(px.count, 1))
        let tintLuma = 0.299 * rawAccent.0 + 0.587 * rawAccent.1 + 0.114 * rawAccent.2
        let tintMax = max(rawAccent.0, max(rawAccent.1, rawAccent.2))
        let k = min(min(tintMaxLuma / max(tintLuma, 1.0), level / max(tintMax, 1.0)), 1.0)
        let tint = (rawAccent.0 * k, rawAccent.1 * k, rawAccent.2 * k)

        for i in 0..<px.count {
            let p = px[i]
            let luma = (0.299 * p.0 + 0.587 * p.1 + 0.114 * p.2) / 255.0
            let dark = 1.0 - smoothstep(0.0, 0.5, luma)
            let pull = dark * tintStrength * colourfulness
            let r = srgbToLinear((p.0 + (tint.0 - p.0) * pull) / 255.0)
            let g = srgbToLinear((p.1 + (tint.1 - p.1) * pull) / 255.0)
            let b = srgbToLinear((p.2 + (tint.2 - p.2) * pull) / 255.0)
            px[i] = (r, g, b)
        }

        // Three linear-light box-blur passes approximating Kawarp's wide Gaussian (`art.rs:173-175`)
        for _ in 0..<3 {
            px = boxBlur(px, n: n, radius: 6)
        }

        var outBytes = [UInt8](repeating: 255, count: n * n * 4)
        for i in 0..<px.count {
            outBytes[i * 4] = linearToSrgb(px[i].0)
            outBytes[i * 4 + 1] = linearToSrgb(px[i].1)
            outBytes[i * 4 + 2] = linearToSrgb(px[i].2)
            outBytes[i * 4 + 3] = 255
        }

        guard let outProvider = CGDataProvider(data: Data(outBytes) as CFData),
              let outCG = CGImage(
                width: n,
                height: n,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: n * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: outProvider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }

        let lifted = liftReadableAccent(rawAccent, colourfulness: colourfulness)
        let accentColor = Color(
            red: Double(lifted.0) / 255.0,
            green: Double(lifted.1) / 255.0,
            blue: Double(lifted.2) / 255.0
        )

        return ProcessedArt(
            blurredImage: UIImage(cgImage: outCG),
            accentColor: accentColor,
            brightness: brightness
        )
    }

    /// 12-hue-bin vividness scorer matching `ytm-rs/src/art.rs:analyse`.
    static func analysePalette(_ px: [(Float, Float, Float)]) -> (accent: (Float, Float, Float), colourfulness: Float) {
        struct Bin {
            var weight: Float = 0
            var r: Float = 0
            var g: Float = 0
            var b: Float = 0
            var count: Int = 0
        }

        var bins = [Bin](repeating: Bin(), count: hueBins)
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
            bins[binIdx].count += 1
        }

        let avgChroma = totalChroma / Float(max(px.count, 1))
        let colourfulness = min(max((avgChroma - greyscaleThreshold) / 0.25, 0.0), 1.0)
        let vividShare = Float(vividCount) / Float(max(px.count, 1))

        guard colourfulness > 0.01, vividShare >= vividMinShare,
              let best = bins.max(by: { $0.weight < $1.weight }),
              best.weight > 0 else {
            return ((170, 170, 178), 0.0)
        }

        return ((best.r / best.weight, best.g / best.weight, best.b / best.weight), colourfulness)
    }

    private static func liftReadableAccent(_ rgb: (Float, Float, Float), colourfulness: Float) -> (Float, Float, Float) {
        guard colourfulness > 0.01 else { return (180, 180, 188) }
        let luma = 0.299 * rgb.0 + 0.587 * rgb.1 + 0.114 * rgb.2
        if luma >= minAccentLuma { return rgb }
        let boost = (minAccentLuma - luma) / max(255.0 - luma, 1.0)
        return (
            min(255, rgb.0 + (255 - rgb.0) * boost * 0.75),
            min(255, rgb.1 + (255 - rgb.1) * boost * 0.75),
            min(255, rgb.2 + (255 - rgb.2) * boost * 0.75)
        )
    }

    private static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func srgbToLinear(_ v: Float) -> Float {
        v <= 0.04045 ? (v / 12.92) : pow((v + 0.055) / 1.055, 2.4)
    }

    private static func linearToSrgb(_ v: Float) -> UInt8 {
        let clamped = min(max(v, 0), 1)
        let srgb = clamped <= 0.0031308 ? (12.92 * clamped) : (1.055 * pow(clamped, 1.0 / 2.4) - 0.055)
        return UInt8(min(max((srgb * 255.0).rounded(), 0), 255))
    }

    private static func boxBlur(_ src: [(Float, Float, Float)], n: Int, radius r: Int) -> [(Float, Float, Float)] {
        guard n > 0, r > 0 else { return src }
        var scratch = [(Float, Float, Float)](repeating: (0, 0, 0), count: src.count)
        var out = [(Float, Float, Float)](repeating: (0, 0, 0), count: src.count)
        let d = Float(2 * r + 1)
        let edge = n - 1

        for y in 0..<n {
            var sum: (Float, Float, Float) = (0, 0, 0)
            for offset in -r...r {
                let x = min(max(offset, 0), edge)
                let p = src[y * n + x]
                sum.0 += p.0; sum.1 += p.1; sum.2 += p.2
            }
            for x in 0..<n {
                scratch[y * n + x] = (sum.0 / d, sum.1 / d, sum.2 / d)
                if x + 1 < n {
                    let leave = min(max(x - r, 0), edge)
                    let enter = min(max(x + r + 1, 0), edge)
                    let a = src[y * n + leave]
                    let b = src[y * n + enter]
                    sum.0 += b.0 - a.0; sum.1 += b.1 - a.1; sum.2 += b.2 - a.2
                }
            }
        }

        for x in 0..<n {
            var sum: (Float, Float, Float) = (0, 0, 0)
            for offset in -r...r {
                let y = min(max(offset, 0), edge)
                let p = scratch[y * n + x]
                sum.0 += p.0; sum.1 += p.1; sum.2 += p.2
            }
            for y in 0..<n {
                out[y * n + x] = (sum.0 / d, sum.1 / d, sum.2 / d)
                if y + 1 < n {
                    let leave = min(max(y - r, 0), edge)
                    let enter = min(max(y + r + 1, 0), edge)
                    let a = scratch[leave * n + x]
                    let b = scratch[enter * n + x]
                    sum.0 += b.0 - a.0; sum.1 += b.1 - a.1; sum.2 += b.2 - a.2
                }
            }
        }
        return out
    }
}

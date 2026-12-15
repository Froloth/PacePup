import AppKit
import CoreGraphics
import Foundation

public struct RGBAColor: Sendable, Equatable {
    public var r: CGFloat
    public var g: CGFloat
    public var b: CGFloat
    public var a: CGFloat

    public init(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat = 1.0) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init(hex: String, alpha: CGFloat = 1.0) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        if cleaned.count == 6 {
            self.r = CGFloat((value >> 16) & 0xFF) / 255.0
            self.g = CGFloat((value >> 8) & 0xFF) / 255.0
            self.b = CGFloat(value & 0xFF) / 255.0
            self.a = alpha
        } else {
            self.r = 0.94
            self.g = 0.27
            self.b = 0.27
            self.a = alpha
        }
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

public struct VitalVisualParameters: Sendable, Equatable {
    public var feverLevel: Double
    public var networkPaceLevel: Double
    public var facingRight: Bool
    public var phase: Double
    public var drawsGroundShadow: Bool
    public var accentColor: RGBAColor
    public var feverColor: RGBAColor

    public init(
        feverLevel: Double = 0,
        networkPaceLevel: Double = 0,
        facingRight: Bool = true,
        phase: Double = 0,
        drawsGroundShadow: Bool = true,
        accentColor: RGBAColor = RGBAColor(hex: "#34D399"),
        feverColor: RGBAColor = RGBAColor(hex: "#EF4444")
    ) {
        self.feverLevel = min(1.0, max(0.0, feverLevel))
        self.networkPaceLevel = min(1.0, max(0.0, networkPaceLevel))
        self.facingRight = facingRight
        self.phase = phase
        self.drawsGroundShadow = drawsGroundShadow
        self.accentColor = accentColor
        self.feverColor = feverColor
    }
}

public enum VitalSpriteEffects {
    private struct FrameCacheKey: Hashable {
        let imageID: ObjectIdentifier
        let facingRight: Bool
        let drawsShadow: Bool
        let feverBucket: Int
    }

    private final class FrameCacheBox: @unchecked Sendable {
        private let lock = NSLock()
        private var dict: [FrameCacheKey: CGImage] = [:]

        func get(_ key: FrameCacheKey) -> CGImage? {
            lock.lock()
            defer { lock.unlock() }
            return dict[key]
        }

        func set(_ image: CGImage, for key: FrameCacheKey) {
            lock.lock()
            defer { lock.unlock() }
            if dict.count > 192 {
                dict.removeAll(keepingCapacity: true)
            }
            dict[key] = image
        }
    }

    private static let frameCache = FrameCacheBox()

    /// Composites directional flip, subtle ground contact shadow, and smooth alpha-masked
    /// warm blush tinting strictly inside the hand-illustrated character silhouette.
    /// Never draws crude procedural shapes or toast overlays outside the artwork.
    public static func renderDesktopFrame(
        baseImage: CGImage,
        parameters: VitalVisualParameters
    ) -> CGImage {
        let feverBucket = parameters.feverLevel <= 0.10 ? 0 : Int(round(parameters.feverLevel * 16.0))
        let cacheKey = FrameCacheKey(
            imageID: ObjectIdentifier(baseImage),
            facingRight: parameters.facingRight,
            drawsShadow: parameters.drawsGroundShadow,
            feverBucket: feverBucket
        )
        if let cached = frameCache.get(cacheKey) {
            return cached
        }
        let width = baseImage.width
        let height = baseImage.height
        guard width > 0, height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return baseImage
        }

        ctx.interpolationQuality = .high
        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)

        if parameters.drawsGroundShadow {
            ctx.saveGState()
            let shadowW = CGFloat(width) * 0.44
            let shadowH = CGFloat(height) * 0.05
            let shadowRect = CGRect(
                x: (CGFloat(width) - shadowW) * 0.5,
                y: CGFloat(height) * 0.035,
                width: shadowW,
                height: shadowH
            )
            ctx.setFillColor(CGColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 0.16))
            ctx.fillEllipse(in: shadowRect)
            ctx.restoreGState()
        }

        if let tintedSprite = applyFeverTintIfNeeded(to: baseImage, parameters: parameters) {
            ctx.saveGState()
            if !parameters.facingRight {
                ctx.translateBy(x: CGFloat(width), y: 0)
                ctx.scaleBy(x: -1, y: 1)
            }
            ctx.draw(tintedSprite, in: fullRect)
            ctx.restoreGState()
        }

        if let out = ctx.makeImage() {
            frameCache.set(out, for: cacheKey)
            return out
        }
        return baseImage
    }

    public static func applyFeverTintIfNeeded(
        to baseImage: CGImage,
        parameters: VitalVisualParameters
    ) -> CGImage? {
        guard parameters.feverLevel > 0.10 else {
            return baseImage
        }
        let width = baseImage.width
        let height = baseImage.height
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let spriteCtx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return baseImage
        }

        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        spriteCtx.draw(baseImage, in: rect)

        let pulse = 0.92 + 0.08 * sin(parameters.phase * .pi * 2.0)
        let bodyAlpha = CGFloat(min(0.11, parameters.feverLevel * 0.10 * pulse))

        spriteCtx.saveGState()
        spriteCtx.setBlendMode(.sourceAtop)
        spriteCtx.setFillColor(
            CGColor(
                srgbRed: parameters.feverColor.r,
                green: 0.35,
                blue: 0.38,
                alpha: bodyAlpha
            )
        )
        spriteCtx.fill(rect)
        spriteCtx.restoreGState()

        return spriteCtx.makeImage() ?? baseImage
    }
}

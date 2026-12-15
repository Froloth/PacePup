import CoreGraphics
import Foundation

/// Compact 64x64 alpha bitmask extracted once per character sprite frame so per-pixel
/// character silhouette hit-testing runs in O(1) (~10 ns) without allocating CGContexts on mouse move.
public struct SpriteSilhouetteMask: Sendable, Equatable {
    public static let gridDimension: Int = 64

    public let width: Int
    public let height: Int
    /// Row-major alpha grid (`0 = bottom`, `height - 1 = top` in CoreGraphics bottom-left UV coordinates).
    private let samples: [UInt8]

    public init(cgImage: CGImage) {
        let dim = Self.gridDimension
        self.width = dim
        self.height = dim

        var raw = [UInt8](repeating: 0, count: dim * dim * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        if let ctx = CGContext(
            data: &raw,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) {
            ctx.interpolationQuality = .medium
            ctx.clear(CGRect(x: 0, y: 0, width: dim, height: dim))
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dim, height: dim))
        }

        // Note: CGContext bitmap memory row 0 is the TOP row of the drawn image,
        // whereas AppKit/CoreGraphics normalized V = 0 is the BOTTOM of spriteRect.
        var baseAlpha = [UInt8](repeating: 0, count: dim * dim)
        for cgY in 0..<dim {
            let memRow = (dim - 1) - cgY
            for x in 0..<dim {
                let a = raw[(memRow * dim + x) * 4 + 3]
                baseAlpha[cgY * dim + x] = a
            }
        }

        // Apply a 1-cell (~1.3pt) gentle dilation only around genuinely opaque pixels (>= 64)
        // so thin hand-drawn ears/paws feel effortless to grab while all outer padding stays 0.
        var dilated = baseAlpha
        for y in 0..<dim {
            for x in 0..<dim {
                let center = baseAlpha[y * dim + x]
                if center >= 64 { continue }
                var bestNeighbor: UInt8 = 0
                if x > 0 { bestNeighbor = max(bestNeighbor, baseAlpha[y * dim + (x - 1)]) }
                if x + 1 < dim { bestNeighbor = max(bestNeighbor, baseAlpha[y * dim + (x + 1)]) }
                if y > 0 { bestNeighbor = max(bestNeighbor, baseAlpha[(y - 1) * dim + x]) }
                if y + 1 < dim { bestNeighbor = max(bestNeighbor, baseAlpha[(y + 1) * dim + x]) }
                if bestNeighbor >= 96 {
                    dilated[y * dim + x] = bestNeighbor
                }
            }
        }

        self.samples = dilated
    }

    /// Samples alpha (`0...255`) at normalized bottom-left coordinates `(u, v)` in `0...1`.
    public func alpha(u: CGFloat, v: CGFloat) -> UInt8 {
        guard u >= 0.0, u <= 1.0, v >= 0.0, v <= 1.0 else { return 0 }
        let ix = min(width - 1, max(0, Int(floor(u * CGFloat(width)))))
        let iy = min(height - 1, max(0, Int(floor(v * CGFloat(height)))))
        return samples[iy * width + ix]
    }

    public func containsOpaquePixel(u: CGFloat, v: CGFloat, threshold: UInt8 = 56) -> Bool {
        alpha(u: u, v: v) >= threshold
    }
}

@MainActor
public enum SpriteSilhouetteCache {
    private static var storage: [ObjectIdentifier: SpriteSilhouetteMask] = [:]

    public static func mask(for image: CGImage) -> SpriteSilhouetteMask {
        let key = ObjectIdentifier(image)
        if let existing = storage[key] {
            return existing
        }
        let built = SpriteSilhouetteMask(cgImage: image)
        if storage.count > 256 {
            storage.removeAll(keepingCapacity: true)
        }
        storage[key] = built
        return built
    }
}

public enum SpriteSilhouetteHitTester {
    /// Inverse-transforms a point in `PupCanvasView` local coordinates back into unrotated/unscaled
    /// sprite space and tests whether it hits an opaque pixel of the character silhouette
    /// (or an actively carried icon held in the character's mouth).
    public static func hitsCharacter(
        localPoint: CGPoint,
        spriteRect: CGRect,
        pivot: CGPoint,
        rotationDegrees: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat,
        facingRight: Bool,
        mask: SpriteSilhouetteMask?,
        carriedItemRectInSpriteSpace: CGRect? = nil,
        alphaThreshold: UInt8 = 56
    ) -> Bool {
        guard abs(scaleX) > 0.01, abs(scaleY) > 0.01 else { return false }

        // Invert: translate(pivot) -> rotate(deg) -> scale(sx, sy) -> translate(-pivot)
        var dx = localPoint.x - pivot.x
        var dy = localPoint.y - pivot.y

        if rotationDegrees != 0 {
            let rad = -rotationDegrees * .pi / 180.0
            let c = cos(rad)
            let s = sin(rad)
            let rx = dx * c - dy * s
            let ry = dx * s + dy * c
            dx = rx
            dy = ry
        }

        dx /= scaleX
        dy /= scaleY

        let unposedPoint = CGPoint(x: pivot.x + dx, y: pivot.y + dy)

        if let lootRect = carriedItemRectInSpriteSpace, lootRect.contains(unposedPoint) {
            return true
        }

        guard spriteRect.width > 1, spriteRect.height > 1,
              spriteRect.contains(unposedPoint) else {
            return false
        }

        guard let mask else {
            // Fallback only when no CGImage mask is loaded yet: tight inner body ellipse
            let nx = (unposedPoint.x - spriteRect.midX) / (spriteRect.width * 0.34)
            let ny = (unposedPoint.y - spriteRect.midY) / (spriteRect.height * 0.38)
            return (nx * nx + ny * ny) <= 1.0
        }

        var u = (unposedPoint.x - spriteRect.minX) / spriteRect.width
        let v = (unposedPoint.y - spriteRect.minY) / spriteRect.height
        if !facingRight {
            u = 1.0 - u
        }
        return mask.containsOpaquePixel(u: u, v: v, threshold: alphaThreshold)
    }
}

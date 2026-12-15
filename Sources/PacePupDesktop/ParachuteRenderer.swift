import AppKit
import CoreGraphics
import Foundation
import PacePupPackKit

/// Draws a cel-shaded, dark-brown outlined (`#3B2820`) pastel scalloped parachute canopy
/// and suspension cords that match the hand-illustrated PacePup character line weight and palette.
public enum ParachuteRenderer {
    public static func drawParachute(
        in ctx: CGContext,
        spriteRect: CGRect,
        accentHex: String,
        deployProgress: CGFloat = 1.0
    ) {
        let openScale = min(1.0, max(0.35, deployProgress))
        let ink = RGBAColor(hex: "#3B2820").cgColor
        let accent = RGBAColor(hex: accentHex)
        let cream = RGBAColor(hex: "#FFFBEB").cgColor
        let softAccent = CGColor(
            srgbRed: min(1.0, accent.r * 0.85 + 0.15),
            green: min(1.0, accent.g * 0.85 + 0.15),
            blue: min(1.0, accent.b * 0.85 + 0.15),
            alpha: 1.0
        )

        let canopyW = spriteRect.width * 0.86 * openScale
        let canopyH = spriteRect.height * 0.36 * openScale
        let canopyCenterX = spriteRect.midX
        let canopyBaseY = spriteRect.maxY + spriteRect.height * 0.04
        let canopyRect = CGRect(
            x: canopyCenterX - canopyW * 0.5,
            y: canopyBaseY,
            width: canopyW,
            height: canopyH
        )

        // Harness attachment points near the character's shoulders/paws
        let harnessLeft = CGPoint(x: spriteRect.midX - spriteRect.width * 0.13, y: spriteRect.maxY - spriteRect.height * 0.24)
        let harnessRight = CGPoint(x: spriteRect.midX + spriteRect.width * 0.13, y: spriteRect.maxY - spriteRect.height * 0.24)

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // 1. Suspension cords (behind canopy rim)
        let cordAnchors: [CGFloat] = [0.04, 0.34, 0.66, 0.96]
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(1.4, spriteRect.width * 0.02))
        for (idx, t) in cordAnchors.enumerated() {
            let rimX = canopyRect.minX + canopyRect.width * t
            let target = (idx < 2) ? harnessLeft : harnessRight
            ctx.move(to: CGPoint(x: rimX, y: canopyBaseY + 2))
            ctx.addLine(to: target)
            ctx.strokePath()
        }

        // 2. Scalloped dome path
        let domePath = buildScallopedDomePath(in: canopyRect, segments: 3)

        // Fill base with soft accent
        ctx.addPath(domePath)
        ctx.setFillColor(softAccent)
        ctx.fillPath()

        // Fill center cream panel stripe clipped to dome
        ctx.saveGState()
        ctx.addPath(domePath)
        ctx.clip()
        let centerPanel = CGRect(
            x: canopyCenterX - canopyW * 0.19,
            y: canopyBaseY - 4,
            width: canopyW * 0.38,
            height: canopyH + 8
        )
        ctx.setFillColor(cream)
        ctx.fillEllipse(in: centerPanel.insetBy(dx: -canopyW * 0.04, dy: -canopyH * 0.25))

        // Subtle top highlight crescent for cel-shaded polish
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28))
        ctx.fillEllipse(
            in: CGRect(
                x: canopyRect.minX + canopyW * 0.16,
                y: canopyRect.midY + canopyH * 0.08,
                width: canopyW * 0.68,
                height: canopyH * 0.38
            )
        )

        // Rib divider arcs
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(1.5, spriteRect.width * 0.022))
        let topApex = CGPoint(x: canopyCenterX, y: canopyRect.maxY)
        for t in [CGFloat(1.0 / 3.0), CGFloat(2.0 / 3.0)] {
            let bottomPt = CGPoint(x: canopyRect.minX + canopyW * t, y: canopyBaseY)
            let ctrlX = canopyCenterX + (bottomPt.x - canopyCenterX) * 0.85
            ctx.move(to: topApex)
            ctx.addQuadCurve(to: bottomPt, control: CGPoint(x: ctrlX, y: canopyRect.midY + canopyH * 0.1))
            ctx.strokePath()
        }
        ctx.restoreGState()

        // 3. Crisp outer #3B2820 outline around canopy + tiny top cap nub
        let nubR = max(2.2, spriteRect.width * 0.032)
        let nubRect = CGRect(x: canopyCenterX - nubR, y: canopyRect.maxY - nubR * 0.4, width: nubR * 2, height: nubR * 1.6)
        ctx.setFillColor(cream)
        ctx.fillEllipse(in: nubRect)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(2.0, spriteRect.width * 0.028))
        ctx.strokeEllipse(in: nubRect)

        ctx.addPath(domePath)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(2.1, spriteRect.width * 0.03))
        ctx.strokePath()

        ctx.restoreGState()
    }

    private static func buildScallopedDomePath(in rect: CGRect, segments: Int) -> CGPath {
        let path = CGMutablePath()
        let start = CGPoint(x: rect.minX, y: rect.minY)
        path.move(to: start)

        // Smooth semi-elliptical dome arch from left to right
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control1: CGPoint(x: rect.minX, y: rect.maxY + rect.height * 0.28),
            control2: CGPoint(x: rect.maxX, y: rect.maxY + rect.height * 0.28)
        )

        // Scalloped bottom edge from right back to left
        let segW = rect.width / CGFloat(max(1, segments))
        let archDepth = rect.height * 0.20
        for i in (0..<segments).reversed() {
            let leftX = rect.minX + CGFloat(i) * segW
            let midX = leftX + segW * 0.5
            path.addQuadCurve(
                to: CGPoint(x: leftX, y: rect.minY),
                control: CGPoint(x: midX, y: rect.minY + archDepth)
            )
        }
        path.closeSubpath()
        return path
    }
}

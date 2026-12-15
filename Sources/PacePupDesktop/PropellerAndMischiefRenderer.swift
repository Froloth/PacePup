import AppKit
import CoreGraphics
import Foundation
import PacePupPackKit

/// Renders cel-shaded `#3B2820` outlined propeller hats, carried Dock/Desktop icons in the pup's mouth,
/// and Dock digging / icon-plucking particles & strain effects matching PacePup's hand-illustrated style.
public enum PropellerAndMischiefRenderer {
    // MARK: - 1. Cel-Shaded Propeller Hat

    public static func drawPropellerHat(
        in ctx: CGContext,
        spriteRect: CGRect,
        accentHex: String,
        deployProgress: CGFloat,
        rotorAngle: CGFloat,
        spinIntensity: CGFloat
    ) {
        let scale = min(1.0, max(0.25, deployProgress))
        let ink = RGBAColor(hex: "#3B2820").cgColor
        let accent = RGBAColor(hex: accentHex)
        let cream = RGBAColor(hex: "#FFFBEB").cgColor
        let gold = RGBAColor(hex: "#FBBF24").cgColor
        let softAccent = CGColor(
            srgbRed: min(1.0, accent.r * 0.85 + 0.15),
            green: min(1.0, accent.g * 0.85 + 0.15),
            blue: min(1.0, accent.b * 0.85 + 0.15),
            alpha: 1.0
        )

        // Anchor snugly atop the pup's head crown
        let headCenterX = spriteRect.midX
        let capBaseY = spriteRect.maxY - spriteRect.height * 0.14
        let capW = spriteRect.width * 0.34 * scale
        let capH = spriteRect.height * 0.14 * scale

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let lineW = max(1.8, spriteRect.width * 0.026)

        // 1. Cap dome (semi-ellipse)
        let capRect = CGRect(x: headCenterX - capW * 0.5, y: capBaseY - capH * 0.25, width: capW, height: capH * 1.35)
        let dome = CGMutablePath()
        dome.move(to: CGPoint(x: capRect.minX, y: capBaseY))
        dome.addCurve(
            to: CGPoint(x: capRect.maxX, y: capBaseY),
            control1: CGPoint(x: capRect.minX, y: capBaseY + capH * 1.25),
            control2: CGPoint(x: capRect.maxX, y: capBaseY + capH * 1.25)
        )
        dome.addQuadCurve(
            to: CGPoint(x: capRect.minX, y: capBaseY),
            control: CGPoint(x: headCenterX, y: capBaseY - capH * 0.18)
        )
        dome.closeSubpath()

        ctx.addPath(dome)
        ctx.setFillColor(softAccent)
        ctx.fillPath()

        // Cream center panel stripe inside cap dome
        ctx.saveGState()
        ctx.addPath(dome)
        ctx.clip()
        ctx.setFillColor(cream)
        ctx.fillEllipse(
            in: CGRect(
                x: headCenterX - capW * 0.18,
                y: capBaseY - capH * 0.3,
                width: capW * 0.36,
                height: capH * 1.5
            )
        )
        ctx.restoreGState()

        ctx.addPath(dome)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(lineW)
        ctx.strokePath()

        // 2. Vertical rotor mast
        let mastTopY = capBaseY + capH * 1.38
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(lineW * 1.15)
        ctx.move(to: CGPoint(x: headCenterX, y: capBaseY + capH * 0.88))
        ctx.addLine(to: CGPoint(x: headCenterX, y: mastTopY))
        ctx.strokePath()

        // 3. Spinning rotor blur disc + foreshortened twin blades
        let maxBladeSpan = spriteRect.width * 0.38 * scale
        let bladeThickness = max(4.2, spriteRect.height * 0.062 * scale)

        if spinIntensity > 0.25 {
            let blurAlpha = min(0.32, 0.12 + spinIntensity * 0.22)
            let blurRect = CGRect(
                x: headCenterX - maxBladeSpan,
                y: mastTopY - bladeThickness * 0.55,
                width: maxBladeSpan * 2.0,
                height: bladeThickness * 1.1
            )
            ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.98, blue: 0.90, alpha: blurAlpha))
            ctx.fillEllipse(in: blurRect)
            ctx.setStrokeColor(CGColor(srgbRed: 0.23, green: 0.16, blue: 0.13, alpha: blurAlpha * 0.9))
            ctx.setLineWidth(1.2)
            ctx.strokeEllipse(in: blurRect)

            // Subtle downward air-wash arc beneath spinning blades
            let washY = capBaseY + capH * 0.55
            ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: min(0.45, spinIntensity * 0.4)))
            ctx.setLineWidth(1.5)
            ctx.move(to: CGPoint(x: headCenterX - maxBladeSpan * 0.65, y: washY))
            ctx.addQuadCurve(
                to: CGPoint(x: headCenterX + maxBladeSpan * 0.65, y: washY),
                control: CGPoint(x: headCenterX, y: washY - 4.0)
            )
            ctx.strokePath()
        }

        // Foreshortened left/right blades driven by cos(rotorAngle)
        let proj = cos(rotorAngle)
        let span = max(maxBladeSpan * 0.22, abs(proj) * maxBladeSpan)
        let leftBlade = CGRect(
            x: headCenterX - span,
            y: mastTopY - bladeThickness * 0.46,
            width: max(3.0, span - 1.5),
            height: bladeThickness * 0.92
        )
        let rightBlade = CGRect(
            x: headCenterX + 1.5,
            y: mastTopY - bladeThickness * 0.46,
            width: max(3.0, span - 1.5),
            height: bladeThickness * 0.92
        )

        let leftColor = proj >= 0 ? softAccent : cream
        let rightColor = proj >= 0 ? cream : softAccent

        for (bladeRect, fillCol) in [(leftBlade, leftColor), (rightBlade, rightColor)] {
            ctx.setFillColor(fillCol)
            ctx.fillEllipse(in: bladeRect)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(max(1.6, lineW * 0.85))
            ctx.strokeEllipse(in: bladeRect)
        }

        // 4. Top hub finial bead
        let hubR = max(2.8, spriteRect.width * 0.038 * scale)
        let hubRect = CGRect(x: headCenterX - hubR, y: mastTopY - hubR * 0.85, width: hubR * 2, height: hubR * 1.7)
        ctx.setFillColor(gold)
        ctx.fillEllipse(in: hubRect)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(1.7, lineW * 0.9))
        ctx.strokeEllipse(in: hubRect)

        ctx.restoreGState()
    }

    // MARK: - 2. Carried Dock / Desktop Icon in Mouth

    public static func carriedLootRect(
        for spriteRect: CGRect,
        facingRight: Bool,
        hasLabel: Bool
    ) -> CGRect {
        let iconSize = max(24.0, spriteRect.width * 0.36)
        let dir: CGFloat = facingRight ? 1.0 : -1.0
        let mouthX = spriteRect.midX + dir * (spriteRect.width * 0.26)
        let mouthY = spriteRect.minY + spriteRect.height * 0.30
        let extraBottom: CGFloat = hasLabel ? 14.0 : 2.0
        let extraSide: CGFloat = hasLabel ? 12.0 : 2.0
        return CGRect(
            x: mouthX - iconSize * 0.5 - extraSide,
            y: mouthY - iconSize * 0.5 - extraBottom,
            width: iconSize + extraSide * 2,
            height: iconSize + extraBottom + 2
        )
    }

    public static func drawCarriedLoot(
        in ctx: CGContext,
        spriteRect: CGRect,
        visual: CarriedLootVisual
    ) {
        let iconSize = max(25.0, spriteRect.width * 0.36)
        let dir: CGFloat = visual.facingRight ? 1.0 : -1.0
        let bob = CGFloat(sin(visual.bobPhase * 5.0)) * 1.8
        let mouthCenter = CGPoint(
            x: spriteRect.midX + dir * (spriteRect.width * 0.26),
            y: spriteRect.minY + spriteRect.height * 0.31 + bob
        )
        let iconRect = CGRect(
            x: mouthCenter.x - iconSize * 0.5,
            y: mouthCenter.y - iconSize * 0.5,
            width: iconSize,
            height: iconSize
        )

        ctx.saveGState()
        // Slight jaunty bite tilt in the direction the pup is facing
        let biteAnchor = CGPoint(
            x: spriteRect.midX + dir * (spriteRect.width * 0.14),
            y: mouthCenter.y + iconSize * 0.10
        )
        ctx.translateBy(x: biteAnchor.x, y: biteAnchor.y)
        ctx.rotate(by: (visual.facingRight ? -9.5 : 9.5) * .pi / 180.0)
        ctx.translateBy(x: -biteAnchor.x, y: -biteAnchor.y)

        // Subtle crisp shadow under the carried icon
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -1.5),
            blur: 3.5,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.26)
        )
        ctx.draw(visual.iconImage, in: iconRect)
        ctx.restoreGState()

        // Authentic macOS Finder selected-desktop-icon label pill below the icon
        if let rawLabel = visual.labelText, !rawLabel.isEmpty {
            drawFinderDesktopLabelPill(
                in: ctx,
                text: rawLabel,
                centerX: iconRect.midX,
                topY: iconRect.minY - 1.5
            )
        }

        ctx.restoreGState()
    }

    public static func drawFinderDesktopLabelPill(
        in ctx: CGContext,
        text: String,
        centerX: CGFloat,
        topY: CGFloat
    ) {
        let trimmed = text.count > 10 ? String(text.prefix(9)) + "…" : text
        let font = NSFont.systemFont(ofSize: 8.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let nsStr = trimmed as NSString
        let textSize = nsStr.size(withAttributes: attrs)
        let pillW = ceil(textSize.width) + 9.0
        let pillH = max(12.0, ceil(textSize.height) + 2.0)
        let pillRect = CGRect(
            x: centerX - pillW * 0.5,
            y: topY - pillH,
            width: pillW,
            height: pillH
        )

        let path = CGPath(roundedRect: pillRect, cornerWidth: 4.0, cornerHeight: 4.0, transform: nil)
        ctx.saveGState()
        ctx.addPath(path)
        // Finder desktop selection pill blue (#0A82FF)
        ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.51, blue: 1.0, alpha: 0.92))
        ctx.fillPath()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        nsStr.draw(
            at: NSPoint(
                x: pillRect.minX + (pillW - textSize.width) * 0.5,
                y: pillRect.minY + (pillH - textSize.height) * 0.5
            ),
            withAttributes: attrs
        )
        NSGraphicsContext.restoreGraphicsState()
        ctx.restoreGState()
    }

    // MARK: - 3. Dock Digging & Icon-Plucking Effects

    public static func drawDockMischiefBehindSprite(
        in ctx: CGContext,
        spriteRect: CGRect,
        overlay: PupDockMischiefOverlay,
        emergingIcon: CGImage?,
        accentHex: String
    ) {
        let ink = RGBAColor(hex: "#3B2820").cgColor

        switch overlay {
        case .none:
            return

        case .digging(_, let facingRight, _, let emergeProgress):
            guard let icon = emergingIcon, emergeProgress > 0.05 else { return }
            let dir: CGFloat = facingRight ? 1.0 : -1.0
            let digX = spriteRect.midX + dir * spriteRect.width * 0.20
            let iconSize = spriteRect.width * 0.30
            let rise = min(1.0, emergeProgress) * (iconSize * 0.68)
            let rect = CGRect(
                x: digX - iconSize * 0.5,
                y: spriteRect.minY - iconSize * 0.35 + rise,
                width: iconSize,
                height: iconSize
            )
            ctx.saveGState()
            ctx.clip(to: CGRect(x: spriteRect.minX - 30, y: spriteRect.minY + 1, width: spriteRect.width + 60, height: spriteRect.height))
            ctx.draw(icon, in: rect)
            ctx.restoreGState()

        case .plucking(let tugProgress, let popBurst, let facingRight, _):
            let dir: CGFloat = facingRight ? 1.0 : -1.0
            let anchorX = spriteRect.midX + dir * spriteRect.width * 0.24
            let anchorY = spriteRect.minY + 4

            if let icon = emergingIcon, tugProgress > 0.02 && popBurst <= 0.01 {
                let iconSize = spriteRect.width * 0.33
                let stretchY = 1.0 + sin(tugProgress * .pi) * 0.24
                let stretchX = 1.0 - sin(tugProgress * .pi) * 0.12
                let lift = tugProgress * (iconSize * 0.62)
                let rect = CGRect(
                    x: anchorX - (iconSize * stretchX) * 0.5,
                    y: anchorY - iconSize * 0.45 + lift,
                    width: iconSize * stretchX,
                    height: iconSize * stretchY
                )
                ctx.saveGState()
                ctx.clip(to: CGRect(x: spriteRect.minX - 34, y: spriteRect.minY, width: spriteRect.width + 68, height: spriteRect.height + 24))
                ctx.draw(icon, in: rect)
                ctx.restoreGState()
            }

            if popBurst > 0.02 {
                let r = spriteRect.width * (0.14 + popBurst * 0.24)
                let alpha = max(0, 1.0 - popBurst)
                ctx.saveGState()
                ctx.setStrokeColor(RGBAColor(hex: accentHex, alpha: alpha).cgColor)
                ctx.setLineWidth(2.6)
                ctx.strokeEllipse(in: CGRect(x: anchorX - r, y: anchorY + 8 - r, width: r * 2, height: r * 2))
                ctx.setStrokeColor(ink.copy(alpha: alpha * 0.8) ?? ink)
                ctx.setLineWidth(1.6)
                for k in 0..<6 {
                    let ang = CGFloat(k) * (.pi / 3.0)
                    let p0 = CGPoint(x: anchorX + cos(ang) * (r * 0.7), y: anchorY + 8 + sin(ang) * (r * 0.7))
                    let p1 = CGPoint(x: anchorX + cos(ang) * (r * 1.25), y: anchorY + 8 + sin(ang) * (r * 1.25))
                    ctx.move(to: p0)
                    ctx.addLine(to: p1)
                    ctx.strokePath()
                }
                ctx.restoreGState()
            }
        }
    }

    public static func drawDockMischiefForeground(
        in ctx: CGContext,
        spriteRect: CGRect,
        overlay: PupDockMischiefOverlay,
        accentHex: String
    ) {
        let ink = RGBAColor(hex: "#3B2820").cgColor
        let sand = RGBAColor(hex: "#FDE68A").cgColor
        let soil = RGBAColor(hex: "#F59E0B").cgColor
        let accent = RGBAColor(hex: accentHex).cgColor

        switch overlay {
        case .none:
            return

        case .digging(let phase, let facingRight, _, _):
            let dir: CGFloat = facingRight ? 1.0 : -1.0
            let pawX = spriteRect.midX + dir * spriteRect.width * 0.18
            let baseY = spriteRect.minY + 2.5

            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            // 1. Little cel-shaded dirt mound right at the Dock border
            let moundW = spriteRect.width * 0.34
            let moundH = spriteRect.height * 0.11
            let moundPath = CGMutablePath()
            moundPath.move(to: CGPoint(x: pawX - moundW * 0.5, y: baseY))
            moundPath.addQuadCurve(
                to: CGPoint(x: pawX + moundW * 0.5, y: baseY),
                control: CGPoint(x: pawX, y: baseY + moundH * 1.65)
            )
            moundPath.closeSubpath()
            ctx.addPath(moundPath)
            ctx.setFillColor(soil)
            ctx.fillPath()
            ctx.addPath(moundPath)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(2.0)
            ctx.strokePath()

            // 2. Four animated dirt/pixel crumbs arcing backward behind the digging paws!
            let throwDir = -dir
            for i in 0..<4 {
                let t = CGFloat((phase * 2.6 + Double(i) * 0.25).truncatingRemainder(dividingBy: 1.0))
                let arcX = pawX + throwDir * (6.0 + t * spriteRect.width * 0.38)
                let arcY = baseY + 4.0 + (sin(t * .pi) * (16.0 + CGFloat(i % 2) * 8.0))
                let r = max(2.2, (1.0 - t * 0.45) * 3.8)
                let crumbRect = CGRect(x: arcX - r, y: arcY - r, width: r * 2, height: r * 2)
                ctx.setFillColor(i % 2 == 0 ? sand : accent)
                ctx.fillEllipse(in: crumbRect)
                ctx.setStrokeColor(ink)
                ctx.setLineWidth(1.4)
                ctx.strokeEllipse(in: crumbRect)
            }
            ctx.restoreGState()

        case .plucking(let tugProgress, let popBurst, let facingRight, _):
            guard popBurst <= 0.02 else { return }
            // Cute comic effort/strain ticks above the pup's head while tugging a Dock icon
            let dir: CGFloat = facingRight ? 1.0 : -1.0
            let strainX = spriteRect.midX - dir * spriteRect.width * 0.24
            let strainY = spriteRect.maxY - spriteRect.height * 0.16
            let pulse = 0.8 + 0.25 * sin(tugProgress * .pi * 8.0)

            ctx.saveGState()
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(2.1)
            ctx.setLineCap(.round)
            for idx in 0..<3 {
                let ang = (facingRight ? CGFloat.pi * 0.68 : CGFloat.pi * 0.32) + CGFloat(idx - 1) * 0.36
                let r0: CGFloat = 4.0 * pulse
                let r1: CGFloat = 9.5 * pulse
                ctx.move(to: CGPoint(x: strainX + cos(ang) * r0, y: strainY + sin(ang) * r0))
                ctx.addLine(to: CGPoint(x: strainX + cos(ang) * r1, y: strainY + sin(ang) * r1))
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }
}

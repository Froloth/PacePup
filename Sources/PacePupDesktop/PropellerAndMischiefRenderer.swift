import AppKit
import CoreGraphics
import Foundation
import PacePupPackKit

/// How the character physically hauls a stolen Dock or Desktop icon (never a flat sticker!).
public enum CarryGripStyle: String, Codable, Sendable, Equatable {
    /// Gripped by the corner inside the pup's jaws with upper-muzzle bite pinch & inertia swing.
    case inMouth
    /// Strapped securely onto the pup's back/shoulders with a cel-shaded harness strap!
    case onBack
    /// Clutched tightly between both front paws while flying with a propeller or parachute!
    case huggedInPaws
}

/// Character-specific anatomical anchors measured directly from the 160x160 sprite artwork
/// (`u` = horizontal 0..1 when `facingRight == true`, `v` = bottom-up 0..1).
public struct CharacterAnatomyAnchors: Sendable, Equatable {
    public var isBiped: Bool
    public var headCrownUV: CGPoint
    public var mouthUV: CGPoint
    public var backSaddleUV: CGPoint
    public var hugBellyUV: CGPoint

    public static func forCharacter(_ id: String) -> CharacterAnatomyAnchors {
        switch id {
        case "leo":
            return CharacterAnatomyAnchors(
                isBiped: true,
                headCrownUV: CGPoint(x: 0.54, y: 0.80),
                mouthUV: CGPoint(x: 0.64, y: 0.49),
                backSaddleUV: CGPoint(x: 0.31, y: 0.48),
                hugBellyUV: CGPoint(x: 0.56, y: 0.36)
            )
        case "pipo":
            return CharacterAnatomyAnchors(
                isBiped: true,
                headCrownUV: CGPoint(x: 0.53, y: 0.85),
                mouthUV: CGPoint(x: 0.65, y: 0.51),
                backSaddleUV: CGPoint(x: 0.30, y: 0.49),
                hugBellyUV: CGPoint(x: 0.56, y: 0.36)
            )
        case "momo":
            return CharacterAnatomyAnchors(
                isBiped: false,
                headCrownUV: CGPoint(x: 0.61, y: 0.78),
                mouthUV: CGPoint(x: 0.70, y: 0.47),
                backSaddleUV: CGPoint(x: 0.36, y: 0.47),
                hugBellyUV: CGPoint(x: 0.57, y: 0.37)
            )
        default: // "boksili" & custom quadruped packs
            return CharacterAnatomyAnchors(
                isBiped: false,
                headCrownUV: CGPoint(x: 0.59, y: 0.84),
                mouthUV: CGPoint(x: 0.74, y: 0.50),
                backSaddleUV: CGPoint(x: 0.37, y: 0.48),
                hugBellyUV: CGPoint(x: 0.57, y: 0.37)
            )
        }
    }

    public func point(in spriteRect: CGRect, uv: CGPoint, facingRight: Bool) -> CGPoint {
        let u = facingRight ? uv.x : (1.0 - uv.x)
        return CGPoint(
            x: spriteRect.minX + spriteRect.width * u,
            y: spriteRect.minY + spriteRect.height * uv.y
        )
    }
}

/// Renders cel-shaded `#3B2820` outlined propeller hats centered on each character's actual head crown,
/// physically strapped backpack / jaw-bitten / paw-hugged icons with depth layering, and Dock digging/plucking effects.
public enum PropellerAndMischiefRenderer {
    // MARK: - 1. Cel-Shaded Propeller Hat (Anchored to Character Head Crown)

    public static func drawPropellerHat(
        in ctx: CGContext,
        spriteRect: CGRect,
        characterID: String = "boksili",
        facingRight: Bool = true,
        accentHex: String,
        deployProgress: CGFloat,
        rotorAngle: CGFloat,
        spinIntensity: CGFloat
    ) {
        let scale = min(1.0, max(0.25, deployProgress))
        let anatomy = CharacterAnatomyAnchors.forCharacter(characterID)
        let crownPt = anatomy.point(in: spriteRect, uv: anatomy.headCrownUV, facingRight: facingRight)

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

        let headCenterX = crownPt.x
        let capBaseY = crownPt.y
        let capW = spriteRect.width * 0.32 * scale
        let capH = spriteRect.height * 0.13 * scale

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        let lineW = max(1.8, spriteRect.width * 0.026)

        // 1. Cap dome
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
        }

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

        let hubR = max(2.8, spriteRect.width * 0.038 * scale)
        let hubRect = CGRect(x: headCenterX - hubR, y: mastTopY - hubR * 0.85, width: hubR * 2, height: hubR * 1.7)
        ctx.setFillColor(gold)
        ctx.fillEllipse(in: hubRect)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(max(1.7, lineW * 0.9))
        ctx.strokeEllipse(in: hubRect)

        ctx.restoreGState()
    }

    // MARK: - 2. Physical Carrying: Backpack Saddle (Behind/On Back), Real Jaw Bite, and Paw Hug

    public static func carriedLootRect(
        for spriteRect: CGRect,
        characterID: String = "boksili",
        gripStyle: CarryGripStyle = .inMouth,
        facingRight: Bool,
        hasLabel: Bool,
        aspectRatio: CGFloat = 1.0
    ) -> CGRect {
        let anatomy = CharacterAnatomyAnchors.forCharacter(characterID)
        let isWideChip = aspectRatio > 1.15
        let iconH = max(isWideChip ? 21.0 : 25.0, spriteRect.width * (isWideChip ? 0.27 : 0.35))
        let iconW = min(spriteRect.width * 0.68, iconH * max(0.85, aspectRatio))
        let dir: CGFloat = facingRight ? 1.0 : -1.0

        switch gripStyle {
        case .onBack:
            let saddle = anatomy.point(in: spriteRect, uv: anatomy.backSaddleUV, facingRight: facingRight)
            let cx = saddle.x - dir * (iconW * 0.14)
            let cy = saddle.y + iconH * 0.28
            return CGRect(x: cx - iconW * 0.6, y: cy - iconH * 0.6, width: iconW * 1.2, height: iconH * 1.2)

        case .huggedInPaws:
            let belly = anatomy.point(in: spriteRect, uv: anatomy.hugBellyUV, facingRight: facingRight)
            return CGRect(x: belly.x - iconW * 0.6, y: belly.y - iconH * 0.6, width: iconW * 1.2, height: iconH * 1.2)

        case .inMouth:
            let mouth = anatomy.point(in: spriteRect, uv: anatomy.mouthUV, facingRight: facingRight)
            let cx = mouth.x + dir * (iconW * 0.36)
            let cy = mouth.y - iconH * 0.34
            let extraBottom: CGFloat = hasLabel ? 12.0 : 2.0
            return CGRect(
                x: cx - iconW * 0.55,
                y: cy - iconH * 0.55 - extraBottom,
                width: iconW * 1.1,
                height: iconH * 1.1 + extraBottom
            )
        }
    }

    /// Drawn BEHIND the character sprite so biped/quadruped back-carried loads tuck authentically behind the head/shoulders!
    public static func drawCarriedLootBehindCharacter(
        in ctx: CGContext,
        spriteRect: CGRect,
        visual: CarriedLootVisual,
        accentHex: String
    ) {
        guard visual.gripStyle == .onBack else { return }
        let anatomy = CharacterAnatomyAnchors.forCharacter(visual.characterID)
        let dir: CGFloat = visual.facingRight ? 1.0 : -1.0
        let isWideChip = visual.iconAspectRatio > 1.15
        let iconH = max(isWideChip ? 22.0 : 27.0, spriteRect.width * (isWideChip ? 0.28 : 0.37))
        let iconW = min(spriteRect.width * 0.68, iconH * max(0.85, visual.iconAspectRatio))
        let bounce = CGFloat(abs(sin(visual.bobPhase * .pi))) * 2.2
        let saddlePt = anatomy.point(in: spriteRect, uv: anatomy.backSaddleUV, facingRight: visual.facingRight)

        // Position icon resting on the spine/back behind the character's head/ear!
        let center = CGPoint(
            x: saddlePt.x - dir * (anatomy.isBiped ? iconW * 0.22 : iconW * 0.06),
            y: saddlePt.y + (anatomy.isBiped ? iconH * 0.14 : iconH * 0.30) + bounce
        )
        let iconRect = CGRect(
            x: center.x - iconW * 0.5,
            y: center.y - iconH * 0.5,
            width: iconW,
            height: iconH
        )
        let tiltDeg: CGFloat = visual.facingRight ? (anatomy.isBiped ? 22.0 : 17.0) : (anatomy.isBiped ? -22.0 : -17.0)

        ctx.saveGState()
        ctx.translateBy(x: saddlePt.x, y: saddlePt.y)
        ctx.rotate(by: tiltDeg * .pi / 180.0)
        ctx.translateBy(x: -saddlePt.x, y: -saddlePt.y)

        // Small cel-shaded wooden/canvas pack board behind the icon so it looks strapped like cargo!
        let ink = RGBAColor(hex: "#3B2820").cgColor
        let padRect = iconRect.insetBy(dx: -2.0, dy: -2.0)
        let padPath = CGPath(roundedRect: padRect, cornerWidth: 6.5, cornerHeight: 6.5, transform: nil)
        ctx.addPath(padPath)
        ctx.setFillColor(RGBAColor(hex: "#FEF3C7").cgColor)
        ctx.fillPath()
        ctx.addPath(padPath)
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(2.0)
        ctx.strokePath()

        ctx.draw(visual.iconImage, in: iconRect)

        // Diagonal tie-down cord across the cargo icon
        ctx.setStrokeColor(RGBAColor(hex: accentHex).cgColor)
        ctx.setLineWidth(3.0)
        ctx.move(to: CGPoint(x: iconRect.minX + 2, y: iconRect.maxY - 3))
        ctx.addLine(to: CGPoint(x: iconRect.maxX - 2, y: iconRect.minY + 3))
        ctx.strokePath()

        ctx.setStrokeColor(ink)
        ctx.setLineWidth(1.4)
        ctx.move(to: CGPoint(x: iconRect.minX + 2, y: iconRect.maxY - 3))
        ctx.addLine(to: CGPoint(x: iconRect.maxX - 2, y: iconRect.minY + 3))
        ctx.strokePath()

        if let label = visual.labelText, !label.isEmpty {
            drawFinderDesktopLabelPill(in: ctx, text: label, centerX: iconRect.midX, topY: iconRect.maxY + 13)
        }
        ctx.restoreGState()
    }

    /// Drawn IN FRONT of the character sprite:
    /// - For `.onBack`: draws ONLY the harness shoulder/belly strap + buckle wrapping around the character's torso!
    /// - For `.inMouth`: draws the icon gripped by its top-inner corner right inside the mouth with muzzle bite occlusion & tooth grip!
    /// - For `.huggedInPaws`: draws the icon tucked against the chest with two cel-shaded paw tips clutching both sides!
    public static func drawCarriedLoot(
        in ctx: CGContext,
        spriteRect: CGRect,
        visual: CarriedLootVisual,
        accentHex: String = "#34D399"
    ) {
        let anatomy = CharacterAnatomyAnchors.forCharacter(visual.characterID)
        let ink = RGBAColor(hex: "#3B2820").cgColor
        let cream = RGBAColor(hex: "#FFFBEB").cgColor
        let strapFill = RGBAColor(hex: accentHex).cgColor
        let dir: CGFloat = visual.facingRight ? 1.0 : -1.0

        switch visual.gripStyle {
        case .onBack:
            // Draw the cel-shaded harness strap wrapping from the back saddle around the torso/shoulder!
            let saddlePt = anatomy.point(in: spriteRect, uv: anatomy.backSaddleUV, facingRight: visual.facingRight)
            let bounce = CGFloat(abs(sin(visual.bobPhase * .pi))) * 1.4
            ctx.saveGState()
            ctx.setLineCap(.round)
            let strapEnd: CGPoint = anatomy.isBiped
                ? CGPoint(x: saddlePt.x + dir * spriteRect.width * 0.17, y: saddlePt.y - spriteRect.height * 0.14 + bounce)
                : CGPoint(x: saddlePt.x + dir * spriteRect.width * 0.05, y: saddlePt.y - spriteRect.height * 0.21 + bounce)
            let ctrl = CGPoint(
                x: (saddlePt.x + strapEnd.x) * 0.5 + dir * spriteRect.width * 0.06,
                y: (saddlePt.y + strapEnd.y) * 0.5
            )
            // Outer ink outline of strap
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(5.2)
            ctx.move(to: CGPoint(x: saddlePt.x, y: saddlePt.y + bounce))
            ctx.addQuadCurve(to: strapEnd, control: ctrl)
            ctx.strokePath()
            // Inner colored strap fill
            ctx.setStrokeColor(strapFill)
            ctx.setLineWidth(2.6)
            ctx.move(to: CGPoint(x: saddlePt.x, y: saddlePt.y + bounce))
            ctx.addQuadCurve(to: strapEnd, control: ctrl)
            ctx.strokePath()
            // Little cream buckle dot
            let buckleRect = CGRect(x: ctrl.x - 2.6, y: ctrl.y - 2.6, width: 5.2, height: 5.2)
            ctx.setFillColor(cream)
            ctx.fillEllipse(in: buckleRect)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.4)
            ctx.strokeEllipse(in: buckleRect)
            ctx.restoreGState()

        case .huggedInPaws:
            let isWideChip = visual.iconAspectRatio > 1.15
            let iconH = max(isWideChip ? 21.0 : 25.0, spriteRect.width * (isWideChip ? 0.26 : 0.34))
            let iconW = min(spriteRect.width * 0.66, iconH * max(0.85, visual.iconAspectRatio))
            let belly = anatomy.point(in: spriteRect, uv: anatomy.hugBellyUV, facingRight: visual.facingRight)
            let sway = CGFloat(sin(visual.bobPhase * 3.0)) * 4.0
            let iconRect = CGRect(
                x: belly.x - iconW * 0.5,
                y: belly.y - iconH * 0.5,
                width: iconW,
                height: iconH
            )
            ctx.saveGState()
            ctx.translateBy(x: belly.x, y: belly.y)
            ctx.rotate(by: sway * .pi / 180.0)
            ctx.translateBy(x: -belly.x, y: -belly.y)

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 3.0, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.25))
            ctx.draw(visual.iconImage, in: iconRect)
            ctx.restoreGState()

            // Two cute cel-shaded paw mittens overlapping the left & right rims of the icon so the pup is hugging it!
            let pawW = iconH * 0.28
            let pawH = iconH * 0.22
            let leftPaw = CGRect(x: iconRect.minX - pawW * 0.32, y: iconRect.midY - pawH * 0.3, width: pawW, height: pawH)
            let rightPaw = CGRect(x: iconRect.maxX - pawW * 0.68, y: iconRect.midY - pawH * 0.3, width: pawW, height: pawH)
            for pRect in [leftPaw, rightPaw] {
                ctx.setFillColor(cream)
                ctx.fillEllipse(in: pRect)
                ctx.setStrokeColor(ink)
                ctx.setLineWidth(2.0)
                ctx.strokeEllipse(in: pRect)
            }

            if let label = visual.labelText, !label.isEmpty {
                drawFinderDesktopLabelPill(in: ctx, text: label, centerX: iconRect.midX, topY: iconRect.minY - 2)
            }
            ctx.restoreGState()

        case .inMouth:
            let isWideChip = visual.iconAspectRatio > 1.15
            let iconH = max(isWideChip ? 21.0 : 25.0, spriteRect.width * (isWideChip ? 0.26 : 0.34))
            let iconW = min(spriteRect.width * 0.68, iconH * max(0.85, visual.iconAspectRatio))
            let mouthPt = anatomy.point(in: spriteRect, uv: anatomy.mouthUV, facingRight: visual.facingRight)
            let swingDeg = (visual.facingRight ? (isWideChip ? -14.0 : -21.0) : (isWideChip ? 14.0 : 21.0))
                + CGFloat(sin(visual.bobPhase * 5.2)) * 4.8

            // Anchor the TOP-INNER corner of the icon/chip right inside `mouthPt` so it dangles naturally from the jaws!
            let iconRect = CGRect(
                x: visual.facingRight ? (mouthPt.x - iconW * 0.12) : (mouthPt.x - iconW * 0.88),
                y: mouthPt.y - iconH * 0.82,
                width: iconW,
                height: iconH
            )

            ctx.saveGState()
            ctx.translateBy(x: mouthPt.x, y: mouthPt.y)
            ctx.rotate(by: swingDeg * .pi / 180.0)
            ctx.translateBy(x: -mouthPt.x, y: -mouthPt.y)

            // Clip out a small upper-muzzle bite notch at `mouthPt` so the upper lip overlaps the bitten corner!
            ctx.saveGState()
            let fullClip = CGMutablePath()
            fullClip.addRect(iconRect.insetBy(dx: -40, dy: -40))
            let muzzleNotch = CGRect(
                x: mouthPt.x - (visual.facingRight ? iconH * 0.24 : iconH * 0.06),
                y: mouthPt.y - iconH * 0.08,
                width: iconH * 0.30,
                height: iconH * 0.26
            )
            fullClip.addEllipse(in: muzzleNotch)
            ctx.addPath(fullClip)
            ctx.clip(using: .evenOdd)

            ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 3.0, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.24))
            ctx.draw(visual.iconImage, in: iconRect)
            ctx.restoreGState()

            // Crisp cel-shaded upper-lip bite arc + tiny white canine fang gripping the corner of the icon!
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(2.1)
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: mouthPt.x - dir * 3.0, y: mouthPt.y + 1.5))
            ctx.addQuadCurve(
                to: CGPoint(x: mouthPt.x + dir * 7.5, y: mouthPt.y - 1.5),
                control: CGPoint(x: mouthPt.x + dir * 2.5, y: mouthPt.y - 3.0)
            )
            ctx.strokePath()

            // Tiny triangular white fang gripping the icon!
            let fang = CGMutablePath()
            let fx = mouthPt.x + dir * 3.8
            let fy = mouthPt.y - 1.2
            fang.move(to: CGPoint(x: fx - 2.0, y: fy + 0.8))
            fang.addLine(to: CGPoint(x: fx + 2.0, y: fy + 0.4))
            fang.addLine(to: CGPoint(x: fx + dir * 0.4, y: fy - 3.6))
            fang.closeSubpath()
            ctx.addPath(fang)
            ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            ctx.fillPath()
            ctx.addPath(fang)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(1.3)
            ctx.strokePath()

            if let label = visual.labelText, !label.isEmpty {
                drawFinderDesktopLabelPill(in: ctx, text: label, centerX: iconRect.midX, topY: iconRect.minY - 1.5)
            }
            ctx.restoreGState()
        }
    }

    public static func drawFinderDesktopLabelPill(
        in ctx: CGContext,
        text: String,
        centerX: CGFloat,
        topY: CGFloat
    ) {
        let trimmed = text.count > 12 ? String(text.prefix(11)) + "…" : text
        let font = NSFont.systemFont(ofSize: 8.5, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let nsStr = trimmed as NSString
        let textSize = nsStr.size(withAttributes: attrs)
        let pillW = ceil(textSize.width) + 8.0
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
            let digX = spriteRect.midX + dir * spriteRect.width * 0.22
            let iconSize = spriteRect.width * 0.32
            let rise = min(1.0, emergeProgress) * (iconSize * 0.75)
            let rect = CGRect(
                x: digX - iconSize * 0.5,
                y: spriteRect.minY - iconSize * 0.35 + rise,
                width: iconSize,
                height: iconSize
            )
            ctx.saveGState()
            ctx.draw(icon, in: rect)
            ctx.restoreGState()

        case .plucking(let tugProgress, let popBurst, let facingRight, _):
            let dir: CGFloat = facingRight ? 1.0 : -1.0
            let anchorX = spriteRect.midX + dir * spriteRect.width * 0.26
            let anchorY = spriteRect.minY + 2

            if let icon = emergingIcon, tugProgress > 0.02 && popBurst <= 0.01 {
                let iconSize = spriteRect.width * 0.35
                let stretchY = 1.0 + sin(tugProgress * .pi) * 0.28
                let stretchX = 1.0 - sin(tugProgress * .pi) * 0.14
                let lift = tugProgress * (iconSize * 0.70)
                let rect = CGRect(
                    x: anchorX - (iconSize * stretchX) * 0.5,
                    y: anchorY - iconSize * 0.45 + lift,
                    width: iconSize * stretchX,
                    height: iconSize * stretchY
                )
                ctx.saveGState()
                ctx.draw(icon, in: rect)
                ctx.restoreGState()
            }

            if popBurst > 0.02 {
                let r = spriteRect.width * (0.14 + popBurst * 0.26)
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
            let pawX = spriteRect.midX + dir * spriteRect.width * 0.22
            let baseY = spriteRect.minY + 1.5

            ctx.saveGState()
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let moundW = spriteRect.width * 0.36
            let moundH = spriteRect.height * 0.12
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

            let throwDir = -dir
            for i in 0..<5 {
                let t = CGFloat((phase * 2.8 + Double(i) * 0.20).truncatingRemainder(dividingBy: 1.0))
                let arcX = pawX + throwDir * (6.0 + t * spriteRect.width * 0.42)
                let arcY = baseY + 3.0 + (sin(t * .pi) * (17.0 + CGFloat(i % 2) * 9.0))
                let r = max(2.2, (1.0 - t * 0.45) * 4.0)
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

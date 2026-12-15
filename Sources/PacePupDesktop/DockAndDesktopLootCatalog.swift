import AppKit
import CoreGraphics
import Foundation
import PacePupPackKit

public enum PupLootKind: String, Codable, Sendable, Equatable {
    case dockApp
    case realDesktopFile
    case dugTreasure
    case textToken
}

public struct CarriedLootItem: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: PupLootKind
    public var title: String
    public var iconImage: CGImage
    public var iconAspectRatio: CGFloat
    public var showsFinderLabelPill: Bool
    public var preferredGrip: CarryGripStyle
    public var dockReturnAnchor: CGPoint?
    public var realDesktopFilePath: String?
    public var realDesktopFileName: String?
    public var pluckedDockAppPath: String?
    public var pluckedTextTokenID: String?

    public init(
        id: UUID = UUID(),
        kind: PupLootKind,
        title: String,
        iconImage: CGImage,
        iconAspectRatio: CGFloat = 1.0,
        showsFinderLabelPill: Bool,
        preferredGrip: CarryGripStyle = .inMouth,
        dockReturnAnchor: CGPoint? = nil,
        realDesktopFilePath: String? = nil,
        realDesktopFileName: String? = nil,
        pluckedDockAppPath: String? = nil,
        pluckedTextTokenID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.iconImage = iconImage
        self.iconAspectRatio = max(0.8, min(2.6, iconAspectRatio))
        self.showsFinderLabelPill = showsFinderLabelPill
        self.preferredGrip = preferredGrip
        self.dockReturnAnchor = dockReturnAnchor
        self.realDesktopFilePath = realDesktopFilePath
        self.realDesktopFileName = realDesktopFileName
        self.pluckedDockAppPath = pluckedDockAppPath
        self.pluckedTextTokenID = pluckedTextTokenID
    }

    public static func == (lhs: CarriedLootItem, rhs: CarriedLootItem) -> Bool {
        lhs.id == rhs.id
    }
}

public struct DockAppTileEntry: Sendable, Equatable {
    public var title: String
    public var appPath: String?
    public var normalizedSlotT: CGFloat

    public init(title: String, appPath: String?, normalizedSlotT: CGFloat) {
        self.title = title
        self.appPath = appPath
        self.normalizedSlotT = min(0.94, max(0.06, normalizedSlotT))
    }
}

public struct ResolvedDockMischiefSlot: Sendable, Equatable {
    public var pupOrigin: CGPoint
    public var dockSeamAnchor: CGPoint
    public var dockEdge: DockPlacement

    public init(pupOrigin: CGPoint, dockSeamAnchor: CGPoint, dockEdge: DockPlacement) {
        self.pupOrigin = pupOrigin
        self.dockSeamAnchor = dockSeamAnchor
        self.dockEdge = dockEdge
    }
}

@MainActor
public final class DockAndDesktopLootCatalog {
    private var iconCache: [String: CGImage] = [:]

    public init() {}

    /// Picks a REAL live Dock tile (`AXUIElement` sub-pixel frame) to walk/climb to and pluck or dig!
    public func pickLiveDockTarget<R: RandomNumberGenerator>(
        playfield: ResolvedScreenPlayfield,
        panelSize: CGSize,
        preferPluckableNonRunning: Bool,
        rng: inout R
    ) -> (tile: LiveDockTile, slot: ResolvedDockMischiefSlot, loot: CarriedLootItem)? {
        let tiles = RealDesktopAndDockBridge.shared.queryLiveDockTiles(for: playfield)
        guard !tiles.isEmpty else { return nil }

        let candidates: [LiveDockTile]
        if preferPluckableNonRunning {
            let pluckable = tiles.filter {
                !$0.isRunning && $0.title != "Finder" && $0.title != "Apps" && $0.title != "PacePup"
            }
            candidates = pluckable.isEmpty ? tiles.filter { $0.title != "Finder" } : pluckable
        } else {
            let nonFinder = tiles.filter { $0.title != "Finder" }
            candidates = nonFinder.isEmpty ? tiles : nonFinder
        }

        guard let chosen = (candidates.isEmpty ? tiles : candidates).randomElement(using: &rng) else {
            return nil
        }

        let slot = Self.resolveSlot(forLiveTile: chosen, playfield: playfield, panelSize: panelSize)
        let cgIcon = iconForPathOrTitle(path: chosen.appPath, title: chosen.title)
        let grip: CarryGripStyle = Bool.random(using: &rng) ? .onBack : .inMouth
        let loot = CarriedLootItem(
            kind: .dockApp,
            title: chosen.title,
            iconImage: cgIcon,
            showsFinderLabelPill: false,
            preferredGrip: grip,
            dockReturnAnchor: slot.dockSeamAnchor,
            pluckedDockAppPath: chosen.appPath
        )
        return (chosen, slot, loot)
    }

    /// Picks a REAL file/folder currently sitting on the user's `~/Desktop` (`bla`, etc.) with its real screen coordinates!
    /// Never invents fake dummy filenames.
    public func pickRealDesktopFileTarget<R: RandomNumberGenerator>(
        rng: inout R
    ) -> (desktopItem: RealDesktopIconItem, loot: CarriedLootItem)? {
        let realItems = RealDesktopAndDockBridge.shared.availableRealDesktopItems()
        guard let chosen = realItems.randomElement(using: &rng) else {
            return nil
        }
        let cgIcon = iconForPathOrTitle(path: chosen.fullPath, title: chosen.name)
        let grip: CarryGripStyle = Bool.random(using: &rng) ? .onBack : .inMouth
        let loot = CarriedLootItem(
            kind: .realDesktopFile,
            title: chosen.name,
            iconImage: cgIcon,
            showsFinderLabelPill: true,
            preferredGrip: grip,
            dockReturnAnchor: chosen.appKitPosition,
            realDesktopFilePath: chosen.fullPath,
            realDesktopFileName: chosen.name
        )
        return (chosen, loot)
    }

    public func pickDugUpDockPrize<R: RandomNumberGenerator>(
        playfield: ResolvedScreenPlayfield,
        panelSize: CGSize,
        dockReturnAnchor: CGPoint?,
        rng: inout R
    ) -> CarriedLootItem {
        if Double.random(in: 0...1, using: &rng) < 0.65,
           let dockHit = pickLiveDockTarget(
            playfield: playfield,
            panelSize: panelSize,
            preferPluckableNonRunning: false,
            rng: &rng
           ) {
            var item = dockHit.loot
            if let anchor = dockReturnAnchor {
                item.dockReturnAnchor = anchor
            }
            return item
        }
        let kindIdx = Int.random(in: 0...2, using: &rng)
        let titles = ["황금 뼈다귀", "레트로 디스켓", "반짝 별조각"]
        let key = "treasure:\(kindIdx)"
        let cg: CGImage
        if let cached = iconCache[key] {
            cg = cached
        } else {
            let drawn = Self.drawTreasureIcon(kind: kindIdx)
            iconCache[key] = drawn
            cg = drawn
        }
        return CarriedLootItem(
            kind: .dugTreasure,
            title: titles[kindIdx],
            iconImage: cg,
            showsFinderLabelPill: false,
            preferredGrip: kindIdx == 0 ? .inMouth : .onBack,
            dockReturnAnchor: dockReturnAnchor
        )
    }

    /// Creates a crisp, non-destructive code-token chip carrying the exact syntax-highlighted word plucked from an editor line!
    public func makeTextTokenLoot(from token: PluckableTextToken) -> CarriedLootItem {
        let rendered = Self.drawPluckedTextTokenChip(token: token)
        return CarriedLootItem(
            kind: .textToken,
            title: token.text,
            iconImage: rendered.image,
            iconAspectRatio: rendered.aspectRatio,
            showsFinderLabelPill: false,
            preferredGrip: .inMouth,
            dockReturnAnchor: CGPoint(x: token.appKitFrame.midX, y: token.appKitFrame.midY),
            pluckedTextTokenID: token.id
        )
    }

    public func iconForPathOrTitle(path: String?, title: String) -> CGImage {
        let key = "icon:\(path ?? title)"
        if let cached = iconCache[key] {
            return cached
        }
        var rendered: CGImage?
        if let p = path, FileManager.default.fileExists(atPath: p) {
            let nsIcon = NSWorkspace.shared.icon(forFile: p)
            rendered = Self.rasterizeNSImage(nsIcon, dimension: 64)
        }
        if rendered == nil {
            if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == title }),
               let nsIcon = running.icon {
                rendered = Self.rasterizeNSImage(nsIcon, dimension: 64)
            }
        }
        let finalImg = rendered ?? Self.drawTreasureIcon(kind: 1)
        iconCache[key] = finalImg
        return finalImg
    }

    public static func resolveSlot(
        forLiveTile tile: LiveDockTile,
        playfield: ResolvedScreenPlayfield,
        panelSize: CGSize
    ) -> ResolvedDockMischiefSlot {
        let walkable = playfield.walkableFrame
        let floorY = walkable.minY - PupCanvasView.bottomPadding
        let minX = walkable.minX - PupCanvasView.horizontalPadding * 0.5
        let maxX = max(minX, walkable.maxX - panelSize.width + PupCanvasView.horizontalPadding * 0.5)
        let maxY = max(floorY + 40, walkable.maxY - panelSize.height + 8)
        let edge = playfield.dockPlacement == .hiddenOrNone ? .bottom : playfield.dockPlacement

        switch edge {
        case .bottom, .hiddenOrNone:
            let anchorX = tile.appKitFrame.midX
            let pupX = min(max(minX, anchorX - panelSize.width * 0.5), maxX)
            return ResolvedDockMischiefSlot(
                pupOrigin: CGPoint(x: pupX, y: floorY),
                dockSeamAnchor: CGPoint(x: anchorX, y: max(tile.appKitFrame.midY, walkable.minY - 12)),
                dockEdge: .bottom
            )
        case .left:
            let anchorY = tile.appKitFrame.midY
            let pupY = min(max(floorY + 12, anchorY - panelSize.height * 0.36), maxY)
            return ResolvedDockMischiefSlot(
                pupOrigin: CGPoint(x: minX, y: pupY),
                dockSeamAnchor: CGPoint(x: tile.appKitFrame.midX, y: anchorY),
                dockEdge: .left
            )
        case .right:
            let anchorY = tile.appKitFrame.midY
            let pupY = min(max(floorY + 12, anchorY - panelSize.height * 0.36), maxY)
            return ResolvedDockMischiefSlot(
                pupOrigin: CGPoint(x: maxX, y: pupY),
                dockSeamAnchor: CGPoint(x: tile.appKitFrame.midX, y: anchorY),
                dockEdge: .right
            )
        }
    }

    /// Pure testable slot resolver for normalized (`0...1`) Dock coordinates.
    public static func resolveDockSlotTarget(
        playfield: ResolvedScreenPlayfield,
        liveDockRects: [CGRect],
        normalizedSlotT: CGFloat,
        panelSize: CGSize
    ) -> ResolvedDockMischiefSlot {
        let t = min(0.92, max(0.08, normalizedSlotT))
        let walkable = playfield.walkableFrame
        let floorY = walkable.minY - PupCanvasView.bottomPadding
        let minX = walkable.minX - PupCanvasView.horizontalPadding * 0.5
        let maxX = max(minX, walkable.maxX - panelSize.width + PupCanvasView.horizontalPadding * 0.5)
        let maxY = max(floorY + 40, walkable.maxY - panelSize.height + 8)

        let matchingDockRect = liveDockRects.first { $0.intersects(playfield.screenFrame) }
        let edge: DockPlacement = (playfield.dockPlacement == .hiddenOrNone) ? .bottom : playfield.dockPlacement

        switch edge {
        case .bottom, .hiddenOrNone:
            let barMinX: CGFloat
            let barMaxX: CGFloat
            if let rect = matchingDockRect, rect.width > 80 {
                barMinX = rect.minX + 20
                barMaxX = max(barMinX + 20, rect.maxX - 20)
            } else {
                let estW = playfield.screenFrame.width * 0.54
                barMinX = playfield.screenFrame.midX - estW * 0.5
                barMaxX = playfield.screenFrame.midX + estW * 0.5
            }
            let anchorX = barMinX + (barMaxX - barMinX) * t
            let pupX = min(max(minX, anchorX - panelSize.width * 0.5), maxX)
            return ResolvedDockMischiefSlot(
                pupOrigin: CGPoint(x: pupX, y: floorY),
                dockSeamAnchor: CGPoint(x: anchorX, y: walkable.minY),
                dockEdge: .bottom
            )

        case .left:
            let barMinY: CGFloat
            let barMaxY: CGFloat
            if let rect = matchingDockRect, rect.height > 80 {
                barMinY = rect.minY + 20
                barMaxY = max(barMinY + 20, rect.maxY - 20)
            } else {
                let estH = walkable.height * 0.56
                barMinY = walkable.midY - estH * 0.5
                barMaxY = walkable.midY + estH * 0.5
            }
            let anchorY = barMaxY - (barMaxY - barMinY) * t
            let pupY = min(max(floorY + 24, anchorY - panelSize.height * 0.35), maxY)
            return ResolvedDockMischiefSlot(
                pupOrigin: CGPoint(x: minX, y: pupY),
                dockSeamAnchor: CGPoint(x: walkable.minX, y: anchorY),
                dockEdge: .left
            )

        case .right:
            let barMinY: CGFloat
            let barMaxY: CGFloat
            if let rect = matchingDockRect, rect.height > 80 {
                barMinY = rect.minY + 20
                barMaxY = max(barMinY + 20, rect.maxY - 20)
            } else {
                let estH = walkable.height * 0.56
                barMinY = walkable.midY - estH * 0.5
                barMaxY = walkable.midY + estH * 0.5
            }
            let anchorY = barMaxY - (barMaxY - barMinY) * t
            let pupY = min(max(floorY + 24, anchorY - panelSize.height * 0.35), maxY)
            return ResolvedDockMischiefSlot(
                pupOrigin: CGPoint(x: maxX, y: pupY),
                dockSeamAnchor: CGPoint(x: walkable.maxX, y: anchorY),
                dockEdge: .right
            )
        }
    }

    private static func rasterizeNSImage(_ image: NSImage, dimension: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: dimension,
                height: dimension,
                bitsPerComponent: 8,
                bytesPerRow: dimension * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(
            in: NSRect(x: 0, y: 0, width: dimension, height: dimension),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private static func drawTreasureIcon(kind: Int) -> CGImage {
        let dim = 64
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let ink = RGBAColor(hex: "#3B2820").cgColor
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch kind {
        case 0:
            let gold = RGBAColor(hex: "#FDE68A").cgColor
            ctx.saveGState()
            ctx.translateBy(x: 32, y: 32)
            ctx.rotate(by: 0.35)
            let shaft = CGRect(x: -15, y: -5.5, width: 30, height: 11)
            let knobs = [
                CGRect(x: -22, y: -11, width: 12, height: 12),
                CGRect(x: -22, y: -1, width: 12, height: 12),
                CGRect(x: 10, y: -11, width: 12, height: 12),
                CGRect(x: 10, y: -1, width: 12, height: 12)
            ]
            ctx.setFillColor(gold)
            for k in knobs { ctx.fillEllipse(in: k) }
            ctx.fill(shaft)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(3.2)
            for k in knobs { ctx.strokeEllipse(in: k) }
            ctx.stroke(shaft)
            ctx.setFillColor(gold)
            ctx.fill(shaft.insetBy(dx: -2, dy: 1.4))
            ctx.restoreGState()

        case 1:
            let bodyRect = CGRect(x: 11, y: 10, width: 42, height: 44)
            let path = CGPath(roundedRect: bodyRect, cornerWidth: 6, cornerHeight: 6, transform: nil)
            ctx.addPath(path)
            ctx.setFillColor(RGBAColor(hex: "#93C5FD").cgColor)
            ctx.fillPath()
            ctx.setFillColor(RGBAColor(hex: "#FFFBEB").cgColor)
            ctx.fill(CGRect(x: 18, y: 12, width: 28, height: 18))
            ctx.setFillColor(RGBAColor(hex: "#E2E8F0").cgColor)
            ctx.fill(CGRect(x: 20, y: 38, width: 22, height: 14))
            ctx.addPath(path)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(3.2)
            ctx.strokePath()

        default:
            let path = CGMutablePath()
            for i in 0..<10 {
                let r: CGFloat = (i % 2 == 0) ? 23.0 : 11.0
                let angle = CGFloat(i) * (.pi / 5.0) + (.pi / 2.0)
                let pt = CGPoint(x: 32 + cos(angle) * r, y: 32 + sin(angle) * r)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(RGBAColor(hex: "#FCD34D").cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(ink)
            ctx.setLineWidth(3.2)
            ctx.strokePath()
        }

        return ctx.makeImage()!
    }

    private static func drawPluckedTextTokenChip(token: PluckableTextToken) -> (image: CGImage, aspectRatio: CGFloat) {
        let displayWord = token.text.count > 14 ? String(token.text.prefix(13)) + "…" : token.text
        let font = NSFont(name: token.fontName, size: 22.0)
            ?? NSFont.monospacedSystemFont(ofSize: 22.0, weight: .semibold)
        let fgNSColor = NSColor(
            srgbRed: token.foregroundColor.r,
            green: token.foregroundColor.g,
            blue: token.foregroundColor.b,
            alpha: 1.0
        )
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fgNSColor
        ]
        let nsStr = displayWord as NSString
        let textSize = nsStr.size(withAttributes: attrs)

        let canvasH = 54
        let rawW = Int(ceil(textSize.width)) + 30
        let canvasW = min(144, max(68, rawW))
        let aspect = CGFloat(canvasW) / CGFloat(canvasH)

        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: canvasW * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.interpolationQuality = .high

        let cardRect = CGRect(x: 3, y: 4, width: CGFloat(canvasW - 6), height: CGFloat(canvasH - 8))
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 10, cornerHeight: 10, transform: nil)

        let bg = token.isDarkEditor
            ? RGBAColor(
                r: min(1.0, token.editorBackgroundColor.r + 0.05),
                g: min(1.0, token.editorBackgroundColor.g + 0.05),
                b: min(1.0, token.editorBackgroundColor.b + 0.07),
                a: 0.98
            )
            : RGBAColor(hex: "#FFFDF9", alpha: 0.98)
        let borderColor = token.isDarkEditor
            ? RGBAColor(hex: "#CBD5E1").cgColor
            : RGBAColor(hex: "#3B2820").cgColor

        ctx.addPath(cardPath)
        ctx.setFillColor(bg.cgColor)
        ctx.fillPath()

        // Left syntax-color stripe inside the code chip
        ctx.saveGState()
        ctx.addPath(cardPath)
        ctx.clip()
        ctx.setFillColor(token.foregroundColor.cgColor)
        ctx.fill(CGRect(x: cardRect.minX, y: cardRect.minY, width: 5.5, height: cardRect.height))
        ctx.restoreGState()

        ctx.addPath(cardPath)
        ctx.setStrokeColor(borderColor)
        ctx.setLineWidth(3.2)
        ctx.strokePath()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let drawX = max(cardRect.minX + 10, cardRect.midX - textSize.width * 0.5 + 2)
        let drawY = cardRect.midY - textSize.height * 0.5
        nsStr.draw(at: NSPoint(x: drawX, y: drawY), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()

        return (ctx.makeImage()!, aspect)
    }
}

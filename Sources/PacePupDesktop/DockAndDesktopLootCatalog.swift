import AppKit
import CoreGraphics
import Foundation
import UniformTypeIdentifiers
import PacePupPackKit

public enum PupLootKind: String, Codable, Sendable, Equatable {
    case dockApp
    case desktopItem
    case dugTreasure
}

public struct CarriedLootItem: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: PupLootKind
    public var title: String
    public var iconImage: CGImage
    public var showsFinderLabelPill: Bool
    public var dockReturnAnchor: CGPoint?

    public init(
        id: UUID = UUID(),
        kind: PupLootKind,
        title: String,
        iconImage: CGImage,
        showsFinderLabelPill: Bool,
        dockReturnAnchor: CGPoint? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.iconImage = iconImage
        self.showsFinderLabelPill = showsFinderLabelPill
        self.dockReturnAnchor = dockReturnAnchor
    }

    public static func == (lhs: CarriedLootItem, rhs: CarriedLootItem) -> Bool {
        lhs.id == rhs.id
    }
}

public struct DockAppTileEntry: Sendable, Equatable {
    public var title: String
    public var appPath: String?
    /// Normalized position (`0.08...0.92`) along the user's Dock bar.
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
    private var cachedDockEntries: [DockAppTileEntry] = []
    private var lastDockRefreshTime: TimeInterval = -1000
    private var iconCache: [String: CGImage] = [:]

    private static let playfulDesktopFiles: [(name: String, utType: UTType)] = [
        ("무제 폴더", .folder),
        ("스크린샷.png", .png),
        ("최종_진짜최종.pdf", .pdf),
        ("간식_목록.txt", .plainText),
        ("백업_보관함.zip", .zip),
        ("프로젝트_정리", .folder),
        ("비밀_메모.txt", .plainText)
    ]

    public init() {}

    public func dockEntries() -> [DockAppTileEntry] {
        let now = ProcessInfo.processInfo.systemUptime
        if !cachedDockEntries.isEmpty && (now - lastDockRefreshTime) < 45.0 {
            return cachedDockEntries
        }
        lastDockRefreshTime = now
        cachedDockEntries = Self.discoverDockEntries()
        return cachedDockEntries
    }

    public func pickRandomDockLoot<R: RandomNumberGenerator>(
        dockReturnAnchor: CGPoint?,
        rng: inout R
    ) -> (entry: DockAppTileEntry, loot: CarriedLootItem) {
        let entries = dockEntries()
        let chosen = entries.randomElement(using: &rng)
            ?? DockAppTileEntry(title: "Finder", appPath: "/System/Library/CoreServices/Finder.app", normalizedSlotT: 0.12)
        let cgIcon = iconForDockEntry(chosen)
        let item = CarriedLootItem(
            kind: .dockApp,
            title: chosen.title,
            iconImage: cgIcon,
            showsFinderLabelPill: false,
            dockReturnAnchor: dockReturnAnchor
        )
        return (chosen, item)
    }

    public func pickRandomDesktopItemLoot<R: RandomNumberGenerator>(
        rng: inout R
    ) -> CarriedLootItem {
        let spec = Self.playfulDesktopFiles.randomElement(using: &rng) ?? ("무제 폴더", .folder)
        let key = "ut:\(spec.utType.identifier)"
        let cg: CGImage
        if let cached = iconCache[key] {
            cg = cached
        } else {
            let nsImg = NSWorkspace.shared.icon(for: spec.utType)
            let rendered = Self.rasterizeNSImage(nsImg, dimension: 64) ?? Self.drawTreasureIcon(kind: 0)
            iconCache[key] = rendered
            cg = rendered
        }
        return CarriedLootItem(
            kind: .desktopItem,
            title: spec.name,
            iconImage: cg,
            showsFinderLabelPill: true,
            dockReturnAnchor: nil
        )
    }

    public func pickDugUpDockPrize<R: RandomNumberGenerator>(
        dockReturnAnchor: CGPoint?,
        rng: inout R
    ) -> CarriedLootItem {
        // 60% chance digging at the Dock pops out an actual Dock app icon, 40% a cute cel-shaded treasure!
        if Double.random(in: 0...1, using: &rng) < 0.60 {
            return pickRandomDockLoot(dockReturnAnchor: dockReturnAnchor, rng: &rng).loot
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
            dockReturnAnchor: dockReturnAnchor
        )
    }

    public func iconForDockEntry(_ entry: DockAppTileEntry) -> CGImage {
        let key = "dock:\(entry.appPath ?? entry.title)"
        if let cached = iconCache[key] {
            return cached
        }
        var rendered: CGImage?
        if let path = entry.appPath, FileManager.default.fileExists(atPath: path) {
            let nsIcon = NSWorkspace.shared.icon(forFile: path)
            rendered = Self.rasterizeNSImage(nsIcon, dimension: 64)
        }
        if rendered == nil {
            if let running = NSWorkspace.shared.runningApplications.first(where: {
                $0.localizedName == entry.title
            }), let nsIcon = running.icon {
                rendered = Self.rasterizeNSImage(nsIcon, dimension: 64)
            }
        }
        let finalImg = rendered ?? Self.drawTreasureIcon(kind: 1)
        iconCache[key] = finalImg
        return finalImg
    }

    /// Resolves where a pup should walk/climb to interact with a given normalized Dock slot (`0...1`).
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
            let seamY = walkable.minY
            return ResolvedDockMischiefSlot(
                pupOrigin: CGPoint(x: pupX, y: floorY),
                dockSeamAnchor: CGPoint(x: anchorX, y: seamY),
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
            // Dock order top-to-bottom maps t=0 near top, t=1 near bottom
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

    // MARK: - Dock Discovery & Icon Rasterization

    private static func discoverDockEntries() -> [DockAppTileEntry] {
        var rawItems: [(title: String, path: String?)] = [
            ("Finder", "/System/Library/CoreServices/Finder.app")
        ]

        if let dockDefaults = UserDefaults(suiteName: "com.apple.dock"),
           let persistentApps = dockDefaults.array(forKey: "persistent-apps") as? [[String: Any]] {
            for appEntry in persistentApps {
                guard let tileData = appEntry["tile-data"] as? [String: Any] else { continue }
                let label = (tileData["file-label"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                var resolvedPath: String?
                if let fileData = tileData["file-data"] as? [String: Any],
                   let urlStr = fileData["_CFURLString"] as? String {
                    if let url = URL(string: urlStr), url.isFileURL {
                        resolvedPath = url.path
                    } else if urlStr.hasPrefix("/") {
                        resolvedPath = urlStr
                    }
                }
                let title = !label.isEmpty
                    ? label
                    : (resolvedPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "")
                if !title.isEmpty {
                    rawItems.append((title, resolvedPath))
                }
            }
        }

        // Supplement with currently open regular apps if Dock plist had few items
        if rawItems.count < 4 {
            for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
                guard let name = app.localizedName, !name.isEmpty else { continue }
                if !rawItems.contains(where: { $0.title == name }) {
                    rawItems.append((name, app.bundleURL?.path))
                }
            }
        }

        // Guaranteed system fallbacks
        let fallbacks = [
            ("Safari", "/Applications/Safari.app"),
            ("메모", "/System/Applications/Notes.app"),
            ("터미널", "/System/Applications/Utilities/Terminal.app"),
            ("계산기", "/System/Applications/Calculator.app"),
            ("음악", "/System/Applications/Music.app")
        ]
        if rawItems.count < 3 {
            for fb in fallbacks where !rawItems.contains(where: { $0.path == fb.1 }) {
                rawItems.append(fb)
            }
        }

        let total = max(1, rawItems.count)
        return rawItems.enumerated().map { idx, item in
            // Leave room on the trailing end for Trash / Downloads stacks
            let t = (CGFloat(idx) + 0.5) / CGFloat(total + 1)
            return DockAppTileEntry(title: item.title, appPath: item.path, normalizedSlotT: t)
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

    /// Cel-shaded `#3B2820` outlined treasure icons unearthed when digging the Dock.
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
            // Golden Bone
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
            // Retro Floppy Diskette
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
            // Shiny 5-point Star
            let path = CGMutablePath()
            let cx: CGFloat = 32
            let cy: CGFloat = 32
            for i in 0..<10 {
                let r: CGFloat = (i % 2 == 0) ? 23.0 : 11.0
                let angle = CGFloat(i) * (.pi / 5.0) + (.pi / 2.0)
                let pt = CGPoint(x: cx + cos(angle) * r, y: cy + sin(angle) * r)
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
}

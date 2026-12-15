import AppKit
import CoreGraphics
import Foundation
import PacePupPackKit

@MainActor
private final class DroppedLootCanvasView: NSView {
    var item: CarriedLootItem? {
        didSet { needsDisplay = true }
    }
    var scaleProgress: CGFloat = 1.0 {
        didSet { needsDisplay = true }
    }
    var onClicked: (() -> Void)?

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func iconHitRect() -> CGRect {
        let iconSize: CGFloat = 36
        let x = (bounds.width - iconSize) * 0.5
        let y = bounds.height - iconSize - 6
        return CGRect(x: x - 4, y: max(2, y - 14), width: iconSize + 8, height: iconSize + 18)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview != nil ? convert(point, from: superview) : point
        return iconHitRect().contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard iconHitRect().contains(local) else { return }
        onClicked?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let item else { return }
        ctx.clear(bounds)
        ctx.interpolationQuality = .high

        let iconSize: CGFloat = 36 * scaleProgress
        let iconRect = CGRect(
            x: (bounds.width - iconSize) * 0.5,
            y: bounds.height - iconSize - 6,
            width: iconSize,
            height: iconSize
        )

        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -2),
            blur: 4.5,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.25)
        )
        ctx.draw(item.iconImage, in: iconRect)
        ctx.restoreGState()

        if item.showsFinderLabelPill || item.kind == .dockApp {
            PropellerAndMischiefRenderer.drawFinderDesktopLabelPill(
                in: ctx,
                text: item.title,
                centerX: bounds.midX,
                topY: iconRect.minY - 2
            )
        }
    }
}

@MainActor
private final class DockEmptySlotGhostView: NSView {
    var label: String = ""
    var alphaProgress: CGFloat = 1.0 {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        let inset = bounds.insetBy(dx: 7, dy: 7)
        let path = CGPath(roundedRect: inset, cornerWidth: 10, cornerHeight: 10, transform: nil)

        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.14, blue: 0.18, alpha: 0.20 * alphaProgress))
        ctx.fillPath()

        ctx.addPath(path)
        ctx.setStrokeColor(RGBAColor(hex: "#FFFBEB", alpha: 0.82 * alphaProgress).cgColor)
        ctx.setLineWidth(2.0)
        ctx.setLineDash(phase: 0, lengths: [4.5, 3.5])
        ctx.strokePath()
        ctx.restoreGState()
    }
}

@MainActor
public final class StashedDesktopLootEntry {
    public let item: CarriedLootItem
    public var position: CGPoint
    public var remainingLifetime: Double
    public var isReturningToOrigin: Bool = false
    fileprivate var returnElapsed: Double = 0
    fileprivate var returnStartOrigin: CGPoint = .zero
    fileprivate var returnTargetOrigin: CGPoint = .zero
    fileprivate let panel: NSPanel
    fileprivate let canvas: DroppedLootCanvasView

    fileprivate init(item: CarriedLootItem, position: CGPoint, lifetime: Double) {
        self.item = item
        self.position = position
        self.remainingLifetime = lifetime
        let size = CGSize(width: 82, height: 62)
        let p = NSPanel(
            contentRect: NSRect(origin: position, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.level = PupCompanionPanel.companionWindowLevel
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.ignoresMouseEvents = true

        let view = DroppedLootCanvasView(frame: NSRect(origin: .zero, size: size))
        view.item = item
        p.contentView = view
        self.panel = p
        self.canvas = view
    }
}

/// Manages temporary stashed desktop icons (dropped by pups or waiting to be snatched mid-flight)
/// and temporary dashed "missing slot" markers right at the Dock seam when a pup plucks a Dock icon.
@MainActor
public final class DesktopLootStageManager {
    public static let maxStashedItems = 3

    public private(set) var stashedEntries: [StashedDesktopLootEntry] = []

    private struct GhostSlot {
        let id: UUID
        let panel: NSPanel
        let view: DockEmptySlotGhostView
        var remaining: Double
    }
    private var ghostSlots: [GhostSlot] = []

    public init() {}

    public func showDockPluckedGhost(at seamPoint: CGPoint, edge: DockPlacement, label: String) {
        if ghostSlots.count >= 2, let oldest = ghostSlots.first {
            oldest.panel.orderOut(nil)
            ghostSlots.removeFirst()
        }
        let size = CGSize(width: 50, height: 50)
        let origin: CGPoint = switch edge {
        case .bottom, .hiddenOrNone:
            CGPoint(x: seamPoint.x - size.width * 0.5, y: seamPoint.y - size.height * 0.55)
        case .left:
            CGPoint(x: seamPoint.x - size.width * 0.45, y: seamPoint.y - size.height * 0.5)
        case .right:
            CGPoint(x: seamPoint.x - size.width * 0.55, y: seamPoint.y - size.height * 0.5)
        }

        let panel = NSPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.level = PupCompanionPanel.companionWindowLevel
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let view = DockEmptySlotGhostView(frame: NSRect(origin: .zero, size: size))
        view.label = label
        panel.contentView = view
        panel.orderFrontRegardless()
        ghostSlots.append(GhostSlot(id: UUID(), panel: panel, view: view, remaining: 6.5))
    }

    public func stashLootOnDesktop(
        _ item: CarriedLootItem,
        at screenOrigin: CGPoint,
        spaceConfig: DesktopSpaceConfiguration
    ) {
        if stashedEntries.count >= Self.maxStashedItems, let oldest = stashedEntries.first {
            beginReturningEntry(oldest)
        }

        let entry = StashedDesktopLootEntry(item: item, position: screenOrigin, lifetime: 26.0)
        entry.canvas.onClicked = { [weak self, weak entry] in
            guard let self, let entry else { return }
            self.beginReturningEntry(entry)
        }
        applyConfiguration(spaceConfig, to: entry)
        if spaceConfig.isEnabled {
            entry.panel.orderFrontRegardless()
        }
        stashedEntries.append(entry)
    }

    /// Allows a flying or strolling pup to snatch an existing stashed icon right off the desktop!
    public func claimNearestStashedLoot(near point: CGPoint, maxDistance: CGFloat) -> CarriedLootItem? {
        var bestIdx: Int?
        var bestDist = maxDistance
        for (idx, entry) in stashedEntries.enumerated() where !entry.isReturningToOrigin {
            let center = CGPoint(x: entry.position.x + 41, y: entry.position.y + 31)
            let d = hypot(center.x - point.x, center.y - point.y)
            if d <= bestDist {
                bestDist = d
                bestIdx = idx
            }
        }
        guard let idx = bestIdx else { return nil }
        let removed = stashedEntries.remove(at: idx)
        removed.panel.orderOut(nil)
        return removed.item
    }

    public func returnAllLootImmediately() {
        for entry in stashedEntries where !entry.isReturningToOrigin {
            beginReturningEntry(entry)
        }
    }

    public func clearAll() {
        for entry in stashedEntries {
            entry.panel.orderOut(nil)
        }
        stashedEntries.removeAll()
        for ghost in ghostSlots {
            ghost.panel.orderOut(nil)
        }
        ghostSlots.removeAll()
    }

    public func applySpaceConfiguration(_ config: DesktopSpaceConfiguration) {
        for entry in stashedEntries {
            applyConfiguration(config, to: entry)
            if config.isEnabled {
                entry.panel.orderFrontRegardless()
            } else {
                entry.panel.orderOut(nil)
            }
        }
        if !config.isEnabled {
            for ghost in ghostSlots {
                ghost.panel.orderOut(nil)
            }
        }
    }

    public func refreshMouseHitMasks(at mousePt: CGPoint, clickThroughEnabled: Bool) {
        for entry in stashedEntries {
            if clickThroughEnabled || entry.isReturningToOrigin {
                if !entry.panel.ignoresMouseEvents {
                    entry.panel.ignoresMouseEvents = true
                }
                continue
            }
            let frame = NSRect(origin: entry.position, size: CGSize(width: 82, height: 62))
            let hits: Bool
            if frame.contains(mousePt) {
                let local = CGPoint(x: mousePt.x - entry.position.x, y: mousePt.y - entry.position.y)
                hits = entry.canvas.iconHitRect().contains(local)
            } else {
                hits = false
            }
            if entry.panel.ignoresMouseEvents != !hits {
                entry.panel.ignoresMouseEvents = !hits
            }
        }
    }

    public func step(dt: Double) {
        // 1. Update Dock ghost slots
        var idx = ghostSlots.count - 1
        while idx >= 0 {
            ghostSlots[idx].remaining -= dt
            let rem = ghostSlots[idx].remaining
            if rem <= 0 {
                ghostSlots[idx].panel.orderOut(nil)
                ghostSlots.remove(at: idx)
            } else if rem < 1.8 {
                ghostSlots[idx].view.alphaProgress = CGFloat(max(0, rem / 1.8))
            }
            idx -= 1
        }

        // 2. Update stashed desktop items & smooth parabolic return arcs back to the Dock!
        var eIdx = stashedEntries.count - 1
        while eIdx >= 0 {
            let entry = stashedEntries[eIdx]
            if entry.isReturningToOrigin {
                entry.returnElapsed += dt
                let dur = 0.52
                let t = min(1.0, entry.returnElapsed / dur)
                let eased = 1.0 - pow(1.0 - t, 3.0)
                let x = entry.returnStartOrigin.x + (entry.returnTargetOrigin.x - entry.returnStartOrigin.x) * CGFloat(eased)
                let linearY = entry.returnStartOrigin.y + (entry.returnTargetOrigin.y - entry.returnStartOrigin.y) * CGFloat(eased)
                let arcY = linearY + CGFloat(sin(t * .pi)) * 68.0
                entry.position = CGPoint(x: x, y: arcY)
                entry.panel.setFrameOrigin(entry.position)
                entry.canvas.scaleProgress = CGFloat(max(0.25, 1.0 - t * 0.55))
                if t >= 1.0 {
                    entry.panel.orderOut(nil)
                    stashedEntries.remove(at: eIdx)
                }
            } else {
                entry.remainingLifetime -= dt
                if entry.remainingLifetime <= 0 {
                    beginReturningEntry(entry)
                }
            }
            eIdx -= 1
        }
    }

    private func beginReturningEntry(_ entry: StashedDesktopLootEntry) {
        guard !entry.isReturningToOrigin else { return }
        entry.isReturningToOrigin = true
        entry.panel.ignoresMouseEvents = true
        entry.returnElapsed = 0
        entry.returnStartOrigin = entry.position
        if let dockPt = entry.item.dockReturnAnchor {
            entry.returnTargetOrigin = CGPoint(x: dockPt.x - 41, y: dockPt.y - 24)
        } else {
            entry.returnTargetOrigin = CGPoint(x: entry.position.x, y: entry.position.y + 42)
        }
    }

    private func applyConfiguration(_ config: DesktopSpaceConfiguration, to entry: StashedDesktopLootEntry) {
        var behavior: NSWindow.CollectionBehavior = [.stationary, .ignoresCycle]
        if config.followsAllDesktopSpaces {
            behavior.insert(.canJoinAllSpaces)
        } else {
            behavior.insert(.moveToActiveSpace)
        }
        if config.followsFullScreenApps {
            behavior.insert(.fullScreenAuxiliary)
        }
        entry.panel.collectionBehavior = behavior
    }
}

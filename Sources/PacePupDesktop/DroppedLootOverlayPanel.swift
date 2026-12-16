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

        let isWideChip = item.iconAspectRatio > 1.15
        let baseH: CGFloat = isWideChip ? 26 : 36
        let iconH = baseH * scaleProgress
        let iconW = min(bounds.width - 4, iconH * max(0.85, item.iconAspectRatio))
        let iconRect = CGRect(
            x: (bounds.width - iconW) * 0.5,
            y: bounds.height - iconH - 6,
            width: iconW,
            height: iconH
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
private final class PluckedTextSlotMaskView: NSView {
    var backgroundFill: RGBAColor = RGBAColor(hex: "#FFFFFF")
    var strokeTint: RGBAColor = RGBAColor(hex: "#64748B")

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)

        let outer = bounds.insetBy(dx: 0.5, dy: 0.5)
        let fillPath = CGPath(roundedRect: outer, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
        ctx.saveGState()
        ctx.addPath(fillPath)
        ctx.setFillColor(backgroundFill.cgColor)
        ctx.fillPath()

        let dashedRect = outer.insetBy(dx: 1.0, dy: 1.5)
        if dashedRect.width > 4 && dashedRect.height > 4 {
            let dashPath = CGPath(roundedRect: dashedRect, cornerWidth: 2.8, cornerHeight: 2.8, transform: nil)
            ctx.addPath(dashPath)
            ctx.setStrokeColor(RGBAColor(r: strokeTint.r, g: strokeTint.g, b: strokeTint.b, a: 0.34).cgColor)
            ctx.setLineWidth(1.1)
            ctx.setLineDash(phase: 0, lengths: [3.2, 2.4])
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}

@MainActor
private final class NonActivatingOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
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
        let p = NonActivatingOverlayPanel(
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
        p.becomesKeyOnlyIfNeeded = true
        p.level = PupCompanionPanel.companionWindowLevel
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.setAccessibilityElement(false)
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
    public static let maxActiveTextMasks = 2

    public private(set) var stashedEntries: [StashedDesktopLootEntry] = []

    private struct GhostSlot {
        let id: UUID
        let panel: NSPanel
        let view: DockEmptySlotGhostView
        var remaining: Double
    }
    private var ghostSlots: [GhostSlot] = []

    private struct ActiveTextMaskSlot {
        let tokenID: String
        let ownerPID: pid_t
        let windowID: Int
        let panel: NSPanel
        var remainingSafetyTTL: Double
    }
    private var textMaskSlots: [ActiveTextMaskSlot] = []

    public var onItemFinishedReturning: ((CarriedLootItem) -> Void)?

    public init() {}

    var yieldsToOverlay = false {
        didSet {
            for entry in stashedEntries { entry.panel.level = level }
            for mask in textMaskSlots { mask.panel.level = .init(rawValue: level.rawValue - 1) }
        }
    }

    private var level: NSWindow.Level {
        yieldsToOverlay ? .init(rawValue: NSWindow.Level.floating.rawValue - 1) : PupCompanionPanel.companionWindowLevel
    }

    public var hasActiveTextMasks: Bool {
        !textMaskSlots.isEmpty
    }

    public var activeMaskedTokenIDs: Set<String> {
        Set(textMaskSlots.map(\.tokenID))
    }

    /// Places a non-destructive, click-through visual mask over a plucked word in an editor so the word appears
    /// physically missing without modifying 1 byte of the underlying text buffer!
    public func showPluckedTextMask(
        for token: PluckableTextToken,
        spaceConfig: DesktopSpaceConfiguration
    ) {
        removeTextMask(tokenID: token.id)
        if textMaskSlots.count >= Self.maxActiveTextMasks, let oldest = textMaskSlots.first {
            oldest.panel.orderOut(nil)
            textMaskSlots.removeFirst()
        }

        let maskFrame = token.appKitFrame.insetBy(dx: -1.5, dy: -1.0)
        let p = NonActivatingOverlayPanel(
            contentRect: maskFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        // Sit just below the companion pups so pups walking over the slot render in front of the gap!
        p.level = NSWindow.Level(rawValue: level.rawValue - 1)
        p.setAccessibilityElement(false)
        p.ignoresMouseEvents = true

        var behavior: NSWindow.CollectionBehavior = [.stationary, .ignoresCycle]
        if spaceConfig.followsAllDesktopSpaces {
            behavior.insert(.canJoinAllSpaces)
        } else {
            behavior.insert(.moveToActiveSpace)
        }
        if spaceConfig.followsFullScreenApps {
            behavior.insert(.fullScreenAuxiliary)
        }
        p.collectionBehavior = behavior

        let maskView = PluckedTextSlotMaskView(frame: NSRect(origin: .zero, size: maskFrame.size))
        maskView.backgroundFill = token.editorBackgroundColor
        maskView.strokeTint = token.foregroundColor
        p.contentView = maskView

        if spaceConfig.isEnabled {
            p.orderFrontRegardless()
        }
        textMaskSlots.append(
            ActiveTextMaskSlot(
                tokenID: token.id,
                ownerPID: token.ownerPID,
                windowID: token.windowID,
                panel: p,
                remainingSafetyTTL: 16.0
            )
        )
    }

    public func removeTextMask(tokenID: String) {
        for idx in textMaskSlots.indices.reversed() where textMaskSlots[idx].tokenID == tokenID {
            textMaskSlots[idx].panel.orderOut(nil)
            textMaskSlots.remove(at: idx)
        }
    }

    public func clearAllTextMasks() {
        for slot in textMaskSlots {
            slot.panel.orderOut(nil)
        }
        textMaskSlots.removeAll()
    }

    /// Launches a plucked code-token chip immediately on a smooth parabolic return arc back into its exact editor word slot!
    public func returnTextTokenToOrigin(
        _ item: CarriedLootItem,
        from screenOrigin: CGPoint,
        spaceConfig: DesktopSpaceConfiguration
    ) {
        let entry = StashedDesktopLootEntry(item: item, position: screenOrigin, lifetime: 0.5)
        applyConfiguration(spaceConfig, to: entry)
        if spaceConfig.isEnabled {
            entry.panel.level = level
            entry.panel.orderFrontRegardless()
        }
        stashedEntries.append(entry)
        beginReturningEntry(entry)
    }

    public func showDockPluckedGhost(at seamPoint: CGPoint, edge: DockPlacement, label: String) {
        // Removed floating dashed rectangle overlay: real Dock tiles already shift cleanly on pluck,
        // and a border-straddling dashed box looks like a stray UI selection artifact.
    }

    public func stashLootOnDesktop(
        _ item: CarriedLootItem,
        at screenOrigin: CGPoint,
        spaceConfig: DesktopSpaceConfiguration
    ) {
        if stashedEntries.count >= Self.maxStashedItems, let oldest = stashedEntries.first {
            beginReturningEntry(oldest)
        }

        let entry = StashedDesktopLootEntry(item: item, position: screenOrigin, lifetime: 20.0)
        entry.canvas.onClicked = { [weak self, weak entry] in
            guard let self, let entry else { return }
            self.beginReturningEntry(entry)
        }
        applyConfiguration(spaceConfig, to: entry)
        if spaceConfig.isEnabled {
            entry.panel.level = level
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
        clearAllTextMasks()
    }

    public func applySpaceConfiguration(_ config: DesktopSpaceConfiguration) {
        for entry in stashedEntries {
            applyConfiguration(config, to: entry)
            if config.isEnabled {
                entry.panel.level = level
                entry.panel.orderFrontRegardless()
            } else {
                entry.panel.orderOut(nil)
            }
        }
        if !config.isEnabled || !config.textSnatchMischiefEnabled {
            clearAllTextMasks()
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
                    let finishedItem = entry.item
                    if let tokID = finishedItem.pluckedTextTokenID {
                        removeTextMask(tokenID: tokID)
                    }
                    entry.panel.orderOut(nil)
                    stashedEntries.remove(at: eIdx)
                    onItemFinishedReturning?(finishedItem)
                }
            } else {
                entry.remainingLifetime -= dt
                if entry.remainingLifetime <= 0 {
                    beginReturningEntry(entry)
                }
            }
            eIdx -= 1
        }

        // 3. Hard safety TTL on text masks so no mask can ever stay orphaned
        var mIdx = textMaskSlots.count - 1
        while mIdx >= 0 {
            textMaskSlots[mIdx].remainingSafetyTTL -= dt
            if textMaskSlots[mIdx].remainingSafetyTTL <= 0 {
                textMaskSlots[mIdx].panel.orderOut(nil)
                textMaskSlots.remove(at: mIdx)
            }
            mIdx -= 1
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

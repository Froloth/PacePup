import AppKit
import CoreGraphics
import Foundation
import PacePupPackKit

/// Visual state for Dock digging / icon-plucking particle & comic-strain overlays drawn inside `PupCanvasView`.
public enum PupDockMischiefOverlay: Sendable, Equatable {
    case none
    case digging(phase: Double, facingRight: Bool, dockEdge: DockPlacement, emergingProgress: CGFloat)
    case plucking(tugProgress: CGFloat, popBurstProgress: CGFloat, facingRight: Bool, dockEdge: DockPlacement)
}

/// Visual state for an icon or treasure physically gripped in the jaws, strapped on the back, or hugged in paws.
public struct CarriedLootVisual: Sendable, Equatable {
    public var characterID: String
    public var gripStyle: CarryGripStyle
    public var iconImage: CGImage
    public var iconAspectRatio: CGFloat
    public var labelText: String?
    public var facingRight: Bool
    public var bobPhase: Double

    public init(
        characterID: String = "boksili",
        gripStyle: CarryGripStyle = .inMouth,
        iconImage: CGImage,
        iconAspectRatio: CGFloat = 1.0,
        labelText: String?,
        facingRight: Bool,
        bobPhase: Double
    ) {
        self.characterID = characterID
        self.gripStyle = gripStyle
        self.iconImage = iconImage
        self.iconAspectRatio = iconAspectRatio
        self.labelText = labelText
        self.facingRight = facingRight
        self.bobPhase = bobPhase
    }

    public static func == (lhs: CarriedLootVisual, rhs: CarriedLootVisual) -> Bool {
        lhs.characterID == rhs.characterID
            && lhs.gripStyle == rhs.gripStyle
            && lhs.iconImage === rhs.iconImage
            && abs(lhs.iconAspectRatio - rhs.iconAspectRatio) < 0.001
            && lhs.labelText == rhs.labelText
            && lhs.facingRight == rhs.facingRight
            && abs(lhs.bobPhase - rhs.bobPhase) < 0.0001
    }
}

public struct PupPoseTransform: Sendable, Equatable {
    public var scaleX: CGFloat
    public var scaleY: CGFloat
    public var rotationDegrees: CGFloat
    public var hopOffsetY: CGFloat
    public var pivotsFromTop: Bool
    public var pivotsFromCenter: Bool
    public var showsParachute: Bool
    public var parachuteDeployProgress: CGFloat
    public var showsPropeller: Bool
    public var propellerDeployProgress: CGFloat
    public var propellerRotorAngle: CGFloat
    public var propellerSpinIntensity: CGFloat
    public var dockMischief: PupDockMischiefOverlay
    public var accentHex: String

    public init(
        scaleX: CGFloat = 1.0,
        scaleY: CGFloat = 1.0,
        rotationDegrees: CGFloat = 0.0,
        hopOffsetY: CGFloat = 0.0,
        pivotsFromTop: Bool = false,
        pivotsFromCenter: Bool = false,
        showsParachute: Bool = false,
        parachuteDeployProgress: CGFloat = 1.0,
        showsPropeller: Bool = false,
        propellerDeployProgress: CGFloat = 0.0,
        propellerRotorAngle: CGFloat = 0.0,
        propellerSpinIntensity: CGFloat = 0.0,
        dockMischief: PupDockMischiefOverlay = .none,
        accentHex: String = "#34D399"
    ) {
        self.scaleX = scaleX
        self.scaleY = scaleY
        self.rotationDegrees = rotationDegrees
        self.hopOffsetY = hopOffsetY
        self.pivotsFromTop = pivotsFromTop
        self.pivotsFromCenter = pivotsFromCenter
        self.showsParachute = showsParachute
        self.parachuteDeployProgress = parachuteDeployProgress
        self.showsPropeller = showsPropeller
        self.propellerDeployProgress = propellerDeployProgress
        self.propellerRotorAngle = propellerRotorAngle
        self.propellerSpinIntensity = propellerSpinIntensity
        self.dockMischief = dockMischief
        self.accentHex = accentHex
    }

    public static let identity = PupPoseTransform()
}

@MainActor
public final class PupCanvasView: NSView {
    var showsCompanionBubble = false {
        didSet { if oldValue != showsCompanionBubble { needsDisplay = true } }
    }

    public var spriteImage: CGImage? {
        didSet { needsDisplay = true }
    }
    /// Unflipped base character frame mask used for pixel-accurate silhouette hit-testing.
    public var characterID: String = "boksili"
    public var baseSilhouetteMask: SpriteSilhouetteMask?
    public var facingRightForHitTest: Bool = true

    public var carriedLootVisual: CarriedLootVisual? {
        didSet {
            if carriedLootVisual != oldValue {
                needsDisplay = true
            }
        }
    }

    /// Emerging icon preview shown while digging or tugging an icon out of the Dock.
    public var emergingDockIcon: CGImage? {
        didSet {
            if emergingDockIcon !== oldValue {
                needsDisplay = true
            }
        }
    }

    public var spriteSizePoints: CGFloat = 82 {
        didSet { needsDisplay = true }
    }
    public var poseTransform: PupPoseTransform = .identity {
        didSet {
            if poseTransform != oldValue {
                needsDisplay = true
            }
        }
    }

    public static let horizontalPadding: CGFloat = 34
    public static let bottomPadding: CGFloat = 6
    public static let topPadding: CGFloat = 52

    public var onDragBegan: ((NSPoint) -> Void)?
    public var onDragMoved: ((NSPoint) -> Void)?
    public var onDragEnded: ((NSPoint) -> Void)?
    public var onSingleClick: (() -> Void)?
    public var contextMenuProvider: (() -> NSMenu?)?

    private var dragStartScreenPoint: NSPoint?
    private var didMoveDuringDrag = false

    public override var isOpaque: Bool { false }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public func currentSpriteRect() -> CGRect {
        let spriteX = (bounds.width - spriteSizePoints) * 0.5
        let baseSpriteY = Self.bottomPadding + max(0, poseTransform.hopOffsetY)
        return CGRect(
            x: spriteX,
            y: baseSpriteY,
            width: spriteSizePoints,
            height: spriteSizePoints
        )
    }

    public func currentRotationPivot(for spriteRect: CGRect) -> CGPoint {
        if poseTransform.pivotsFromCenter {
            return CGPoint(x: spriteRect.midX, y: spriteRect.midY)
        }
        return CGPoint(
            x: spriteRect.midX,
            y: poseTransform.showsParachute
                ? spriteRect.maxY + spriteSizePoints * 0.28
                : (poseTransform.pivotsFromTop
                    ? spriteRect.maxY - spriteSizePoints * 0.12
                    : spriteRect.minY + spriteSizePoints * 0.06)
        )
    }

    public func hitsCharacterSilhouette(atLocalPoint localPt: CGPoint) -> Bool {
        guard bounds.contains(localPt) else { return false }
        let spriteRect = currentSpriteRect()
        let pivot = currentRotationPivot(for: spriteRect)
        let lootHitRect: CGRect? = if let carried = carriedLootVisual {
            PropellerAndMischiefRenderer.carriedLootRect(
                for: spriteRect,
                characterID: carried.characterID,
                gripStyle: carried.gripStyle,
                facingRight: carried.facingRight,
                hasLabel: carried.labelText != nil,
                aspectRatio: carried.iconAspectRatio
            )
        } else {
            nil
        }

        return SpriteSilhouetteHitTester.hitsCharacter(
            localPoint: localPt,
            spriteRect: spriteRect,
            pivot: pivot,
            rotationDegrees: poseTransform.rotationDegrees,
            scaleX: poseTransform.scaleX,
            scaleY: poseTransform.scaleY,
            facingRight: facingRightForHitTest,
            mask: baseSilhouetteMask,
            carriedItemRectInSpriteSpace: lootHitRect
        )
    }

    public func hitsCharacterSilhouette(atScreenPoint screenPt: CGPoint, panelOrigin: CGPoint) -> Bool {
        let local = CGPoint(x: screenPt.x - panelOrigin.x, y: screenPt.y - panelOrigin.y)
        return hitsCharacterSilhouette(atLocalPoint: local)
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview != nil ? convert(point, from: superview) : point
        if dragStartScreenPoint != nil || hitsCharacterSilhouette(atLocalPoint: local) {
            return self
        }
        return nil
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        let local = convert(event.locationInWindow, from: nil)
        guard hitsCharacterSilhouette(atLocalPoint: local) else { return nil }
        return contextMenuProvider?()
    }

    public override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard hitsCharacterSilhouette(atLocalPoint: local) else { return }

        if event.modifierFlags.contains(.control) {
            if let menu = contextMenuProvider?() {
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }
            return
        }
        let screenPt = NSEvent.mouseLocation
        dragStartScreenPoint = screenPt
        didMoveDuringDrag = false
        onDragBegan?(screenPt)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard dragStartScreenPoint != nil else { return }
        let screenPt = NSEvent.mouseLocation
        if let start = dragStartScreenPoint,
           hypot(screenPt.x - start.x, screenPt.y - start.y) > 3.0 {
            didMoveDuringDrag = true
        }
        onDragMoved?(screenPt)
    }

    public override func mouseUp(with event: NSEvent) {
        guard dragStartScreenPoint != nil else { return }
        let screenPt = NSEvent.mouseLocation
        onDragEnded?(screenPt)
        if !didMoveDuringDrag {
            onSingleClick?()
        }
        dragStartScreenPoint = nil
        didMoveDuringDrag = false
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let cg = spriteImage else { return }
        ctx.clear(bounds)
        ctx.interpolationQuality = .high

        let spriteRect = currentSpriteRect()
        let pivot = currentRotationPivot(for: spriteRect)

        if showsCompanionBubble {
            let badge = NSRect(x: bounds.midX - 15, y: bounds.maxY - 32, width: 30, height: 26)
            NSColor.controlBackgroundColor.setFill()
            NSBezierPath(roundedRect: badge, xRadius: 12, yRadius: 12).fill()
            ("♥" as NSString).draw(at: CGPoint(x: badge.minX + 8, y: badge.minY + 3),
                                   withAttributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.systemPink])
        }

        // Ground/edge Dock digging or icon-plucking effects anchored to the Dock seam
        if poseTransform.dockMischief != .none {
            PropellerAndMischiefRenderer.drawDockMischiefBehindSprite(
                in: ctx,
                spriteRect: spriteRect,
                overlay: poseTransform.dockMischief,
                emergingIcon: emergingDockIcon,
                accentHex: poseTransform.accentHex
            )
        }

        ctx.saveGState()
        ctx.translateBy(x: pivot.x, y: pivot.y)
        if poseTransform.rotationDegrees != 0 {
            ctx.rotate(by: poseTransform.rotationDegrees * .pi / 180.0)
        }
        if poseTransform.scaleX != 1.0 || poseTransform.scaleY != 1.0 {
            ctx.scaleBy(x: poseTransform.scaleX, y: poseTransform.scaleY)
        }
        ctx.translateBy(x: -pivot.x, y: -pivot.y)

        if poseTransform.showsParachute {
            ParachuteRenderer.drawParachute(
                in: ctx,
                spriteRect: spriteRect,
                accentHex: poseTransform.accentHex,
                deployProgress: poseTransform.parachuteDeployProgress
            )
        }

        if let carried = carriedLootVisual {
            PropellerAndMischiefRenderer.drawCarriedLootBehindCharacter(
                in: ctx,
                spriteRect: spriteRect,
                visual: carried,
                accentHex: poseTransform.accentHex
            )
        }

        ctx.draw(cg, in: spriteRect)

        if poseTransform.showsPropeller && poseTransform.propellerDeployProgress > 0.02 {
            PropellerAndMischiefRenderer.drawPropellerHat(
                in: ctx,
                spriteRect: spriteRect,
                characterID: characterID,
                facingRight: facingRightForHitTest,
                accentHex: poseTransform.accentHex,
                deployProgress: poseTransform.propellerDeployProgress,
                rotorAngle: poseTransform.propellerRotorAngle,
                spinIntensity: poseTransform.propellerSpinIntensity
            )
        }

        if let carried = carriedLootVisual {
            PropellerAndMischiefRenderer.drawCarriedLoot(
                in: ctx,
                spriteRect: spriteRect,
                visual: carried,
                accentHex: poseTransform.accentHex
            )
        }

        ctx.restoreGState()

        if poseTransform.dockMischief != .none {
            PropellerAndMischiefRenderer.drawDockMischiefForeground(
                in: ctx,
                spriteRect: spriteRect,
                overlay: poseTransform.dockMischief,
                accentHex: poseTransform.accentHex
            )
        }
    }
}

@MainActor
public final class PupCompanionPanel: NSPanel {
    /// Renders above the macOS Dock (`kCGDockWindowLevel = 20`) and below the menu bar (`25`)
    /// so pups digging or plucking Dock icons appear right on top of the Dock bar instead of behind it.
    public static var companionWindowLevel: NSWindow.Level {
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
    }

    public let canvasView = PupCanvasView()

    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        setAccessibilityElement(false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        level = Self.companionWindowLevel
        isMovableByWindowBackground = false
        animationBehavior = .none
        titleVisibility = .hidden
        titlebarAppearsTransparent = true

        canvasView.frame = NSRect(origin: .zero, size: contentRect.size)
        canvasView.autoresizingMask = [.width, .height]
        contentView = canvasView

        applySpaceConfiguration(.init())
    }

    func present(enabled: Bool, policy: CompanionStagePolicy, safe: Bool) {
        let targetLevel = policy.yieldLevel ? NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1) : Self.companionWindowLevel
        if level != targetLevel { level = targetLevel }
        if policy.clickThrough { ignoresMouseEvents = true }
        if enabled && !policy.hidden && safe {
            if !isVisible { orderFrontRegardless() }
        } else if isVisible {
            orderOut(nil)
        }
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func applySpaceConfiguration(_ config: DesktopSpaceConfiguration) {
        var behavior: NSWindow.CollectionBehavior = [.stationary, .ignoresCycle]
        if config.followsAllDesktopSpaces {
            behavior.insert(.canJoinAllSpaces)
        } else {
            behavior.insert(.moveToActiveSpace)
        }
        if config.followsFullScreenApps {
            behavior.insert(.fullScreenAuxiliary)
        } else {
            behavior.insert(.fullScreenDisallowsTiling)
        }
        collectionBehavior = behavior
        hidesOnDeactivate = false
        if config.clickThroughEnabled {
            ignoresMouseEvents = true
        }
    }
}

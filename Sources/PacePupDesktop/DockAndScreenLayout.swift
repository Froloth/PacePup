import AppKit
import CoreGraphics
import Foundation

public enum DockPlacement: String, Codable, Sendable, Equatable {
    case bottom
    case left
    case right
    case hiddenOrNone
}

public struct ResolvedScreenPlayfield: Sendable, Equatable {
    public var screenFrame: CGRect
    public var walkableFrame: CGRect
    public var dockPlacement: DockPlacement
    public var isDockAutoHidden: Bool
    public var notchTopInset: CGFloat

    public init(
        screenFrame: CGRect,
        walkableFrame: CGRect,
        dockPlacement: DockPlacement,
        isDockAutoHidden: Bool,
        notchTopInset: CGFloat
    ) {
        self.screenFrame = screenFrame
        self.walkableFrame = walkableFrame
        self.dockPlacement = dockPlacement
        self.isDockAutoHidden = isDockAutoHidden
        self.notchTopInset = notchTopInset
    }
}

public enum DockAndScreenLayout {
    /// Pure geometry resolver testable with synthetic screen/visible/dock rects.
    public static func resolvePlayfield(
        screenFrame: CGRect,
        visibleFrame: CGRect,
        safeTopInset: CGFloat = 0,
        liveDockRectsAppKit: [CGRect] = []
    ) -> ResolvedScreenPlayfield {
        let leftInset = max(0, visibleFrame.minX - screenFrame.minX)
        let rightInset = max(0, screenFrame.maxX - visibleFrame.maxX)
        let bottomInset = max(0, visibleFrame.minY - screenFrame.minY)
        let topMenuInset = max(24, screenFrame.maxY - visibleFrame.maxY, safeTopInset)

        // When Dock is visible permanently, its inset is typically >= 24pt.
        // When auto-hidden, macOS leaves a ~4pt trigger reservation on that edge.
        var placement: DockPlacement = .hiddenOrNone
        var autoHidden = false

        if bottomInset >= 20 {
            placement = .bottom
        } else if leftInset >= 20 {
            placement = .left
        } else if rightInset >= 20 {
            placement = .right
        } else {
            autoHidden = true
            if bottomInset >= 1.5 {
                placement = .bottom
            } else if leftInset >= 1.5 {
                placement = .left
            } else if rightInset >= 1.5 {
                placement = .right
            }
        }

        var minX = screenFrame.minX + (placement == .left && !autoHidden ? leftInset : 0)
        var maxX = screenFrame.maxX - (placement == .right && !autoHidden ? rightInset : 0)
        var minY = screenFrame.minY + (placement == .bottom && !autoHidden ? bottomInset : 0)
        let maxY = screenFrame.maxY - topMenuInset

        // Overlay live on-screen Dock window bounds (handles auto-hidden Dock sliding out dynamically!)
        for dockRect in liveDockRectsAppKit where dockRect.intersects(screenFrame) {
            let intersection = dockRect.intersection(screenFrame)
            guard intersection.width > 24 && intersection.height > 24 else { continue }

            // Classify which edge this live Dock bar hugs
            let nearBottom = (intersection.minY - screenFrame.minY) < 28 && intersection.width > intersection.height
            let nearLeft = (intersection.minX - screenFrame.minX) < 28 && intersection.height > intersection.width
            let nearRight = (screenFrame.maxX - intersection.maxX) < 28 && intersection.height > intersection.width

            if nearBottom && intersection.height < screenFrame.height * 0.28 {
                placement = .bottom
                minY = max(minY, intersection.maxY)
            } else if nearLeft && intersection.width < screenFrame.width * 0.28 {
                placement = .left
                minX = max(minX, intersection.maxX)
            } else if nearRight && intersection.width < screenFrame.width * 0.28 {
                placement = .right
                maxX = min(maxX, intersection.minX)
            }
        }

        let safeWidth = max(120, maxX - minX)
        let safeHeight = max(120, maxY - minY)
        let walkable = CGRect(x: minX, y: minY, width: safeWidth, height: safeHeight)

        return ResolvedScreenPlayfield(
            screenFrame: screenFrame,
            walkableFrame: walkable,
            dockPlacement: placement,
            isDockAutoHidden: autoHidden,
            notchTopInset: safeTopInset
        )
    }

    @MainActor
    public static func liveDockRectsInAppKit() -> [CGRect] {
        guard let primaryHeight = NSScreen.screens.first?.frame.height,
              primaryHeight > 0,
              let infoList = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
              ) as? [[String: Any]] else {
            return []
        }

        var rects: [CGRect] = []
        for entry in infoList {
            guard let owner = entry[kCGWindowOwnerName as String] as? String,
                  owner == "Dock" else { continue }
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            // Dock bar window sits above normal windows (typically layer 20); ignore full-screen wallpaper layers
            guard layer >= 10 && layer <= 35,
                  let dict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let qRect = CGRect(dictionaryRepresentation: dict) else {
                continue
            }
            let appKitRect = DesktopWindowScanner.quartzToAppKitRect(
                quartzRect: qRect,
                primaryScreenHeight: primaryHeight
            )
            // Exclude full-screen overlay helpers
            if appKitRect.width < 160 || appKitRect.height < 160 {
                rects.append(appKitRect)
            }
        }
        return rects
    }

    @MainActor
    public static func allResolvedPlayfields() -> [ResolvedScreenPlayfield] {
        let dockRects = liveDockRectsInAppKit()
        let screens = NSScreen.screens
        if screens.isEmpty {
            let fallback = CGRect(x: 0, y: 40, width: 1440, height: 860)
            return [ResolvedScreenPlayfield(
                screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                walkableFrame: fallback,
                dockPlacement: .bottom,
                isDockAutoHidden: false,
                notchTopInset: 0
            )]
        }
        return screens.map { screen in
            resolvePlayfield(
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame,
                safeTopInset: screen.safeAreaInsets.top,
                liveDockRectsAppKit: dockRects
            )
        }
    }

    public static func playfield(containing point: CGPoint, from list: [ResolvedScreenPlayfield]) -> ResolvedScreenPlayfield {
        if let exact = list.first(where: { $0.screenFrame.contains(point) }) {
            return exact
        }
        // Closest screen by Euclidean horizontal/vertical distance
        return list.min(by: { a, b in
            distanceSquared(from: point, to: a.screenFrame) < distanceSquared(from: point, to: b.screenFrame)
        }) ?? list[0]
    }

    private static func distanceSquared(from pt: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = pt.x < rect.minX ? (rect.minX - pt.x) : (pt.x > rect.maxX ? (pt.x - rect.maxX) : 0)
        let dy = pt.y < rect.minY ? (rect.minY - pt.y) : (pt.y > rect.maxY ? (pt.y - rect.maxY) : 0)
        return dx * dx + dy * dy
    }
}

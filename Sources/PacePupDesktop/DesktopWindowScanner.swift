import AppKit
import CoreGraphics
import Foundation

public struct PerchableWindowSurface: Sendable, Equatable, Identifiable {
    public var id: Int
    public var ownerName: String
    /// Window rectangle in AppKit global screen coordinates (bottom-left origin).
    public var appKitFrame: CGRect

    public init(id: Int, ownerName: String, appKitFrame: CGRect) {
        self.id = id
        self.ownerName = ownerName
        self.appKitFrame = appKitFrame
    }

    public var topY: CGFloat { appKitFrame.maxY }
    public var minX: CGFloat { appKitFrame.minX }
    public var maxX: CGFloat { appKitFrame.maxX }
}

public enum DesktopWindowScanner {
    @MainActor
    static func localSurfaces() -> (protected: Bool, overlay: Bool) {
        let front = NSWorkspace.shared.frontmostApplication
        var sensitive = DesktopSurfacePolicy.protectedApp(bundle: front?.bundleIdentifier, owner: front?.localizedName)
        var overlay = false
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                  kCGNullWindowID) as? [[String: Any]] ?? []
        var seen = Set<pid_t>()
        for entry in windows {
            guard let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  seen.insert(pid).inserted else { continue }
            let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
            let owner = entry[kCGWindowOwnerName as String] as? String
            if DesktopSurfacePolicy.isOverlay(bundle: bundle, owner: owner) {
                overlay = true
            } else if DesktopSurfacePolicy.protectedApp(bundle: bundle, owner: owner) {
                sensitive = true
            }
        }
        return (sensitive, overlay)
    }

    /// Converts a Quartz window bounds rect (top-left origin of primary display)
    /// into AppKit global screen coordinates (bottom-left origin of primary display).
    public static func quartzToAppKitRect(
        quartzRect: CGRect,
        primaryScreenHeight: CGFloat
    ) -> CGRect {
        let appKitY = primaryScreenHeight - quartzRect.origin.y - quartzRect.height
        return CGRect(
            x: quartzRect.origin.x,
            y: appKitY,
            width: quartzRect.width,
            height: quartzRect.height
        )
    }

    @MainActor
    public static func scanPerchableWindows(
        excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        within walkableFrame: CGRect,
        pupWidth: CGFloat
    ) -> [PerchableWindowSurface] {
        // Primary screen in AppKit is always screens.first (origin 0,0)
        guard let primaryHeight = NSScreen.screens.first?.frame.height,
              primaryHeight > 0,
              let infoList = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID
              ) as? [[String: Any]] else {
            return []
        }

        var results: [PerchableWindowSurface] = []
        var occludingRectsAbove: [CGRect] = []

        for entry in infoList {
            let pid = entry[kCGWindowOwnerPID as String] as? pid_t ?? 0
            if pid == excludingPID { continue }

            let layer = entry[kCGWindowLayer as String] as? Int ?? -1
            if layer != 0 { continue }

            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1.0
            if alpha < 0.25 { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let qRect = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }

            let rect = quartzToAppKitRect(quartzRect: qRect, primaryScreenHeight: primaryHeight)

            // Ignore tiny utility popups and maximized windows whose top touches the menu bar
            let minWidth = max(180.0, pupWidth * 2.2)
            let topHeadroom = walkableFrame.maxY - rect.maxY
            let aboveFloor = rect.maxY - walkableFrame.minY

            if rect.width >= minWidth,
               rect.height >= 120,
               topHeadroom >= pupWidth * 0.95,
               aboveFloor >= 64,
               rect.intersects(walkableFrame) {
                let midProbe = CGPoint(x: rect.midX, y: rect.maxY + 4)
                let isCovered = occludingRectsAbove.contains { $0.contains(midProbe) }
                if !isCovered {
                    let winID = entry[kCGWindowNumber as String] as? Int ?? 0
                    let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
                    if winID != 0, DesktopSurfacePolicy.permitsProcess(
                        bundle: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, owner: owner
                    ) {
                        results.append(PerchableWindowSurface(id: winID, ownerName: owner, appKitFrame: rect))
                    }
                }
            }

            if rect.width > 80 && rect.height > 80 {
                occludingRectsAbove.append(rect)
            }
            if results.count >= 6 {
                break
            }
        }

        return results
    }
}

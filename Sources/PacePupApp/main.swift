import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import PacePupDesktop
import PacePupMenuBar
import PacePupPackKit
import PacePupTelemetry

@MainActor
final class PacePupAppDelegate: NSObject, NSApplicationDelegate {
    var coordinator: PacePupCoordinator?
    var statusController: MenuBarStatusController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        let coordinator = PacePupCoordinator()
        let statusController = MenuBarStatusController(coordinator: coordinator)
        self.coordinator = coordinator
        self.statusController = statusController

        if args.contains("--verify-spaces-json") {
            coordinator.desktopStage.setActiveCharacters(["boksili", "leo", "pipo", "momo"])
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            runSpacesVerificationAndExit(coordinator: coordinator)
            return
        }

        if let idx = args.firstIndex(of: "--render-dashboard-snapshot"), idx + 1 < args.count {
            let outputPath = args[idx + 1]
            let isDark = args.contains("--dark")
            for _ in 0..<6 {
                _ = coordinator.telemetryService.sampleNow()
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            renderSwiftUISnapshot(
                PacePupDashboardView(coordinator: coordinator),
                appearanceName: isDark ? .darkAqua : .aqua,
                to: URL(fileURLWithPath: outputPath)
            )
            NSApplication.shared.terminate(nil)
            return
        }

        if let idx = args.firstIndex(of: "--render-settings-snapshot"), idx + 1 < args.count {
            let outputPath = args[idx + 1]
            let isDark = args.contains("--dark")
            let tab: PacePupSettingsSection = args.contains("--tab-characters")
                ? .characters
                : (args.contains("--tab-menubar") ? .menuBar : .general)
            renderSwiftUISnapshot(
                PacePupSettingsView(
                    coordinator: coordinator,
                    tabModel: SettingsTabSelectionModel(selected: tab),
                    showsInlineTabHeader: true
                ),
                appearanceName: isDark ? .darkAqua : .aqua,
                to: URL(fileURLWithPath: outputPath)
            )
            NSApplication.shared.terminate(nil)
            return
        }

        if let idx = args.firstIndex(of: "--render-vital-showcase"), idx + 1 < args.count {
            let outputPath = args[idx + 1]
            renderVitalShowcase(repository: coordinator.packRepository, to: URL(fileURLWithPath: outputPath))
            NSApplication.shared.terminate(nil)
            return
        }

        if let idx = args.firstIndex(of: "--render-parachute-showcase"), idx + 1 < args.count {
            let outputPath = args[idx + 1]
            renderParachuteShowcase(repository: coordinator.packRepository, to: URL(fileURLWithPath: outputPath))
            NSApplication.shared.terminate(nil)
            return
        }

        if args.contains("--open-dashboard") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak statusController] in
                statusController?.showDashboardPopover()
            }
        }

        if (coordinator.preferences.textLinePerchingEnabled || coordinator.preferences.textSnatchMischiefEnabled)
            && !coordinator.isAccessibilityTrusted {
            DesktopTextLineScanner.resetStaleTCCAndRequestAccessibilityPrompt()
        }
    }

    private func runSpacesVerificationAndExit(coordinator: PacePupCoordinator) {
        let diagnostics = coordinator.desktopStage.panelDiagnostics()
        let myPID = ProcessInfo.processInfo.processIdentifier
        var cgWindows: [[String: Any]] = []
        if let infoList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
            cgWindows = infoList.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == myPID }
        }

        struct VerificationReport: Codable {
            var axTrusted: Bool
            var activationPolicyAccessory: Bool
            var panelCount: Int
            var cgOnScreenFloatingWindows: Int
            var allJoinAllSpaces: Bool
            var allFullScreenAuxiliary: Bool
            var panels: [DesktopStageController.PanelDiagnostic]
        }

        let floatingCount = cgWindows.filter {
            let layer = ($0[kCGWindowLayer as String] as? Int) ?? 0
            return layer == PupCompanionPanel.companionWindowLevel.rawValue || layer == NSWindow.Level.floating.rawValue
        }.count

        let report = VerificationReport(
            axTrusted: DesktopTextLineScanner.isAccessibilityTrusted,
            activationPolicyAccessory: NSApplication.shared.activationPolicy() == .accessory,
            panelCount: diagnostics.count,
            cgOnScreenFloatingWindows: floatingCount,
            allJoinAllSpaces: !diagnostics.isEmpty && diagnostics.allSatisfy(\.canJoinAllSpaces),
            allFullScreenAuxiliary: !diagnostics.isEmpty && diagnostics.allSatisfy(\.fullScreenAuxiliary),
            panels: diagnostics
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) {
            print(json)
        }
        NSApplication.shared.terminate(nil)
    }

    private final class OpaqueBackingView: NSView {
        var fill: NSColor = .windowBackgroundColor
        override var isOpaque: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            fill.setFill()
            dirtyRect.fill()
        }
    }

    private func renderSwiftUISnapshot<V: View>(
        _ view: V,
        appearanceName: NSAppearance.Name,
        to url: URL
    ) {
        let hosting = NSHostingView(rootView: view)
        let appearance = NSAppearance(named: appearanceName)
        hosting.appearance = appearance
        let fitting = hosting.fittingSize
        let size = NSSize(
            width: max(240, ceil(fitting.width)),
            height: max(180, ceil(fitting.height))
        )
        hosting.frame = NSRect(origin: .zero, size: size)

        let bgColor: NSColor = (appearanceName == .darkAqua)
            ? NSColor(srgbRed: 0.14, green: 0.14, blue: 0.16, alpha: 1.0)
            : NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1.0)

        let container = OpaqueBackingView(frame: NSRect(origin: .zero, size: size))
        container.fill = bgColor
        container.appearance = appearance
        container.addSubview(hosting)

        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: size.width, height: size.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = appearance
        window.backgroundColor = bgColor
        window.contentView = container
        container.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.12))

        if let rep = container.bitmapImageRepForCachingDisplay(in: container.bounds) {
            container.cacheDisplay(in: container.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? png.write(to: url)
            }
        }
        window.orderOut(nil)
    }

    private func renderVitalShowcase(repository: CharacterPackRepository, to url: URL) {
        let packs = repository.allPacks
        let cols = 3 // Walk, Sprint, Feverish (Reddish)
        let rows = max(1, packs.count)
        let cellW = 180
        let cellH = 180
        let width = cols * cellW
        let height = rows * cellH

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return }

        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.97, blue: 0.98, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        for (row, pack) in packs.enumerated() {
            let states: [(CharacterAnimationKind, VitalVisualParameters)] = [
                (
                    .walk,
                    VitalVisualParameters(
                        feverLevel: 0.0,
                        networkPaceLevel: 0.0,
                        facingRight: true,
                        phase: 0.2,
                        accentColor: RGBAColor(hex: pack.manifest.palette.accentHex),
                        feverColor: RGBAColor(hex: pack.manifest.palette.feverTintHex)
                    )
                ),
                (
                    .run,
                    VitalVisualParameters(
                        feverLevel: 0.0,
                        networkPaceLevel: 0.85,
                        facingRight: true,
                        phase: 0.35,
                        accentColor: RGBAColor(hex: pack.manifest.palette.accentHex),
                        feverColor: RGBAColor(hex: pack.manifest.palette.feverTintHex)
                    )
                ),
                (
                    .fever,
                    VitalVisualParameters(
                        feverLevel: 0.90,
                        networkPaceLevel: 0.0,
                        facingRight: true,
                        phase: 0.25,
                        accentColor: RGBAColor(hex: pack.manifest.palette.accentHex),
                        feverColor: RGBAColor(hex: pack.manifest.palette.feverTintHex)
                    )
                )
            ]

            for (col, item) in states.enumerated() {
                let base = pack.frames(for: item.0).first ?? pack.previewImage
                let composited = VitalSpriteEffects.renderDesktopFrame(baseImage: base, parameters: item.1)
                let y = height - (row + 1) * cellH
                let rect = CGRect(x: col * cellW + 10, y: y + 10, width: 160, height: 160)
                ctx.draw(composited, in: rect)
            }
        }

        if let outCG = ctx.makeImage() {
            let rep = NSBitmapImageRep(cgImage: outCG)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? png.write(to: url)
            }
        }
    }

    private func renderParachuteShowcase(repository: CharacterPackRepository, to url: URL) {
        let packs = repository.allPacks
        let cellW = 160
        let cellH = 210
        let width = max(1, packs.count) * cellW
        let height = cellH

        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return }

        ctx.setFillColor(CGColor(srgbRed: 0.94, green: 0.96, blue: 0.99, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high

        let tilts: [CGFloat] = [-7.0, 6.0, -5.0, 8.0]
        for (idx, pack) in packs.enumerated() {
            let dangleFrame = pack.frames(for: .dangle).first ?? pack.previewImage
            let spriteRect = CGRect(x: CGFloat(idx * cellW) + 26, y: 18, width: 108, height: 108)
            ctx.saveGState()
            let pivot = CGPoint(x: spriteRect.midX, y: spriteRect.maxY + 34)
            ctx.translateBy(x: pivot.x, y: pivot.y)
            ctx.rotate(by: tilts[idx % tilts.count] * .pi / 180.0)
            ctx.translateBy(x: -pivot.x, y: -pivot.y)
            ParachuteRenderer.drawParachute(
                in: ctx,
                spriteRect: spriteRect,
                accentHex: pack.manifest.palette.accentHex,
                deployProgress: 1.0
            )
            ctx.draw(dangleFrame, in: spriteRect)
            ctx.restoreGState()
        }

        if let outCG = ctx.makeImage() {
            let rep = NSBitmapImageRep(cgImage: outCG)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try? png.write(to: url)
            }
        }
    }
}

@main
enum PacePupApplicationMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = PacePupAppDelegate()
        app.delegate = delegate
        app.run()
    }
}

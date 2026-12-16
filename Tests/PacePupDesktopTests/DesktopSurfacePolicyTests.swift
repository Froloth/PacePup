import Testing
@testable import PacePupDesktop

struct DesktopSurfacePolicyTests {
    private let finder = SurfaceProcess(bundle: "com.apple.finder", owner: "Finder")
    private let macCU = SurfaceProcess(bundle: "com.kakao.mac-cu", owner: "mac-cu")

    @Test func regularProtectedAppsHideOnlyWhenFrontmostAndAlwaysBlockScanning() {
        let safari = SurfaceProcess(bundle: "com.apple.Safari", owner: "Safari")
        let settings = SurfaceProcess(bundle: "com.apple.systempreferences", owner: "System Settings")
        let passwords = SurfaceProcess(bundle: "com.apple.Passwords", owner: "Passwords")
        let keychain = SurfaceProcess(bundle: "com.apple.keychainaccess", owner: "Keychain Access")

        for (app, other) in [(settings, finder), (passwords, safari), (keychain, safari)] {
            let background = DesktopSurfacePolicy.classifyLocalSurfaces(frontmost: other, onscreen: [other, app])
            #expect(!background.protected && !background.overlay)
            #expect(!DesktopSurfacePolicy.permitsProcess(bundle: app.bundle, owner: app.owner))

            let foreground = DesktopSurfacePolicy.classifyLocalSurfaces(frontmost: app, onscreen: [app, other])
            #expect(foreground.protected && !foreground.overlay)
        }
    }

    @Test func onscreenSecurityPromptsHideWithoutFocus() {
        for id in ["com.apple.SecurityAgent", "dev.oozoofrog.RemoteSudoMac",
                   "com.apple.LocalAuthentication.UIAgent", "com.apple.tcc.prompt", "com.apple.security.agent"] {
            let prompt = SurfaceProcess(bundle: id, owner: nil)
            let result = DesktopSurfacePolicy.classifyLocalSurfaces(frontmost: finder, onscreen: [prompt])
            #expect(result.protected && !result.overlay, "Expected protection for \(id)")
        }
    }

    @Test func frontmostMacCUIsOnlyAnOverlayEvenWithoutWindowInfo() {
        for windows in [[], [macCU]] {
            let result = DesktopSurfacePolicy.classifyLocalSurfaces(frontmost: macCU, onscreen: windows)
            #expect(!result.protected && result.overlay)
        }
    }

    @Test func onscreenFocusOverlayDoesNotHide() {
        let overlay = SurfaceProcess(bundle: "focus-overlay", owner: nil)
        let result = DesktopSurfacePolicy.classifyLocalSurfaces(frontmost: finder, onscreen: [overlay])
        #expect(!result.protected && result.overlay)
    }

    @Test func overlayAndSecurityPromptSetBothFlags() {
        let prompt = SurfaceProcess(bundle: nil, owner: "RemoteSudo")
        let result = DesktopSurfacePolicy.classifyLocalSurfaces(frontmost: macCU, onscreen: [prompt, macCU])
        #expect(result.protected && result.overlay)
    }

    @Test func protectedProcesses() {
        for id in ["com.apple.systempreferences", "com.apple.Passwords", "com.apple.keychainaccess",
                   "com.apple.SecurityAgent", "dev.oozoofrog.RemoteSudoMac", "com.kakao.mac-cu", "focus-overlay",
                   "com.apple.tcc.service", "com.apple.security.foo", "com.apple.LocalAuthentication.agent"] {
            #expect(!DesktopSurfacePolicy.permitsProcess(bundle: id, owner: nil))
        }
        #expect(!DesktopSurfacePolicy.permitsProcess(bundle: nil, owner: nil))
        #expect(!DesktopSurfacePolicy.permitsProcess(bundle: "unknown", owner: "focus-overlay"))
        #expect(DesktopSurfacePolicy.permitsProcess(bundle: "com.apple.TextEdit", owner: "TextEdit"))
    }

    @Test func noSecureReads() {
        var reads = 0
        typealias Node = (role: String?, subrole: String?)
        let app: Node = ("AXApplication", "")
        let field: Node = ("AXTextField", "")
        func scan(_ nodes: [Node]) {
            let permitted = DesktopSurfacePolicy.permitsText(0, roleOf: { index in
                let node = nodes[index]
                return DesktopSurfacePolicy.permitsNode(role: node.role, subrole: node.subrole) ? node.role : nil
            }, parentOf: { $0 + 1 < nodes.count ? $0 + 1 : nil })
            if permitted { reads += 1 }
        }
        scan([("AXSecureTextField",""), app])
        scan([("AXTextField","AXsEcUrETextField"), app])
        scan([field, ("AXSheet",""), app])
        scan([field, ("AXGroup",""), ("AXSheet","AXAuthentication"), app])
        scan([field, (nil,""), app])
        scan([("AXTextArea",nil), app])
        scan([field])
        #expect(reads == 0)
        scan([field, ("AXWindow",""), app])
        #expect(reads == 1)
    }
}

import Testing
@testable import PacePupDesktop

struct DesktopSurfacePolicyTests {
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

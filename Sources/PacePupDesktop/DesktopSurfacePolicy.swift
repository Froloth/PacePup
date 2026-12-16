import Foundation

struct SurfaceProcess: Equatable {
    let bundle: String?
    let owner: String?
}

enum DesktopSurfacePolicy {
    static func isOverlay(bundle: String?, owner: String?) -> Bool {
        [bundle, owner].compactMap { $0?.lowercased() }.contains {
            $0 == "mac-cu" || $0 == "com.kakao.mac-cu" || $0 == "focus-overlay" || $0.hasSuffix(".focus-overlay")
        }
    }

    static func isModalSecuritySurface(bundle: String?, owner: String?) -> Bool {
        let id = bundle?.lowercased() ?? ""
        if ["com.apple.securityagent", "dev.oozoofrog.remotesudomac"].contains(id) { return true }
        if ["com.apple.tcc.", "com.apple.security.", "com.apple.localauthentication."].contains(where: id.hasPrefix) {
            return true
        }
        return ["securityagent", "remotesudo", "remotesudomac"].contains(owner?.lowercased() ?? "")
    }

    static func isRegularProtectedApp(bundle: String?, owner: String?) -> Bool {
        let id = bundle?.lowercased() ?? ""
        return ["com.apple.systempreferences", "com.apple.passwords", "com.apple.keychainaccess"].contains(id)
            || ["system settings", "system preferences", "passwords", "keychain access"].contains(owner?.lowercased() ?? "")
    }

    static func hidesWhenFrontmost(bundle: String?, owner: String?) -> Bool {
        isModalSecuritySurface(bundle: bundle, owner: owner) || isRegularProtectedApp(bundle: bundle, owner: owner)
    }

    static func classifyLocalSurfaces(
        frontmost: SurfaceProcess?, onscreen: [SurfaceProcess]
    ) -> (protected: Bool, overlay: Bool) {
        var protected = false
        var overlay = false
        if let frontmost {
            if isOverlay(bundle: frontmost.bundle, owner: frontmost.owner) {
                overlay = true
            } else if hidesWhenFrontmost(bundle: frontmost.bundle, owner: frontmost.owner) {
                protected = true
            }
        }

        // Security prompts can float above another app without taking focus.
        for entry in onscreen {
            if isOverlay(bundle: entry.bundle, owner: entry.owner) {
                overlay = true
            } else if isModalSecuritySurface(bundle: entry.bundle, owner: entry.owner) {
                protected = true
            }
        }
        return (protected, overlay)
    }

    // Scanning and perching exclude all three categories regardless of focus.
    static func protectedApp(bundle: String?, owner: String?) -> Bool {
        isOverlay(bundle: bundle, owner: owner) || hidesWhenFrontmost(bundle: bundle, owner: owner)
    }

    static func permitsProcess(bundle: String?, owner: String?) -> Bool {
        guard let bundle, !bundle.isEmpty else { return false }
        return !protectedApp(bundle: bundle, owner: owner)
    }

    /// A missing optional AX subrole is represented by "". Nil means the
    /// metadata request failed. A sheet's descendants may change at any time,
    /// so exclude the entire sheet without walking or reading its contents.
    static func permitsNode(role: String?, subrole: String?) -> Bool {
        guard let role, !role.isEmpty, let subrole else { return false }
        return !role.lowercased().contains("secure") && !subrole.lowercased().contains("secure")
            && role != "AXSheet" && subrole != "AXSheet"
    }

    /// Require a complete parent chain to an application. This also rejects
    /// detached cached elements and cycles without inspecting their values.
    static func permitsText<Node>(_ element: Node, roleOf: (Node) -> String?, parentOf: (Node) -> Node?) -> Bool {
        var current = element
        for depth in 0..<32 {
            guard let role = roleOf(current) else { return false }
            if depth == 0 && role != "AXTextArea" && role != "AXTextField" { return false }
            if role == "AXApplication" { return true }
            guard let parent = parentOf(current) else { return false }
            current = parent
        }
        return false
    }
}

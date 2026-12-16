import Foundation

enum DesktopSurfacePolicy {
    static func isOverlay(bundle: String?, owner: String?) -> Bool {
        [bundle, owner].compactMap { $0?.lowercased() }.contains {
            $0 == "mac-cu" || $0 == "com.kakao.mac-cu" || $0 == "focus-overlay" || $0.hasSuffix(".focus-overlay")
        }
    }

    static func protectedApp(bundle: String?, owner: String?) -> Bool {
        if isOverlay(bundle: bundle, owner: owner) { return true }
        let id = bundle?.lowercased() ?? ""
        if ["com.apple.systempreferences", "com.apple.passwords", "com.apple.keychainaccess",
            "com.apple.securityagent", "dev.oozoofrog.remotesudomac"].contains(id) { return true }
        if ["com.apple.tcc.", "com.apple.security.", "com.apple.localauthentication."].contains(where: id.hasPrefix) {
            return true
        }
        return ["system settings", "system preferences", "passwords", "keychain access", "securityagent",
                "remotesudo", "remotesudomac"].contains(owner?.lowercased() ?? "")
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

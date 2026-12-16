import Darwin
import Foundation
import PacePupDesktop
import Security

enum CompanionPeer {
    static func verify(_ fd: Int32) -> Bool {
        var uid: uid_t = 0, gid: gid_t = 0
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout.size(ofValue: token))
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
              getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0,
              length == MemoryLayout<audit_token_t>.size else { return false }

        let attributes = [kSecGuestAttributeAudit: Data(bytes: &token, count: Int(length))] as CFDictionary
        let flags = SecCSFlags(rawValue: 0)
        var code: SecCode?
        var staticCode: SecStaticCode?
        var requirement: SecRequirement?
        var info: CFDictionary?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, flags, &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic" as CFString, flags, &requirement) == errSecSuccess,
              let requirement, SecCodeCheckValidity(code, flags, requirement) == errSecSuccess,
              SecCodeCopyStaticCode(code, flags, &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let signing = info as? [String: Any],
              let signature = signing[kSecCodeInfoFlags as String] as? NSNumber,
              signature.uint32Value & SecCodeSignatureFlags.adhoc.rawValue == 0,
              signing[kSecCodeInfoTeamIdentifier as String] as? String == "HY47J4787Q",
              signing[kSecCodeInfoIdentifier as String] as? String == "com.kakao.mac-cu"
        else { return false }
        return true
    }
}

/// All mutable state is confined to queue. Delivery uses a single FIFO so EOF
/// cannot overtake an earlier frame, even while the main run loop is busy.
final class MacPilotActivityReceiver: @unchecked Sendable {
    typealias Verifier = @Sendable (Int32) -> Bool
    private let queue = DispatchQueue(label: "PacePup.companion", qos: .utility)
    private let socketURL: URL
    private let verify: Verifier
    private let deliver: @MainActor @Sendable (CompanionFrame?) -> Void
    private var source: DispatchSourceRead?
    private var framer = CompanionFramer()
    private var delay = 1

    init(socketURL: URL = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/mac-cu/companion-v1.sock"),
         verify: @escaping Verifier = CompanionPeer.verify,
         deliver: @escaping @MainActor @Sendable (CompanionFrame?) -> Void) {
        self.socketURL = socketURL
        self.verify = verify
        self.deliver = deliver
    }

    deinit { source?.cancel() }

    func start() {
        queue.async { [weak self] in self?.connectIfAvailable() }
    }

    static func trustedPath(_ url: URL) -> Bool {
        func matches(_ path: String, mode: mode_t) -> Bool {
            var s = stat()
            return lstat(path, &s) == 0 && s.st_uid == geteuid() && s.st_mode == mode
        }
        return matches(url.deletingLastPathComponent().path, mode: S_IFDIR | 0o700)
            && matches(url.path, mode: S_IFSOCK | 0o600)
    }

    private func connectIfAvailable() {
        guard source == nil else { return }
        guard Self.trustedPath(socketURL) else { return retry() }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return retry() }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = socketURL.path.utf8CString
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path),
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
            close(fd)
            return retry()
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.map(UInt8.init(bitPattern:))) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard (status == 0 || (errno == EINPROGRESS && Self.connected(fd))), verify(fd) else {
            close(fd)
            return retry()
        }

        let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        reader.setCancelHandler { close(fd) }
        reader.setEventHandler { [weak self] in self?.receive(fd) }
        source = reader
        reader.resume()
    }

    private static func connected(_ fd: Int32) -> Bool {
        var event = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        return poll(&event, 1, 500) == 1 && getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && error == 0
    }

    private func receive(_ fd: Int32) {
        var bytes = [UInt8](repeating: 0, count: 8192)
        let count = read(fd, &bytes, bytes.count)
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard count > 0, let frames = try? framer.append(Data(bytes.prefix(count))) else {
            source?.cancel()
            source = nil
            framer = CompanionFramer()
            DispatchQueue.main.async { [deliver] in deliver(nil) }
            return retry()
        }
        for frame in frames {
            delay = 1
            DispatchQueue.main.async { [deliver] in deliver(frame) }
        }
    }

    private func retry() {
        queue.asyncAfter(deadline: .now() + .seconds(delay)) { [weak self] in self?.connectIfAvailable() }
        delay = min(32, delay * 2)
    }
}

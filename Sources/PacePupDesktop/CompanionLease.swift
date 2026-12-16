import Foundation

public enum MacPilotCompanionMode: String, Codable, Sendable, CaseIterable {
    case off, subtle, lively
}

struct CompanionStagePolicy: Equatable {
    var priority = 0
    var yieldLevel = false
    var avoid: [CGRect] = []
    var hidden: Bool { priority >= 80 }
    var allowsTextScanning: Bool { priority == 0 }
    var clickThrough: Bool { priority >= 60 }

    mutating func transition(to next: Self, generation: inout UInt64) -> Bool {
        guard next != self else { return false }
        if !next.allowsTextScanning && priority != next.priority { generation += 1 }
        self = next
        return true
    }

    func acceptsScan(_ generation: UInt64, current: UInt64) -> Bool {
        generation == current && allowsTextScanning
    }
}

struct CompanionLeaseReducer {
    private(set) var frame: CompanionFrame?
    private var lastSequence: [UUID: UInt64] = [:]
    private(set) var queuedSince: UInt64?
    private(set) var acknowledgement: CompanionFrame.Outcome = .none
    private(set) var verifiedAt: UInt64?
    private var invalidGeometry = false
    private var foregroundChain = false

    mutating func reset() { self = Self() }

    mutating func screenChanged() {
        invalidGeometry = (frame?.ttlMs ?? 0) > 0
    }

    mutating func expire(at now: UInt64) {
        guard let frame, frame.ttlMs > 0, now >= frame.issuedMs, now - frame.issuedMs >= frame.ttlMs else { return }
        // Retain sequence watermarks across expiry on a still-open connection.
        self.frame = nil
        resetPresentation()
        invalidGeometry = false
    }

    mutating func accept(_ next: CompanionFrame, now: UInt64) -> Bool {
        expire(at: now)
        guard next.issuedMs <= now,
              next.ttlMs == 0 || now - next.issuedMs < next.ttlMs,
              lastSequence[next.epoch].map({ next.seq > $0 }) ?? true else { return false }
        lastSequence[next.epoch] = next.seq
        if frame?.epoch != next.epoch { resetPresentation() }
        invalidGeometry = false
        queuedSince = next.queued || next.mode == .queued ? queuedSince ?? now : nil
        if next.mode == .foreground { foregroundChain = true }
        if next.mode != .foreground && next.mode != .approval && next.mode != .protected {
            if foregroundChain { acknowledgement = next.outcome }
            foregroundChain = false
        }
        if let tutor = next.tutor, tutor.stepVerified,
           frame?.tutor?.stepVerified != true || frame?.tutor?.current != tutor.current,
           verifiedAt.map({ now - $0 >= 4000 }) ?? true {
            verifiedAt = now
        }
        frame = next
        return true
    }

    private mutating func resetPresentation() {
        queuedSince = nil
        acknowledgement = .none
        verifiedAt = nil
        foregroundChain = false
    }

    mutating func takeAcknowledgement() -> CompanionFrame.Outcome {
        defer { acknowledgement = .none }
        return acknowledgement
    }

    mutating func policy(localProtected: Bool, overlay: Bool, primaryHeight: CGFloat) -> CompanionStagePolicy {
        if localProtected { return .init(priority: 100, yieldLevel: true) }
        guard let frame else { return .init(yieldLevel: overlay) }
        guard !invalidGeometry, let avoid = frame.appKitRects(primary: primaryHeight) else {
            invalidGeometry = true
            return .init(priority: 100, yieldLevel: true)
        }
        let priority: Int = switch frame.mode {
        case .protected, .approval: 90
        case .foreground: 80
        case .operating: 70
        case .tutor: 60
        case .observing: 50
        case .queued: 40
        case .idle: frame.queued || !avoid.isEmpty ? 40 : 0
        }
        return .init(priority: priority, yieldLevel: overlay || priority >= 60, avoid: avoid)
    }
}

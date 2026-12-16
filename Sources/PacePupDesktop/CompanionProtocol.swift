import Darwin
import Foundation

enum CompanionClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static var now: UInt64 {
        let product = mach_continuous_time().multipliedFullWidth(by: UInt64(timebase.numer))
        return (UInt64(timebase.denom) * 1_000_000).dividingFullWidth(product).quotient
    }
}

enum InvalidFrame: Error { case length, payload }

public struct CompanionFrame: Sendable, Decodable {
    enum Mode: String, Decodable, Sendable, CaseIterable {
        case idle, queued, observing, operating, foreground, tutor, approval, protected
    }
    enum Risk: String, Decodable, Sendable { case none, caution }
    enum Outcome: String, Decodable, Sendable { case none, completed, failed, takeover, killswitch }
    struct Tutor: Decodable, Sendable {
        enum Tone: String, Decodable, Sendable { case active, verified, protected, warning }
        enum Resolution: String, Decodable, Sendable {
            case focused, window_only, offscreen, window_hidden, target_not_found
        }
        let tone: Tone
        let stepVerified, completed: Bool
        let resolution: Resolution
        let current, total: Int
    }

    let v: Int
    let epoch: UUID
    let seq, issuedMs, ttlMs: UInt64
    let mode: Mode
    let risk: Risk
    let queued: Bool
    let outcome: Outcome
    let tutor: Tutor?
    let space: String
    let primaryHeight: Double
    let avoid: [[Double]]

    static func decode(_ data: Data) throws -> Self {
        guard (1...4096).contains(data.count),
              data.first(where: { ![9, 10, 13, 32].contains($0) }) == 123,
              !data.contains(0), String(data: data, encoding: .utf8) != nil,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys).subtracting(["tutor"]) == [
                "v", "epoch", "seq", "issuedMs", "ttlMs", "mode", "risk", "queued",
                "outcome", "space", "primaryHeight", "avoid"
              ] else { throw InvalidFrame.payload }
        let frame = try JSONDecoder().decode(Self.self, from: data)
        if let tutor = object["tutor"] {
            guard frame.mode == .tutor, let fields = tutor as? [String: Any],
                  Set(fields.keys) == ["tone", "stepVerified", "completed", "resolution", "current", "total"]
            else { throw InvalidFrame.payload }
        }
        // Foundation collapses duplicate members. No valid v1 string (keys,
        // UUID, space or enums) contains a colon, so each colon must name a
        // distinct member of the root object or its single Tutor object.
        let members = object.count + ((object["tutor"] as? [String: Any])?.count ?? 0)
        guard data.count(where: { $0 == 0x3A }) == members else { throw InvalidFrame.payload }
        let steady = frame.mode == .idle && !frame.queued && frame.outcome == .none && frame.risk == .none && frame.avoid.isEmpty
        guard frame.v == 1, frame.space == "cg-global-pt-v1",
              frame.ttlMs == (steady ? 0 : 3000),
              frame.primaryHeight.isFinite, frame.avoid.count <= 8,
              frame.avoid.isEmpty ? frame.primaryHeight == 0 : frame.primaryHeight > 0,
              frame.avoid.allSatisfy({ r in
                  r.count == 4 && r.allSatisfy(\.isFinite) && r[2] > 0 && r[3] > 0
                      && (r[0] + r[2]).isFinite && (frame.primaryHeight - (r[1] + r[3])).isFinite
              }) else { throw InvalidFrame.payload }
        return frame
    }

    func appKitRects(primary local: CGFloat) -> [CGRect]? {
        guard !avoid.isEmpty else { return [] }
        guard local > 0, abs(local - primaryHeight) <= 1 else { return nil }
        return avoid.map { CGRect(x: $0[0], y: primaryHeight - ($0[1] + $0[3]), width: $0[2], height: $0[3]) }
    }
}

public struct CompanionFramer {
    private var buffer = Data()
    public init() {}

    public mutating func append(_ bytes: Data) throws -> [CompanionFrame] {
        buffer.append(bytes)
        var result: [CompanionFrame] = []
        while buffer.count >= 4 {
            let size = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard (1...4096).contains(size) else { throw InvalidFrame.length }
            guard buffer.count >= 4 + size else { break }
            result.append(try CompanionFrame.decode(Data(buffer.dropFirst(4).prefix(size))))
            buffer.removeFirst(4 + size)
        }
        return result
    }
}

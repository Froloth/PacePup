import Darwin
import Foundation

/// One `AF_LINK` interface counter reading (raw 32-bit `if_data` counters).
public struct InterfaceCounterSample: Sendable, Equatable {
    public var name: String
    public var receivedBytes: UInt32
    public var sentBytes: UInt32

    public init(name: String, receivedBytes: UInt32, sentBytes: UInt32) {
        self.name = name
        self.receivedBytes = receivedBytes
        self.sentBytes = sentBytes
    }
}

/// Which interfaces count toward PacePup throughput.
///
/// Defaults to physical links only (`en*` for Wi-Fi / Ethernet / Thunderbolt Ethernet and
/// `pdp_ip*` for cellular tethering). Tunnels (`utun*`, `ipsec*`), AWDL / low-latency WLAN
/// (`awdl*`, `llw*`), bridges and loopback are excluded so VPN traffic is not counted twice
/// (once on the tunnel and again on the carrier interface).
public struct NetworkInterfaceFilter: Sendable, Equatable {
    public var includedPrefixes: [String]

    public init(includedPrefixes: [String] = ["en", "pdp_ip"]) {
        self.includedPrefixes = includedPrefixes
    }

    public func includes(name: String, flags: UInt32) -> Bool {
        let isUp = flags & UInt32(IFF_UP) != 0
        let isRunning = flags & UInt32(IFF_RUNNING) != 0
        let isLoopback = flags & UInt32(IFF_LOOPBACK) != 0
        guard isUp, isRunning, !isLoopback else { return false }
        return includedPrefixes.contains { name.hasPrefix($0) }
    }
}

/// Converts successive 32-bit interface counters into 64-bit totals and byte rates.
///
/// `if_data.ifi_ibytes` / `ifi_obytes` are 32-bit and wrap every 4 GiB, which a busy
/// link can hit in well under a minute. Each interface keeps its previous raw value and
/// adds the wrapping difference, so a single wrap between polls is accounted for exactly.
/// Interfaces that appear contribute nothing to the first rate; interfaces that
/// disappear keep their accumulated totals so `total*Bytes` never goes backwards.
public struct NetworkCounterAccumulator: Sendable, Equatable {
    private struct InterfaceState: Sendable, Equatable {
        var lastReceived: UInt32
        var lastSent: UInt32
    }

    private var interfaces: [String: InterfaceState] = [:]
    public private(set) var totalReceivedBytes: UInt64 = 0
    public private(set) var totalSentBytes: UInt64 = 0
    public private(set) var hasBaseline = false

    public init() {}

    /// Ingests one poll. `elapsedSeconds` is the monotonic time since the previous poll.
    public mutating func ingest(_ samples: [InterfaceCounterSample], elapsedSeconds: Double) -> NetworkStats {
        var receivedDelta: UInt64 = 0
        var sentDelta: UInt64 = 0
        var seen: Set<String> = []

        for sample in samples where seen.insert(sample.name).inserted {
            if let state = interfaces[sample.name] {
                receivedDelta += UInt64(sample.receivedBytes &- state.lastReceived)
                sentDelta += UInt64(sample.sentBytes &- state.lastSent)
            } else if !hasBaseline {
                // First poll ever: seed totals with the counters observed so far.
                totalReceivedBytes += UInt64(sample.receivedBytes)
                totalSentBytes += UInt64(sample.sentBytes)
            }
            interfaces[sample.name] = InterfaceState(lastReceived: sample.receivedBytes, lastSent: sample.sentBytes)
        }
        interfaces = interfaces.filter { seen.contains($0.key) }

        totalReceivedBytes &+= receivedDelta
        totalSentBytes &+= sentDelta

        let rateAllowed = hasBaseline && elapsedSeconds.isFinite && elapsedSeconds > 0
        hasBaseline = true
        return NetworkStats(
            uploadBytesPerSec: rateAllowed ? Double(sentDelta) / elapsedSeconds : 0,
            downloadBytesPerSec: rateAllowed ? Double(receivedDelta) / elapsedSeconds : 0,
            totalUploadedBytes: totalSentBytes,
            totalDownloadedBytes: totalReceivedBytes
        )
    }
}

/// Samples interface byte counters via `getifaddrs` and computes rates on `ContinuousClock`.
public struct NetworkCollector: Sendable {
    public var filter: NetworkInterfaceFilter
    private var accumulator = NetworkCounterAccumulator()
    private var lastInstant: ContinuousClock.Instant?

    public init(filter: NetworkInterfaceFilter = .init()) {
        self.filter = filter
    }

    /// Reads raw `AF_LINK` counters for interfaces accepted by `filter`.
    public static func readCounters(filter: NetworkInterfaceFilter) -> [InterfaceCounterSample] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }

        var samples: [InterfaceCounterSample] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK) else { continue }
            guard let rawData = entry.ifa_data else { continue }
            let name = String(cString: entry.ifa_name)
            guard filter.includes(name: name, flags: entry.ifa_flags) else { continue }
            let data = rawData.assumingMemoryBound(to: if_data.self).pointee
            samples.append(InterfaceCounterSample(name: name, receivedBytes: data.ifi_ibytes, sentBytes: data.ifi_obytes))
        }
        return samples
    }

    public mutating func sample() -> NetworkStats {
        let now = ContinuousClock.now
        let elapsed: Double
        if let lastInstant {
            let duration = now - lastInstant
            elapsed = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        } else {
            elapsed = 0
        }
        lastInstant = now
        return accumulator.ingest(Self.readCounters(filter: filter), elapsedSeconds: elapsed)
    }
}

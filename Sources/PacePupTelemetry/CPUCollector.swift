import Darwin
import Foundation

/// Host port cached once per process. `mach_host_self()` adds a user reference to the
/// host send right on every call, so caching it keeps 1 Hz polling free of port-right growth.
let pacePupHostPort: host_t = mach_host_self()

/// Raw cumulative tick counters for one logical CPU (`natural_t`, wraps at 2^32).
public struct CPUCoreTicks: Sendable, Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

/// Pure tick arithmetic, separated from Mach calls so it is unit-testable.
public enum CPULoadCalculator {
    /// Computes usage percentages from two tick snapshots. Counter wraparound is
    /// handled with wrapping subtraction. When there is no previous snapshot, a core
    /// count mismatch, or zero elapsed ticks, cumulative ticks since boot are used.
    public static func stats(
        previous: [CPUCoreTicks]?,
        current: [CPUCoreTicks],
        loadAverage1m: Double
    ) -> CPUStats {
        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0

        func accumulate(_ ticks: [CPUCoreTicks], minus base: [CPUCoreTicks]?) {
            user = 0; system = 0; idle = 0
            for (index, core) in ticks.enumerated() {
                let prior = base?[index]
                user += UInt64(core.user &- (prior?.user ?? 0)) + UInt64(core.nice &- (prior?.nice ?? 0))
                system += UInt64(core.system &- (prior?.system ?? 0))
                idle += UInt64(core.idle &- (prior?.idle ?? 0))
            }
        }

        if let previous, previous.count == current.count {
            accumulate(current, minus: previous)
        }
        if user + system + idle == 0 {
            accumulate(current, minus: nil)
        }

        let total = user + system + idle
        guard total > 0 else {
            var zero = CPUStats.zero
            zero.coreCount = current.count
            zero.loadAverage1m = loadAverage1m
            return zero
        }
        let userPct = Double(user) / Double(total) * 100
        let systemPct = Double(system) / Double(total) * 100
        let idlePct = Double(idle) / Double(total) * 100
        return CPUStats(
            userPercentage: userPct,
            systemPercentage: systemPct,
            idlePercentage: idlePct,
            totalPercentage: min(100, userPct + systemPct),
            coreCount: current.count,
            loadAverage1m: loadAverage1m
        )
    }
}

/// Samples per-core CPU load via `host_processor_info(PROCESSOR_CPU_LOAD_INFO)`.
public struct CPUCollector: Sendable {
    private var previousTicks: [CPUCoreTicks]?

    public init() {}

    /// Reads current tick counters for all logical CPUs. The kernel-allocated
    /// `processor_info_array_t` is always released with `vm_deallocate`.
    public static func readTicks() -> [CPUCoreTicks]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(pacePupHostPort, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            let byteCount = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), byteCount)
        }
        let stride = Int(CPU_STATE_MAX)
        guard Int(infoCount) >= Int(cpuCount) * stride else { return nil }
        return (0..<Int(cpuCount)).map { core in
            let base = core * stride
            return CPUCoreTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            )
        }
    }

    public static func loadAverage1m() -> Double {
        var loads = [Double](repeating: 0, count: 3)
        let count = getloadavg(&loads, 3)
        return count >= 1 ? loads[0] : 0
    }

    /// Returns usage since the previous call (or since boot on the first call).
    public mutating func sample() -> CPUStats {
        let load = Self.loadAverage1m()
        guard let ticks = Self.readTicks() else {
            var stats = CPUStats.zero
            stats.coreCount = ProcessInfo.processInfo.activeProcessorCount
            stats.loadAverage1m = load
            return stats
        }
        let stats = CPULoadCalculator.stats(previous: previousTicks, current: ticks, loadAverage1m: load)
        previousTicks = ticks
        return stats
    }
}

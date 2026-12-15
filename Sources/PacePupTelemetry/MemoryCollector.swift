import Darwin
import Foundation

/// Page-count inputs for the memory model (testable without Mach calls).
public struct MemoryPageCounts: Sendable, Equatable {
    public var internalPages: UInt64
    public var purgeablePages: UInt64
    public var wiredPages: UInt64
    public var compressorPages: UInt64

    public init(internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64, compressorPages: UInt64) {
        self.internalPages = internalPages
        self.purgeablePages = purgeablePages
        self.wiredPages = wiredPages
        self.compressorPages = compressorPages
    }
}

public enum MemoryCalculator {
    /// Activity Monitor style model:
    /// - app = (internal - purgeable) pages
    /// - used = app + wired + compressed
    /// - pressure = `100 - kern.memorystatus_level` when available, otherwise
    ///   (wired + compressed) / total, the share of RAM that cannot simply be reclaimed.
    public static func stats(
        pages: MemoryPageCounts,
        pageSize: UInt64,
        totalBytes: UInt64,
        memoryStatusLevel: Int?
    ) -> MemoryStats {
        let appPages = pages.internalPages > pages.purgeablePages ? pages.internalPages - pages.purgeablePages : 0
        let app = appPages &* pageSize
        let wired = pages.wiredPages &* pageSize
        let compressed = pages.compressorPages &* pageSize
        let usedRaw = app &+ wired &+ compressed
        let used = totalBytes > 0 ? min(usedRaw, totalBytes) : usedRaw
        let pressure: Double
        if let level = memoryStatusLevel, (0...100).contains(level) {
            pressure = Double(100 - level)
        } else {
            pressure = min(100, TelemetryMath.percentage(wired &+ compressed, of: totalBytes))
        }
        return MemoryStats(
            usedBytes: used,
            totalBytes: totalBytes,
            appBytes: app,
            wiredBytes: wired,
            compressedBytes: compressed,
            usedPercentage: TelemetryMath.percentage(used, of: totalBytes),
            pressurePercentage: pressure
        )
    }
}

/// Samples RAM usage via `host_statistics64(HOST_VM_INFO64)` and `hw.memsize`.
public struct MemoryCollector: Sendable {
    public let totalBytes: UInt64
    public let pageSize: UInt64

    public init() {
        self.totalBytes = Self.physicalMemory()
        self.pageSize = Self.kernelPageSize()
    }

    public static func physicalMemory() -> UInt64 {
        var size: UInt64 = 0
        var length = MemoryLayout<UInt64>.size
        if sysctlbyname("hw.memsize", &size, &length, nil, 0) == 0, size > 0 {
            return size
        }
        return ProcessInfo.processInfo.physicalMemory
    }

    /// `vm_kernel_page_size` (16 KiB on Apple silicon), read via the host so we
    /// never touch a mutable C global from Swift 6 code.
    public static func kernelPageSize() -> UInt64 {
        var size: vm_size_t = 0
        if host_page_size(pacePupHostPort, &size) == KERN_SUCCESS, size > 0 {
            return UInt64(size)
        }
        return UInt64(getpagesize())
    }

    public static func memoryStatusLevel() -> Int? {
        var level: Int32 = 0
        var length = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_level", &level, &length, nil, 0) == 0 else { return nil }
        return Int(level)
    }

    public static func readPageCounts() -> MemoryPageCounts? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                host_statistics64(pacePupHostPort, HOST_VM_INFO64, reboundPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return MemoryPageCounts(
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count)
        )
    }

    public func sample() -> MemoryStats {
        guard let pages = Self.readPageCounts() else {
            var stats = MemoryStats.zero
            stats.totalBytes = totalBytes
            return stats
        }
        return MemoryCalculator.stats(
            pages: pages,
            pageSize: pageSize,
            totalBytes: totalBytes,
            memoryStatusLevel: Self.memoryStatusLevel()
        )
    }
}

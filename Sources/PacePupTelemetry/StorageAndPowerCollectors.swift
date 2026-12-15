import Darwin
import Foundation
import IOKit.ps

// MARK: - Storage

/// Samples boot volume capacity. Storage changes slowly, so results are cached for
/// `cacheLifetime` seconds to keep 1 Hz polling cheap.
public struct StorageCollector: Sendable {
    public var path: String
    public var cacheLifetime: Duration
    private var cached: StorageStats?
    private var cachedAt: ContinuousClock.Instant?

    public init(path: String = "/", cacheLifetime: Duration = .seconds(30)) {
        self.path = path
        self.cacheLifetime = cacheLifetime
    }

    /// Prefers the Finder-equivalent "available for important usage" capacity (which counts
    /// purgeable space) and falls back to `statfs` block counts.
    public static func read(path: String) -> StorageStats {
        let url = URL(fileURLWithPath: path)
        if let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
           let total = values.volumeTotalCapacity, total > 0,
           let important = values.volumeAvailableCapacityForImportantUsage, important >= 0 {
            return StorageStats.make(totalBytes: UInt64(total), availableBytes: UInt64(important))
        }
        return readStatfs(path: path)
    }

    public static func readStatfs(path: String) -> StorageStats {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return .zero }
        let blockSize = UInt64(info.f_bsize)
        return StorageStats.make(
            totalBytes: UInt64(info.f_blocks) &* blockSize,
            availableBytes: UInt64(info.f_bavail) &* blockSize
        )
    }

    public mutating func sample() -> StorageStats {
        let now = ContinuousClock.now
        if let cached, let cachedAt, now - cachedAt < cacheLifetime {
            return cached
        }
        let fresh = Self.read(path: path)
        cached = fresh
        cachedAt = now
        return fresh
    }
}

// MARK: - Battery & thermal

public enum PowerSourceCollector {
    /// Parses one IOKit power source description dictionary (testable with plain dictionaries).
    public static func batteryStats(fromDescription description: [String: Any]) -> BatteryStats? {
        let type = description[kIOPSTypeKey] as? String
        guard type == nil || type == kIOPSInternalBatteryType else { return nil }
        if let present = description[kIOPSIsPresentKey] as? Bool, !present { return nil }
        let current = (description[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue ?? 0
        let maximum = (description[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue ?? 0
        let percentage = maximum > 0 ? TelemetryMath.clamp(current / maximum * 100, 0, 100) : 0
        let isCharging = (description[kIOPSIsChargingKey] as? Bool) ?? false
        let state = description[kIOPSPowerSourceStateKey] as? String
        return BatteryStats(
            isInstalled: true,
            percentage: percentage,
            isCharging: isCharging,
            isPluggedIn: state == kIOPSACPowerValue
        )
    }

    /// Reads the internal battery via `IOPSCopyPowerSourcesInfo` / `IOPSCopyPowerSourcesList`.
    public static func readBattery() -> BatteryStats {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
            return .notInstalled
        }
        for source in list {
            guard let unmanaged = IOPSGetPowerSourceDescription(blob, source),
                  let description = unmanaged.takeUnretainedValue() as? [String: Any] else { continue }
            if let stats = batteryStats(fromDescription: description) {
                return stats
            }
        }
        return .notInstalled
    }

    public static func readThermal() -> ThermalLevel {
        ThermalLevel(ProcessInfo.processInfo.thermalState)
    }
}

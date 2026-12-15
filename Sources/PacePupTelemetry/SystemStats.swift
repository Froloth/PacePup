import Foundation

// MARK: - ThermalLevel

/// Coarse thermal pressure, mirroring `ProcessInfo.ThermalState`.
public enum ThermalLevel: String, Codable, Sendable, CaseIterable, Comparable {
    case nominal
    case fair
    case serious
    case critical

    /// Ordinal used for `Comparable` (nominal < fair < serious < critical).
    public var severityRank: Int {
        switch self {
        case .nominal: 0
        case .fair: 1
        case .serious: 2
        case .critical: 3
        }
    }

    public static func < (lhs: ThermalLevel, rhs: ThermalLevel) -> Bool {
        lhs.severityRank < rhs.severityRank
    }

    /// Maps the Foundation thermal state. Unknown future cases are treated as `.critical`
    /// so the pup errs on the side of looking unwell rather than hiding a hot machine.
    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .critical
        }
    }

    /// Short Korean label used in status bubbles.
    public var koreanLabel: String {
        switch self {
        case .nominal: "정상"
        case .fair: "약간 높음"
        case .serious: "높음"
        case .critical: "위험"
        }
    }
}

// MARK: - CPUStats

public struct CPUStats: Codable, Sendable, Equatable {
    public var userPercentage: Double
    public var systemPercentage: Double
    public var idlePercentage: Double
    public var totalPercentage: Double
    public var coreCount: Int
    public var loadAverage1m: Double

    public init(
        userPercentage: Double,
        systemPercentage: Double,
        idlePercentage: Double,
        totalPercentage: Double,
        coreCount: Int,
        loadAverage1m: Double
    ) {
        self.userPercentage = userPercentage
        self.systemPercentage = systemPercentage
        self.idlePercentage = idlePercentage
        self.totalPercentage = totalPercentage
        self.coreCount = coreCount
        self.loadAverage1m = loadAverage1m
    }

    public static let zero = CPUStats(
        userPercentage: 0,
        systemPercentage: 0,
        idlePercentage: 100,
        totalPercentage: 0,
        coreCount: 0,
        loadAverage1m: 0
    )
}

// MARK: - MemoryStats

public struct MemoryStats: Codable, Sendable, Equatable {
    public var usedBytes: UInt64
    public var totalBytes: UInt64
    public var appBytes: UInt64
    public var wiredBytes: UInt64
    public var compressedBytes: UInt64
    public var usedPercentage: Double
    public var pressurePercentage: Double

    public init(
        usedBytes: UInt64,
        totalBytes: UInt64,
        appBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        usedPercentage: Double,
        pressurePercentage: Double
    ) {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.appBytes = appBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.usedPercentage = usedPercentage
        self.pressurePercentage = pressurePercentage
    }

    public static let zero = MemoryStats(
        usedBytes: 0,
        totalBytes: 0,
        appBytes: 0,
        wiredBytes: 0,
        compressedBytes: 0,
        usedPercentage: 0,
        pressurePercentage: 0
    )
}

// MARK: - NetworkStats

public struct NetworkStats: Codable, Sendable, Equatable {
    public var uploadBytesPerSec: Double
    public var downloadBytesPerSec: Double
    public var totalUploadedBytes: UInt64
    public var totalDownloadedBytes: UInt64

    public init(
        uploadBytesPerSec: Double,
        downloadBytesPerSec: Double,
        totalUploadedBytes: UInt64,
        totalDownloadedBytes: UInt64
    ) {
        self.uploadBytesPerSec = uploadBytesPerSec
        self.downloadBytesPerSec = downloadBytesPerSec
        self.totalUploadedBytes = totalUploadedBytes
        self.totalDownloadedBytes = totalDownloadedBytes
    }

    public static let zero = NetworkStats(
        uploadBytesPerSec: 0,
        downloadBytesPerSec: 0,
        totalUploadedBytes: 0,
        totalDownloadedBytes: 0
    )

    /// Combined throughput in both directions.
    public var combinedBytesPerSec: Double {
        TelemetryMath.sanitized(uploadBytesPerSec) + TelemetryMath.sanitized(downloadBytesPerSec)
    }

    /// Formats a transfer rate with binary (1024) units and one decimal place,
    /// e.g. `"512 B/s"`, `"12.3 KB/s"`, `"18.4 MB/s"`, `"1.2 GB/s"`.
    /// Negative, NaN and infinite inputs render as `"0 B/s"`.
    public static func formatRate(_ bytesPerSec: Double) -> String {
        let value = TelemetryMath.sanitized(bytesPerSec)
        return ByteUnitFormatter.format(value, base: 1024, suffix: "/s")
    }
}

// MARK: - StorageStats

public struct StorageStats: Codable, Sendable, Equatable {
    public var usedBytes: UInt64
    public var availableBytes: UInt64
    public var totalBytes: UInt64
    public var usedPercentage: Double

    public init(usedBytes: UInt64, availableBytes: UInt64, totalBytes: UInt64, usedPercentage: Double) {
        self.usedBytes = usedBytes
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
        self.usedPercentage = usedPercentage
    }

    public static let zero = StorageStats(usedBytes: 0, availableBytes: 0, totalBytes: 0, usedPercentage: 0)

    /// Builds consistent stats from a total and an available byte count.
    public static func make(totalBytes: UInt64, availableBytes: UInt64) -> StorageStats {
        let available = min(availableBytes, totalBytes)
        let used = totalBytes - available
        let percentage = totalBytes == 0 ? 0 : Double(used) / Double(totalBytes) * 100
        return StorageStats(usedBytes: used, availableBytes: available, totalBytes: totalBytes, usedPercentage: percentage)
    }

    /// Formats a byte count with decimal (1000) units like Finder and System Settings,
    /// e.g. `"999 B"`, `"1.5 KB"`, `"245.1 GB"`, `"2.0 TB"`.
    public static func formatBytes(_ bytes: UInt64) -> String {
        ByteUnitFormatter.format(Double(bytes), base: 1000, suffix: "")
    }
}

// MARK: - BatteryStats

public struct BatteryStats: Codable, Sendable, Equatable {
    public var isInstalled: Bool
    public var percentage: Double
    public var isCharging: Bool
    public var isPluggedIn: Bool

    public init(isInstalled: Bool, percentage: Double, isCharging: Bool, isPluggedIn: Bool) {
        self.isInstalled = isInstalled
        self.percentage = percentage
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
    }

    /// Desktop Macs without an internal battery report this value.
    public static let notInstalled = BatteryStats(isInstalled: false, percentage: 0, isCharging: false, isPluggedIn: true)
}

// MARK: - SystemSnapshot

public struct SystemSnapshot: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var cpu: CPUStats
    public var memory: MemoryStats
    public var network: NetworkStats
    public var storage: StorageStats
    public var battery: BatteryStats
    public var thermal: ThermalLevel

    public init(
        timestamp: Date = Date(),
        cpu: CPUStats,
        memory: MemoryStats,
        network: NetworkStats,
        storage: StorageStats,
        battery: BatteryStats,
        thermal: ThermalLevel
    ) {
        self.timestamp = timestamp
        self.cpu = cpu
        self.memory = memory
        self.network = network
        self.storage = storage
        self.battery = battery
        self.thermal = thermal
    }

    /// A deterministic all-quiet snapshot (fixed reference timestamp so it is `Equatable`-stable).
    public static var zero: SystemSnapshot {
        SystemSnapshot(
            timestamp: Date(timeIntervalSinceReferenceDate: 0),
            cpu: .zero,
            memory: .zero,
            network: .zero,
            storage: .zero,
            battery: .notInstalled,
            thermal: .nominal
        )
    }
}

// MARK: - Shared helpers

/// Small numeric helpers shared by collectors and the evaluator.
public enum TelemetryMath {
    /// Replaces NaN / infinity / negatives with zero.
    @inlinable
    public static func sanitized(_ value: Double) -> Double {
        value.isFinite && value > 0 ? value : 0
    }

    @inlinable
    public static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        guard value.isFinite else { return lower }
        return min(max(value, lower), upper)
    }

    /// Linear 0...1 ramp between `lower` and `upper`. When the range is empty it
    /// degrades to a step at `lower`.
    @inlinable
    public static func ramp(_ value: Double, from lower: Double, to upper: Double) -> Double {
        guard value.isFinite else { return 0 }
        guard upper > lower else { return value >= lower ? 1 : 0 }
        return clamp((value - lower) / (upper - lower), 0, 1)
    }

    /// Percentage `part / whole * 100`, or zero when `whole` is zero.
    @inlinable
    public static func percentage(_ part: UInt64, of whole: UInt64) -> Double {
        whole == 0 ? 0 : Double(part) / Double(whole) * 100
    }
}

enum ByteUnitFormatter {
    private static let units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]

    static func format(_ rawValue: Double, base: Double, suffix: String) -> String {
        var value = rawValue.isFinite && rawValue > 0 ? rawValue : 0
        var index = 0
        while value >= base, index < units.count - 1 {
            value /= base
            index += 1
        }
        if index == 0 {
            return "\(Int(value.rounded(.down))) \(units[0])\(suffix)"
        }
        // Avoid "1024.0 KB/s" style artefacts when rounding pushes into the next unit.
        if (value * 10).rounded() / 10 >= base, index < units.count - 1 {
            value /= base
            index += 1
        }
        return String(format: "%.1f", value) + " " + units[index] + suffix
    }
}

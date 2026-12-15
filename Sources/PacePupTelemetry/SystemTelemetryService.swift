import Foundation

// MARK: - Simulation & frame

public struct TelemetrySimulationOverride: Codable, Sendable, Equatable {
    public var cpuPercentage: Double
    public var memoryPercentage: Double
    public var downloadBytesPerSec: Double
    public var uploadBytesPerSec: Double
    public var thermal: ThermalLevel

    public init(
        cpuPercentage: Double,
        memoryPercentage: Double,
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double,
        thermal: ThermalLevel = .nominal
    ) {
        self.cpuPercentage = cpuPercentage
        self.memoryPercentage = memoryPercentage
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
        self.thermal = thermal
    }

    /// Overlays the simulated values on a live snapshot. Storage, battery, core count,
    /// load average and cumulative network totals are kept from the live reading so
    /// a simulated frame still looks like this Mac.
    public func applied(to live: SystemSnapshot) -> SystemSnapshot {
        var snapshot = live
        let cpu = TelemetryMath.clamp(TelemetryMath.sanitized(cpuPercentage), 0, 100)
        snapshot.cpu.totalPercentage = cpu
        snapshot.cpu.userPercentage = cpu * 0.7
        snapshot.cpu.systemPercentage = cpu * 0.3
        snapshot.cpu.idlePercentage = 100 - cpu

        let memory = TelemetryMath.clamp(TelemetryMath.sanitized(memoryPercentage), 0, 100)
        let total = live.memory.totalBytes > 0 ? live.memory.totalBytes : 16 * 1024 * 1024 * 1024
        let used = UInt64(Double(total) * memory / 100)
        snapshot.memory = MemoryStats(
            usedBytes: used,
            totalBytes: total,
            appBytes: UInt64(Double(used) * 0.7),
            wiredBytes: UInt64(Double(used) * 0.2),
            compressedBytes: used - UInt64(Double(used) * 0.7) - UInt64(Double(used) * 0.2),
            usedPercentage: memory,
            pressurePercentage: TelemetryMath.clamp((memory - 50) * 2, 0, 100)
        )

        snapshot.network.downloadBytesPerSec = TelemetryMath.sanitized(downloadBytesPerSec)
        snapshot.network.uploadBytesPerSec = TelemetryMath.sanitized(uploadBytesPerSec)
        snapshot.thermal = thermal
        return snapshot
    }
}

public struct TelemetryFrame: Codable, Sendable, Equatable {
    public var snapshot: SystemSnapshot
    public var vital: PupVitalState
    public var cpuHistory: MetricRingBuffer
    public var memoryHistory: MetricRingBuffer
    public var networkDownHistory: MetricRingBuffer
    public var networkUpHistory: MetricRingBuffer
    public var isSimulated: Bool

    public init(
        snapshot: SystemSnapshot,
        vital: PupVitalState,
        cpuHistory: MetricRingBuffer,
        memoryHistory: MetricRingBuffer,
        networkDownHistory: MetricRingBuffer,
        networkUpHistory: MetricRingBuffer,
        isSimulated: Bool
    ) {
        self.snapshot = snapshot
        self.vital = vital
        self.cpuHistory = cpuHistory
        self.memoryHistory = memoryHistory
        self.networkDownHistory = networkDownHistory
        self.networkUpHistory = networkUpHistory
        self.isSimulated = isSimulated
    }

    /// Initial frame used before any sample has been taken.
    public static var initial: TelemetryFrame {
        TelemetryFrame(
            snapshot: .zero,
            vital: .calmDefault,
            cpuHistory: MetricRingBuffer(),
            memoryHistory: MetricRingBuffer(),
            networkDownHistory: MetricRingBuffer(),
            networkUpHistory: MetricRingBuffer(),
            isSimulated: false
        )
    }
}

// MARK: - Sampler

/// Composes all live collectors into one `SystemSnapshot` reading.
public struct SystemSampler: Sendable {
    public var cpu = CPUCollector()
    public var memory = MemoryCollector()
    public var network = NetworkCollector()
    public var storage = StorageCollector()

    public init() {}

    public mutating func sample(at date: Date = Date()) -> SystemSnapshot {
        SystemSnapshot(
            timestamp: date,
            cpu: cpu.sample(),
            memory: memory.sample(),
            network: network.sample(),
            storage: storage.sample(),
            battery: PowerSourceCollector.readBattery(),
            thermal: PowerSourceCollector.readThermal()
        )
    }
}

// MARK: - Service

/// Main-actor telemetry pump: samples on a coalescing timer, evaluates the pup and
/// publishes `TelemetryFrame`s through `onUpdate`.
@MainActor
public final class SystemTelemetryService {
    public static let minimumInterval: TimeInterval = 0.25
    public static let maximumInterval: TimeInterval = 60

    public private(set) var latestFrame: TelemetryFrame
    public var configuration: PupVitalityConfiguration
    public var simulationOverride: TelemetrySimulationOverride?
    public var onUpdate: ((TelemetryFrame) -> Void)?

    public private(set) var intervalSeconds: TimeInterval = 1.0
    public var isRunning: Bool { loopTask != nil }

    private var sampler = SystemSampler()
    private let evaluator = PupVitalityEvaluator()
    private var loopTask: Task<Void, Never>?
    private var cpuHistory = MetricRingBuffer()
    private var memoryHistory = MetricRingBuffer()
    private var networkDownHistory = MetricRingBuffer()
    private var networkUpHistory = MetricRingBuffer()

    public init(configuration: PupVitalityConfiguration = .init()) {
        self.configuration = configuration
        self.latestFrame = .initial
        // Prime CPU tick and network counter baselines so the first `sampleNow()` is a delta.
        _ = sampler.sample()
    }

    public func start(intervalSeconds: TimeInterval = 1.0) {
        self.intervalSeconds = Self.clampedInterval(intervalSeconds)
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.tick() else { return }
                // 10% tolerance lets the kernel coalesce wake-ups (RunCat-style low CPU).
                try? await Task.sleep(for: .seconds(interval), tolerance: .seconds(interval * 0.1))
            }
        }
    }

    public func stop() {
        loopTask?.cancel()
        loopTask = nil
    }

    public func updateInterval(_ intervalSeconds: TimeInterval) {
        let clamped = Self.clampedInterval(intervalSeconds)
        guard clamped != self.intervalSeconds || !isRunning else { return }
        self.intervalSeconds = clamped
        if isRunning {
            start(intervalSeconds: clamped)
        }
    }

    @discardableResult
    public func sampleNow() -> TelemetryFrame {
        let live = sampler.sample()
        let snapshot = simulationOverride?.applied(to: live) ?? live
        let vital = evaluator.evaluate(snapshot: snapshot, configuration: configuration)

        cpuHistory.append(snapshot.cpu.totalPercentage)
        memoryHistory.append(snapshot.memory.usedPercentage)
        networkDownHistory.append(snapshot.network.downloadBytesPerSec)
        networkUpHistory.append(snapshot.network.uploadBytesPerSec)

        let frame = TelemetryFrame(
            snapshot: snapshot,
            vital: vital,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory,
            networkDownHistory: networkDownHistory,
            networkUpHistory: networkUpHistory,
            isSimulated: simulationOverride != nil
        )
        latestFrame = frame
        onUpdate?(frame)
        return frame
    }

    /// One timer tick; returns the interval to sleep before the next one.
    private func tick() -> TimeInterval {
        sampleNow()
        return intervalSeconds
    }

    static func clampedInterval(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite else { return 1.0 }
        return min(max(seconds, minimumInterval), maximumInterval)
    }
}

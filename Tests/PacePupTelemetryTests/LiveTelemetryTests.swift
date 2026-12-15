import Darwin
import Foundation
import Testing
@testable import PacePupTelemetry

/// Live smoke tests against the Mac running the suite. They assert invariants
/// rather than specific values so they stay deterministic on any machine.
@Suite("Live collectors", .serialized)
struct LiveCollectorTests {
    @Test func cpuTicksMatchLogicalCoreCount() throws {
        let ticks = try #require(CPUCollector.readTicks())
        #expect(ticks.count == ProcessInfo.processInfo.processorCount)
        var collector = CPUCollector()
        _ = collector.sample()
        // Burn a little CPU so the delta window is never empty.
        var accumulator = 0.0
        for index in 0..<200_000 { accumulator += sin(Double(index)) }
        #expect(accumulator.isFinite)
        let stats = collector.sample()
        #expect((0...100).contains(stats.totalPercentage))
        #expect(abs(stats.userPercentage + stats.systemPercentage + stats.idlePercentage - 100) < 0.001)
        #expect(stats.coreCount == ProcessInfo.processInfo.processorCount)
        #expect(stats.loadAverage1m >= 0)
    }

    @Test func cpuPollingDoesNotLeakMachMemory() {
        _ = CPUCollector.readTicks()
        let before = Self.virtualSize()
        for _ in 0..<3_000 {
            _ = CPUCollector.readTicks()
        }
        let after = Self.virtualSize()
        // Each leaked processor_info array would pin at least one 16 KiB VM page
        // (~47 MiB for 3000 polls). Allow generous slack for allocator noise.
        let growth = after > before ? after - before : 0
        #expect(growth < 16 * 1024 * 1024, "virtual size grew by \(growth) bytes")
    }

    @Test func memoryLooksLikeThisMac() {
        let collector = MemoryCollector()
        #expect(collector.totalBytes == ProcessInfo.processInfo.physicalMemory)
        #expect(collector.pageSize == 4_096 || collector.pageSize == 16_384)
        let stats = collector.sample()
        #expect(stats.totalBytes > 0)
        #expect(stats.usedBytes > 0)
        #expect(stats.usedBytes <= stats.totalBytes)
        #expect(stats.usedBytes == min(stats.totalBytes, stats.appBytes + stats.wiredBytes + stats.compressedBytes))
        #expect((0...100).contains(stats.usedPercentage))
        #expect((0...100).contains(stats.pressurePercentage))
    }

    @Test func networkCountersAreMonotonic() {
        var collector = NetworkCollector()
        let first = collector.sample()
        #expect(first.downloadBytesPerSec == 0)
        let second = collector.sample()
        #expect(second.downloadBytesPerSec >= 0)
        #expect(second.uploadBytesPerSec >= 0)
        #expect(second.totalDownloadedBytes >= first.totalDownloadedBytes)
        #expect(second.totalUploadedBytes >= first.totalUploadedBytes)
        for sample in NetworkCollector.readCounters(filter: .init()) {
            #expect(sample.name.hasPrefix("en") || sample.name.hasPrefix("pdp_ip"))
        }
    }

    @Test func storageOfBootVolume() {
        var collector = StorageCollector()
        let stats = collector.sample()
        #expect(stats.totalBytes > 0)
        #expect(stats.usedBytes + stats.availableBytes == stats.totalBytes)
        #expect((0...100).contains(stats.usedPercentage))
        // Cached within the lifetime.
        #expect(collector.sample() == stats)
        let statfsStats = StorageCollector.readStatfs(path: "/")
        #expect(statfsStats.totalBytes > 0)
    }

    @Test func batteryAndThermalAreSane() {
        let battery = PowerSourceCollector.readBattery()
        #expect((0...100).contains(battery.percentage))
        if !battery.isInstalled {
            #expect(battery == .notInstalled)
        }
        #expect(ThermalLevel.allCases.contains(PowerSourceCollector.readThermal()))
    }

    static func virtualSize() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.virtual_size : 0
    }
}

@MainActor
@Suite("SystemTelemetryService", .serialized)
struct SystemTelemetryServiceTests {
    @Test func initialFrameIsCalm() {
        let service = SystemTelemetryService()
        #expect(service.latestFrame.vital == .calmDefault)
        #expect(service.latestFrame.isSimulated == false)
        #expect(service.isRunning == false)
    }

    @Test func liveSampleNowSmoke() throws {
        let service = SystemTelemetryService()
        var received: [TelemetryFrame] = []
        service.onUpdate = { received.append($0) }
        let frame = service.sampleNow()
        #expect(frame == service.latestFrame)
        #expect(received.count == 1)
        #expect(frame.isSimulated == false)
        #expect(frame.snapshot.cpu.coreCount == ProcessInfo.processInfo.processorCount)
        #expect(frame.snapshot.memory.totalBytes == ProcessInfo.processInfo.physicalMemory)
        #expect(frame.snapshot.storage.totalBytes > 0)
        #expect(PupMood.allCases.contains(frame.vital.mood))
        #expect((0...1).contains(frame.vital.feverLevel))
        #expect(PupVitalityEvaluator.runnerSpeedRange.contains(frame.vital.menuBarRunnerSpeed))
        #expect(PupVitalityEvaluator.desktopSpeedRange.contains(frame.vital.desktopSpeedPointsPerSec))
        #expect(frame.cpuHistory.latest == frame.snapshot.cpu.totalPercentage)
        #expect(frame.memoryHistory.latest == frame.snapshot.memory.usedPercentage)
        #expect(frame.cpuHistory.values.count == 60)
        // Report what this Mac looks like right now (visible with `swift test --verbose`).
        let data = try JSONEncoder().encode(frame.snapshot)
        print("PacePup live snapshot: \(String(decoding: data, as: UTF8.self))")
        print("PacePup live vital: \(frame.vital.mood.rawValue) | \(frame.vital.statusBubbleKo) | \(frame.vital.statusBubbleEn)")
    }

    @Test func simulationOverrideDrivesFever() {
        let service = SystemTelemetryService()
        service.simulationOverride = TelemetrySimulationOverride(
            cpuPercentage: 88, memoryPercentage: 50, downloadBytesPerSec: 0, uploadBytesPerSec: 0
        )
        let frame = service.sampleNow()
        #expect(frame.isSimulated)
        #expect(frame.snapshot.cpu.totalPercentage == 88)
        #expect(frame.snapshot.memory.usedPercentage == 50)
        #expect(frame.vital.mood == .feverish)
        #expect(frame.vital.statusBubbleKo == "앗 뜨거워... CPU 88% 열이 나요!")
        #expect(frame.cpuHistory.latest == 88)
        // Live parts are preserved.
        #expect(frame.snapshot.memory.totalBytes == ProcessInfo.processInfo.physicalMemory)
        #expect(frame.snapshot.storage.totalBytes > 0)
    }

    @Test func simulationOverrideDrivesSprintAndThermal() {
        let service = SystemTelemetryService()
        service.simulationOverride = TelemetrySimulationOverride(
            cpuPercentage: 10, memoryPercentage: 40, downloadBytesPerSec: 18.4 * 1024 * 1024, uploadBytesPerSec: 0
        )
        var frame = service.sampleNow()
        #expect(frame.vital.mood == .networkSprint)
        #expect(frame.vital.statusBubbleKo == "데이터 질주 중! ↓ 18.4 MB/s")
        #expect(frame.networkDownHistory.latest == 18.4 * 1024 * 1024)

        service.simulationOverride?.thermal = .critical
        frame = service.sampleNow()
        #expect(frame.vital.mood == .feverish)
        #expect(frame.vital.feverLevel == 1)

        service.simulationOverride = nil
        frame = service.sampleNow()
        #expect(frame.isSimulated == false)
    }

    @Test func configurationIsApplied() {
        let service = SystemTelemetryService(configuration: .init(invertRunnerSpeedUnderLoad: true))
        service.simulationOverride = .init(cpuPercentage: 0, memoryPercentage: 10, downloadBytesPerSec: 0, uploadBytesPerSec: 0)
        #expect(service.sampleNow().vital.menuBarRunnerSpeed == 10)
        service.configuration.invertRunnerSpeedUnderLoad = false
        #expect(service.sampleNow().vital.menuBarRunnerSpeed == 0.6)
    }

    @Test func overrideSanitisesInputs() {
        let snapshot = TelemetrySimulationOverride(
            cpuPercentage: 250, memoryPercentage: -3, downloadBytesPerSec: .nan, uploadBytesPerSec: -1
        ).applied(to: .zero)
        #expect(snapshot.cpu.totalPercentage == 100)
        #expect(snapshot.cpu.idlePercentage == 0)
        #expect(snapshot.memory.usedPercentage == 0)
        #expect(snapshot.memory.totalBytes > 0)
        #expect(snapshot.network.downloadBytesPerSec == 0)
        #expect(snapshot.network.uploadBytesPerSec == 0)
    }

    @Test func timerLoopPublishesAndStops() async throws {
        let service = SystemTelemetryService()
        var updates = 0
        service.onUpdate = { _ in updates += 1 }
        service.start(intervalSeconds: 0.05) // clamped to the 0.25 s minimum
        #expect(service.isRunning)
        #expect(service.intervalSeconds == SystemTelemetryService.minimumInterval)
        try await Task.sleep(for: .milliseconds(650))
        #expect(updates >= 2)

        service.updateInterval(30)
        #expect(service.intervalSeconds == 30)
        #expect(service.isRunning)

        service.stop()
        #expect(service.isRunning == false)
        let settled = updates
        try await Task.sleep(for: .milliseconds(400))
        #expect(updates == settled)
    }

    @Test func updateIntervalWhileStoppedDoesNotStart() {
        let service = SystemTelemetryService()
        service.updateInterval(5)
        #expect(service.intervalSeconds == 5)
        #expect(service.isRunning == false)
        service.updateInterval(.infinity)
        #expect(service.intervalSeconds == 1)
        service.updateInterval(500)
        #expect(service.intervalSeconds == SystemTelemetryService.maximumInterval)
    }
}

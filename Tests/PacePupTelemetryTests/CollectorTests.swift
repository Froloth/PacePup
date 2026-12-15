import Darwin
import Foundation
import IOKit.ps
import Testing
@testable import PacePupTelemetry

@Suite("CPU math")
struct CPULoadCalculatorTests {
    @Test func deltaTicks() {
        let previous = [CPUCoreTicks(user: 100, system: 50, idle: 850, nice: 0)]
        let current = [CPUCoreTicks(user: 160, system: 70, idle: 900, nice: 20)]
        // delta: user 60 + nice 20 = 80, system 20, idle 50 -> total 150
        let stats = CPULoadCalculator.stats(previous: previous, current: current, loadAverage1m: 1.5)
        #expect(abs(stats.userPercentage - 80.0 / 150 * 100) < 1e-9)
        #expect(abs(stats.systemPercentage - 20.0 / 150 * 100) < 1e-9)
        #expect(abs(stats.idlePercentage - 50.0 / 150 * 100) < 1e-9)
        #expect(abs(stats.totalPercentage - 100.0 / 150 * 100) < 1e-9)
        #expect(stats.coreCount == 1)
        #expect(stats.loadAverage1m == 1.5)
    }

    @Test func multiCoreAggregates() {
        let previous = [CPUCoreTicks(user: 0, system: 0, idle: 0, nice: 0), CPUCoreTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let current = [CPUCoreTicks(user: 100, system: 0, idle: 0, nice: 0), CPUCoreTicks(user: 0, system: 0, idle: 100, nice: 0)]
        let stats = CPULoadCalculator.stats(previous: previous, current: current, loadAverage1m: 0)
        #expect(stats.totalPercentage == 50)
        #expect(stats.coreCount == 2)
    }

    @Test func tickCounterWraparound() {
        let previous = [CPUCoreTicks(user: UInt32.max - 9, system: 0, idle: UInt32.max - 29, nice: 0)]
        let current = [CPUCoreTicks(user: 10, system: 0, idle: 10, nice: 0)]
        // user delta 20, idle delta 40
        let stats = CPULoadCalculator.stats(previous: previous, current: current, loadAverage1m: 0)
        #expect(abs(stats.totalPercentage - 20.0 / 60 * 100) < 1e-9)
    }

    @Test func zeroDeltaFallsBackToCumulative() {
        let ticks = [CPUCoreTicks(user: 30, system: 10, idle: 60, nice: 0)]
        let stats = CPULoadCalculator.stats(previous: ticks, current: ticks, loadAverage1m: 0)
        #expect(stats.totalPercentage == 40)
    }

    @Test func coreCountChangeFallsBackToCumulative() {
        let previous = [CPUCoreTicks(user: 1, system: 1, idle: 1, nice: 0)]
        let current = [CPUCoreTicks(user: 25, system: 0, idle: 75, nice: 0), CPUCoreTicks(user: 25, system: 0, idle: 75, nice: 0)]
        #expect(CPULoadCalculator.stats(previous: previous, current: current, loadAverage1m: 0).totalPercentage == 25)
    }

    @Test func emptyTicksAreZero() {
        let stats = CPULoadCalculator.stats(previous: nil, current: [], loadAverage1m: 0.3)
        #expect(stats.totalPercentage == 0)
        #expect(stats.idlePercentage == 100)
        #expect(stats.loadAverage1m == 0.3)
    }
}

@Suite("Memory math")
struct MemoryCalculatorTests {
    @Test func activityMonitorModel() {
        let pages = MemoryPageCounts(internalPages: 1_000, purgeablePages: 200, wiredPages: 300, compressorPages: 100)
        let stats = MemoryCalculator.stats(pages: pages, pageSize: 16_384, totalBytes: 4_000 * 16_384, memoryStatusLevel: 70)
        #expect(stats.appBytes == 800 * 16_384)
        #expect(stats.wiredBytes == 300 * 16_384)
        #expect(stats.compressedBytes == 100 * 16_384)
        #expect(stats.usedBytes == 1_200 * 16_384)
        #expect(stats.usedPercentage == 30)
        #expect(stats.pressurePercentage == 30)
    }

    @Test func pressureFallbackAndClamping() {
        let pages = MemoryPageCounts(internalPages: 10, purgeablePages: 50, wiredPages: 30, compressorPages: 10)
        let stats = MemoryCalculator.stats(pages: pages, pageSize: 1, totalBytes: 100, memoryStatusLevel: nil)
        #expect(stats.appBytes == 0)
        #expect(stats.pressurePercentage == 40)
        let invalidLevel = MemoryCalculator.stats(pages: pages, pageSize: 1, totalBytes: 100, memoryStatusLevel: 140)
        #expect(invalidLevel.pressurePercentage == 40)
        let overflow = MemoryCalculator.stats(
            pages: MemoryPageCounts(internalPages: 500, purgeablePages: 0, wiredPages: 0, compressorPages: 0),
            pageSize: 1, totalBytes: 100, memoryStatusLevel: nil
        )
        #expect(overflow.usedBytes == 100)
        #expect(overflow.usedPercentage == 100)
    }
}

@Suite("Network math")
struct NetworkCounterAccumulatorTests {
    @Test func firstPollSeedsTotalsWithoutRate() {
        var accumulator = NetworkCounterAccumulator()
        let stats = accumulator.ingest([.init(name: "en0", receivedBytes: 5_000, sentBytes: 1_000)], elapsedSeconds: 0)
        #expect(stats.downloadBytesPerSec == 0)
        #expect(stats.uploadBytesPerSec == 0)
        #expect(stats.totalDownloadedBytes == 5_000)
        #expect(stats.totalUploadedBytes == 1_000)
    }

    @Test func ratesFromDeltas() {
        var accumulator = NetworkCounterAccumulator()
        _ = accumulator.ingest([.init(name: "en0", receivedBytes: 0, sentBytes: 0)], elapsedSeconds: 0)
        let stats = accumulator.ingest([.init(name: "en0", receivedBytes: 4_000, sentBytes: 1_000)], elapsedSeconds: 2)
        #expect(stats.downloadBytesPerSec == 2_000)
        #expect(stats.uploadBytesPerSec == 500)
        #expect(stats.totalDownloadedBytes == 4_000)
    }

    @Test func thirtyTwoBitWraparound() {
        var accumulator = NetworkCounterAccumulator()
        _ = accumulator.ingest([.init(name: "en0", receivedBytes: UInt32.max - 999, sentBytes: UInt32.max)], elapsedSeconds: 0)
        let stats = accumulator.ingest([.init(name: "en0", receivedBytes: 1_000, sentBytes: 99)], elapsedSeconds: 1)
        #expect(stats.downloadBytesPerSec == 2_000)
        #expect(stats.uploadBytesPerSec == 100)
        // Totals keep growing past 4 GiB instead of wrapping.
        #expect(stats.totalDownloadedBytes == UInt64(UInt32.max - 999) + 2_000)
        #expect(stats.totalDownloadedBytes > UInt64(UInt32.max))
    }

    @Test func multipleInterfacesAndChurn() {
        var accumulator = NetworkCounterAccumulator()
        _ = accumulator.ingest([.init(name: "en0", receivedBytes: 100, sentBytes: 100)], elapsedSeconds: 0)
        // en1 appears: contributes no delta on its first appearance.
        var stats = accumulator.ingest([
            .init(name: "en0", receivedBytes: 200, sentBytes: 100),
            .init(name: "en1", receivedBytes: 9_999, sentBytes: 9_999),
        ], elapsedSeconds: 1)
        #expect(stats.downloadBytesPerSec == 100)
        // en0 disappears; totals never go backwards.
        let before = stats.totalDownloadedBytes
        stats = accumulator.ingest([.init(name: "en1", receivedBytes: 10_999, sentBytes: 9_999)], elapsedSeconds: 1)
        #expect(stats.downloadBytesPerSec == 1_000)
        #expect(stats.totalDownloadedBytes == before + 1_000)
    }

    @Test func duplicateInterfaceNamesCountOnce() {
        var accumulator = NetworkCounterAccumulator()
        _ = accumulator.ingest([.init(name: "en0", receivedBytes: 0, sentBytes: 0)], elapsedSeconds: 0)
        let stats = accumulator.ingest([
            .init(name: "en0", receivedBytes: 500, sentBytes: 0),
            .init(name: "en0", receivedBytes: 500, sentBytes: 0),
        ], elapsedSeconds: 1)
        #expect(stats.downloadBytesPerSec == 500)
    }

    @Test func nonPositiveElapsedGivesZeroRate() {
        var accumulator = NetworkCounterAccumulator()
        _ = accumulator.ingest([.init(name: "en0", receivedBytes: 0, sentBytes: 0)], elapsedSeconds: 0)
        let stats = accumulator.ingest([.init(name: "en0", receivedBytes: 500, sentBytes: 0)], elapsedSeconds: 0)
        #expect(stats.downloadBytesPerSec == 0)
        #expect(stats.totalDownloadedBytes == 500)
    }

    @Test func interfaceFilter() {
        let filter = NetworkInterfaceFilter()
        let upRunning = UInt32(IFF_UP | IFF_RUNNING)
        #expect(filter.includes(name: "en0", flags: upRunning))
        #expect(filter.includes(name: "pdp_ip0", flags: upRunning))
        #expect(!filter.includes(name: "lo0", flags: upRunning | UInt32(IFF_LOOPBACK)))
        #expect(!filter.includes(name: "en0", flags: upRunning | UInt32(IFF_LOOPBACK)))
        #expect(!filter.includes(name: "utun3", flags: upRunning))
        #expect(!filter.includes(name: "awdl0", flags: upRunning))
        #expect(!filter.includes(name: "llw0", flags: upRunning))
        #expect(!filter.includes(name: "en0", flags: UInt32(IFF_UP)))
        #expect(!filter.includes(name: "en0", flags: 0))
        #expect(NetworkInterfaceFilter(includedPrefixes: ["utun"]).includes(name: "utun3", flags: upRunning))
    }
}

@Suite("Power source parsing")
struct PowerSourceParsingTests {
    @Test func internalBatteryOnAC() {
        let description: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType,
            kIOPSIsPresentKey: true,
            kIOPSCurrentCapacityKey: 42,
            kIOPSMaxCapacityKey: 100,
            kIOPSIsChargingKey: true,
            kIOPSPowerSourceStateKey: kIOPSACPowerValue,
        ]
        let stats = PowerSourceCollector.batteryStats(fromDescription: description)
        #expect(stats == BatteryStats(isInstalled: true, percentage: 42, isCharging: true, isPluggedIn: true))
    }

    @Test func batteryPowerWithNonPercentCapacity() {
        let description: [String: Any] = [
            kIOPSTypeKey: kIOPSInternalBatteryType,
            kIOPSCurrentCapacityKey: 3_000,
            kIOPSMaxCapacityKey: 4_000,
            kIOPSIsChargingKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
        ]
        let stats = PowerSourceCollector.batteryStats(fromDescription: description)
        #expect(stats?.percentage == 75)
        #expect(stats?.isPluggedIn == false)
        #expect(stats?.isCharging == false)
    }

    @Test func ignoresUPSAndAbsentBatteries() {
        #expect(PowerSourceCollector.batteryStats(fromDescription: [kIOPSTypeKey: kIOPSUPSType]) == nil)
        #expect(PowerSourceCollector.batteryStats(fromDescription: [
            kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: false,
        ]) == nil)
    }
}

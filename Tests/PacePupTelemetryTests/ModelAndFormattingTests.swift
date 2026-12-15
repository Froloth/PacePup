import Foundation
import Testing
@testable import PacePupTelemetry

@Suite("MetricRingBuffer")
struct MetricRingBufferTests {
    @Test func defaultsToSixtyPrefilledZeros() {
        let buffer = MetricRingBuffer()
        #expect(buffer.capacity == 60)
        #expect(buffer.values.count == 60)
        #expect(buffer.values.allSatisfy { $0 == 0 })
    }

    @Test func appendKeepsCapacityAndOrder() {
        var buffer = MetricRingBuffer(capacity: 3, initialValue: 7)
        #expect(buffer.values == [7, 7, 7])
        buffer.append(1)
        #expect(buffer.values == [7, 7, 1])
        buffer.append(2)
        buffer.append(3)
        buffer.append(4)
        #expect(buffer.values == [2, 3, 4])
        #expect(buffer.latest == 4)
        #expect(buffer.maximum == 4)
        #expect(buffer.average == 3)
    }

    @Test func nonPositiveCapacityIsClampedToOne() {
        var buffer = MetricRingBuffer(capacity: 0)
        #expect(buffer.capacity == 1)
        buffer.append(5)
        buffer.append(6)
        #expect(buffer.values == [6])
        #expect(MetricRingBuffer(capacity: -4).capacity == 1)
    }

    @Test func nonFiniteSamplesBecomeZero() {
        var buffer = MetricRingBuffer(capacity: 2, initialValue: .nan)
        #expect(buffer.values == [0, 0])
        buffer.append(.infinity)
        buffer.append(-.infinity)
        #expect(buffer.values == [0, 0])
    }

    @Test func appendContentsOf() {
        var buffer = MetricRingBuffer(capacity: 4)
        buffer.append(contentsOf: [1, 2, 3, 4, 5, 6])
        #expect(buffer.values == [3, 4, 5, 6])
    }

    @Test func codableRoundTripAndNormalisation() throws {
        var buffer = MetricRingBuffer(capacity: 4)
        buffer.append(contentsOf: [1, 2])
        let data = try JSONEncoder().encode(buffer)
        #expect(try JSONDecoder().decode(MetricRingBuffer.self, from: data) == buffer)

        let short = Data(#"{"capacity":4,"values":[9]}"#.utf8)
        #expect(try JSONDecoder().decode(MetricRingBuffer.self, from: short).values == [0, 0, 0, 9])
        let long = Data(#"{"capacity":2,"values":[1,2,3]}"#.utf8)
        #expect(try JSONDecoder().decode(MetricRingBuffer.self, from: long).values == [2, 3])
    }
}

@Suite("Formatting")
struct FormattingTests {
    static let rateCases: [(Double, String)] = [
        (0.0, "0 B/s"),
        (512.0, "512 B/s"),
        (1023.0, "1023 B/s"),
        (1024.0, "1.0 KB/s"),
        (12.3 * 1024, "12.3 KB/s"),
        (18.4 * 1024 * 1024, "18.4 MB/s"),
        (1.5 * 1024 * 1024 * 1024, "1.5 GB/s"),
        (1023.99 * 1024, "1.0 MB/s"),
        (-5.0, "0 B/s"),
        (Double.nan, "0 B/s"),
        (Double.infinity, "0 B/s"),
    ]

    static let byteCases: [(UInt64, String)] = [
        (0, "0 B"),
        (999, "999 B"),
        (1_000, "1.0 KB"),
        (1_500, "1.5 KB"),
        (245_100_000_000, "245.1 GB"),
        (2_000_000_000_000, "2.0 TB"),
        (999_960_000, "1.0 GB"),
        (UInt64.max, "18.4 EB"),
    ]

    @Test(arguments: FormattingTests.rateCases)
    func formatRate(input: Double, expected: String) {
        #expect(NetworkStats.formatRate(input) == expected)
    }

    @Test(arguments: FormattingTests.byteCases)
    func formatBytes(input: UInt64, expected: String) {
        #expect(StorageStats.formatBytes(input) == expected)
    }

    @Test func storageMakeIsConsistent() {
        let stats = StorageStats.make(totalBytes: 1_000, availableBytes: 250)
        #expect(stats.usedBytes == 750)
        #expect(stats.usedPercentage == 75)
        let overfull = StorageStats.make(totalBytes: 100, availableBytes: 500)
        #expect(overfull.availableBytes == 100)
        #expect(overfull.usedBytes == 0)
        #expect(StorageStats.make(totalBytes: 0, availableBytes: 0).usedPercentage == 0)
    }
}

@Suite("Models")
struct ModelTests {
    @Test func thermalLevelOrdering() {
        #expect(ThermalLevel.allCases == [.nominal, .fair, .serious, .critical])
        #expect(ThermalLevel.nominal < .fair)
        #expect(ThermalLevel.fair < .serious)
        #expect(ThermalLevel.serious < .critical)
        #expect(ThermalLevel.allCases.max() == .critical)
        #expect(ThermalLevel(ProcessInfo.ThermalState.serious) == .serious)
    }

    @Test func zeroSnapshotIsStable() throws {
        #expect(SystemSnapshot.zero == SystemSnapshot.zero)
        let data = try JSONEncoder().encode(SystemSnapshot.zero)
        #expect(try JSONDecoder().decode(SystemSnapshot.self, from: data) == .zero)
    }

    @Test func calmDefaultIsCalm() {
        let state = PupVitalState.calmDefault
        #expect(state.mood == .calm)
        #expect(state.feverLevel == 0)
        #expect(state.feverTintStrength == 0)
        #expect(PupVitalityEvaluator.runnerSpeedRange.contains(state.menuBarRunnerSpeed))
        #expect(PupVitalityEvaluator.desktopSpeedRange.contains(state.desktopSpeedPointsPerSec))
    }

    @Test func frameCodableRoundTrip() throws {
        let frame = TelemetryFrame.initial
        let data = try JSONEncoder().encode(frame)
        #expect(try JSONDecoder().decode(TelemetryFrame.self, from: data) == frame)
    }
}

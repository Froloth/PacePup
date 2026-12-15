import Foundation
import Testing
@testable import PacePupTelemetry

/// Builds a snapshot with only the evaluator-relevant fields populated.
func makeSnapshot(
    cpu: Double = 0,
    memory: Double = 40,
    download: Double = 0,
    upload: Double = 0,
    thermal: ThermalLevel = .nominal
) -> SystemSnapshot {
    var snapshot = SystemSnapshot.zero
    snapshot.cpu.totalPercentage = cpu
    snapshot.cpu.idlePercentage = 100 - cpu
    snapshot.memory.usedPercentage = memory
    snapshot.network.downloadBytesPerSec = download
    snapshot.network.uploadBytesPerSec = upload
    snapshot.thermal = thermal
    return snapshot
}

private let MB = 1024.0 * 1024.0

@Suite("PupVitalityEvaluator")
struct PupVitalityEvaluatorTests {
    let evaluator = PupVitalityEvaluator()

    // MARK: Pace bands

    static let paceCases: [(Double, PupMood)] = [
        (0.0, .resting),
        (5.9, .resting),
        (6.0, .calm),
        (17.9, .calm),
        (18.0, .walking),
        (44.9, .walking),
        (45.0, .running),
        (62.0, .running),
    ]

    @Test(arguments: PupVitalityEvaluatorTests.paceCases)
    func paceBands(cpu: Double, expected: PupMood) {
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: cpu))
        #expect(state.mood == expected)
        #expect(abs(state.combinedPaceScore - cpu) < 1e-9)
        #expect(state.feverLevel < PupVitalityEvaluator.feverMoodThreshold)
    }

    @Test func pacingBubblesMentionCPU() {
        let resting = evaluator.evaluate(snapshot: makeSnapshot(cpu: 3))
        #expect(resting.statusBubbleKo == "쿨쿨... 한가해서 낮잠 자요 (CPU 3%)")
        let walking = evaluator.evaluate(snapshot: makeSnapshot(cpu: 30))
        #expect(walking.statusBubbleKo.contains("CPU 30%"))
        #expect(walking.statusBubbleEn.contains("CPU 30%"))
        let running = evaluator.evaluate(snapshot: makeSnapshot(cpu: 60))
        #expect(running.statusBubbleKo == "전력 질주 중! CPU 60%")
    }

    // MARK: Fever

    @Test func cpuFeverExactBubble() {
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: 88))
        #expect(state.mood == .feverish)
        #expect(abs(state.feverLevel - (88.0 - 65.0) / 30.0) < 1e-9)
        #expect(state.statusBubbleKo == "앗 뜨거워... CPU 88% 열이 나요!")
        #expect(state.statusBubbleEn.contains("CPU at 88%"))
        #expect(state.feverTintStrength == state.feverLevel)
    }

    @Test func feverMoodThresholdBoundary() {
        // 0.42 of the 65...95 ramp is 77.6% CPU (77.61 avoids a floating-point tie).
        let atThreshold = evaluator.evaluate(snapshot: makeSnapshot(cpu: 77.61))
        #expect(atThreshold.mood == .feverish)
        let below = evaluator.evaluate(snapshot: makeSnapshot(cpu: 77.5))
        #expect(below.mood == .running)
        #expect(below.feverLevel > 0)
        #expect(below.feverTintStrength == 0)
    }

    @Test func cpuFeverRampEndpoints() {
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 65)).feverLevel == 0)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 95)).feverLevel == 1)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 100)).feverLevel == 1)
    }

    @Test func memoryFeverNamesMemory() {
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: 10, memory: 92))
        #expect(state.mood == .feverish)
        #expect(abs(state.feverLevel - 0.75) < 1e-9)
        #expect(state.statusBubbleKo == "머리가 꽉 찼어요... 메모리 92% 열이 나요!")
        #expect(state.statusBubbleEn.contains("memory at 92%"))
        #expect(evaluator.evaluate(snapshot: makeSnapshot(memory: 80)).feverLevel == 0)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(memory: 96)).feverLevel == 1)
    }

    @Test func worstCulpritWins() {
        // CPU ramp 0.5, memory ramp 0.875 -> memory is named.
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: 80, memory: 94))
        #expect(state.statusBubbleKo.contains("메모리 94%"))
        let cpuWins = evaluator.evaluate(snapshot: makeSnapshot(cpu: 94, memory: 85))
        #expect(cpuWins.statusBubbleKo.contains("CPU 94%"))
    }

    static let thermalCases: [(ThermalLevel, Double, PupMood)] = [
        (.nominal, 0.0, .calm),
        (.fair, 0.35, .calm),
        (.serious, 0.78, .feverish),
        (.critical, 1.0, .feverish),
    ]

    @Test(arguments: PupVitalityEvaluatorTests.thermalCases)
    func thermalFloors(thermal: ThermalLevel, floor: Double, mood: PupMood) {
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: 10, thermal: thermal))
        #expect(state.feverLevel == floor)
        #expect(state.mood == mood)
        if mood == .feverish {
            #expect(state.statusBubbleKo.hasPrefix("몸이 달아올라요"))
            #expect(state.statusBubbleEn.contains(thermal.rawValue))
        }
    }

    @Test func thermalFloorIsAFloorNotACeiling() {
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: 95, thermal: .fair))
        #expect(state.feverLevel == 1)
        #expect(state.statusBubbleKo.contains("CPU 95%"))
    }

    @Test func customThresholds() {
        let strict = PupVitalityConfiguration(feverCPUThreshold: 40)
        // (70 - 40) / (95 - 40) = 0.545 -> feverish, whereas the default threshold would give 0.17.
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 70), configuration: strict).mood == .feverish)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 70)).mood == .running)
        let relaxed = PupVitalityConfiguration(feverCPUThreshold: 94, feverMemoryThreshold: 95.5)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 88, memory: 92), configuration: relaxed).mood == .running)
        // A threshold beyond the ceiling degrades to a step instead of dividing by zero.
        let step = PupVitalityConfiguration(feverCPUThreshold: 99)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 98.9), configuration: step).feverLevel == 0)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 99), configuration: step).feverLevel == 1)
    }

    // MARK: Network

    @Test func networkSprintExactBubble() {
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: 10, download: 18.4 * MB, upload: 200 * 1024))
        #expect(state.mood == .networkSprint)
        #expect(state.statusBubbleKo == "데이터 질주 중! ↓ 18.4 MB/s")
        #expect(state.statusBubbleEn == "Data sprint! ↓ 18.4 MB/s")
        #expect(state.networkPaceLevel > 0.8)
    }

    @Test func uploadDominantSprintUsesUpArrow() {
        let state = evaluator.evaluate(snapshot: makeSnapshot(download: 1 * MB, upload: 25 * MB))
        #expect(state.mood == .networkSprint)
        #expect(state.statusBubbleKo == "데이터 질주 중! ↑ 25.0 MB/s")
    }

    @Test func networkPaceLogScale() {
        let floor = PupVitalityEvaluator.networkFloorBytesPerSec
        let ceiling = PupVitalityEvaluator.networkCeilingBytesPerSec
        #expect(PupVitalityEvaluator.networkPaceLevel(combinedBytesPerSec: 0) == 0)
        #expect(PupVitalityEvaluator.networkPaceLevel(combinedBytesPerSec: floor) == 0)
        #expect(PupVitalityEvaluator.networkPaceLevel(combinedBytesPerSec: ceiling) == 1)
        #expect(PupVitalityEvaluator.networkPaceLevel(combinedBytesPerSec: ceiling * 10) == 1)
        let geometricMid = (floor * ceiling).squareRoot()
        #expect(abs(PupVitalityEvaluator.networkPaceLevel(combinedBytesPerSec: geometricMid) - 0.5) < 1e-9)
        #expect(PupVitalityEvaluator.networkPaceLevel(combinedBytesPerSec: .nan) == 0)
    }

    @Test func networkSprintThresholdBoundary() {
        let floor = PupVitalityEvaluator.networkFloorBytesPerSec
        let ratio = PupVitalityEvaluator.networkCeilingBytesPerSec / floor
        let atThreshold = floor * pow(ratio, 0.5501)
        let below = floor * pow(ratio, 0.5499)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(download: atThreshold)).mood == .networkSprint)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(download: below)).mood != .networkSprint)
    }

    @Test func feverOutranksNetworkSprint() {
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: 90, download: 50 * MB))
        #expect(state.mood == .feverish)
        #expect(state.networkPaceLevel > 0.9)
    }

    @Test func moderateNetworkAddsPace() {
        // Pace level 0.5 adds 20 points: 5% CPU alone rests, with traffic it walks.
        let mid = (PupVitalityEvaluator.networkFloorBytesPerSec * PupVitalityEvaluator.networkCeilingBytesPerSec).squareRoot()
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: 5, download: mid))
        #expect(abs(state.combinedPaceScore - 25) < 1e-9)
        #expect(state.mood == .walking)
    }

    // MARK: Speeds, sensitivity, inversion

    @Test func sensitivityScalesPace() {
        let doubled = evaluator.evaluate(snapshot: makeSnapshot(cpu: 10), configuration: .init(sensitivity: 2))
        #expect(doubled.combinedPaceScore == 20)
        #expect(doubled.mood == .walking)
        let muted = evaluator.evaluate(snapshot: makeSnapshot(cpu: 50), configuration: .init(sensitivity: 0))
        #expect(muted.mood == .resting)
        let capped = evaluator.evaluate(snapshot: makeSnapshot(cpu: 60), configuration: .init(sensitivity: 5))
        #expect(capped.combinedPaceScore == 100)
        let negative = evaluator.evaluate(snapshot: makeSnapshot(cpu: 60), configuration: .init(sensitivity: -1))
        #expect(negative.combinedPaceScore == 0)
    }

    @Test func runnerSpeedRangeAndInversion() {
        let idle = evaluator.evaluate(snapshot: makeSnapshot(cpu: 0))
        #expect(idle.menuBarRunnerSpeed == 0.6)
        let busy = evaluator.evaluate(snapshot: makeSnapshot(cpu: 100))
        #expect(busy.menuBarRunnerSpeed == 10.0)

        let inverted = PupVitalityConfiguration(invertRunnerSpeedUnderLoad: true)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 0), configuration: inverted).menuBarRunnerSpeed == 10.0)
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 100), configuration: inverted).menuBarRunnerSpeed == 0.6)
    }

    @Test func speedsAreMonotonicAndBounded() {
        var previousRunner: Float = 0
        var previousInverted: Float = .infinity
        var previousDesktop = 0.0
        let inverted = PupVitalityConfiguration(invertRunnerSpeedUnderLoad: true)
        for cpu in stride(from: 0.0, through: 64.0, by: 2.0) {
            let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: cpu))
            let invertedState = evaluator.evaluate(snapshot: makeSnapshot(cpu: cpu), configuration: inverted)
            #expect(PupVitalityEvaluator.runnerSpeedRange.contains(state.menuBarRunnerSpeed))
            #expect(PupVitalityEvaluator.desktopSpeedRange.contains(state.desktopSpeedPointsPerSec))
            #expect(state.menuBarRunnerSpeed >= previousRunner)
            #expect(invertedState.menuBarRunnerSpeed <= previousInverted)
            #expect(state.desktopSpeedPointsPerSec >= previousDesktop)
            previousRunner = state.menuBarRunnerSpeed
            previousInverted = invertedState.menuBarRunnerSpeed
            previousDesktop = state.desktopSpeedPointsPerSec
        }
        #expect(evaluator.evaluate(snapshot: makeSnapshot(cpu: 0)).desktopSpeedPointsPerSec == 26)
    }

    @Test func feverishPupDragsItsPawsOnDesktop() {
        let healthy = evaluator.evaluate(snapshot: makeSnapshot(cpu: 77.5))
        let sick = evaluator.evaluate(snapshot: makeSnapshot(cpu: 95))
        #expect(sick.mood == .feverish)
        #expect(sick.desktopSpeedPointsPerSec < healthy.desktopSpeedPointsPerSec)
        #expect(sick.desktopSpeedPointsPerSec >= 26)
        #expect(sick.menuBarRunnerSpeed > healthy.menuBarRunnerSpeed)
    }

    // MARK: Robustness

    @Test func nonFiniteInputsAreSafe() {
        let state = evaluator.evaluate(snapshot: makeSnapshot(cpu: .nan, memory: .infinity, download: -.infinity, upload: .nan))
        #expect(state.mood == .resting)
        #expect(state.feverLevel == 0)
        #expect(state.networkPaceLevel == 0)
        #expect(state.menuBarRunnerSpeed.isFinite)
        #expect(state.desktopSpeedPointsPerSec.isFinite)
    }

    @Test func everyMoodIsReachable() {
        let scenarios = [
            makeSnapshot(cpu: 1),
            makeSnapshot(cpu: 10),
            makeSnapshot(cpu: 30),
            makeSnapshot(cpu: 60),
            makeSnapshot(cpu: 10, download: 30 * MB),
            makeSnapshot(cpu: 90),
        ]
        let moods = Set(scenarios.map { evaluator.evaluate(snapshot: $0).mood })
        #expect(moods == Set(PupMood.allCases))
    }

    @Test func bubblesNeverUseEmDash() {
        let scenarios = [
            makeSnapshot(cpu: 1), makeSnapshot(cpu: 10), makeSnapshot(cpu: 30), makeSnapshot(cpu: 60),
            makeSnapshot(download: 30 * MB), makeSnapshot(cpu: 90), makeSnapshot(memory: 95),
            makeSnapshot(thermal: .critical),
        ]
        for snapshot in scenarios {
            let state = evaluator.evaluate(snapshot: snapshot)
            #expect(!state.statusBubbleKo.contains("\u{2014}"))
            #expect(!state.statusBubbleEn.contains("\u{2014}"))
            #expect(!state.statusBubbleKo.isEmpty && !state.statusBubbleEn.isEmpty)
        }
    }
}

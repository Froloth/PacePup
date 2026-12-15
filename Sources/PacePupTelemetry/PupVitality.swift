import Foundation

// MARK: - Mood and state

public enum PupMood: String, Codable, Sendable, CaseIterable {
    case resting
    case calm
    case walking
    case running
    case networkSprint
    case feverish
}

public struct PupVitalState: Codable, Sendable, Equatable {
    public var mood: PupMood
    /// 0...1. At or above `PupVitalityEvaluator.feverMoodThreshold` the pup is `.feverish`
    /// and renderers should tint it red proportionally.
    public var feverLevel: Double
    /// 0...1 log-scaled network throughput level.
    public var networkPaceLevel: Double
    /// 0...100 blend of CPU and network pace after `sensitivity` scaling.
    public var combinedPaceScore: Double
    /// `CALayer.speed` multiplier for the menu bar runner (0.6...10.0).
    public var menuBarRunnerSpeed: Float
    /// Horizontal locomotion speed of the desktop pup in points per second (26...195).
    public var desktopSpeedPointsPerSec: Double
    public var statusBubbleKo: String
    public var statusBubbleEn: String

    public init(
        mood: PupMood,
        feverLevel: Double,
        networkPaceLevel: Double,
        combinedPaceScore: Double,
        menuBarRunnerSpeed: Float,
        desktopSpeedPointsPerSec: Double,
        statusBubbleKo: String,
        statusBubbleEn: String
    ) {
        self.mood = mood
        self.feverLevel = feverLevel
        self.networkPaceLevel = networkPaceLevel
        self.combinedPaceScore = combinedPaceScore
        self.menuBarRunnerSpeed = menuBarRunnerSpeed
        self.desktopSpeedPointsPerSec = desktopSpeedPointsPerSec
        self.statusBubbleKo = statusBubbleKo
        self.statusBubbleEn = statusBubbleEn
    }

    /// Calm state used before the first real sample arrives (pace score 10).
    public static var calmDefault: PupVitalState {
        let pace = 10.0
        return PupVitalState(
            mood: .calm,
            feverLevel: 0,
            networkPaceLevel: 0,
            combinedPaceScore: pace,
            menuBarRunnerSpeed: PupVitalityEvaluator.runnerSpeed(forPace: pace, inverted: false),
            desktopSpeedPointsPerSec: PupVitalityEvaluator.desktopSpeed(forPace: pace, feverLevel: 0),
            statusBubbleKo: "느긋하게 어슬렁어슬렁~",
            statusBubbleEn: "Taking it easy~"
        )
    }

    /// Convenience: 0...1 red tint strength renderers can apply (zero unless feverish).
    public var feverTintStrength: Double {
        mood == .feverish ? TelemetryMath.clamp(feverLevel, 0, 1) : 0
    }
}

public struct PupVitalityConfiguration: Codable, Sendable, Equatable {
    /// CPU percentage where the fever ramp starts (ramp ends at 95%).
    public var feverCPUThreshold: Double
    /// Memory used percentage where the fever ramp starts (ramp ends at 96%).
    public var feverMemoryThreshold: Double
    /// RunCat-style "slow down under load" inversion for the menu bar runner only.
    public var invertRunnerSpeedUnderLoad: Bool
    /// Multiplier applied to the combined pace score (fever is not affected).
    public var sensitivity: Double

    public init(
        feverCPUThreshold: Double = 65.0,
        feverMemoryThreshold: Double = 80.0,
        invertRunnerSpeedUnderLoad: Bool = false,
        sensitivity: Double = 1.0
    ) {
        self.feverCPUThreshold = feverCPUThreshold
        self.feverMemoryThreshold = feverMemoryThreshold
        self.invertRunnerSpeedUnderLoad = invertRunnerSpeedUnderLoad
        self.sensitivity = sensitivity
    }
}

// MARK: - Evaluator

/// Pure, deterministic mapping from a `SystemSnapshot` to a `PupVitalState`.
public struct PupVitalityEvaluator: Sendable {
    // Fever model
    public static let feverCPUCeiling = 95.0
    public static let feverMemoryCeiling = 96.0
    public static let feverMoodThreshold = 0.42

    // Network model (binary units, matching `NetworkStats.formatRate`)
    public static let networkFloorBytesPerSec = 32.0 * 1024
    public static let networkCeilingBytesPerSec = 60.0 * 1024 * 1024
    public static let networkSprintThreshold = 0.55
    /// Points a fully saturated network adds to the combined pace score.
    public static let networkPaceWeight = 40.0

    // Pace bands (combined score, 0...100)
    public static let calmLowerBound = 6.0
    public static let walkingLowerBound = 18.0
    public static let runningLowerBound = 45.0

    // Output ranges
    public static let runnerSpeedRange: ClosedRange<Float> = 0.6...10.0
    public static let desktopSpeedRange: ClosedRange<Double> = 26...195

    public init() {}

    public func evaluate(snapshot: SystemSnapshot, configuration: PupVitalityConfiguration = .init()) -> PupVitalState {
        let cpu = TelemetryMath.clamp(TelemetryMath.sanitized(snapshot.cpu.totalPercentage), 0, 100)
        let memory = TelemetryMath.clamp(TelemetryMath.sanitized(snapshot.memory.usedPercentage), 0, 100)

        // Fever: the worst of CPU, memory and the thermal floor.
        let cpuFever = Self.cpuFever(cpu, threshold: configuration.feverCPUThreshold)
        let memoryFever = Self.memoryFever(memory, threshold: configuration.feverMemoryThreshold)
        let thermalFever = Self.thermalFloor(snapshot.thermal)
        let fever = max(cpuFever, memoryFever, thermalFever)

        // Network pace and combined pace.
        let download = TelemetryMath.sanitized(snapshot.network.downloadBytesPerSec)
        let upload = TelemetryMath.sanitized(snapshot.network.uploadBytesPerSec)
        let networkPace = Self.networkPaceLevel(combinedBytesPerSec: download + upload)
        let sensitivity = TelemetryMath.sanitized(configuration.sensitivity)
        let combined = TelemetryMath.clamp((cpu + networkPace * Self.networkPaceWeight) * sensitivity, 0, 100)

        let mood: PupMood
        if fever >= Self.feverMoodThreshold {
            mood = .feverish
        } else if networkPace >= Self.networkSprintThreshold {
            mood = .networkSprint
        } else {
            mood = Self.paceMood(forCombinedScore: combined)
        }

        let bubbles = Self.bubbles(
            mood: mood,
            cpu: cpu,
            memory: memory,
            thermal: snapshot.thermal,
            culprit: Self.culprit(cpuFever: cpuFever, memoryFever: memoryFever, thermalFever: thermalFever),
            download: download,
            upload: upload
        )

        return PupVitalState(
            mood: mood,
            feverLevel: fever,
            networkPaceLevel: networkPace,
            combinedPaceScore: combined,
            menuBarRunnerSpeed: Self.runnerSpeed(forPace: combined, inverted: configuration.invertRunnerSpeedUnderLoad),
            desktopSpeedPointsPerSec: Self.desktopSpeed(forPace: combined, feverLevel: mood == .feverish ? fever : 0),
            statusBubbleKo: bubbles.ko,
            statusBubbleEn: bubbles.en
        )
    }

    // MARK: Building blocks (public for renderers and tests)

    public static func cpuFever(_ cpuPercentage: Double, threshold: Double) -> Double {
        TelemetryMath.ramp(cpuPercentage, from: threshold, to: max(threshold, feverCPUCeiling))
    }

    public static func memoryFever(_ memoryPercentage: Double, threshold: Double) -> Double {
        TelemetryMath.ramp(memoryPercentage, from: threshold, to: max(threshold, feverMemoryCeiling))
    }

    public static func thermalFloor(_ thermal: ThermalLevel) -> Double {
        switch thermal {
        case .nominal: 0
        case .fair: 0.35
        case .serious: 0.78
        case .critical: 1.0
        }
    }

    /// Log-scaled 0...1 level between 32 KB/s and 60 MB/s of combined throughput.
    public static func networkPaceLevel(combinedBytesPerSec: Double) -> Double {
        let value = TelemetryMath.sanitized(combinedBytesPerSec)
        guard value > networkFloorBytesPerSec else { return 0 }
        let level = log(value / networkFloorBytesPerSec) / log(networkCeilingBytesPerSec / networkFloorBytesPerSec)
        return TelemetryMath.clamp(level, 0, 1)
    }

    public static func paceMood(forCombinedScore score: Double) -> PupMood {
        switch score {
        case ..<calmLowerBound: .resting
        case ..<walkingLowerBound: .calm
        case ..<runningLowerBound: .walking
        default: .running
        }
    }

    /// RunCat-inspired `CALayer.speed`: linear in pace over 0.6...10.0, or mirrored when inverted.
    public static func runnerSpeed(forPace pace: Double, inverted: Bool) -> Float {
        let t = TelemetryMath.clamp(pace, 0, 100) / 100
        let lower = Double(runnerSpeedRange.lowerBound)
        let upper = Double(runnerSpeedRange.upperBound)
        let speed = inverted ? upper - (upper - lower) * t : lower + (upper - lower) * t
        return Float(TelemetryMath.clamp(speed, lower, upper))
    }

    /// Desktop walking speed: linear in pace over 26...195 pt/s; a feverish pup drags its paws.
    public static func desktopSpeed(forPace pace: Double, feverLevel: Double) -> Double {
        let t = TelemetryMath.clamp(pace, 0, 100) / 100
        let base = desktopSpeedRange.lowerBound + (desktopSpeedRange.upperBound - desktopSpeedRange.lowerBound) * t
        let damped = base * (1 - 0.6 * TelemetryMath.clamp(feverLevel, 0, 1))
        return TelemetryMath.clamp(damped, desktopSpeedRange.lowerBound, desktopSpeedRange.upperBound)
    }

    // MARK: Bubbles

    enum FeverCulprit: Equatable {
        case cpu
        case memory
        case thermal
    }

    static func culprit(cpuFever: Double, memoryFever: Double, thermalFever: Double) -> FeverCulprit {
        // Ties favour the measurable percentage the user can act on (CPU, then memory).
        if cpuFever >= memoryFever, cpuFever >= thermalFever { return .cpu }
        if memoryFever >= thermalFever { return .memory }
        return .thermal
    }

    static func bubbles(
        mood: PupMood,
        cpu: Double,
        memory: Double,
        thermal: ThermalLevel,
        culprit: FeverCulprit,
        download: Double,
        upload: Double
    ) -> (ko: String, en: String) {
        let cpuText = "\(Int(cpu.rounded()))%"
        let memoryText = "\(Int(memory.rounded()))%"
        switch mood {
        case .feverish:
            switch culprit {
            case .cpu:
                return ("앗 뜨거워... CPU \(cpuText) 열이 나요!", "Ouch, so hot... CPU at \(cpuText), I have a fever!")
            case .memory:
                return ("머리가 꽉 찼어요... 메모리 \(memoryText) 열이 나요!", "My head is too full... memory at \(memoryText), I feel feverish!")
            case .thermal:
                return (
                    "몸이 달아올라요... 발열 상태 \(thermal.koreanLabel)!",
                    "Burning up... thermal state is \(thermal.rawValue)!"
                )
            }
        case .networkSprint:
            let arrow = download >= upload ? "↓" : "↑"
            let rate = NetworkStats.formatRate(max(download, upload))
            return ("데이터 질주 중! \(arrow) \(rate)", "Data sprint! \(arrow) \(rate)")
        case .running:
            return ("전력 질주 중! CPU \(cpuText)", "Full gallop! CPU \(cpuText)")
        case .walking:
            return ("총총 산책 중~ CPU \(cpuText)", "Trotting along~ CPU \(cpuText)")
        case .calm:
            return ("느긋하게 어슬렁어슬렁~ CPU \(cpuText)", "Taking it easy~ CPU \(cpuText)")
        case .resting:
            return ("쿨쿨... 한가해서 낮잠 자요 (CPU \(cpuText))", "Zzz... napping while it is quiet (CPU \(cpuText))")
        }
    }
}

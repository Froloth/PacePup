import PacePupDesktop
import Foundation

public enum MenuBarRunnerStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case colorReactive
    case templateClassic

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .colorReactive: return "컬러"
        case .templateClassic: return "단색 템플릿"
        }
    }
}

public struct MenuBarMetricsDisplayConfig: Codable, Sendable, Equatable {
    public var showsCPU: Bool
    public var showsMemory: Bool
    public var showsNetwork: Bool
    public var showsStorage: Bool
    public var showsBattery: Bool
    public var runnerStyle: MenuBarRunnerStyle
    public var updateIntervalSeconds: Double

    public init(
        showsCPU: Bool = true,
        showsMemory: Bool = false,
        showsNetwork: Bool = false,
        showsStorage: Bool = false,
        showsBattery: Bool = false,
        runnerStyle: MenuBarRunnerStyle = .colorReactive,
        updateIntervalSeconds: Double = 1.0
    ) {
        self.showsCPU = showsCPU
        self.showsMemory = showsMemory
        self.showsNetwork = showsNetwork
        self.showsStorage = showsStorage
        self.showsBattery = showsBattery
        self.runnerStyle = runnerStyle
        self.updateIntervalSeconds = min(10.0, max(0.5, updateIntervalSeconds))
    }
}

public struct PersistedAppPreferences: Codable, Sendable, Equatable {
    public var macPilotCompanionMode: MacPilotCompanionMode
    public var primaryCharacterID: String
    public var activeDesktopCharacterIDs: [String]
    public var desktopEnabled: Bool
    public var followsAllDesktopSpaces: Bool
    public var followsFullScreenApps: Bool
    public var clickThroughEnabled: Bool
    public var pupScale: Double
    public var menuBar: MenuBarMetricsDisplayConfig
    public var feverCPUThreshold: Double
    public var feverMemoryThreshold: Double
    public var invertRunnerSpeedUnderLoad: Bool
    public var playfulAnticsEnabled: Bool
    public var textLinePerchingEnabled: Bool
    public var textSnatchMischiefEnabled: Bool

    public init(
        macPilotCompanionMode: MacPilotCompanionMode = .off,
        primaryCharacterID: String = "boksili",
        activeDesktopCharacterIDs: [String] = ["boksili", "leo", "pipo", "momo"],
        desktopEnabled: Bool = true,
        followsAllDesktopSpaces: Bool = true,
        followsFullScreenApps: Bool = true,
        clickThroughEnabled: Bool = false,
        pupScale: Double = 1.0,
        menuBar: MenuBarMetricsDisplayConfig = .init(),
        feverCPUThreshold: Double = 78.0,
        feverMemoryThreshold: Double = 93.0,
        invertRunnerSpeedUnderLoad: Bool = false,
        playfulAnticsEnabled: Bool = true,
        textLinePerchingEnabled: Bool = true,
        textSnatchMischiefEnabled: Bool = true
    ) {
        self.macPilotCompanionMode = macPilotCompanionMode
        self.primaryCharacterID = primaryCharacterID
        self.activeDesktopCharacterIDs = activeDesktopCharacterIDs
        self.desktopEnabled = desktopEnabled
        self.followsAllDesktopSpaces = followsAllDesktopSpaces
        self.followsFullScreenApps = followsFullScreenApps
        self.clickThroughEnabled = clickThroughEnabled
        self.pupScale = pupScale
        self.menuBar = menuBar
        self.feverCPUThreshold = feverCPUThreshold
        self.feverMemoryThreshold = feverMemoryThreshold
        self.invertRunnerSpeedUnderLoad = invertRunnerSpeedUnderLoad
        self.playfulAnticsEnabled = playfulAnticsEnabled
        self.textLinePerchingEnabled = textLinePerchingEnabled
        self.textSnatchMischiefEnabled = textSnatchMischiefEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Self()
        macPilotCompanionMode = try c.decodeIfPresent(MacPilotCompanionMode.self, forKey: .macPilotCompanionMode) ?? .off
        self.primaryCharacterID = try c.decodeIfPresent(String.self, forKey: .primaryCharacterID) ?? defaults.primaryCharacterID
        self.activeDesktopCharacterIDs = try c.decodeIfPresent([String].self, forKey: .activeDesktopCharacterIDs) ?? defaults.activeDesktopCharacterIDs
        self.desktopEnabled = try c.decodeIfPresent(Bool.self, forKey: .desktopEnabled) ?? defaults.desktopEnabled
        self.followsAllDesktopSpaces = try c.decodeIfPresent(Bool.self, forKey: .followsAllDesktopSpaces) ?? defaults.followsAllDesktopSpaces
        self.followsFullScreenApps = try c.decodeIfPresent(Bool.self, forKey: .followsFullScreenApps) ?? defaults.followsFullScreenApps
        self.clickThroughEnabled = try c.decodeIfPresent(Bool.self, forKey: .clickThroughEnabled) ?? defaults.clickThroughEnabled
        self.pupScale = try c.decodeIfPresent(Double.self, forKey: .pupScale) ?? defaults.pupScale
        self.menuBar = try c.decodeIfPresent(MenuBarMetricsDisplayConfig.self, forKey: .menuBar) ?? defaults.menuBar
        self.feverCPUThreshold = try c.decodeIfPresent(Double.self, forKey: .feverCPUThreshold) ?? defaults.feverCPUThreshold
        self.feverMemoryThreshold = try c.decodeIfPresent(Double.self, forKey: .feverMemoryThreshold) ?? defaults.feverMemoryThreshold
        self.invertRunnerSpeedUnderLoad = try c.decodeIfPresent(Bool.self, forKey: .invertRunnerSpeedUnderLoad) ?? defaults.invertRunnerSpeedUnderLoad
        self.playfulAnticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .playfulAnticsEnabled) ?? true
        self.textLinePerchingEnabled = try c.decodeIfPresent(Bool.self, forKey: .textLinePerchingEnabled) ?? true
        self.textSnatchMischiefEnabled = try c.decodeIfPresent(Bool.self, forKey: .textSnatchMischiefEnabled) ?? true
    }

    private static let storageKey = "com.froloth.pacepup.preferences.v3"

    public static func load(from defaults: UserDefaults = .standard) -> PersistedAppPreferences {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(PersistedAppPreferences.self, from: data) else {
            return .init()
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

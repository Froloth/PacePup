import AppKit
import Foundation
import Observation
import PacePupDesktop
import PacePupPackKit
import PacePupTelemetry
import ServiceManagement

@MainActor
@Observable
public final class PacePupCoordinator {
    public let packRepository: CharacterPackRepository
    public let telemetryService: SystemTelemetryService
    public let desktopStage: DesktopStageController

    private var receiver: MacPilotActivityReceiver?
    public var preferences: PersistedAppPreferences
    public private(set) var telemetryFrame: TelemetryFrame
    public private(set) var availablePacks: [LoadedCharacterPack] = []
    public private(set) var accessibilityGranted: Bool = DesktopTextLineScanner.isAccessibilityTrusted

    public var onMenuBarNeedsRefresh: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onRequestClosePopover: (() -> Void)?
    public var dashboardMenuBuilder: (() -> NSMenu)?

    public init(
        packRepository: CharacterPackRepository = CharacterPackRepository(),
        preferences: PersistedAppPreferences = .load()
    ) {
        self.packRepository = packRepository
        self.preferences = preferences
        self.availablePacks = packRepository.allPacks

        let vitalConfig = PupVitalityConfiguration(
            feverCPUThreshold: preferences.feverCPUThreshold,
            feverMemoryThreshold: preferences.feverMemoryThreshold,
            invertRunnerSpeedUnderLoad: preferences.invertRunnerSpeedUnderLoad,
            sensitivity: 1.0
        )
        let service = SystemTelemetryService(configuration: vitalConfig)
        self.telemetryService = service
        self.telemetryFrame = service.sampleNow()

        let spaceConfig = DesktopSpaceConfiguration(
            isEnabled: preferences.desktopEnabled,
            followsAllDesktopSpaces: preferences.followsAllDesktopSpaces,
            followsFullScreenApps: preferences.followsFullScreenApps,
            clickThroughEnabled: preferences.clickThroughEnabled,
            pupScale: preferences.pupScale,
            showsStatusBubbles: false,
            playfulAnticsEnabled: preferences.playfulAnticsEnabled,
            textLinePerchingEnabled: preferences.textLinePerchingEnabled,
            textSnatchMischiefEnabled: preferences.textSnatchMischiefEnabled
        )
        self.desktopStage = DesktopStageController(
            packRepository: packRepository,
            configuration: spaceConfig,
            initialCharacterIDs: preferences.activeDesktopCharacterIDs
        )

        desktopStage.companionMode = preferences.macPilotCompanionMode
        receiver = MacPilotActivityReceiver { [weak self] frame in
            self?.desktopStage.receiveCompanion(frame)
        }
        receiver?.start()
        service.onUpdate = { [weak self] frame in
            guard let self else { return }
            self.handleTelemetryUpdate(frame)
        }
        handleTelemetryUpdate(self.telemetryFrame)
        service.start(intervalSeconds: preferences.menuBar.updateIntervalSeconds)
    }

    public var primaryPack: LoadedCharacterPack {
        packRepository.pack(id: preferences.primaryCharacterID)
            ?? availablePacks.first
            ?? CharacterPackRepository.makeBuiltInFallbackPacks()[0]
    }

    public func reloadCharacterPacks() {
        packRepository.reload()
        availablePacks = packRepository.allPacks
        desktopStage.reloadPacks()
        onMenuBarNeedsRefresh?()
    }

    public func selectPrimaryCharacter(_ id: String) {
        preferences.primaryCharacterID = id
        if !preferences.activeDesktopCharacterIDs.contains(id) {
            preferences.activeDesktopCharacterIDs.append(id)
            desktopStage.setActiveCharacters(preferences.activeDesktopCharacterIDs)
        }
        preferences.save()
        onMenuBarNeedsRefresh?()
    }

    public func toggleDesktopCharacter(_ id: String) {
        desktopStage.toggleCharacter(id)
        preferences.activeDesktopCharacterIDs = desktopStage.activeCharacterIDs
        if !preferences.activeDesktopCharacterIDs.contains(preferences.primaryCharacterID),
           let first = preferences.activeDesktopCharacterIDs.first {
            preferences.primaryCharacterID = first
        }
        preferences.save()
        onMenuBarNeedsRefresh?()
    }

    public func spawnExtraFriend(characterID: String? = nil) {
        guard desktopStage.allowsManualAntics else { return }
        _ = desktopStage.spawnExtraFriend(characterID: characterID)
        preferences.desktopEnabled = desktopStage.spaceConfiguration.isEnabled
        preferences.activeDesktopCharacterIDs = desktopStage.activeCharacterIDs
        preferences.save()
    }

    public func dismissDesktopInstance(_ instanceID: String) {
        desktopStage.dismissInstance(instanceID)
        preferences.activeDesktopCharacterIDs = desktopStage.activeCharacterIDs
        preferences.save()
    }

    public func parachuteDropAll() {
        guard desktopStage.allowsManualAntics else { return }
        onRequestClosePopover?()
        if !preferences.desktopEnabled {
            setDesktopEnabled(true)
        }
        desktopStage.parachuteDropAll()
    }

    public func summonPupsToCenter() {
        parachuteDropAll()
    }

    public func setDesktopEnabled(_ enabled: Bool) {
        preferences.desktopEnabled = enabled
        syncDesktopConfiguration()
    }

    public func setFollowsAllSpaces(_ follows: Bool) {
        preferences.followsAllDesktopSpaces = follows
        syncDesktopConfiguration()
    }

    public func setFollowsFullScreen(_ follows: Bool) {
        preferences.followsFullScreenApps = follows
        syncDesktopConfiguration()
    }

    public func setCompanionMode(_ mode: MacPilotCompanionMode) {
        preferences.macPilotCompanionMode = mode
        preferences.save()
        desktopStage.companionMode = mode
    }

    public func setClickThrough(_ enabled: Bool) {
        preferences.clickThroughEnabled = enabled
        syncDesktopConfiguration()
    }

    public func setPupScale(_ scale: Double) {
        preferences.pupScale = scale
        syncDesktopConfiguration()
    }

    public func setPlayfulAnticsEnabled(_ enabled: Bool) {
        preferences.playfulAnticsEnabled = enabled
        if !enabled {
            desktopStage.returnAllCarriedAndStashedLoot()
        }
        syncDesktopConfiguration()
    }

    public func setTextLinePerchingEnabled(_ enabled: Bool) {
        preferences.textLinePerchingEnabled = enabled
        if enabled && !DesktopTextLineScanner.isAccessibilityTrusted {
            DesktopTextLineScanner.requestAccessibilityPermissionPrompt()
        }
        syncDesktopConfiguration()
    }

    public func setTextSnatchMischiefEnabled(_ enabled: Bool) {
        preferences.textSnatchMischiefEnabled = enabled
        if enabled && !DesktopTextLineScanner.isAccessibilityTrusted {
            DesktopTextLineScanner.requestAccessibilityPermissionPrompt()
        }
        syncDesktopConfiguration()
    }

    public func triggerTextTokenSnatch(instanceID: String? = nil) {
        guard desktopStage.allowsManualAntics else { return }
        onRequestClosePopover?()
        if !preferences.desktopEnabled {
            setDesktopEnabled(true)
        }
        refreshAccessibilityStatus()
        if !accessibilityGranted {
            requestAccessibilityPermissionPrompt()
            return
        }
        desktopStage.triggerTextTokenSnatch(instanceID: instanceID)
    }

    public func quitApplication() {
        NSApplication.shared.terminate(nil)
    }

    public var isAccessibilityTrusted: Bool {
        accessibilityGranted
    }

    public func refreshAccessibilityStatus() {
        let trustedNow = DesktopTextLineScanner.isAccessibilityTrusted
        if trustedNow != accessibilityGranted {
            accessibilityGranted = trustedNow
        }
    }

    public func requestAccessibilityPermissionPrompt() {
        onRequestClosePopover?()
        let trusted = DesktopTextLineScanner.resetStaleTCCAndRequestAccessibilityPrompt()
        accessibilityGranted = trusted
        if !trusted,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func triggerPropellerFlight(instanceID: String? = nil) {
        guard desktopStage.allowsManualAntics else { return }
        onRequestClosePopover?()
        if !preferences.desktopEnabled {
            setDesktopEnabled(true)
        }
        desktopStage.triggerPropellerFlight(instanceID: instanceID, snatchDesktopIcon: true)
    }

    public func triggerDockDig(instanceID: String? = nil) {
        guard desktopStage.allowsManualAntics else { return }
        if !preferences.desktopEnabled {
            setDesktopEnabled(true)
        }
        desktopStage.triggerDockMischief(instanceID: instanceID, preferPluck: false)
    }

    public func triggerDockPluck(instanceID: String? = nil) {
        guard desktopStage.allowsManualAntics else { return }
        if !preferences.desktopEnabled {
            setDesktopEnabled(true)
        }
        desktopStage.triggerDockMischief(instanceID: instanceID, preferPluck: true)
    }

    public func triggerCarryDesktopIcon(instanceID: String? = nil) {
        guard desktopStage.allowsManualAntics else { return }
        if !preferences.desktopEnabled {
            setDesktopEnabled(true)
        }
        desktopStage.triggerCarryDesktopIcon(instanceID: instanceID)
    }

    public func returnAllLoot() {
        desktopStage.returnAllCarriedAndStashedLoot()
    }

    public func updateMenuBarConfig(_ mutate: (inout MenuBarMetricsDisplayConfig) -> Void) {
        mutate(&preferences.menuBar)
        preferences.save()
        telemetryService.updateInterval(preferences.menuBar.updateIntervalSeconds)
        onMenuBarNeedsRefresh?()
    }

    public func setInvertRunnerSpeedUnderLoad(_ invert: Bool) {
        preferences.invertRunnerSpeedUnderLoad = invert
        preferences.save()
        telemetryService.configuration = PupVitalityConfiguration(
            feverCPUThreshold: preferences.feverCPUThreshold,
            feverMemoryThreshold: preferences.feverMemoryThreshold,
            invertRunnerSpeedUnderLoad: invert,
            sensitivity: 1.0
        )
        handleTelemetryUpdate(telemetryService.sampleNow())
    }

    public func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    public func requestOpenSettings() {
        onOpenSettingsRequested?()
    }

    public var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Non-fatal in ad-hoc signed local builds
        }
    }

    private func syncDesktopConfiguration() {
        preferences.save()
        desktopStage.applySpaceConfiguration(
            DesktopSpaceConfiguration(
                isEnabled: preferences.desktopEnabled,
                followsAllDesktopSpaces: preferences.followsAllDesktopSpaces,
                followsFullScreenApps: preferences.followsFullScreenApps,
                clickThroughEnabled: preferences.clickThroughEnabled,
                pupScale: preferences.pupScale,
                showsStatusBubbles: false,
                playfulAnticsEnabled: preferences.playfulAnticsEnabled,
                textLinePerchingEnabled: preferences.textLinePerchingEnabled,
                textSnatchMischiefEnabled: preferences.textSnatchMischiefEnabled
            )
        )
    }

    private func handleTelemetryUpdate(_ frame: TelemetryFrame) {
        self.telemetryFrame = frame
        let trustedNow = DesktopTextLineScanner.isAccessibilityTrusted
        if trustedNow != accessibilityGranted {
            accessibilityGranted = trustedNow
        }
        let desktopMode: DesktopActivityMode = switch frame.vital.mood {
        case .resting: .resting
        case .calm: .calm
        case .walking: .walking
        case .running: .running
        case .networkSprint: .networkSprint
        case .feverish: .feverish
        }
        let cadenceFPS = max(3.5, Double(frame.vital.menuBarRunnerSpeed) * 2.1)
        desktopStage.updateVitalInput(
            DesktopVitalInput(
                mode: desktopMode,
                feverLevel: frame.vital.feverLevel,
                networkPaceLevel: frame.vital.networkPaceLevel,
                moveSpeedPointsPerSec: frame.vital.desktopSpeedPointsPerSec,
                animationCadenceFPS: cadenceFPS,
                bubbleText: nil
            )
        )
        onMenuBarNeedsRefresh?()
    }
}

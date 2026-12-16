import Carbon.HIToolbox
import AppKit
import CoreGraphics
import Foundation
import PacePupPackKit

@MainActor
final class LivePupInstance {
    let instanceID: String
    let characterID: String
    var pack: LoadedCharacterPack
    let panel: PupCompanionPanel

    var position: CGPoint
    var velocity: CGVector = .zero
    var facingRight: Bool = true

    // Drag & pendulum physics
    var movement = PupBehaviorPlanner.MovementCooldown()
    var isDragging: Bool = false
    var dragSamples: [(time: TimeInterval, point: CGPoint)] = []
    var lastDragPoint: CGPoint = .zero
    var pendulumAngle: CGFloat = 0
    var pendulumAngularVelocity: CGFloat = 0

    // Spring landing squish
    var squishElapsed: Double = 0
    var squishDuration: Double = 0
    var squishAmplitude: CGFloat = 0.18

    // Autonomous organic routines
    var routine: PupRoutine
    var burstCooldown: Double = 0
    var bumpCooldown: Double = 0
    var windowPerchCheckTimer: Double = 14.0
    var perchedWindowID: Int?
    var perchedWindowLastMinX: CGFloat = 0
    var perchedWindowLastTopY: CGFloat = 0
    var perchedTextLine: PerchableTextLineSurface?
    var perchedTextLastMinX: CGFloat = 0
    var perchedTextLastTopY: CGFloat = 0
    var isUserDropFall: Bool = false
    var ignoredTextLineID: String?
    var ignoredTextLineTimer: Double = 0
    var parachuteCatchMaxNormalizedY: CGFloat = 0.88
    var perchRemaining: Double = 0

    func clearAllPerches() {
        perchedWindowID = nil
        perchedTextLine = nil
    }

    // Cursor curiosity, shyness, and orbit-dizzy tracking
    var cursorHoverElapsed: Double = 0
    var cursorLookDelay: Double = 0
    var shyCooldown: Double = 0
    var lastOrbitAngle: Double?
    var accumulatedOrbitRadians: Double = 0
    var dizzyCooldown: Double = 0

    // Animation cursors
    var currentAnimation: CharacterAnimationKind = .dangle
    var frameCursor: Double = 0
    var vitalPhase: Double = 0

    // Playful antics: propeller flight, Dock digging/plucking, and carried icons
    var anticsCooldown: Double = 7.0
    var wallClimbCooldown: Double = 6.0
    var propellerRotorAngle: CGFloat = 0
    var carriedLoot: CarriedLootItem?
    var carriedLootRemaining: Double = 0
    var pendingDockLoot: CarriedLootItem?
    var pendingDockSeamAnchor: CGPoint?
    var pendingLiveDockTile: LiveDockTile?
    var pendingRealDesktopItem: RealDesktopIconItem?
    var pendingTextToken: PluckableTextToken?

    init(
        instanceID: String,
        pack: LoadedCharacterPack,
        initialPosition: CGPoint,
        panelSize: CGSize,
        spritePoints: CGFloat,
        initialRoutine: PupRoutine
    ) {
        self.instanceID = instanceID
        self.characterID = pack.id
        self.pack = pack
        self.position = initialPosition
        self.routine = initialRoutine
        let rect = NSRect(origin: initialPosition, size: panelSize)
        self.panel = PupCompanionPanel(contentRect: rect)
        self.panel.title = "PacePup-\(instanceID)"
        self.panel.canvasView.spriteSizePoints = spritePoints
    }

    func triggerSquish(duration: Double = 0.34, amplitude: CGFloat = 0.18) {
        squishElapsed = 0
        squishDuration = duration
        squishAmplitude = amplitude
    }
}

@MainActor
public final class DesktopStageController {
    public static let maxLiveInstances = 16

    public var companionMode: MacPilotCompanionMode = .off {
        didSet { reactions = .init(); refreshCompanionPolicy() }
    }

    private var lease = CompanionLeaseReducer()
    private var reactions = PupBehaviorPlanner.Reactions()
    private var expiry: Task<Void, Never>?
    private var interactionGeneration: UInt64 = 0 {
        didSet {
            guard oldValue != interactionGeneration else { return }
            axTextScanner.invalidate()
            axTextScanner = BackgroundAXTextScanner()
        }
    }
    private var effectivePolicy = CompanionStagePolicy()
    private var local = (protected: false, overlay: false)
    private var nextSurfaceCheck: UInt64 = 0
    private var freshAfter: UInt64 = 0

    public var allowsManualAntics: Bool { effectivePolicy.allowsTextScanning }

    public func receiveCompanion(_ frame: CompanionFrame?) {
        let now = CompanionClock.now
        if let frame {
            guard frame.issuedMs >= freshAfter, lease.accept(frame, now: now) else { return }
        } else {
            lease.reset()
            reactions = .init()
        }
        expiry?.cancel()
        if let frame, frame.ttlMs > 0 {
            let remaining = frame.ttlMs - (now - frame.issuedMs)
            expiry = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(remaining))
                guard !Task.isCancelled else { return }
                self?.refreshCompanionPolicy()
            }
        }
        refreshCompanionPolicy()
    }

    private func refreshCompanionPolicy() {
        let now = CompanionClock.now
        if now >= nextSurfaceCheck {
            local = DesktopWindowScanner.localSurfaces()
            if !effectivePolicy.allowsTextScanning && !effectivePolicy.hidden {
                cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()
            }
            nextSurfaceCheck = now + 500
        }
        lease.expire(at: now)
        let primaryHeight = lease.frame == nil ? 0 : NSScreen.screens.first?.frame.height ?? 0
        let next = lease.policy(localProtected: local.protected || IsSecureEventInputEnabled(),
                                overlay: local.overlay, primaryHeight: primaryHeight)
        let enteringRestriction = effectivePolicy.allowsTextScanning && !next.allowsTextScanning
        let changed = effectivePolicy.transition(to: next, generation: &interactionGeneration)
        if changed {
            lootStage.yieldsToOverlay = next.yieldLevel
            RealDesktopAndDockBridge.shared.hidingSuspended = !next.allowsTextScanning
            if next.allowsTextScanning {
                for inst in instances.values { inst.panel.canvasView.showsCompanionBubble = false }
            } else {
                cachedWindows.removeAll()
                cachedTextLines.removeAll()
                if next.hidden {
                    for inst in instances.values { inst.panel.orderOut(nil) }
                }
                if enteringRestriction {
                    returnAllCarriedAndStashedLoot()
                    cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()
                }
                for inst in instances.values {
                    inst.clearAllPerches()
                    inst.velocity = .zero
                    inst.routine = .cozySit(remaining: 2)
                    if next.hidden {
                        inst.isDragging = false
                        renderReaction(inst, lead: false, now: now, reduced: true)
                    }
                }
            }
        }

        if !changed && next.allowsTextScanning && lease.frame == nil && reactions.pose == .calm { return }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        reactions.update(&lease, mode: companionMode, now: now, reduceMotion: reduced)
        if !next.allowsTextScanning || reactions.pose != .calm {
            for id in orderedInstanceIDs {
                guard let inst = instances[id], !inst.isDragging else { continue }
                if !next.hidden {
                    renderReaction(inst, lead: id == orderedInstanceIDs.first, now: now, reduced: reduced)
                }
                present(inst)
            }
        } else if changed {
            for inst in instances.values { present(inst) }
        }
        if changed { refreshAllPanelHitMasks(atScreenPoint: NSEvent.mouseLocation) }
    }

    private func renderReaction(_ inst: LivePupInstance, lead: Bool, now: UInt64, reduced: Bool) {
        var transform = PupPoseTransform()
        let pose = lead ? reactions.pose : .calm
        var animation: CharacterAnimationKind = .sit
        switch pose {
        case .calm: break
        case .working: animation = .idle
        case .waiting: transform.rotationDegrees = -8
        case .watching: transform.rotationDegrees = 5
        case .cautious: animation = .fever
        case .celebrating: animation = .happy
        case .startled: animation = .dangle
        case .lying: transform.scaleY = 0.64
        }
        if lead, !reduced, let start = reactions.hopStarted, now - start < 420 {
            transform.hopOffsetY = 10 * sin(.pi * Double(now - start) / 420)
        }
        let canvas = inst.panel.canvasView
        canvas.showsCompanionBubble = lead && reactions.showsBubble
        transform.accentHex = inst.pack.manifest.palette.accentHex
        guard inst.currentAnimation != animation || canvas.poseTransform != transform ||
                canvas.carriedLootVisual != nil else { return }
        inst.currentAnimation = animation
        inst.frameCursor = 0
        renderInstanceFrame(inst, transform: transform)
    }

    private func present(_ inst: LivePupInstance) {
        var safe = true
        if !effectivePolicy.hidden && !effectivePolicy.allowsTextScanning && !inst.isDragging {
            let panel = CGRect(origin: inst.position, size: inst.panel.frame.size)
            let displays = cachedPlayfields.map(\.walkableFrame)
            if let target = CompanionAvoidance.placement(panel: panel, displays: displays, avoid: effectivePolicy.avoid) {
                if target != panel {
                    // When targets keep moving, stay hidden instead of chasing them.
                    guard inst.movement.allowMovement(now: CompanionClock.now) else {
                        inst.panel.orderOut(nil)
                        return
                    }
                    if !CompanionAvoidance.safePath(from: panel, to: target, displays: displays, avoid: effectivePolicy.avoid) {
                        inst.panel.orderOut(nil)
                    }
                    inst.position = target.origin
                    inst.panel.setFrameOrigin(target.origin)
                }
            } else {
                safe = false
            }
        }
        inst.panel.present(enabled: spaceConfiguration.isEnabled, policy: effectivePolicy, safe: safe)
    }

    private func acceptsScan(_ generation: UInt64) -> Bool {
        spaceConfiguration.isEnabled && spaceConfiguration.textLinePerchingEnabled &&
            effectivePolicy.acceptsScan(generation, current: interactionGeneration)
    }

    private let packRepository: CharacterPackRepository
    private var instances: [String: LivePupInstance] = [:]
    private var orderedInstanceIDs: [String] = []
    private var nextInstanceSerial: Int = 1

    private var tickTimer: Timer?
    private var lastTickTime: TimeInterval = ProcessInfo.processInfo.systemUptime
    private var rng = SystemRandomNumberGenerator()

    private var cachedPlayfields: [ResolvedScreenPlayfield] = []
    private var cachedDockRects: [CGRect] = []
    private var playfieldScanCooldown: Double = 0
    private var cachedWindows: [PerchableWindowSurface] = []
    private var windowScanCooldown: Double = 0.8
    private var axTextScanner = BackgroundAXTextScanner()
    private var cachedTextLines: [PerchableTextLineSurface] = []
    private var textLineScanCooldown: Double = 0.15
    private var isTextLineScanInFlight: Bool = false
    private var activeTextTrackCooldown: Double = 0.065
    private var isActiveTextTrackInFlight: Bool = false

    private let lootCatalog = DockAndDesktopLootCatalog()
    private let lootStage = DesktopLootStageManager()

    public private(set) var spaceConfiguration: DesktopSpaceConfiguration
    public private(set) var latestVitalInput: DesktopVitalInput = .init()
    public var onPetInteraction: ((String) -> Void)?
    /// Parameters: `(instanceID, characterID)`
    public var contextMenuBuilder: ((String, String) -> NSMenu?)?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?

    public init(
        packRepository: CharacterPackRepository,
        configuration: DesktopSpaceConfiguration = .init(),
        initialCharacterIDs: [String] = ["boksili", "leo", "pipo", "momo"]
    ) {
        self.packRepository = packRepository
        self.spaceConfiguration = configuration
        _ = RealDesktopAndDockBridge.shared
        self.cachedDockRects = DockAndScreenLayout.liveDockRectsInAppKit()
        self.cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()
        self.lootStage.onItemFinishedReturning = { item in
            if item.kind == .dockApp {
                RealDesktopAndDockBridge.shared.restorePluckedDockTilesIfAny()
            }
        }
        installSystemObservers()
        installMouseHitTestMonitors()
        refreshCompanionPolicy()
        setActiveCharacters(initialCharacterIDs)
        updateTickLoopState()
    }

    /// Unique character IDs currently present on the desktop.
    public var activeCharacterIDs: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for instID in orderedInstanceIDs {
            if let charID = instances[instID]?.characterID, seen.insert(charID).inserted {
                result.append(charID)
            }
        }
        return result
    }

    public var liveInstanceCount: Int {
        orderedInstanceIDs.count
    }

    public var hasActiveLootOrMasks: Bool {
        if lootStage.hasActiveTextMasks || !lootStage.stashedEntries.isEmpty {
            return true
        }
        return orderedInstanceIDs.contains { instances[$0]?.carriedLoot != nil }
    }

    public struct PanelDiagnostic: Codable, Sendable, Equatable {
        public var instanceID: String
        public var characterID: String
        public var windowNumber: Int
        public var frameOriginX: Double
        public var frameOriginY: Double
        public var width: Double
        public var height: Double
        public var isVisible: Bool
        public var windowLevel: Int
        public var canJoinAllSpaces: Bool
        public var fullScreenAuxiliary: Bool
        public var ignoresMouseEvents: Bool
        public var dockPlacement: String
        public var dockAutoHidden: Bool
    }

    public func panelDiagnostics() -> [PanelDiagnostic] {
        let playfields = cachedPlayfields.isEmpty ? DockAndScreenLayout.allResolvedPlayfields() : cachedPlayfields
        return orderedInstanceIDs.compactMap { instID in
            guard let inst = instances[instID] else { return nil }
            let p = inst.panel
            let pf = DockAndScreenLayout.playfield(
                containing: CGPoint(x: p.frame.midX, y: p.frame.midY),
                from: playfields
            )
            return PanelDiagnostic(
                instanceID: inst.instanceID,
                characterID: inst.characterID,
                windowNumber: p.windowNumber,
                frameOriginX: p.frame.origin.x,
                frameOriginY: p.frame.origin.y,
                width: p.frame.size.width,
                height: p.frame.size.height,
                isVisible: p.isVisible,
                windowLevel: p.level.rawValue,
                canJoinAllSpaces: p.collectionBehavior.contains(.canJoinAllSpaces),
                fullScreenAuxiliary: p.collectionBehavior.contains(.fullScreenAuxiliary),
                ignoresMouseEvents: p.ignoresMouseEvents,
                dockPlacement: pf.dockPlacement.rawValue,
                dockAutoHidden: pf.isDockAutoHidden
            )
        }
    }

    public func reloadPacks() {
        packRepository.reload()
        for instID in orderedInstanceIDs {
            if let inst = instances[instID],
               let refreshed = packRepository.pack(id: inst.characterID) {
                inst.pack = refreshed
                renderInstanceFrame(inst, transform: inst.panel.canvasView.poseTransform)
            }
        }
    }

    /// Synchronizes the baseline set of characters on screen. Newly added characters parachute in from the top!
    public func setActiveCharacters(_ characterIDs: [String]) {
        let normalized = characterIDs.isEmpty
            ? ["boksili"]
            : (Array(NSOrderedSet(array: characterIDs)) as? [String] ?? ["boksili"])

        // Remove any instances whose characterID is no longer in normalized
        for instID in orderedInstanceIDs {
            if let inst = instances[instID], !normalized.contains(inst.characterID) {
                inst.panel.orderOut(nil)
                instances.removeValue(forKey: instID)
            }
        }
        orderedInstanceIDs.removeAll { instances[$0] == nil }

        let existingCharIDs = Set(orderedInstanceIDs.compactMap { instances[$0]?.characterID })
        let toSpawn = normalized.filter { !existingCharIDs.contains($0) }

        let playfield = primaryActivePlayfield()
        let walkable = playfield.walkableFrame
        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)

        for (offset, charID) in toSpawn.enumerated() {
            let slotCount = max(1, toSpawn.count)
            let columnWidth = walkable.width / CGFloat(slotCount)
            let centerX = walkable.minX + columnWidth * (CGFloat(offset) + 0.5) - panelSize.width * 0.5
            let jitter = CGFloat.random(in: -24...24)
            let spawnX = min(
                walkable.maxX - panelSize.width - 8,
                max(walkable.minX + 8, centerX + jitter)
            )
            let spawnY = max(walkable.minY + 120, walkable.maxY - panelSize.height - 4)
            spawnInstance(
                characterID: charID,
                at: CGPoint(x: spawnX, y: spawnY),
                releaseDelay: Double(offset) * 0.32
            )
        }

        for instID in orderedInstanceIDs {
            if let inst = instances[instID] {
                inst.panel.applySpaceConfiguration(spaceConfiguration)
                present(inst)
            }
        }
        updateTickLoopState()
    }

    /// Spawns an additional friend parachuting down from a random X at the top of the active screen (up to 16).
    @discardableResult
    public func spawnExtraFriend(characterID: String? = nil) -> String? {
        guard effectivePolicy.allowsTextScanning else { return nil }
        guard orderedInstanceIDs.count < Self.maxLiveInstances else { return nil }
        let allPacks = packRepository.allPacks
        guard !allPacks.isEmpty else { return nil }

        let chosenID: String
        if let requested = characterID, packRepository.pack(id: requested) != nil {
            chosenID = requested
        } else {
            chosenID = allPacks.randomElement()?.id ?? "boksili"
        }

        let walkable = primaryActivePlayfield().walkableFrame
        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
        let minX = walkable.minX + 20
        let maxX = max(minX + 1, walkable.maxX - panelSize.width - 20)
        let spawnX = CGFloat.random(in: minX...maxX)
        let spawnY = max(walkable.minY + 140, walkable.maxY - panelSize.height - 4)

        if !spaceConfiguration.isEnabled {
            spaceConfiguration.isEnabled = true
        }
        return spawnInstance(
            characterID: chosenID,
            at: CGPoint(x: spawnX, y: spawnY),
            releaseDelay: 0.05
        )
    }

    /// Dismisses one specific pup instance ("이 친구 보내기") if more than one pup is active.
    public func dismissInstance(_ instanceID: String) {
        guard orderedInstanceIDs.count > 1,
              let inst = instances.removeValue(forKey: instanceID) else { return }
        inst.panel.orderOut(nil)
        orderedInstanceIDs.removeAll { $0 == instanceID }
        updateTickLoopState()
    }

    /// Lifts all active pups to the top of their screen so they parachute down onto visible editor code shelves or floor!
    public func parachuteDropAll() {
        guard effectivePolicy.allowsTextScanning else { return }
        let walkable = primaryActivePlayfield().walkableFrame
        let (panelSize, spritePts) = panelDimensions(for: spaceConfiguration.pupScale)
        let count = max(1, orderedInstanceIDs.count)
        let columnWidth = walkable.width / CGFloat(count)

        let candidateShelves = cachedTextLines.filter {
            $0.isBlockTopShelf && !$0.isNearActiveCaret && $0.appKitFrame.width >= max(96.0, spritePts * 1.15)
        }

        for (idx, instID) in orderedInstanceIDs.enumerated() {
            guard let inst = instances[instID] else { continue }
            inst.clearAllPerches()
            inst.isUserDropFall = false
            inst.ignoredTextLineID = nil
            inst.velocity = .zero

            var targetOriginX: CGFloat
            if !candidateShelves.isEmpty {
                // Aim the parachute directly above actual visible code lines (instead of Xcode's empty right margin!)
                let chosenShelf = candidateShelves[idx % candidateShelves.count]
                let minCenter = chosenShelf.minX + 28
                let maxCenter = max(minCenter + 1, chosenShelf.maxX - 28)
                let chosenCenter = CGFloat.random(in: minCenter...maxCenter)
                targetOriginX = chosenCenter - panelSize.width * 0.5
                let shelfNormY = (chosenShelf.topY - walkable.minY) / max(1, walkable.height)
                inst.parachuteCatchMaxNormalizedY = min(0.98, max(0.24, shelfNormY + 0.08))
            } else {
                inst.parachuteCatchMaxNormalizedY = max(0.24, 0.96 - CGFloat(idx % 4) * 0.22)
                let colCenter = walkable.minX + columnWidth * (CGFloat(idx) + 0.5) - panelSize.width * 0.5
                targetOriginX = colCenter + CGFloat.random(in: -18...18)
            }

            let x = min(
                walkable.maxX - panelSize.width - 8,
                max(walkable.minX + 8, targetOriginX)
            )
            let y = max(walkable.minY + 160, walkable.maxY - panelSize.height - 4)
            inst.position = CGPoint(x: x, y: y)
            inst.routine = .parachuteDrop(
                releaseDelay: Double(idx) * 0.24,
                deployProgress: 0.35,
                swaySeed: Double.random(in: 0...(2 * .pi))
            )
            inst.panel.setFrameOrigin(inst.position)
            present(inst)
        }

        // If `cachedTextLines` wasn't populated yet on this Space, scan immediately and steer top-descending pups over real code lines!
        if candidateShelves.isEmpty && spaceConfiguration.textLinePerchingEnabled {
            let primaryHeight = NSScreen.screens.first?.frame.height ?? walkable.height
            let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let selfPID = ProcessInfo.processInfo.processIdentifier
            let generation = interactionGeneration
            let scanner = axTextScanner
            Task { [weak self] in
                let fresh = await scanner.scanVisibleTextLines(
                    excludingPID: selfPID,
                    frontmostPID: frontmostPID,
                    primaryScreenHeight: primaryHeight,
                    walkableFrame: walkable,
                    pupSize: spritePts
                )
                await MainActor.run { [weak self] in
                    guard let self, self.acceptsScan(generation), !fresh.isEmpty else { return }
                    self.cachedTextLines = fresh
                    let shelves = fresh.filter {
                        $0.isBlockTopShelf && !$0.isNearActiveCaret && $0.appKitFrame.width >= max(96.0, spritePts * 1.15)
                    }
                    guard !shelves.isEmpty else { return }
                    for (idx, instID) in self.orderedInstanceIDs.enumerated() {
                        guard let inst = self.instances[instID],
                              case .parachuteDrop = inst.routine,
                              inst.position.y > walkable.maxY - panelSize.height - 140 else { continue }
                        let shelf = shelves[idx % shelves.count]
                        let minC = shelf.minX + 28
                        let maxC = max(minC + 1, shelf.maxX - 28)
                        let newX = min(
                            walkable.maxX - panelSize.width - 8,
                            max(walkable.minX + 8, CGFloat.random(in: minC...maxC) - panelSize.width * 0.5)
                        )
                        inst.position.x = newX
                        let shelfNormY = (shelf.topY - walkable.minY) / max(1, walkable.height)
                        inst.parachuteCatchMaxNormalizedY = min(0.98, max(0.24, shelfNormY + 0.08))
                        inst.panel.setFrameOrigin(inst.position)
                    }
                }
            }
        } else {
            requestImmediateTextLineScan()
        }
    }

    @discardableResult
    private func spawnInstance(
        characterID: String,
        at origin: CGPoint,
        releaseDelay: Double
    ) -> String? {
        guard let pack = packRepository.pack(id: characterID) else { return nil }
        let (panelSize, spritePts) = panelDimensions(for: spaceConfiguration.pupScale)
        let instID = "\(characterID)-\(nextInstanceSerial)"
        nextInstanceSerial += 1

        let initialRoutine: PupRoutine = !effectivePolicy.allowsTextScanning ? .cozySit(remaining: 2) : .parachuteDrop(
            releaseDelay: releaseDelay,
            deployProgress: 0.35,
            swaySeed: Double.random(in: 0...(2 * .pi))
        )
        let instance = LivePupInstance(
            instanceID: instID,
            pack: pack,
            initialPosition: origin,
            panelSize: panelSize,
            spritePoints: spritePts,
            initialRoutine: initialRoutine
        )
        instance.facingRight = Bool.random()
        instance.vitalPhase = Double.random(in: 0...10)
        instance.windowPerchCheckTimer = Double.random(in: 3.0...8.5)
        instance.anticsCooldown = Double.random(in: 3.5...9.5)
        instance.parachuteCatchMaxNormalizedY = CGFloat.random(in: 0.32...0.95)
        requestImmediateTextLineScan()
        wireMouseHandlers(for: instance)
        instance.panel.applySpaceConfiguration(spaceConfiguration)
        renderInstanceFrame(
            instance,
            transform: PupPoseTransform(
                showsParachute: effectivePolicy.allowsTextScanning && releaseDelay <= 0.05,
                parachuteDeployProgress: 0.5,
                accentHex: pack.manifest.palette.accentHex
            )
        )
        present(instance)
        instances[instID] = instance
        orderedInstanceIDs.append(instID)
        updateTickLoopState()
        return instID
    }

    public func toggleCharacter(_ characterID: String) {
        let present = activeCharacterIDs.contains(characterID)
        if present {
            guard activeCharacterIDs.count > 1 else { return }
            setActiveCharacters(activeCharacterIDs.filter { $0 != characterID })
        } else {
            setActiveCharacters(activeCharacterIDs + [characterID])
        }
    }

    public func applySpaceConfiguration(_ config: DesktopSpaceConfiguration) {
        interactionGeneration += 1
        self.spaceConfiguration = config
        if !config.textLinePerchingEnabled {
            cachedTextLines.removeAll()
        } else {
            requestImmediateTextLineScan()
        }
        if !config.textSnatchMischiefEnabled {
            recallAllPluckedTextTokens(instantUnmask: true)
        }
        let (panelSize, spritePts) = panelDimensions(for: config.pupScale)
        cachedDockRects = DockAndScreenLayout.liveDockRectsInAppKit()
        cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()

        for instID in orderedInstanceIDs {
            guard let inst = instances[instID] else { continue }
            if !config.textLinePerchingEnabled {
                inst.perchedTextLine = nil
            }
            let pf = DockAndScreenLayout.playfield(containing: inst.position, from: cachedPlayfields)
            let bounds = pf.walkableFrame
            let floorY = bounds.minY - PupCanvasView.bottomPadding

            inst.panel.canvasView.spriteSizePoints = spritePts
            inst.position.x = min(max(bounds.minX, inst.position.x), max(bounds.minX, bounds.maxX - panelSize.width))
            inst.position.y = max(floorY, min(inst.position.y, bounds.maxY - panelSize.height))
            inst.panel.setFrame(NSRect(origin: inst.position, size: panelSize), display: true)
            inst.panel.applySpaceConfiguration(config)
            renderInstanceFrame(inst, transform: inst.panel.canvasView.poseTransform)
            present(inst)
        }
        lootStage.applySpaceConfiguration(config)
        refreshAllPanelHitMasks(atScreenPoint: NSEvent.mouseLocation)
        updateTickLoopState()
    }

    public func updateVitalInput(_ input: DesktopVitalInput) {
        let prevMode = latestVitalInput.mode
        latestVitalInput = input
        guard effectivePolicy.allowsTextScanning else { return }

        if input.mode != prevMode {
            for instID in orderedInstanceIDs {
                guard let inst = instances[instID], !inst.isDragging else { continue }
                switch inst.routine {
                case .parachuteDrop, .propellerFlight, .wallClimb, .wallPeek, .wallSlide, .digDock, .pluckDockIcon, .approachDockSlot, .approachTextToken, .pluckTextToken:
                    continue
                default:
                    break
                }
                if input.mode == .feverish {
                    if case .cozySit = inst.routine {
                        inst.routine = .feverRest(remaining: Double.random(in: 2.6...4.6))
                    }
                } else if input.mode == .networkSprint, inst.burstCooldown <= 0 {
                    if case .cozySit(let rem) = inst.routine, rem > 1.2 {
                        inst.routine = .cozySit(remaining: 0.25)
                    }
                }
            }
        }
    }

    public func summonAllToCenter(greeting: String? = nil) {
        parachuteDropAll()
    }

    // MARK: - Playful Antics Manual & Autonomous Triggers

    /// Launches one pup (or a random active pup) on an aerial propeller flight, flying directly to a real `~/Desktop` icon if available!
    public func triggerPropellerFlight(instanceID: String? = nil, snatchDesktopIcon: Bool = true) {
        guard effectivePolicy.allowsTextScanning else { return }
        guard let inst = pickTargetInstance(preferredID: instanceID) else { return }
        let pf = DockAndScreenLayout.playfield(
            containing: inst.position,
            from: cachedPlayfields.isEmpty ? DockAndScreenLayout.allResolvedPlayfields() : cachedPlayfields
        )
        let walkable = pf.walkableFrame
        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
        let minX = walkable.minX + 16
        let maxX = max(minX + 10, walkable.maxX - panelSize.width - 16)
        let minY = walkable.minY + 90
        let maxY = max(minY + 20, walkable.maxY - panelSize.height - 16)

        var goalX = CGFloat.random(in: minX...maxX)
        var goalY = CGFloat.random(in: minY...maxY)
        var willSnatch = false

        if snatchDesktopIcon && inst.carriedLoot == nil {
            if let realTarget = lootCatalog.pickRealDesktopFileTarget(rng: &rng) {
                inst.pendingRealDesktopItem = realTarget.desktopItem
                inst.pendingDockLoot = realTarget.loot
                goalX = min(max(minX, realTarget.desktopItem.appKitPosition.x - panelSize.width * 0.5), maxX)
                goalY = min(max(walkable.minY + 12, realTarget.desktopItem.appKitPosition.y - panelSize.height * 0.38), maxY)
                willSnatch = true
            } else if !lootStage.stashedEntries.isEmpty, let stashed = lootStage.stashedEntries.first {
                goalX = min(max(minX, stashed.position.x - 24), maxX)
                goalY = min(max(walkable.minY + 12, stashed.position.y), maxY)
                willSnatch = true
            }
        }

        inst.clearAllPerches()
        inst.velocity = .zero
        inst.routine = .propellerFlight(
            elapsed: 0,
            totalDuration: Double.random(in: 5.8...8.4),
            targetX: goalX,
            targetY: goalY,
            snatchesDesktopIcon: willSnatch,
            didSnatch: false
        )
        inst.anticsCooldown = 14.0
    }

    /// Walks/climbs one pup (never teleports!) directly to a live `AXUIElement` Dock icon coordinate to dig or pluck it!
    public func triggerDockMischief(instanceID: String? = nil, preferPluck: Bool? = nil) {
        guard effectivePolicy.allowsTextScanning else { return }
        guard let inst = pickTargetInstance(preferredID: instanceID) else { return }
        if cachedPlayfields.isEmpty {
            cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()
        }
        let pf = DockAndScreenLayout.playfield(containing: inst.position, from: cachedPlayfields)
        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
        let doPluck = preferPluck ?? Bool.random()

        guard let liveTarget = lootCatalog.pickLiveDockTarget(
            playfield: pf,
            panelSize: panelSize,
            preferPluckableNonRunning: doPluck,
            rng: &rng
        ) else {
            return
        }

        if let existing = inst.carriedLoot {
            stashPupCarriedLoot(inst, item: existing)
        }

        inst.clearAllPerches()
        inst.velocity = .zero
        inst.pendingLiveDockTile = liveTarget.tile
        inst.pendingDockSeamAnchor = liveTarget.slot.dockSeamAnchor
        inst.pendingDockLoot = doPluck
            ? liveTarget.loot
            : lootCatalog.pickDugUpDockPrize(
                playfield: pf,
                panelSize: panelSize,
                dockReturnAnchor: liveTarget.slot.dockSeamAnchor,
                rng: &rng
            )

        // Physically run/climb to the exact Dock tile coordinate first!
        inst.routine = .approachDockSlot(
            targetX: liveTarget.slot.pupOrigin.x,
            targetY: liveTarget.slot.pupOrigin.y,
            dockEdge: liveTarget.slot.dockEdge,
            preferPluck: doPluck
        )
        inst.anticsCooldown = 15.0
    }

    /// Sends a pup to fly up to a real `~/Desktop` file (`bla`, etc.), pick it up off the wallpaper, and haul it away!
    public func triggerCarryDesktopIcon(instanceID: String? = nil) {
        guard effectivePolicy.allowsTextScanning else { return }
        guard let inst = pickTargetInstance(preferredID: instanceID) else { return }
        if let existing = inst.carriedLoot {
            stashPupCarriedLoot(inst, item: existing)
        }
        // Fly directly to the real Desktop icon (`bla`) to grab it physically from its actual wallpaper spot!
        if lootCatalog.pickRealDesktopFileTarget(rng: &rng) != nil {
            triggerPropellerFlight(instanceID: inst.instanceID, snatchDesktopIcon: true)
            return
        }
        // If `~/Desktop` currently has zero visible files, go pluck a real Dock icon onto its back instead!
        triggerDockMischief(instanceID: inst.instanceID, preferPluck: true)
    }

    /// Sends a pup to pluck a visible word/token non-destructively from an active editor (`Xcode`, `Notes`, `TextEdit`)!
    /// If perched on a text line, tugs a word right out of that line; otherwise flies up via propeller to swoop a word!
    public func triggerTextTokenSnatch(instanceID: String? = nil) {
        guard effectivePolicy.allowsTextScanning else { return }
        guard let inst = pickTargetInstance(preferredID: instanceID) else { return }
        if let existing = inst.carriedLoot {
            stashPupCarriedLoot(inst, item: existing)
        }
        scheduleTextTokenPluck(
            for: inst,
            mustStayOnCurrentLine: false,
            avoidNearCaret: false
        )
    }

    /// Restores all moved/hidden real Desktop files, Finder arrangement, plucked Dock tiles, and masked text tokens immediately.
    public func returnAllCarriedAndStashedLoot() {
        for instID in orderedInstanceIDs {
            guard let inst = instances[instID] else { continue }
            inst.carriedLoot = nil
            inst.carriedLootRemaining = 0
            inst.pendingDockLoot = nil
            inst.pendingLiveDockTile = nil
            inst.pendingRealDesktopItem = nil
            inst.pendingTextToken = nil
        }
        lootStage.clearAll()
        RealDesktopAndDockBridge.shared.restoreAllRealMischief(relaunchDockIfNeeded: true)
    }

    /// Recalls any non-destructively plucked editor text tokens. When `instantUnmask` is true (e.g. on user `keyDown` or `scrollWheel`),
    /// removes the editor gap mask in 0.00s so typing/scrolling is never obscured for even a single frame.
    public func recallAllPluckedTextTokens(instantUnmask: Bool) {
        if instantUnmask {
            lootStage.clearAllTextMasks()
        }
        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
        for instID in orderedInstanceIDs {
            guard let inst = instances[instID] else { continue }
            inst.pendingTextToken = nil
            if inst.pendingDockLoot?.kind == .textToken {
                inst.pendingDockLoot = nil
            }
            if let carried = inst.carriedLoot, carried.kind == .textToken {
                inst.carriedLoot = nil
                inst.carriedLootRemaining = 0
                if !instantUnmask {
                    let origin = CGPoint(
                        x: inst.position.x + panelSize.width * 0.5 - 41,
                        y: max(16, inst.position.y + 18)
                    )
                    lootStage.returnTextTokenToOrigin(carried, from: origin, spaceConfig: spaceConfiguration)
                }
            }
        }
    }

    private func pickTargetInstance(preferredID: String?) -> LivePupInstance? {
        if let id = preferredID, let found = instances[id] {
            return found
        }
        if let randomID = orderedInstanceIDs.randomElement(), let found = instances[randomID] {
            return found
        }
        return orderedInstanceIDs.first.flatMap { instances[$0] }
    }

    private func stashPupCarriedLoot(_ inst: LivePupInstance, item: CarriedLootItem) {
        inst.carriedLoot = nil
        inst.carriedLootRemaining = 0
        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
        let dir: CGFloat = inst.facingRight ? 1.0 : -1.0
        let dropCenterPt = CGPoint(
            x: inst.position.x + panelSize.width * 0.5 + dir * 26,
            y: max(inst.position.y + 42, 72)
        )

        // 1. Real `~/Desktop` file (`bla`): unhide and physically move the real Finder icon to `dropCenterPt`!
        if item.kind == .realDesktopFile,
           let fullPath = item.realDesktopFilePath,
           let itemName = item.realDesktopFileName {
            RealDesktopAndDockBridge.shared.dropRealDesktopFile(
                fullPath: fullPath,
                itemName: itemName,
                atAppKitPoint: dropCenterPt
            )
            return
        }

        // 1.5 Non-destructive plucked editor word chip: fly immediately in a smooth parabolic arc right back into its code slot!
        if item.kind == .textToken {
            lootStage.returnTextTokenToOrigin(
                item,
                from: CGPoint(x: dropCenterPt.x - 41, y: max(16, inst.position.y + 14)),
                spaceConfig: spaceConfiguration
            )
            return
        }

        // 2. Plucked/dug Dock app or treasure: render clean floating icon prop (no Finder symlink shortcut arrow!)
        //    which automatically boings back to the Dock (and restores any plucked Dock tile) after 20s or on click.
        lootStage.stashLootOnDesktop(
            item,
            at: CGPoint(x: dropCenterPt.x - 41, y: max(16, inst.position.y + 4)),
            spaceConfig: spaceConfiguration
        )
    }

    // MARK: - 30 Hz Simulation Loop

    private func updateTickLoopState() {
        if spaceConfiguration.isEnabled && !orderedInstanceIDs.isEmpty {
            guard tickTimer == nil else { return }
            lastTickTime = ProcessInfo.processInfo.systemUptime
            let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stepSimulation()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
        } else {
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }

    private func stepSimulation() {
        refreshCompanionPolicy()
        guard spaceConfiguration.isEnabled, effectivePolicy.allowsTextScanning, reactions.pose == .calm else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.08, max(0.001, now - lastTickTime))
        lastTickTime = now

        let (panelSize, spritePts) = panelDimensions(for: spaceConfiguration.pupScale)

        // Refresh Dock geometry (bottom/left/right/auto-hide slide-out) every 0.45s
        playfieldScanCooldown -= dt
        if playfieldScanCooldown <= 0 || cachedPlayfields.isEmpty {
            playfieldScanCooldown = 0.45
            cachedDockRects = DockAndScreenLayout.liveDockRectsInAppKit()
            cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()
        }

        lootStage.step(dt: dt)

        // Refresh open window title bars every 2.8s
        windowScanCooldown -= dt
        if windowScanCooldown <= 0 {
            windowScanCooldown = 2.8
            let unionWalkable = cachedPlayfields.reduce(cachedPlayfields[0].walkableFrame) { $0.union($1.walkableFrame) }
            cachedWindows = DesktopWindowScanner.scanPerchableWindows(
                within: unionWalkable,
                pupWidth: spritePts
            )
        }

        // Background native `AXTextArea` / `AXTextField` text-line scan & 15 Hz active perch scroll/edit tracking
        scheduleBackgroundTextLineScanIfNeeded(dt: dt, spritePts: spritePts)
        scheduleActiveTextPerchTrackingIfNeeded(dt: dt, spritePts: spritePts)

        // True macOS HID idle seconds across mouse and keyboard (`~0` = kCGAnyInputEventType)
        let userIdleSeconds = Self.secondsSinceAnyUserHIDInput()
        let keyIdleSeconds = Self.secondsSinceLastKeyDown()
        let scrollIdleSeconds = Self.secondsSinceLastScrollWheel()
        let mouseScreenPt = NSEvent.mouseLocation

        // Zero-latency safety recall: the instant the user types a key or scrolls, unmask all editor words in 0.00s!
        if lootStage.hasActiveTextMasks && (keyIdleSeconds < 0.24 || scrollIdleSeconds < 0.24) {
            recallAllPluckedTextTokens(instantUnmask: true)
        }

        for instID in orderedInstanceIDs {
            guard let inst = instances[instID] else { continue }

            let pupMid = CGPoint(
                x: inst.position.x + panelSize.width * 0.5,
                y: inst.position.y + panelSize.height * 0.35
            )
            let playfield = DockAndScreenLayout.playfield(containing: pupMid, from: cachedPlayfields)
            let walkable = playfield.walkableFrame
            let mainFloorY = walkable.minY - PupCanvasView.bottomPadding
            let screenMinX = walkable.minX - PupCanvasView.horizontalPadding * 0.5
            let screenMaxX = max(screenMinX, walkable.maxX - panelSize.width + PupCanvasView.horizontalPadding * 0.5)
            let screenMaxY = max(mainFloorY + 40, walkable.maxY - panelSize.height + 8)

            inst.vitalPhase = (inst.vitalPhase + dt * (0.85 + latestVitalInput.feverLevel * 1.1))
                .truncatingRemainder(dividingBy: 1000.0)
            inst.burstCooldown = max(0, inst.burstCooldown - dt)
            inst.bumpCooldown = max(0, inst.bumpCooldown - dt)
            inst.shyCooldown = max(0, inst.shyCooldown - dt)
            inst.dizzyCooldown = max(0, inst.dizzyCooldown - dt)
            inst.anticsCooldown = max(0, inst.anticsCooldown - dt)
            inst.wallClimbCooldown = max(0, inst.wallClimbCooldown - dt)
            if inst.ignoredTextLineTimer > 0 {
                inst.ignoredTextLineTimer = max(0, inst.ignoredTextLineTimer - dt)
                if inst.ignoredTextLineTimer <= 0 {
                    inst.ignoredTextLineID = nil
                }
            }

            // Count down carried loot lifetime and stash gently onto desktop when finished carrying
            if let carried = inst.carriedLoot {
                inst.carriedLootRemaining -= dt
                let inAirOrSpecial: Bool = switch inst.routine {
                case .propellerFlight, .parachuteDrop, .digDock, .pluckDockIcon, .approachTextToken, .pluckTextToken:
                    true
                default:
                    inst.isDragging
                }
                if inst.carriedLootRemaining <= 0 && !inAirOrSpecial {
                    stashPupCarriedLoot(inst, item: carried)
                    inst.triggerSquish(duration: 0.24, amplitude: 0.13)
                }
            }

            var transform = PupPoseTransform(accentHex: inst.pack.manifest.palette.accentHex)

            if inst.squishDuration > 0 {
                inst.squishElapsed += dt
                if inst.squishElapsed >= inst.squishDuration {
                    inst.squishDuration = 0
                } else {
                    let s = PupBehaviorPlanner.squishScales(
                        progress: inst.squishElapsed / inst.squishDuration,
                        amplitude: inst.squishAmplitude
                    )
                    transform.scaleX = s.sx
                    transform.scaleY = s.sy
                }
            }

            // 1. Mouse Dragging
            if inst.isDragging {
                inst.currentAnimation = .dangle
                inst.frameCursor += dt * 4.2
                let swayTarget = sin(CGFloat(inst.vitalPhase) * 3.4) * 4.5
                inst.pendulumAngularVelocity += (swayTarget - inst.pendulumAngle) * 45.0 * CGFloat(dt)
                inst.pendulumAngularVelocity *= pow(0.04, CGFloat(dt))
                inst.pendulumAngle = max(-34, min(34, inst.pendulumAngle + inst.pendulumAngularVelocity * CGFloat(dt)))

                transform.rotationDegrees = inst.pendulumAngle
                transform.pivotsFromTop = true
                renderInstanceFrame(inst, transform: transform)
                continue
            } else if abs(inst.pendulumAngle) > 0.2 {
                inst.pendulumAngle *= pow(0.01, CGFloat(dt))
                if abs(inst.pendulumAngle) <= 0.2 { inst.pendulumAngle = 0 }
            }

            // 2. Parachute Descent Mode!
            if case .parachuteDrop(let releaseDelay, let deploy, let swaySeed) = inst.routine {
                if releaseDelay > 0 {
                    inst.routine = .parachuteDrop(
                        releaseDelay: releaseDelay - dt,
                        deployProgress: deploy,
                        swaySeed: swaySeed
                    )
                    continue
                }

                let nextDeploy = min(1.0, deploy + CGFloat(dt) * 3.4)
                let previousY = inst.position.y
                let descentSpeed: CGFloat = 82.0
                let swayPhase = inst.vitalPhase * 2.3 + swaySeed
                let breezeVx = CGFloat(cos(swayPhase)) * 34.0

                inst.position.y -= descentSpeed * CGFloat(dt)
                inst.position.x = min(max(screenMinX, inst.position.x + breezeVx * CGFloat(dt)), screenMaxX)
                inst.facingRight = breezeVx >= 0
                inst.currentAnimation = .dangle
                inst.frameCursor += dt * 3.0

                transform.showsParachute = true
                transform.parachuteDeployProgress = nextDeploy
                transform.rotationDegrees = CGFloat(sin(swayPhase)) * 9.5

                // Check landing on an open window title bar or native editor text line during parachute glide!
                var landedY: CGFloat?
                let midX = inst.position.x + panelSize.width * 0.5
                for surface in cachedWindows {
                    let perchY = surface.topY - PupCanvasView.bottomPadding - 2
                    if previousY >= perchY - 3,
                       inst.position.y <= perchY + 5,
                       midX >= surface.minX + 22,
                       midX <= surface.maxX - 22 {
                        inst.perchedTextLine = nil
                        inst.perchedWindowID = surface.id
                        inst.perchedWindowLastMinX = surface.minX
                        inst.perchedWindowLastTopY = surface.topY
                        inst.perchRemaining = Double.random(in: 14.0...26.0)
                        landedY = perchY
                        break
                    }
                }
                if landedY == nil,
                   let textPerchY = tryCatchTextLineSurface(
                    inst,
                    previousY: previousY,
                    currentY: inst.position.y,
                    panelSize: panelSize,
                    spritePts: spritePts,
                    walkable: walkable,
                    allowNonShelfLines: false,
                    maxNormalizedY: inst.parachuteCatchMaxNormalizedY
                   ) {
                    landedY = textPerchY
                }
                if landedY == nil && inst.position.y <= mainFloorY {
                    landedY = mainFloorY
                }

                if let finalY = landedY {
                    inst.position.y = finalY
                    inst.velocity = .zero
                    transform.showsParachute = false
                    transform.rotationDegrees = 0
                    inst.triggerSquish(duration: 0.36, amplitude: 0.20)
                    inst.routine = .playfulHop(elapsed: 0, totalDuration: 0.46, hops: 1, driftVelocityX: 0)
                } else {
                    inst.routine = .parachuteDrop(
                        releaseDelay: 0,
                        deployProgress: nextDeploy,
                        swaySeed: swaySeed
                    )
                }

                inst.panel.setFrameOrigin(inst.position)
                renderInstanceFrame(inst, transform: transform)
                continue
            }

            // 2.5 Propeller Aerial Flight (+ Mid-Air Desktop Icon Swoop!)
            if stepPropellerFlightIfNeeded(
                inst,
                dt: dt,
                panelSize: panelSize,
                mainFloorY: mainFloorY,
                screenMinX: screenMinX,
                screenMaxX: screenMaxX,
                screenMaxY: screenMaxY,
                transform: &transform
            ) {
                inst.panel.setFrameOrigin(inst.position)
                renderInstanceFrame(inst, transform: transform)
                continue
            }

            // 3. Resolve Active Support Floor (Dock / Screen Floor vs Open Window Title Bar vs Native Text Line)
            var activeFloorY = mainFloorY
            var activeMinX = screenMinX
            var activeMaxX = screenMaxX

            if let winID = inst.perchedWindowID {
                if let surface = cachedWindows.first(where: { $0.id == winID }) {
                    let dxWin = surface.minX - inst.perchedWindowLastMinX
                    let dyWin = surface.topY - inst.perchedWindowLastTopY
                    inst.position.x += dxWin
                    inst.position.y += dyWin
                    inst.perchedWindowLastMinX = surface.minX
                    inst.perchedWindowLastTopY = surface.topY

                    activeFloorY = surface.topY - PupCanvasView.bottomPadding - 2
                    activeMinX = max(screenMinX, surface.minX - 6)
                    activeMaxX = min(screenMaxX, surface.maxX - panelSize.width + 6)
                    inst.perchRemaining -= dt

                    if inst.perchRemaining <= 0 || activeMaxX < activeMinX {
                        inst.perchedWindowID = nil
                        if (inst.position.y - mainFloorY) > 150 {
                            inst.parachuteCatchMaxNormalizedY = 0.65
                            inst.routine = .parachuteDrop(
                                releaseDelay: 0,
                                deployProgress: 0.35,
                                swaySeed: Double.random(in: 0...(2 * .pi))
                            )
                            continue
                        } else {
                            inst.velocity = CGVector(dx: inst.facingRight ? 55 : -55, dy: 120)
                            activeFloorY = mainFloorY
                            activeMinX = screenMinX
                            activeMaxX = screenMaxX
                        }
                    }
                } else {
                    inst.perchedWindowID = nil
                }
            } else if let textSurface = inst.perchedTextLine {
                let dxLine = textSurface.minX - inst.perchedTextLastMinX
                let dyLine = textSurface.topY - inst.perchedTextLastTopY
                inst.position.x += dxLine
                inst.position.y += dyLine
                inst.perchedTextLastMinX = textSurface.minX
                inst.perchedTextLastTopY = textSurface.topY

                let pawHalf = min(max(12.0, spritePts * 0.20), textSurface.appKitFrame.width * 0.40)
                activeFloorY = textSurface.topY - PupCanvasView.bottomPadding - 2
                activeMinX = max(screenMinX, textSurface.minX + pawHalf - panelSize.width * 0.5)
                activeMaxX = min(screenMaxX, textSurface.maxX - pawHalf - panelSize.width * 0.5)
                inst.perchRemaining -= dt

                let pupCenterX = inst.position.x + panelSize.width * 0.5
                let slippedOffTextSpan = pupCenterX < (textSurface.minX - 10) || pupCenterX > (textSurface.maxX + 10)
                let activelyTypingNearPup = textSurface.isNearActiveCaret && keyIdleSeconds < 1.8

                if activelyTypingNearPup {
                    // Politely hop off the active caret line immediately when the user starts typing nearby!
                    inst.ignoredTextLineID = textSurface.id
                    inst.ignoredTextLineTimer = 2.4
                    inst.perchedTextLine = nil
                    inst.velocity = CGVector(dx: inst.facingRight ? 68 : -68, dy: 96)
                    activeFloorY = mainFloorY
                    activeMinX = screenMinX
                    activeMaxX = screenMaxX
                } else if slippedOffTextSpan || activeMaxX < activeMinX {
                    inst.ignoredTextLineID = textSurface.id
                    inst.ignoredTextLineTimer = 1.1
                    inst.perchedTextLine = nil
                    activeFloorY = mainFloorY
                    activeMinX = screenMinX
                    activeMaxX = screenMaxX
                } else if inst.perchRemaining <= 0 {
                    inst.ignoredTextLineID = textSurface.id
                    inst.ignoredTextLineTimer = 1.6
                    inst.perchedTextLine = nil
                    if (inst.position.y - mainFloorY) > 220 {
                        let currentNormY = max(0.18, (textSurface.topY - walkable.minY) / max(1, walkable.height) - 0.16)
                        inst.parachuteCatchMaxNormalizedY = currentNormY
                        inst.routine = .parachuteDrop(
                            releaseDelay: 0,
                            deployProgress: 0.35,
                            swaySeed: Double.random(in: 0...(2 * .pi))
                        )
                        continue
                    } else {
                        inst.velocity = CGVector(dx: inst.facingRight ? 58 : -58, dy: 108)
                        activeFloorY = mainFloorY
                        activeMinX = screenMinX
                        activeMaxX = screenMaxX
                    }
                }
            }

            // If auto-hidden Dock popped up above the pup's feet, lift the pup smoothly onto the Dock shelf!
            if inst.perchedWindowID == nil && inst.perchedTextLine == nil && inst.position.y < activeFloorY {
                inst.position.y = min(activeFloorY, inst.position.y + 260.0 * CGFloat(dt))
            }

            // 4. Wall Climb / Wall Peek / Ceiling Walk / Wall Slide
            if stepWallAndCeilingRoutinesIfNeeded(
                inst,
                dt: dt,
                floorY: mainFloorY,
                screenMinX: screenMinX,
                screenMaxX: screenMaxX,
                screenMaxY: screenMaxY,
                transform: &transform
            ) {
                inst.panel.setFrameOrigin(inst.position)
                renderInstanceFrame(inst, transform: transform)
                continue
            }

            // 5. Airborne Gravity / Toss -> Emergency Parachute only on very high free-falls (>= 420pt & fast descent)!
            if inst.position.y > activeFloorY + 1.5 || abs(inst.velocity.dy) > 1.0 {
                if inst.velocity.dy <= -480 && (inst.position.y - activeFloorY) >= 420 {
                    inst.velocity = .zero
                    inst.routine = .parachuteDrop(
                        releaseDelay: 0,
                        deployProgress: 0.35,
                        swaySeed: Double.random(in: 0...(2 * .pi))
                    )
                    continue
                }

                let previousY = inst.position.y
                inst.velocity.dy -= 1480.0 * dt
                inst.position.x += inst.velocity.dx * dt
                inst.position.y += inst.velocity.dy * dt
                inst.velocity.dx *= pow(0.35, dt)

                if inst.position.x <= screenMinX {
                    inst.position.x = screenMinX
                    inst.velocity.dx = abs(inst.velocity.dx) * 0.45
                    inst.facingRight = true
                } else if inst.position.x >= screenMaxX {
                    inst.position.x = screenMaxX
                    inst.velocity.dx = -abs(inst.velocity.dx) * 0.45
                    inst.facingRight = false
                }
                if inst.position.y >= screenMaxY {
                    inst.position.y = screenMaxY
                    inst.velocity.dy = -abs(inst.velocity.dy) * 0.25
                }

                if inst.perchedWindowID == nil && inst.perchedTextLine == nil && inst.velocity.dy < 0 {
                    let midX = inst.position.x + panelSize.width * 0.5
                    for surface in cachedWindows {
                        let perchY = surface.topY - PupCanvasView.bottomPadding - 2
                        if previousY >= perchY - 4,
                           inst.position.y <= perchY + 6,
                           midX >= surface.minX + 18,
                           midX <= surface.maxX - 18 {
                            inst.perchedWindowID = surface.id
                            inst.perchedWindowLastMinX = surface.minX
                            inst.perchedWindowLastTopY = surface.topY
                            inst.perchRemaining = Double.random(in: 14.0...28.0)
                            inst.isUserDropFall = false
                            activeFloorY = perchY
                            break
                        }
                    }
                    if inst.perchedWindowID == nil,
                       let textPerchY = tryCatchTextLineSurface(
                        inst,
                        previousY: previousY,
                        currentY: inst.position.y,
                        panelSize: panelSize,
                        spritePts: spritePts,
                        walkable: walkable,
                        allowNonShelfLines: inst.isUserDropFall,
                        maxNormalizedY: 1.0
                       ) {
                        activeFloorY = textPerchY
                        if let landedLine = inst.perchedTextLine {
                            let pawHalf = min(max(12.0, spritePts * 0.20), landedLine.appKitFrame.width * 0.40)
                            activeMinX = max(screenMinX, landedLine.minX + pawHalf - panelSize.width * 0.5)
                            activeMaxX = min(screenMaxX, landedLine.maxX - pawHalf - panelSize.width * 0.5)
                        }
                    }
                }

                if inst.position.y <= activeFloorY {
                    inst.position.y = activeFloorY
                    inst.isUserDropFall = false
                    let impactSpeed = abs(inst.velocity.dy)
                    if impactSpeed > 320 {
                        inst.velocity.dy = min(210, impactSpeed * 0.22)
                        inst.triggerSquish(duration: 0.36, amplitude: 0.20)
                    } else {
                        inst.velocity = .zero
                        inst.triggerSquish(duration: 0.30, amplitude: 0.14)
                        transitionToNextRoutine(
                            inst,
                            floorMinX: activeMinX,
                            floorMaxX: activeMaxX,
                            floorY: activeFloorY,
                            ceilingMaxY: screenMaxY
                        )
                    }
                } else {
                    transform.scaleX *= 0.96
                    transform.scaleY *= 1.05
                    transform.rotationDegrees = max(-22, min(22, -inst.velocity.dx * 0.03))
                }

                inst.currentAnimation = (inst.velocity.dy > 40) ? .happy : .dangle
                inst.frameCursor += dt * 5.5
                inst.panel.setFrameOrigin(inst.position)
                renderInstanceFrame(inst, transform: transform)
                continue
            }

            inst.position.y = activeFloorY
            inst.position.x = min(max(activeMinX, inst.position.x), activeMaxX)

            // 6. Spontaneous Window-Perch or Diagonal Editor Text-Line Leap!
            if inst.perchedWindowID == nil && inst.perchedTextLine == nil && latestVitalInput.mode != .feverish {
                inst.windowPerchCheckTimer -= dt
                if inst.windowPerchCheckTimer <= 0 {
                    inst.windowPerchCheckTimer = cachedTextLines.isEmpty
                        ? Double.random(in: 16.0...32.0)
                        : Double.random(in: 7.0...15.0)
                    let pupCenter = inst.position.x + panelSize.width * 0.5
                    if let targetWin = cachedWindows.first(where: {
                        pupCenter >= $0.minX + 20 && pupCenter <= $0.maxX - 20 && ($0.topY - mainFloorY) < 440
                    }), Double.random(in: 0...1) < 0.52 {
                        let climbDist = max(60, targetWin.topY - mainFloorY)
                        inst.velocity = CGVector(dx: 0, dy: sqrt(2.0 * 1480.0 * climbDist) + 80.0)
                        inst.triggerSquish(duration: 0.22, amplitude: 0.16)
                        inst.position.y += 3
                        continue
                    } else if spaceConfiguration.textLinePerchingEnabled,
                              keyIdleSeconds > 2.0 {
                        let reachableShelves = cachedTextLines.filter { line in
                            let elev = line.topY - mainFloorY
                            let clampedX = min(max(pupCenter, line.minX + 24), line.maxX - 24)
                            return line.isBlockTopShelf
                                && !line.isNearActiveCaret
                                && line.appKitFrame.width >= max(96.0, spritePts * 1.15)
                                && elev >= 42 && elev <= 430
                                && abs(clampedX - pupCenter) <= 380
                        }
                        if let targetLine = reachableShelves.randomElement(using: &rng),
                           Double.random(in: 0...1) < 0.68 {
                            let climbDist = max(48, targetLine.topY - mainFloorY)
                            let goalCenterX = min(max(pupCenter, targetLine.minX + 28), targetLine.maxX - 28)
                            let dxJump = goalCenterX - pupCenter
                            let peakH = climbDist + 36.0
                            let vy = sqrt(2.0 * 1480.0 * peakH)
                            let tDesc = sqrt(max(0.01, 2.0 * (peakH - climbDist) / 1480.0))
                            let tTotal = Double(vy / 1480.0 + tDesc)
                            // Compensate for horizontal air drag `velocity.dx *= pow(0.35, dt)` (`-ln(0.35) = 1.0498`)
                            let dragSpan = max(0.18, (1.0 - pow(0.35, tTotal)) / 1.0498)
                            let vx = max(-420.0, min(420.0, dxJump / CGFloat(dragSpan)))
                            if abs(dxJump) > 8 {
                                inst.facingRight = dxJump > 0
                            }
                            inst.velocity = CGVector(dx: vx, dy: vy)
                            inst.triggerSquish(duration: 0.22, amplitude: 0.16)
                            inst.position.y += 3
                            continue
                        }
                    }
                }
            }

            // 7. True AFK Nap (only after 5 full minutes of zero mouse/keyboard input!)
            if userIdleSeconds >= 300.0 && latestVitalInput.mode != .feverish {
                if inst.routine != .afkNap {
                    inst.routine = .afkNap
                }
            } else if inst.routine == .afkNap {
                inst.routine = .playfulHop(elapsed: 0, totalDuration: 0.48, hops: 1, driftVelocityX: 0)
                inst.triggerSquish(duration: 0.28, amplitude: 0.15)
            }

            // 8. Cursor Curiosity, Shy Scoot & Orbit-Dizzy
            updateCursorInteractions(
                inst,
                dt: dt,
                mousePt: mouseScreenPt,
                panelSize: panelSize,
                floorMinX: activeMinX,
                floorMaxX: activeMaxX
            )

            // 9. Step Grounded Organic Routine (+ opportunistic snatch of a nearby stashed desktop icon!)
            if inst.carriedLoot == nil && inst.anticsCooldown <= 0 && spaceConfiguration.playfulAnticsEnabled {
                let mouthProbe = CGPoint(x: inst.position.x + panelSize.width * 0.5, y: inst.position.y + 28)
                if let claimed = lootStage.claimNearestStashedLoot(near: mouthProbe, maxDistance: 52) {
                    inst.carriedLoot = claimed
                    inst.carriedLootRemaining = Double.random(in: 10.0...16.0)
                    inst.anticsCooldown = 12.0
                    inst.triggerSquish(duration: 0.24, amplitude: 0.16)
                }
            }

            stepGroundedRoutine(
                inst,
                dt: dt,
                floorMinX: activeMinX,
                floorMaxX: activeMaxX,
                floorY: activeFloorY,
                ceilingMaxY: screenMaxY,
                transform: &transform
            )

            inst.panel.setFrameOrigin(inst.position)
            renderInstanceFrame(inst, transform: transform)
        }

        // 10. Multi-Pup Social Nose-Boop Bumps!
        resolveMultiPupSocialBumps()

        // 11. Per-pixel character silhouette mouse hit-mask pass-through update
        refreshAllPanelHitMasks(atScreenPoint: mouseScreenPt)
    }

    // MARK: - Propeller Aerial Flight (+ Mid-Air Desktop Icon Swoop)

    private func stepPropellerFlightIfNeeded(
        _ inst: LivePupInstance,
        dt: Double,
        panelSize: CGSize,
        mainFloorY: CGFloat,
        screenMinX: CGFloat,
        screenMaxX: CGFloat,
        screenMaxY: CGFloat,
        transform: inout PupPoseTransform
    ) -> Bool {
        guard case .propellerFlight(
            let elapsed,
            let totalDuration,
            var targetX,
            var targetY,
            let snatchesIcon,
            var didSnatch
        ) = inst.routine else {
            return false
        }

        let nextElapsed = elapsed + dt
        let clampedTotal = max(2.2, totalDuration)

        // Spool-up phase (0 ..< 0.45s), cruise phase, and powered descent in final 0.85s
        let spoolProgress = min(1.0, CGFloat(nextElapsed / 0.45))
        let remaining = clampedTotal - nextElapsed
        let spinRate: CGFloat = (nextElapsed < 0.45) ? (12.0 + 18.0 * spoolProgress) : (remaining < 0.7 ? 18.0 : 28.0)
        inst.propellerRotorAngle = (inst.propellerRotorAngle + spinRate * CGFloat(dt))
            .truncatingRemainder(dividingBy: .pi * 200.0)

        transform.showsPropeller = true
        transform.propellerDeployProgress = spoolProgress
        transform.propellerRotorAngle = inst.propellerRotorAngle
        transform.propellerSpinIntensity = min(1.0, spinRate / 28.0)

        if nextElapsed < 0.42 {
            // Spooling up on the ground with excited crouch
            inst.currentAnimation = .happy
            inst.frameCursor += dt * 6.5
            transform.scaleY *= 0.94
            transform.scaleX *= 1.05
            inst.routine = .propellerFlight(
                elapsed: nextElapsed,
                totalDuration: clampedTotal,
                targetX: targetX,
                targetY: targetY,
                snatchesDesktopIcon: snatchesIcon,
                didSnatch: didSnatch
            )
            return true
        }

        // Cruise or descend smoothly (never abort descent early while still flying toward a snatch target!)
        let pursuingSnatchTarget = snatchesIcon && !didSnatch
        let shouldDescendToFloor = (remaining <= 0.85) && !pursuingSnatchTarget
        let goalX = min(max(screenMinX + 8, targetX), max(screenMinX + 8, screenMaxX - 8))
        let minFlightY: CGFloat = pursuingSnatchTarget ? (mainFloorY + 6) : (mainFloorY + 75)
        let goalY: CGFloat = shouldDescendToFloor
            ? mainFloorY
            : min(max(minFlightY, targetY), max(minFlightY + 8, screenMaxY - 10))

        let dx = goalX - inst.position.x
        let dy = goalY - inst.position.y
        let dist = hypot(dx, dy)

        if abs(dx) > 3.0 {
            inst.facingRight = dx > 0
        }

        let maxCruiseSpeed: CGFloat = pursuingSnatchTarget ? 245.0 : (shouldDescendToFloor ? 145.0 : 132.0)
        if dist > 2.0 {
            let step = min(dist, maxCruiseSpeed * CGFloat(dt))
            let ux = dx / dist
            let uy = dy / dist
            inst.position.x += ux * step
            inst.position.y += uy * step
            // Bank gently into horizontal flight motion
            transform.rotationDegrees = max(-14.0, min(14.0, -ux * 11.5))
        }

        // Gentle helicopter hover wave
        let hoverBob = CGFloat(sin(nextElapsed * 4.4)) * 3.2
        transform.hopOffsetY = max(0, hoverBob + 3.2)
        inst.currentAnimation = .dangle
        inst.frameCursor += dt * 4.6

        // Mid-flight REAL Desktop Icon OR Non-Destructive Editor Word Snatch!
        if snatchesIcon && !didSnatch && dist <= 26.0 {
            didSnatch = true
            if inst.carriedLoot == nil {
                if let pendingWord = inst.pendingTextToken,
                   let preparedChip = inst.pendingDockLoot {
                    lootStage.showPluckedTextMask(for: pendingWord, spaceConfig: spaceConfiguration)
                    inst.carriedLoot = preparedChip
                    inst.carriedLootRemaining = Double.random(in: 8.5...12.5)
                    inst.pendingTextToken = nil
                    inst.pendingDockLoot = nil
                    inst.triggerSquish(duration: 0.30, amplitude: 0.20)
                } else if let realFile = inst.pendingRealDesktopItem,
                   let preparedLoot = inst.pendingDockLoot,
                   RealDesktopAndDockBridge.shared.pickUpRealDesktopFile(realFile) {
                    inst.carriedLoot = preparedLoot
                    inst.carriedLootRemaining = Double.random(in: 9.0...14.0)
                    inst.pendingRealDesktopItem = nil
                    inst.pendingDockLoot = nil
                    inst.triggerSquish(duration: 0.30, amplitude: 0.20)
                } else {
                    let probe = CGPoint(x: inst.position.x + panelSize.width * 0.5, y: inst.position.y + panelSize.height * 0.4)
                    if let claimed = lootStage.claimNearestStashedLoot(near: probe, maxDistance: 120) {
                        inst.carriedLoot = claimed
                        inst.carriedLootRemaining = Double.random(in: 9.0...14.0)
                        inst.triggerSquish(duration: 0.28, amplitude: 0.18)
                    }
                }
                // After grabbing the icon, pick a new destination across the desktop to haul it to!
                targetX = CGFloat.random(in: (screenMinX + 24)...max(screenMinX + 30, screenMaxX - 24))
                let minAlt = min(screenMaxY - 20, mainFloorY + 85)
                targetY = CGFloat.random(in: minAlt...max(minAlt + 10, screenMaxY - 24))
            }
        }

        // Pick a fresh aerial waypoint if we reached the current one with plenty of flight time left
        if dist < 16.0 && remaining > 1.35 {
            targetX = CGFloat.random(in: (screenMinX + 16)...max(screenMinX + 20, screenMaxX - 16))
            let minAlt = min(screenMaxY - 20, mainFloorY + 95)
            targetY = CGFloat.random(in: minAlt...max(minAlt + 10, screenMaxY - 24))
        }

        if nextElapsed >= clampedTotal || (remaining <= 0.85 && inst.position.y <= mainFloorY + 4) {
            inst.anticsCooldown = Double.random(in: 14.0...25.0)
            // If still high in the air when propeller flight ends, pop open parachute while holding the icon!
            if (inst.position.y - mainFloorY) > 110 {
                transform.showsPropeller = false
                inst.routine = .parachuteDrop(
                    releaseDelay: 0,
                    deployProgress: 0.35,
                    swaySeed: Double.random(in: 0...(2 * .pi))
                )
            } else {
                inst.position.y = mainFloorY
                inst.velocity = .zero
                transform.showsPropeller = false
                transform.rotationDegrees = 0
                inst.triggerSquish(duration: 0.32, amplitude: 0.17)
                transitionToNextRoutine(
                    inst,
                    floorMinX: screenMinX,
                    floorMaxX: screenMaxX,
                    floorY: mainFloorY,
                    ceilingMaxY: screenMaxY
                )
            }
        } else {
            inst.routine = .propellerFlight(
                elapsed: nextElapsed,
                totalDuration: clampedTotal,
                targetX: targetX,
                targetY: targetY,
                snatchesDesktopIcon: snatchesIcon,
                didSnatch: didSnatch
            )
        }
        return true
    }

    /// Queries macOS HID idle duration across actual user input events (never `.null`).
    private static func secondsSinceAnyUserHIDInput() -> Double {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        var minimum = Double.greatestFiniteMagnitude
        for t in types {
            let sec = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: t)
            if sec.isFinite && sec >= 0 {
                minimum = min(minimum, sec)
            }
        }
        return minimum == .greatestFiniteMagnitude ? 0 : minimum
    }

    private static func secondsSinceLastKeyDown() -> Double {
        let sec = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        return (sec.isFinite && sec >= 0) ? sec : 999.0
    }

    private static func secondsSinceLastScrollWheel() -> Double {
        let sec = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .scrollWheel)
        return (sec.isFinite && sec >= 0) ? sec : 999.0
    }

    private func scheduleTextTokenPluck(
        for inst: LivePupInstance,
        mustStayOnCurrentLine: Bool,
        avoidNearCaret: Bool
    ) {
        guard effectivePolicy.allowsTextScanning else { return }
        if cachedPlayfields.isEmpty {
            cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()
        }
        let (_, spritePts) = panelDimensions(for: spaceConfiguration.pupScale)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? cachedPlayfields[0].screenFrame.height
        let unionWalkable = cachedPlayfields.reduce(cachedPlayfields[0].walkableFrame) { $0.union($1.walkableFrame) }
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let preferredLineID = inst.perchedTextLine?.id
        let pupCenterX = inst.position.x + (spritePts + PupCanvasView.horizontalPadding * 2) * 0.5
        let excludedIDs = lootStage.activeMaskedTokenIDs
        let isDarkApp = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let existingLines = cachedTextLines
        let instID = inst.instanceID
        let generation = interactionGeneration
        let scanner = axTextScanner

        Task { [weak self] in
            var lines = existingLines
            if lines.isEmpty {
                lines = await scanner.scanVisibleTextLines(
                    excludingPID: selfPID,
                    frontmostPID: frontmostPID,
                    primaryScreenHeight: primaryHeight,
                    walkableFrame: unionWalkable,
                    pupSize: spritePts
                )
            }
            guard self?.acceptsScan(generation) == true else { return }
            let candidatePool = mustStayOnCurrentLine
                ? lines.filter { $0.id == preferredLineID }
                : lines
            guard !candidatePool.isEmpty,
                  let token = await scanner.pickPluckableTextToken(
                    from: candidatePool,
                    preferredLineID: preferredLineID,
                    nearAppKitX: pupCenterX,
                    excludedTokenIDs: excludedIDs,
                    avoidNearCaret: avoidNearCaret,
                    systemDarkFallback: isDarkApp,
                    excludingPID: selfPID,
                    primaryScreenHeight: primaryHeight,
                    walkableFrame: unionWalkable
                  ) else {
                return
            }

            await MainActor.run { [weak self] in
                guard let self,
                      self.acceptsScan(generation), self.spaceConfiguration.textSnatchMischiefEnabled,
                      let liveInst = self.instances[instID],
                      !liveInst.isDragging,
                      liveInst.carriedLoot == nil else {
                    return
                }
                if self.cachedTextLines.isEmpty && !lines.isEmpty {
                    self.cachedTextLines = lines
                }
                let (panelSize, _) = self.panelDimensions(for: self.spaceConfiguration.pupScale)
                let preparedChip = self.lootCatalog.makeTextTokenLoot(from: token)
                liveInst.pendingTextToken = token
                liveInst.pendingDockLoot = preparedChip
                liveInst.anticsCooldown = Double.random(in: 16.0...28.0)

                if liveInst.perchedTextLine?.id == token.lineSurface.id {
                    let targetOriginX = token.appKitFrame.midX - panelSize.width * 0.5
                    liveInst.routine = .approachTextToken(targetX: targetOriginX)
                } else if !mustStayOnCurrentLine {
                    let pf = DockAndScreenLayout.playfield(containing: liveInst.position, from: self.cachedPlayfields)
                    let walkable = pf.walkableFrame
                    let minX = walkable.minX + 12
                    let maxX = max(minX + 8, walkable.maxX - panelSize.width - 12)
                    let minY = walkable.minY + 16
                    let maxY = max(minY + 16, walkable.maxY - panelSize.height - 12)
                    let goalX = min(max(minX, token.appKitFrame.midX - panelSize.width * 0.5), maxX)
                    let goalY = min(max(minY, token.appKitFrame.minY - panelSize.height * 0.36), maxY)
                    let flightDist = hypot(goalX - liveInst.position.x, goalY - liveInst.position.y)
                    let flightDuration = max(6.0, Double(flightDist / 225.0) + 3.6)

                    liveInst.clearAllPerches()
                    liveInst.velocity = .zero
                    liveInst.routine = .propellerFlight(
                        elapsed: 0,
                        totalDuration: flightDuration,
                        targetX: goalX,
                        targetY: goalY,
                        snatchesDesktopIcon: true,
                        didSnatch: false
                    )
                }
            }
        }
    }

    // MARK: - Native `AXTextArea` / `AXTextField` Text-Line Landing & Live Scroll Tracking

    private func requestImmediateTextLineScan() {
        guard effectivePolicy.allowsTextScanning else { return }
        guard spaceConfiguration.textLinePerchingEnabled else { return }
        textLineScanCooldown = 0
    }

    private func scheduleBackgroundTextLineScanIfNeeded(dt: Double, spritePts: CGFloat) {
        guard spaceConfiguration.textLinePerchingEnabled else { return }
        textLineScanCooldown -= dt
        guard textLineScanCooldown <= 0, !isTextLineScanInFlight, !cachedPlayfields.isEmpty else {
            return
        }
        textLineScanCooldown = 1.45
        isTextLineScanInFlight = true

        let primaryHeight = NSScreen.screens.first?.frame.height ?? cachedPlayfields[0].screenFrame.height
        let unionWalkable = cachedPlayfields.reduce(cachedPlayfields[0].walkableFrame) { $0.union($1.walkableFrame) }
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let generation = interactionGeneration
        let scanner = axTextScanner

        Task { [weak self] in
            let surfaces = await scanner.scanVisibleTextLines(
                excludingPID: selfPID,
                frontmostPID: frontmostPID,
                primaryScreenHeight: primaryHeight,
                walkableFrame: unionWalkable,
                pupSize: spritePts
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isTextLineScanInFlight = false
                guard self.acceptsScan(generation) else { return }
                self.cachedTextLines = surfaces
            }
        }
    }

    private func scheduleActiveTextPerchTrackingIfNeeded(dt: Double, spritePts: CGFloat) {
        guard spaceConfiguration.textLinePerchingEnabled else { return }
        var seenIDs = Set<String>()
        var queries: [TrackedTextLineQuery] = []
        for instID in orderedInstanceIDs {
            if let surface = instances[instID]?.perchedTextLine, seenIDs.insert(surface.id).inserted {
                queries.append(TrackedTextLineQuery(from: surface))
            }
        }
        guard !queries.isEmpty else { return }

        activeTextTrackCooldown -= dt
        guard activeTextTrackCooldown <= 0, !isActiveTextTrackInFlight, !cachedPlayfields.isEmpty else {
            return
        }
        activeTextTrackCooldown = 0.065
        isActiveTextTrackInFlight = true

        let primaryHeight = NSScreen.screens.first?.frame.height ?? cachedPlayfields[0].screenFrame.height
        let unionWalkable = cachedPlayfields.reduce(cachedPlayfields[0].walkableFrame) { $0.union($1.walkableFrame) }
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let generation = interactionGeneration
        let scanner = axTextScanner

        Task { [weak self] in
            let updates = await scanner.refreshTrackedLines(
                queries,
                excludingPID: selfPID,
                frontmostPID: frontmostPID,
                primaryScreenHeight: primaryHeight,
                walkableFrame: unionWalkable,
                pupSize: spritePts
            )
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isActiveTextTrackInFlight = false
                guard self.acceptsScan(generation) else { return }

                for instID in self.orderedInstanceIDs {
                    guard let inst = self.instances[instID],
                          let activeLine = inst.perchedTextLine else { continue }
                    if let refreshed = updates[activeLine.id] {
                        inst.perchedTextLine = refreshed
                    } else {
                        // Scrolled out of editor viewport, deleted, or covered by another window!
                        inst.ignoredTextLineID = activeLine.id
                        inst.ignoredTextLineTimer = 0.9
                        inst.perchedTextLine = nil
                    }
                }
            }
        }
    }

    private func tryCatchTextLineSurface(
        _ inst: LivePupInstance,
        previousY: CGFloat,
        currentY: CGFloat,
        panelSize: CGSize,
        spritePts: CGFloat,
        walkable: CGRect,
        allowNonShelfLines: Bool,
        maxNormalizedY: CGFloat
    ) -> CGFloat? {
        guard spaceConfiguration.textLinePerchingEnabled, !cachedTextLines.isEmpty else {
            return nil
        }
        let centerX = inst.position.x + panelSize.width * 0.5
        let pawHalfSpan = max(11.0, spritePts * 0.18)
        let minRequiredWidth = allowNonShelfLines
            ? max(44.0, spritePts * 0.54)
            : max(104.0, spritePts * 1.22)
        let maxCatchY = walkable.minY + walkable.height * maxNormalizedY

        for surface in cachedTextLines {
            if surface.id == inst.ignoredTextLineID { continue }
            if surface.appKitFrame.width < minRequiredWidth { continue }
            if !allowNonShelfLines {
                if !surface.isBlockTopShelf || surface.isNearActiveCaret || surface.topY > maxCatchY {
                    continue
                }
            }

            let margin = min(pawHalfSpan * 0.45, surface.appKitFrame.width * 0.22)
            guard centerX >= surface.minX + margin,
                  centerX <= surface.maxX - margin else {
                continue
            }

            let perchY = surface.topY - PupCanvasView.bottomPadding - 2
            if previousY >= perchY - 4, currentY <= perchY + 6 {
                inst.perchedWindowID = nil
                inst.perchedTextLine = surface
                inst.perchedTextLastMinX = surface.minX
                inst.perchedTextLastTopY = surface.topY
                inst.perchRemaining = allowNonShelfLines
                    ? Double.random(in: 18.0...32.0)
                    : Double.random(in: 12.0...24.0)
                inst.isUserDropFall = false

                let pawClamp = min(max(12.0, spritePts * 0.20), surface.appKitFrame.width * 0.40)
                let minOriginX = surface.minX + pawClamp - panelSize.width * 0.5
                let maxOriginX = surface.maxX - pawClamp - panelSize.width * 0.5
                if maxOriginX >= minOriginX {
                    inst.position.x = min(max(minOriginX, inst.position.x), maxOriginX)
                }
                return perchY
            }
        }
        return nil
    }

    // MARK: - True ±90° Wall Walking, Wall Sitting, Side-Dock Approach & Nose-Down Descent

    private func stepWallAndCeilingRoutinesIfNeeded(
        _ inst: LivePupInstance,
        dt: Double,
        floorY: CGFloat,
        screenMinX: CGFloat,
        screenMaxX: CGFloat,
        screenMaxY: CGFloat,
        transform: inout PupPoseTransform
    ) -> Bool {
        let (_, spritePts) = panelDimensions(for: spaceConfiguration.pupScale)
        let walkableMinX = screenMinX + PupCanvasView.horizontalPadding * 0.5
        let walkableMaxX = screenMaxX + spritePts + PupCanvasView.horizontalPadding * 1.5
        let flushLeftWallX = walkableMinX - (PupCanvasView.horizontalPadding + spritePts * 0.062)
        let flushRightWallX = walkableMaxX - (PupCanvasView.horizontalPadding + spritePts * 0.938)

        switch inst.routine {
        case .approachDockSlot(let targetX, let targetY, let dockEdge, let preferPluck):
            if dockEdge == .bottom || dockEdge == .hiddenOrNone {
                let goalX = min(max(screenMinX, targetX), screenMaxX)
                let dx = goalX - inst.position.x
                inst.position.y = floorY
                if abs(dx) <= 4.0 {
                    inst.position.x = goalX
                    inst.triggerSquish(duration: 0.22, amplitude: 0.14)
                    inst.routine = preferPluck
                        ? .pluckDockIcon(elapsed: 0, totalDuration: 1.65, dockEdge: .bottom)
                        : .digDock(elapsed: 0, totalDuration: 3.1, dockEdge: .bottom)
                } else {
                    inst.facingRight = dx > 0
                    let step = min(abs(dx), 125.0 * CGFloat(dt))
                    inst.position.x += (dx > 0 ? step : -step)
                    inst.currentAnimation = .run
                    inst.frameCursor += dt * 9.6
                    transform.hopOffsetY = abs(sin(CGFloat(inst.frameCursor) * .pi)) * 3.0
                }
                return true
            } else {
                // Left or Right vertical Dock: run to the wall first, then walk ±90° vertically to `targetY`!
                let side = (dockEdge == .left) ? -1 : 1
                let wallEdgeFloorX = (side < 0) ? screenMinX : screenMaxX
                let dx = wallEdgeFloorX - inst.position.x
                if abs(inst.position.y - floorY) < 4.0 && abs(dx) > 6.0 {
                    inst.facingRight = dx > 0
                    let step = min(abs(dx), 125.0 * CGFloat(dt))
                    inst.position.x += (dx > 0 ? step : -step)
                    inst.currentAnimation = .run
                    inst.frameCursor += dt * 9.6
                    return true
                }
                inst.position.x = (side < 0) ? flushLeftWallX : flushRightWallX
                let clampedY = min(max(floorY + 16, targetY), screenMaxY - 12)
                let dy = clampedY - inst.position.y
                transform.pivotsFromCenter = true
                transform.rotationDegrees = (side < 0) ? -90.0 : 90.0
                if abs(dy) <= 4.0 {
                    inst.position.y = clampedY
                    inst.routine = preferPluck
                        ? .pluckDockIcon(elapsed: 0, totalDuration: 1.65, dockEdge: dockEdge)
                        : .digDock(elapsed: 0, totalDuration: 3.1, dockEdge: dockEdge)
                } else {
                    // Point nose UP when climbing up, nose DOWN when walking down!
                    inst.facingRight = (dy >= 0) ? (side > 0) : (side < 0)
                    let stepY = min(abs(dy), 72.0 * CGFloat(dt))
                    inst.position.y += (dy >= 0 ? stepY : -stepY)
                    inst.currentAnimation = .walk
                    inst.frameCursor += dt * 7.2
                }
                return true
            }

        case .wallClimb(let side, let targetY):
            inst.position.x = (side < 0) ? flushLeftWallX : flushRightWallX
            // Rotated ±90° around center so all 4 paws touch the wall and snout points UP (+Y)!
            inst.facingRight = (side > 0)
            inst.position.y += 62.0 * CGFloat(dt)
            inst.currentAnimation = .walk
            inst.frameCursor += dt * 7.2
            transform.pivotsFromCenter = true
            transform.rotationDegrees = (side < 0) ? -90.0 : 90.0

            let clampedTarget = min(screenMaxY - 10, targetY)
            if inst.position.y >= clampedTarget {
                inst.position.y = clampedTarget
                inst.routine = .wallPeek(side: side, remaining: Double.random(in: 1.6...3.4))
            }
            return true

        case .wallPeek(let side, let remaining):
            let nextRem = remaining - dt
            inst.position.x = (side < 0) ? flushLeftWallX : flushRightWallX
            inst.facingRight = (side > 0)
            inst.currentAnimation = .sit
            inst.frameCursor += dt * 1.8
            transform.pivotsFromCenter = true
            transform.rotationDegrees = (side < 0) ? -90.0 : 90.0

            if nextRem <= 0 {
                // Push off inward from high up on the wall into parachute/propeller, or turn nose-down and walk down!
                if (inst.position.y - floorY) > 165 && Double.random(in: 0...1) < 0.58 {
                    inst.position.x = (side < 0) ? (screenMinX + 22) : (screenMaxX - 22)
                    if spaceConfiguration.playfulAnticsEnabled && inst.anticsCooldown <= 0 && Double.random(in: 0...1) < 0.45 {
                        let midX = (screenMinX + screenMaxX) * 0.5
                        inst.routine = .propellerFlight(
                            elapsed: 0.45,
                            totalDuration: Double.random(in: 4.8...7.2),
                            targetX: midX,
                            targetY: max(floorY + 95, inst.position.y - 40),
                            snatchesDesktopIcon: false,
                            didSnatch: false
                        )
                    } else {
                        inst.routine = .parachuteDrop(
                            releaseDelay: 0,
                            deployProgress: 0.35,
                            swaySeed: Double.random(in: 0...(2 * .pi))
                        )
                    }
                } else {
                    inst.routine = .wallSlide(side: side)
                }
            } else {
                inst.routine = .wallPeek(side: side, remaining: nextRem)
            }
            return true

        case .wallSlide(let side):
            inst.position.x = (side < 0) ? flushLeftWallX : flushRightWallX
            // Flip snout direction while keeping ±90° wall rotation so nose points DOWN (-Y) and paws stay on wall!
            inst.facingRight = (side < 0)
            inst.position.y -= 86.0 * CGFloat(dt)
            inst.currentAnimation = .walk
            inst.frameCursor += dt * 8.4
            transform.pivotsFromCenter = true
            transform.rotationDegrees = (side < 0) ? -90.0 : 90.0

            if inst.position.y <= floorY {
                inst.position.y = floorY
                inst.position.x = (side < 0) ? (screenMinX + 8) : max(screenMinX, screenMaxX - 8)
                inst.facingRight = (side < 0)
                inst.wallClimbCooldown = Double.random(in: 24.0...38.0)
                transform.pivotsFromCenter = false
                transform.rotationDegrees = 0
                inst.triggerSquish(duration: 0.32, amplitude: 0.18)
                // Always walk INWARD away from the wall after descending so it never loops on the edge!
                let span = max(40.0, screenMaxX - screenMinX)
                let inwardDist = min(span * 0.45, CGFloat.random(in: 130...280))
                let inwardTarget = (side < 0)
                    ? min(screenMaxX, inst.position.x + inwardDist)
                    : max(screenMinX, inst.position.x - inwardDist)
                inst.routine = .targetStroll(
                    targetX: inwardTarget,
                    speedScale: CGFloat.random(in: 0.92...1.15),
                    midHopAtDistance: nil
                )
            }
            return true

        default:
            return false
        }
    }

    // MARK: - Grounded Organic Routines

    private func stepGroundedRoutine(
        _ inst: LivePupInstance,
        dt: Double,
        floorMinX: CGFloat,
        floorMaxX: CGFloat,
        floorY: CGFloat,
        ceilingMaxY: CGFloat,
        transform: inout PupPoseTransform
    ) {
        switch inst.routine {
        case .cozySit(let remaining):
            inst.currentAnimation = .sit
            inst.frameCursor += dt * 1.6
            let breath = CGFloat(sin(inst.vitalPhase * 2.4)) * 0.016
            transform.scaleY *= (1.0 + breath)
            transform.scaleX *= (1.0 - breath * 0.5)
            let rem = remaining - dt
            if rem <= 0 {
                transitionToNextRoutine(inst, floorMinX: floorMinX, floorMaxX: floorMaxX, floorY: floorY, ceilingMaxY: ceilingMaxY)
            } else {
                inst.routine = .cozySit(remaining: rem)
            }

        case .afkNap:
            inst.currentAnimation = .sit
            inst.frameCursor += dt * 0.8
            let breath = CGFloat(sin(inst.vitalPhase * 1.5)) * 0.022
            transform.scaleY *= (1.0 + breath)
            transform.scaleX *= (1.0 - breath * 0.6)

        case .lookAround(let remaining, let nextFlipIn, var flips):
            inst.currentAnimation = .idle
            inst.frameCursor += dt * 2.2
            let rem = remaining - dt
            var flipTimer = nextFlipIn - dt
            if flipTimer <= 0 && flips > 0 {
                inst.facingRight.toggle()
                flips -= 1
                flipTimer = Double.random(in: 0.75...1.4)
                inst.triggerSquish(duration: 0.20, amplitude: 0.09)
            }
            if rem <= 0 {
                transitionToNextRoutine(inst, floorMinX: floorMinX, floorMaxX: floorMaxX, floorY: floorY, ceilingMaxY: ceilingMaxY)
            } else {
                inst.routine = .lookAround(remaining: rem, nextFlipIn: flipTimer, flipsRemaining: flips)
            }

        case .targetStroll(let rawTarget, let speedScale, var midHopDist):
            let target = min(max(floorMinX, rawTarget), floorMaxX)
            let delta = target - inst.position.x
            let remainingDist = abs(delta)
            if remainingDist <= 2.5 {
                inst.position.x = target
                transitionToNextRoutine(inst, floorMinX: floorMinX, floorMaxX: floorMaxX, floorY: floorY, ceilingMaxY: ceilingMaxY)
                return
            }
            if let trigger = midHopDist, remainingDist <= trigger {
                midHopDist = nil
                inst.triggerSquish(duration: 0.22, amplitude: 0.14)
                transform.hopOffsetY = 9.0
            }
            inst.facingRight = delta > 0
            let carryingOnBack = (inst.carriedLoot?.preferredGrip == .onBack)
            let carryWeightFactor: CGFloat = carryingOnBack ? 0.84 : 1.0
            let baseWalk = min(64.0, max(34.0, CGFloat(latestVitalInput.moveSpeedPointsPerSec) * 0.58)) * speedScale * carryWeightFactor
            let easeFactor = min(1.0, max(0.50, remainingDist / 26.0))
            let step = min(remainingDist, baseWalk * easeFactor * CGFloat(dt))
            inst.position.x += (delta > 0 ? step : -step)
            inst.currentAnimation = .walk
            inst.frameCursor += dt * Double(5.6 * speedScale * carryWeightFactor)
            if carryingOnBack {
                // Physical forward effort lean + heavier step bounce when hauling cargo strapped on the back!
                transform.rotationDegrees = inst.facingRight ? -4.5 : 4.5
                transform.hopOffsetY = max(transform.hopOffsetY, abs(sin(CGFloat(inst.frameCursor) * .pi)) * 2.8)
            } else {
                transform.hopOffsetY = max(transform.hopOffsetY, abs(sin(CGFloat(inst.frameCursor) * .pi)) * 2.0)
            }
            inst.routine = .targetStroll(targetX: target, speedScale: speedScale, midHopAtDistance: midHopDist)

        case .vitalBurst(let rawTarget, let remaining):
            let target = min(max(floorMinX, rawTarget), floorMaxX)
            let delta = target - inst.position.x
            let rem = remaining - dt
            if abs(delta) <= 4.0 || rem <= 0 {
                inst.triggerSquish(duration: 0.30, amplitude: 0.16)
                inst.routine = .lookAround(remaining: Double.random(in: 1.8...3.2), nextFlipIn: 0.9, flipsRemaining: 1)
                return
            }
            inst.facingRight = delta > 0
            let sprintSpeed = min(155.0, max(95.0, CGFloat(latestVitalInput.moveSpeedPointsPerSec) * 0.90))
            let step = min(abs(delta), sprintSpeed * CGFloat(dt))
            inst.position.x += (delta > 0 ? step : -step)
            inst.currentAnimation = .run
            inst.frameCursor += dt * 9.8
            transform.hopOffsetY = abs(sin(CGFloat(inst.frameCursor) * .pi)) * 3.4
            inst.routine = .vitalBurst(targetX: target, remaining: rem)

        case .feverRest(let remaining):
            // Strictly stationary panting rest - NEVER alters `inst.position.x` while sitting in `.fever` pose!
            inst.currentAnimation = .fever
            inst.frameCursor += dt * 2.6
            let pant = CGFloat(sin(inst.vitalPhase * 4.2)) * 0.026
            transform.scaleY *= (1.0 + pant)
            transform.scaleX *= (1.0 - pant * 0.5)

            let rem = remaining - dt
            if rem <= 0 {
                transitionToNextRoutine(inst, floorMinX: floorMinX, floorMaxX: floorMaxX, floorY: floorY, ceilingMaxY: ceilingMaxY)
            } else {
                inst.routine = .feverRest(remaining: rem)
            }

        case .playfulHop(let elapsed, let total, let hops, let driftVx):
            let nextElapsed = elapsed + dt
            inst.currentAnimation = .happy
            inst.frameCursor += dt * 6.2
            if abs(driftVx) > 0.5 {
                inst.facingRight = driftVx > 0
                inst.position.x = min(max(floorMinX, inst.position.x + driftVx * CGFloat(dt)), floorMaxX)
            }
            let cycleProgress = (nextElapsed / max(0.2, total)) * Double(max(1, hops))
            let hopArc = sin((cycleProgress.truncatingRemainder(dividingBy: 1.0)) * .pi)
            transform.hopOffsetY = CGFloat(max(0, hopArc)) * 14.0
            if nextElapsed >= total {
                inst.triggerSquish(duration: 0.26, amplitude: 0.15)
                transitionToNextRoutine(inst, floorMinX: floorMinX, floorMaxX: floorMaxX, floorY: floorY, ceilingMaxY: ceilingMaxY)
            } else {
                inst.routine = .playfulHop(elapsed: nextElapsed, totalDuration: total, hops: hops, driftVelocityX: driftVx)
            }

        case .shyScoot(let rawTarget, let lookBackRight):
            let target = min(max(floorMinX, rawTarget), floorMaxX)
            let delta = target - inst.position.x
            if abs(delta) <= 3.0 {
                inst.facingRight = lookBackRight
                inst.triggerSquish(duration: 0.24, amplitude: 0.13)
                inst.routine = .lookAround(remaining: 2.0, nextFlipIn: 1.4, flipsRemaining: 0)
                return
            }
            inst.facingRight = delta > 0
            let step = min(abs(delta), 125.0 * CGFloat(dt))
            inst.position.x += (delta > 0 ? step : -step)
            inst.currentAnimation = .run
            inst.frameCursor += dt * 9.0
            transform.hopOffsetY = 2.0

        case .dizzySwirl(let remaining):
            inst.currentAnimation = .fever
            inst.frameCursor += dt * 4.5
            transform.rotationDegrees = CGFloat(sin(inst.vitalPhase * 9.0)) * 7.5
            let rem = remaining - dt
            if rem <= 0 {
                inst.routine = .lookAround(remaining: 2.0, nextFlipIn: 0.8, flipsRemaining: 1)
            } else {
                inst.routine = .dizzySwirl(remaining: rem)
            }

        case .noseBump(let elapsed, let retreatDir):
            let nextElapsed = elapsed + dt
            if nextElapsed < 0.36 {
                let p = nextElapsed / 0.36
                inst.position.x = min(max(floorMinX, inst.position.x + retreatDir * 52.0 * CGFloat(dt)), floorMaxX)
                transform.hopOffsetY = CGFloat(sin(p * .pi)) * 11.0
                inst.currentAnimation = .happy
            } else {
                inst.currentAnimation = .idle
            }
            inst.frameCursor += dt * 4.2
            if nextElapsed >= 1.15 {
                inst.facingRight = retreatDir > 0
                transitionToNextRoutine(inst, floorMinX: floorMinX, floorMaxX: floorMaxX, floorY: floorY, ceilingMaxY: ceilingMaxY)
            } else {
                inst.routine = .noseBump(elapsed: nextElapsed, retreatDirection: retreatDir)
            }

        case .digDock(let elapsed, let totalDuration, let dockEdge):
            let total = max(1.6, totalDuration)
            let nextElapsed = elapsed + dt
            let progress = min(1.0, CGFloat(nextElapsed / total))

            if inst.pendingDockLoot == nil {
                let pf = DockAndScreenLayout.playfield(
                    containing: inst.position,
                    from: cachedPlayfields.isEmpty ? DockAndScreenLayout.allResolvedPlayfields() : cachedPlayfields
                )
                let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
                let seam = inst.pendingDockSeamAnchor ?? CGPoint(x: inst.position.x + 56, y: floorY + 6)
                inst.pendingDockLoot = lootCatalog.pickDugUpDockPrize(
                    playfield: pf,
                    panelSize: panelSize,
                    dockReturnAnchor: seam,
                    rng: &rng
                )
            }
            if dockEdge == .left || dockEdge == .right {
                transform.pivotsFromCenter = true
                transform.rotationDegrees = (dockEdge == .left ? -90.0 : 90.0) + CGFloat(sin(nextElapsed * 24.0)) * 3.0
            } else {
                let lean: CGFloat = inst.facingRight ? -11.0 : 11.0
                transform.rotationDegrees = lean + CGFloat(sin(nextElapsed * 24.0)) * 2.5
            }

            inst.currentAnimation = .run
            inst.frameCursor += dt * 13.5
            transform.hopOffsetY = abs(CGFloat(sin(nextElapsed * 18.0))) * 2.6

            let emerge = max(0, (progress - 0.42) / 0.55)
            transform.dockMischief = .digging(
                phase: nextElapsed,
                facingRight: inst.facingRight,
                dockEdge: dockEdge,
                emergingProgress: emerge
            )

            if nextElapsed >= total {
                if let prize = inst.pendingDockLoot {
                    inst.carriedLoot = prize
                    inst.carriedLootRemaining = Double.random(in: 12.0...18.0)
                }
                if let seam = inst.pendingDockSeamAnchor {
                    lootStage.showDockPluckedGhost(at: seam, edge: dockEdge, label: "")
                }
                inst.pendingDockLoot = nil
                inst.pendingDockSeamAnchor = nil
                inst.pendingLiveDockTile = nil
                inst.anticsCooldown = Double.random(in: 14.0...24.0)
                transform.dockMischief = .none
                transform.pivotsFromCenter = false
                transform.rotationDegrees = 0
                inst.position.y = floorY
                inst.triggerSquish(duration: 0.32, amplitude: 0.19)
                let celebrateDrift: CGFloat = inst.facingRight ? 38 : -38
                inst.routine = .playfulHop(elapsed: 0, totalDuration: 0.72, hops: 2, driftVelocityX: celebrateDrift)
            } else {
                inst.routine = .digDock(elapsed: nextElapsed, totalDuration: total, dockEdge: dockEdge)
            }

        case .pluckDockIcon(let elapsed, let totalDuration, let dockEdge):
            let total = max(1.1, totalDuration)
            let nextElapsed = elapsed + dt
            let progress = min(1.0, CGFloat(nextElapsed / total))

            if inst.pendingDockLoot == nil {
                let pf = DockAndScreenLayout.playfield(
                    containing: inst.position,
                    from: cachedPlayfields.isEmpty ? DockAndScreenLayout.allResolvedPlayfields() : cachedPlayfields
                )
                let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
                if let live = lootCatalog.pickLiveDockTarget(
                    playfield: pf,
                    panelSize: panelSize,
                    preferPluckableNonRunning: true,
                    rng: &rng
                ) {
                    inst.pendingLiveDockTile = live.tile
                    inst.pendingDockLoot = live.loot
                    inst.pendingDockSeamAnchor = live.slot.dockSeamAnchor
                }
            }

            let popMoment: CGFloat = 0.64
            if progress < popMoment {
                let tugP = progress / popMoment
                inst.currentAnimation = .walk
                inst.frameCursor += dt * 7.5
                let strainShake = CGFloat(sin(nextElapsed * 36.0)) * 2.6
                if dockEdge == .left || dockEdge == .right {
                    transform.pivotsFromCenter = true
                    transform.rotationDegrees = (dockEdge == .left ? -90.0 : 90.0) + strainShake
                } else {
                    let pullLean: CGFloat = inst.facingRight ? 18.0 : -18.0
                    transform.rotationDegrees = pullLean + strainShake
                }
                transform.scaleX *= 1.04
                transform.scaleY *= 0.95
                transform.dockMischief = .plucking(
                    tugProgress: tugP,
                    popBurstProgress: 0,
                    facingRight: inst.facingRight,
                    dockEdge: dockEdge
                )
            } else {
                // POP! Actually remove eligible pinned app from the real macOS Dock + load onto pup's back/jaws!
                if inst.carriedLoot == nil, let stolen = inst.pendingDockLoot {
                    inst.carriedLoot = stolen
                    inst.carriedLootRemaining = Double.random(in: 14.0...22.0)
                    if let liveTile = inst.pendingLiveDockTile {
                        _ = RealDesktopAndDockBridge.shared.pluckRealPinnedDockTileIfEligible(liveTile)
                    }
                    let seam = inst.pendingDockSeamAnchor ?? CGPoint(x: inst.position.x + 56, y: floorY + 6)
                    lootStage.showDockPluckedGhost(at: seam, edge: dockEdge, label: stolen.title)
                    inst.pendingDockLoot = nil
                    inst.pendingLiveDockTile = nil
                    inst.triggerSquish(duration: 0.34, amplitude: 0.22)
                }
                let popP = min(1.0, (progress - popMoment) / max(0.05, 1.0 - popMoment))
                inst.currentAnimation = .happy
                inst.frameCursor += dt * 7.0
                let recoilDir: CGFloat = inst.facingRight ? -1.0 : 1.0
                inst.position.x = min(max(floorMinX, inst.position.x + recoilDir * 72.0 * CGFloat(dt)), floorMaxX)
                transform.hopOffsetY = sin(popP * .pi) * 14.0
                transform.dockMischief = .plucking(
                    tugProgress: 1.0,
                    popBurstProgress: popP,
                    facingRight: inst.facingRight,
                    dockEdge: dockEdge
                )
            }

            if nextElapsed >= total {
                inst.pendingDockLoot = nil
                inst.pendingDockSeamAnchor = nil
                inst.pendingLiveDockTile = nil
                inst.anticsCooldown = Double.random(in: 16.0...28.0)
                transform.dockMischief = .none
                transform.pivotsFromCenter = false
                transform.rotationDegrees = 0
                inst.position.y = floorY
                let getawayTarget = PupBehaviorPlanner.pickNearbyDestination(
                    from: inst.position.x,
                    minX: floorMinX,
                    maxX: floorMaxX,
                    minDist: 120,
                    maxDist: 300,
                    rng: &rng
                )
                inst.routine = .targetStroll(targetX: getawayTarget, speedScale: 1.18, midHopAtDistance: 85)
            } else {
                inst.routine = .pluckDockIcon(elapsed: nextElapsed, totalDuration: total, dockEdge: dockEdge)
            }

        case .approachTextToken(let targetX):
            let goalX = min(max(floorMinX, targetX), floorMaxX)
            let dx = goalX - inst.position.x
            if abs(dx) <= 5.0 {
                inst.position.x = goalX
                inst.triggerSquish(duration: 0.20, amplitude: 0.14)
                inst.routine = .pluckTextToken(elapsed: 0, totalDuration: 1.45)
            } else {
                inst.facingRight = dx > 0
                let step = min(abs(dx), 110.0 * CGFloat(dt))
                inst.position.x += (dx > 0 ? step : -step)
                inst.currentAnimation = .run
                inst.frameCursor += dt * 9.2
                transform.hopOffsetY = abs(sin(CGFloat(inst.frameCursor) * .pi)) * 2.8
            }

        case .pluckTextToken(let elapsed, let totalDuration):
            guard inst.pendingTextToken != nil, inst.pendingDockLoot != nil else {
                transitionToNextRoutine(inst, floorMinX: floorMinX, floorMaxX: floorMaxX, floorY: floorY, ceilingMaxY: ceilingMaxY)
                return
            }
            let total = max(1.05, totalDuration)
            let nextElapsed = elapsed + dt
            let progress = min(1.0, CGFloat(nextElapsed / total))
            let popMoment: CGFloat = 0.62

            if progress < popMoment {
                let tugP = progress / popMoment
                inst.currentAnimation = .walk
                inst.frameCursor += dt * 7.5
                let strainShake = CGFloat(sin(nextElapsed * 36.0)) * 2.5
                let pullLean: CGFloat = inst.facingRight ? 17.0 : -17.0
                transform.rotationDegrees = pullLean + strainShake
                transform.scaleX *= 1.04
                transform.scaleY *= 0.95
                transform.dockMischief = .plucking(
                    tugProgress: tugP,
                    popBurstProgress: 0,
                    facingRight: inst.facingRight,
                    dockEdge: .bottom
                )
            } else {
                // POP! Non-destructively mask the word slot on the editor line and place the word chip in the pup's jaws!
                if inst.carriedLoot == nil,
                   let token = inst.pendingTextToken,
                   let chip = inst.pendingDockLoot {
                    lootStage.showPluckedTextMask(for: token, spaceConfig: spaceConfiguration)
                    inst.carriedLoot = chip
                    inst.carriedLootRemaining = Double.random(in: 8.5...12.5)
                    inst.pendingTextToken = nil
                    inst.pendingDockLoot = nil
                    inst.triggerSquish(duration: 0.32, amplitude: 0.21)
                }
                let popP = min(1.0, (progress - popMoment) / max(0.05, 1.0 - popMoment))
                inst.currentAnimation = .happy
                inst.frameCursor += dt * 7.0
                let recoilDir: CGFloat = inst.facingRight ? -1.0 : 1.0
                inst.position.x = min(max(floorMinX, inst.position.x + recoilDir * 64.0 * CGFloat(dt)), floorMaxX)
                transform.hopOffsetY = sin(popP * .pi) * 13.0
                transform.dockMischief = .plucking(
                    tugProgress: 1.0,
                    popBurstProgress: popP,
                    facingRight: inst.facingRight,
                    dockEdge: .bottom
                )
            }

            if nextElapsed >= total {
                inst.pendingTextToken = nil
                inst.pendingDockLoot = nil
                inst.anticsCooldown = Double.random(in: 16.0...28.0)
                transform.dockMischief = .none
                transform.rotationDegrees = 0
                let getawayTarget = PupBehaviorPlanner.pickNearbyDestination(
                    from: inst.position.x,
                    minX: floorMinX,
                    maxX: floorMaxX,
                    minDist: 75,
                    maxDist: 210,
                    rng: &rng
                )
                inst.routine = .targetStroll(targetX: getawayTarget, speedScale: 1.15, midHopAtDistance: nil)
            } else {
                inst.routine = .pluckTextToken(elapsed: nextElapsed, totalDuration: total)
            }

        case .parachuteDrop, .propellerFlight, .wallClimb, .wallPeek, .approachDockSlot, .wallSlide:
            break
        }
    }

    private func transitionToNextRoutine(
        _ inst: LivePupInstance,
        floorMinX: CGFloat,
        floorMaxX: CGFloat,
        floorY: CGFloat,
        ceilingMaxY: CGFloat
    ) {
        let pf = DockAndScreenLayout.playfield(
            containing: inst.position,
            from: cachedPlayfields.isEmpty ? DockAndScreenLayout.allResolvedPlayfields() : cachedPlayfields
        )
        let canAutoSnatchText = spaceConfiguration.textSnatchMischiefEnabled
            && Self.secondsSinceLastKeyDown() > 3.0
            && Self.secondsSinceLastScrollWheel() > 1.8
        let ctx = PupDecisionContext(
            currentX: inst.position.x,
            floorMinX: floorMinX,
            floorMaxX: floorMaxX,
            floorY: floorY,
            ceilingMaxY: ceilingMaxY,
            isOnWindowPerch: inst.perchedWindowID != nil || inst.perchedTextLine != nil,
            isOnTextLinePerch: inst.perchedTextLine != nil,
            hasVisibleEditorTextLines: !cachedTextLines.isEmpty,
            dockPlacement: pf.dockPlacement,
            isCarryingLoot: inst.carriedLoot != nil,
            playfulAnticsEnabled: spaceConfiguration.playfulAnticsEnabled,
            textSnatchMischiefEnabled: canAutoSnatchText,
            anticsCooldownRemaining: inst.anticsCooldown,
            wallClimbCooldownRemaining: inst.wallClimbCooldown,
            vitalMode: latestVitalInput.mode,
            feverLevel: latestVitalInput.feverLevel,
            burstCooldownRemaining: inst.burstCooldown
        )
        let decision = PupBehaviorPlanner.chooseNextRoutine(
            after: inst.routine,
            context: ctx,
            rng: &rng
        )
        inst.routine = decision.routine
        inst.burstCooldown = decision.newBurstCooldown
        if case .wallClimb = decision.routine {
            inst.wallClimbCooldown = Double.random(in: 24.0...38.0)
        }

        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
        switch decision.routine {
        case .digDock:
            inst.anticsCooldown = Double.random(in: 15.0...25.0)
            if let live = lootCatalog.pickLiveDockTarget(
                playfield: pf,
                panelSize: panelSize,
                preferPluckableNonRunning: false,
                rng: &rng
            ) {
                inst.pendingLiveDockTile = live.tile
                inst.pendingDockSeamAnchor = live.slot.dockSeamAnchor
                inst.pendingDockLoot = lootCatalog.pickDugUpDockPrize(
                    playfield: pf,
                    panelSize: panelSize,
                    dockReturnAnchor: live.slot.dockSeamAnchor,
                    rng: &rng
                )
                inst.routine = .approachDockSlot(
                    targetX: live.slot.pupOrigin.x,
                    targetY: live.slot.pupOrigin.y,
                    dockEdge: live.slot.dockEdge,
                    preferPluck: false
                )
            }

        case .pluckDockIcon:
            inst.anticsCooldown = Double.random(in: 16.0...28.0)
            if let live = lootCatalog.pickLiveDockTarget(
                playfield: pf,
                panelSize: panelSize,
                preferPluckableNonRunning: true,
                rng: &rng
            ) {
                inst.pendingLiveDockTile = live.tile
                inst.pendingDockSeamAnchor = live.slot.dockSeamAnchor
                inst.pendingDockLoot = live.loot
                inst.routine = .approachDockSlot(
                    targetX: live.slot.pupOrigin.x,
                    targetY: live.slot.pupOrigin.y,
                    dockEdge: live.slot.dockEdge,
                    preferPluck: true
                )
            }

        case .propellerFlight(let el, let dur, var tx, var ty, var shouldSnatch, let did):
            inst.anticsCooldown = Double.random(in: 15.0...26.0)
            let preferEditorToken = shouldSnatch
                && canAutoSnatchText
                && !cachedTextLines.isEmpty
                && Double.random(in: 0...1, using: &rng) < 0.60
            if preferEditorToken {
                // Cruise momentarily while async token picker targets a live word in Xcode/Notes!
                inst.routine = .propellerFlight(
                    elapsed: el,
                    totalDuration: dur,
                    targetX: tx,
                    targetY: ty,
                    snatchesDesktopIcon: false,
                    didSnatch: did
                )
                scheduleTextTokenPluck(for: inst, mustStayOnCurrentLine: false, avoidNearCaret: true)
                return
            }
            if shouldSnatch, let realDesktop = lootCatalog.pickRealDesktopFileTarget(rng: &rng) {
                inst.pendingRealDesktopItem = realDesktop.desktopItem
                inst.pendingDockLoot = realDesktop.loot
                tx = min(max(floorMinX + 12, realDesktop.desktopItem.appKitPosition.x - panelSize.width * 0.5), floorMaxX - 12)
                ty = min(max(floorY + 12, realDesktop.desktopItem.appKitPosition.y - panelSize.height * 0.38), ceilingMaxY - 12)
            } else if shouldSnatch && canAutoSnatchText && !cachedTextLines.isEmpty {
                inst.routine = .propellerFlight(
                    elapsed: el,
                    totalDuration: dur,
                    targetX: tx,
                    targetY: ty,
                    snatchesDesktopIcon: false,
                    didSnatch: did
                )
                scheduleTextTokenPluck(for: inst, mustStayOnCurrentLine: false, avoidNearCaret: true)
                return
            } else {
                shouldSnatch = false
            }
            inst.routine = .propellerFlight(
                elapsed: el,
                totalDuration: dur,
                targetX: tx,
                targetY: ty,
                snatchesDesktopIcon: shouldSnatch,
                didSnatch: did
            )

        case .pluckTextToken:
            inst.anticsCooldown = Double.random(in: 11.0...20.0)
            let stayOnLine = (inst.perchedTextLine != nil)
            inst.routine = .lookAround(remaining: 1.5, nextFlipIn: 0.7, flipsRemaining: 1)
            scheduleTextTokenPluck(for: inst, mustStayOnCurrentLine: stayOnLine, avoidNearCaret: true)

        default:
            break
        }
    }

    // MARK: - Mouse Curiosity, Shy Scoot & Orbit-Dizzy

    private func updateCursorInteractions(
        _ inst: LivePupInstance,
        dt: Double,
        mousePt: CGPoint,
        panelSize: CGSize,
        floorMinX: CGFloat,
        floorMaxX: CGFloat
    ) {
        let pupCenter = CGPoint(
            x: inst.position.x + panelSize.width * 0.5,
            y: inst.position.y + panelSize.height * 0.35
        )
        let dx = mousePt.x - pupCenter.x
        let dy = mousePt.y - pupCenter.y
        let dist = hypot(dx, dy)

        if dist >= 18 && dist <= 165 && inst.dizzyCooldown <= 0 {
            let angle = atan2(Double(dy), Double(dx))
            if let prev = inst.lastOrbitAngle {
                var deltaAngle = angle - prev
                while deltaAngle > .pi { deltaAngle -= 2 * .pi }
                while deltaAngle < -.pi { deltaAngle += 2 * .pi }
                if abs(deltaAngle) < 1.2 {
                    inst.accumulatedOrbitRadians += deltaAngle
                    inst.accumulatedOrbitRadians *= pow(0.85, dt)
                    if abs(inst.accumulatedOrbitRadians) >= .pi * 3.8 {
                        inst.accumulatedOrbitRadians = 0
                        inst.dizzyCooldown = 18.0
                        inst.routine = .dizzySwirl(remaining: 2.8)
                        return
                    }
                }
            }
            inst.lastOrbitAngle = angle
        } else {
            inst.lastOrbitAngle = nil
            inst.accumulatedOrbitRadians *= pow(0.2, dt)
        }

        if case .cozySit = inst.routine, dist < 210 && abs(dx) > 22 {
            let wantsRight = dx > 0
            if wantsRight != inst.facingRight {
                inst.cursorLookDelay += dt
                if inst.cursorLookDelay >= 0.45 {
                    inst.facingRight = wantsRight
                    inst.cursorLookDelay = 0
                }
            } else {
                inst.cursorLookDelay = 0
            }
        }

        if dist < 48 && inst.shyCooldown <= 0 {
            inst.cursorHoverElapsed += dt
            let hoverThreshold = (inst.perchedTextLine != nil) ? 0.65 : 1.5
            if inst.cursorHoverElapsed >= hoverThreshold {
                inst.cursorHoverElapsed = 0
                inst.shyCooldown = (inst.perchedTextLine != nil) ? 6.0 : 12.0
                if (inst.perchedTextLine != nil || Double.random(in: 0...1) < 0.45) && (floorMaxX - floorMinX) > 100 {
                    let awayRight = (dx < 0 && (floorMaxX - inst.position.x) > 70) || (inst.position.x - floorMinX) < 70
                    let scootDist = CGFloat.random(in: 75...135)
                    let target = awayRight
                        ? min(floorMaxX, inst.position.x + scootDist)
                        : max(floorMinX, inst.position.x - scootDist)
                    inst.triggerSquish(duration: 0.18, amplitude: 0.14)
                    inst.routine = .shyScoot(targetX: target, lookBackRight: !awayRight)
                } else if let textSurface = inst.perchedTextLine {
                    // Short text line with no horizontal scoot room: hop down politely so the user can click the text!
                    inst.ignoredTextLineID = textSurface.id
                    inst.ignoredTextLineTimer = 2.0
                    inst.perchedTextLine = nil
                    inst.velocity = CGVector(dx: dx < 0 ? 52 : -52, dy: 85)
                }
            }
        } else {
            inst.cursorHoverElapsed = max(0, inst.cursorHoverElapsed - dt * 2)
        }
    }

    // MARK: - Multi-Pup Social Collisions

    private func resolveMultiPupSocialBumps() {
        guard orderedInstanceIDs.count >= 2 else { return }
        for i in 0..<(orderedInstanceIDs.count - 1) {
            guard let a = instances[orderedInstanceIDs[i]], !a.isDragging, a.bumpCooldown <= 0 else { continue }
            for j in (i + 1)..<orderedInstanceIDs.count {
                guard let b = instances[orderedInstanceIDs[j]], !b.isDragging, b.bumpCooldown <= 0 else { continue }
                guard abs(a.position.y - b.position.y) < 10 else { continue }

                let dx = b.position.x - a.position.x
                guard abs(dx) < 44 else { continue }

                let aMovingTowardB = (dx > 0 && a.facingRight) || (dx < 0 && !a.facingRight)
                let bMovingTowardA = (dx > 0 && !b.facingRight) || (dx < 0 && b.facingRight)
                guard aMovingTowardB || bMovingTowardA else { continue }

                let aIsWalking: Bool = switch a.routine {
                case .targetStroll, .vitalBurst: true
                default: false
                }
                let bIsWalking: Bool = switch b.routine {
                case .targetStroll, .vitalBurst: true
                default: false
                }
                guard aIsWalking || bIsWalking else { continue }

                let dirA: CGFloat = (dx >= 0) ? -1.0 : 1.0
                a.facingRight = (dx >= 0)
                b.facingRight = (dx < 0)
                a.triggerSquish(duration: 0.30, amplitude: 0.18)
                b.triggerSquish(duration: 0.30, amplitude: 0.18)

                // Playful icon-steal relay when two pups boop noses!
                if let lootA = a.carriedLoot, b.carriedLoot == nil, Double.random(in: 0...1) < 0.55 {
                    a.carriedLoot = nil
                    b.carriedLoot = lootA
                    b.carriedLootRemaining = Double.random(in: 10.0...16.0)
                } else if let lootB = b.carriedLoot, a.carriedLoot == nil, Double.random(in: 0...1) < 0.55 {
                    b.carriedLoot = nil
                    a.carriedLoot = lootB
                    a.carriedLootRemaining = Double.random(in: 10.0...16.0)
                }

                a.routine = .noseBump(elapsed: 0, retreatDirection: dirA)
                b.routine = .noseBump(elapsed: 0, retreatDirection: -dirA)
                a.bumpCooldown = 8.5
                b.bumpCooldown = 8.5
            }
        }
    }

    // MARK: - Sprite Rendering & Mouse Wiring

    private func renderInstanceFrame(_ inst: LivePupInstance, transform: PupPoseTransform) {
        let frames = inst.pack.frames(for: inst.currentAnimation)
        guard !frames.isEmpty else { return }
        let idx = Int(floor(inst.frameCursor)) % frames.count
        let baseFrame = frames[max(0, idx)]

        let isAirborneOrWall: Bool = switch inst.routine {
        case .parachuteDrop, .propellerFlight, .wallClimb, .wallPeek, .approachDockSlot, .wallSlide:
            true
        default:
            inst.isDragging || transform.hopOffsetY > 4.0
        }

        let isFlyingPose: Bool = switch inst.routine {
        case .parachuteDrop, .propellerFlight:
            true
        default:
            inst.isDragging
        }

        var finalTransform = transform
        finalTransform.accentHex = inst.pack.manifest.palette.accentHex

        let visual = VitalVisualParameters(
            feverLevel: latestVitalInput.feverLevel,
            networkPaceLevel: latestVitalInput.networkPaceLevel,
            facingRight: inst.facingRight,
            phase: inst.vitalPhase,
            drawsGroundShadow: !isAirborneOrWall,
            accentColor: RGBAColor(hex: inst.pack.manifest.palette.accentHex),
            feverColor: RGBAColor(hex: inst.pack.manifest.palette.feverTintHex)
        )
        let canvas = inst.panel.canvasView
        canvas.characterID = inst.characterID
        canvas.baseSilhouetteMask = SpriteSilhouetteCache.mask(for: baseFrame)
        canvas.facingRightForHitTest = inst.facingRight
        canvas.emergingDockIcon = inst.pendingDockLoot?.iconImage
        if let carried = inst.carriedLoot {
            let activeGrip: CarryGripStyle = isFlyingPose ? .huggedInPaws : carried.preferredGrip
            canvas.carriedLootVisual = CarriedLootVisual(
                characterID: inst.characterID,
                gripStyle: activeGrip,
                iconImage: carried.iconImage,
                iconAspectRatio: carried.iconAspectRatio,
                labelText: carried.showsFinderLabelPill ? carried.title : nil,
                facingRight: inst.facingRight,
                bobPhase: inst.frameCursor
            )
        } else {
            canvas.carriedLootVisual = nil
        }
        canvas.poseTransform = finalTransform
        canvas.spriteImage = VitalSpriteEffects.renderDesktopFrame(
            baseImage: baseFrame,
            parameters: visual
        )
    }

    private func wireMouseHandlers(for inst: LivePupInstance) {
        let instID = inst.instanceID
        let charID = inst.characterID
        inst.panel.canvasView.contextMenuProvider = { [weak self] in
            self?.contextMenuBuilder?(instID, charID)
        }

        inst.panel.canvasView.onDragBegan = { [weak self, weak inst] screenPt in
            guard let self, let inst, !self.effectivePolicy.clickThrough, !self.spaceConfiguration.clickThroughEnabled else { return }
            inst.isDragging = true
            inst.clearAllPerches()
            inst.isUserDropFall = false
            inst.ignoredTextLineID = nil
            self.requestImmediateTextLineScan()
            inst.pendingDockLoot = nil
            inst.pendingDockSeamAnchor = nil
            inst.pendingLiveDockTile = nil
            inst.pendingRealDesktopItem = nil
            inst.pendingTextToken = nil
            // Immediately detach from any wall climb/peek/slide, flight, or Dock routine when grabbed!
            switch inst.routine {
            case .wallClimb, .wallPeek, .wallSlide:
                inst.wallClimbCooldown = Double.random(in: 20.0...34.0)
                inst.routine = .cozySit(remaining: 2.0)
            case .parachuteDrop, .propellerFlight, .digDock, .pluckDockIcon, .approachDockSlot, .approachTextToken, .pluckTextToken:
                inst.routine = .cozySit(remaining: 2.0)
            default:
                break
            }
            inst.velocity = .zero
            inst.lastDragPoint = screenPt
            let now = ProcessInfo.processInfo.systemUptime
            inst.dragSamples = [(now, screenPt)]
            inst.panel.ignoresMouseEvents = false
            self.renderInstanceFrame(inst, transform: PupPoseTransform(pivotsFromTop: true))
        }

        inst.panel.canvasView.onDragMoved = { [weak self, weak inst] screenPt in
            guard let self, let inst, inst.isDragging, !self.effectivePolicy.hidden else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let dx = screenPt.x - inst.lastDragPoint.x
            let dy = screenPt.y - inst.lastDragPoint.y

            inst.dragSamples.append((now, screenPt))
            while inst.dragSamples.count > 1 && (now - inst.dragSamples[0].time) > 0.11 {
                inst.dragSamples.removeFirst()
            }

            if let first = inst.dragSamples.first {
                let dt = max(0.008, now - first.time)
                let vx = (screenPt.x - first.point.x) / dt
                let targetAngle = max(-32.0, min(32.0, -vx * 0.032))
                inst.pendulumAngle = inst.pendulumAngle * 0.65 + targetAngle * 0.35
            }

            if abs(dx) > 1.5 {
                inst.facingRight = dx > 0
            }
            inst.position.x += dx
            inst.position.y += dy
            inst.lastDragPoint = screenPt
            inst.panel.setFrameOrigin(inst.position)
            self.renderInstanceFrame(
                inst,
                transform: PupPoseTransform(rotationDegrees: inst.pendulumAngle, pivotsFromTop: true)
            )
        }

        inst.panel.canvasView.onDragEnded = { [weak self, weak inst] screenPt in
            guard let self, let inst, inst.isDragging else { return }
            inst.isDragging = false
            guard self.effectivePolicy.allowsTextScanning else {
                self.present(inst)
                self.refreshAllPanelHitMasks(atScreenPoint: screenPt)
                return
            }
            inst.isUserDropFall = true
            // Guarantee ALL wall/flight/Dock routines are cleared so airborne gravity always drops the pup!
            switch inst.routine {
            case .wallClimb, .wallPeek, .wallSlide, .parachuteDrop, .propellerFlight, .digDock, .pluckDockIcon, .approachDockSlot, .approachTextToken, .pluckTextToken:
                inst.routine = .cozySit(remaining: 2.2)
            default:
                break
            }
            inst.velocity = CGVector(dx: 0, dy: -30)
            let now = ProcessInfo.processInfo.systemUptime
            inst.dragSamples.append((now, screenPt))
            if let first = inst.dragSamples.first {
                let dt = max(0.012, now - first.time)
                let vx = (screenPt.x - first.point.x) / dt
                let vy = (screenPt.y - first.point.y) / dt
                let speed = hypot(vx, vy)
                if speed > 180 {
                    inst.velocity = CGVector(
                        dx: max(-880, min(880, vx * 0.58)),
                        dy: max(-720, min(780, vy * 0.58))
                    )
                }
            }
            inst.dragSamples.removeAll()
            self.refreshAllPanelHitMasks(atScreenPoint: screenPt)
        }

        inst.panel.canvasView.onSingleClick = { [weak self, weak inst] in
            guard let self, let inst, !self.effectivePolicy.clickThrough, !self.spaceConfiguration.clickThroughEnabled else { return }
            guard self.effectivePolicy.allowsTextScanning else {
                inst.currentAnimation = .happy
                self.renderInstanceFrame(inst, transform: .identity)
                self.onPetInteraction?(charID)
                self.present(inst)
                return
            }
            // Clicking a pup while it is on a wall makes it lose grip and fall off inward!
            switch inst.routine {
            case .wallClimb(let side, _), .wallPeek(let side, _), .wallSlide(let side):
                let inward: CGFloat = (side < 0) ? 1.0 : -1.0
                inst.position.x += inward * 26.0
                inst.velocity = CGVector(dx: inward * 95.0, dy: 55.0)
                inst.wallClimbCooldown = Double.random(in: 20.0...34.0)
                inst.routine = .cozySit(remaining: 2.2)
                self.onPetInteraction?(charID)
                return
            default:
                break
            }
            // Clicking a pup that is carrying a stolen icon makes it drop/stash the icon in surprise!
            if let carried = inst.carriedLoot {
                self.stashPupCarriedLoot(inst, item: carried)
                inst.triggerSquish(duration: 0.34, amplitude: 0.22)
                inst.routine = .playfulHop(elapsed: 0, totalDuration: 0.52, hops: 1, driftVelocityX: inst.facingRight ? -28 : 28)
                self.onPetInteraction?(charID)
                return
            }
            if case .parachuteDrop = inst.routine {
                inst.routine = .cozySit(remaining: 2.5)
                inst.velocity = CGVector(dx: 0, dy: -60)
                return
            }
            if case .propellerFlight = inst.routine {
                inst.routine = .parachuteDrop(releaseDelay: 0, deployProgress: 0.35, swaySeed: Double.random(in: 0...(2 * .pi)))
                return
            }
            if Bool.random() {
                inst.triggerSquish(duration: 0.38, amplitude: 0.22)
                inst.routine = .playfulHop(elapsed: 0, totalDuration: 0.46, hops: 1, driftVelocityX: 0)
            } else {
                let drift: CGFloat = inst.facingRight ? 30 : -30
                inst.routine = .playfulHop(elapsed: 0, totalDuration: 0.90, hops: 2, driftVelocityX: drift)
            }
            self.onPetInteraction?(charID)
        }
    }

    private func installMouseHitTestMonitors() {
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAllPanelHitMasks(atScreenPoint: NSEvent.mouseLocation)
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.refreshAllPanelHitMasks(atScreenPoint: NSEvent.mouseLocation)
            return event
        }
    }

    /// Dynamically toggles `NSPanel.ignoresMouseEvents` per pixel using the character's 64x64 alpha silhouette mask
    /// so transparent rectangular padding, ground shadows, and particle effects NEVER block clicks on apps behind PacePup.
    public func refreshAllPanelHitMasks(atScreenPoint mousePt: CGPoint) {
        let forceClickThrough = effectivePolicy.clickThrough || spaceConfiguration.clickThroughEnabled
        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)

        for instID in orderedInstanceIDs {
            guard let inst = instances[instID] else { continue }
            if forceClickThrough && !inst.isDragging {
                if !inst.panel.ignoresMouseEvents {
                    inst.panel.ignoresMouseEvents = true
                }
                continue
            }
            if inst.isDragging {
                if inst.panel.ignoresMouseEvents {
                    inst.panel.ignoresMouseEvents = false
                }
                continue
            }

            let panelRect = CGRect(origin: inst.position, size: panelSize)
            let hitsCharacter: Bool
            if panelRect.contains(mousePt) {
                hitsCharacter = inst.panel.canvasView.hitsCharacterSilhouette(
                    atScreenPoint: mousePt,
                    panelOrigin: inst.position
                )
            } else {
                hitsCharacter = false
            }

            let shouldIgnore = !hitsCharacter
            if inst.panel.ignoresMouseEvents != shouldIgnore {
                inst.panel.ignoresMouseEvents = shouldIgnore
            }
        }

        lootStage.refreshMouseHitMasks(at: mousePt, clickThroughEnabled: forceClickThrough)
    }

    private func panelDimensions(for scale: Double) -> (panelSize: CGSize, spritePoints: CGFloat) {
        let spritePts = round(82.0 * CGFloat(scale))
        let w = spritePts + PupCanvasView.horizontalPadding * 2
        let h = spritePts + PupCanvasView.bottomPadding + PupCanvasView.topPadding
        return (CGSize(width: w, height: h), spritePts)
    }

    private func primaryActivePlayfield() -> ResolvedScreenPlayfield {
        if cachedPlayfields.isEmpty {
            cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()
        }
        return DockAndScreenLayout.playfield(containing: NSEvent.mouseLocation, from: cachedPlayfields)
    }

    private func installSystemObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let spaceObs = wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSpaceOrDisplayTransition()
            }
        }
        let wakeObs = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.freshAfter = CompanionClock.now
                self?.nextSurfaceCheck = 0
                self?.receiveCompanion(nil)
                self?.handleSpaceOrDisplayTransition()
            }
        }
        let activated = wsCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.nextSurfaceCheck = 0
                self?.refreshCompanionPolicy()
            }
        }
        workspaceObservers = [spaceObs, wakeObs, activated]

        let screenObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.freshAfter = CompanionClock.now
                self?.nextSurfaceCheck = 0
                self?.lease.screenChanged()
                self?.refreshCompanionPolicy()
                self?.handleSpaceOrDisplayTransition()
            }
        }
        appObservers = [screenObs]
    }

    private func handleSpaceOrDisplayTransition() {
        interactionGeneration += 1
        guard spaceConfiguration.isEnabled else { return }
        recallAllPluckedTextTokens(instantUnmask: true)
        cachedPlayfields = DockAndScreenLayout.allResolvedPlayfields()
        cachedTextLines.removeAll()
        requestImmediateTextLineScan()
        let (panelSize, _) = panelDimensions(for: spaceConfiguration.pupScale)
        for instID in orderedInstanceIDs {
            guard let inst = instances[instID] else { continue }
            let pf = DockAndScreenLayout.playfield(containing: inst.position, from: cachedPlayfields)
            let walkable = pf.walkableFrame
            let floorY = walkable.minY - PupCanvasView.bottomPadding
            inst.clearAllPerches()
            inst.windowPerchCheckTimer = Double.random(in: 1.5...4.5)
            inst.anticsCooldown = min(inst.anticsCooldown, Double.random(in: 2.8...7.0))
            inst.position.x = min(max(walkable.minX, inst.position.x), max(walkable.minX, walkable.maxX - panelSize.width))
            inst.position.y = max(floorY, min(inst.position.y, walkable.maxY - panelSize.height))
            inst.panel.setFrameOrigin(inst.position)
            inst.panel.applySpaceConfiguration(spaceConfiguration)
            present(inst)
        }
    }
}

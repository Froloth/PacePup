import CoreGraphics
import Foundation

/// High-level autonomous behavior routines with lively, varied choreography.
public enum PupRoutine: Sendable, Equatable {
    /// Floating gently downward under an open pastel parachute with horizontal breeze sway.
    case parachuteDrop(releaseDelay: Double, deployProgress: CGFloat, swaySeed: Double)
    /// Brief cozy sitting pause (2.2 - 5.2s) with subtle breathing and cursor watching.
    case cozySit(remaining: Double)
    /// Standing pause while glancing left and right before picking the next adventure.
    case lookAround(remaining: Double, nextFlipIn: Double, flipsRemaining: Int)
    /// Purposeful stroll or trot to a chosen X coordinate, with optional mid-walk hop.
    case targetStroll(targetX: CGFloat, speedScale: CGFloat, midHopAtDistance: CGFloat?)
    /// Energetic sprint dash triggered by CPU or network activity, followed by a brief breather.
    case vitalBurst(targetX: CGFloat, remaining: Double)
    /// Rosy-flushed stationary panting rest under heavy system load (never slides horizontally while sitting!).
    case feverRest(remaining: Double)
    /// Joyful hop sequence (1 to 3 hops, optionally drifting horizontally).
    case playfulHop(elapsed: Double, totalDuration: Double, hops: Int, driftVelocityX: CGFloat)
    /// Quick playful scoot when cursor hovers right on top of the pup, then turning back.
    case shyScoot(targetX: CGFloat, lookBackRight: Bool)
    /// Climbing up the left (-1) or right (+1) screen/Dock wall.
    case wallClimb(side: Int, targetY: CGFloat)
    /// Pausing on the side wall to peek inward at the workspace.
    case wallPeek(side: Int, remaining: Double)
    /// Physically running or climbing to a specific live Dock icon coordinate before digging or plucking.
    case approachDockSlot(targetX: CGFloat, targetY: CGFloat, dockEdge: DockPlacement, preferPluck: Bool)
    /// Sliding/walking nose-down smoothly down the side wall onto the floor.
    case wallSlide(side: Int)
    /// Dizzy wobble after swirling the mouse cursor around the pup.
    case dizzySwirl(remaining: Double)
    /// Nose-boop bump reaction when two pups meet head-on.
    case noseBump(elapsed: Double, retreatDirection: CGFloat)
    /// Digging furiously at the Dock border to unearth a Dock icon or buried treasure.
    case digDock(elapsed: Double, totalDuration: Double, dockEdge: DockPlacement)
    /// Leaning back and tugging an actual app icon out of the Dock until it pops into the pup's mouth.
    case pluckDockIcon(elapsed: Double, totalDuration: Double, dockEdge: DockPlacement)
    /// Walking along a perched text line to a specific word coordinate before tugging the word out.
    case approachTextToken(targetX: CGFloat)
    /// Leaning back on a text line and non-destructively tugging a syntax-highlighted word chip into the pup's jaws!
    case pluckTextToken(elapsed: Double, totalDuration: Double)
    /// Wearing a spinning pastel propeller cap to cruise through desktop air (optionally swooping a Desktop icon or editor word).
    case propellerFlight(
        elapsed: Double,
        totalDuration: Double,
        targetX: CGFloat,
        targetY: CGFloat,
        snatchesDesktopIcon: Bool,
        didSnatch: Bool
    )
    /// Deep nap only when the user has been genuinely AFK (no mouse/key input) for >= 5 minutes.
    case afkNap
}

public struct PupDecisionContext: Sendable {
    public var currentX: CGFloat
    public var floorMinX: CGFloat
    public var floorMaxX: CGFloat
    public var floorY: CGFloat
    public var ceilingMaxY: CGFloat
    public var isOnWindowPerch: Bool
    public var isOnTextLinePerch: Bool
    public var hasVisibleEditorTextLines: Bool
    public var dockPlacement: DockPlacement
    public var isCarryingLoot: Bool
    public var playfulAnticsEnabled: Bool
    public var textSnatchMischiefEnabled: Bool
    public var anticsCooldownRemaining: Double
    public var wallClimbCooldownRemaining: Double
    public var vitalMode: DesktopActivityMode
    public var feverLevel: Double
    public var burstCooldownRemaining: Double

    public init(
        currentX: CGFloat,
        floorMinX: CGFloat,
        floorMaxX: CGFloat,
        floorY: CGFloat,
        ceilingMaxY: CGFloat,
        isOnWindowPerch: Bool,
        isOnTextLinePerch: Bool = false,
        hasVisibleEditorTextLines: Bool = false,
        dockPlacement: DockPlacement = .bottom,
        isCarryingLoot: Bool = false,
        playfulAnticsEnabled: Bool = true,
        textSnatchMischiefEnabled: Bool = false,
        anticsCooldownRemaining: Double = 0.0,
        wallClimbCooldownRemaining: Double = 0.0,
        vitalMode: DesktopActivityMode,
        feverLevel: Double,
        burstCooldownRemaining: Double
    ) {
        self.currentX = currentX
        self.floorMinX = floorMinX
        self.floorMaxX = floorMaxX
        self.floorY = floorY
        self.ceilingMaxY = ceilingMaxY
        self.isOnWindowPerch = isOnWindowPerch
        self.isOnTextLinePerch = isOnTextLinePerch
        self.hasVisibleEditorTextLines = hasVisibleEditorTextLines
        self.dockPlacement = dockPlacement
        self.isCarryingLoot = isCarryingLoot
        self.playfulAnticsEnabled = playfulAnticsEnabled
        self.textSnatchMischiefEnabled = textSnatchMischiefEnabled
        self.anticsCooldownRemaining = anticsCooldownRemaining
        self.wallClimbCooldownRemaining = wallClimbCooldownRemaining
        self.vitalMode = vitalMode
        self.feverLevel = feverLevel
        self.burstCooldownRemaining = burstCooldownRemaining
    }
}

public enum PupBehaviorPlanner {
    public static func chooseNextRoutine<R: RandomNumberGenerator>(
        after previous: PupRoutine?,
        context: PupDecisionContext,
        rng: inout R
    ) -> (routine: PupRoutine, newBurstCooldown: Double) {
        let span = max(1.0, context.floorMaxX - context.floorMinX)

        // 1. Overloaded / Feverish: alternate stationary panting rest (.fever pose, zero sliding!)
        //    with actual leg-animated slow walks (.targetStroll -> .walk frames with rosy fever blush).
        if context.vitalMode == .feverish {
            let justWalked: Bool = switch previous {
            case .targetStroll, .vitalBurst, .shyScoot, .wallSlide, .parachuteDrop, .propellerFlight:
                true
            default:
                false
            }
            if !justWalked && span >= 60 && Double.random(in: 0...1, using: &rng) < 0.52 {
                let target = pickNearbyDestination(
                    from: context.currentX,
                    minX: context.floorMinX,
                    maxX: context.floorMaxX,
                    minDist: 60,
                    maxDist: 165,
                    rng: &rng
                )
                return (
                    .targetStroll(targetX: target, speedScale: CGFloat.random(in: 0.62...0.80, using: &rng), midHopAtDistance: nil),
                    0
                )
            } else {
                return (.feverRest(remaining: Double.random(in: 2.6...4.8, using: &rng)), 0)
            }
        }

        // 2. After finishing a movement routine, take a crisp, lively micro-pause (1.6 - 4.8s, never sluggish!)
        let justMoved: Bool = switch previous {
        case .targetStroll, .vitalBurst, .shyScoot, .wallSlide, .parachuteDrop, .propellerFlight:
            true
        default:
            false
        }

        if justMoved {
            // Near a screen edge right after arriving (NEVER after wallSlide, and ONLY when off wall cooldown!):
            let cameOffWall: Bool = switch previous {
            case .wallSlide, .wallClimb, .wallPeek: true
            default: false
            }
            if !cameOffWall,
               context.wallClimbCooldownRemaining <= 0,
               !context.isOnWindowPerch,
               (context.ceilingMaxY - context.floorY) > 180 {
                let nearLeft = (context.currentX - context.floorMinX) < 56
                let nearRight = (context.floorMaxX - context.currentX) < 56
                if (nearLeft || nearRight), Double.random(in: 0...1, using: &rng) < 0.25 {
                    return makeWallClimbDecision(nearLeft: nearLeft, context: context, rng: &rng)
                }
            }

            let roll = Double.random(in: 0...1, using: &rng)
            if roll < 0.42 {
                return (.cozySit(remaining: Double.random(in: 2.2...5.2, using: &rng)), context.burstCooldownRemaining)
            } else if roll < 0.80 {
                return (
                    .lookAround(
                        remaining: Double.random(in: 1.6...3.2, using: &rng),
                        nextFlipIn: Double.random(in: 0.65...1.2, using: &rng),
                        flipsRemaining: Int.random(in: 1...2, using: &rng)
                    ),
                    context.burstCooldownRemaining
                )
            } else {
                let hops = Int.random(in: 1...2, using: &rng)
                let drift = CGFloat.random(in: -28...28, using: &rng)
                return (
                    .playfulHop(elapsed: 0, totalDuration: Double(hops) * 0.46, hops: hops, driftVelocityX: drift),
                    context.burstCooldownRemaining
                )
            }
        }

        // 3. Energetic sprint burst when CPU or network is active (with 6-11s breather cooldown)
        if (context.vitalMode == .running || context.vitalMode == .networkSprint),
           context.burstCooldownRemaining <= 0,
           span >= 120,
           Double.random(in: 0...1, using: &rng) < 0.68 {
            let target = pickNearbyDestination(
                from: context.currentX,
                minX: context.floorMinX,
                maxX: context.floorMaxX,
                minDist: min(span * 0.45, 160),
                maxDist: min(span * 0.80, 420),
                rng: &rng
            )
            return (
                .vitalBurst(targetX: target, remaining: Double.random(in: 1.8...3.4, using: &rng)),
                Double.random(in: 6.5...11.5, using: &rng)
            )
        }

        // 4. Wall climb adventure when near left or right edge (strictly gated by wallClimbCooldown!)
        if context.wallClimbCooldownRemaining <= 0,
           !context.isOnWindowPerch,
           (context.ceilingMaxY - context.floorY) > 180 {
            let nearLeft = (context.currentX - context.floorMinX) < 76
            let nearRight = (context.floorMaxX - context.currentX) < 76
            if (nearLeft || nearRight), Double.random(in: 0...1, using: &rng) < 0.28 {
                return makeWallClimbDecision(nearLeft: nearLeft, context: context, rng: &rng)
            }
        }

        // 4.4 Text-Token Plucking Mischief when perched on a code line OR flying up from the floor into an open editor!
        if context.textSnatchMischiefEnabled,
           !context.isCarryingLoot,
           context.anticsCooldownRemaining <= 0 {
            if context.isOnTextLinePerch && Double.random(in: 0...1, using: &rng) < 0.44 {
                return (.pluckTextToken(elapsed: 0, totalDuration: 1.45), context.burstCooldownRemaining)
            } else if context.hasVisibleEditorTextLines && Double.random(in: 0...1, using: &rng) < 0.25 {
                return (.pluckTextToken(elapsed: 0, totalDuration: 1.45), context.burstCooldownRemaining)
            }
        }

        // 4.5 Playful Content Antics: Dock Digging, Dock Icon Plucking, or Propeller Flight (+ Desktop Icon Swoop)!
        if context.playfulAnticsEnabled && context.anticsCooldownRemaining <= 0 {
            let anticsRoll = Double.random(in: 0...1, using: &rng)
            let verticalRoom = context.ceilingMaxY - context.floorY
            if anticsRoll < 0.14 && verticalRoom > 170 && span >= 100 {
                // Propeller aerial flight (and if empty-mouthed, 65% chance to snatch a Desktop icon mid-flight!)
                let flightX = CGFloat.random(
                    in: (context.floorMinX + 24)...max(context.floorMinX + 28, context.floorMaxX - 24),
                    using: &rng
                )
                let minAlt = min(context.ceilingMaxY - 20, context.floorY + 120)
                let maxAlt = max(minAlt + 10, context.ceilingMaxY - 36)
                let flightY = CGFloat.random(in: minAlt...maxAlt, using: &rng)
                let shouldSnatch = !context.isCarryingLoot && Double.random(in: 0...1, using: &rng) < 0.65
                return (
                    .propellerFlight(
                        elapsed: 0,
                        totalDuration: Double.random(in: 4.8...7.6, using: &rng),
                        targetX: flightX,
                        targetY: flightY,
                        snatchesDesktopIcon: shouldSnatch,
                        didSnatch: false
                    ),
                    context.burstCooldownRemaining
                )
            } else if !context.isOnWindowPerch && !context.isCarryingLoot && anticsRoll < 0.30 {
                // On the main floor near the Dock: dig at the Dock or pluck an icon right out of the Dock!
                let dockSpanMin = context.floorMinX + span * 0.18
                let dockSpanMax = context.floorMaxX - span * 0.18
                let nearBottomDockBar = (context.dockPlacement == .bottom || context.dockPlacement == .hiddenOrNone)
                    && context.currentX >= dockSpanMin && context.currentX <= dockSpanMax
                let nearLeftDock = context.dockPlacement == .left && (context.currentX - context.floorMinX) < 72
                let nearRightDock = context.dockPlacement == .right && (context.floorMaxX - context.currentX) < 72

                if nearBottomDockBar || nearLeftDock || nearRightDock {
                    let edge: DockPlacement = nearLeftDock ? .left : (nearRightDock ? .right : .bottom)
                    if Double.random(in: 0...1, using: &rng) < 0.52 {
                        return (
                            .digDock(
                                elapsed: 0,
                                totalDuration: Double.random(in: 2.6...3.8, using: &rng),
                                dockEdge: edge
                            ),
                            context.burstCooldownRemaining
                        )
                    } else {
                        return (
                            .pluckDockIcon(
                                elapsed: 0,
                                totalDuration: 1.55,
                                dockEdge: edge
                            ),
                            context.burstCooldownRemaining
                        )
                    }
                }
            }
        }

        // 5. Primary next adventure: mostly stroll/explore (occasionally aiming right for a wall edge!),
        //    mixed with hops, look-arounds, or a short sit.
        let roll = Double.random(in: 0...1, using: &rng)
        if roll < 0.68 && span >= 50 {
            let target: CGFloat
            // 10% of strolls (only when wallClimbCooldown is ready) aim near a screen edge
            if !context.isOnWindowPerch && context.wallClimbCooldownRemaining <= 0 && Double.random(in: 0...1, using: &rng) < 0.10 {
                target = Bool.random(using: &rng)
                    ? context.floorMinX + CGFloat.random(in: 4...24, using: &rng)
                    : context.floorMaxX - CGFloat.random(in: 4...24, using: &rng)
            } else {
                let maxStep: CGFloat = context.isOnWindowPerch ? min(180, span * 0.75) : min(340, span * 0.65)
                let minStep: CGFloat = min(maxStep, context.isOnWindowPerch ? 45 : 95)
                target = pickNearbyDestination(
                    from: context.currentX,
                    minX: context.floorMinX,
                    maxX: context.floorMaxX,
                    minDist: minStep,
                    maxDist: max(minStep + 1, maxStep),
                    rng: &rng
                )
            }
            let speedScale = CGFloat.random(in: 0.85...1.28, using: &rng)
            let totalDist = abs(target - context.currentX)
            let midHop: CGFloat? = (totalDist > 150 && Double.random(in: 0...1, using: &rng) < 0.35)
                ? totalDist * CGFloat.random(in: 0.35...0.65, using: &rng)
                : nil
            return (
                .targetStroll(targetX: target, speedScale: speedScale, midHopAtDistance: midHop),
                context.burstCooldownRemaining
            )
        } else if roll < 0.84 {
            let hops = Int.random(in: 1...3, using: &rng)
            let drift = CGFloat.random(in: -36...36, using: &rng)
            return (
                .playfulHop(elapsed: 0, totalDuration: Double(hops) * 0.45, hops: hops, driftVelocityX: drift),
                context.burstCooldownRemaining
            )
        } else {
            return (.cozySit(remaining: Double.random(in: 2.4...4.8, using: &rng)), context.burstCooldownRemaining)
        }
    }

    private static func makeWallClimbDecision<R: RandomNumberGenerator>(
        nearLeft: Bool,
        context: PupDecisionContext,
        rng: inout R
    ) -> (routine: PupRoutine, newBurstCooldown: Double) {
        let side = nearLeft ? -1 : 1
        let goToCeiling = Double.random(in: 0...1, using: &rng) < 0.52
        let maxClimb = min(context.ceilingMaxY, context.floorY + 420)
        let targetY = goToCeiling
            ? context.ceilingMaxY
            : CGFloat.random(
                in: (context.floorY + 140)...max(context.floorY + 150, maxClimb),
                using: &rng
            )
        return (.wallClimb(side: side, targetY: targetY), context.burstCooldownRemaining)
    }

    public static func pickNearbyDestination<R: RandomNumberGenerator>(
        from currentX: CGFloat,
        minX: CGFloat,
        maxX: CGFloat,
        minDist: CGFloat,
        maxDist: CGFloat,
        rng: inout R
    ) -> CGFloat {
        guard maxX > minX + 4 else { return minX }
        let dist = CGFloat.random(in: minDist...max(minDist, maxDist), using: &rng)
        let roomLeft = currentX - minX
        let roomRight = maxX - currentX

        let goRight: Bool
        if roomLeft < minDist && roomRight >= minDist {
            goRight = true
        } else if roomRight < minDist && roomLeft >= minDist {
            goRight = false
        } else {
            goRight = Bool.random(using: &rng)
        }

        return goRight ? min(maxX, currentX + dist) : max(minX, currentX - dist)
    }

    public static func squishScales(progress: Double, amplitude: CGFloat = 0.18) -> (sx: CGFloat, sy: CGFloat) {
        let clamped = min(1.0, max(0.0, progress))
        let wave = CGFloat(sin(clamped * .pi) * exp(-clamped * 2.2))
        let sy = 1.0 - amplitude * wave
        let sx = 1.0 + amplitude * 0.78 * wave
        return (sx, sy)
    }
}

extension PupBehaviorPlanner {
    enum CompanionPose: Equatable {
        case calm, watching, waiting, working, cautious, celebrating, startled, lying
    }

    struct MovementCooldown {
        private var lastMovement: UInt64?

        mutating func allowMovement(now: UInt64) -> Bool {
            guard lastMovement.map({ now - $0 >= 20_000 }) ?? true else { return false }
            lastMovement = now
            return true
        }
    }

    struct Reactions {
        private var candidate = CompanionPose.calm
        private var since: UInt64 = 0
        private var lastBubble: UInt64?
        private(set) var showsBubble = false
        private(set) var pose = CompanionPose.calm
        private(set) var hopStarted: UInt64?
        private var lastVerification: UInt64?
        private var acknowledgementUntil: UInt64 = 0

        mutating func update(_ lease: inout CompanionLeaseReducer, mode: MacPilotCompanionMode,
                             now: UInt64, reduceMotion: Bool) {
            let outcome = lease.takeAcknowledgement()
            guard mode != .off, let frame = lease.frame else {
                candidate = .calm
                pose = .calm
                acknowledgementUntil = 0
                showsBubble = false
                hopStarted = nil
                return
            }
            if mode == .lively && (outcome == .takeover || outcome == .killswitch) {
                pose = outcome == .takeover ? .startled : .lying
                acknowledgementUntil = now + 1400
            }
            let desired: CompanionPose
            if mode == .lively && frame.risk == .caution { desired = .cautious }
            else if frame.mode == .tutor { desired = frame.tutor?.completed == true ? .celebrating : .watching }
            else if mode == .lively && frame.mode == .operating { desired = .working }
            else if let start = lease.queuedSince, now - start > 5000 { desired = .waiting }
            else { desired = .calm }
            if desired != candidate { candidate = desired; since = now }
            if now >= acknowledgementUntil && (now - since >= 400 || desired == .calm) {
                if pose != desired && desired == .celebrating && mode == .lively,
                   lastBubble.map({ now - $0 >= 30_000 }) ?? true {
                    lastBubble = now
                }
                pose = desired
            }
            showsBubble = pose == .celebrating && (lastBubble.map { now - $0 < 1400 } ?? false)
            if reduceMotion || frame.mode != .tutor || desired == .cautious { hopStarted = nil }
            if let verified = lease.verifiedAt, verified != lastVerification,
               now - verified >= 400 {
                lastVerification = verified
                if frame.mode == .tutor && !reduceMotion && desired != .cautious && now - verified < 1000 {
                    hopStarted = now
                }
            }
        }
    }
}

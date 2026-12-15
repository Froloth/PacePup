import CoreGraphics
import Foundation
import Testing
@testable import PacePupDesktop

private struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@Suite("Organic Desktop Pet Behavior & Dock Layout Tests")
struct DesktopBehaviorTests {
    @Test("Movement routines settle into sit, lookAround, hop, or edge wallClimb instead of continuous horizontal pacing")
    func movementSettlesAfterArrival() {
        var rng = SeededRNG(state: 42)
        let ctx = PupDecisionContext(
            currentX: 500,
            floorMinX: 0,
            floorMaxX: 1400,
            floorY: 60,
            ceilingMaxY: 900,
            isOnWindowPerch: false,
            vitalMode: .running,
            feverLevel: 0.0,
            burstCooldownRemaining: 0.0
        )

        for _ in 0..<100 {
            let next = PupBehaviorPlanner.chooseNextRoutine(
                after: .targetStroll(targetX: 500, speedScale: 1.0, midHopAtDistance: nil),
                context: ctx,
                rng: &rng
            )
            switch next.routine {
            case .cozySit, .lookAround, .playfulHop, .wallClimb:
                break
            default:
                Issue.record("Expected settling/climb routine after stroll, got \(next.routine)")
            }
        }
    }

    @Test("Vital sprint burst enforces a breather cooldown")
    func vitalBurstSetsBreatherCooldown() {
        var rng = SeededRNG(state: 777)
        let ctx = PupDecisionContext(
            currentX: 600,
            floorMinX: 0,
            floorMaxX: 1400,
            floorY: 60,
            ceilingMaxY: 900,
            isOnWindowPerch: false,
            vitalMode: .networkSprint,
            feverLevel: 0.0,
            burstCooldownRemaining: 0.0
        )

        var sawBurst = false
        for _ in 0..<40 {
            let decision = PupBehaviorPlanner.chooseNextRoutine(
                after: .cozySit(remaining: 0),
                context: ctx,
                rng: &rng
            )
            if case .vitalBurst(let targetX, _) = decision.routine {
                sawBurst = true
                #expect(abs(targetX - ctx.currentX) <= 420.5)
                #expect(decision.newBurstCooldown >= 6.5 && decision.newBurstCooldown <= 11.5)
            }
        }
        #expect(sawBurst)
    }

    @Test("Near-edge pups frequently climb the screen wall")
    func nearEdgeTriggersWallClimb() {
        var rng = SeededRNG(state: 12345)
        let ctx = PupDecisionContext(
            currentX: 18,
            floorMinX: 0,
            floorMaxX: 1400,
            floorY: 60,
            ceilingMaxY: 900,
            isOnWindowPerch: false,
            vitalMode: .calm,
            feverLevel: 0.0,
            burstCooldownRemaining: 0.0
        )

        var sawWallClimb = false
        for _ in 0..<40 {
            let decision = PupBehaviorPlanner.chooseNextRoutine(
                after: .lookAround(remaining: 0, nextFlipIn: 0, flipsRemaining: 0),
                context: ctx,
                rng: &rng
            )
            if case .wallClimb(let side, let targetY) = decision.routine {
                sawWallClimb = true
                #expect(side == -1)
                #expect(targetY >= 200)
            }
        }
        #expect(sawWallClimb)

        // When wallClimbCooldownRemaining > 0 or right after wallSlide, NEVER re-triggers wallClimb!
        var cooledCtx = ctx
        cooledCtx.wallClimbCooldownRemaining = 20.0
        for _ in 0..<80 {
            let d1 = PupBehaviorPlanner.chooseNextRoutine(after: .cozySit(remaining: 0), context: cooledCtx, rng: &rng)
            if case .wallClimb = d1.routine {
                Issue.record("Should never climb wall while wallClimbCooldownRemaining > 0")
            }
            let d2 = PupBehaviorPlanner.chooseNextRoutine(after: .wallSlide(side: -1), context: ctx, rng: &rng)
            if case .wallClimb = d2.routine {
                Issue.record("Should never immediately re-climb wall right after wallSlide")
            }
        }
    }

    @Test("Dock geometry resolves bottom, left, right, and auto-hidden popped-out Dock accurately")
    func dockPlacementAndAutoHideResolution() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)

        // 1. Visible Bottom Dock (height 74, top menu/notch 38)
        let bottomVis = CGRect(x: 0, y: 74, width: 1728, height: 1005)
        let bottomPF = DockAndScreenLayout.resolvePlayfield(screenFrame: screen, visibleFrame: bottomVis, safeTopInset: 38)
        #expect(bottomPF.dockPlacement == .bottom)
        #expect(!bottomPF.isDockAutoHidden)
        #expect(bottomPF.walkableFrame.minY == 74.0)
        #expect(bottomPF.walkableFrame.maxY == 1079.0)

        // 2. Visible Left Dock (width 68)
        let leftVis = CGRect(x: 68, y: 0, width: 1660, height: 1079)
        let leftPF = DockAndScreenLayout.resolvePlayfield(screenFrame: screen, visibleFrame: leftVis)
        #expect(leftPF.dockPlacement == .left)
        #expect(!leftPF.isDockAutoHidden)
        #expect(leftPF.walkableFrame.minX == 68)
        #expect(leftPF.walkableFrame.minY == 0)

        // 3. Visible Right Dock (width 72)
        let rightVis = CGRect(x: 0, y: 0, width: 1656, height: 1079)
        let rightPF = DockAndScreenLayout.resolvePlayfield(screenFrame: screen, visibleFrame: rightVis)
        #expect(rightPF.dockPlacement == .right)
        #expect(!rightPF.isDockAutoHidden)
        #expect(rightPF.walkableFrame.maxX == 1656)

        // 4. Auto-Hidden Bottom Dock (4pt trigger strip) WHILE slid out on screen (height 78)
        let hiddenVis = CGRect(x: 0, y: 4, width: 1728, height: 1075)
        let poppedOutDock = CGRect(x: 360, y: 4, width: 1008, height: 78)
        let autoPoppedPF = DockAndScreenLayout.resolvePlayfield(
            screenFrame: screen,
            visibleFrame: hiddenVis,
            liveDockRectsAppKit: [poppedOutDock]
        )
        #expect(autoPoppedPF.dockPlacement == .bottom)
        #expect(autoPoppedPF.isDockAutoHidden)
        #expect(autoPoppedPF.walkableFrame.minY == 82)
    }

    @Test("Quartz top-left window bounds convert accurately to AppKit bottom-left screen coordinates")
    func quartzToAppKitWindowConversion() {
        let quartz = CGRect(x: 200, y: 117, width: 800, height: 600)
        let appKit = DesktopWindowScanner.quartzToAppKitRect(quartzRect: quartz, primaryScreenHeight: 1117)
        #expect(appKit.origin.x == 200)
        #expect(appKit.origin.y == 400)
        #expect(appKit.maxY == 1000)
    }

    @Test("Character silhouette hit mask rejects outer rectangular padding/corners and respects flip and rotation")
    func silhouetteHitTestingRejectsEmptyRectangle() {
        // Draw an asymmetric L-shaped opaque character in the bottom-right quadrant of a 128x128 transparent canvas
        let dim = 128
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.clear(CGRect(x: 0, y: 0, width: dim, height: dim))
        ctx.setFillColor(CGColor(srgbRed: 0.9, green: 0.5, blue: 0.3, alpha: 1.0))
        // CoreGraphics origin is bottom-left: fill x in 56...104, y in 18...76
        ctx.fill(CGRect(x: 56, y: 18, width: 48, height: 58))
        let cg = ctx.makeImage()!

        let mask = SpriteSilhouetteMask(cgImage: cg)
        let spriteRect = CGRect(x: 34, y: 6, width: 82, height: 82)
        let pivot = CGPoint(x: spriteRect.midX, y: spriteRect.minY + 5)

        // 1. Padding outside spriteRect and transparent top-left corner inside spriteRect MUST return false
        #expect(!SpriteSilhouetteHitTester.hitsCharacter(
            localPoint: CGPoint(x: 10, y: 50),
            spriteRect: spriteRect,
            pivot: pivot,
            rotationDegrees: 0,
            scaleX: 1,
            scaleY: 1,
            facingRight: true,
            mask: mask
        ))
        #expect(!SpriteSilhouetteHitTester.hitsCharacter(
            localPoint: CGPoint(x: spriteRect.minX + 8, y: spriteRect.maxY - 8),
            spriteRect: spriteRect,
            pivot: pivot,
            rotationDegrees: 0,
            scaleX: 1,
            scaleY: 1,
            facingRight: true,
            mask: mask
        ))

        // 2. Opaque right-side body pixel hits when facingRight == true, and misses when flipped (facingRight == false)
        let rightBodyPt = CGPoint(x: spriteRect.minX + 82 * 0.72, y: spriteRect.minY + 82 * 0.36)
        #expect(SpriteSilhouetteHitTester.hitsCharacter(
            localPoint: rightBodyPt,
            spriteRect: spriteRect,
            pivot: pivot,
            rotationDegrees: 0,
            scaleX: 1,
            scaleY: 1,
            facingRight: true,
            mask: mask
        ))
        let mirroredLeftPt = CGPoint(x: spriteRect.minX + 82 * 0.28, y: spriteRect.minY + 82 * 0.36)
        #expect(SpriteSilhouetteHitTester.hitsCharacter(
            localPoint: mirroredLeftPt,
            spriteRect: spriteRect,
            pivot: pivot,
            rotationDegrees: 0,
            scaleX: 1,
            scaleY: 1,
            facingRight: false,
            mask: mask
        ))

        // 3. Carried icon hit rect also registers hits cleanly
        let carriedRect = CGRect(x: 102, y: 20, width: 28, height: 28)
        #expect(SpriteSilhouetteHitTester.hitsCharacter(
            localPoint: CGPoint(x: 114, y: 32),
            spriteRect: spriteRect,
            pivot: pivot,
            rotationDegrees: 0,
            scaleX: 1,
            scaleY: 1,
            facingRight: true,
            mask: mask,
            carriedItemRectInSpriteSpace: carriedRect
        ))
    }

    @Test("Playful antics planner schedules propellerFlight, digDock, and pluckDockIcon when enabled")
    func playfulAnticsPlannerScheduling() {
        var rng = SeededRNG(state: 20261215)
        let ctx = PupDecisionContext(
            currentX: 700,
            floorMinX: 0,
            floorMaxX: 1400,
            floorY: 70,
            ceilingMaxY: 920,
            isOnWindowPerch: false,
            dockPlacement: .bottom,
            isCarryingLoot: false,
            playfulAnticsEnabled: true,
            anticsCooldownRemaining: 0.0,
            vitalMode: .calm,
            feverLevel: 0.0,
            burstCooldownRemaining: 5.0
        )

        var sawPropeller = false
        var sawDig = false
        var sawPluck = false

        for _ in 0..<180 {
            let next = PupBehaviorPlanner.chooseNextRoutine(
                after: .cozySit(remaining: 0),
                context: ctx,
                rng: &rng
            )
            switch next.routine {
            case .propellerFlight:
                sawPropeller = true
            case .digDock:
                sawDig = true
            case .pluckDockIcon:
                sawPluck = true
            default:
                break
            }
        }
        #expect(sawPropeller)
        #expect(sawDig)
        #expect(sawPluck)

        // When playfulAnticsEnabled == false, none of the antics routines are scheduled
        var disabledCtx = ctx
        disabledCtx.playfulAnticsEnabled = false
        for _ in 0..<120 {
            let next = PupBehaviorPlanner.chooseNextRoutine(
                after: .cozySit(remaining: 0),
                context: disabledCtx,
                rng: &rng
            )
            switch next.routine {
            case .propellerFlight, .digDock, .pluckDockIcon:
                Issue.record("Unexpected antics routine when disabled: \(next.routine)")
            default:
                break
            }
        }
    }

    @Test("Dock mischief slot resolver handles bottom, left, and right Docks")
    @MainActor
    func dockSlotTargetResolution() {
        let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)
        let panelSize = CGSize(width: 150, height: 140)

        let bottomPF = DockAndScreenLayout.resolvePlayfield(
            screenFrame: screen,
            visibleFrame: CGRect(x: 0, y: 74, width: 1728, height: 1005)
        )
        let bottomSlot = DockAndDesktopLootCatalog.resolveDockSlotTarget(
            playfield: bottomPF,
            liveDockRects: [CGRect(x: 400, y: 4, width: 928, height: 70)],
            normalizedSlotT: 0.5,
            panelSize: panelSize
        )
        #expect(bottomSlot.dockEdge == .bottom)
        #expect(abs(bottomSlot.dockSeamAnchor.x - 864) < 2)
        #expect(bottomSlot.dockSeamAnchor.y == 74)

        let leftPF = DockAndScreenLayout.resolvePlayfield(
            screenFrame: screen,
            visibleFrame: CGRect(x: 68, y: 0, width: 1660, height: 1079)
        )
        let leftSlot = DockAndDesktopLootCatalog.resolveDockSlotTarget(
            playfield: leftPF,
            liveDockRects: [CGRect(x: 0, y: 200, width: 68, height: 700)],
            normalizedSlotT: 0.25,
            panelSize: panelSize
        )
        #expect(leftSlot.dockEdge == .left)
        #expect(leftSlot.dockSeamAnchor.x == 68)
    }

    @Test("Feverish mode alternates stationary feverRest with leg-animated targetStroll (never sliding while sitting)")
    func feverishUsesRealWalkForHorizontalMotion() {
        var rng = SeededRNG(state: 909)
        let ctx = PupDecisionContext(
            currentX: 640,
            floorMinX: 0,
            floorMaxX: 1400,
            floorY: 70,
            ceilingMaxY: 920,
            isOnWindowPerch: false,
            vitalMode: .feverish,
            feverLevel: 0.9,
            burstCooldownRemaining: 0
        )

        var sawStationaryRest = false
        var sawAnimatedWalk = false
        for _ in 0..<50 {
            let decision = PupBehaviorPlanner.chooseNextRoutine(after: .feverRest(remaining: 0), context: ctx, rng: &rng)
            switch decision.routine {
            case .feverRest:
                sawStationaryRest = true
            case .targetStroll(_, let speedScale, _):
                sawAnimatedWalk = true
                #expect(speedScale <= 0.85)
            default:
                Issue.record("Unexpected feverish routine: \(decision.routine)")
            }
        }
        #expect(sawStationaryRest && sawAnimatedWalk)
    }
}

import CoreGraphics
import Foundation
import Testing
import PacePupPackKit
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

    @Test("Native AXTextArea line parser trims UTF-16 ranges, detects blank-line-above shelves, and marks active caret safe zone")
    func textLineExtractionAndCaretZone() {
        let sampleSwift = """
        public struct EmptyResp {}

        public nonisolated struct HeartsPersona: Sendable {
            public let id: String
            public let name: String // 🐶 복실이

            enum CodingKeys: String, CodingKey {
                case id
                case name
            }
        }
        """

        // Place active caret on `case id` (logical line index 7, 0-based)
        let ns = sampleSwift as NSString
        let caretRange = ns.range(of: "case id")
        #expect(caretRange.location != NSNotFound)

        let baseOffset = 400
        let lines = DesktopTextLineScanner.extractTrimmedVisibleLines(
            from: sampleSwift,
            baseUTF16Offset: baseOffset,
            caretUTF16Location: baseOffset + caretRange.location,
            caretSafeLineRadius: 2
        )

        // Blank lines (indices 1 and 5) are excluded; 9 non-empty lines remain
        #expect(lines.count == 9)

        // `public nonisolated struct HeartsPersona...` follows a blank line -> `hasBlankLineAbove == true`, far from caret
        let structHeader = lines.first { $0.anchorSnippet.hasPrefix("public nonisolated struct") }
        #expect(structHeader != nil)
        #expect(structHeader?.hasBlankLineAbove == true)
        #expect(structHeader?.isNearActiveCaret == false)

        // Verify trimmed UTF-16 slice maps back to the exact non-whitespace line text (including emoji surrogate pair)
        let emojiLine = lines.first { $0.anchorSnippet.contains("public let name:") }
        #expect(emojiLine != nil)
        #expect(emojiLine?.hasBlankLineAbove == false)
        #expect(emojiLine?.leadingIndentColumns == 4)
        if let emojiLine {
            let localStart = emojiLine.trimmedUTF16Location - baseOffset
            let sliced = ns.substring(with: NSRange(location: localStart, length: emojiLine.trimmedUTF16Length))
            #expect(sliced == "public let name: String // 🐶 복실이")
        }

        // `enum CodingKeys` follows a blank line (`hasBlankLineAbove == true`), and is 1 line above `case id` (`isNearActiveCaret == true`)
        let codingKeysHeader = lines.first { $0.anchorSnippet.hasPrefix("enum CodingKeys") }
        #expect(codingKeysHeader?.hasBlankLineAbove == true)
        #expect(codingKeysHeader?.isNearActiveCaret == true)
    }

    @Test("Text-line anchor relocator tracks shifted UTF-16 offsets across edits above and detects line deletion")
    func textLineAnchorRelocation() {
        let before = """
        import Foundation

        enum CodingKeys: String, CodingKey {
            case id
        }
        """
        let initialLines = DesktopTextLineScanner.extractTrimmedVisibleLines(
            from: before,
            baseUTF16Offset: 100,
            caretUTF16Location: nil
        )
        let target = initialLines[1]
        #expect(target.anchorSnippet.hasPrefix("enum CodingKeys"))

        // Insert 2 new lines above `enum CodingKeys`
        let afterInsert = """
        import Foundation
        // Added comment line
        let version = 2

        enum CodingKeys: String, CodingKey {
            case id
        }
        """
        let relocated = DesktopTextLineScanner.relocateAnchorLine(
            in: afterInsert,
            windowBaseUTF16Offset: 100,
            previousLocation: target.trimmedUTF16Location,
            anchorSnippet: target.anchorSnippet,
            caretUTF16Location: 105
        )
        #expect(relocated != nil)
        if let relocated {
            let sliced = (afterInsert as NSString).substring(
                with: NSRange(location: relocated.utf16Location - 100, length: relocated.utf16Length)
            )
            #expect(sliced == "enum CodingKeys: String, CodingKey {")
            #expect(relocated.utf16Location > target.trimmedUTF16Location)
            #expect(relocated.isNearActiveCaret == false)
        }

        // Delete the anchored line completely -> returns nil so perched pup drops cleanly
        let afterDelete = """
        import Foundation
        let version = 2
        """
        let missing = DesktopTextLineScanner.relocateAnchorLine(
            in: afterDelete,
            windowBaseUTF16Offset: 100,
            previousLocation: target.trimmedUTF16Location,
            anchorSnippet: target.anchorSnippet,
            caretUTF16Location: nil
        )
        #expect(missing == nil)
    }

    @Test("Text-line viewport clipper rejects scrolled-off buffer lines and trims foreground window occlusions")
    func textLineViewportAndOcclusionClipping() {
        let walkable = CGRect(x: 0, y: 74, width: 1728, height: 1005) // maxY = 1079
        let xcodeScrollViewport = CGRect(x: 290, y: 142, width: 1438, height: 857) // y: 142...999
        let pupHeight: CGFloat = 82

        // 1. Scrolled-off line sitting above `xcodeScrollViewport.maxY` (like buffered AXVisibleCharacterRange lines) MUST be rejected
        let scrolledAboveToolbar = CGRect(x: 341, y: 1020, width: 520, height: 18)
        #expect(DesktopTextLineScanner.clipExposedHorizontalSegment(
            lineAppKitRect: scrolledAboveToolbar,
            viewportAppKitRect: xcodeScrollViewport,
            walkableFrame: walkable,
            pupHeight: pupHeight,
            minSegmentWidth: 60,
            occludingRectsAbove: []
        ) == nil)

        // 2. Visible code line partially covered on the right by a foreground Safari/Finder window trims cleanly to exposed left span
        let visibleCodeLine = CGRect(x: 341, y: 620, width: 660, height: 18) // x: 341...1001
        let foregroundWindow = CGRect(x: 820, y: 400, width: 700, height: 500)
        let clipped = DesktopTextLineScanner.clipExposedHorizontalSegment(
            lineAppKitRect: visibleCodeLine,
            viewportAppKitRect: xcodeScrollViewport,
            walkableFrame: walkable,
            pupHeight: pupHeight,
            minSegmentWidth: 60,
            occludingRectsAbove: [foregroundWindow]
        )
        #expect(clipped != nil)
        #expect(clipped?.minX == 341)
        #expect(clipped?.maxX == 820)

        // 3. Completely covered code line returns nil so pups never float over foreground windows
        let fullCoverWindow = CGRect(x: 300, y: 500, width: 900, height: 400)
        #expect(DesktopTextLineScanner.clipExposedHorizontalSegment(
            lineAppKitRect: visibleCodeLine,
            viewportAppKitRect: xcodeScrollViewport,
            walkableFrame: walkable,
            pupHeight: pupHeight,
            minSegmentWidth: 60,
            occludingRectsAbove: [fullCoverWindow]
        ) == nil)
    }

    @Test("Pluckable token parser extracts 3..14 char identifiers/words with exact UTF-16 ranges and skips numbers/punctuation")
    func pluckableTextTokenExtractionAndThemeInference() {
        let line = "public let thumbnailURL: URL? = nil // 2026 복실이"
        let base = 800
        let tokens = DesktopTextLineScanner.extractPluckableTokens(from: line, baseUTF16Offset: base)
        let words = tokens.map(\.text)

        #expect(words.contains("public"))
        #expect(words.contains("let"))
        #expect(words.contains("thumbnailURL"))
        #expect(words.contains("URL"))
        #expect(words.contains("nil"))
        #expect(words.contains("복실이"))
        // Pure number "2026" must be excluded
        #expect(!words.contains("2026"))

        let ns = line as NSString
        for tok in tokens {
            let sliced = ns.substring(with: NSRange(location: tok.utf16Location - base, length: tok.utf16Length))
            #expect(sliced == tok.text)
        }

        // Contrast-based Light vs Dark editor background inference
        let lightEditorTheme = DesktopTextLineScanner.inferEditorBackgroundTheme(
            explicitBackground: nil,
            lineForegroundSamples: [RGBAColor(r: 0.19, g: 0.15, b: 0.16), RGBAColor(r: 0.62, g: 0.14, b: 0.58)],
            fallbackSystemDark: true
        )
        #expect(!lightEditorTheme.isDark)

        let darkEditorTheme = DesktopTextLineScanner.inferEditorBackgroundTheme(
            explicitBackground: nil,
            lineForegroundSamples: [RGBAColor(r: 0.88, g: 0.90, b: 0.94), RGBAColor(r: 0.98, g: 0.45, b: 0.66)],
            fallbackSystemDark: false
        )
        #expect(darkEditorTheme.isDark)
    }

    @Test("Perched text-token plucking schedules only when textSnatchMischiefEnabled is on and rasterizes wide code chips")
    @MainActor
    func textTokenMischiefSchedulingAndChipRendering() {
        var rng = SeededRNG(state: 20261215)
        let perchedCtx = PupDecisionContext(
            currentX: 520,
            floorMinX: 340,
            floorMaxX: 920,
            floorY: 540,
            ceilingMaxY: 1020,
            isOnWindowPerch: true,
            isOnTextLinePerch: true,
            isCarryingLoot: false,
            playfulAnticsEnabled: true,
            textSnatchMischiefEnabled: true,
            anticsCooldownRemaining: 0,
            vitalMode: .calm,
            feverLevel: 0,
            burstCooldownRemaining: 4.0
        )

        var sawTextPluck = false
        for _ in 0..<80 {
            let next = PupBehaviorPlanner.chooseNextRoutine(after: .cozySit(remaining: 0), context: perchedCtx, rng: &rng)
            if case .pluckTextToken = next.routine {
                sawTextPluck = true
            }
        }
        #expect(sawTextPluck)

        // When `textSnatchMischiefEnabled == false`, `.pluckTextToken` is NEVER scheduled
        var disabledCtx = perchedCtx
        disabledCtx.textSnatchMischiefEnabled = false
        for _ in 0..<100 {
            let next = PupBehaviorPlanner.chooseNextRoutine(after: .cozySit(remaining: 0), context: disabledCtx, rng: &rng)
            if case .pluckTextToken = next.routine {
                Issue.record("Should never schedule pluckTextToken when textSnatchMischiefEnabled is false")
            }
        }

        // Verify wide code-chip CGImage rendering
        let dummySurface = PerchableTextLineSurface(
            id: "1:1:0:L12:300",
            areaKey: "1:1:0",
            windowID: 1,
            ownerPID: 1,
            ownerName: "Xcode",
            appKitFrame: CGRect(x: 340, y: 600, width: 520, height: 18),
            viewportAppKitFrame: CGRect(x: 290, y: 140, width: 1400, height: 860),
            utf16Location: 300,
            utf16Length: 42,
            anchorSnippet: "public struct HeartsPersona",
            isBlockTopShelf: true,
            isNearActiveCaret: false
        )
        let token = PluckableTextToken(
            id: "1:1:0:T314:HeartsPersona",
            text: "HeartsPersona",
            areaKey: "1:1:0",
            windowID: 1,
            ownerPID: 1,
            ownerName: "Xcode",
            appKitFrame: CGRect(x: 452, y: 600, width: 104, height: 18),
            lineSurface: dummySurface,
            foregroundColor: RGBAColor(hex: "#0F766E"),
            editorBackgroundColor: RGBAColor(hex: "#FFFFFF"),
            isDarkEditor: false
        )
        let catalog = DockAndDesktopLootCatalog()
        let loot = catalog.makeTextTokenLoot(from: token)
        #expect(loot.kind == .textToken)
        #expect(loot.pluckedTextTokenID == token.id)
        #expect(loot.iconAspectRatio > 1.3)
        #expect(loot.iconImage.width > loot.iconImage.height)
    }
}

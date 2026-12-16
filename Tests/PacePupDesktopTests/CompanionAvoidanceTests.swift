import Foundation
import Testing
@testable import PacePupDesktop

struct CompanionAvoidanceTests {
    let panel = CGRect(x: 90, y: 90, width: 20, height: 20)
    let display = CGRect(x: 0, y: 0, width: 200, height: 200)

    @Test func nearestAndTie() {
        let target = CompanionAvoidance.placement(panel: panel, displays: [display], avoid: [panel])
        #expect(target == panel.offsetBy(dx: -44, dy: 0))
        let closer = panel.offsetBy(dx: 4, dy: 0)
        #expect(CompanionAvoidance.placement(panel: closer, displays: [display], avoid: [panel]) == panel.offsetBy(dx: 44, dy: 0))
    }

    @Test func displayGap() {
        let left = display.offsetBy(dx: -140, dy: 0)
        let right = display.offsetBy(dx: 140, dy: 0)
        for screens in [[left,right], [right,left]] {
            #expect(CompanionAvoidance.placement(panel: panel, displays: screens, avoid: [])?.minX == 40)
            #expect(!CompanionAvoidance.safePath(from: panel.offsetBy(dx: -60, dy: 0),
                to: panel.offsetBy(dx: 60, dy: 0), displays: screens, avoid: []))
        }
    }

    @Test func fullFootprintAndPath() {
        let left = panel.offsetBy(dx: -60, dy: 0)
        #expect(CompanionAvoidance.placement(panel: panel, displays: [display], avoid: [display]) == nil)
        #expect(CompanionAvoidance.placement(panel: left, carried: panel, displays: [display], avoid: [panel]) != left)
        #expect(!CompanionAvoidance.safePath(from: left, to: panel.offsetBy(dx: 60, dy: 0), displays: [display], avoid: [panel]))
        #expect(CompanionAvoidance.safePath(from: left, to: left.offsetBy(dx: 0, dy: 30), displays: [display], avoid: [panel]))
    }
}

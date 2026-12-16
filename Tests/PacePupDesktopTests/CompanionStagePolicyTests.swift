import Foundation
import Testing
@testable import PacePupDesktop
@testable import PacePupMenuBar

struct CompanionStagePolicyTests {
    @Test func restrictiveTransitionInvalidatesOutstandingWork() throws {
        for mode in ["foreground", "approval", "protected"] {
            var reducer = CompanionLeaseReducer()
            let frame = try snapshot(mode)
            #expect(reducer.accept(frame, now: 100) == true)
            let policy = reducer.policy(localProtected: false, overlay: false, primaryHeight: 900)
            #expect(policy.hidden)
            var live = CompanionStagePolicy()
            var generation: UInt64 = 4
            let original = generation
            _ = live.transition(to: policy, generation: &generation)
            #expect(!live.acceptsScan(generation, current: generation))
            #expect(generation > original)
            reducer.reset()
            let resumed = reducer.policy(localProtected: false, overlay: false, primaryHeight: 900)
            _ = live.transition(to: resumed, generation: &generation)
            #expect(!live.acceptsScan(original, current: generation))
            #expect(live.acceptsScan(generation, current: generation))
        }
    }

    @Test func failedUnhidePersistsForRetry() throws {
        var journal = MischiefRestoreJournal(desktopFiles: ["a","b"].map {
            .init(fullPath: $0, itemName: $0, originalQuartzX: 1, originalQuartzY: 2)
        })
        journal.restore { if $0 == "b" { throw CocoaError(.fileWriteNoPermission) } }
        var saved = try JSONDecoder().decode(MischiefRestoreJournal.self, from: JSONEncoder().encode(journal))
        #expect(saved.desktopFiles.map(\.fullPath) == ["b"])
        saved.restore(path: "b") { _ in throw CocoaError(.fileNoSuchFile) }
        #expect(!saved.isEmpty)
        saved.restore { _ in }
        #expect(saved.isEmpty)
    }

    @Test func preferenceMigration() throws {
        let old = Data(#"{"clickThroughEnabled":true,"pupScale":1.25}"#.utf8)
        var prefs = try JSONDecoder().decode(PersistedAppPreferences.self, from: old)
        #expect(prefs.macPilotCompanionMode == .off)
        #expect(prefs.clickThroughEnabled && prefs.pupScale == 1.25)
        prefs.macPilotCompanionMode = .lively
        let restored = try JSONDecoder().decode(PersistedAppPreferences.self, from: JSONEncoder().encode(prefs))
        #expect(restored == prefs)
    }
}

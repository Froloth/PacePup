import Foundation
import Testing
@testable import PacePupDesktop

struct CompanionLeaseTests {
    @Test func monotonicExpiryAndReplay() throws {
        var lease = CompanionLeaseReducer()
        let frame = try snapshot("foreground")
        #expect(lease.accept(frame, now: 200) == true)
        #expect(lease.accept(frame, now: 201) == false)
        let old = try snapshot("idle", seq: 6)
        #expect(lease.accept(old, now: 201) == false)
        lease.expire(at: 3099)
        #expect(lease.frame?.mode == .foreground)
        lease.expire(at: 3100)
        #expect(lease.frame == nil)
        #expect(lease.accept(old, now: 3100) == false)
        #expect(lease.accept(frame, now: 3100) == false)
        let fresh = try snapshot("queued", seq: 1, at: 3200, extra: ["epoch": UUID().uuidString])
        #expect(lease.accept(fresh, now: 3199) == false)
        #expect(lease.accept(fresh, now: 3200) == true)
        #expect(lease.accept(old, now: 3200) == false)
        lease.reset()
        #expect(lease.frame == nil)
        #expect(lease.accept(old, now: 3200) == true)
        lease.screenChanged()
        #expect(!lease.policy(localProtected: false, overlay: false, primaryHeight: 900).hidden)
        lease.expire(at: 50000)
        #expect(lease.frame?.mode == .idle)
    }

    @Test func priorityAndLocalOverride() throws {
        for (mode, priority) in ["idle":0, "queued":40, "observing":50, "operating":70,
                                 "tutor":60, "foreground":80, "approval":90, "protected":90] {
            var lease = CompanionLeaseReducer()
            let frame = try snapshot(mode)
            #expect(lease.accept(frame, now: 100) == true)
            let policy = lease.policy(localProtected: false, overlay: false, primaryHeight: 900)
            #expect(policy.priority == priority)
            #expect(policy.hidden == (priority >= 80))
            #expect(policy.clickThrough == (priority >= 60))
            #expect(policy.yieldLevel == (priority >= 60))
            #expect(lease.policy(localProtected: true, overlay: false, primaryHeight: 900).priority == 100)
            lease.reset()
            #expect(lease.policy(localProtected: false, overlay: true, primaryHeight: 900).yieldLevel)
        }
    }

    @Test func mismatchAndScreenChange() throws {
        var lease = CompanionLeaseReducer()
        let frame = try snapshot("tutor", extra: ["primaryHeight": 900, "avoid": [[0,0,10,10]]])
        #expect(lease.accept(frame, now: 100) == true)
        #expect(lease.policy(localProtected: false, overlay: false, primaryHeight: 880).hidden)
        lease.screenChanged()
        #expect(lease.policy(localProtected: false, overlay: false, primaryHeight: 900).hidden)
        let fresh = try snapshot("operating", seq: 8)
        #expect(lease.accept(fresh, now: 101) == true)
        #expect(!lease.policy(localProtected: false, overlay: false, primaryHeight: 900).hidden)
    }

    @Test func outcomeAndCaution() throws {
        for outcome in ["takeover", "killswitch"] {
            var lease = CompanionLeaseReducer()
            var reactions = PupBehaviorPlanner.Reactions()
            let start = try snapshot("foreground", extra: ["risk":"caution"])
            #expect(lease.accept(start, now: 100) == true)
            reactions.update(&lease, mode: .lively, now: 100, reduceMotion: false)
            #expect(reactions.pose == .calm)
            reactions.update(&lease, mode: .lively, now: 500, reduceMotion: false)
            #expect(reactions.pose == .cautious)
            #expect(lease.policy(localProtected: false, overlay: false, primaryHeight: 900).hidden)
            let finish = try snapshot("idle", seq: 8, at: 600, extra: ["ttlMs":3000,"outcome":outcome])
            #expect(lease.accept(finish, now: 600) == true)
            reactions.update(&lease, mode: .lively, now: 600, reduceMotion: true)
            #expect(reactions.pose == (outcome == "takeover" ? .startled : .lying))
            reactions.update(&lease, mode: .lively, now: 2000, reduceMotion: true)
            #expect(reactions.pose == .calm)
        }
    }

    @Test func queuedDebounceAndOptIn() throws {
        var lease = CompanionLeaseReducer()
        var reactions = PupBehaviorPlanner.Reactions()
        for i in 0...2 {
            let frame = try snapshot("observing", seq: UInt64(i), at: UInt64(i * 2400), extra: ["queued":true])
            #expect(lease.accept(frame, now: frame.issuedMs) == true)
        }
        reactions.update(&lease, mode: .subtle, now: 5001, reduceMotion: false)
        reactions.update(&lease, mode: .subtle, now: 5400, reduceMotion: false)
        #expect(reactions.pose == .calm)
        reactions.update(&lease, mode: .subtle, now: 5401, reduceMotion: false)
        #expect(reactions.pose == .waiting)
        reactions.update(&lease, mode: .off, now: 5402, reduceMotion: false)
        #expect(reactions.pose == .calm)
    }

    @Test func verifiedCooldownAndMotion() throws {
        var lease = CompanionLeaseReducer()
        for (seq, time) in [100, 2100, 4100].enumerated() {
            let tutor: [String: Any] = ["tone":"verified","stepVerified":true,"completed":seq == 2,
                                        "resolution":"focused","current":seq + 1,"total":3]
            let frame = try snapshot("tutor", seq: UInt64(seq), at: UInt64(time), extra: ["tutor":tutor])
            #expect(lease.accept(frame, now: frame.issuedMs) == true)
            #expect(lease.verifiedAt == (seq == 2 ? 4100 : 100))
        }
        for reduced in [true,false] {
            var reactions = PupBehaviorPlanner.Reactions()
            reactions.update(&lease, mode: .subtle, now: 4100, reduceMotion: reduced)
            reactions.update(&lease, mode: .subtle, now: 4500, reduceMotion: reduced)
            #expect(reactions.pose == .celebrating)
            #expect((reactions.hopStarted == nil) == reduced)
        }
    }

    @Test func rateLimits() throws {
        var movement = PupBehaviorPlanner.MovementCooldown()
        #expect(movement.allowMovement(now: 100) == true)
        #expect(movement.allowMovement(now: 20099) == false)
        #expect(movement.allowMovement(now: 20100) == true)
        var reactions = PupBehaviorPlanner.Reactions()
        var lease = CompanionLeaseReducer()
        for time: UInt64 in [100, 5100, 30100] {
            lease.expire(at: time)
            reactions.update(&lease, mode: .lively, now: time, reduceMotion: false)
            let tutor: [String: Any] = ["tone":"verified","stepVerified":true,"completed":true,
                                        "resolution":"focused","current":1,"total":1]
            let frame = try snapshot("tutor", seq: time, at: time, extra: ["tutor": tutor])
            #expect(lease.accept(frame, now: time) == true)
            reactions.update(&lease, mode: .lively, now: time, reduceMotion: false)
            reactions.update(&lease, mode: .lively, now: time + 400, reduceMotion: false)
            #expect(reactions.showsBubble == (time != 5100))
        }
    }
}

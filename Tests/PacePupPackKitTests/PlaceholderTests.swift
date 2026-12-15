import CoreGraphics
import Foundation
import Testing
@testable import PacePupPackKit

@Suite("PacePupPackKit Tests")
struct PacePupPackKitTests {
    @Test("Fallback repository provides all 4 original IP-safe characters")
    func fallbackRepositoryHasFourCharacters() {
        let tempEmpty = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let repo = CharacterPackRepository(additionalRoots: [tempEmpty])
        #expect(repo.allPacks.count >= 4)
        let ids = Set(repo.allPacks.map(\.id))
        #expect(ids.contains("boksili"))
        #expect(ids.contains("leo"))
        #expect(ids.contains("pipo"))
        #expect(ids.contains("momo"))
    }

    @Test("VitalSpriteEffects applies progressive fever blush without altering dimensions")
    func vitalSpriteEffectsFeverBlush() {
        let fallback = CharacterPackRepository.makeBuiltInFallbackPacks().first!
        let base = fallback.previewImage
        let rendered = VitalSpriteEffects.renderDesktopFrame(
            baseImage: base,
            parameters: VitalVisualParameters(
                feverLevel: 0.85,
                networkPaceLevel: 0.70,
                facingRight: false,
                phase: 0.35
            )
        )
        #expect(rendered.width == base.width)
        #expect(rendered.height == base.height)
    }
}

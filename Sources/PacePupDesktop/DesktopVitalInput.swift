import CoreGraphics
import Foundation
import PacePupPackKit

public enum DesktopActivityMode: String, Codable, Sendable, CaseIterable {
    case resting
    case calm
    case walking
    case running
    case networkSprint
    case feverish
}

public struct DesktopVitalInput: Codable, Sendable, Equatable {
    public var mode: DesktopActivityMode
    public var feverLevel: Double
    public var networkPaceLevel: Double
    public var moveSpeedPointsPerSec: Double
    public var animationCadenceFPS: Double
    public var bubbleText: String?

    public init(
        mode: DesktopActivityMode = .calm,
        feverLevel: Double = 0.0,
        networkPaceLevel: Double = 0.0,
        moveSpeedPointsPerSec: Double = 46.0,
        animationCadenceFPS: Double = 6.0,
        bubbleText: String? = nil
    ) {
        self.mode = mode
        self.feverLevel = min(1.0, max(0.0, feverLevel))
        self.networkPaceLevel = min(1.0, max(0.0, networkPaceLevel))
        self.moveSpeedPointsPerSec = min(240.0, max(12.0, moveSpeedPointsPerSec))
        self.animationCadenceFPS = min(24.0, max(2.0, animationCadenceFPS))
        self.bubbleText = bubbleText
    }
}

public struct DesktopSpaceConfiguration: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var followsAllDesktopSpaces: Bool
    public var followsFullScreenApps: Bool
    public var clickThroughEnabled: Bool
    public var pupScale: Double
    public var showsStatusBubbles: Bool
    public var playfulAnticsEnabled: Bool
    public var textLinePerchingEnabled: Bool
    public var textSnatchMischiefEnabled: Bool

    public init(
        isEnabled: Bool = true,
        followsAllDesktopSpaces: Bool = true,
        followsFullScreenApps: Bool = true,
        clickThroughEnabled: Bool = false,
        pupScale: Double = 1.0,
        showsStatusBubbles: Bool = true,
        playfulAnticsEnabled: Bool = true,
        textLinePerchingEnabled: Bool = true,
        textSnatchMischiefEnabled: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.followsAllDesktopSpaces = followsAllDesktopSpaces
        self.followsFullScreenApps = followsFullScreenApps
        self.clickThroughEnabled = clickThroughEnabled
        self.pupScale = min(1.8, max(0.6, pupScale))
        self.showsStatusBubbles = showsStatusBubbles
        self.playfulAnticsEnabled = playfulAnticsEnabled
        self.textLinePerchingEnabled = textLinePerchingEnabled
        self.textSnatchMischiefEnabled = textSnatchMischiefEnabled
    }
}

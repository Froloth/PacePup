import Foundation
import CoreGraphics

public enum CharacterAnimationKind: String, Codable, Sendable, CaseIterable {
    case idle
    case walk
    case run
    case sit
    case dangle
    case fever
    case happy
}

public struct CharacterPalette: Codable, Sendable, Equatable {
    public var accentHex: String
    public var feverTintHex: String

    public init(accentHex: String = "#34D399", feverTintHex: String = "#EF4444") {
        self.accentHex = accentHex
        self.feverTintHex = feverTintHex
    }
}

public struct CharacterDesktopSpec: Codable, Sendable, Equatable {
    public var canvasSize: [Int]
    public var defaultScale: Double
    public var footInsetBottomPx: Int
    public var facesRightByDefault: Bool
    public var animations: [String: [String]]

    public init(
        canvasSize: [Int] = [160, 160],
        defaultScale: Double = 0.58,
        footInsetBottomPx: Int = 10,
        facesRightByDefault: Bool = true,
        animations: [String: [String]]
    ) {
        self.canvasSize = canvasSize
        self.defaultScale = defaultScale
        self.footInsetBottomPx = footInsetBottomPx
        self.facesRightByDefault = facesRightByDefault
        self.animations = animations
    }

    public func framePaths(for kind: CharacterAnimationKind) -> [String] {
        if let paths = animations[kind.rawValue], !paths.isEmpty {
            return paths
        }
        return animations[CharacterAnimationKind.idle.rawValue] ?? []
    }

    public var pixelSize: CGSize {
        let w = canvasSize.first ?? 160
        let h = canvasSize.count > 1 ? canvasSize[1] : w
        return CGSize(width: max(32, w), height: max(32, h))
    }
}

public struct CharacterMenuBarSpec: Codable, Sendable, Equatable {
    public var canvasSize: [Int]
    public var pointSize: [Int]
    public var colorFrames: [String]
    public var feverFrames: [String]
    public var templateFrames: [String]
    public var sleepingTemplateFrame: String?

    public init(
        canvasSize: [Int] = [44, 36],
        pointSize: [Int] = [22, 18],
        colorFrames: [String],
        feverFrames: [String],
        templateFrames: [String],
        sleepingTemplateFrame: String? = nil
    ) {
        self.canvasSize = canvasSize
        self.pointSize = pointSize
        self.colorFrames = colorFrames
        self.feverFrames = feverFrames
        self.templateFrames = templateFrames
        self.sleepingTemplateFrame = sleepingTemplateFrame
    }

    public var displayPointSize: CGSize {
        let w = pointSize.first ?? 22
        let h = pointSize.count > 1 ? pointSize[1] : 18
        return CGSize(width: max(16, w), height: max(16, h))
    }
}

public struct CharacterManifest: Codable, Sendable, Equatable, Identifiable {
    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var localizedNames: [String: String]
    public var tagline: [String: String]
    public var author: String
    public var license: String
    public var palette: CharacterPalette
    public var desktop: CharacterDesktopSpec
    public var menuBar: CharacterMenuBarSpec
    public var preview: String

    public init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        localizedNames: [String: String],
        tagline: [String: String],
        author: String = "Froloth",
        license: String = "CC-BY-4.0",
        palette: CharacterPalette = .init(),
        desktop: CharacterDesktopSpec,
        menuBar: CharacterMenuBarSpec,
        preview: String = "preview.png"
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.localizedNames = localizedNames
        self.tagline = tagline
        self.author = author
        self.license = license
        self.palette = palette
        self.desktop = desktop
        self.menuBar = menuBar
        self.preview = preview
    }

    public func displayName(localeIdentifier: String = Locale.current.identifier) -> String {
        if localeIdentifier.lowercased().hasPrefix("ko"), let ko = localizedNames["ko"], !ko.isEmpty {
            return ko
        }
        return localizedNames["en"] ?? name
    }

    public func displayTagline(localeIdentifier: String = Locale.current.identifier) -> String {
        if localeIdentifier.lowercased().hasPrefix("ko"), let ko = tagline["ko"], !ko.isEmpty {
            return ko
        }
        return tagline["en"] ?? tagline.values.first ?? ""
    }
}

public struct CharacterCatalogEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var localizedNames: [String: String]
    public var tagline: [String: String]
    public var manifestPath: String
    public var previewPath: String

    public init(
        id: String,
        name: String,
        localizedNames: [String: String],
        tagline: [String: String],
        manifestPath: String,
        previewPath: String
    ) {
        self.id = id
        self.name = name
        self.localizedNames = localizedNames
        self.tagline = tagline
        self.manifestPath = manifestPath
        self.previewPath = previewPath
    }
}

public struct CharacterCatalog: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var defaultCharacterID: String
    public var characters: [CharacterCatalogEntry]

    public init(
        schemaVersion: Int = 1,
        defaultCharacterID: String = "boksili",
        characters: [CharacterCatalogEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.defaultCharacterID = defaultCharacterID
        self.characters = characters
    }
}

import AppKit
import CoreGraphics
import Foundation
import ImageIO

public struct LoadedCharacterPack: Sendable, Identifiable {
    public let manifest: CharacterManifest
    public let rootURL: URL?
    public let previewImage: CGImage
    public let desktopFrames: [CharacterAnimationKind: [CGImage]]
    public let menuBarColorFrames: [CGImage]
    public let menuBarFeverFrames: [CGImage]
    public let menuBarTemplateFrames: [CGImage]
    public let sleepingTemplateFrame: CGImage

    public var id: String { manifest.id }

    public func frames(for kind: CharacterAnimationKind) -> [CGImage] {
        if let list = desktopFrames[kind], !list.isEmpty {
            return list
        }
        return desktopFrames[.idle] ?? [previewImage]
    }

    @MainActor
    public func menuBarNSImages(mode: MenuBarSpriteVariant) -> [NSImage] {
        let pointSize = manifest.menuBar.displayPointSize
        let cgFrames: [CGImage]
        let isTemplate: Bool
        switch mode {
        case .color:
            cgFrames = menuBarColorFrames
            isTemplate = false
        case .fever:
            cgFrames = menuBarFeverFrames.isEmpty ? menuBarColorFrames : menuBarFeverFrames
            isTemplate = false
        case .template:
            cgFrames = menuBarTemplateFrames
            isTemplate = true
        case .sleepingTemplate:
            cgFrames = [sleepingTemplateFrame]
            isTemplate = true
        }
        return cgFrames.map { cg in
            let img = NSImage(cgImage: cg, size: pointSize)
            img.isTemplate = isTemplate
            return img
        }
    }
}

public enum MenuBarSpriteVariant: String, Codable, Sendable {
    case color
    case fever
    case template
    case sleepingTemplate
}

public final class CharacterPackRepository: @unchecked Sendable {
    private let lock = NSLock()
    private var cachedPacks: [String: LoadedCharacterPack] = [:]
    private var orderedIDs: [String] = []
    private let searchRoots: [URL]

    public init(additionalRoots: [URL] = []) {
        self.searchRoots = Self.discoverSearchRoots(additionalRoots: additionalRoots)
        reload()
    }

    public static func discoverSearchRoots(additionalRoots: [URL] = []) -> [URL] {
        var roots: [URL] = additionalRoots
        let fm = FileManager.default

        if let envPath = ProcessInfo.processInfo.environment["PACEPUP_CHARACTERS_DIR"], !envPath.isEmpty {
            roots.append(URL(fileURLWithPath: envPath))
        }

        if let resourceURL = Bundle.main.resourceURL {
            roots.append(resourceURL.appendingPathComponent("Characters", isDirectory: true))
            roots.append(resourceURL.appendingPathComponent("pacepup-characters", isDirectory: true))
        }

        if let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            roots.append(
                appSupport
                    .appendingPathComponent("PacePup", isDirectory: true)
                    .appendingPathComponent("Characters", isDirectory: true)
            )
        }

        // Walk ancestors of current working directory and executable bundle to locate sibling `pacepup-characters`
        let seeds = [
            URL(fileURLWithPath: fm.currentDirectoryPath),
            Bundle.main.bundleURL
        ]
        for seed in seeds {
            var cursor = seed.standardizedFileURL
            for _ in 0..<6 {
                let candidate = cursor.appendingPathComponent("pacepup-characters", isDirectory: true)
                if fm.fileExists(atPath: candidate.path) {
                    roots.append(candidate)
                }
                let parent = cursor.deletingLastPathComponent()
                if parent.path == cursor.path { break }
                cursor = parent
            }
        }

        var seen = Set<String>()
        return roots.filter { url in
            let key = url.standardizedFileURL.path
            return seen.insert(key).inserted
        }
    }

    public func reload() {
        var discovered: [String: LoadedCharacterPack] = [:]
        var order: [String] = []
        let fm = FileManager.default

        for root in searchRoots {
            // Check catalog.json first
            let catalogURL = root.appendingPathComponent("catalog.json")
            if let data = try? Data(contentsOf: catalogURL),
               let catalog = try? JSONDecoder().decode(CharacterCatalog.self, from: data) {
                for entry in catalog.characters where discovered[entry.id] == nil {
                    let manifestURL = root.appendingPathComponent(entry.manifestPath)
                    if let pack = try? Self.loadPack(manifestURL: manifestURL) {
                        discovered[pack.id] = pack
                        order.append(pack.id)
                    }
                }
            }

            // Also scan packs/*/character.json directly
            let packsDir = fm.fileExists(atPath: root.appendingPathComponent("packs").path)
                ? root.appendingPathComponent("packs", isDirectory: true)
                : root
            if let children = try? fm.contentsOfDirectory(at: packsDir, includingPropertiesForKeys: nil) {
                for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    let manifestURL = child.appendingPathComponent("character.json")
                    guard fm.fileExists(atPath: manifestURL.path),
                          let pack = try? Self.loadPack(manifestURL: manifestURL),
                          discovered[pack.id] == nil else {
                        continue
                    }
                    discovered[pack.id] = pack
                    order.append(pack.id)
                }
            }
        }

        if discovered.isEmpty {
            for fallback in Self.makeBuiltInFallbackPacks() {
                discovered[fallback.id] = fallback
                order.append(fallback.id)
            }
        }

        lock.lock()
        self.cachedPacks = discovered
        self.orderedIDs = order
        lock.unlock()
    }

    public var allPacks: [LoadedCharacterPack] {
        lock.lock()
        defer { lock.unlock() }
        return orderedIDs.compactMap { cachedPacks[$0] }
    }

    public func pack(id: String) -> LoadedCharacterPack? {
        lock.lock()
        defer { lock.unlock() }
        return cachedPacks[id] ?? orderedIDs.first.flatMap { cachedPacks[$0] }
    }

    public static func loadPack(manifestURL: URL) throws -> LoadedCharacterPack {
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(CharacterManifest.self, from: data)
        let packRoot = manifestURL.deletingLastPathComponent()

        func loadCG(_ relativePath: String) -> CGImage? {
            let url = packRoot.appendingPathComponent(relativePath)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }

        var desktopFrames: [CharacterAnimationKind: [CGImage]] = [:]
        for kind in CharacterAnimationKind.allCases {
            let loaded = manifest.desktop.framePaths(for: kind).compactMap(loadCG)
            if !loaded.isEmpty {
                desktopFrames[kind] = loaded
            }
        }

        let fallbackFrame = desktopFrames[.idle]?.first
            ?? desktopFrames.values.first?.first
            ?? makeFallbackPupCGImage(
                size: CGSize(width: 160, height: 160),
                primaryHex: "#FFF7ED",
                accentHex: manifest.palette.accentHex,
                phase: 0,
                fever: false,
                template: false
            )

        let preview = loadCG(manifest.preview) ?? fallbackFrame

        let colorFrames = manifest.menuBar.colorFrames.compactMap(loadCG)
        let feverFrames = manifest.menuBar.feverFrames.compactMap(loadCG)
        let templateFrames = manifest.menuBar.templateFrames.compactMap(loadCG)
        let sleepFrame = manifest.menuBar.sleepingTemplateFrame.flatMap(loadCG)
            ?? templateFrames.first
            ?? makeFallbackPupCGImage(
                size: CGSize(width: 44, height: 36),
                primaryHex: "#000000",
                accentHex: "#000000",
                phase: 0,
                fever: false,
                template: true
            )

        return LoadedCharacterPack(
            manifest: manifest,
            rootURL: packRoot,
            previewImage: preview,
            desktopFrames: desktopFrames.isEmpty ? [.idle: [fallbackFrame]] : desktopFrames,
            menuBarColorFrames: colorFrames.isEmpty ? [fallbackFrame] : colorFrames,
            menuBarFeverFrames: feverFrames.isEmpty ? (colorFrames.isEmpty ? [fallbackFrame] : colorFrames) : feverFrames,
            menuBarTemplateFrames: templateFrames.isEmpty ? [sleepFrame] : templateFrames,
            sleepingTemplateFrame: sleepFrame
        )
    }

    // MARK: - Built-in Fallback Vector Pup (used only if external pack directory is absent in isolated tests)

    public static func makeBuiltInFallbackPacks() -> [LoadedCharacterPack] {
        let specs: [(id: String, ko: String, en: String, fur: String, accent: String, taglineKo: String)] = [
            ("boksili", "복실이", "Boksili", "#FFFBEB", "#34D399", "네잎클로버 스카프를 두른 성실한 복실 강아지"),
            ("leo", "레오", "Leo", "#FDBA74", "#38BDF8", "별 스카프를 매고 묵묵히 달리는 골든 여우곰"),
            ("pipo", "피포", "Pipo", "#99F6E4", "#FACC15", "노란 우비 망토를 입은 민트 아기 공룡물범"),
            ("momo", "모모", "Momo", "#FDA4AF", "#4ADE80", "새싹을 머리에 단 발랄한 코랄 사막여우 시바")
        ]
        return specs.map { item in
            let manifest = CharacterManifest(
                id: item.id,
                name: item.en,
                localizedNames: ["ko": item.ko, "en": item.en],
                tagline: ["ko": item.taglineKo, "en": item.en],
                palette: CharacterPalette(accentHex: item.accent, feverTintHex: "#EF4444"),
                desktop: CharacterDesktopSpec(animations: [
                    "idle": ["desktop/idle_0.png", "desktop/idle_1.png"],
                    "walk": ["desktop/walk_0.png", "desktop/walk_1.png"],
                    "run": ["desktop/run_0.png", "desktop/run_1.png"],
                    "sit": ["desktop/sit_0.png"],
                    "dangle": ["desktop/dangle_0.png"],
                    "fever": ["desktop/fever_0.png", "desktop/fever_1.png"],
                    "happy": ["desktop/happy_0.png"]
                ]),
                menuBar: CharacterMenuBarSpec(
                    colorFrames: ["menubar/color_run_0.png", "menubar/color_run_1.png"],
                    feverFrames: ["menubar/fever_run_0.png", "menubar/fever_run_1.png"],
                    templateFrames: ["menubar/template_run_0.png", "menubar/template_run_1.png"],
                    sleepingTemplateFrame: "menubar/template_sit.png"
                )
            )
            let idle0 = makeFallbackPupCGImage(size: CGSize(width: 160, height: 160), primaryHex: item.fur, accentHex: item.accent, phase: 0, fever: false, template: false)
            let idle1 = makeFallbackPupCGImage(size: CGSize(width: 160, height: 160), primaryHex: item.fur, accentHex: item.accent, phase: 1, fever: false, template: false)
            let fever0 = makeFallbackPupCGImage(size: CGSize(width: 160, height: 160), primaryHex: item.fur, accentHex: item.accent, phase: 0, fever: true, template: false)
            let fever1 = makeFallbackPupCGImage(size: CGSize(width: 160, height: 160), primaryHex: item.fur, accentHex: item.accent, phase: 1, fever: true, template: false)
            let mbColor0 = makeFallbackPupCGImage(size: CGSize(width: 44, height: 36), primaryHex: item.fur, accentHex: item.accent, phase: 0, fever: false, template: false)
            let mbColor1 = makeFallbackPupCGImage(size: CGSize(width: 44, height: 36), primaryHex: item.fur, accentHex: item.accent, phase: 1, fever: false, template: false)
            let mbFever0 = makeFallbackPupCGImage(size: CGSize(width: 44, height: 36), primaryHex: item.fur, accentHex: item.accent, phase: 0, fever: true, template: false)
            let mbFever1 = makeFallbackPupCGImage(size: CGSize(width: 44, height: 36), primaryHex: item.fur, accentHex: item.accent, phase: 1, fever: true, template: false)
            let mbTpl0 = makeFallbackPupCGImage(size: CGSize(width: 44, height: 36), primaryHex: "#000000", accentHex: "#000000", phase: 0, fever: false, template: true)
            let mbTpl1 = makeFallbackPupCGImage(size: CGSize(width: 44, height: 36), primaryHex: "#000000", accentHex: "#000000", phase: 1, fever: false, template: true)

            return LoadedCharacterPack(
                manifest: manifest,
                rootURL: nil,
                previewImage: idle0,
                desktopFrames: [
                    .idle: [idle0, idle1],
                    .walk: [idle0, idle1],
                    .run: [idle1, idle0],
                    .sit: [idle0],
                    .dangle: [idle1],
                    .fever: [fever0, fever1],
                    .happy: [idle1, idle0]
                ],
                menuBarColorFrames: [mbColor0, mbColor1],
                menuBarFeverFrames: [mbFever0, mbFever1],
                menuBarTemplateFrames: [mbTpl0, mbTpl1],
                sleepingTemplateFrame: mbTpl0
            )
        }
    }

    private static func makeFallbackPupCGImage(
        size: CGSize,
        primaryHex: String,
        accentHex: String,
        phase: Int,
        fever: Bool,
        template: Bool
    ) -> CGImage {
        let w = Int(size.width)
        let h = Int(size.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let fur = template ? RGBAColor(r: 0, g: 0, b: 0, a: 1) : (fever ? RGBAColor(hex: "#FCA5A5") : RGBAColor(hex: primaryHex))
        let outline = template ? RGBAColor(r: 0, g: 0, b: 0, a: 1) : RGBAColor(hex: "#3B2820")
        let scarf = template ? RGBAColor(r: 0, g: 0, b: 0, a: 1) : RGBAColor(hex: accentHex)
        let strideOffset = CGFloat(phase == 0 ? -2 : 2)

        ctx.setFillColor(fur.cgColor)
        ctx.setStrokeColor(outline.cgColor)
        ctx.setLineWidth(max(1.5, size.width * 0.03))

        let bodyRect = CGRect(x: size.width * 0.22, y: size.height * 0.18, width: size.width * 0.48, height: size.height * 0.34)
        let headRect = CGRect(x: size.width * 0.36, y: size.height * 0.42, width: size.width * 0.42, height: size.height * 0.38)
        let leg1 = CGRect(x: size.width * 0.28 + strideOffset, y: size.height * 0.08, width: size.width * 0.10, height: size.height * 0.16)
        let leg2 = CGRect(x: size.width * 0.54 - strideOffset, y: size.height * 0.08, width: size.width * 0.10, height: size.height * 0.16)

        for r in [leg1, leg2, bodyRect, headRect] {
            ctx.fillEllipse(in: r)
            if !template { ctx.strokeEllipse(in: r) }
        }
        if !template {
            ctx.setFillColor(scarf.cgColor)
            ctx.fillEllipse(in: CGRect(x: size.width * 0.42, y: size.height * 0.38, width: size.width * 0.24, height: size.height * 0.09))
            ctx.setFillColor(outline.cgColor)
            ctx.fillEllipse(in: CGRect(x: size.width * 0.62, y: size.height * 0.58, width: size.width * 0.05, height: size.height * 0.05))
        }
        return ctx.makeImage()!
    }
}

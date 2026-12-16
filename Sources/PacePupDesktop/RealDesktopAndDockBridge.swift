import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Live sub-pixel Dock icon descriptor queried directly from macOS `Dock.app` via read-only `AXUIElement`
/// (zero AppleEvents, zero `osascript`, zero `killall Dock`, zero window wakeups!).
public struct LiveDockTile: Sendable, Equatable {
    public var title: String
    public var appPath: String?
    public var bundleURLString: String?
    /// Frame in AppKit global screen coordinates (bottom-left origin).
    public var appKitFrame: CGRect
    public var isRunning: Bool
    public var persistentEntryIndex: Int?

    public init(
        title: String,
        appPath: String?,
        bundleURLString: String?,
        appKitFrame: CGRect,
        isRunning: Bool,
        persistentEntryIndex: Int?
    ) {
        self.title = title
        self.appPath = appPath
        self.bundleURLString = bundleURLString
        self.appKitFrame = appKitFrame
        self.isRunning = isRunning
        self.persistentEntryIndex = persistentEntryIndex
    }
}

/// Real file or folder sitting on the user's `~/Desktop` discovered via pure `FileManager`
/// (never pokes `Finder.app` windows via AppleScript/`osascript`).
public struct RealDesktopIconItem: Sendable, Equatable {
    public var name: String
    public var fullPath: String
    public var quartzPosition: CGPoint
    public var appKitPosition: CGPoint

    public init(name: String, fullPath: String, quartzPosition: CGPoint, appKitPosition: CGPoint) {
        self.name = name
        self.fullPath = fullPath
        self.quartzPosition = quartzPosition
        self.appKitPosition = appKitPosition
    }
}

struct MischiefRestoreJournal: Codable {
    mutating func restore(path: String? = nil, unhide: (String) throws -> Void) {
        desktopFiles.removeAll { record in
            if let path, record.fullPath != path { return false }
            do {
                try unhide(record.fullPath)
                return true
            } catch {
                return false
            }
        }
    }

    struct DesktopFileRecord: Codable {
        var fullPath: String
        var itemName: String
        var originalQuartzX: Int
        var originalQuartzY: Int
    }

    var desktopFiles: [DesktopFileRecord] = []

    var isEmpty: Bool {
        desktopFiles.isEmpty
    }
}

@MainActor
public final class RealDesktopAndDockBridge {
    public static let shared = RealDesktopAndDockBridge()

    var hidingSuspended = false
    private var journalReadable = true
    private var journal = MischiefRestoreJournal()
    private let journalURL: URL
    private var cachedDesktopItems: [RealDesktopIconItem] = []
    private var lastDesktopScanTime: TimeInterval = -1000

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("PacePup", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.journalURL = dir.appendingPathComponent("mischief_restore_journal.json")

        recoverLeftoverJournalIfNeeded()
        installTerminationObserver()
    }

    // MARK: - 1. Live Sub-Pixel AX Dock Tile Inspection (Pure Read-Only, Never Wakes Windows)

    public func queryLiveDockTiles(for playfield: ResolvedScreenPlayfield) -> [LiveDockTile] {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? playfield.screenFrame.height
        let persistentEntries = readPersistentDockAppEntries()

        if AXIsProcessTrusted(),
           let dockApp = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == "com.apple.dock" }) {
            let axDock = AXUIElementCreateApplication(dockApp.processIdentifier)
            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(axDock, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                var results: [LiveDockTile] = []
                for listEl in children {
                    var itemsRef: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(listEl, kAXChildrenAttribute as CFString, &itemsRef) == .success,
                          let items = itemsRef as? [AXUIElement] else { continue }

                    for item in items {
                        var subroleRef: CFTypeRef?
                        AXUIElementCopyAttributeValue(item, kAXSubroleAttribute as CFString, &subroleRef)
                        guard (subroleRef as? String) == "AXApplicationDockItem" else { continue }

                        var titleRef: CFTypeRef?
                        var posRef: CFTypeRef?
                        var sizeRef: CFTypeRef?
                        var urlRef: CFTypeRef?
                        var runningRef: CFTypeRef?
                        AXUIElementCopyAttributeValue(item, kAXTitleAttribute as CFString, &titleRef)
                        AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &posRef)
                        AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &sizeRef)
                        AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &urlRef)
                        AXUIElementCopyAttributeValue(item, "AXIsApplicationRunning" as CFString, &runningRef)

                        guard let title = titleRef as? String, !title.isEmpty else { continue }
                        var qPt = CGPoint.zero
                        var sz = CGSize.zero
                        if let posRef, CFGetTypeID(posRef) == AXValueGetTypeID() {
                            AXValueGetValue(posRef as! AXValue, .cgPoint, &qPt)
                        }
                        if let sizeRef, CFGetTypeID(sizeRef) == AXValueGetTypeID() {
                            AXValueGetValue(sizeRef as! AXValue, .cgSize, &sz)
                        }
                        guard sz.width > 12, sz.height > 12 else { continue }

                        let appKitRect = DesktopWindowScanner.quartzToAppKitRect(
                            quartzRect: CGRect(origin: qPt, size: sz),
                            primaryScreenHeight: primaryHeight
                        )

                        var resolvedPath: String?
                        var urlStr: String?
                        if let u = urlRef as? URL {
                            urlStr = u.absoluteString
                            if u.isFileURL { resolvedPath = u.path }
                        } else if let s = urlRef as? String {
                            urlStr = s
                            if let u = URL(string: s), u.isFileURL { resolvedPath = u.path }
                        }

                        let isRunning = (runningRef as? Bool) ?? (runningRef as? NSNumber)?.boolValue ?? false
                        let pIndex = persistentEntries.firstIndex(where: { entry in
                            if let p = resolvedPath, let ep = entry.path {
                                return p.standardizedFileURLPath == ep.standardizedFileURLPath
                            }
                            return entry.title == title
                        })

                        results.append(
                            LiveDockTile(
                                title: title,
                                appPath: resolvedPath ?? pIndex.flatMap { persistentEntries[$0].path },
                                bundleURLString: urlStr,
                                appKitFrame: appKitRect,
                                isRunning: isRunning,
                                persistentEntryIndex: pIndex
                            )
                        )
                    }
                }
                if !results.isEmpty {
                    return results
                }
            }
        }

        return synthesizeFallbackDockTiles(from: persistentEntries, playfield: playfield)
    }

    public func pluckRealPinnedDockTileIfEligible(_ tile: LiveDockTile) -> Bool {
        // Never restart `Dock.app` (`killall Dock`) in the background, because restarting Dock steals
        // active window focus and wakes minimized/background spaces!
        false
    }

    public func restorePluckedDockTilesIfAny() {}

    // MARK: - 2. Pure `FileManager` Desktop Item Discovery (Zero `osascript` / Zero Finder Window Wakeups!)

    public func availableRealDesktopItems() -> [RealDesktopIconItem] {
        let now = ProcessInfo.processInfo.systemUptime
        if (now - lastDesktopScanTime) > 15.0 || cachedDesktopItems.isEmpty {
            lastDesktopScanTime = now
            cachedDesktopItems = scanDesktopDirectoryWithoutFinderEvents()
        }
        return cachedDesktopItems.filter { item in
            guard FileManager.default.fileExists(atPath: item.fullPath) else { return false }
            let vals = try? URL(fileURLWithPath: item.fullPath).resourceValues(forKeys: [.isHiddenKey])
            return !(vals?.isHidden ?? false)
        }
    }

    public func pickUpRealDesktopFile(_ item: RealDesktopIconItem) -> Bool {
        guard journalReadable, !hidingSuspended else { return false }
        var url = URL(fileURLWithPath: item.fullPath)
        guard (try? url.resourceValues(forKeys: [.isHiddenKey]).isHidden) == false else { return false }

        if !journal.desktopFiles.contains(where: { $0.fullPath == item.fullPath }) {
            journal.desktopFiles.append(
                .init(
                    fullPath: item.fullPath,
                    itemName: item.name,
                    originalQuartzX: Int(round(item.quartzPosition.x)),
                    originalQuartzY: Int(round(item.quartzPosition.y))
                )
            )
            guard saveJournal() else {
                journal.desktopFiles.removeLast()
                return false
            }
        }

        do {
            var rv = URLResourceValues()
            rv.isHidden = true
            try url.setResourceValues(rv)
            return true
        } catch {
            return false
        }
    }

    public func dropRealDesktopFile(fullPath: String, itemName: String, atAppKitPoint pt: CGPoint) {
        journal.restore(path: fullPath, unhide: Self.unhide)
        saveJournal()
    }

    private nonisolated static func unhide(_ path: String) throws {
        var url = URL(fileURLWithPath: path)
        var values = URLResourceValues()
        values.isHidden = false
        try url.setResourceValues(values)
    }

    public func restoreAllRealMischief(relaunchDockIfNeeded: Bool = false) {
        journal.restore(unhide: Self.unhide)
        saveJournal()
    }

    // MARK: - Helpers

    private func scanDesktopDirectoryWithoutFinderEvents() -> [RealDesktopIconItem] {
        let primaryScreen = NSScreen.screens.first
        let primaryHeight = primaryScreen?.frame.height ?? 1117
        let screenWidth = primaryScreen?.frame.width ?? 1728
        let desktopPath = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: desktopPath) else {
            return []
        }

        let sortedNames = names
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        let ilocMap = Self.parseDSStoreIconLocations(atPath: (desktopPath as NSString).appendingPathComponent(".DS_Store"))

        // Standard macOS Finder top-right grid layout for sorted desktop icons (76pt right inset, 104pt vertical pitch)
        let usableRows = max(1, Int((primaryHeight - 120) / 104))
        var results: [RealDesktopIconItem] = []

        for (idx, name) in sortedNames.enumerated() {
            let full = (desktopPath as NSString).appendingPathComponent(name)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: full),
               (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                continue
            }
            let col = idx / usableRows
            let row = idx % usableRows
            let gridPt = CGPoint(
                x: max(72, screenWidth - 64 - CGFloat(col) * 108),
                y: 86 + CGFloat(row) * 104
            )
            let qPt = ilocMap[name] ?? gridPt
            let appKitPt = CGPoint(x: qPt.x, y: max(48, primaryHeight - qPt.y))
            results.append(
                RealDesktopIconItem(
                    name: name,
                    fullPath: full,
                    quartzPosition: qPt,
                    appKitPosition: appKitPt
                )
            )
        }
        return results
    }

    /// Lightweight read-only scan for `Iloc` (`blob`, 16-byte `{x: UInt32, y: UInt32, ...}`) records in `~/Desktop/.DS_Store`
    /// so custom icon positions are read with zero AppleEvents!
    private static func parseDSStoreIconLocations(atPath path: String) -> [String: CGPoint] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)), data.count > 64 else {
            return [:]
        }
        var found: [String: CGPoint] = [:]
        let ilocTag = Data([0x49, 0x6C, 0x6F, 0x63]) // "Iloc"
        let blobTag = Data([0x62, 0x6C, 0x6F, 0x62]) // "blob"
        var searchRange = 0..<data.count

        while let tagRange = data.range(of: ilocTag, options: [], in: searchRange) {
            let afterIloc = tagRange.upperBound
            searchRange = afterIloc..<data.count
            guard afterIloc + 24 <= data.count,
                  data[afterIloc..<(afterIloc + 4)] == blobTag else {
                continue
            }
            let blobLen = Int(data.readBigEndianUInt32(at: afterIloc + 4))
            guard blobLen == 16, afterIloc + 8 + 16 <= data.count else { continue }
            let x = Int32(bitPattern: data.readBigEndianUInt32(at: afterIloc + 8))
            let y = Int32(bitPattern: data.readBigEndianUInt32(at: afterIloc + 12))
            guard x > 0, x < 12000, y > 0, y < 8000 else { continue }

            // Filename precedes "Iloc": `[4-byte charCount][UTF-16BE chars]`
            let nameEnd = tagRange.lowerBound
            for charCount in 1...128 {
                let byteLen = charCount * 2
                let countPos = nameEnd - byteLen - 4
                if countPos < 0 { break }
                if Int(data.readBigEndianUInt32(at: countPos)) == charCount {
                    let strBytes = data[(countPos + 4)..<nameEnd]
                    if let decoded = String(data: strBytes, encoding: .utf16BigEndian),
                       !decoded.isEmpty,
                       !decoded.contains("\0") {
                        found[decoded] = CGPoint(x: CGFloat(x), y: CGFloat(y))
                    }
                    break
                }
            }
        }
        return found
    }

    private func readPersistentDockAppEntries() -> [(title: String, path: String?)] {
        guard let dockDefaults = UserDefaults(suiteName: "com.apple.dock"),
              let apps = dockDefaults.array(forKey: "persistent-apps") as? [[String: Any]] else {
            return []
        }
        return apps.compactMap { dict in
            guard let td = dict["tile-data"] as? [String: Any] else { return nil }
            let label = (td["file-label"] as? String) ?? ""
            var path: String?
            if let fd = td["file-data"] as? [String: Any],
               let urlStr = fd["_CFURLString"] as? String {
                if let u = URL(string: urlStr), u.isFileURL { path = u.path }
                else if urlStr.hasPrefix("/") { path = urlStr }
            }
            let title = !label.isEmpty
                ? label
                : (path.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "")
            return title.isEmpty ? nil : (title, path)
        }
    }

    private func synthesizeFallbackDockTiles(
        from entries: [(title: String, path: String?)],
        playfield: ResolvedScreenPlayfield
    ) -> [LiveDockTile] {
        let dockDefaults = UserDefaults(suiteName: "com.apple.dock")
        let othersCount = (dockDefaults?.array(forKey: "persistent-others") as? [Any])?.count ?? 1
        let baseTileSize = CGFloat((dockDefaults?.object(forKey: "tilesize") as? Double) ?? 48.0)
        let pitch = baseTileSize + 8.0
        let allItems: [(title: String, path: String?)] = [("Finder", "/System/Library/CoreServices/Finder.app")] + entries
        let totalSlots = allItems.count + othersCount + 1
        let totalBarSpan = CGFloat(totalSlots) * pitch

        let runningPaths = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path.standardizedFileURLPath }
        )

        let screen = playfield.screenFrame
        let edge = playfield.dockPlacement == .hiddenOrNone ? .bottom : playfield.dockPlacement

        return allItems.enumerated().map { idx, item in
            let rect: CGRect
            switch edge {
            case .bottom, .hiddenOrNone:
                let startX = screen.midX - totalBarSpan * 0.5
                rect = CGRect(x: startX + CGFloat(idx) * pitch, y: screen.minY + 6, width: baseTileSize, height: baseTileSize)
            case .left:
                let topY = screen.midY + totalBarSpan * 0.5
                rect = CGRect(x: screen.minX + 6, y: topY - CGFloat(idx + 1) * pitch, width: baseTileSize, height: baseTileSize)
            case .right:
                let topY = screen.midY + totalBarSpan * 0.5
                rect = CGRect(x: screen.maxX - baseTileSize - 6, y: topY - CGFloat(idx + 1) * pitch, width: baseTileSize, height: baseTileSize)
            }
            let running = item.path.map { runningPaths.contains($0.standardizedFileURLPath) } ?? (item.title == "Finder")
            return LiveDockTile(
                title: item.title,
                appPath: item.path,
                bundleURLString: nil,
                appKitFrame: rect,
                isRunning: running,
                persistentEntryIndex: idx == 0 ? nil : (idx - 1)
            )
        }
    }

    @discardableResult
    private func saveJournal() -> Bool {
        guard journalReadable else { return false }
        do {
            if journal.isEmpty {
                if FileManager.default.fileExists(atPath: journalURL.path) {
                    try FileManager.default.removeItem(at: journalURL)
                }
            } else {
                try JSONEncoder().encode(journal).write(to: journalURL, options: .atomic)
            }
            return true
        } catch {
            return false
        }
    }

    private func recoverLeftoverJournalIfNeeded() {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return }
        guard let data = try? Data(contentsOf: journalURL),
              let saved = try? JSONDecoder().decode(MischiefRestoreJournal.self, from: data) else {
            journalReadable = false
            return
        }
        self.journal = saved
        restoreAllRealMischief()
    }

    private func installTerminationObserver() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreAllRealMischief()
            }
        }
    }
}

private extension Data {
    func readBigEndianUInt32(at offset: Int) -> UInt32 {
        var v: UInt32 = 0
        _ = Swift.withUnsafeMutableBytes(of: &v) { dst in
            self.copyBytes(to: dst, from: offset..<(offset + 4))
        }
        return UInt32(bigEndian: v)
    }
}

private extension String {
    var standardizedFileURLPath: String {
        URL(fileURLWithPath: self).standardizedFileURL.path
    }
}

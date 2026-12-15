import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Live sub-pixel Dock icon descriptor queried directly from macOS `Dock.app` via `AXUIElement`
/// (with `com.apple.dock` preference fallback if Accessibility is ever disabled).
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

/// Real file or folder sitting on the user's `~/Desktop` with its live Finder desktop coordinates.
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

/// Crash-safe journal persisted to `~/Library/Application Support/PacePup/mischief_restore_journal.json`
/// so any temporarily hidden/moved Desktop file or plucked Dock tile is ALWAYS restored cleanly on launch,
/// termination, or user command.
private struct MischiefRestoreJournal: Codable {
    struct DesktopFileRecord: Codable {
        var fullPath: String
        var itemName: String
        var originalQuartzX: Int
        var originalQuartzY: Int
    }

    struct TemporaryAliasRecord: Codable {
        var aliasPath: String
    }

    struct PluckedDockRecord: Codable {
        var title: String
        var originalIndex: Int
        var plistEntryBase64: String
    }

    var originalFinderArrangement: String?
    var desktopFiles: [DesktopFileRecord] = []
    var temporaryAliases: [TemporaryAliasRecord] = []
    var pluckedDockTiles: [PluckedDockRecord] = []

    var isEmpty: Bool {
        originalFinderArrangement == nil
            && desktopFiles.isEmpty
            && temporaryAliases.isEmpty
            && pluckedDockTiles.isEmpty
    }
}

@MainActor
public final class RealDesktopAndDockBridge {
    public static let shared = RealDesktopAndDockBridge()

    private var journal = MischiefRestoreJournal()
    private let journalURL: URL
    private var cachedDesktopItems: [RealDesktopIconItem] = []
    private var lastDesktopScanTime: TimeInterval = -1000
    private var isRefreshingDesktop = false
    private var lastRealDockPluckTime: TimeInterval = -1000

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let dir = appSupport.appendingPathComponent("PacePup", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.journalURL = dir.appendingPathComponent("mischief_restore_journal.json")

        recoverLeftoverJournalIfNeeded()
        installTerminationObserver()
        refreshRealDesktopItemsAsync()
    }

    // MARK: - 1. Live Sub-Pixel AX Dock Tile Inspection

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
                        let subrole = subroleRef as? String ?? ""
                        guard subrole == "AXApplicationDockItem" else { continue }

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

        // Fallback geometry from com.apple.dock tilesize + inset when Accessibility is unavailable
        return synthesizeFallbackDockTiles(from: persistentEntries, playfield: playfield)
    }

    // MARK: - 2. Real Dock Icon Plucking (persistent-apps removal + crash-safe restoration)

    /// Removes a non-running pinned app from the real macOS Dock (`com.apple.dock` `persistent-apps`)
    /// and backs up its exact dictionary + index in the restore journal so it returns cleanly.
    public func pluckRealPinnedDockTileIfEligible(_ tile: LiveDockTile) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        // Limit actual Dock restarts to at most 1 active plucked Dock app and >= 45s cooldown
        guard journal.pluckedDockTiles.isEmpty,
              (now - lastRealDockPluckTime) >= 45.0,
              !tile.isRunning,
              tile.title != "Finder",
              tile.title != "Apps",
              tile.title != "PacePup" else {
            return false
        }

        guard let dockDefaults = UserDefaults(suiteName: "com.apple.dock"),
              var apps = dockDefaults.array(forKey: "persistent-apps") as? [[String: Any]] else {
            return false
        }

        let targetIdx: Int? = apps.firstIndex { dict in
            guard let td = dict["tile-data"] as? [String: Any] else { return false }
            let label = td["file-label"] as? String ?? ""
            if label == tile.title { return true }
            if let path = tile.appPath,
               let fd = td["file-data"] as? [String: Any],
               let urlStr = fd["_CFURLString"] as? String,
               let u = URL(string: urlStr), u.isFileURL {
                return u.path.standardizedFileURLPath == path.standardizedFileURLPath
            }
            return false
        }

        guard let idx = targetIdx else { return false }
        let removedDict = apps.remove(at: idx)
        guard let plistData = try? PropertyListSerialization.data(
            fromPropertyList: removedDict,
            format: .binary,
            options: 0
        ) else {
            return false
        }

        journal.pluckedDockTiles.append(
            .init(
                title: tile.title,
                originalIndex: idx,
                plistEntryBase64: plistData.base64EncodedString()
            )
        )
        saveJournal()

        lastRealDockPluckTime = now
        CFPreferencesSetAppValue("persistent-apps" as CFString, apps as CFPropertyList, "com.apple.dock" as CFString)
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        restartDockProcessAsync()
        return true
    }

    /// Drops a plucked Dock app onto the user's real `~/Desktop` as a real clickable Finder symlink/alias at `{x, y}`!
    public func dropPluckedDockAppOnRealDesktop(appPath: String, title: String, atAppKitPoint pt: CGPoint) {
        let desktopDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop", isDirectory: true)
        let safeName = title.replacingOccurrences(of: "/", with: "-")
        let destURL = desktopDir.appendingPathComponent("\(safeName).app")
        guard !FileManager.default.fileExists(atPath: destURL.path),
              FileManager.default.fileExists(atPath: appPath) else {
            return
        }

        do {
            try FileManager.default.createSymbolicLink(atPath: destURL.path, withDestinationPath: appPath)
            journal.temporaryAliases.append(.init(aliasPath: destURL.path))
            saveJournal()

            let primaryH = NSScreen.screens.first?.frame.height ?? 1117
            let qx = max(48, Int(round(pt.x)))
            let qy = max(56, Int(round(primaryH - pt.y)))
            moveFinderDesktopItemAsync(itemName: destURL.lastPathComponent, toQuartzX: qx, toQuartzY: qy)
        } catch {
            // Ignore if Desktop permission denied
        }
    }

    // MARK: - 3. Real `~/Desktop` File Discovery, Pickup (Hide), and Physical Drop (Move)

    /// Restores any plucked Dock tiles back into `com.apple.dock` at their exact original indices
    /// when a stashed Dock icon finishes boinging back into the Dock.
    public func restorePluckedDockTilesIfAny() {
        guard !journal.pluckedDockTiles.isEmpty else { return }
        if let dockDefaults = UserDefaults(suiteName: "com.apple.dock"),
           var apps = dockDefaults.array(forKey: "persistent-apps") as? [[String: Any]] {
            var didChange = false
            for rec in journal.pluckedDockTiles.reversed() {
                guard let data = Data(base64Encoded: rec.plistEntryBase64),
                      let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
                    continue
                }
                let exists = apps.contains { existing in
                    ((existing["tile-data"] as? [String: Any])?["file-label"] as? String) == rec.title
                }
                if !exists {
                    let insertIdx = min(apps.count, max(0, rec.originalIndex))
                    apps.insert(dict, at: insertIdx)
                    didChange = true
                }
            }
            if didChange {
                CFPreferencesSetAppValue("persistent-apps" as CFString, apps as CFPropertyList, "com.apple.dock" as CFString)
                CFPreferencesAppSynchronize("com.apple.dock" as CFString)
                restartDockProcessAsync()
            }
        }
        journal.pluckedDockTiles.removeAll()
        saveJournal()
    }

    public func availableRealDesktopItems() -> [RealDesktopIconItem] {
        let now = ProcessInfo.processInfo.systemUptime
        if (now - lastDesktopScanTime) > 12.0 {
            refreshRealDesktopItemsAsync()
        }
        // Filter out hidden items and any temporary symlinks so pups only interact with genuine user Desktop items
        return cachedDesktopItems.filter { item in
            guard FileManager.default.fileExists(atPath: item.fullPath) else { return false }
            if let attrs = try? FileManager.default.attributesOfItem(atPath: item.fullPath),
               (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                return false
            }
            let vals = try? URL(fileURLWithPath: item.fullPath).resourceValues(forKeys: [.isHiddenKey])
            return !(vals?.isHidden ?? false)
        }
    }

    public func refreshRealDesktopItemsAsync() {
        guard !isRefreshingDesktop else { return }
        isRefreshingDesktop = true
        lastDesktopScanTime = ProcessInfo.processInfo.systemUptime
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1117
        let screenWidth = NSScreen.screens.first?.frame.width ?? 1728

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let discovered = Self.queryFinderDesktopItemsBlocking(
                primaryHeight: primaryHeight,
                screenWidth: screenWidth
            )
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.cachedDesktopItems = discovered
                self.isRefreshingDesktop = false
            }
        }
    }

    /// Called at the exact instant a pup reaches a real Desktop icon (`~/Desktop/bla`) and bites/loads it:
    /// hides the real wallpaper icon so it visually transfers directly into the pup's jaws/back!
    public func pickUpRealDesktopFile(_ item: RealDesktopIconItem) -> Bool {
        var url = URL(fileURLWithPath: item.fullPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }

        if !journal.desktopFiles.contains(where: { $0.fullPath == item.fullPath }) {
            journal.desktopFiles.append(
                .init(
                    fullPath: item.fullPath,
                    itemName: item.name,
                    originalQuartzX: Int(round(item.quartzPosition.x)),
                    originalQuartzY: Int(round(item.quartzPosition.y))
                )
            )
            saveJournal()
        }

        do {
            var rv = URLResourceValues()
            rv.isHidden = true
            try url.setResourceValues(rv)
            cachedDesktopItems.removeAll { $0.fullPath == item.fullPath }
            return true
        } catch {
            return false
        }
    }

    /// Called when the pup sets down a real Desktop icon at `(appKitPt)`:
    /// unhides the real file and moves its actual Finder `desktop position` to that exact spot on the wallpaper!
    public func dropRealDesktopFile(fullPath: String, itemName: String, atAppKitPoint pt: CGPoint) {
        var url = URL(fileURLWithPath: fullPath)
        if FileManager.default.fileExists(atPath: fullPath) {
            var rv = URLResourceValues()
            rv.isHidden = false
            try? url.setResourceValues(rv)
        }

        let primaryH = NSScreen.screens.first?.frame.height ?? 1117
        let screenW = NSScreen.screens.first?.frame.width ?? 1728
        let qx = min(Int(screenW) - 56, max(56, Int(round(pt.x))))
        let qy = min(Int(primaryH) - 90, max(64, Int(round(primaryH - pt.y))))
        moveFinderDesktopItemAsync(itemName: itemName, toQuartzX: qx, toQuartzY: qy)
    }

    /// Restores ALL moved/hidden Desktop files, Finder desktop arrangement, temporary Desktop aliases,
    /// and plucked Dock icons back to their exact original positions.
    public func restoreAllRealMischief(relaunchDockIfNeeded: Bool = true) {
        let snapshot = journal
        guard !snapshot.isEmpty else { return }

        // 1. Unhide all Desktop files immediately (synchronous, < 0.2ms)
        for rec in snapshot.desktopFiles {
            var url = URL(fileURLWithPath: rec.fullPath)
            if FileManager.default.fileExists(atPath: rec.fullPath) {
                var rv = URLResourceValues()
                rv.isHidden = false
                try? url.setResourceValues(rv)
            }
        }

        // 2. Remove temporary Desktop symlinks created from plucked Dock apps
        for aliasRec in snapshot.temporaryAliases {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: aliasRec.aliasPath),
               (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                try? FileManager.default.removeItem(atPath: aliasRec.aliasPath)
            }
        }

        // 3. Re-insert any plucked Dock tiles at their exact original indices
        var didRestoreDock = false
        if !snapshot.pluckedDockTiles.isEmpty,
           let dockDefaults = UserDefaults(suiteName: "com.apple.dock"),
           var apps = dockDefaults.array(forKey: "persistent-apps") as? [[String: Any]] {
            for rec in snapshot.pluckedDockTiles.reversed() {
                guard let data = Data(base64Encoded: rec.plistEntryBase64),
                      let dict = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else {
                    continue
                }
                let alreadyExists = apps.contains { existing in
                    let l = (existing["tile-data"] as? [String: Any])?["file-label"] as? String
                    return l == rec.title
                }
                if !alreadyExists {
                    let insertIdx = min(apps.count, max(0, rec.originalIndex))
                    apps.insert(dict, at: insertIdx)
                    didRestoreDock = true
                }
            }
            if didRestoreDock {
                CFPreferencesSetAppValue("persistent-apps" as CFString, apps as CFPropertyList, "com.apple.dock" as CFString)
                CFPreferencesAppSynchronize("com.apple.dock" as CFString)
                if relaunchDockIfNeeded {
                    restartDockProcessAsync()
                }
            }
        }

        // 4. Restore original Finder desktop positions & original arrangement
        let filesToRestore = snapshot.desktopFiles
        let origArrangement = snapshot.originalFinderArrangement
        DispatchQueue.global(qos: .utility).async {
            var lines: [String] = ["tell application \"Finder\""]
            for f in filesToRestore {
                let escaped = f.itemName.replacingOccurrences(of: "\"", with: "\\\"")
                lines.append("try")
                lines.append("set desktop position of item \"\(escaped)\" of desktop to {\(f.originalQuartzX), \(f.originalQuartzY)}")
                lines.append("end try")
            }
            if let arr = origArrangement, !arr.isEmpty {
                lines.append("try")
                lines.append("set arrangement of icon view options of window of desktop to \(arr)")
                lines.append("end try")
            }
            lines.append("end tell")
            _ = Self.runOsascriptBlocking(lines.joined(separator: "\n"))
        }

        journal = MischiefRestoreJournal()
        try? FileManager.default.removeItem(at: journalURL)
        refreshRealDesktopItemsAsync()
    }

    // MARK: - Helpers

    private func moveFinderDesktopItemAsync(itemName: String, toQuartzX qx: Int, toQuartzY qy: Int) {
        let needCaptureArrangement = (journal.originalFinderArrangement == nil)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var capturedArr: String?
            if needCaptureArrangement {
                let out = Self.runOsascriptBlocking(
                    "tell application \"Finder\" to get arrangement of icon view options of window of desktop"
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                if !out.isEmpty && !out.contains("error") {
                    capturedArr = out
                }
            }
            let escaped = itemName.replacingOccurrences(of: "\"", with: "\\\"")
            let script = """
            tell application "Finder"
                try
                    if arrangement of icon view options of window of desktop is not not arranged and arrangement of icon view options of window of desktop is not snap to grid then
                        set arrangement of icon view options of window of desktop to not arranged
                    end if
                end try
                try
                    set desktop position of item "\(escaped)" of desktop to {\(qx), \(qy)}
                end try
            end tell
            """
            _ = Self.runOsascriptBlocking(script)

            Task { @MainActor [weak self] in
                guard let self else { return }
                if let arr = capturedArr, self.journal.originalFinderArrangement == nil {
                    self.journal.originalFinderArrangement = arr
                    self.saveJournal()
                }
                self.refreshRealDesktopItemsAsync()
            }
        }
    }

    private nonisolated static func queryFinderDesktopItemsBlocking(
        primaryHeight: CGFloat,
        screenWidth: CGFloat
    ) -> [RealDesktopIconItem] {
        let desktopPath = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: desktopPath) else {
            return []
        }
        let visibleNames = names.filter { !$0.hasPrefix(".") }
        guard !visibleNames.isEmpty else { return [] }

        var positionsByName: [String: CGPoint] = [:]
        let script = """
        tell application "Finder"
            set outList to {}
            repeat with it in every item of desktop
                try
                    set nm to name of it
                    set pos to desktop position of it
                    set end of outList to nm & "\\t" & (item 1 of pos as string) & "\\t" & (item 2 of pos as string)
                end try
            end repeat
            set AppleScript's text item delimiters to "\\n"
            return outList as string
        end tell
        """
        let raw = runOsascriptBlocking(script)
        for line in raw.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            if parts.count == 3,
               let x = Double(parts[1].trimmingCharacters(in: .whitespacesAndNewlines)),
               let y = Double(parts[2].trimmingCharacters(in: .whitespacesAndNewlines)) {
                positionsByName[String(parts[0])] = CGPoint(x: x, y: y)
            }
        }

        // Fallback top-right Finder grid column if Finder position was unavailable
        return visibleNames.enumerated().map { idx, name in
            let full = (desktopPath as NSString).appendingPathComponent(name)
            let qPt = positionsByName[name] ?? CGPoint(
                x: max(80, screenWidth - 68),
                y: 84 + CGFloat(idx) * 104
            )
            let appKitPt = CGPoint(x: qPt.x, y: max(40, primaryHeight - qPt.y))
            return RealDesktopIconItem(
                name: name,
                fullPath: full,
                quartzPosition: qPt,
                appKitPosition: appKitPt
            )
        }
    }

    private nonisolated static func runOsascriptBlocking(_ source: String) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    private func restartDockProcessAsync() {
        DispatchQueue.global(qos: .utility).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
            proc.arguments = ["Dock"]
            try? proc.run()
        }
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
        let totalSlots = allItems.count + othersCount + 1 // +1 for Trash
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

    private func saveJournal() {
        if journal.isEmpty {
            try? FileManager.default.removeItem(at: journalURL)
            return
        }
        if let data = try? JSONEncoder().encode(journal) {
            try? data.write(to: journalURL, options: .atomic)
        }
    }

    private func recoverLeftoverJournalIfNeeded() {
        guard let data = try? Data(contentsOf: journalURL),
              let saved = try? JSONDecoder().decode(MischiefRestoreJournal.self, from: data),
              !saved.isEmpty else {
            return
        }
        self.journal = saved
        restoreAllRealMischief(relaunchDockIfNeeded: true)
    }

    private func installTerminationObserver() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreAllRealMischief(relaunchDockIfNeeded: true)
            }
        }
    }
}

private extension String {
    var standardizedFileURLPath: String {
        URL(fileURLWithPath: self).standardizedFileURL.path
    }
}

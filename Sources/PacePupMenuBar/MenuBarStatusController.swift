import AppKit
import QuartzCore
import SwiftUI
import PacePupPackKit
import PacePupTelemetry

@MainActor
final class MenuBarStripView: NSView {
    let runnerLayer = MenuBarRunnerLayer()

    var showsCPU: Bool = true
    var showsMemory: Bool = false
    var showsNetwork: Bool = false
    var showsStorage: Bool = false
    var showsBattery: Bool = false

    var cpuText: String = "0%"
    var memoryText: String = "0%"
    var uploadText: String = "0 KB/s"
    var downloadText: String = "0 KB/s"
    var storageText: String = "0%"
    var batteryText: String = "100%"

    private let runnerSize = CGSize(width: 22, height: 18)
    private let metricIconSlotWidth: CGFloat = 13
    private let metricColumnGap: CGFloat = 7

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.addSublayer(runnerLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func metricFont() -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
    }

    private func networkFont() -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .medium)
    }

    private func percentageSlotWidth(currentText: String) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: metricFont()]
        let minRef = ceil(("100%" as NSString).size(withAttributes: attrs).width)
        let actual = ceil((currentText as NSString).size(withAttributes: attrs).width)
        return metricIconSlotWidth + max(minRef, actual) + 2
    }

    private func networkSlotWidth() -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: networkFont()]
        let minRef = ceil(("\u{2191} 999 KB/s" as NSString).size(withAttributes: attrs).width)
        let upW = ceil(("\u{2191} \(uploadText)" as NSString).size(withAttributes: attrs).width)
        let downW = ceil(("\u{2193} \(downloadText)" as NSString).size(withAttributes: attrs).width)
        return max(minRef, upW, downW) + 3
    }

    func preferredWidth() -> CGFloat {
        var width: CGFloat = 5 + runnerSize.width + 6
        var hasMetric = false
        if showsCPU {
            width += percentageSlotWidth(currentText: cpuText) + metricColumnGap
            hasMetric = true
        }
        if showsMemory {
            width += percentageSlotWidth(currentText: memoryText) + metricColumnGap
            hasMetric = true
        }
        if showsStorage {
            width += percentageSlotWidth(currentText: storageText) + metricColumnGap
            hasMetric = true
        }
        if showsBattery {
            width += percentageSlotWidth(currentText: batteryText) + metricColumnGap
            hasMetric = true
        }
        if showsNetwork {
            width += networkSlotWidth() + metricColumnGap
            hasMetric = true
        }
        if hasMetric {
            width -= (metricColumnGap - 5)
        }
        return ceil(width)
    }

    func updateRunnerFrames(pack: LoadedCharacterPack, style: MenuBarRunnerStyle, feverish: Bool) {
        let runnerOriginY = floor((bounds.height - runnerSize.height) * 0.5)
        let targetRect = CGRect(origin: CGPoint(x: 5, y: max(2, runnerOriginY)), size: runnerSize)
        let tint = effectiveLabelColor().cgColor

        switch style {
        case .colorReactive:
            let frames = feverish ? pack.menuBarFeverFrames : pack.menuBarColorFrames
            runnerLayer.configureFrames(frames, isTemplate: false, tintColor: tint, in: targetRect)
        case .templateClassic:
            runnerLayer.configureFrames(pack.menuBarTemplateFrames, isTemplate: true, tintColor: tint, in: targetRect)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        runnerLayer.updateTintColor(effectiveLabelColor().cgColor)
        needsDisplay = true
    }

    private func effectiveLabelColor() -> NSColor {
        let match = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua ? .white : .black
    }

    override func draw(_ dirtyRect: NSRect) {
        let color = effectiveLabelColor()
        var cursorX: CGFloat = 5 + runnerSize.width + 6

        if showsCPU {
            let slotW = percentageSlotWidth(currentText: cpuText)
            drawIconAndValue(symbolName: "cpu", value: cpuText, at: cursorX, color: color)
            cursorX += slotW + metricColumnGap
        }

        if showsMemory {
            let slotW = percentageSlotWidth(currentText: memoryText)
            drawIconAndValue(symbolName: "memorychip", value: memoryText, at: cursorX, color: color)
            cursorX += slotW + metricColumnGap
        }

        if showsStorage {
            let slotW = percentageSlotWidth(currentText: storageText)
            drawIconAndValue(symbolName: "internaldrive", value: storageText, at: cursorX, color: color)
            cursorX += slotW + metricColumnGap
        }

        if showsBattery {
            let slotW = percentageSlotWidth(currentText: batteryText)
            drawIconAndValue(symbolName: "battery.100percent", value: batteryText, at: cursorX, color: color)
            cursorX += slotW + metricColumnGap
        }

        if showsNetwork {
            drawNetworkPair(
                up: "\u{2191} \(uploadText)",
                down: "\u{2193} \(downloadText)",
                at: cursorX,
                color: color
            )
        }
    }

    private func drawIconAndValue(
        symbolName: String,
        value: String,
        at x: CGFloat,
        color: NSColor
    ) {
        if let baseImg = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .regular)
            let symbol = (baseImg.withSymbolConfiguration(cfg) ?? baseImg)
            if let tinted = symbol.copy() as? NSImage {
                tinted.lockFocus()
                color.set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                let iconY = floor((bounds.height - 11) * 0.5)
                tinted.draw(in: NSRect(x: x, y: iconY, width: 11, height: 11))
            }
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: metricFont(),
            .foregroundColor: color
        ]
        let nsStr = value as NSString
        let textSize = nsStr.size(withAttributes: attrs)
        let textY = floor((bounds.height - textSize.height) * 0.5)
        // Draw at single-line point (never NSRect) so 3-digit "100%" never wraps "%" onto a hidden second line!
        nsStr.draw(at: NSPoint(x: x + metricIconSlotWidth, y: textY), withAttributes: attrs)
    }

    private func drawNetworkPair(
        up: String,
        down: String,
        at x: CGFloat,
        color: NSColor
    ) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: networkFont(),
            .foregroundColor: color
        ]
        (up as NSString).draw(at: NSPoint(x: x, y: 11), withAttributes: attrs)
        (down as NSString).draw(at: NSPoint(x: x, y: 2), withAttributes: attrs)
    }
}

@MainActor
public final class MenuBarStatusController: NSObject {
    private let coordinator: PacePupCoordinator
    private let settingsWindowController: PacePupSettingsWindowController
    private let statusItem: NSStatusItem
    private let stripView: MenuBarStripView
    private let popover = NSPopover()

    private var activeRunnerKey: String = ""
    private var cachedMenuThumbnails: [String: NSImage] = [:]

    public init(coordinator: PacePupCoordinator) {
        self.coordinator = coordinator
        self.settingsWindowController = PacePupSettingsWindowController(coordinator: coordinator)
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.stripView = MenuBarStripView(frame: NSRect(x: 0, y: 0, width: 76, height: 22))
        super.init()

        popover.behavior = .transient
        popover.animates = true

        let hosting = NSHostingController(rootView: PacePupDashboardView(coordinator: coordinator))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting

        if let button = statusItem.button {
            button.title = ""
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            stripView.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(stripView)
        }

        coordinator.onOpenSettingsRequested = { [weak self] in
            self?.openSettingsFromPopover()
        }

        coordinator.dashboardMenuBuilder = { [weak self] in
            self?.buildAppKitMenu(clickedInstanceID: nil) ?? NSMenu()
        }

        coordinator.desktopStage.contextMenuBuilder = { [weak self] instanceID, _ in
            self?.buildAppKitMenu(clickedInstanceID: instanceID)
        }

        coordinator.onMenuBarNeedsRefresh = { [weak self] in
            self?.refreshFromCoordinator()
        }
        refreshFromCoordinator()
    }

    public func showDashboardPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    public func openSettingsFromPopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
        settingsWindowController.showSettingsWindow()
    }

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp, let button = statusItem.button {
            let menu = buildAppKitMenu(clickedInstanceID: nil)
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
            return
        }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showDashboardPopover()
        }
    }

    private func menuThumbnail(for pack: LoadedCharacterPack) -> NSImage {
        if let cached = cachedMenuThumbnails[pack.id] {
            return cached
        }
        let img = NSImage(cgImage: pack.previewImage, size: NSSize(width: 16, height: 16))
        img.isTemplate = false
        cachedMenuThumbnails[pack.id] = img
        return img
    }

    private func buildAppKitMenu(clickedInstanceID: String?) -> NSMenu {
        let menu = NSMenu()

        // 1. Primary Runner selection
        let primaryMenu = NSMenu()
        for pack in coordinator.availablePacks {
            let item = NSMenuItem(
                title: pack.manifest.displayName(),
                action: #selector(handleSelectPrimaryCharacter(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = pack.id
            item.state = (coordinator.preferences.primaryCharacterID == pack.id) ? .on : .off
            item.image = menuThumbnail(for: pack)
            primaryMenu.addItem(item)
        }
        let primaryRoot = NSMenuItem(title: "대표 러너 캐릭터", action: nil, keyEquivalent: "")
        primaryRoot.submenu = primaryMenu
        menu.addItem(primaryRoot)

        // 2. Toggle desktop presence per character (like CrawlFriends tray menu!)
        let activeDesktopSet = Set(coordinator.preferences.activeDesktopCharacterIDs)
        let toggleMenu = NSMenu()
        for pack in coordinator.availablePacks {
            let item = NSMenuItem(
                title: pack.manifest.displayName(),
                action: #selector(handleToggleDesktopCharacter(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = pack.id
            item.state = activeDesktopSet.contains(pack.id) ? .on : .off
            item.image = menuThumbnail(for: pack)
            toggleMenu.addItem(item)
        }
        let toggleRoot = NSMenuItem(title: "바탕화면 친구들 켜기/끄기", action: nil, keyEquivalent: "")
        toggleRoot.submenu = toggleMenu
        menu.addItem(toggleRoot)

        // 3. Spawn extra friend ("한 마리 더 부르기", up to 16!)
        let spawnMenu = NSMenu()
        for pack in coordinator.availablePacks {
            let item = NSMenuItem(
                title: "\(pack.manifest.displayName()) 한 마리 더",
                action: #selector(handleSpawnExtraFriend(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = pack.id
            item.image = menuThumbnail(for: pack)
            spawnMenu.addItem(item)
        }
        spawnMenu.addItem(.separator())
        let randomSpawn = NSMenuItem(title: "랜덤으로 한 마리 더", action: #selector(handleSpawnRandomFriend), keyEquivalent: "")
        randomSpawn.target = self
        spawnMenu.addItem(randomSpawn)

        let spawnRoot = NSMenuItem(title: "한 마리 더 부르기", action: nil, keyEquivalent: "")
        spawnRoot.submenu = spawnMenu
        menu.addItem(spawnRoot)

        // 4. Parachute drop all!
        let parachuteItem = NSMenuItem(
            title: "위에서 낙하산 타고 내려오기",
            action: #selector(handleParachuteDropAll),
            keyEquivalent: ""
        )
        parachuteItem.target = self
        menu.addItem(parachuteItem)

        // 4.5 Playful Content & Propeller Mischief Submenu
        let anticsMenu = NSMenu()

        let propItem = NSMenuItem(
            title: "프로펠러 달고 공중 비행 (+아이콘 낚아채기)",
            action: #selector(handleTriggerPropeller(_:)),
            keyEquivalent: ""
        )
        propItem.target = self
        propItem.representedObject = clickedInstanceID
        anticsMenu.addItem(propItem)

        let digItem = NSMenuItem(
            title: "Dock 아이콘 파기",
            action: #selector(handleTriggerDockDig(_:)),
            keyEquivalent: ""
        )
        digItem.target = self
        digItem.representedObject = clickedInstanceID
        anticsMenu.addItem(digItem)

        let pluckItem = NSMenuItem(
            title: "Dock 아이콘 빼먹기",
            action: #selector(handleTriggerDockPluck(_:)),
            keyEquivalent: ""
        )
        pluckItem.target = self
        pluckItem.representedObject = clickedInstanceID
        anticsMenu.addItem(pluckItem)

        let carryItem = NSMenuItem(
            title: "바탕화면 아이콘 물고 다니기",
            action: #selector(handleTriggerCarryDesktopIcon(_:)),
            keyEquivalent: ""
        )
        carryItem.target = self
        carryItem.representedObject = clickedInstanceID
        anticsMenu.addItem(carryItem)

        anticsMenu.addItem(.separator())

        let returnLootItem = NSMenuItem(
            title: "꺼낸 아이콘 모두 돌려놓기",
            action: #selector(handleReturnAllLoot),
            keyEquivalent: ""
        )
        returnLootItem.target = self
        anticsMenu.addItem(returnLootItem)

        let autoAnticsItem = NSMenuItem(
            title: "자율 장난 컨텐츠 켜기",
            action: #selector(handleTogglePlayfulAntics),
            keyEquivalent: ""
        )
        autoAnticsItem.target = self
        autoAnticsItem.state = coordinator.preferences.playfulAnticsEnabled ? .on : .off
        anticsMenu.addItem(autoAnticsItem)

        let anticsRoot = NSMenuItem(title: "장난 및 비행 시키기", action: nil, keyEquivalent: "")
        anticsRoot.submenu = anticsMenu
        menu.addItem(anticsRoot)

        if let instID = clickedInstanceID, coordinator.desktopStage.liveInstanceCount > 1 {
            let dismissItem = NSMenuItem(
                title: "이 친구 보내기",
                action: #selector(handleDismissClickedInstance(_:)),
                keyEquivalent: ""
            )
            dismissItem.target = self
            dismissItem.representedObject = instID
            menu.addItem(dismissItem)
        }

        menu.addItem(.separator())

        let showDesktopItem = NSMenuItem(
            title: "바탕화면에 캐릭터 표시",
            action: #selector(handleToggleDesktopEnabled),
            keyEquivalent: ""
        )
        showDesktopItem.target = self
        showDesktopItem.state = coordinator.preferences.desktopEnabled ? .on : .off
        menu.addItem(showDesktopItem)

        let clickThroughItem = NSMenuItem(
            title: "마우스 클릭 통과",
            action: #selector(handleToggleClickThrough),
            keyEquivalent: ""
        )
        clickThroughItem.target = self
        clickThroughItem.state = coordinator.preferences.clickThroughEnabled ? .on : .off
        menu.addItem(clickThroughItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "설정…", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let activityItem = NSMenuItem(
            title: "활성 상태 보기 열기",
            action: #selector(handleOpenActivityMonitor),
            keyEquivalent: ""
        )
        activityItem.target = self
        menu.addItem(activityItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "PacePup 종료", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func handleSelectPrimaryCharacter(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            coordinator.selectPrimaryCharacter(id)
        }
    }

    @objc private func handleToggleDesktopCharacter(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            coordinator.toggleDesktopCharacter(id)
        }
    }

    @objc private func handleSpawnExtraFriend(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            coordinator.spawnExtraFriend(characterID: id)
        }
    }

    @objc private func handleSpawnRandomFriend() {
        coordinator.spawnExtraFriend(characterID: nil)
    }

    @objc private func handleParachuteDropAll() {
        coordinator.parachuteDropAll()
    }

    @objc private func handleTriggerPropeller(_ sender: NSMenuItem) {
        coordinator.triggerPropellerFlight(instanceID: sender.representedObject as? String)
    }

    @objc private func handleTriggerDockDig(_ sender: NSMenuItem) {
        coordinator.triggerDockDig(instanceID: sender.representedObject as? String)
    }

    @objc private func handleTriggerDockPluck(_ sender: NSMenuItem) {
        coordinator.triggerDockPluck(instanceID: sender.representedObject as? String)
    }

    @objc private func handleTriggerCarryDesktopIcon(_ sender: NSMenuItem) {
        coordinator.triggerCarryDesktopIcon(instanceID: sender.representedObject as? String)
    }

    @objc private func handleReturnAllLoot() {
        coordinator.returnAllLoot()
    }

    @objc private func handleTogglePlayfulAntics() {
        coordinator.setPlayfulAnticsEnabled(!coordinator.preferences.playfulAnticsEnabled)
    }

    @objc private func handleDismissClickedInstance(_ sender: NSMenuItem) {
        if let instID = sender.representedObject as? String {
            coordinator.dismissDesktopInstance(instID)
        }
    }

    @objc private func handleToggleDesktopEnabled() {
        coordinator.setDesktopEnabled(!coordinator.preferences.desktopEnabled)
    }

    @objc private func handleToggleClickThrough() {
        coordinator.setClickThrough(!coordinator.preferences.clickThroughEnabled)
    }

    @objc private func handleOpenSettings() {
        openSettingsFromPopover()
    }

    @objc private func handleOpenActivityMonitor() {
        if popover.isShown {
            popover.performClose(nil)
        }
        coordinator.openActivityMonitor()
    }

    @objc private func handleQuit() {
        NSApplication.shared.terminate(nil)
    }

    public func refreshFromCoordinator() {
        let cfg = coordinator.preferences.menuBar
        let frame = coordinator.telemetryFrame
        let snap = frame.snapshot
        let vital = frame.vital
        let pack = coordinator.primaryPack
        let isFever = vital.feverLevel >= 0.42

        stripView.showsCPU = cfg.showsCPU
        stripView.showsMemory = cfg.showsMemory
        stripView.showsNetwork = cfg.showsNetwork
        stripView.showsStorage = cfg.showsStorage
        stripView.showsBattery = cfg.showsBattery && snap.battery.isInstalled

        stripView.cpuText = "\(Int(round(snap.cpu.totalPercentage)))%"
        stripView.memoryText = "\(Int(round(snap.memory.usedPercentage)))%"
        stripView.uploadText = NetworkStats.formatRate(snap.network.uploadBytesPerSec)
        stripView.downloadText = NetworkStats.formatRate(snap.network.downloadBytesPerSec)
        stripView.storageText = "\(Int(round(snap.storage.usedPercentage)))%"
        stripView.batteryText = "\(Int(round(snap.battery.percentage)))%"

        let width = stripView.preferredWidth()
        statusItem.length = width
        if let button = statusItem.button {
            stripView.frame = NSRect(x: 0, y: 0, width: width, height: max(22, button.bounds.height))
        }

        let runnerKey = "\(pack.id)|\(cfg.runnerStyle.rawValue)|\(isFever)"
        if runnerKey != activeRunnerKey {
            activeRunnerKey = runnerKey
            stripView.updateRunnerFrames(pack: pack, style: cfg.runnerStyle, feverish: isFever)
        }

        stripView.runnerLayer.updateSpeed(vital.menuBarRunnerSpeed)
        stripView.needsDisplay = true
    }
}

import AppKit
import Observation
import SwiftUI
import PacePupPackKit
import PacePupTelemetry

public enum PacePupSettingsSection: String, CaseIterable, Identifiable {
    case general
    case characters
    case menuBar

    public var id: String { rawValue }

    public var titleKo: String {
        switch self {
        case .general: return "일반"
        case .characters: return "캐릭터"
        case .menuBar: return "메뉴 막대"
        }
    }

    public var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .characters: return "pawprint"
        case .menuBar: return "menubar.rectangle"
        }
    }

    var toolbarIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier("com.froloth.pacepup.settings.\(rawValue)")
    }
}

@MainActor
@Observable
public final class SettingsTabSelectionModel {
    public var selected: PacePupSettingsSection = .general
    public init(selected: PacePupSettingsSection = .general) {
        self.selected = selected
    }
}

public struct PacePupSettingsView: View {
    @Bindable var coordinator: PacePupCoordinator
    @Bindable var tabModel: SettingsTabSelectionModel
    public var showsInlineTabHeader: Bool

    public init(
        coordinator: PacePupCoordinator,
        tabModel: SettingsTabSelectionModel = .init(),
        showsInlineTabHeader: Bool = false
    ) {
        self.coordinator = coordinator
        self.tabModel = tabModel
        self.showsInlineTabHeader = showsInlineTabHeader
    }

    public var body: some View {
        VStack(spacing: 0) {
            if showsInlineTabHeader {
                HStack(spacing: 6) {
                    ForEach(PacePupSettingsSection.allCases) { tab in
                        let active = tabModel.selected == tab
                        Button {
                            tabModel.selected = tab
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: tab.symbolName)
                                    .font(.system(size: 16, weight: .regular))
                                Text(tab.titleKo)
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .frame(width: 68, height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(active ? Color.primary.opacity(0.10) : Color.clear)
                            )
                            .foregroundStyle(active ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 4)
                Divider()
            }

            Group {
                switch tabModel.selected {
                case .general:
                    generalTab
                case .characters:
                    charactersTab
                case .menuBar:
                    menuBarTab
                }
            }
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var generalTab: some View {
        Form {
            Section("실행 및 모니터링") {
                Toggle(
                    "Mac 로그인 시 자동 실행",
                    isOn: Binding(
                        get: { coordinator.launchAtLoginEnabled },
                        set: { coordinator.setLaunchAtLogin($0) }
                    )
                )

                Picker(
                    "갱신 주기",
                    selection: Binding(
                        get: { coordinator.preferences.menuBar.updateIntervalSeconds },
                        set: { val in coordinator.updateMenuBarConfig { $0.updateIntervalSeconds = val } }
                    )
                ) {
                    Text("0.5초").tag(0.5)
                    Text("1초").tag(1.0)
                    Text("3초").tag(3.0)
                    Text("5초").tag(5.0)
                }
            }

            Section("바탕화면 캐릭터") {
                Toggle(
                    "바탕화면에 캐릭터 표시",
                    isOn: Binding(
                        get: { coordinator.preferences.desktopEnabled },
                        set: { coordinator.setDesktopEnabled($0) }
                    )
                )

                Toggle(
                    "모든 데스크톱(Spaces)에서 유지",
                    isOn: Binding(
                        get: { coordinator.preferences.followsAllDesktopSpaces },
                        set: { coordinator.setFollowsAllSpaces($0) }
                    )
                )
                .disabled(!coordinator.preferences.desktopEnabled)

                Toggle(
                    "전체 화면 앱 위에도 표시",
                    isOn: Binding(
                        get: { coordinator.preferences.followsFullScreenApps },
                        set: { coordinator.setFollowsFullScreen($0) }
                    )
                )
                .disabled(!coordinator.preferences.desktopEnabled)

                Toggle(
                    "마우스 클릭 통과",
                    isOn: Binding(
                        get: { coordinator.preferences.clickThroughEnabled },
                        set: { coordinator.setClickThrough($0) }
                    )
                )
                .disabled(!coordinator.preferences.desktopEnabled)

                Picker(
                    "크기",
                    selection: Binding(
                        get: { quantizedScale(coordinator.preferences.pupScale) },
                        set: { coordinator.setPupScale($0) }
                    )
                ) {
                    Text("작게").tag(0.8)
                    Text("보통").tag(1.0)
                    Text("크게").tag(1.25)
                }
                .pickerStyle(.segmented)
                .disabled(!coordinator.preferences.desktopEnabled)
            }
        }
        .formStyle(.grouped)
    }

    private var charactersTab: some View {
        Form {
            Section("캐릭터 선택") {
                ForEach(coordinator.availablePacks) { pack in
                    let isPrimary = coordinator.preferences.primaryCharacterID == pack.id
                    let isOnDesktop = coordinator.preferences.activeDesktopCharacterIDs.contains(pack.id)

                    HStack(spacing: 12) {
                        Image(decorative: pack.previewImage, scale: 2.0)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(pack.manifest.displayName())
                                .font(.body.weight(isPrimary ? .semibold : .regular))
                            Text(pack.manifest.displayTagline())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if isPrimary {
                            Text("대표")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        } else {
                            Button("대표로 설정") {
                                coordinator.selectPrimaryCharacter(pack.id)
                            }
                            .controlSize(.small)
                        }

                        Toggle(
                            "",
                            isOn: Binding(
                                get: { isOnDesktop },
                                set: { _ in coordinator.toggleDesktopCharacter(pack.id) }
                            )
                        )
                        .labelsHidden()
                        .help("바탕화면에 함께 표시")
                    }
                }
            }

            Section("동작") {
                Toggle(
                    "Dock 파기·아이콘 빼먹기·프로펠러 비행",
                    isOn: Binding(
                        get: { coordinator.preferences.playfulAnticsEnabled },
                        set: { coordinator.setPlayfulAnticsEnabled($0) }
                    )
                )

                Toggle(
                    "부하가 높을 때 달리기 속도 늦추기",
                    isOn: Binding(
                        get: { coordinator.preferences.invertRunnerSpeedUnderLoad },
                        set: { coordinator.setInvertRunnerSpeedUnderLoad($0) }
                    )
                )

                HStack {
                    Button("위에서 낙하산 강하") {
                        coordinator.parachuteDropAll()
                    }
                    Button("프로펠러 비행") {
                        coordinator.triggerPropellerFlight()
                    }
                    Button("Dock 장난") {
                        coordinator.triggerDockPluck()
                    }
                    Spacer()
                    Button("아이콘 돌려놓기") {
                        coordinator.returnAllLoot()
                    }
                }

                HStack {
                    Button("랜덤 한 마리 더") {
                        coordinator.spawnExtraFriend(characterID: nil)
                    }
                    Spacer()
                    Button("팩 다시 읽기") {
                        coordinator.reloadCharacterPacks()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var menuBarTab: some View {
        Form {
            Section("러너 아이콘") {
                Picker(
                    "아이콘 스타일",
                    selection: Binding(
                        get: { coordinator.preferences.menuBar.runnerStyle },
                        set: { style in coordinator.updateMenuBarConfig { $0.runnerStyle = style } }
                    )
                ) {
                    ForEach(MenuBarRunnerStyle.allCases) { style in
                        Text(style.titleKo).tag(style)
                    }
                }
            }

            Section("메뉴 막대에 함께 표시할 수치") {
                Toggle(
                    "CPU 사용률",
                    isOn: Binding(
                        get: { coordinator.preferences.menuBar.showsCPU },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsCPU = v } }
                    )
                )
                Toggle(
                    "메모리 사용률",
                    isOn: Binding(
                        get: { coordinator.preferences.menuBar.showsMemory },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsMemory = v } }
                    )
                )
                Toggle(
                    "네트워크 속도",
                    isOn: Binding(
                        get: { coordinator.preferences.menuBar.showsNetwork },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsNetwork = v } }
                    )
                )
                Toggle(
                    "저장공간 사용률",
                    isOn: Binding(
                        get: { coordinator.preferences.menuBar.showsStorage },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsStorage = v } }
                    )
                )
                Toggle(
                    "배터리 잔량",
                    isOn: Binding(
                        get: { coordinator.preferences.menuBar.showsBattery },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsBattery = v } }
                    )
                )
            }
        }
        .formStyle(.grouped)
    }

    private func quantizedScale(_ raw: Double) -> Double {
        if raw < 0.9 { return 0.8 }
        if raw > 1.12 { return 1.25 }
        return 1.0
    }
}

@MainActor
public final class PacePupSettingsWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private let coordinator: PacePupCoordinator
    private let tabModel = SettingsTabSelectionModel()
    private var window: NSWindow?

    public init(coordinator: PacePupCoordinator) {
        self.coordinator = coordinator
        super.init()
    }

    public func showSettingsWindow() {
        if let existing = window {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(
            rootView: PacePupSettingsView(
                coordinator: coordinator,
                tabModel: tabModel,
                showsInlineTabHeader: false
            )
        )
        hosting.sizingOptions = [.preferredContentSize]

        let win = NSWindow(contentViewController: hosting)
        win.title = tabModel.selected.titleKo
        win.styleMask = [.titled, .closable]
        win.toolbarStyle = .preference
        win.isReleasedWhenClosed = false
        win.delegate = self

        let toolbar = NSToolbar(identifier: "com.froloth.pacepup.settings.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = tabModel.selected.toolbarIdentifier
        win.toolbar = toolbar
        win.center()

        self.window = win
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - NSToolbarDelegate (Native macOS Preferences Toolbar)

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        PacePupSettingsSection.allCases.map(\.toolbarIdentifier)
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        PacePupSettingsSection.allCases.map(\.toolbarIdentifier)
    }

    public func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        PacePupSettingsSection.allCases.map(\.toolbarIdentifier)
    }

    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let section = PacePupSettingsSection.allCases.first(where: { $0.toolbarIdentifier == itemIdentifier }) else {
            return nil
        }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = section.titleKo
        item.paletteLabel = section.titleKo
        item.image = NSImage(systemSymbolName: section.symbolName, accessibilityDescription: section.titleKo)
        item.target = self
        item.action = #selector(handleToolbarTabSelected(_:))
        return item
    }

    @objc private func handleToolbarTabSelected(_ sender: NSToolbarItem) {
        guard let section = PacePupSettingsSection.allCases.first(where: { $0.toolbarIdentifier == sender.itemIdentifier }) else {
            return
        }
        tabModel.selected = section
        window?.title = section.titleKo
    }
}

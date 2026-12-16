import PacePupDesktop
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
        case .general: return "바탕화면"
        case .characters: return "캐릭터·동작"
        case .menuBar: return "메뉴 막대"
        }
    }

    public var symbolName: String {
        switch self {
        case .general: return "macwindow"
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

// MARK: - Tab 1: 바탕화면 (Desktop Display, Size & Spaces)

private struct DesktopGeneralSettingsTab: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let prefs = coordinator.preferences

        Form {
            Section("바탕화면 표시") {
                Toggle(
                    "바탕화면에 캐릭터 표시",
                    isOn: Binding(
                        get: { prefs.desktopEnabled },
                        set: { coordinator.setDesktopEnabled($0) }
                    )
                )

                Picker(
                    "캐릭터 크기",
                    selection: Binding(
                        get: { Self.quantizedScale(prefs.pupScale) },
                        set: { coordinator.setPupScale($0) }
                    )
                ) {
                    Text("작게").tag(0.8)
                    Text("보통").tag(1.0)
                    Text("크게").tag(1.25)
                }
                .pickerStyle(.segmented)
                .disabled(!prefs.desktopEnabled)

                Toggle(
                    "마우스 클릭 통과 (뒤쪽 앱 바로 클릭)",
                    isOn: Binding(
                        get: { prefs.clickThroughEnabled },
                        set: { coordinator.setClickThrough($0) }
                    )
                )
                .disabled(!prefs.desktopEnabled)
            }

            Section {
                let korean = Locale.preferredLanguages.first?.hasPrefix("ko") == true
                Picker(korean ? "MacPilot 연동" : "MacPilot reactions", selection: Binding(
                    get: { prefs.macPilotCompanionMode },
                    set: { coordinator.setCompanionMode($0) }
                )) {
                    Text(korean ? "끄기" : "Off").tag(MacPilotCompanionMode.off)
                    Text(korean ? "절제" : "Subtle").tag(MacPilotCompanionMode.subtle)
                    Text(korean ? "활기" : "Lively").tag(MacPilotCompanionMode.lively)
                }.pickerStyle(.segmented)
                Text(korean ? "연동을 꺼도 캐릭터는 항상 작업 영역을 피하고 승인 중에는 숨습니다."
                            : "Even when off, pups always avoid work areas and hide during approvals.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("데스크톱 및 시스템") {
                Toggle(
                    "모든 데스크톱(Spaces) 따라오기",
                    isOn: Binding(
                        get: { prefs.followsAllDesktopSpaces },
                        set: { coordinator.setFollowsAllSpaces($0) }
                    )
                )
                .disabled(!prefs.desktopEnabled)

                Toggle(
                    "전체 화면 앱 위에도 표시",
                    isOn: Binding(
                        get: { prefs.followsFullScreenApps },
                        set: { coordinator.setFollowsFullScreen($0) }
                    )
                )
                .disabled(!prefs.desktopEnabled)

                Toggle(
                    "Mac 로그인 시 자동 실행",
                    isOn: Binding(
                        get: { coordinator.launchAtLoginEnabled },
                        set: { coordinator.setLaunchAtLogin($0) }
                    )
                )
            }
        }
        .formStyle(.grouped)
    }

    private static func quantizedScale(_ raw: Double) -> Double {
        if raw < 0.9 { return 0.8 }
        if raw > 1.12 { return 1.25 }
        return 1.0
    }
}

// MARK: - Tab 2: 캐릭터·동작 (Character Roster, Editor Text Perching & Non-Destructive Mischief)

private struct CharacterRosterSettingsRow: View {
    let pack: LoadedCharacterPack
    let isPrimary: Bool
    let isOnDesktop: Bool
    let onSelectPrimary: () -> Void
    let onToggleDesktop: () -> Void

    var body: some View {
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
                Text("메뉴바 대표")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            } else {
                Button("메뉴바로 설정", action: onSelectPrimary)
                    .controlSize(.small)
            }

            Toggle(
                "",
                isOn: Binding(
                    get: { isOnDesktop },
                    set: { _ in onToggleDesktop() }
                )
            )
            .labelsHidden()
            .help("바탕화면에 표시")
        }
    }
}

private struct CharactersAndBehaviorSettingsTab: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let prefs = coordinator.preferences
        let activeDesktopSet = Set(prefs.activeDesktopCharacterIDs)
        let needsAXPermission = (prefs.textLinePerchingEnabled || prefs.textSnatchMischiefEnabled)
            && !coordinator.isAccessibilityTrusted

        Form {
            Section("친구들") {
                ForEach(coordinator.availablePacks) { pack in
                    CharacterRosterSettingsRow(
                        pack: pack,
                        isPrimary: prefs.primaryCharacterID == pack.id,
                        isOnDesktop: activeDesktopSet.contains(pack.id),
                        onSelectPrimary: { coordinator.selectPrimaryCharacter(pack.id) },
                        onToggleDesktop: { coordinator.toggleDesktopCharacter(pack.id) }
                    )
                }
            }

            Section("입력창 상호작용 (Xcode·메모·텍스트 입력창)") {
                Toggle(
                    "입력창 텍스트 줄 위에 착지",
                    isOn: Binding(
                        get: { prefs.textLinePerchingEnabled },
                        set: { coordinator.setTextLinePerchingEnabled($0) }
                    )
                )

                VStack(alignment: .leading, spacing: 4) {
                    Toggle(
                        "입력된 텍스트 단어 빼먹기 장난",
                        isOn: Binding(
                            get: { prefs.textSnatchMischiefEnabled },
                            set: { coordinator.setTextSnatchMischiefEnabled($0) }
                        )
                    )
                    Text("실제 텍스트는 절대 수정하지 않고 시각적으로만 단어 조각을 물고 다니다 키 입력·스크롤 시 즉시 복구합니다.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if needsAXPermission {
                    HStack {
                        Label("손쉬운 사용 권한이 허용되어야 입력창 텍스트 위치를 인식합니다.", systemImage: "hand.raised")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("권한 허용…") {
                            coordinator.requestAccessibilityPermissionPrompt()
                        }
                        .controlSize(.small)
                    }
                }
            }

            Section("바탕화면 자율 동작") {
                Toggle(
                    "Dock·바탕화면 아이콘 장난 및 프로펠러 비행",
                    isOn: Binding(
                        get: { prefs.playfulAnticsEnabled },
                        set: { coordinator.setPlayfulAnticsEnabled($0) }
                    )
                )

                Toggle(
                    "시스템 부하가 높을 때 달리기 속도 늦추기",
                    isOn: Binding(
                        get: { prefs.invertRunnerSpeedUnderLoad },
                        set: { coordinator.setInvertRunnerSpeedUnderLoad($0) }
                    )
                )
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Tab 3: 메뉴 막대 (Status Bar Runner, Refresh Rate & Metrics)

private struct MenuBarDisplaySettingsTab: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let menuCfg = coordinator.preferences.menuBar

        Form {
            Section("상단 메뉴 막대 러너") {
                Picker(
                    "아이콘 스타일",
                    selection: Binding(
                        get: { menuCfg.runnerStyle },
                        set: { style in coordinator.updateMenuBarConfig { $0.runnerStyle = style } }
                    )
                ) {
                    ForEach(MenuBarRunnerStyle.allCases) { style in
                        Text(style.titleKo).tag(style)
                    }
                }

                Picker(
                    "수치 갱신 주기",
                    selection: Binding(
                        get: { menuCfg.updateIntervalSeconds },
                        set: { val in coordinator.updateMenuBarConfig { $0.updateIntervalSeconds = val } }
                    )
                ) {
                    Text("0.5초").tag(0.5)
                    Text("1초").tag(1.0)
                    Text("3초").tag(3.0)
                    Text("5초").tag(5.0)
                }
            }

            Section("메뉴 막대에 함께 표시할 수치") {
                Toggle(
                    "CPU 사용률",
                    isOn: Binding(
                        get: { menuCfg.showsCPU },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsCPU = v } }
                    )
                )
                Toggle(
                    "메모리 사용률",
                    isOn: Binding(
                        get: { menuCfg.showsMemory },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsMemory = v } }
                    )
                )
                Toggle(
                    "네트워크 속도",
                    isOn: Binding(
                        get: { menuCfg.showsNetwork },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsNetwork = v } }
                    )
                )
                Toggle(
                    "저장공간 사용률",
                    isOn: Binding(
                        get: { menuCfg.showsStorage },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsStorage = v } }
                    )
                )
                Toggle(
                    "배터리 잔량",
                    isOn: Binding(
                        get: { menuCfg.showsBattery },
                        set: { v in coordinator.updateMenuBarConfig { $0.showsBattery = v } }
                    )
                )
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Root Preferences View & Native macOS Toolbar Window Controller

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
                            .frame(width: 76, height: 44)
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

            switch tabModel.selected {
            case .general:
                DesktopGeneralSettingsTab(coordinator: coordinator)
            case .characters:
                CharactersAndBehaviorSettingsTab(coordinator: coordinator)
            case .menuBar:
                MenuBarDisplaySettingsTab(coordinator: coordinator)
            }
        }
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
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

    // MARK: - NSToolbarDelegate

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

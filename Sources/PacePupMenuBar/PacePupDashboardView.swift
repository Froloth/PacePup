import AppKit
import SwiftUI
import PacePupPackKit
import PacePupTelemetry

// MARK: - Isolated Sparkline & Progress Primitives

struct MiniSparklineView: View {
    let values: [Double]
    var maxValue: Double = 100.0
    var tint: Color = .accentColor

    var body: some View {
        Path { path in
            let count = values.count
            guard count > 1 else { return }
            let width: CGFloat = 124.0
            let height: CGFloat = 18.0
            let step = width / CGFloat(count - 1)
            let denom = max(1.0, maxValue)

            path.move(to: CGPoint(x: 0, y: height))
            for (offset, raw) in values.enumerated() {
                let normalized = min(1.0, max(0.03, raw / denom))
                let y = height - (height - 2.0) * CGFloat(normalized)
                path.addLine(to: CGPoint(x: step * CGFloat(offset), y: y))
            }
            path.addLine(to: CGPoint(x: width, y: height))
            path.closeSubpath()
        }
        .fill(tint.opacity(0.28))
        .overlay {
            Path { path in
                let count = values.count
                guard count > 1 else { return }
                let width: CGFloat = 124.0
                let height: CGFloat = 18.0
                let step = width / CGFloat(count - 1)
                let denom = max(1.0, maxValue)

                for (offset, raw) in values.enumerated() {
                    let normalized = min(1.0, max(0.03, raw / denom))
                    let pt = CGPoint(
                        x: step * CGFloat(offset),
                        y: height - (height - 2.0) * CGFloat(normalized)
                    )
                    if offset == 0 {
                        path.move(to: pt)
                    } else {
                        path.addLine(to: pt)
                    }
                }
            }
            .stroke(tint, lineWidth: 1.3)
        }
        .frame(width: 124, height: 18)
    }
}

struct CompactBarGraphView: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            let clamped = min(100.0, max(0.0, value)) / 100.0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(4, geo.size.width * clamped))
            }
        }
        .frame(height: 6)
    }
}

// MARK: - 1. Header Section (Master Desktop Switch & Live Mood Pill)

private struct DashboardMoodBadge: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let mood = coordinator.telemetryFrame.vital.mood
        let (label, dotColor): (String, Color) = switch mood {
        case .resting: ("휴식", .secondary)
        case .calm: ("평온", .green)
        case .walking: ("산책", .mint)
        case .running: ("활발", .blue)
        case .networkSprint: ("질주", .cyan)
        case .feverish: ("과부하", .red)
        }

        HStack(spacing: 4) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(.fill.tertiary, in: Capsule())
    }
}

private struct DashboardHeaderBar: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let isDesktopOn = coordinator.preferences.desktopEnabled

        HStack(spacing: 8) {
            Text("PacePup")
                .font(.system(size: 13.5, weight: .semibold))

            DashboardMoodBadge(coordinator: coordinator)

            Spacer()

            HStack(spacing: 6) {
                Text("바탕화면")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isDesktopOn ? .primary : .secondary)

                Toggle(
                    "바탕화면 표시",
                    isOn: Binding(
                        get: { isDesktopOn },
                        set: { coordinator.setDesktopEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 4)
    }
}

// MARK: - 1.5 Live Accessibility Permission Notice (Only Shown When Untrusted)

private struct AccessibilityPermissionBanner: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let prefs = coordinator.preferences
        let needsAX = (prefs.textLinePerchingEnabled || prefs.textSnatchMischiefEnabled)
            && !coordinator.accessibilityGranted

        if needsAX {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)

                Text("Xcode 텍스트 인식을 위해 권한을 켜주세요")
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button("권한 열기") {
                    coordinator.requestAccessibilityPermissionPrompt()
                }
                .controlSize(.mini)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
            }
        }
    }
}

// MARK: - 2. Direct 1-Click Character Roster (Zero Submenus!)

private struct CharacterQuickTile: View {
    let pack: LoadedCharacterPack
    let isOnDesktop: Bool
    let isPrimaryRunner: Bool
    let canToggleOff: Bool
    let onToggleDesktop: () -> Void
    let onSelectPrimary: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            Button(action: onToggleDesktop) {
                VStack(spacing: 3) {
                    Image(decorative: pack.previewImage, scale: 2.0)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                        .opacity(isOnDesktop ? 1.0 : 0.42)

                    Text(pack.manifest.displayName())
                        .font(.system(size: 10.5, weight: isOnDesktop ? .semibold : .regular))
                        .foregroundStyle(isOnDesktop ? .primary : .secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
                .padding(.bottom, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isOnDesktop
                ? (canToggleOff ? "클릭하여 바탕화면에서 쉬게 하기" : "최소 한 마리는 바탕화면에 남습니다")
                : "클릭하여 바탕화면으로 부르기"
            )

            Button(action: onSelectPrimary) {
                Text(isPrimaryRunner ? "★ 메뉴바" : "메뉴바")
                    .font(.system(size: 9.5, weight: isPrimaryRunner ? .semibold : .medium))
                    .foregroundStyle(isPrimaryRunner ? Color.white : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule()
                            .fill(isPrimaryRunner ? Color.accentColor : Color.primary.opacity(0.07))
                    )
                    .padding(.horizontal, 5)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 5)
            .help("상단 메뉴 막대 러너로 지정")
        }
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isOnDesktop ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.03))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isOnDesktop ? Color.accentColor.opacity(0.38) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        }
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(isOnDesktop ? Color.green : Color.secondary.opacity(0.28))
                .frame(width: 6, height: 6)
                .padding(6)
        }
    }
}

private struct DirectCharacterRosterCard: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let primaryID = coordinator.preferences.primaryCharacterID
        let activeDesktopIDs = Set(coordinator.preferences.activeDesktopCharacterIDs)
        let canRemoveOne = activeDesktopIDs.count > 1

        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("친구들")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("클릭해 바탕화면 출현")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                Spacer()

                Button {
                    coordinator.spawnExtraFriend(characterID: nil)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("한 마리 더")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.fill.tertiary, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("랜덤 친구를 낙하산으로 한 마리 더 부릅니다 (최대 16마리)")
            }

            HStack(spacing: 6) {
                ForEach(coordinator.availablePacks) { pack in
                    CharacterQuickTile(
                        pack: pack,
                        isOnDesktop: activeDesktopIDs.contains(pack.id),
                        isPrimaryRunner: primaryID == pack.id,
                        canToggleOff: canRemoveOne,
                        onToggleDesktop: { coordinator.toggleDesktopCharacter(pack.id) },
                        onSelectPrimary: { coordinator.selectPrimaryCharacter(pack.id) }
                    )
                }
            }
        }
        .padding(9)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - 3. 1-Click Actions & Everyday Quick Switches

private struct ParachuteGlyphView: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let canopyBottom = h * 0.48
            var dome = Path()
            dome.move(to: CGPoint(x: w * 0.10, y: canopyBottom))
            dome.addCurve(
                to: CGPoint(x: w * 0.90, y: canopyBottom),
                control1: CGPoint(x: w * 0.10, y: -h * 0.04),
                control2: CGPoint(x: w * 0.90, y: -h * 0.04)
            )
            dome.closeSubpath()
            ctx.fill(dome, with: .foreground)

            let anchor = CGPoint(x: w * 0.50, y: h * 0.90)
            for xRatio in [0.16, 0.50, 0.84] {
                var line = Path()
                line.move(to: CGPoint(x: w * xRatio, y: canopyBottom))
                line.addLine(to: anchor)
                ctx.stroke(line, with: .foreground, lineWidth: 1.25)
            }
            let dot = Path(ellipseIn: CGRect(x: anchor.x - 1.5, y: anchor.y - 1.2, width: 3.0, height: 3.0))
            ctx.fill(dot, with: .foreground)
        }
        .frame(width: 15, height: 15)
    }
}

private struct ActionTileButton: View {
    let symbolName: String?
    let title: String
    let helpText: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                if let symbolName {
                    Image(systemName: symbolName)
                        .font(.system(size: 13, weight: .medium))
                        .frame(height: 15)
                } else {
                    ParachuteGlyphView()
                }
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
    }
}

private struct QuickSwitchChip: View {
    let symbolName: String
    let title: String
    let isOn: Bool
    let helpText: String
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 6) {
                Image(systemName: symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                    .frame(width: 14)

                Text(title)
                    .font(.system(size: 11, weight: isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 2)

                Circle()
                    .fill(isOn ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isOn ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        isOn ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07),
                        lineWidth: 1
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText)
    }
}

private struct QuickActionsAndSwitchesCard: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let prefs = coordinator.preferences

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ActionTileButton(
                    symbolName: nil,
                    title: "낙하산",
                    helpText: "모두 화면 위에서 낙하산 타고 내려오기"
                ) {
                    coordinator.parachuteDropAll()
                }

                ActionTileButton(
                    symbolName: "fanblades.fill",
                    title: "프로펠러",
                    helpText: "프로펠러 모자를 쓰고 공중 비행하기"
                ) {
                    coordinator.triggerPropellerFlight()
                }

                ActionTileButton(
                    symbolName: "character.cursor.ibeam",
                    title: "단어 장난",
                    helpText: "입력창의 단어를 손상 없이 쏙 뽑아 물고 다니기"
                ) {
                    coordinator.triggerTextTokenSnatch()
                }

                ActionTileButton(
                    symbolName: "arrow.uturn.backward",
                    title: "돌려놓기",
                    helpText: "가져간 아이콘과 텍스트 단어를 즉시 제자리에 복구"
                ) {
                    coordinator.returnAllLoot()
                }
            }

            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    QuickSwitchChip(
                        symbolName: "cursorarrow.click.2",
                        title: "클릭 통과",
                        isOn: prefs.clickThroughEnabled,
                        helpText: "캐릭터 위를 클릭해도 뒤쪽 앱이 바로 클릭됩니다"
                    ) {
                        coordinator.setClickThrough(!prefs.clickThroughEnabled)
                    }

                    QuickSwitchChip(
                        symbolName: "text.line.first.and.arrowtriangle.forward",
                        title: "텍스트 착지",
                        isOn: prefs.textLinePerchingEnabled,
                        helpText: "Xcode·메모 등의 텍스트 줄 위에 올라타고 스크롤을 따라갑니다"
                    ) {
                        coordinator.setTextLinePerchingEnabled(!prefs.textLinePerchingEnabled)
                    }
                }

                HStack(spacing: 6) {
                    QuickSwitchChip(
                        symbolName: "text.quote",
                        title: "단어 빼먹기",
                        isOn: prefs.textSnatchMischiefEnabled,
                        helpText: "실제 텍스트는 건드리지 않고 단어 조각만 물고 다니다 타이핑 시 즉시 돌려놓습니다"
                    ) {
                        coordinator.setTextSnatchMischiefEnabled(!prefs.textSnatchMischiefEnabled)
                    }

                    QuickSwitchChip(
                        symbolName: "sparkles",
                        title: "아이콘 장난",
                        isOn: prefs.playfulAnticsEnabled,
                        helpText: "자율 프로펠러 비행 및 Dock·바탕화면 아이콘 장난을 허용합니다"
                    ) {
                        coordinator.setPlayfulAnticsEnabled(!prefs.playfulAnticsEnabled)
                    }
                }
            }
        }
        .padding(9)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - 4. Isolated 2x2 System Vital Bento Grid (Only Redraws on 1Hz Telemetry Tick)

private struct CompactTelemetryBentoCard: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        let frame = coordinator.telemetryFrame
        let snap = frame.snapshot

        VStack(spacing: 6) {
            HStack(spacing: 6) {
                // CPU Tile
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("CPU")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.0f%%", snap.cpu.totalPercentage))
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                    }
                    MiniSparklineView(values: frame.cpuHistory.values)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9))

                // Memory Tile
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "memorychip")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("메모리")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(String(format: "%.0f%%", snap.memory.usedPercentage))
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                    }
                    MiniSparklineView(values: frame.memoryHistory.values)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9))
            }

            HStack(spacing: 6) {
                // Network Tile
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Image(systemName: "network")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("네트워크")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 8) {
                        Text("↓ \(NetworkStats.formatRate(snap.network.downloadBytesPerSec))")
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                        Spacer(minLength: 2)
                        Text("↑ \(NetworkStats.formatRate(snap.network.uploadBytesPerSec))")
                            .font(.system(size: 10, weight: .regular))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9))

                // Battery / Storage Tile
                VStack(alignment: .leading, spacing: 3) {
                    if snap.battery.isInstalled {
                        HStack(spacing: 5) {
                            Image(systemName: snap.battery.isCharging ? "battery.100percent.bolt" : "battery.100percent")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(String(format: "배터리 %.0f%%", snap.battery.percentage))
                                .font(.system(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                        }
                        Text("저장 여유 \(StorageStats.formatBytes(snap.storage.availableBytes))")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: "internaldrive")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("저장공간")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.0f%%", snap.storage.usedPercentage))
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                        }
                        CompactBarGraphView(value: snap.storage.usedPercentage)
                            .padding(.top, 3)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9))
            }
        }
        .padding(8)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - 5. Footer Bar (Direct 1-Click Settings, Activity Monitor & Quit)

private struct DashboardFooterBar: View {
    let coordinator: PacePupCoordinator

    var body: some View {
        HStack(spacing: 10) {
            Button {
                coordinator.openActivityMonitor()
            } label: {
                Label("활성 상태 보기", systemImage: "waveform.path.ecg")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                coordinator.requestOpenSettings()
            } label: {
                Label("설정…", systemImage: "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.plain)

            Divider()
                .frame(height: 11)

            Button {
                coordinator.quitApplication()
            } label: {
                Text("종료")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

// MARK: - Root Menu Bar Popover

public struct PacePupDashboardView: View {
    let coordinator: PacePupCoordinator

    public init(
        coordinator: PacePupCoordinator,
        onRequestOpenSettings: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(spacing: 9) {
            DashboardHeaderBar(coordinator: coordinator)
            AccessibilityPermissionBanner(coordinator: coordinator)
            DirectCharacterRosterCard(coordinator: coordinator)
            QuickActionsAndSwitchesCard(coordinator: coordinator)
            CompactTelemetryBentoCard(coordinator: coordinator)
            DashboardFooterBar(coordinator: coordinator)
        }
        .frame(width: 316)
        .fixedSize()
        .padding(11)
    }
}

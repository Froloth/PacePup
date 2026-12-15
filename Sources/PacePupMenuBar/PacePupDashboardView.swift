import AppKit
import SwiftUI
import PacePupPackKit
import PacePupTelemetry

struct CompactLineGraphView: View {
    var values: [Double]
    var maxValue: Double = 100.0

    var body: some View {
        Path { path in
            let count = values.count
            let step = 120.0 / CGFloat(max(1, count - 1))
            let denom = max(1.0, maxValue)
            path.move(to: CGPoint(x: 0, y: 16))
            for (offset, raw) in values.enumerated() {
                let normalized = min(100.0, max(2.0, (raw / denom) * 100.0))
                path.addLine(to: CGPoint(x: step * CGFloat(offset), y: 16.0 - 0.16 * normalized))
            }
            path.addLine(to: CGPoint(x: 120, y: 16))
            path.closeSubpath()
        }
        .fill(Color.accentColor)
        .frame(width: 120, height: 16)
    }
}

struct CompactBarGraphView: View {
    var value: Double

    var body: some View {
        Rectangle()
            .frame(width: 120, height: 8)
            .foregroundStyle(Color.clear)
            .border(Color.accentColor, width: 0.5)
            .overlay(alignment: .leading) {
                Rectangle()
                    .frame(width: 120.0 * min(100.0, max(0.0, value)) / 100.0, height: 8)
                    .foregroundStyle(Color.accentColor)
            }
    }
}

struct MetricSectionRow<Accessory: View>: View {
    var systemImage: String
    var summary: String
    var details: [String]
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: systemImage)
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
                .foregroundStyle(.primary)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: summary)
                    .font(.system(size: 12.5, weight: .medium))
                    .monospacedDigit()

                VStack(alignment: .leading, spacing: 2) {
                    ForEach(details, id: \.self) { line in
                        Text(verbatim: line)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    accessory()
                        .padding(.top, 2)
                }
                .padding(.leading, 10)
            }
        }
        .fixedSize()
        .padding(.leading, 6)
    }
}

/// Pure AppKit `NSButton` that pops a native `NSMenu` inside its own tracking runloop.
/// Because it is not a SwiftUI `Menu`, 1-second telemetry state updates NEVER close or flicker an open menu!
struct AppKitPopUpMenuButton: NSViewRepresentable {
    var buildMenu: () -> NSMenu?

    final class Coordinator: NSObject {
        var buildMenu: () -> NSMenu?
        init(buildMenu: @escaping () -> NSMenu?) {
            self.buildMenu = buildMenu
        }

        @MainActor
        @objc func handleClick(_ sender: NSButton) {
            guard let menu = buildMenu() else { return }
            let pt = NSPoint(x: 0, y: sender.bounds.height + 4)
            menu.popUp(positioning: nil, at: pt, in: sender)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(buildMenu: buildMenu)
    }

    func makeNSView(context: Context) -> NSButton {
        let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 22))
        btn.bezelStyle = .accessoryBarAction
        btn.isBordered = false
        if let img = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "메뉴") {
            btn.image = img.withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
        }
        btn.imagePosition = .imageOnly
        btn.target = context.coordinator
        btn.action = #selector(Coordinator.handleClick(_:))
        return btn
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.buildMenu = buildMenu
    }
}

/// Isolated telemetry child view so 1-second metrics ticks ONLY redraw this card,
/// never touching the header menu button or character switcher strip.
struct LiveTelemetryStackCard: View {
    var coordinator: PacePupCoordinator

    var body: some View {
        let snap = coordinator.telemetryFrame.snapshot
        let frame = coordinator.telemetryFrame

        VStack(alignment: .leading, spacing: 8) {
            MetricSectionRow(
                systemImage: "cpu",
                summary: String(format: "CPU: %.1f%%", snap.cpu.totalPercentage),
                details: [
                    String(format: "시스템: %.1f%%", snap.cpu.systemPercentage),
                    String(format: "사용자: %.1f%%", snap.cpu.userPercentage),
                    String(format: "유휴: %.1f%%", snap.cpu.idlePercentage)
                ]
            ) {
                CompactLineGraphView(values: frame.cpuHistory.values)
            }

            Divider()

            MetricSectionRow(
                systemImage: "memorychip",
                summary: String(format: "메모리: %.1f%%", snap.memory.usedPercentage),
                details: [
                    String(format: "메모리 압력: %.0f%%", snap.memory.pressurePercentage),
                    "사용 중: \(StorageStats.formatBytes(snap.memory.usedBytes)) / \(StorageStats.formatBytes(snap.memory.totalBytes))"
                ]
            ) {
                CompactLineGraphView(values: frame.memoryHistory.values)
            }

            Divider()

            MetricSectionRow(
                systemImage: "internaldrive",
                summary: String(format: "저장공간: %.1f%%", snap.storage.usedPercentage),
                details: [
                    "\(StorageStats.formatBytes(snap.storage.availableBytes)) 사용 가능 (전체 \(StorageStats.formatBytes(snap.storage.totalBytes)))"
                ]
            ) {
                CompactBarGraphView(value: snap.storage.usedPercentage)
            }

            if snap.battery.isInstalled {
                Divider()

                MetricSectionRow(
                    systemImage: snap.battery.isCharging ? "battery.100percent.bolt" : "battery.100percent",
                    summary: String(format: "배터리: %.0f%%", snap.battery.percentage),
                    details: [
                        snap.battery.isCharging ? "전원 어댑터 · 충전 중" : (snap.battery.isPluggedIn ? "전원 어댑터 연결됨" : "배터리 전원")
                    ]
                ) {
                    EmptyView()
                }
            }

            Divider()

            MetricSectionRow(
                systemImage: "network",
                summary: "네트워크",
                details: [
                    "보냄: \(NetworkStats.formatRate(snap.network.uploadBytesPerSec))",
                    "받음: \(NetworkStats.formatRate(snap.network.downloadBytesPerSec))"
                ]
            ) {
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Isolated 1-click character strip so switching menu bar runner or summoning friends never requires nested menus.
struct QuickCharacterStrip: View {
    var coordinator: PacePupCoordinator

    var body: some View {
        let primaryID = coordinator.preferences.primaryCharacterID
        let activeDesktopIDs = Set(coordinator.preferences.activeDesktopCharacterIDs)

        HStack(spacing: 6) {
            ForEach(coordinator.availablePacks) { pack in
                let isPrimary = (primaryID == pack.id)
                let isOnDesktop = activeDesktopIDs.contains(pack.id)

                Button {
                    coordinator.selectPrimaryCharacter(pack.id)
                } label: {
                    VStack(spacing: 2) {
                        Image(decorative: pack.previewImage, scale: 2.0)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(width: 26, height: 26)

                        Text(pack.manifest.displayName())
                            .font(.system(size: 10, weight: isPrimary ? .semibold : .regular))
                            .foregroundStyle(isPrimary ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 9)
                            .fill(isPrimary ? Color.accentColor.opacity(0.16) : Color.clear)
                    )
                    .overlay(alignment: .topTrailing) {
                        if isOnDesktop {
                            Circle()
                                .fill(Color.accentColor)
                                .frame(width: 5, height: 5)
                                .padding(5)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 11))
    }
}

public struct PacePupDashboardView: View {
    var coordinator: PacePupCoordinator

    public init(
        coordinator: PacePupCoordinator,
        onRequestOpenSettings: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("PacePup")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 6)

                Spacer()

                Button {
                    coordinator.parachuteDropAll()
                } label: {
                    Image(systemName: "parachute.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("위에서 낙하산 타고 내려오기")

                AppKitPopUpMenuButton {
                    coordinator.dashboardMenuBuilder?()
                }
                .frame(width: 24, height: 20)
            }

            QuickCharacterStrip(coordinator: coordinator)
            LiveTelemetryStackCard(coordinator: coordinator)
        }
        .fixedSize()
        .padding(10)
    }
}

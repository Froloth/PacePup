# PacePup Architecture

PacePup is structured as a strict one-way layered Swift 6 package with zero external network package dependencies:

```text
PacePupApp / PacePupCLI
          |
    PacePupMenuBar
      /        \
PacePupDesktop  \
      \          \
    PacePupPackKit
          |
   PacePupTelemetry
```

## Modules

1. **`PacePupTelemetry`** (Darwin / Mach / BSD / IOKit leaf module)
   - Collects CPU (`host_processor_info` delta ticks + `getloadavg`), Memory (`host_statistics64` + `sysctl`), Network throughput (`getifaddrs` `AF_LINK` byte deltas over monotonic uptime), Storage (`statfs`), Battery (`IOPSCopyPowerSourcesInfo`), and Thermal state (`ProcessInfo.thermalState`).
   - Maintains 60-sample `MetricRingBuffer` histories for sparklines.
   - `PupVitalityEvaluator` maps live `SystemSnapshot` values into `PupVitalState` (`mood`, continuous `feverLevel` `0.0...1.0`, `networkPaceLevel`, RunCat-compatible `menuBarRunnerSpeed`, `desktopSpeedPointsPerSec`, and localized status speech lines).

2. **`PacePupPackKit`** (Character pack loader & real-time CoreGraphics vital compositor)
   - Decodes `catalog.json` and `character.json` v1 packs produced by `pacepup-forge` from bundled resources, `Application Support/PacePup/Characters`, `PACEPUP_CHARACTERS_DIR`, or a sibling `pacepup-characters` checkout, with deterministic built-in vector fallback packs for isolated test runs.
   - `VitalSpriteEffects` applies directional horizontal flipping, ground contact shadows, network surge wind streaks, progressive `sourceAtop` fever blush gradients, rising heat puffs, and sweat droplets onto decoded `CGImage` frames.

3. **`PacePupDesktop`** (All-Spaces floating companion engine)
   - `PupCompanionPanel` subclasses `NSPanel` with `[.borderless, .nonactivatingPanel]`, `hidesOnDeactivate = false`, `level = .floating`, and `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]` (matching the multi-workspace behavior verified on ChatGPT's floating Codex mascot).
   - `DesktopStageController` runs a 30 Hz physics and locomotion step respecting `NSScreen.visibleFrame` (Dock, menu bar, notch, multi-display hotplug, and Space switch notifications), supporting multi-pup roaming, mouse drag-and-toss gravity, click-to-pet celebrations, click-through toggling, and contextual speech bubbles.

4. **`PacePupMenuBar`** (Low-CPU menu bar runner, compact metrics strip, and SwiftUI dashboard)
   - `MenuBarRunnerLayer` animates menu bar character frames via `CAKeyframeAnimation(keyPath: "contents")` and adjusts `CALayer.speed` with `convertTime` (adapted from `RunCatNeo`, Apache-2.0) to keep idle/active menu bar overhead near 0.1% CPU while automatically switching to reddish fever frames under high load.
   - `MenuBarStripView` renders optional live CPU %, Memory %, Storage %, Battery %, and stacked two-line Upload/Download speeds directly in the status bar.
   - `PacePupDashboardView` provides sparkline graphs, character roster selection, multi-Space controls, and an interactive Vital Reaction Simulator.

5. **`PacePupApp` & `PacePupCLI`**
   - `PacePupApp` boots in `.accessory` activation policy (`LSUIElement = true`) and exposes deterministic verification flags (`--verify-spaces-json`, `--render-dashboard-snapshot`, `--render-vital-showcase`).
   - `PacePupCLI` (`pacepup`) provides terminal access to live telemetry, pack discovery, and vital-state simulation.

## MacPilot companion v1

PacePup runs independently. The menu bar coordinator starts a read-only Unix socket client for `~/Library/Application Support/mac-cu/companion-v1.sock`. The receiver checks the parent and socket permissions, peer UID and audit-token signing identity before accepting length-prefixed JSON. It sends no handshake or acknowledgements. The sender must refresh active frames before their 3,000 ms deadline using host continuous time. Steady idle uses zero TTL and no geometry.

The desktop stage applies local protection and authenticated safety constraints even when reactions are off. It suspends text reads and file hiding, restores loot and clears masks on entry. Every scan captures a generation, and the stage rejects results from earlier generations. Local checks also run when no sender is available. Text scanning skips all sheets because a sheet can acquire secure descendants after discovery.

The Desktop settings tab offers Off (default), Subtle (Tutor and waiting cues) and Lively (additional operating, caution and return cues). Approval, protected and foreground modes hide the desktop panels immediately in every setting. Companion placement uses logical points within individual displays. When a target moves again during the displacement cooldown, a pup that cannot stay safely in place hides until it can return.

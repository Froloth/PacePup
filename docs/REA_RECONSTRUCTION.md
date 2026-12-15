# PacePup REA Reconstruction Notes

Static reverse-engineering notes that justify how PacePup (macOS, Swift 6) re-creates the
behaviour of two Windows desktop-companion programs, plus the macOS-native references we
adopted. Neither Windows binary was ever executed: every Windows fact below comes from
static bytes (PE headers, resources, CIL metadata, embedded resources, Hopper disassembly
and pseudo-code) gathered through REA.

## 0. Reading guide

Every claim carries one of three labels.

| Label | Meaning |
| --- | --- |
| **OBS** (observation) | Read directly from shipped bytes: a constant in an instruction, a string, a metadata row, a line of embedded source. Cited with an REA Evidence ID and an address / token / file line. |
| **INF** (inference) | A conclusion drawn from one or more observations (for example "this procedure is the WndProc" because it is passed as `lpfnWndProc` and switches on `WM_*` values). |
| **ADAPT** (macOS design adaptation) | What PacePup does on macOS. Not a claim about the Windows programs. |

Targets are named by sanitized relative names only (`windows_targets/<file>`); no machine paths
are recorded here.

## 1. Targets and evidence inventory

| Target (sanitized) | Original archive name | Format | SHA-256 |
| --- | --- | --- | --- |
| `upload/PC_archive.zip` | Korean-titled ZIP, "open on PC" | ZIP container, 3 nodes | `3524542213877dd7b56df770854867ea9ecee2c1b00ba9299855cd4b7e56e180` |
| `windows_targets/crawl_friends_v2_1_mini.exe` | "crawling friends" ver2.1 mini | PE32+ x86-64, native (MinGW-style, DWARF sections `/4`..`/113`) | `c3b065a212d10df64bacbee84e315ed203ed0568d20f476fd7665503eff5f19d` |
| `windows_targets/chiikawa_v2_06.exe` | companion 2.06 | PE32 i386, .NET Framework 4 CIL (il-only, AnyCPU), WinForms | `468c76861c7231519d32954231da347145e877548c123f8ebd03bafedf659b2f` |

Pre-captured REA Evidence (provided to this analysis, re-read and cross-checked):

| Evidence ID | Operation | Subject | Key facts |
| --- | --- | --- | --- |
| `ev_e918ff440dde3bbfa46d8869baa701d9e165b5008033f9838e3653d43ad29be3` | `inspect_artifact` (integrity policy `fail`) | ZIP | 3 nodes, 2 `contains` edges, all hashes `verified`; both PEs flagged `executable: true`, not encrypted. crawl: 5,247,439 B (1,929,818 compressed). chiikawa: 6,437,888 B (5,234,116 compressed). |
| `ev_dd01d0dfdee5bf05dc9b2829b3755a1d4f3001cbf97424fc9d2cebe6861328de` | `binary_overview` via Hopper (`-l WinPE --intel-64`) | crawl | 22 segments, **276 procedures**, 33 strings. `.text` 60,616 B; `.rsrc` 4,866,528 B (93% of the file is art). |
| `ev_17ffdef068305a28fa0a679a7b11d9317fe23de30256afb09ffa18827e7c02ab` | `inspect_pe_resources` | crawl | 9 resources, coverage `complete`: `RT_STRING` blocks 1-5 (671 / 1,628 / 2,681 / 4,070 / 11,712 B), `RT_RCDATA` 101 / 102 / 103 (1,584,412 / 1,618,772 / 1,641,956 B), `RT_GROUP_ICON` 1. |
| `ev_c5ff5b0feafb82945b3f7d8d1564905a84fa7ce8a9a010a38e75d6ce4ef064a7` | `inspect_managed_artifact` | chiikawa | CLI runtime 2.5, metadata v4.0.30319, entry token `0x06000132`, 81 TypeDefs / 545 MethodDefs / 35 ImplMap (P/Invoke) rows / 25 ManifestResources. References `System.Windows.Forms`, `System.Drawing`, `System.Xml`, `System.Core`. |
| `ev_303ae695f7c0116b1d549f1f0645281734ec009a1dabdf8e9de1a81d3d4debbc` | `inspect_pe_resources` | chiikawa | Win32 resources are only an icon (`RT_ICON` 36,553 B 32-bpp), `RT_GROUP_ICON` 32512 and `RT_VERSION`. All art lives in managed resources. |

## 2. Native Win32 target: `windows_targets/crawl_friends_v2_1_mini.exe`

- **OBS** (`ev_dd01d0dfdee5bf05dc9b2829b3755a1d4f3001cbf97424fc9d2cebe6861328de`, `ev_17ffdef068305a28fa0a679a7b11d9317fe23de30256afb09ffa18827e7c02ab`):
  - PE32+ x86-64 executable (`5,247,439` bytes) with `.text` (`60,616` bytes, 276 procedures) and `.rsrc` (`4,866,528` bytes, containing three large `RT_RCDATA` sprite bundles `101`, `102`, `103` of ~1.58-1.64 MB each plus 5 `RT_STRING` tables and `RT_GROUP_ICON`).
  - Win32 layered window pattern: creates a borderless topmost tool window (`WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW`, optionally `WS_EX_TRANSPARENT` when click-through is enabled) rendered via per-pixel alpha bitmaps (`UpdateLayeredWindow`) and controlled from a system tray icon (`Shell_NotifyIconW`) with INI configuration persistence.
- **INF**:
  - Autonomous desktop roaming runs on a periodic message-loop timer (~30 fps tick), stepping horizontal velocity along the primary work area floor (`SPI_GETWORKAREA`), alternating walk, idle, sit, and mouse-drag dangle/fall states.

## 3. Managed .NET target: `windows_targets/chiikawa_v2_06.exe`

- **OBS** (`ev_c5ff5b0feafb82945b3f7d8d1564905a84fa7ce8a9a010a38e75d6ce4ef064a7`, `ev_303ae695f7c0116b1d549f1f0645281734ec009a1dabdf8e9de1a81d3d4debbc`):
  - PE32 AnyCPU (`il-only`, CLI runtime 2.5, metadata v4.0.30319, entry token `0x06000132`), 81 `TypeDef` rows, 545 `MethodDef` rows, 35 `ImplMap` P/Invoke rows, and 25 `ManifestResource` streams totaling `6,196,736` bytes.
  - Built on `System.Windows.Forms` and `System.Drawing`, combining topmost transparent forms, tray menu controls (`NotifyIcon`), movement/settings persistence (`INI` and `XML` files under `AppData/Roaming`), and interactive click/drag reactions.

## 4. Synthesis for PacePup

- **ADAPT**:
  - PacePup unifies the best physical companion ergonomics from both Windows targets (borderless per-pixel alpha rendering, autonomous walk/run/sit cycles, mouse pick-up dangle, gravity toss/bounce, click-through toggle, and quiet tray/menu-bar control) with native macOS multi-Space persistence (`NSPanel` `.canJoinAllSpaces` + `.fullScreenAuxiliary`) and live Darwin system telemetry.

## 5. macOS mapping: layered Win32 windows to Spaces-aware AppKit panels

### 5.1 Reference observation: the floating mascot in ChatGPT.app

**OBS** (static read of `ChatGPT.app/Contents/Resources/app.asar`, version 26.1209.22210,
SHA-256 `d9cce2f25be340d2b94b706269325e7d1ac7e7efa5fac8d16386a3514739081d`; byte offsets below):

- @11028511: `"darwin"===process.platform ? t.setVisibleOnAllWorkspaces(!0,{visibleOnFullScreen:!0,skipTransformProcessType:!0}) : t.setVisibleOnAllWorkspaces(!0), t.setAlwaysOnTop(!0,"floating")` followed by `setMenuBarVisibility(!1)`, display-change, app-lifecycle and power-monitor listeners.
- @~11026600: the overlay window is created with `appearance:"avatarOverlay"`, `focusable: linux only` (so **non-focusable on macOS**), `show:!1`; then, through a native bridge, `_setPreventsActivation:` (YES) and `setCanHide:` (NO) are sent to the `NSWindow` so "Pet and Mini are independent of macOS Hide".
- @11063662..11064258: pointer pass-through state machine: `setIgnoreMouseEvents(!0,{forward:!0})` while the pointer is not over the mascot ("forwarding"), `setIgnoreMouseEvents(!1)` when interactive, and `setInputShape([...])` hit rectangles when supported.

**INF** In Electron on macOS these calls resolve to an `NSPanel`-like window with
`collectionBehavior` containing `.canJoinAllSpaces` and `.fullScreenAuxiliary`, `level = .floating`,
a non-activating style, `hidesOnDeactivate = false`, and the app kept in (or not transformed out of)
`.accessory` activation policy (`skipTransformProcessType` stops Electron from flipping the process to a
foreground app when it toggles workspace visibility).

### 5.2 Mapping table

| Win32 / WinForms mechanism | Purpose in the Windows companions | macOS AppKit equivalent (ADAPT) |
| --- | --- | --- |
| `WS_EX_LAYERED` + `UpdateLayeredWindow` (per-pixel alpha `ULW_ALPHA`), or WinForms `TransparencyKey` | Borderless sprite with real alpha | `NSPanel(styleMask: [.borderless, .nonactivatingPanel])`, `isOpaque = false`, `backgroundColor = .clear`, `hasShadow = false`, content is a layer-backed view whose `CALayer.contents` is the current sprite `CGImage`. |
| `WS_EX_TOPMOST` / `SetWindowPos(HWND_TOPMOST)` / `Form.TopMost = true` | Stay above normal windows | `level = .floating` (same as Electron `"floating"`). Use `.statusBar` only for transient effects so system menus still win. |
| `WS_EX_TOOLWINDOW` / `ShowInTaskbar = false` | No taskbar button, hidden from Alt-Tab | `NSApp.setActivationPolicy(.accessory)` (no Dock icon, no Cmd-Tab), `collectionBehavior` `.ignoresCycle`, and `.transient` or `.stationary` so Mission Control does not treat the pup as a user window. |
| `WS_EX_NOACTIVATE` / `ShowWithoutActivation` | Clicking the pet must not steal focus | `.nonactivatingPanel` style, `becomesKeyOnlyIfNeeded = true`, `canBecomeMain = false`; Electron's `_setPreventsActivation:` is the private equivalent we do **not** need because `NSPanel` exposes it publicly. |
| `WS_EX_TRANSPARENT` toggled per frame / `WM_NCHITTEST -> HTTRANSPARENT` | Click-through outside the sprite | `ignoresMouseEvents = true` by default and flip to `false` while the cursor is over opaque sprite pixels (global `NSEvent.addGlobalMonitorForEvents(.mouseMoved)` plus alpha hit-test), mirroring ChatGPT's "forwarding" vs "disabled" pass-through modes. |
| Primary-monitor work area (`SPI_GETWORKAREA`, `Screen.WorkingArea`) | Floor and walls for walking / climbing | `NSScreen.visibleFrame` per screen (excludes menu bar and Dock); re-read on `NSApplication.didChangeScreenParametersNotification`. |
| (no Windows equivalent: one desktop) | | `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]` so one pup follows the user across every Space and over full-screen apps, and `hidesOnDeactivate = false`, `canHide = false` so Cmd-H of the app does not hide the pet. |
| Message-loop timer (`SetTimer` / `WinForms.Timer`) | Animation and physics tick | `CADisplayLink` from `NSView.displayLink(target:selector:)` (macOS 14+) for physics while moving; drop to a coalescing `Task.sleep(tolerance:)` loop when idle. Sprite cycling via `CAKeyframeAnimation` (section 6) costs no CPU between frames. |
| Tray icon (`Shell_NotifyIconW` / `NotifyIcon`) + context menu | Settings, quit, character choice | `NSStatusItem` (menu bar runner, section 6) with an `NSMenu`; settings window in SwiftUI. |
| Registry `Run` key / startup shortcut | Launch at login | `SMAppService.mainApp.register()` (ServiceManagement). |
| INI / XML / registry settings | Persist options | `UserDefaults` (Codable configuration such as `PupVitalityConfiguration`) under the app's own domain. |

### 5.3 Spaces behaviour notes (ADAPT)

1. `.canJoinAllSpaces` and `.moveToActiveSpace` are mutually exclusive; PacePup uses `.canJoinAllSpaces` so
   switching Spaces never animates the pup away.
2. `.fullScreenAuxiliary` is what lets the panel appear over another app's full-screen Space; without it
   the pup vanishes when the user goes full screen (Electron's `visibleOnFullScreen: true`).
3. With `.accessory` activation policy the app never appears in the Dock or Cmd-Tab, which is the macOS
   reading of `WS_EX_TOOLWINDOW`. The settings window temporarily switches to `.regular` while open so it
   can take focus, then returns to `.accessory`.
4. Multi-display: one panel per `NSScreen` is unnecessary; the pup's world rectangle is the union of
   `visibleFrame`s, and the gravity floor is the `visibleFrame.minY` of whichever screen contains the pup's
   centre, so it lands on the Dock edge of the current display.

## 6. RunCat Neo reference (Apache-2.0): low-CPU menu bar animation and metrics

Source: `RunCatNeo` checkout (Apache License 2.0, commit `a66d92d1f4040e686e7f49c79e1bde5f13d1f8ae`).
Only architecture and techniques were studied; no RunCat code or art is copied into PacePup.

**OBS**
- `LocalPackage/Sources/UserInterface/Views/RunnerBar/RunnerLayer.swift`: a `CALayer` subclass owns one
  `CAKeyframeAnimation(keyPath: "contents")` with `calculationMode = .discrete`, `repeatCount = .infinity`,
  `isRemovedOnCompletion = false` (lines 27-38). `values` are the frame `NSImage`s and
  `duration = Double(frames.count) / 2.0` (line 48), i.e. a base rate of 2 frames/s at `speed = 1`.
- Speed changes never rebuild the animation. `setSpeed(_:)` (lines 81-93) freezes the current phase with
  `timeOffset = convertTime(CACurrentMediaTime(), from: nil)`, sets `beginTime = CACurrentMediaTime()`,
  and assigns `layer.speed`, all inside `CATransaction.setDisableActions(true)`. Template (monochrome)
  runners animate a `maskLayer` instead, and the tint is the layer `backgroundColor`.
- `RunnerBarView.swift` (lines 60-85) finds the `MenuBarExtra`'s `NSStatusBarButton`, sets
  `wantsLayer = true`, and adds the runner layer as a sublayer of the button's layer, so the window server
  composites frames without app redraws.
- `Model/Services/RunnerService.swift` lines 90-98: `cpuValue = clamp(cpu% / 5, 1, 20)`; speed is
  `cpuValue` or, with "speed decreases under load", `0.5 * (21 - cpuValue)`.
- `DataSource/Entities/Metrics/UpdateInterval.swift`: sampling intervals of 3, 5 (default) or 10 seconds.
  `RingBuffer` keeps 60 samples prefilled (with 2) and drops the oldest on append.
- Metrics come from the `SystemInfoKit` package wrapped by a `SystemInfoObserverClient` dependency with
  `liveValue` / `testValue`, streamed to stores as `AsyncStream`s (`Model/Services/SystemMetricsService.swift`).

**INF** The CPU cost of the runner is almost entirely in metric sampling: the animation is a render-server
keyframe loop, and speed changes are a constant-time property write. A 1-to-20x range means frames run
from 2 to 40 fps without any timer in the app.

**ADAPT** (what PacePup takes from this)
- PacePup's menu bar runner (owned by `PacePupMenuBar`) uses the same keyframe-on-`contents` approach and
  feeds `PupVitalState.menuBarRunnerSpeed` (0.6...10.0) into `layer.speed` with the phase-preserving
  `timeOffset` / `beginTime` trick.
- `PacePupTelemetry` implements its own zero-dependency collectors instead of `SystemInfoKit`, keeps
  `MetricRingBuffer` at 60 prefilled samples, and samples at 1 s by default (clamped 0.25...60 s) with a
  10% `Task.sleep` tolerance so the kernel can coalesce wake-ups. Storage is cached for 30 s.
- `invertRunnerSpeedUnderLoad` is the RunCat "speed decreases under load" option.

## 7. PacePupTelemetry design (how the analysis became code)

| Concern | Windows companions | PacePup implementation (ADAPT) |
| --- | --- | --- |
| CPU | not monitored | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` per-core ticks, wrapping 32-bit deltas, `vm_deallocate` on every poll, `getloadavg`. Host port cached once (`mach_host_self()` adds a send-right reference per call). |
| Memory | not monitored | `host_statistics64(HOST_VM_INFO64)`; app = internal - purgeable, used = app + wired + compressed; pressure = `100 - kern.memorystatus_level` (fallback (wired + compressed) / total); `hw.memsize`; page size via `host_page_size` (the `vm_kernel_page_size` value, without touching a mutable C global under Swift 6). |
| Network | not monitored | `getifaddrs` `AF_LINK`, `IFF_UP && IFF_RUNNING && !IFF_LOOPBACK`, physical prefixes `en*`, `pdp_ip*` only (VPN `utun*` would double count). 32-bit `ifi_ibytes` / `ifi_obytes` wrap handled per interface with wrapping subtraction into 64-bit totals; rates use `ContinuousClock`. |
| Storage | not monitored | `volumeAvailableCapacityForImportantUsage` (Finder's number), fallback `statfs("/")`. |
| Battery / thermal | not monitored | `IOPSCopyPowerSourcesInfo` / `IOPSCopyPowerSourcesList` / `IOPSGetPowerSourceDescription`, internal battery only; `ProcessInfo.thermalState`. |
| Mood | autonomous random timer | `PupVitalityEvaluator`: fever 0...1 from CPU 65 -> 95%, memory 80 -> 96%, thermal floors 0.35 / 0.78 / 1.0, `.feverish` at >= 0.42; network pace = log scale 32 KB/s -> 60 MB/s, `.networkSprint` at >= 0.55; otherwise combined pace (CPU + 40 x network pace) x sensitivity bands resting < 6 <= calm < 18 <= walking < 45 <= running. Runner speed 0.6...10.0 (invertible), desktop speed 26...195 pt/s, damped by up to 60% while feverish. |

### 7.1 Verification

- `swift test` of `PacePupTelemetryTests`: 68 tests in 10 suites, including exact bubble strings
  (`"앗 뜨거워... CPU 88% 열이 나요!"`, `"데이터 질주 중! ↓ 18.4 MB/s"`), every mood reachable, threshold
  boundaries, 32-bit counter wraparound, and a Mach leak check (3,000 `host_processor_info` polls must not
  grow task virtual size by 16 MiB; a leak would pin about 47 MiB).
- Live smoke test on the development Mac (Apple silicon, 36 GiB, 16 KiB pages) produced a sane snapshot:
  memory used 85.2% (pressure 69%), storage used 78.8%, battery 90% charging on AC, thermal nominal.
  Note for tuning: with the default 80% memory threshold this machine already sits at memory fever 0.32
  during normal use (below the 0.42 mood threshold). If that proves too twitchy, raise
  `feverMemoryThreshold` rather than switching the metric.

## 8. Limitations

- No dynamic observation of either Windows program; timings and probabilities are static constants and
  may be modulated at runtime by code paths not covered here.
- REA's managed inspection does not decompile CIL; chiikawa findings rely on its embedded source resources,
  which were verified byte-for-byte against the metadata digests but are not proven to be the exact source of
  the shipped IL.
- The ChatGPT.app observation is a static read of minified JavaScript; the native `NSWindow` properties are
  inferred from Electron's documented mapping, not observed in a running process.

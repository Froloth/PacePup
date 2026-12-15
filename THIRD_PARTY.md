# Third-Party Notices

PacePup incorporates architectural concepts and an adapted low-CPU Core Animation menu bar keyframe runner layer inspired by **RunCatNeo** (`https://github.com/runcat-dev/RunCatNeo`).

## RunCatNeo

- Author: Copyright 2026 Kyome22 (Takuto Nakamura)
- License: Apache License, Version 2.0 (`http://www.apache.org/licenses/LICENSE-2.0`)
- Adapted concepts in PacePup:
  - `CAKeyframeAnimation` on a `CALayer` sublayer (`MenuBarRunnerLayer`) with `convertTime` speed adjustment to avoid constant `NSStatusItem` icon re-snapshotting CPU overhead, extended in PacePup to switch dynamically between full-color, fever-blush, and template character sprite packs.
  - Compact two-line menu bar metrics layout and popover telemetry sparkline/bar dashboard ergonomics.

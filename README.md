# PacePup

**System-reactive macOS menu bar runner and all-Spaces desktop companions.**

**English** | [한국어](README.ko.md) | [Architecture](ARCHITECTURE.md) | [REA Reconstruction](docs/REA_RECONSTRUCTION.md) | [Third-Party Notices](THIRD_PARTY.md)

PacePup brings animated original mascot companions (**Boksili**, **Leo**, **Pipo**, and **Momo**) to both your **macOS menu bar** (RunCat-style low-CPU `CAKeyframeAnimation` runner + live two-line system telemetry) and **every Mission Control Desktop Space** (Codex-bot style non-activating floating `NSPanel`).

Each pup's gait, speed, facial expression, and body tint react organically to real-time Darwin/Mach/BSD system vitals without distracting edge-to-edge pacing:
- **Cozy Sit, Look-Around & Short Strolls**: Spends most of its time resting peacefully, glancing left/right, watching nearby cursor movements, or strolling short distances before settling down.
- **Playful Surprises**: Climbs screen walls to peek inward and slide back down, hops onto open app window title bars (`CGWindowListCopyWindowInfo`), scoots shyly from hovering cursors, gets dizzy when you swirl the cursor around it, naps during AFK idle periods, and boops noses with fellow pups.
- **Brisk / Network Sprint Bursts**: Triggers short, energetic sprint dashes proportional to live network upload/download Mbps and CPU spikes, followed by a calm breather rest.
- **Overloaded / Feverish**: Switches to exhausted/dizzy fever sprites with smooth alpha-masked rosy blush when CPU, memory pressure, or thermal state spikes.

## Froloth Ecosystem Repositories

PacePup is organized as a modular 3-repository ecosystem under **Froloth** (inspired by `runcat-dev` and `GestureHub`):

| Repository | Role |
| --- | --- |
| `PacePup` | Native Swift 6 macOS menu bar + all-Spaces desktop companion app (`PacePup.app`) and `pacepup` CLI |
| `pacepup-characters` | Open, IP-safe original character pack gallery, JSON Schema v1, and catalog (`boksili`, `leo`, `pipo`, `momo`) |
| `pacepup-forge` | Pure Swift 6 CoreGraphics/ImageIO sprite-processing CLI and library (exterior flood-fill matting, alpha defringing, foot-baseline locking, fever-tint baking, and RunCat-style menu bar frame generation) |

## Quick Start

```bash
# Run unit and integration tests
swift test

# Inspect live system telemetry and evaluated pup vital state from the CLI
swift run pacepup status

# List discovered character packs
swift run pacepup characters

# Build standalone ad-hoc signed dist/PacePup.app (bundles ../pacepup-characters automatically)
./Scripts/build_app.sh
open dist/PacePup.app
```

## Multi-Desktop (Spaces) Verification

PacePup includes a built-in diagnostic mode that verifies both AppKit `NSWindow.CollectionBehavior` (`.canJoinAllSpaces`, `.fullScreenAuxiliary`) and live WindowServer `CGWindowListCopyWindowInfo` floating window layers:

```bash
./dist/PacePup.app/Contents/MacOS/PacePup --verify-spaces-json
```

## License

- Code: [MIT License](LICENSE)
- Adapted Core Animation menu bar runner concept and telemetry bar ergonomics: see [THIRD_PARTY.md](THIRD_PARTY.md) (`RunCatNeo`, Apache-2.0).

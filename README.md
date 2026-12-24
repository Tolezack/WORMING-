# WORMING TAS

WORMING TAS is a native Rust desktop application for Linux focused on tool-assisted speedruns (TAS), deterministic input playback, visual inspection and experimental game-state search.

The old Godot worm-shooter prototype has been replaced by this application.

## Current features

- RetroArch Network Control Interface (UDP) connection.
- Remote pause/resume, reset, frame advance, fast-forward and save-state commands.
- Frame-based TAS editor with JSON import/export.
- Global keyboard recording and key-state playback.
- Frame-step playback for deterministic testing and turbo playback for quick runs.
- Screen capture with perceptual difference hash, average luminance, edge strength and color entropy.
- Optional OCR via Tesseract for common victory messages.
- Read-only RetroArch core memory inspection when the selected core exposes a memory map.
- Experimental genetic search: restores a save state, tests candidate button sequences and ranks screenshots.

## Linux / CachyOS

Install system libraries and Rust:

~~~bash
sudo pacman -S --needed base-devel rust pkgconf \
  libx11 libxtst libxdo libxcb libxcb-randr libxcb-shape libxcb-xfixes \
  libxkbcommon libwayland tesseract
~~~

Build and run:

~~~bash
cargo build --release
cargo run --release
~~~

The binary is created at target/release/worming-tas.

## RetroArch setup

Enable Settings → Network → Network Commands.

Or add the following to retroarch.cfg:

~~~ini
network_cmd_enable = "true"
network_cmd_port = "55355"
~~~

Keep RetroArch running with a game loaded, then connect to 127.0.0.1:55355 in WORMING TAS.

The app uses RetroArch's UDP control interface for emulator operations. Keyboard playback is sent to the focused desktop application. The game window must have focus, and its RetroArch keyboard bindings must match the profile shown in the editor.

### Default keyboard profile

| TAS input | Keyboard |
|---|---|
| Up / Down / Left / Right | Arrow keys |
| A / B / X / Y | X / Z / S / A |
| L / R | Q / W |
| Start / Select | Enter / Right Shift |

Change the RetroArch input bindings to match this profile, or adapt the mappings in src/input.rs.

## Recording notes

Global key recording currently depends on the desktop input backend. X11 is the most compatible path for global keyboard hooks. On Wayland, the desktop compositor may restrict global event capture or synthetic input; use a supported XWayland session or a future native portal/libei adapter.

## Experimental agent

The agent creates short button sequences, saves the current RetroArch state, reloads that state for each candidate, steps through the candidate and scores the resulting screenshot.

When Tesseract is installed, common strings such as YOU WIN, VICTORY, GAME CLEAR and LEVEL COMPLETE are treated as victory signals. Otherwise, only visual heuristics are available.

This is not a universal game-solving AI. Arbitrary games have different rules, controls, hidden state and win conditions. Strong solving requires a game-specific adapter, known memory addresses, an emulator core that exposes state, or a reliable objective detector. The visual score can prefer a visually complex screen without that screen being a win.

The agent needs a loaded game and a valid save-state slot. It saves the current state before searching, then repeatedly loads that slot. Use a disposable save slot if you want to preserve another checkpoint.

## TAS file format

A .tas.json file contains a versioned macro. Every frame stores the set of buttons held during that frame. This keeps playback explicit and makes files easy to inspect, diff and version.

## Roadmap

- Native Wayland input capture/injection through portals/libei.
- Per-game adapters for memory maps, objective functions and checkpoint control.
- OCR templates and user-defined target regions.
- More efficient batched frame stepping and emulator-native input injection.
- Search strategies that combine memory state, visual observations and replay checkpoints.
- TAS comparison, branching timelines and input-diff visualization.

## Build checks

GitHub Actions runs formatting checks, unit tests and a release build on every push to main.

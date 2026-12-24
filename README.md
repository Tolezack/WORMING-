# WORMING!

WORMING! is a Godot 4.6 first-person shooter where **you play as the worm**.

## Current prototype

- One continuous, tapered worm body with an eight-bone articulated spine.
- First-person movement, jumping, health, ammunition and reloads.
- Three original weapons built from meshes: scattergun, launcher and minigun.
- A large 160 × 160 unit terrain made from chunked 3D noise.
- Underground tunnel networks, noise-shaped caverns and noise-generated entrances.
- Digging: hold the right mouse button to excavate the terrain in front of you.
- Chunk regeneration keeps digging local instead of rebuilding the entire map.

There are no bot enemies or arena platforms in this prototype.

## Controls

| Control | Action |
|---|---|
| WASD | Move |
| Mouse | Look |
| Space | Jump |
| Left mouse | Fire |
| Right mouse | Dig |
| R | Reload |
| 1 / 2 / 3 | Select weapon |
| V | Toggle FPS / third-person worm view |
| Esc | Release / recapture mouse |

## Run on Linux

Open the project with Godot 4.6, or download the Linux x86_64 build from the
GitHub Actions artifact named `WORMING-Linux-x86_64`.

The repository includes a GitHub Actions workflow that imports, validates and
exports the Linux build on every push to `main`.

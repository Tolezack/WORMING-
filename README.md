# WORMING!

A stylized first-person arena shooter starring a single playable worm.

## Current prototype

- You control the worm. No enemy bots are spawned.
- One continuous, smoothly deforming worm body driven by a Verlet-style spine.
- First-person camera by default; press **V** to switch to a third-person chase camera and see the whole worm.
- Large 128 × 128 meter noise-built landscape with a central cavern, side chambers, winding 3D tunnels and two surface entrances.
- Right mouse digs into the rock and rebuilds the local cave volume.
- Three original, chunky TF2-inspired weapons made from low-poly meshes: Cave Carver, Burrow Buster and Mud Mortar.
- Linux x86_64 export via GitHub Actions.

## Controls

- **WASD** move
- **Space** jump
- **Mouse left** fire
- **Mouse right** dig rock
- **R** reload
- **1 / 2 / 3** change weapon
- **V** toggle FPS / chase camera
- **Esc** release/capture mouse

## Build

Open with Godot 4.6 or run:

```sh
godot --headless --editor --path .
godot --path .
```

The GitHub Actions workflow exports `build/WORMING.x86_64`.

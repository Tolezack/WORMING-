# WORMING TAS roadmap

## Foundation (current)

- Native Rust/egui desktop shell.
- RetroArch UDP transport.
- TAS frame model and JSON format.
- Keyboard event recording and synthetic keyboard playback.
- Screen analysis and optional Tesseract recognition.
- Read-only core memory access.
- Genetic candidate search from a save-state checkpoint.

## Next engineering targets

1. Add per-game adapters with explicit input maps, memory addresses and victory predicates.
2. Replace OS-level key synthesis with emulator-native input injection where available.
3. Add checkpoint branching and replay segment caching.
4. Add target-region selection and image/template matching.
5. Add a memory scanner with unknown-initial-value, increased/decreased and exact-value filters.
6. Add deterministic regression tests against small open-source games and homebrew ROMs.
7. Add a Wayland-native input backend and a window selector.

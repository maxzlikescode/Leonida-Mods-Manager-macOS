# Leonida Mod Loader v2.3

A major release introducing the **Performance** tab, an automatic self-contained **WinMac Patcher**, **Online Server Rules & Mod Isolation**, a fix for the Setup NUI/Python patcher, and a full **application-wide UI redesign**.

## Highlights

### Performance Tab & Automatic WinMac Patcher
- **Two-tab Performance section**: **Patches** (default, gated behind a one-time `"Apply Patches?"` consent screen) and **Graphics & Performance Settings** (resolution, upscaling, memory preset, disk shader spill, crowd/traffic/draw-distance sliders, post-processing, audio cushion, and stability options).
- **11 audited experimental performance patches** — **all disabled by default** until you explicitly enable each toggle and click the persistent **Apply Patches** button.
- **Self-contained WinMac patcher** (`Resources/winmac-perf-patch/apply-perf-patches.py`): checks anchors before writing, writes atomically with rollback on failure, skips already-installed patches, and tracks state in `.leonida-perf-patches.json` so WinMac updates are detected cleanly.
- Distinct **Measured** vs **Expected** impact labels on every patch.

### Setup Patcher Fix
- Fixed `apply-nui-patch.py` anchor compatibility for **WinMac v0.1.18+** (supporting both slot 31 `memory_writable` checkouts and older checkouts), added explicit `mod_filter` and `no_f7_fp` handling, dynamic Homebrew/rustup toolchain discovery, and clearer error reporting.

### Online Mode & Safety
- **Online Server Rules** now appear only on your **first open of the Online tab** (never on Join/Select/Direct Connect), with clear, mandatory rules and a Settings option to revisit.
- **Manifest-tracked Online Mod Isolation**: incompatible `.dll`/`.asi` plugins, `mods/plugins/`, active scripts, and `mods/override/` entries are isolated into `mods/.parked-for-online/` with a JSON manifest before joining Online Mode, verified before launch, and restored safely only after the game process has exited.

### Application-Wide UI Redesign
- Structurally redesigned all 10 active tabs with clean, native macOS layouts:
  - **Installed Mods**: clickable summary strip, plugin table, persistent right-hand Inspector panel, and compact dropzone.
  - **Online**: structured server table with latency dots and player fill bars, plus a dedicated right-hand Filter Rail.
  - **Supported Mods**: master–detail catalog with structured metadata boxes.
  - **Jason & Lucia**: duo lockup with segmented 4-tier relationship track and single-line 5-tier morality selectors.
  - **Keybinds**: scoped tabs (`All / Loader & Online / Mod Configs / Binary Hints`) and dense binding tables.
  - **Live Logs**: console viewport with line numbers, severity gutters, clickable error/warning filter pill, and footer bar.
  - **Scripts**: separated active/disabled sections with extension badges and Runtime Status panel.
  - **Discord RPC**: pinned live preview + quick presets beside tabbed toggle grids.
  - **Save Files**: side-by-side Save Editor workspace, adaptive Save Presets grid, and structured Backups archive table.
  - **Settings**: tabbed preferences (`Appearance / Behavior / Tools & Logs / About`) with visual Theme Gallery, sidebar side wireframes, and 2×2 Diagnostics grid.
- Fixed opaque `Form`/`List` backgrounds under Liquid Glass in `RPC` and `Scripts`.

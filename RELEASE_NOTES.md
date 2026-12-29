# Leonida Mod Loader v2.7.1 (Emergency Hotfix)

Emergency hotfix bundling the missing **3× / 4× Frame Generation** WinMac bridge auto-patch (so `WINMAC_METALFX_FG_FACTOR=3` / `4` works out of the box for everyone, not just locally).

## Fixes

- **Bundled & Auto-Patched 3× / 4× Frame Generation (`Resources/winmac-fg-patch/`)**:
  - Added the complete FG3/FG4 bridge headers (`fg-triple-clock.h`, `fg-triple.h`, `fg-settle-source.h`, `fg-settle.h`, `fg-overlay.h`, `mtl4-fx.h`, `command-errors.h`, `projected.h`) into the app bundle and `Build Mod Loader.command`.
  - Wired `fg_factor` into `apply-nui-patch.py`, `ModStore.swift`, and `SetupWizardView.swift` so Leonida automatically detects and patches any WinMac folder missing `fg-triple.h` / `FG_FACTOR`.
  - *Note:* After auto-patching, rebuild the Metal bridge (`metal-bridge.sh`) once so the new `winmac_metal.so` picks up `3×` / `4×` FG.
- **Included Latest 4× FG Sharpness, Anti-Smear & Pacing Upgrades**:
  - Full 3×3 weighted **luma-only sharpening** on generated frames only (`0.28` at midpoint `½`, `0.18` at `¼`/`¾`, exact integer copy on real frames) with HDR10 highlight roll-off.
  - Tighter **hard disocclusion snap** (`0.16`) + conservative speed-scaled motion rejection to reduce highway smear trails.
  - **5-sample rolling median `dt` smoother** + `±25%` jump clamp, `FG3_LEAD = 4 ms`, tighter `fg3_stale` (`0.75` step), gentle **`1× → 2× → 4×` hitch recovery ramp**, 1:1 present-scale skip, and safe HUD overlay fallback.
- **CrossArch `0xc000001d` Note**:
  - If you see `STATUS_ILLEGAL_INSTRUCTION` (`e9 ...` written over ARM64 `stp` instructions) with `ViceHook.dll` / `Kerosene.asi`, make sure you're running the standard **x86-64 `winmac.exe`** under CrossArch Wine (or use **Rosetta 2**), not an ARM64EC-compiled `winmac.exe`.

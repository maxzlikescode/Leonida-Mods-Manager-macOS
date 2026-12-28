# Leonida Mod Loader v2.7

## 🚀 Headline Feature: 3× & 4× Frame Generation (Stable)

**Leonida Mod Loader now supports full 3× and 4× Frame Generation** on Apple Silicon Macs (Apple M5 · macOS 27 · Metal 4), letting you pick **`2×`**, **`3×`**, or **`4×`** directly inside **Performance → Frame Generation Factor**.

- **4× Frame Generation (Stable)**: generates **3 interpolated frames between every 2 rendered frames** (at ¼, ½, and ¾ time), hitting an even **120 Hz cadence at 30 base FPS** with **zero GPU errors** and proper overlay/HUD bounds (`made_overlay[3]`, `fg_overlay_mid[3]`).
- **3× Frame Generation**: generates **2 interpolated frames between every 2 rendered frames** (at ⅓ and ⅔ time).
- **Automatic Stability & Smoothness Tuning**: selecting `3×` or `4×` automatically enables:
  - `WINMAC_METALFX_FG_PROJECT=1` & `WINMAC_METALFX_FG_SETTLE=1`
  - `WINMAC_METALFX_FG_FLOW_DIV=4` (lighter quarter-res optical flow)
  - `WINMAC_METALFX_FG_HITCH_SKIP=1` (prevents slow frames from cascading into long stalls)

---

## Core Features & Fixes

- **Broad CrossArch / ARM64EC `secur32.dll` Auto-Patch**: added `wine-secur32-arm64ec-skip-start-samss.patch` to `Resources/winmac-nui-patch/` and wired it into `apply-nui-patch.py`. Fixes the `rpcrt4.dll+0x639ec` / `secur32.dll.AcquireCredentialsHandleW` crash for **any** mod making HTTPS or update-check calls via `winhttp.dll` under CrossArch.
- **Lighter Visual Compatibility Fixes**:
  - `perfFixBlackFlicker` keeps `WINMAC_METAL_TARGET_EVICT_ANY=0` and drops `WINMAC_WAIT_FOR_CULL=1` (saving up to ~9 FPS in heavy scenes).
  - `perfFixSkinRgb` keeps bit-for-bit exact fast paths (`WINMAC_FAST_MATH=1`, `WINMAC_FAST_FLUSH=1`, `WINMAC_F16_LEAN=1`) enabled and leaves `WINMAC_METAL_TEX_MIP_DROP` free to save RAM.
- **16 GB Memory Headroom**: lowers `WINMAC_KEPT_MIPS_MB` to `192` when the 16 GB preset is active to avoid hitting the Metal working-set ceiling.
- **Optional GitHub Repo Field for Mods**: drag-and-drop mod analysis now includes an optional GitHub repository link field to track auto-updates.
- **Wine-Safe Wavestar Radio Config**: auto-writes `vi_radio.toml` with `auto_update = false` and `auto_update_rc = false` when `vi_radio.asi` is installed to prevent `winhttp.dll` startup crashes.

## UI & Cleanup

- **Discord RPC Overhaul**: added live animated UI elements and optional Mac + Apple Silicon chip display (`showMacFlex`).
- **Supported Mods Cleanup**: streamlined the Supported Mods tab to highlight featured integrations clearly.
- **Cleaner Sidebar**: removed the Radio tab for now to reduce clutter.

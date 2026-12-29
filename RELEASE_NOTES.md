# Leonida Mod Loader v2.7.2

Polish update focused on **3× / 4× Frame Generation**, automatic Metal bridge rebuilding, launch safety, and a cleaner Performance tab.

## What's New

- **Automatic Metal Bridge Rebuild (`ModStore.swift`)**:
  - Detects missing or outdated `fg-triple.h`, `layer-hud.h`, `fg-settle-source.h`, and `fg-triple-clock.h` builds and automatically rebuilds **both** `target/metal` (x86-64) and `target/metal-arm64` (`x86_64-unix` + `aarch64-unix` for CrossArch) — no manual `metal-bridge.sh` step required.
  - Skips `cargo build` gracefully when Rust isn't installed so bridge-only updates still complete cleanly.
- **Pre-Launch `winmac.exe` Architecture Check**:
  - Inspects `winmac.exe`'s PE32+ header before launch and warns if an `ARM64` / `ARM64EC` binary is installed (avoiding the ~9s `0xc000001d` crash with `ViceHook.dll` / `Kerosene.asi`), with options to cancel or launch anyway.
- **3× / 4× FG HUD Badge, Telemetry & Image Quality**:
  - Active **`FG 4x` / `FG 3x` / `FG 2x`** (or `idle`) badge directly in WinMac's top-left HUD (`layer-hud.h`).
  - 5-second `fg4 telemetry:` logging (`frames`, `avg_made`, `stale`, `lead_ms`).
  - HDR10/SDR adaptive 3×3 weighted luma sharpening (`0.20` at midpoint `½`, `0.12` at `¼`/`¾`, `0.15` on `3×`, ×`0.85` on HDR10) with local-contrast gating, dark-halo protection, and saturation guard.
  - Relaxed `resting()` snap (less pixelation on poles/cars), error-gated `speedPenalty`, static-pixel early-out, direction-agreement `flowRefine()`, and chroma-aware luma.
  - Smooth **5-sample rolling median `dt`** pacing with `±25%` jump clamp and `FG3_SLACK = 0.003`.
- **Opt-In 3× / 4× FG Profiles & Decluttered Performance Tab**:
  - Selecting `3×` or `4×` offers an optional recommended profile prompt; switching back to `2×` clears it cleanly.
  - Added **FG Flow Quality** picker (`Fast (4)` / `Crisp (2)`).
  - Reorganized **Performance → Graphics & Performance Settings** with **Essentials** always visible and **Image & Feel**, **Memory & World**, and **Runtime & Advanced** neatly collapsed.

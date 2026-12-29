# Leonida Mod Loader v2.8

Major release combining **3× / 4× Frame Generation**, automatic Metal bridge rebuilding, the **Hardware Auto-Tuner**, live **Achievements tracking**, and a full **UI polish**.

## Core Features

- **3× / 4× Frame Generation — Bundled, Auto-Patched & Polished**:
  - Bundles the complete FG3/FG4 WinMac bridge (`Resources/winmac-fg-patch/` incl. `layer-hud.h`) and auto-patches any WinMac checkout missing `fg-triple.h` / `FG_FACTOR`.
  - **Automatic Metal Bridge Rebuild (`ModStore.swift`):** detects missing or outdated FG headers and automatically rebuilds **both** `target/metal` (x86-64) and `target/metal-arm64` (`x86_64-unix` + `aarch64-unix` for CrossArch) — no manual `metal-bridge.sh` step required.
  - **Active HUD Badge & Telemetry:** live **`FG 4x` / `FG 3x` / `FG 2x`** (or `idle`) badge directly in WinMac's top-left HUD (`layer-hud.h`) plus 5-second `fg4 telemetry:` logging (`frames`, `avg_made`, `stale`, `lead_ms`).
  - **Sharper, Smoother 4× FG:** HDR10/SDR adaptive 3×3 luma sharpening with local-contrast gating, dark-halo protection, and saturation guard; **`62 / 95 / 120 ms`** `HITCH_SKIP` sweet spot (absorbs daytime driving micro-spikes without stuttering); **`0.28 / 0.18`** `resting()` snap + firmer error-gated `speedPenalty` (`0.045–0.12`, `28 px+`, cap `0.30`); `flowRefine()`; chroma-aware luma; and 5-sample median `dt` pacing (`±25%` clamp).
  - **Opt-In 3× / 4× FG Profiles & Flow Quality Picker:** selecting `3×` or `4×` offers an optional recommended profile (defaulting to **Flow Quality: Fast (4)** for GPU headroom while keeping full output resolution & sharpening). Switching back to `2×` clears it cleanly.
- **Hardware Auto-Tuner (`PerformanceView.swift`)**:
  - Detects Apple Silicon chip generation (`M1`–`M5`, `Base` / `Pro` / `Max` / `Ultra`), GPU family (`7`–`10`), and unified RAM (`≤18 GB`, `19–28 GB`, `32+ GB`).
  - Applies a tuned profile in one click via **`Auto-Tune for This Mac`** right at the top of **Performance → Settings**.
- **Pre-Launch `winmac.exe` Architecture Check**:
  - Checks `winmac.exe`'s PE32+ header before launch and warns if an `ARM64` / `ARM64EC` binary is installed (preventing the ~9s `0xc000001d` crash with `ViceHook.dll` / `Kerosene.asi`).
- **Achievements Tab & Xbox-Style Popup (`AchievementsView.swift`, `AchievementToast.swift`)**:
  - 42 GTA VI Xbox achievements with Gamerscore (`G`) tracking, category/status filters, search, spoiler toggle, and reset confirmation.
  - **Live ViceLua Hook:** auto-tracks unique vehicles driven, regions visited, top speed, and max wanted level via `lml_rpc/telemetry.json` (zero FPS cost).
  - **`Get achievements from save` + Auto Story Detection:** scans read-only `ASAV` save headers (every `12s` in background) to backfill completed story milestones and chapters (incl. *Breakfast Run / Trust* and Chapter 2/3 detection).
  - **Xbox Series X|S Floating Toast:** clean click-through bottom-center capsule popup that animates circle → pill → circle over the game window and scales across all display resolutions.
  - Dismissible in-page first-open notice banner explaining that old side stats cannot be tracked retroactively.

## UI Polish

- **Grouped Sidebar (`App.swift`):** organized tabs into **Play**, **Tune**, and **System** with live `Mods`, `Achievements`, and `3×/4×` badges, plus a **Game Live** button state.
- **Refined Design Tokens (`Theme.swift`):** crisp hairline borders, subtle top-edge gradient highlights, rounded headers, and responsive grid layouts.
- **Decluttered Performance Tab:** active setup summary strip, **Essentials** always visible, and **Image & Feel**, **Memory & World**, and **Runtime & Advanced** neatly collapsed.

# Leonida Mod Loader v2.1

A focused feature and quality-of-life release following **v2.0**, adding a built-in **Save Editor**, separated **Save Presets**, in-game **Homestead** support, and a new **Disable F7 first-person keybind** WinMac patch.

> **Source-only release zip:** Download the attached `.zip`, extract it into your WinMac folder, and run `Build Mod Loader.command` to build `Leonida Mod Loader.app` natively on your Mac. The prebuilt `.app` bundle is intentionally not included.

---

## Changes since v2.0

### Major
- **Built-in Save Editor & separated Save Presets (`Save Files` tab)** — Split **Save Files** into three clean segmented tabs:
  - **Save Editor:** Auto-loads your newest `SARC*` save slot (or any file you choose), edits **Mission / Slot Title** (UTF-16LE @ `0x28`), **Completion Percentage** (`0–100%` slider + quick presets, float32 @ `0x158`), and includes an **Integer / Cash Value Scanner** for finding and replacing exact 32-bit values. Always creates an automatic backup before writing.
  - **Save Presets:** Shared save files library with completion-range filter, Install (with 5-second safety confirmation), and Download.
  - **Backups:** Dedicated backup manager with one-click backup and Finder access.
- **Online server filtering & live ping (`Online` tab)** — Added **Region**, **Language**, **Location**, and **Max Ping** filters (`< 80 ms`, `< 150 ms`, `< 250 ms`), **Sort** (`Players`, `Ping`, `Name`), a **Clear** button, live async TCP ping measurement with color-coded `ms` badges, and **Region / Language** badges on every server row. Search now matches tags, location, and language too.
- **WinMac Patch: Disable F7 first-person keybind** — Added a selectable **`Disable WinMac F7 first-person keybind`** toggle in **Setup Wizard → Patches** (`no_f7_fp` in `apply-nui-patch.py`). Guards WinMac's `F7` hotkey with `WINMAC_NO_F7_FP=1` so Kerosene and in-game scripts receive `F7` without conflict. Enabled on launch by default and included in automatic WinMac update re-patching.
- **In-game Homestead (`Resources/homestead/Homestead.luau`)** — Replaced the old mod-loader tab with a native in-game VISE `ui_kit` script (all 13 properties, Buy/Sell with persistent `vise.storage`, Teleport, GPS Waypoint, green/white map blips, and a native Pause Menu row via `GameUI.pause.row`).

### Small & QoL
- **Native Liquid Retina XDR HDR10 tuning** — Documented and wired for WinMac's built-in `WINMAC_HDR=1` (`WINMAC_HDR_MAX_NITS=1600`, `WINMAC_HDR_PAPER_WHITE=203` on Apple XDR displays) instead of incompatible D3D12 ReShade add-ons.
- **Updated `Info.plist` to `2.1.0` (build `11`).**
- **Removed** the standalone **Homestead** tab from the mod loader UI so Homestead stays purely in-game.

### Bug Fixes
- Fixed `F7` being swallowed by WinMac's first-person toggle when running Kerosene or custom in-game scripts.
- Fixed auto-repatch sentinel check to also verify `WINMAC_NO_F7_FP` in `crates/winmac-hle/src/modules/gameinput.rs`.
- Verified `apply-nui-patch.py` syntax cleanly after adding `no_f7_fp`.

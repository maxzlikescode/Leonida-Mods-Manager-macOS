<p align="center">
  <img src="docs/banner-v2.jpg" alt="Leonida Mod Loader" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-v2.8-ff5c8a?style=flat-square" alt="Version v2.8">
  <img src="https://img.shields.io/badge/macOS-15%2B-111827?style=flat-square&logo=apple&logoColor=white" alt="macOS 15+">
  <img src="https://img.shields.io/badge/Apple_Silicon-M1_–_M5-1f2937?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/license-GPL--3.0--or--later-22c55e?style=flat-square" alt="License GPL-3.0-or-later">
</p>

<p align="center">
  <strong>Check, install, patch, tune, and play Windows mods from a native macOS app.</strong><br>
  <sub>Floating Left/Right Rail &nbsp;·&nbsp; Liquid Glass &nbsp;·&nbsp; Online Mode &nbsp;·&nbsp; 3×/4× Frame Gen &nbsp;·&nbsp; Xbox &amp; PS5 Trophies &nbsp;·&nbsp; Built for <a href="https://github.com/sahib453/WinMac">WinMac</a></sub>
</p>

<p align="center">
  <a href="#everything-inside">Features</a> &nbsp;·&nbsp;
  <a href="#requirements">Requirements</a> &nbsp;·&nbsp;
  <a href="#setup-guide">Setup Guide</a> &nbsp;·&nbsp;
  <a href="#using-the-loader">Using the Loader</a> &nbsp;·&nbsp;
  <a href="#shortcuts">Shortcuts</a> &nbsp;·&nbsp;
  <a href="#troubleshooting">Troubleshooting</a>
</p>

---

**Leonida Mod Loader** is an all-in-one native SwiftUI app for macOS built for **[WinMac](https://github.com/sahib453/WinMac)**. It inspects and installs `.zip`, `.dll`, `.asi`, and folder mods into `mods/` (and `mods/plugins/` for VISE plugins), runs **Online Mode** directly inside the game window, manages **scripts, saves, keybinds, and Discord Rich Presence**, patches WinMac automatically after updates, tunes **3× / 4× Frame Generation**, and tracks **Xbox achievements & PS5 trophies** live.

```mermaid
flowchart LR
    A[Drop in a mod] --> B[Read the report] --> C[Install] --> D[Toggle / Tune] --> E[Play]
```

> [!CAUTION]
> Mods are executable code running on your Mac. The compatibility analyzer is **not** a malware scan. Always scan files on VirusTotal and only install mods from authors you trust.

This repository ships **source code only** — no prebuilt `.app` and no game files. You need your own copy of the game and a working [WinMac](https://github.com/sahib453/WinMac) install.

---

## Everything Inside

### 🧩 Mod Management & Discovery
- **Drag-and-Drop Installer:** Drop `.zip`, `.dll`, `.asi`, or folders anywhere in the window. Leonida scans for x64 compatibility and gives you a clear report before installing.
- **Unified `mods/` & `mods/plugins/` Control:** Toggle any mod on or off in place (`.disabled`), filter instantly (`⌘F`), remove safely to Trash, and undo removals or bulk toggles (`⌥⌘Z`).
- **Mod Profiles & Backups:** Save and switch complete mod loadouts in one click, and back up your `mods/` folder anytime.
- **Supported Mods & Browse:** Built-in directory of curated Mac-compatible mods and **GameBanana** browsing right inside the app.
- **Luau Scripts Manager:** View, enable/disable, and organize VISE scripts cleanly without digging through folders.

### 🌐 Online Mode Inside the Game
- **Native In-Game Web UI:** Browse multiplayer servers and render signup screens, HUDs, and server UIs straight inside the WinMac window via the bundled `WKWebView` NUI bridge.
- **Story Mode Separation:** Automatically parks/disables Story Mode mods when joining online so both worlds stay clean, with a 5-second rules agreement before connecting.

### ⚡ Performance, 3× / 4× Frame Gen & WinMac Patcher
- **3× / 4× Frame Generation (Bundled & Auto-Patched):** Ships the FG3/FG4 Metal bridge headers (`Resources/winmac-fg-patch/`), adds a live **`FG 4x / 3x / 2x`** HUD badge, 5s telemetry logging, adaptive luma sharpening, anti-smear tuning, and automatically rebuilds both `x86-64` and `CrossArch` Metal bridges whenever headers update.
- **Hardware Auto-Tuner:** Detects your Apple Silicon chip (`M1`–`M5`, Base / Pro / Max / Ultra), GPU family, and unified RAM, then applies a balanced starting profile in one click under **Performance → Settings**.
- **Built-in WinMac Patcher & Auto-Repatch:** Pick patches (`WKWebView NUI`, `Mod Filtering`, `Pause Menu`, `3×/4× FG Bridge`, etc.) during Setup. If a WinMac update overwrites them, Leonida detects and reapplies them automatically.
- **Pre-Launch Safety Check:** Reads `winmac.exe`'s PE32+ header before launching and warns if an `ARM64` / `ARM64EC` binary is installed (preventing ~9s `0xc000001d` crashes with x86-64 ASI mods).

### 🏆 Achievements & Trophies (Xbox / PS5)
- **Pick Your Platform:** Choose **Xbox** (Gamerscore + bottom-center morphing pill) or **PS5** (Platinum / Gold / Silver / Bronze + top-right translucent card with GTA VI artwork).
- **Isolated Tracking + Safeguards:** Each platform keeps its own separate progress store — switching warns you that swapping back and forth can cause out-of-sync or missed unlocks.
- **Live Hook & Save Sync:** Automatically tracks unique vehicles driven, regions visited, top speed, and max wanted level via ViceLua (`lml_rpc/telemetry.json`) with zero FPS cost, and scans read-only `ASAV` save headers to backfill story milestones.
- **Instant Preview:** Hit **`Test Popup`** or press **`⌥⌘A`** globally (even inside the fullscreen game).

### 🎮 Quality of Life & Native Design
- **Save Files:** Built-in save editor, curated progress presets, and automatic backups.
- **Keybinds & 3D Keyboard:** Customize mod/HUD hotkeys visually with an interactive 3D keyboard view.
- **Jason & Lucia:** Dedicated companion controls and quick options.
- **Discord Rich Presence:** Live ViceLua presence script with bundled artwork showing location, vehicle, radio station, and completion %.
- **Live Logs:** Inspect `mod-loader-last.log` and crash traces without leaving the app.
- **Floating Left/Right Rail & Themes:** Organized into **Play**, **Tune**, and **System** — place the rail on the **left** or **right** side, and switch live between native macOS **Liquid Glass** (macOS 26+), **Electric Teal**, **Vice Sunset**, **Amethyst**, **Emerald**, **Cobalt**, and **Graphite**.

---

## Requirements

- **Apple Silicon Mac** (`M1` or newer; **M5** recommended for motion-projected `3× / 4×` Frame Generation)
- **macOS 15 or newer** *(native Liquid Glass and MetalFX frame generation use macOS 26+)*
- **Xcode Command Line Tools:** `xcode-select --install`
- A working **[WinMac](https://github.com/sahib453/WinMac)** installation that can already launch your game

---

## Setup Guide

### 1. Place the loader inside your WinMac folder

Download the latest release `.zip` (or clone this repo), extract it, and place the folder inside your WinMac directory:

```text
WinMac/
├── .winmac-root          (hidden marker file — the loader looks for this)
├── setup.sh
├── tools/
└── Leonida-Mod-Loader/
    └── Build Mod Loader.command
```

### 2. Build the app

Double-click **`Build Mod Loader.command`** (or run it in Terminal):

```bash
bash "Build Mod Loader.command"
```

This compiles and signs **`Leonida Mod Loader.app`** right inside the same folder.

### 3. Complete the Setup Wizard

Open **`Leonida Mod Loader.app`** and walk through the first-launch wizard:

1. **Welcome** — Quick overview of how Leonida connects to WinMac.
2. **Locate Your Game** — Auto-detects your game path from WinMac, or pick the `.exe` directly.
3. **Patches** — Choose which WinMac patches to apply (`WKWebView NUI`, `Mod Filtering`, `Pause Menu`, `3×/4× FG Bridge`). Leonida applies them and rebuilds the Metal bridges automatically.
4. **Finish Setup** — You're ready to drop in mods and hit **Play**.

---

## Using the Loader

- **Mods:** Drop `.zip`, `.dll`, `.asi`, or folders anywhere in the window or click **`Add Mod…`**. Read the compatibility report, install, and toggle mods on/off in place.
- **Online:** Browse servers, accept the 5-second rules agreement, and launch straight into multiplayer with Story Mode mods parked automatically.
- **Performance:** Open **Performance → Settings** and click **`Auto-Tune for This Mac`** for a chip/RAM-tuned starting profile. Selecting **`3×`** or **`4×`** offers an optional recommended profile; switching back to **`2×`** clears it.
- **Achievements / Trophies:** Pick **`Xbox`** or **`PS5`**, hit **`Get achievements from save`** to backfill story progress, and let the live ViceLua hook track driving and exploration automatically.
- **Themes & Rail Position:** Pick a theme from the swatch dots at the bottom of the rail or in **Settings**, and flip the rail between **Left** and **Right** anytime.

---

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘1–0` | Switch sidebar tabs |
| `⌘O` | Add a mod (`.zip`, `.dll`, `.asi`, or folder) |
| `⌘F` | Filter installed mods |
| `⌘R` | Refresh mod list |
| `⌘Return` | Launch game |
| `⌥⌘Z` | Undo last removal or bulk toggle |
| `⌥⌘A` | Preview Xbox / PS5 achievement popup globally over the game |

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| **WinMac Checkout is red** | Make sure the loader folder sits inside your WinMac folder containing `.winmac-root`. |
| **Native Metal Launcher is red** | Confirm `tools/macos/repro-native.sh` exists in your WinMac folder. |
| **Crash ~9s in (`0xc000001d`) on CrossArch** | Leonida warns pre-launch if an `ARM64` / `ARM64EC` `winmac.exe` is detected. Install the standard **x86-64 `winmac.exe`** under CrossArch Wine (or use Rosetta 2). |
| **Online UI stops showing after a WinMac update** | Open Leonida — it detects missing patches and reapplies + rebuilds automatically. |
| **`3× / 4× FG` still shows `2×`** | Open Leonida — it detects missing/outdated FG headers and rebuilds both `target/metal` and `target/metal-arm64` automatically. |
| **Black screen / launch failure** | Open **Live Logs** (or **Settings → Logs**) and inspect `bench-logs/mod-loader-last.log`. |
| **Build fails** | Confirm Xcode Command Line Tools are installed on Apple Silicon with macOS 15+. |

---

## Project Layout

```text
Build Mod Loader.command      Compiles & signs Leonida Mod Loader.app from source
docs/                         README hero & feature artwork
Resources/
├── Info.plist                App metadata (v2.8)
├── AppIcon.icns              App icon
├── dependencies/             Bundled runtime helpers
├── rpc/                      ViceLua Discord RPC script, Lua bridge & GTA VI artwork
├── save-files/               Curated save presets
├── vise-lib/ & vise-runtime/ VISE scripting support
├── winmac-fg-patch/          Bundled 3× / 4× Frame Generation Metal bridge headers
└── winmac-nui-patch/         Bundled WinMac patcher scripts & sources
Sources/
├── App/                      Grouped floating rail, Mods view & Settings
├── Core/                     ModStore, Analyzer, Theme, RichPresence, Updater
├── SixM/                     Online monitor & overlay helpers
└── Views/                    Setup, Supported, Browse, GameBanana, Scripts, Online,
                              Jason & Lucia, Achievements, Toast, Performance,
                              Keybinds, 3D Keyboard, Saves, RPC & Live Logs
```

---

## License

A mod loader for [WinMac](https://github.com/sahib453/WinMac). Licensed under **GPL-3.0-or-later**. See [LICENSE](LICENSE).

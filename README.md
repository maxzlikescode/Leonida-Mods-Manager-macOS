<p align="center">
  <img src="docs/banner.png" alt="Leonida Mod Loader" width="100%">
</p>

<p align="center">
  Check, install, patch and switch Windows mods from a native macOS app.<br>
  <sub>Floating Left/Right Rail &nbsp;·&nbsp; Native Liquid Glass &nbsp;·&nbsp; Online Mode Inside the Game &nbsp;·&nbsp; Supports <a href="https://github.com/sahib453/WinMac">WinMac</a> only.</sub>
</p>

<p align="center">
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#requirements">Requirements</a> &nbsp;·&nbsp;
  <a href="#setup">Setup</a> &nbsp;·&nbsp;
  <a href="#using-the-loader">Usage</a> &nbsp;·&nbsp;
  <a href="#troubleshooting">Troubleshooting</a>
</p>

---

Leonida Mod Loader is a native SwiftUI app for macOS that inspects `.zip`, `.dll`, and `.asi` mods, installs them cleanly into `mods/` (and `mods/plugins/` for VISE plugins), supports **Online Mode** directly inside the WinMac game window, keeps Story Mode and Online safely separated, and automatically reapplies WinMac patches after updates.

```mermaid
flowchart LR
    A[Drop in a mod] --> B[Read the report] --> C[Install] --> D[Toggle in place] --> E[Launch Game]
```

> [!CAUTION]
> Mods are executable code running on your Mac. The compatibility check is not a malware scan. Always scan mod files on VirusTotal and only install mods from authors you trust.

This repository ships **source code only** — no prebuilt `.app` and no game files. You need your own copy of the game.

## Features

- **Unified Mod Management** — Drag and drop `.zip`, `.dll`, `.asi`, or folders anywhere in the window. Scans for x64 compatibility and lists both `mods/` and `mods/plugins/` with in-place `.disabled` toggles.
- **Online Mode Inside the Game** — Browse multiplayer servers and join with a native `WKWebView` NUI bridge that renders signup screens, HUDs, and server UIs right inside the WinMac window. Story Mode mods are automatically disabled when joining online, with a 5-second rules agreement before connecting.
- **Floating Side-Rail UI & Themes** — Clean detached rail you can place on the **left** or **right** side of the window, with live-switchable themes including native macOS **Liquid Glass**, **Electric Teal**, **Vice Sunset**, **Amethyst**, **Emerald**, **Cobalt**, and **Graphite**.
- **Built-in WinMac Patcher & Auto-Repatch** — Select which WinMac patches to apply (`WKWebView NUI`, `Mod Filtering`, `Pause Menu Support`) right inside the Setup Wizard. If a WinMac update overwrites those files, the loader detects it and reapplies + rebuilds automatically.
- **Discord Rich Presence** — Native ViceLua presence script with bundled art assets, live location/vehicle/radio telemetry, and save-header tracking.
- **Profiles, Undo & Logs** — Save mod setups as profiles, undo removals or bulk toggles (`⌥⌘Z`), and view launch logs directly inside **Settings → Logs**.

## Requirements

- Apple Silicon Mac (M1 or newer) with macOS 15 or newer *(native Liquid Glass uses macOS 26+)*
- Xcode Command Line Tools: `xcode-select --install`
- A working [WinMac](https://github.com/sahib453/WinMac) installation that can already start your game.

## Setup

### 1. Place the loader inside your WinMac folder

Download the latest release `.zip` (or clone the repository), extract it, and place the folder inside your WinMac directory:

```
WinMac/
├── .winmac-root          (hidden file; the loader looks for this)
├── setup.sh
├── tools/
└── Leonida-Mod-Loader/
    └── Build Mod Loader.command
```

### 2. Build the app

Double-click **Build Mod Loader.command** (or run `bash "Build Mod Loader.command"` in Terminal). It compiles **Leonida Mod Loader.app** directly in the same folder.

### 3. Run the Setup Wizard

Open **Leonida Mod Loader.app** and complete the first-launch wizard:

1. **Welcome** — Overview of the setup.
2. **Locate Your Game** — Auto-detects your game path from WinMac, or pick the `.exe` directly.
3. **Patches** — Select the WinMac patches you want and apply them.
4. **Finish Setup** — Ready to launch.

## Using the loader

- **Mods:** Drop mods anywhere in the window or click **Add Mod…**. Toggle mods on or off in place; removed mods go to the Trash.
- **Online:** Browse servers, accept the 5-second rules agreement, and launch straight into multiplayer with Story Mode mods kept disabled.
- **Themes & Rail Position:** Pick a theme from the swatch dots at the bottom of the rail or in **Settings → Theme & Layout**, and flip the rail between **Left** and **Right** anytime.
- **Shortcuts:** `⌘1–7` switch tabs, `⌘O` add a mod, `⌘F` filter mods, `⌘R` refresh, `⌘Return` launch, `⌥⌘Z` undo.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| WinMac Checkout is red | Make sure the loader folder sits inside your WinMac folder containing `.winmac-root`. |
| Native Metal Launcher is red | Ensure `tools/macos/repro-native.sh` exists in your WinMac folder. |
| Game fails to start / black screen | Open **Settings → Logs → View launch logs…** and inspect `bench-logs/mod-loader-last.log`. |
| Online UI stops showing after a WinMac update | Open the loader — it detects missing patches and reapplies + rebuilds WinMac automatically. |
| Build fails | Confirm Xcode Command Line Tools are installed on Apple Silicon with macOS 15+. |

## Project layout

```
Build Mod Loader.command     compiles Leonida Mod Loader.app from source
Resources/Info.plist         app metadata
Resources/AppIcon.icns       app icon
Resources/rpc/               ViceLua Discord RPC script, Lua bridge & assets
Resources/winmac-nui-patch/  bundled WinMac patcher scripts & sources
Sources/App/                 floating side rail, Mods view & Settings
Sources/Core/                ModStore, Analyzer, Theme, RichPresence, Updater
Sources/SixM/                Online monitor & overlay helpers
Sources/Views/               Setup Wizard, Online, Supported, Scripts, RPC, Saves
```

## License

A mod loader for [WinMac](https://github.com/sahib453/WinMac). Licensed under **GPL-3.0-or-later**. See [LICENSE](LICENSE).

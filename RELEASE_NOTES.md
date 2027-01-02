# Leonida Mod Loader v3.1

A small quality-of-life release focused on smoother controller support, cleaner browsing, and stability.

## What's New

- **Supported Mods Overhaul (`SupportedModsView.swift`)**:
  - Added category filter chips with live item counts: **All**, **Mod Menus**, **Homes & Cars**, **QOL**, **Graphics**, and **Dependencies**.
  - Expanded catalog with categorized mods and auto-detection of installed/enabled status.
  - Cleaned out duplicate and built-in pipeline entries (`Vice Dealerships`, `Enhanced Gore`, etc.).
- **Always-On Padbridge v2.1 Autostart (`SplitScreenSession.swift`, `Resources/padbridge/`)**:
  - Automatically starts the bundled hot-plug `padbridge` daemon on launch for every wired Xbox GIP and Xbox 360/XInput controller (not just PowerA).
  - Updated bundled Padbridge to **v2.1**: dynamic endpoint discovery (fixes PowerA `20d6:2008` & others), Xbox 360/XInput (`ff/5d/01`) protocol support, Guide LED init/re-assert, hot-plug auto-reconnect, and spam-proof vibration.
- **Controller UI Navigation (`ControllerUINavigator.swift`)**:
  - Crash-proof macOS `CGEvent` navigation while Leonida is frontmost: **Left Stick** moves cursor, **A** clicks any tab/sub-tab/chip/button, **B** presses Escape, **Right Stick Y** scrolls. Pauses automatically when switching apps or launching the game.
- **Multiplayer Tab Temporarily Disabled (`App.swift`)**:
  - Greyed out the **Multiplayer** tab with an **`Off`** badge. Clicking it shows a notice that Multiplayer is currently broken and disabled until a future update.

## Attribution

Contains code and integrations from WinMac by `sahib453` and contributors (GPL-3.0-or-later), `4PlayersCoop` (`vyksav`, GPL-3.0-or-later), and `Padbridge` (`maxzlikescode/padbridge`, GPL-3.0). See `NOTICE` for details.

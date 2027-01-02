# Leonida Mod Loader v3.1

A **quality-of-life & stability release** bundling everything since `v3.0.1` — including full **Padbridge v2.1** integration, **native Metal Same Screen co-op UI**, **copy-only save isolation**, **Supported Mods overhaul**, **Controller UI navigation**, **Non-D3DMetal overlay compositing**, and **HDR / frame generation fixes**.

## Highlights

### Controllers & Padbridge v2.1
- **Always-On Padbridge v2.1 Autostart (`SplitScreenSession.swift`, `Resources/padbridge/`):** automatically launches the bundled hot-plug daemon for every wired Xbox GIP and Xbox 360/XInput controller (PowerA, PDP, Razer, GameSir, 8BitDo, Logitech, and more).
- **Dynamic Endpoint Discovery & Dual Protocol Support:** supports both **Xbox One/Series GIP** (`0xFF/0x47/0xD0`, fixing PowerA `20d6:2008` and other models) and **Xbox 360/XInput** (`0xFF/0x5D/0x01`) with automatic Guide/Player 1 LED initialization and re-assert after handshake.
- **Hot-Plug & Spam-Proof Vibration:** unplug/replug anytime without restarting; dedicated coalescing `EP_OUT` thread + 40 ms rumble cooldown prevents button-spam lockups and dropped reads.
- **Full XInput DLL Shims:** bundles `xinput1_4.dll` (compatible as `xinput1_3` / `xinput9_1_0`) with `XInputGetStateEx`, `XInputGetBatteryInformation`, `XInputGetKeystroke`, and audio stubs.
- **Controller UI Navigation (`ControllerUINavigator.swift`):** crash-proof macOS `CGEvent` navigation while Leonida is frontmost (**Left Stick** moves cursor, **A** clicks any tab/sub-tab/chip/button, **B** presses Escape, **Right Stick Y** scrolls). Automatically pauses when switching apps or launching the game.

### Supported Mods Overhaul
- **Category Filter Chips (`SupportedModsView.swift`):** filter by **All**, **Mod Menus**, **Homes & Cars**, **QOL**, **Graphics**, and **Dependencies** with live item counts, search, and Installed-only toggle.
- **Expanded Catalog:** detects installed/enabled status directly against your `mods/` folder and removes duplicate/built-in pipeline clutter.

### Same Screen Co-op & Native Metal Overlay
- **Native Metal Co-op Overlay (`CoopOverlayWindow.swift`):** renders a crisp CoreGraphics RGBA8 card directly inside WinMac's Metal pipeline (replacing D3D12 ImGui) with **`F9`** arrow-key navigation and direct `Ctrl+1..9/0/Q/E/R` hotkeys (`shvi/overlay.off`).
- **4PlayersCoop (`story_probe.asi`):** patched default **Lucia** P2, always-on badge loop, and `Jason`/`Lucia`/`P3`/`P4` pills.
- **Copy-Only Save Isolation (`ModStore.swift`, `SplitScreenSession.swift`):** Same Screen runs in isolated `SplitScreenSaves/` (`WINMAC_SAVES_FOLDER=0`) without ever touching or deleting your original Story save.
- **KB+M Leak Fix & Solo Story Isolation:** Story Mode clears co-op/split-screen env vars automatically so single-player stays clean and fast.

### Graphics, Hardware RT, Overlays & Fixes
- **Hardware Ray Tracing Profiles (`ModStore.swift`, `PerformanceView.swift`):** new **Standard**, **Light**, and **Ultra-Light** modes using real WinMac Metal RT acceleration-structure optimizations for **3×/4× FG**: TLAS/BLAS refit (`TOP_REFIT=12/24`, `REFIT=1`, `REBUILD_EVERY=4/8`), BVH compaction (`COPY=1`, `COMPACT=1`), `FAST_TRACE=2`, `SKIP_STATIC_TLAS=1`, `COALESCE_CALLS=1`, `SHADER_CLEAN_PASSES=223`, quarter-res FG flow on `3×`/`4×`, and optional 2nd-tier radiance cache skip (`WINMAC_RAY_EMPTY_PROGRAMS=b58eb3ca6ee46427`) in Ultra-Light.
- **HDR10 + 3×/4× FG Black-Screen Fix:** disabled broken HDR tone mapping (`WINMAC_HDR_TONE_MAP=0`, `MAX_NITS=1000`, `PAPER_WHITE=203`) and guarded `fg3_sets[set3].tex[3]` in `apply-nui-patch.py`.
- **Non-D3DMetal Mod Overlay Bridge (`PerformanceView.swift`):** opt-in toggle (`WINMAC_D3D12_OVERLAY=1`) to composite Win32 GDI / D3D12 mod overlays onto native Metal without bundling or requiring Apple GPTK/D3DMetal.
- **Achievements Fix (`AchievementsView.swift`):** backfills *Break the Bank* at `>= 55%` or `"another life"` save headers, and watches both `Saves/` and `SplitScreenSaves/`.
- **Multiplayer Tab Temporarily Disabled (`App.swift`):** greyed out with an **`Off`** badge and a notice explaining Multiplayer is currently broken and disabled until a future update.

## Attribution

Contains code and integrations from WinMac by `sahib453` and contributors (GPL-3.0-or-later), `4PlayersCoop` (`vyksav`, GPL-3.0-or-later), and [Padbridge](https://github.com/maxzlikescode/padbridge) (GPL-3.0). See `NOTICE` for details.

# Leonida Mod Loader v2.0 — The Biggest Update Yet

**This is the biggest update in Leonida Mod Loader's history.** Everything changed: **Online Mode now works natively right inside the game window**, paired with a completely redesigned floating side-rail UI, real native macOS Liquid Glass, built-in WinMac patching with automatic update re-patching, ViceLua Discord Rich Presence, and cleaner in-place mod management covering every single change since V1.4.0.

> **Source-only release zip:** Download the attached `.zip`, extract it into your WinMac folder, and double-click `Build Mod Loader.command` to compile `Leonida Mod Loader.app` natively on your Mac. The prebuilt `.app` bundle is intentionally not included.

---

## Huge

- **Online Mode working natively inside the game window** — Full FasterMP / SixM multiplayer server UIs (signup, HUD, menus, and custom server UIs) now render **directly inside the WinMac game window** using an in-process native `WKWebView` bridge — no broken external windows, no missing WebView2! Includes cursor-lock fixes, automatic `[NSCursor unhide]`, arrow-key navigation fallback, and `SIXM_KEEP_KEYS=1` always on so movement keys work immediately.
- **Complete UI redesign (floating side rail)** — Replaced the old `NavigationSplitView` sidebar and top/bottom bars with a detached floating vertical rail that you can flip between the **left** and **right** edge with a single button (persisted across launches).
- **7 live-switchable themes + real native macOS Liquid Glass** — Choose from **Liquid Glass** (native macOS 26+ `.glassEffect(.clear)` panels, `GlassEffectContainer`, and interactive tinted glass pills with macOS 15 fallback), **Electric Teal**, **Vice Sunset**, **Amethyst**, **Emerald**, **Cobalt**, and **Graphite** directly from swatches on the rail or in **Settings → Theme & Layout**.
- **In-process native `WKWebView` Online NUI bridge** — Multiplayer server UIs (FasterMP signup, HUD, menus, and custom server UIs) now render natively inside the WinMac window via the bundled patcher, with automatic cursor unhide/focus guarding and arrow-key navigation fallback.
- **WinMac Patcher built into Setup Wizard + auto-repatch** — Choose which WinMac patches to apply (`WKWebView NUI`, `Mod Filtering`, `Pause Menu Support`) right inside the Setup Wizard. Whenever a WinMac update overwrites those files, the loader automatically detects it, reapplies the patches, and rebuilds WinMac.
- **In-place `.disabled` mod disabling & Online anti-cheat** — Disabling a mod now renames it in place (`*.asi.disabled` / `*.dll.disabled`) instead of moving files into hidden parking folders, plus `loadorder.txt` / `WINMAC_MODS_SKIP` / `WINMAC_MODS_ONLINE_ONLY=1` filtering so Story Mode mods are never loaded online.
- **Discord RPC moved to native ViceLua** — Rebuilt the RPC script (`Resources/rpc/discord_rpc.lua`) to run natively inside ViceHook's built-in ViceLua host without requiring VISE, with all 45 art assets bundled in `Resources/rpc/assets/`.
- **Redesigned app icon & v2.0 branding** — New centered Liquid Glass stacked puzzle-layer `AppIcon.icns` and fresh widescreen README banner.

## Minor

- **5-second Online Rules Agreement** — Launching into any multiplayer server (via Join or Direct Connect) now shows a 5-second agreement timer: *"Please follow by the rules, be kind, be respectful, don't use cheats."*
- **Mods list now scans `mods/plugins/`** — VISE plugins (`ViceDealerships.asi`, `CarLabels.asi`, and runtime `.asi` files) now appear directly in the main **Mods** list with `VISE Plugin` / `VISE Runtime` badges and can be toggled on/off in place.
- **First-time Online username prompt** — Opening the **Online** tab prompts for your display name instead of showing a placeholder name.
- **Pause-menu mod asset support** — `Analyzer.swift` now preserves `artwork`, `ui`, `media`, `images`, `icons`, `textures`, `locale`, `locales`, and `lang` folders inside `mods/` for mods that render custom pause-menu tabs.
- **FasterMP `sixm-*.dll` copy watcher** — Automatically detects and hooks copied `sixm-*.dll` modules loaded from cache so NUI works on every server launch.
- **Streamlined navigation** — Removed the clutter tabs (**Get Mods**, **SixM UI**, **Logs**). **Logs** now opens cleanly from **Settings → Logs** in a dedicated sheet viewer.
- **Settings cleanup** — Removed the redundant **WKWebView overlay** toggle, **Preview Overlay** button, **Patch WinMac** card, and **Keep game keys** toggle from **Online** (`SIXM_KEEP_KEYS=1` is now forced on by default).

## Small

- Quick **Flip rail** (`sidebar.left` / `sidebar.right`) button right in the brand header.
- Quick theme swatch dots at the bottom of the side rail with a subtle sparkle indicator for **Liquid Glass**.
- Mod count badge on the **Mods** tab pill with spring `matchedGeometryEffect` indicator.
- Consolidated **Profiles & Backups**, **Undo**, **Setup Wizard**, **Open Mods Folder**, and **Update** controls neatly inside the bottom of the side rail.
- Transparent card fills (`Theme.cardFill`) and hidden grouped form background on **Liquid Glass** so inner lists never render as solid black boxes.
- Reduced Discord RPC save-header polling interval from `15s` to `3s` for faster mission/percentage updates.

## Quality of Life (QoL)

- **No more Fn+F8 lock** — `SIXM_KEEP_KEYS=1` is always enabled so movement keys work immediately inside Online.
- **Cleaner Setup Wizard** — Step-by-step selectable WinMac patches with live build feedback.
- **In-place mod toggling** — Preserves folder structure and prevents Wine/ViceHook from ever loading disabled plugins.
- **Source-only clean packaging** — `Info.plist` bumped to `2.0.0` (build `10`), zero hardcoded user paths, and zero bundled game files.

## Bug Fixes

- Fixed **Liquid Glass** panels using opaque dark `controlBackgroundColor` inside the Mods list, Online server list, Supported Mods cards, and Settings form.
- Fixed **Liquid Glass** using a fake white-bordered `ultraThinMaterial` fallback instead of native macOS 26+ `.glassEffect(.clear)` inside `GlassEffectContainer`.
- Fixed **AppIcon.icns** appearing shifted off-center inside the macOS Dock squircle due to an outer shadow halo in the crop bounds.
- Fixed **Discord RPC** getting stuck displaying the previous completed autosave's mission name while actively inside a newer mission (e.g., showing Moses's quest while playing Dunk's quest).
- Fixed **Discord RPC** loading-screen detection, protagonist fallback (`PED::IS_PED_MALE`), vehicle hash formatting (`hex64`), and radio station index detection.
- Fixed **Online cursor lock** where clicking inside the game window hid/captured the cursor over the WKWebView signup modal (guarded `metal_poll_mouse()`, forced `[NSCursor unhide]`, and ignored `"typing": true` clearing NUI focus).
- Fixed **`UnboundLocalError`** in `Resources/winmac-nui-patch/apply-nui-patch.py` when running with only `mod_filter` enabled.
- Fixed **Online overlay** staying active after switching back to Story Mode.
- Fixed **side rail** clipping the Play button and bottom utilities at smaller window heights.
- Fixed stale `winetemp-*` symlink issues and Swift deprecation warnings in `App.swift`.

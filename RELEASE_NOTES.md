# Leonida Mod Loader v2.5

A major update bringing a 3D Blender Mac mechanical keyboard overhaul to Keybinds, universal WebView2/CEF/Electron → native macOS `WKWebView` compatibility, automatic core WinMac patching at Setup start, per-mod compatibility badges, GitHub-formatted Markdown release notes, and Xcode 26 / Swift 6 build fixes.

## Highlights

### Keybinds 3D Overhaul
- **Interactive 100% Mac Mechanical Keyboard (Blender 3D / SceneKit)**: straight top-down 3D perspective view with tight key spacing, sculpted keycaps, boosted cyan-blue neon switch plate, and crisp CoreText key legends.
- **Natural Mechanical Audio**: 8 full-tail click samples with round-robin pitch/volume variation and Reduce Motion support.
- **Improved Detection Engine & DLL Inspection**: unified `KeybindEngine` scanning INI/CFG/TOML/JSON/XML/Lua/Luau plus read-only `.NET` and native `PE32/PE32+` IAT/export/call-site inspection, unique-mod conflict coloring (neutral / green / red), collapsible mod groups with auto-reveal search, and scan diagnostics.

### Auto-Patching & Optional Patches
- **Core WinMac Patches Auto-Apply at Setup Start**: Online NUI (`WKWebView`), mod filtering, pause menu rendering, ghost PE header wipe (`apps/winmac/src/run.rs`), and Wine ARM64EC unwind bounds patches (`ntdll.dll`) now stage/apply automatically with no toggle to disable them.
- **Renamed to Optional Patches**: keeps **Disable WinMac F7 first-person keybind** as an optional toggle in both Setup and Performance.
- **Preserves WinMac.app Setup Detection**: keeps existing `target/metal-arm64` / `target/metal-fsr4` bridge mtimes in sync after patching `metal-bridge.sh`, and ensures `-framework WebKit` is linked on every AppKit link line.
- **Setup Wizard Polish**: fixed bouncing hero icon spacing so it never crowds step labels, and fixed Command Line Tools detection being blocked behind background auto-patching (plus direct CLT `swiftc` check).

### WebView Compatibility & Per-Mod Badges
- **Universal Native macOS `WKWebView` Host**: bundles `rgvi-phone-host-mac` (`winmac-mod://` scheme, `window.chrome.webview` & `window.external.invoke` shims, virtual host rewriting, configurable viewport/FPS/format, and JSON-over-stdio commands) for `real-garages-vi` / `phone-kit`-style and WebView2 mods.
- **WebView2 / CEF / Electron Scanner**: detects embedded browser runtimes in background on `refresh()`, writes `webview-mods.json`, and exports `WINMAC_WEBVIEW2_MAC_HOST`, `WINMAC_WEBVIEW2_MODS`, and `WINMAC_WEBVIEW2_MANIFEST`.
- **Per-Mod Compatibility Badges**: shows `WKWebView` / `CEF` / `Electron`, `Needs ViceHook`, `Needs VISE`, `ARM64 OK`, and `Rosetta` badges directly on mod rows and detailed explanations in the Inspector panel.
- **Native ARM64 `loadorder.txt` Forwarding**: exports `WINMAC_MODS_LOADORDER` alongside `WINMAC_MODS_DIR`.

### Fixes & Polish
- **GitHub Markdown Release Notes**: the auto-updater popup now renders headings, bold/italic, inline code, fenced code blocks, lists, blockquotes, links, and dividers cleanly instead of raw asterisks.
- **Xcode 26 & Swift 6 Compatibility**: split `RootView.body` in `App.swift` to fix the type-check timeout on `.onChange(of: store.pendingReport?.id)` and resolved `Sendable` warnings in `FasterMPOverlay.swift` and `OnlineView.swift`.
- **Scoped `Fn+F2` HUD Hotkey & Configurable Loopback Port**: `Fn+F2` now only opens the mod HUD when Leonida launched the active game; `LEONIDA_NUI_PORT` / `nuiLoopbackPort` configures the local HTTP port (default `47821`) with automatic fallback on conflict.

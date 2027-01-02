#!/bin/bash
# Builds the standalone Leonida Mod Loader.app in this folder.
set -euo pipefail
cd "$(dirname "$0")"
src=Sources
bundle="Leonida Mod Loader.app/Contents"
work=target/mod-loader
mkdir -p "$work"
export CLANG_MODULE_CACHE_PATH="$PWD/target/launcher-cache"
swiftc -target arm64-apple-macosx15.0 -O \
    "$src/Core/Analyzer.swift" \
    "$src/Core/ModStore.swift" \
    "$src/Core/FileHash.swift" \
    "$src/Core/QoL.swift" \
    "$src/Core/Updater.swift" \
    "$src/Core/WinMacUpdateChecker.swift" \
    "$src/Core/BundledDependencies.swift" \
    "$src/Core/WebViewBridge.swift" \
    "$src/Core/Comfort.swift" \
    "$src/Core/Theme.swift" \
    "$src/SixM/SixMUIMonitor.swift" \
    "$src/SixM/SixMUIView.swift" \
    "$src/SixM/FasterMPOverlay.swift" \
    "$src/Views/SetupWizardView.swift" \
    "$src/Views/SupportedModsView.swift" \
    "$src/Core/KeybindEngine.swift" \
    "$src/Core/KeyboardAudio.swift" \
    "$src/Views/Keyboard3DView.swift" \
    "$src/Views/KeybindsView.swift" \
    "$src/Views/PerformanceView.swift" \
    "$src/Views/LiveLogsView.swift" \
    "$src/Views/BrowseView.swift" \
    "$src/Views/GameBananaView.swift" \
    "$src/Views/ScriptsView.swift" \
    "$src/Views/SavesView.swift" \
    "$src/Core/ScriptPackages.swift" \
    "$src/Core/UPnPPortMapper.swift" \
    "$src/Core/MPTransportCrypto.swift" \
    "$src/Core/LocalMultiplayerSession.swift" \
    "$src/Core/SplitScreenSession.swift" \
    "$src/Core/ControllerUINavigator.swift" \
    "$src/Views/CoopOverlayWindow.swift" \
    "$src/Views/MultiplayerView.swift" \
    "$src/Views/OnlineView.swift" \
    "$src/Views/JasonLuciaView.swift" \
    "$src/Views/AchievementsView.swift" \
    "$src/Views/AchievementToast.swift" \
    "$src/Core/RichPresence.swift" \
    "$src/Views/RPCView.swift" \
    "$src/App/App.swift" \
    -o "$work/LeonidaModLoader"
# The Lua interpreter that runs the Discord presence script.
clang -target arm64-apple-macosx15.0 -O2 -DLUA_USE_MACOSX ThirdParty/lua/*.c -o "$work/lua"
# Create the app only after compiling, so a failed build leaves no broken app.
mkdir -p "$bundle/MacOS" "$bundle/Resources"
cp Resources/Info.plist "$bundle/"
cp Resources/AppIcon.icns "$bundle/Resources/"
cp -R Resources/save-files "$bundle/Resources/"
cp -R Resources/vise-lib "$bundle/Resources/"
cp -R Resources/vise-runtime "$bundle/Resources/"
cp -R Resources/dependencies "$bundle/Resources/"
cp -R Resources/rpc "$bundle/Resources/"
cp -R Resources/duo "$bundle/Resources/"
rm -rf "$bundle/Resources/lml-coop"
cp -R Resources/lml-coop "$bundle/Resources/"
cp -R Resources/winmac-nui-patch "$bundle/Resources/"
rm -rf "$bundle/Resources/winmac-fg-patch"
cp -R Resources/winmac-fg-patch "$bundle/Resources/"
rm -rf "$bundle/Resources/winmac-perf-patch"
cp -R Resources/winmac-perf-patch "$bundle/Resources/"
rm -rf "$bundle/Resources/winmac-split-patch"
cp -R Resources/winmac-split-patch "$bundle/Resources/"
rm -rf "$bundle/Resources/shvi"
cp -R Resources/shvi "$bundle/Resources/"
rm -rf "$bundle/Resources/vise-bridge"
cp -R Resources/vise-bridge "$bundle/Resources/"
rm -rf "$bundle/Resources/padbridge"
cp -R Resources/padbridge "$bundle/Resources/"
chmod +x "$bundle/Resources/padbridge/padbridge"
cp -R Resources/rgvi-phone "$bundle/Resources/"
rm -rf "$bundle/Resources/vi-radio-mac-sync"
cp -R Resources/vi-radio-mac-sync "$bundle/Resources/"
rm -rf "$bundle/Resources/keyboard"
mkdir -p "$bundle/Resources/keyboard/audio"
cp Resources/keyboard/mac_keyboard_100.usdz "$bundle/Resources/keyboard/"
cp Resources/keyboard/audio/*.wav "$bundle/Resources/keyboard/audio/"
find "$bundle/Resources" -name "__pycache__" -type d -exec rm -rf {} + 2>/dev/null || true
cp Resources/vise-previous.json "$bundle/Resources/"
mv -f "$work/lua" "$bundle/Resources/rpc/lua"
mv -f "$work/LeonidaModLoader" "$bundle/MacOS/"
# Clear quarantine and other extended attributes from the app built here.
xattr -cr "Leonida Mod Loader.app"
codesign --force --sign - "Leonida Mod Loader.app"
echo "Built Leonida Mod Loader.app in this folder"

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
    "$src/SixM/SixMUIMonitor.swift" \
    "$src/SixM/SixMUIView.swift" \
    "$src/Views/SetupWizardView.swift" \
    "$src/Views/SupportedModsView.swift" \
    "$src/Views/KeybindsView.swift" \
    "$src/App/App.swift" \
    -o "$work/LeonidaModLoader"
# Create the app only after compiling, so a failed build leaves no broken app.
mkdir -p "$bundle/MacOS" "$bundle/Resources"
cp Resources/Info.plist "$bundle/"
cp Resources/AppIcon.icns "$bundle/Resources/"
mv -f "$work/LeonidaModLoader" "$bundle/MacOS/"
# Clear quarantine and other extended attributes from the app built here.
xattr -cr "Leonida Mod Loader.app"
codesign --force --sign - "Leonida Mod Loader.app"
echo "Built Leonida Mod Loader.app in this folder"

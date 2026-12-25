#!/bin/bash
# Installs Microsoft Edge WebView2 109 into the Wine setup WinMac uses, so FasterMP can draw its UI.
# Experimental. Run it with the game closed.
fail() { echo; echo "STOPPED: $1"; read -r -p "Press Return to close."; exit 1; }

dir="$(cd "$(dirname "$0")" && pwd)"
while [ "$dir" != "/" ] && [ ! -e "$dir/.winmac-root" ]; do dir="$(dirname "$dir")"; done
if [ ! -e "$dir/.winmac-root" ]; then
    echo "I need your WinMac folder (the one with setup.sh in it)."
    echo "Drag it into this window, then press Return."
    read -p "> " dir   # no -r, so the backslashes Terminal adds are removed
    dir="${dir%/}"
    [ -e "$dir/.winmac-root" ] || fail "That is not the WinMac folder: $dir"
fi

# Wine breaks on paths with spaces, so go through a space-free link, as the loader does.
case "$dir" in
    *" "*)
        link="$HOME/Library/Caches/leonida-mod-loader/winmac-root"
        mkdir -p "$(dirname "$link")" && ln -sfn "$dir" "$link" || fail "Could not link your WinMac folder."
        dir="$link" ;;
esac

WINE="${WINE:-$dir/target/wine-cx/bin/wine}"
[ -x "$WINE" ] || WINE="$dir/target/wine-cx/bin/wine64"
[ -x "$WINE" ] || fail "WinMac's Wine was not found. Run WinMac's setup.sh first."
export WINEPREFIX="${WINEPREFIX:-$dir/target/wineprefix-play}"
[ -d "$WINEPREFIX/drive_c" ] || fail "No Windows folder at $WINEPREFIX. Start the game once first."

echo "This changes the Wine setup at: $WINEPREFIX"
echo "WebView2 109 is old and no longer gets security updates. Only join servers you trust."
read -r -p "Continue? (y/N) " answer
[ "$answer" = "y" ] || [ "$answer" = "Y" ] || exit 0

# Windows 7 mode for these three programs only: it gets the last version known to draw under Wine.
for exe in MicrosoftEdgeWebview2Setup.exe MicrosoftEdgeUpdate.exe msedgewebview2.exe; do
    "$WINE" reg add "HKCU\\Software\\Wine\\AppDefaults\\$exe" /v Version /t REG_SZ /d win7 /f >/dev/null \
        || fail "Could not set up $exe."
done

version() {
    "$WINE" reg query 'HKLM\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}' /v pv 2>/dev/null \
        | tr -d '\r' | awk '$1 == "pv" { print $3 }'
}

current="$(version)"
case "$current" in
    109.*) echo "WebView2 $current is already installed."; read -r -p "Press Return to close."; exit 0 ;;
    ""|0.0.0.0) ;;
    *) fail "WebView2 $current is already installed and may not draw under Wine. Send this message back before changing it." ;;
esac

setup="$(mktemp -d)/MicrosoftEdgeWebview2Setup.exe"
echo "Downloading Microsoft's installer..."
curl -fL -o "$setup" "https://go.microsoft.com/fwlink/p/?LinkId=2124703" || fail "Download failed."
echo "Installing. This can take several minutes..."
"$WINE" "$setup" /silent /install
result=$?

installed="$(version)"
case "$installed" in
    109.*) echo "Done: WebView2 $installed is installed. Now join a server." ;;
    "") fail "The install did not work (installer code $result). Copy everything in this window and send it back." ;;
    *) fail "Installed $installed, not 109. Send this message back." ;;
esac
read -r -p "Press Return to close."

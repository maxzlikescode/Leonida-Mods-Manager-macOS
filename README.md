<p align="center">
  <img src="docs/banner.svg" alt="Leonida Mod Loader" width="100%">
</p>

<p align="center">
  Check, install and switch Windows mods from a native macOS app.<br>
  <sub>Supports <a href="https://github.com/sahib453/WinMac">WinMac</a> only.</sub>
</p>

<p align="center">
  <a href="#requirements">Requirements</a> &nbsp;·&nbsp;
  <a href="#setup">Setup</a> &nbsp;·&nbsp;
  <a href="#using-the-loader">Usage</a> &nbsp;·&nbsp;
  <a href="#troubleshooting">Troubleshooting</a>
</p>

---

Leonida Mod Loader is a SwiftUI app that takes `.zip`, `.dll` and `.asi` mods, tells you whether they are likely to work, installs them, and launches your game with the ones you have turned on.

```mermaid
flowchart LR
    A[Drop in a mod] --> B[Read the report] --> C[Install] --> D[Toggle] --> E[Launch Game]
```

> [!CAUTION]
> Mods are programs that run on your Mac. The compatibility check is not a malware scan. Downloads are compared with GitHub's checksum only when one is published, which does not show that a file is safe. Only use mods from authors you trust.

This project contains no game files. You need your own copy of the game. It is not affiliated with any game developer or publisher.

## Requirements

- Apple Silicon Mac (M1 or newer) with macOS 15 or newer
- Xcode Command Line Tools: `xcode-select --install`
- A working WinMac installation that can already start your game. WinMac has its own requirements (Rosetta 2, Homebrew, Apple's Game Porting Toolkit, about 15 GB free); see [its README](https://github.com/sahib453/WinMac#requirements).
- A WinMac build that supports mods. The loader starts the game with `WINMAC_MODS=1`. Mod support has not been confirmed for any particular WinMac release.

## Setup

### 1. Set up WinMac

Follow [WinMac's instructions](https://github.com/sahib453/WinMac#quick-start). The first setup takes about an hour. Start your game once without mods to confirm it works.

### 2. Put the loader inside the WinMac folder

Download this repository (**Code → Download ZIP**, then extract), or clone it. Move the whole loader folder into your WinMac folder:

```
WinMac/
├── .winmac-root          (hidden file; the loader looks for this)
├── setup.sh
├── tools/
└── Leonida-Mod-Loader/
    └── Build Mod Loader.command
```

A downloaded ZIP may extract as `Leonida-Mod-Loader-main`; that name works too. The loader searches upwards from its own location for `.winmac-root`, so keep it inside the WinMac folder.

### 3. Build the app

> [!NOTE]
> **Why macOS warns you.** The build script is not notarized, which means Apple has not checked it. macOS therefore cannot tell you whether it is malware or not, and shows a warning when you first open it. The warning alone does not mean something was found, and it does not prove the file is safe. Read the script before running it, and only download it from a source you trust.

Double-click **Build Mod Loader.command**. It creates **Leonida Mod Loader.app** in the same folder.

- macOS may block a downloaded script because it is not notarized by Apple. After reading the script, open Terminal, type `bash ` (with a space), drag **Build Mod Loader.command** into the window and press Return.
- If macOS says a file **will damage your computer** or contains malware, stop and do not override it.
- If the app icon has a crossed-out circle, the app is incomplete or unsupported. Delete it, build again and read the error. It needs macOS 15 or newer on Apple Silicon.

### 4. Run the setup wizard

Open **Leonida Mod Loader.app**. The wizard appears on first launch, and you can re-run it from the sidebar.

1. **Welcome:** click **Continue**.
2. **Locate Your Game:** the loader reads the game location saved by WinMac.app. If it shows "Not set yet", click **Choose Game Executable or Folder…** and select the game's `.exe`. Pick the `.exe` rather than the folder, because **Launch Game** needs it.
3. **Environment Check:** **WinMac Checkout** and **Native Metal Launcher** should both be green. If not, see Troubleshooting.
4. **You're All Set:** click **Finish Setup**.

## Using the loader

1. On the **Mods** page, drop in a `.zip`, `.dll` or `.asi` file, or click **Add Mod…**.
2. Read the compatibility report before confirming the install.
3. Turn installed mods on or off in the list. Files go into a `mods` folder beside your game executable.
4. Click **Launch Game**.

Back up your saves before trying a new mod.

## Mod keys

The **Mods** page shows the keys for mods the loader recognizes. For any other mod, check its readme and type the key under its name so you have it to hand.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| WinMac Checkout is red | The loader folder must be inside the WinMac folder, which must contain `.winmac-root`. |
| Native Metal Launcher is red | `tools/macos/repro-native.sh` must exist in the WinMac folder. Update or reinstall WinMac. |
| "Select your game executable first" | Choose the `.exe` itself, not just its folder. |
| Game fails to start or shows a black screen | Read `bench-logs/mod-loader-last.log` in the WinMac folder, then disable all mods and try again. |
| Build fails | Confirm the Command Line Tools are installed and you are on Apple Silicon with macOS 15 or newer. |

## Project layout

```
Build Mod Loader.command   builds everything into one app
Resources/Info.plist       app metadata
Sources/App/               app entry point and main window
Sources/Core/              mod analysis, install, toggle and launch
Sources/SixM/              SixM live UI
Sources/Views/             setup wizard, supported mods, key settings
Sources/Radio/             radio feature (not included in the build)
```

The build script lists each source file. If you add a `.swift` file, add it to the script too.

## Credits and license

A mod loader for [WinMac](https://github.com/sahib453/WinMac), which is a separate project by sahib453 and its contributors. Written with AI assistance.

Licensed under GPL-3.0-or-later. See [LICENSE](LICENSE).

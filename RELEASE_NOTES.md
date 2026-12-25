# Leonida Mod Loader v2.1.1 (Black Screen Hotfix)

A fast hotfix for **v2.1** resolving the black screen caused by WinMac's experimental `WINMAC_HDR=1` BT.2020 PQ output path (`drawn=0` on every presented frame).

> **Source-only release zip:** Download the attached `.zip`, extract it into your WinMac folder, and run `Build Mod Loader.command` to compile `Leonida Mod Loader.app` natively on your Mac. The prebuilt `.app` bundle is intentionally not included.

---

## Fix
- **Forced safe SDR output by default** — `ModStore.swift` now forces `WINMAC_HDR=0` (and strips `WINMAC_HDR_MAX_NITS` / `WINMAC_HDR_PAPER_WHITE`) when launching unless the user explicitly sets `WINMAC_ALLOW_HDR=1`. This prevents WinMac's experimental HDR10 path from presenting black frames (`drawn=0`).
- **Includes everything from v2.1** — **Online** Region / Language / Location / Ping / Sort filtering + live TCP ping badges, **Save Editor / Save Presets / Backups**, **Disable F7 first-person keybind** WinMac patch, and in-game **`Homestead.luau`**.
- **Version bumped** to `2.1.1` (build `12`).

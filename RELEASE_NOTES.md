# Leonida Mod Loader v2.6.1 (Hotfix)

Emergency hotfix for **WinMac v0.1.20 (ABI 43)** compatibility, expanded skin/tattoo RGB pixel fix, and Homestead pause menu fix.

## Fixes

- **Fixed White Screen + Rainbow Beachball Deadlock (Metal / SIGUSR1)**: updated `apply-nui-patch.py` to mask `SIGUSR1` inside `metal-bridge.sh`'s `CT()` wrapper during Metal/malloc calls (`make_pipeline`, `submit`, `make_texture`, `make_graphics`, `make_buffer`, `present`, etc.), preventing Wine thread suspension from parking a thread while holding macOS's global malloc lock.
- **WinMac v0.1.20 (ABI 43) Patcher Support**: updated `apply-nui-patch.py` to support `release_batch` at unix call slot `32` (`ModOverlay = 33`, `ModNui = 34`), fixing the patcher dry-run failure on updated WinMac checkouts.
  - *If you see `the library has ABI 43 and the caller 42: rebuild both`:* rebuild `winmac.exe` and `target/metal` together (re-run Setup / rebuild in Leonida) so both match ABI 43.
- **Expanded Skin / Tattoo RGB Fix**: `perfFixSkinRgb` now also disables `WINMAC_NATIVE_F16`, `WINMAC_F16_HOST`, `WINMAC_F16_LEAN`, `WINMAC_FAST_FLUSH`, `WINMAC_FAST_MINMAX`, and `WINMAC_METAL_TEX_MIP_DROP` in addition to the existing fast-math flags.
- **Homestead Pause Menu Fix**: removed the dead `try_register_pause_row()` registration from bundled `Resources/homestead/Homestead.luau` that opened a blank native alert page. Open Homestead in free roam with **F12** (`fn + F12` on Mac) or **LB + D-Pad Down**.

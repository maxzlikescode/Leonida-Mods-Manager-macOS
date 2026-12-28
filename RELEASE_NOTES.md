# Leonida Mod Loader v2.6

A stability and launch-reliability update fixing silent WinMac.app setting overrides, defaulting modded launches cleanly to Rosetta 2, switching mod enable/disable strictly to `.disabled` file renames, hardening the WinMac patcher with mandatory dry-run + automatic backup/rollback, and moving verbose DLL tracing behind a Diagnostics toggle.

## Highlights

### Launch Reliability & WinMac.app Settings Fidelity
- **Explicit Rosetta 2 Default for Mods**: `perfWineRuntime` now defaults to Rosetta 2, and even **Inherit WinMac.app** keeps modded launches on Rosetta 2 so a user's vanilla Native ARM64 setting never silently breaks mods. Native ARM64 options are clearly labeled **Experimental ARM64 · CrossArch** and **Experimental ARM64 · FEX** with a pre-flight warning when enabled alongside Rosetta-flagged mods.
- **No Silent Overrides of WinMac.app Settings**:
  - `16 GB Memory Preset` (`WINMAC_SET=16gb`) now defaults to off and only overrides WinMac.app when explicitly turned on in Leonida.
  - Untouched/disabled experimental patch toggles stay unset (`nil`) instead of forcing `"0"`.
  - Fixed `perfUpscaler` ordering so `fsr4-*` selections properly translate to `WINMAC_FIDELITYFX_METALFX=temporal`, `WINMAC_FSR4=412`, and `WINMAC_FSR4_MODE=<mode>` instead of being overwritten raw.
- **Diagnostics Toggle for `WINEDEBUG=+loaddll`**: normal launches no longer force verbose DLL load tracing; added **Launch with Diagnostics** (off by default) under **Performance → Audio & Stability**.

### Mod State & Patcher Safety
- **`.disabled` Renames as Single Source of Truth**: mod enable/disable now reads and writes strictly via `*.dll.disabled` / `*.asi.disabled` renames in `mods/` and `mods/plugins/`. Removed `loadorder.txt` reading/writing and `WINMAC_MODS_LOADORDER` export so there is no conflicting state after crashes.
- **Dry-Run Pre-Flight + Automatic Backup & Rollback**: `apply-nui-patch.py` now runs a full dry-run anchor validation before touching any file, backs up untouched originals to `.leonida-patch-backup/`, rolls back automatically on failure, and supports `--rollback`.
- **Streaming Cache Check in `publish.rs`**: included the streaming comparison patch in `apply-nui-patch.py` to avoid loading full image copies into memory during `holds()`.

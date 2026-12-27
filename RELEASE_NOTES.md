# Leonida Mod Loader v2.4

A focused update adding 7 new opt-in RAM pressure & staging-heap switches for dense areas alongside two visual compatibility toggles for skin/makeup pixel corruption and post-cutscene black flickers.

## Highlights

### New Opt-In Memory Patches (Performance → Patches)
All new patches start **disabled by default** and are intended for use with a rebuilt WinMac binary/bridge (pending upstream WinMac PR):
- **Separate Staging Buffer Heaps** (`WINMAC_SPLIT_BUF_HEAPS=1`): isolates transient staging and arena buffers in dedicated 32 MiB heaps so lone long-lived small buffers cannot pin burst slabs.
- **Bounded Shader IR Cache** (`WINMAC_IR_CACHE_CAP=1`): caps the in-memory Metal shader IR cache at 128 LRU entries and reloads rare misses from the on-disk `.ir` cache.
- **Faster Staging Pool Drain** (`WINMAC_PRESSURE_POOL_TRIM=1`): trims idle upload, read-back, and rect-arena pools sooner under governor pressure.
- **Shrink Idle Typed View Maps** (`WINMAC_SHADOW_PRESSURE_SWEEP=1`): releases unshown shadow typed views sooner under pressure and shrinks oversized view lookup tables after eviction.
- **Pressure-Scaled Cold Eviction** (`WINMAC_PRESSURE_EVICT=1`): raises per-pass eviction limits for unused cold textures and unexposed wraps when memory is heavily over target.
- **Faster Dead Target Release** (`WINMAC_RT_PRESSURE_EVICT=1`): releases confirmed reset-orphan render targets sooner under pressure.
- **Faster Empty Arena Step Reap** (`WINMAC_PAGER_PRESSURE_REAP=1`): returns empty 32 MiB pager steps after 750 ms instead of 2 s while over target.

### Visual Compatibility Toggles (Performance → Graphics & Performance Settings)
- **Fix Random RGB Skin / Makeup Pixels**: disables relaxed fast-math shader flags (`WINMAC_DXIL_FAST_MATH=0`, `WINMAC_FAST_LEGACY_MUL=0`, `WINMAC_FAST_MATH=0`) and enables `WINMAC_METALFX_TEMPORAL_CLAMP=1`.
- **Fix Random Black Flickers**: disables aggressive post-scene render-target eviction (`WINMAC_METAL_TARGET_EVICT_ANY=0`) and enables `WINMAC_WAIT_FOR_CULL=1`.

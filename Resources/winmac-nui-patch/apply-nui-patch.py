#!/usr/bin/env python3
"""Idempotently installs WinMac bridge, mod-filtering, pause-menu, and F7 patches.

Supports both WinMac v0.1.18+ (which includes `memory_writable` at call slot 31)
and older checkouts (without `memory_writable`).

RULE: Never bundle, download, or redistribute Apple's Game Porting Toolkit (GPTK /
D3DMetal). Users always supply their own local copy from Apple Developer.
"""
import argparse
import os
import shutil
import sys
import tempfile
from pathlib import Path


def atomic_write(path: Path, text: str) -> None:
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as f:
            f.write(text)
        os.replace(tmp_name, path)
    except Exception:
        try:
            os.unlink(tmp_name)
        except OSError:
            pass
        raise


def replace_any_once(path: Path, variants: list[tuple[str, str]], sentinel: str, *, dry_run: bool = False) -> bool:
    """Replaces the first matching anchor variant in `path` if `sentinel` is absent.

    Returns True if modified (or would modify in dry-run), False if already applied.
    Raises RuntimeError with actionable details if none of the anchors match.
    """
    if not path.is_file():
        raise RuntimeError(f"Expected file not found: {path}")
    raw = path.read_text(encoding="utf-8")
    eol = "\r\n" if "\r\n" in raw else "\n"
    text = raw.replace("\r\n", "\n")
    if sentinel in text:
        return False
    for old, new in variants:
        if old in text:
            updated = text.replace(old, new, 1)
            if not dry_run:
                atomic_write(path, updated.replace("\n", eol))
            return True
    raise RuntimeError(f"Could not find compatible patch anchor for '{sentinel}' in {path.name} ({path})")


MOD_FILTER_HELPER = '''
fn skip_list_from_env() -> (bool, HashSet<String>) {
    let mut all = false;
    let mut names = HashSet::new();
    if let Ok(raw) = std::env::var("WINMAC_MODS_SKIP") {
        for item in raw.split(',') {
            let trimmed = item.trim().to_ascii_lowercase();
            if trimmed == "*" || trimmed == "all" {
                all = true;
            } else if !trimmed.is_empty() {
                names.insert(trimmed);
            }
        }
    }
    (all, names)
}

fn online_only_from_env() -> bool {
    std::env::var("WINMAC_MODS_ONLINE_ONLY")
        .is_ok_and(|v| matches!(v.trim().to_ascii_lowercase().as_str(), "1" | "on" | "true"))
}

fn is_online_allowed(name_lower: &str) -> bool {
    name_lower == "sixm.dll" || name_lower == "sixm_host.dll"
}

fn disabled_in_loadorder(dir: &Path) -> HashSet<String> {
    let mut out = HashSet::new();
    let Ok(text) = std::fs::read_to_string(dir.join("loadorder.txt")) else {
        return out;
    };
    for raw in text.lines() {
        let trimmed = raw.trim();
        if let Some(rest) = trimmed.strip_prefix('-').or_else(|| trimmed.strip_prefix('!')) {
            let name = rest.trim().to_ascii_lowercase();
            if !name.is_empty() {
                out.insert(name);
            }
        }
    }
    out
}

fn should_skip_mod(path: &Path, skip_all: bool, skip_names: &HashSet<String>, online_only: bool, disabled: &HashSet<String>) -> bool {
    let Some(name) = path.file_name().map(|n| n.to_string_lossy().to_ascii_lowercase()) else {
        return true;
    };
    if name.ends_with(".disabled") {
        return true;
    }
    if online_only && !is_online_allowed(&name) {
        return true;
    }
    if skip_all || skip_names.contains(&name) || disabled.contains("*") || disabled.contains("all") || disabled.contains(&name) {
        return true;
    }
    false
}
'''


def patch_bridge_and_nui(root: Path, here: Path, features: set[str], dry_run: bool, changed: list[str]) -> None:
    mb = root / "tools/macos/metal-bridge.sh"
    bridge_rs = root / "crates/winmac-gpu/src/metal/bridge.rs"
    lib_rs = root / "crates/winmac-gpu/src/lib.rs"
    metal_mod_rs = root / "crates/winmac-gpu/src/metal/mod.rs"
    main_rs = root / "apps/winmac/src/main.rs"
    mods_rs = root / "apps/winmac/src/mods.rs"

    # 1. Copy standalone bridge / stage / interceptor files.
    copies = [
        ("metal-bridge-mod.sh", "tools/macos/metal-bridge-mod.sh"),
        ("nui_stage.rs", "crates/winmac-gpu/src/nui_stage.rs"),
        ("mod_bridge.rs", "crates/winmac-gpu/src/mod_bridge.rs"),
    ]
    if "nui" in features:
        copies.append(("nui.rs", "apps/winmac/src/nui.rs"))
    for src, dst in copies:
        src_path = here / src
        if not src_path.is_file():
            raise RuntimeError(f"Bundled patch source missing: {src_path}")
        target = root / dst
        if not dry_run:
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src_path, target)
        changed.append(dst)

    # 2. Patch tools/macos/metal-bridge.sh (WebKit import, cursor guard, unix call entries, linkage).
    if replace_any_once(
        mb,
        [("#import <AppKit/AppKit.h>", "#import <AppKit/AppKit.h>\n#import <WebKit/WebKit.h>")],
        "<WebKit/WebKit.h>",
        dry_run=dry_run,
    ):
        changed.append("tools/macos/metal-bridge.sh (WebKit import)")

    if replace_any_once(
        mb,
        [(
            "static void set_mouse_captured_main(int on)\n{\n    if (on && !mouse_captured) {",
            (
                "static _Atomic uint32_t mod_focus_mask;\n"
                "static _Atomic uint32_t mod_nui_focus_bits;\n\n"
                "static inline int mod_nui_wants_cursor_now(void)\n"
                "{\n"
                "    return ((atomic_load_explicit(&mod_focus_mask, memory_order_acquire) & 6u) != 0)\n"
                "        || (atomic_load_explicit(&mod_nui_focus_bits, memory_order_acquire) != 0);\n"
                "}\n\n"
                "static void set_mouse_captured_main(int on)\n{\n"
                "    if (on && mod_nui_wants_cursor_now()) {\n"
                "        on = 0;\n"
                "    }\n"
                "    if (on && !mouse_captured) {"
            ),
        )],
        "mod_nui_wants_cursor_now",
        dry_run=dry_run,
    ):
        changed.append("tools/macos/metal-bridge.sh (cursor guard)")

    if replace_any_once(
        mb,
        [(
            "        if (type == NSEventTypeLeftMouseDown) {\n            if (mouse_captured) {",
            (
                "        if (type == NSEventTypeLeftMouseDown) {\n"
                "            if (mod_nui_wants_cursor_now()) {\n"
                "                if (mouse_captured) set_mouse_captured_main(0);\n"
                "                return event;\n"
                "            }\n"
                "            if (mouse_captured) {"
            ),
        )],
        "if (mod_nui_wants_cursor_now()) {\n                if (mouse_captured)",
        dry_run=dry_run,
    ):
        changed.append("tools/macos/metal-bridge.sh (mouse click guard)")

    if replace_any_once(
        mb,
        [(
            '__attribute__((visibility("default"))) const void *__wine_unix_call_funcs[] = {',
            'OBJC\nsh "$(dirname "$0")/metal-bridge-mod.sh" >> "$bridge_src"\ncat <<\'OBJC\' >> "$bridge_src"\n__attribute__((visibility("default"))) const void *__wine_unix_call_funcs[] = {',
        )],
        "metal-bridge-mod.sh",
        dry_run=dry_run,
    ):
        changed.append("tools/macos/metal-bridge.sh (include mod bridge)")

    # Support WinMac ABI 43 (release_batch at 32), v0.1.18+ (memory_writable at 31), and older checkouts.
    if replace_any_once(
        mb,
        [
            (
                "    host_memory,\n    hdr_display,\n    memory_writable,\n    release_batch,\n    alias_named,\n};",
                "    host_memory,\n    hdr_display,\n    memory_writable,\n    release_batch,\n    alias_named,\n    mod_overlay_call,\n    mod_nui_call,\n};",
            ),
            (
                "    host_memory,\n    hdr_display,\n    memory_writable,\n    release_batch,\n};",
                "    host_memory,\n    hdr_display,\n    memory_writable,\n    release_batch,\n    mod_overlay_call,\n    mod_nui_call,\n};",
            ),
            (
                "    host_memory,\n    hdr_display,\n    memory_writable,\n};",
                "    host_memory,\n    hdr_display,\n    memory_writable,\n    mod_overlay_call,\n    mod_nui_call,\n};",
            ),
            (
                "    host_memory,\n    hdr_display,\n};",
                "    host_memory,\n    hdr_display,\n    mod_overlay_call,\n    mod_nui_call,\n};",
            ),
        ],
        "mod_nui_call,",
        dry_run=dry_run,
    ):
        changed.append("tools/macos/metal-bridge.sh (unix call table)")

    if replace_any_once(
        mb,
        [(
            "#define CT(i, fn) static NTSTATUS fn##_ct(void *p) { int lg = call_log_on(); if (!ct_on() && !lg && !(i == 5 && pace_on())) return fn(p); u64 t = now_ns(); NTSTATUS r = fn(p); \\\n"
            "    u64 d = now_ns() - t; if (ct_on()) ct_note(i, d); if (i == 5 && pace_on()) pace_note(&pace_release, d); \\\n"
            "    if (lg && i != 8 && d >= 5000000ull) fprintf(stderr, \"winmac_metal: call %d %.2f %.2f %u\\n\", i, d / 1e6, tl_now() * 1e3, pthread_mach_thread_np(pthread_self())); \\\n"
            "    return r; }",
            "#define CT(i, fn) static NTSTATUS fn##_ct(void *p) { \\\n"
            "    sigset_t _old_sig = 0, _blk_sig; int _masked = 0; \\\n"
            "    if ((i) == 6 || (i) == 12 || (i) == 9 || (i) == 16 || (i) == 7 || (i) == 2 || (i) == 3 || (i) == 4 || (i) == 5) { \\\n"
            "        sigemptyset(&_blk_sig); sigaddset(&_blk_sig, SIGUSR1); \\\n"
            "        _masked = (pthread_sigmask(SIG_BLOCK, &_blk_sig, &_old_sig) == 0); \\\n"
            "    } \\\n"
            "    int lg = call_log_on(); \\\n"
            "    if (!ct_on() && !lg && !(i == 5 && pace_on())) { \\\n"
            "        NTSTATUS _r = fn(p); \\\n"
            "        if (_masked) pthread_sigmask(SIG_SETMASK, &_old_sig, NULL); \\\n"
            "        return _r; \\\n"
            "    } \\\n"
            "    u64 t = now_ns(); NTSTATUS r = fn(p); \\\n"
            "    if (_masked) pthread_sigmask(SIG_SETMASK, &_old_sig, NULL); \\\n"
            "    u64 d = now_ns() - t; if (ct_on()) ct_note(i, d); if (i == 5 && pace_on()) pace_note(&pace_release, d); \\\n"
            "    if (lg && i != 8 && d >= 5000000ull) fprintf(stderr, \"winmac_metal: call %d %.2f %.2f %u\\n\", i, d / 1e6, tl_now() * 1e3, pthread_mach_thread_np(pthread_self())); \\\n"
            "    return r; }",
        )],
        "sigaddset(&_blk_sig, SIGUSR1)",
        dry_run=dry_run,
    ):
        changed.append("tools/macos/metal-bridge.sh (SIGUSR1 malloc deadlock guard)")

    # Add -framework WebKit on every AppKit link line (both x86_64 .so and arm64 .dylib).
    mb_raw = mb.read_text(encoding="utf-8")
    mb_lines = mb_raw.splitlines(keepends=True)
    webkit_updated = False
    for idx, line in enumerate(mb_lines):
        if "-framework Foundation -framework AppKit" in line and "-framework WebKit" not in line:
            mb_lines[idx] = line.replace(
                "-framework Foundation -framework AppKit",
                "-framework Foundation -framework AppKit -framework WebKit",
            )
            webkit_updated = True
    if webkit_updated:
        if not dry_run:
            atomic_write(mb, "".join(mb_lines))
        changed.append("tools/macos/metal-bridge.sh (-framework WebKit)")
    elif "-framework WebKit" not in mb_raw:
        raise RuntimeError(f"Could not find AppKit link flag in {mb}")

    # 3. Export mod_bridge and nui_stage in crates/winmac-gpu/src/lib.rs.
    if replace_any_once(
        lib_rs,
        [
            ("pub mod frame_budget;", "pub mod frame_budget;\npub mod mod_bridge;\npub mod nui_stage;"),
            ("pub mod advisor;", "pub mod advisor;\npub mod mod_bridge;\npub mod nui_stage;"),
        ],
        "pub mod nui_stage;",
        dry_run=dry_run,
    ):
        changed.append("crates/winmac-gpu/src/lib.rs")

    # 4. Add ModOverlay / ModNui call slots matching the exact call table slot numbers.
    shared_consts = (
        "pub(crate) const MOD_OV_ACT_SUBMIT: u64 = 0;\n"
        "pub(crate) const MOD_OV_ACT_SET_VISIBLE: u64 = 1;\n"
        "pub(crate) const MOD_OV_ACT_CLEAR: u64 = 2;\n"
        "pub(crate) const MOD_OV_ACT_SET_FOCUS: u64 = 3;\n"
        "pub(crate) const MOD_OV_ACT_POLL_INPUT: u64 = 4;\n\n"
        "pub(crate) const MOD_NUI_ACT_SET_ROOT: u64 = 0;\n"
        "pub(crate) const MOD_NUI_ACT_LOAD_URL: u64 = 1;\n"
        "pub(crate) const MOD_NUI_ACT_LOAD_HTML: u64 = 2;\n"
        "pub(crate) const MOD_NUI_ACT_SET_VISIBLE: u64 = 3;\n"
        "pub(crate) const MOD_NUI_ACT_SET_INTERACTIVE: u64 = 4;\n"
        "pub(crate) const MOD_NUI_ACT_EVAL_JS: u64 = 5;\n"
        "pub(crate) const MOD_NUI_ACT_POLL_MESSAGE: u64 = 6;\n"
        "pub(crate) const MOD_NUI_ACT_DESTROY: u64 = 7;\n"
        "pub(crate) const MOD_NUI_ACT_SITE_BEGIN: u64 = 8;\n"
        "pub(crate) const MOD_NUI_ACT_SITE_PUT_FILE: u64 = 9;\n"
        "pub(crate) const MOD_NUI_ACT_SITE_REMOVE: u64 = 10;\n"
        "pub(crate) const MOD_NUI_ACT_STAGE_START: u64 = 11;\n"
        "pub(crate) const MOD_NUI_ACT_SET_FOCUS: u64 = 12;\n\n"
        "pub(crate) const MOD_NUI_FOCUS_CURSOR: u64 = 1;\n"
        "pub(crate) const MOD_NUI_FOCUS_KEYBOARD: u64 = 2;\n\n"
        "#[repr(C)]\n#[derive(Default, Clone, Copy, Debug)]\n"
        "pub(crate) struct ModOverlayArgs {\n"
        "    pub(crate) action: u64, pub(crate) pixels: u64, pub(crate) tex_w: u64, pub(crate) tex_h: u64,\n"
        "    pub(crate) x: u64, pub(crate) y: u64, pub(crate) w: u64, pub(crate) h: u64,\n"
        "    pub(crate) stride: u64, pub(crate) flags: u64,\n"
        "    pub(crate) cursor_x: f64, pub(crate) cursor_y: f64, pub(crate) cursor_nx: f64, pub(crate) cursor_ny: f64,\n"
        "    pub(crate) scroll_x: f64, pub(crate) scroll_y: f64,\n"
        "    pub(crate) buttons: u64, pub(crate) modifiers: u64, pub(crate) vp_w: u64, pub(crate) vp_h: u64,\n"
        "    pub(crate) focus_mask: u64, pub(crate) ok: u64,\n"
        "}\n\n"
        "#[repr(C)]\n#[derive(Default, Clone, Copy, Debug)]\n"
        "pub(crate) struct ModNuiArgs {\n"
        "    pub(crate) action: u64, pub(crate) ptr: u64, pub(crate) len: u64, pub(crate) ptr2: u64,\n"
        "    pub(crate) len2: u64, pub(crate) flags: u64, pub(crate) out_len: u64, pub(crate) ok: u64,\n"
        "}"
    )
    if replace_any_once(
        bridge_rs,
        [
            (
                "    HostMemory = 29,\n    HdrDisplay = 30,\n    MemoryWritable = 31,\n    ReleaseBatch = 32,\n    AliasNamed = 33,\n}",
                "    HostMemory = 29,\n    HdrDisplay = 30,\n    MemoryWritable = 31,\n    ReleaseBatch = 32,\n    AliasNamed = 33,\n    ModOverlay = 34,\n    ModNui = 35,\n}\n\n" + shared_consts,
            ),
            (
                "    HostMemory = 29,\n    HdrDisplay = 30,\n    MemoryWritable = 31,\n    ReleaseBatch = 32,\n}",
                "    HostMemory = 29,\n    HdrDisplay = 30,\n    MemoryWritable = 31,\n    ReleaseBatch = 32,\n    ModOverlay = 33,\n    ModNui = 34,\n}\n\n" + shared_consts,
            ),
            (
                "    HostMemory = 29,\n    HdrDisplay = 30,\n    MemoryWritable = 31,\n}",
                "    HostMemory = 29,\n    HdrDisplay = 30,\n    MemoryWritable = 31,\n    ModOverlay = 32,\n    ModNui = 33,\n}\n\n" + shared_consts,
            ),
            (
                "    HostMemory = 29,\n    HdrDisplay = 30,\n}",
                "    HostMemory = 29,\n    HdrDisplay = 30,\n    ModOverlay = 31,\n    ModNui = 32,\n}\n\n" + shared_consts,
            ),
        ],
        "ModNui =",
        dry_run=dry_run,
    ):
        changed.append("crates/winmac-gpu/src/metal/bridge.rs")

    # 5. Expose Metal::mod_overlay / Metal::mod_nui in crates/winmac-gpu/src/metal/mod.rs.
    if replace_any_once(
        metal_mod_rs,
        [("fn metal() -> Option<&'static Metal> {", "pub(crate) fn metal() -> Option<&'static Metal> {")],
        "pub(crate) fn metal()",
        dry_run=dry_run,
    ):
        changed.append("crates/winmac-gpu/src/metal/mod.rs (pub metal)")

    if replace_any_once(
        metal_mod_rs,
        [(
            "pub(crate) fn hdr_display() -> Option<DisplayArgs> {",
            (
                "#[cfg(windows)]\npub(crate) fn layer_hwnd() -> isize { 0 }\n\n"
                "#[cfg(windows)]\nimpl Metal {\n"
                "    pub(crate) fn mod_overlay(&self, mut args: bridge::ModOverlayArgs) -> bridge::ModOverlayArgs {\n"
                "        unsafe { self.bridge.call(Call::ModOverlay, &mut args) };\n"
                "        args\n"
                "    }\n"
                "    pub(crate) fn mod_nui(&self, mut args: bridge::ModNuiArgs) -> bridge::ModNuiArgs {\n"
                "        unsafe { self.bridge.call(Call::ModNui, &mut args) };\n"
                "        args\n"
                "    }\n"
                "}\n\n"
                "pub(crate) fn hdr_display() -> Option<DisplayArgs> {"
            ),
        )],
        "fn mod_nui(",
        dry_run=dry_run,
    ):
        changed.append("crates/winmac-gpu/src/metal/mod.rs (mod_nui)")

    # 6. Register mod nui in apps/winmac/src/main.rs.
    if "nui" in features:
        if replace_any_once(
            main_rs,
            [("mod mods;", "mod mods;\n#[cfg(windows)]\nmod nui;")],
            "mod nui;",
            dry_run=dry_run,
        ):
            changed.append("apps/winmac/src/main.rs")

        # 7. Hook sixm.dll and copied sixm-*.dll modules in apps/winmac/src/mods.rs.
        if replace_any_once(
            mods_rs,
            [(
                "#[cfg(windows)]\nfn load_library(path: &Path) -> Result<(), u32> {",
                (
                    "#[cfg(windows)]\nfn start_sixm_copy_watcher() {\n"
                    "    use std::collections::HashSet;\n"
                    "    use std::ffi::c_void;\n"
                    "    use std::time::{Duration, Instant};\n"
                    "    #[repr(C)]\n    struct ModuleEntry32W {\n"
                    "        dw_size: u32, th32_module_id: u32, th32_process_id: u32, glblcnt_usage: u32, proccnt_usage: u32,\n"
                    "        mod_base_addr: *mut u8, mod_base_size: u32, h_module: *mut c_void, sz_module: [u16; 256], sz_exe_path: [u16; 260],\n"
                    "    }\n"
                    "    const TH32CS_SNAPMODULE: u32 = 0x0000_0008;\n"
                    "    const TH32CS_SNAPMODULE32: u32 = 0x0000_0010;\n"
                    "    const INVALID_HANDLE: *mut c_void = (-1isize) as *mut c_void;\n"
                    "    #[link(name = \"kernel32\")]\n    unsafe extern \"system\" {\n"
                    "        fn GetCurrentProcessId() -> u32;\n"
                    "        fn CreateToolhelp32Snapshot(flags: u32, pid: u32) -> *mut c_void;\n"
                    "        fn Module32FirstW(snap: *mut c_void, entry: *mut ModuleEntry32W) -> i32;\n"
                    "        fn Module32NextW(snap: *mut c_void, entry: *mut ModuleEntry32W) -> i32;\n"
                    "        fn CloseHandle(handle: *mut c_void) -> i32;\n"
                    "    }\n"
                    "    std::thread::spawn(|| {\n"
                    "        let mut seen: HashSet<usize> = HashSet::new();\n"
                    "        let deadline = Instant::now() + Duration::from_secs(180);\n"
                    "        let pid = unsafe { GetCurrentProcessId() };\n"
                    "        while Instant::now() < deadline {\n"
                    "            let snap = unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPMODULE | TH32CS_SNAPMODULE32, pid) };\n"
                    "            if snap != INVALID_HANDLE && !snap.is_null() {\n"
                    "                let mut entry: ModuleEntry32W = unsafe { std::mem::zeroed() };\n"
                    "                entry.dw_size = std::mem::size_of::<ModuleEntry32W>() as u32;\n"
                    "                let mut ok = unsafe { Module32FirstW(snap, &mut entry) };\n"
                    "                while ok != 0 {\n"
                    "                    let len = entry.sz_module.iter().position(|&c| c == 0).unwrap_or(entry.sz_module.len());\n"
                    "                    let name = String::from_utf16_lossy(&entry.sz_module[..len]).to_ascii_lowercase();\n"
                    "                    let base = entry.h_module as usize;\n"
                    "                    if base != 0 && name.starts_with(\"sixm\") && !name.contains(\"host\") && name.ends_with(\".dll\") && seen.insert(base) {\n"
                    "                        let hooked = crate::nui::install_iat_hooks(entry.h_module);\n"
                    "                        tracing::info!(module = %name, base = format_args!(\"{base:#x}\"), hooked, \"mods: NUI IAT hooks installed on sixm copy\");\n"
                    "                    }\n"
                    "                    ok = unsafe { Module32NextW(snap, &mut entry) };\n"
                    "                }\n"
                    "                unsafe { CloseHandle(snap); }\n"
                    "            }\n"
                    "            std::thread::sleep(Duration::from_millis(100));\n"
                    "        }\n"
                    "    });\n"
                    "}\n\n"
                    "#[cfg(windows)]\nfn load_library(path: &Path) -> Result<(), u32> {"
                ),
            )],
            "start_sixm_copy_watcher",
            dry_run=dry_run,
        ):
            changed.append("apps/winmac/src/mods.rs (sixm watcher)")

        if replace_any_once(
            mods_rs,
            [(
                "    } else {\n        Ok(())\n    }",
                (
                    "    } else {\n"
                    "        if path.file_name().is_some_and(|n| n.eq_ignore_ascii_case(\"sixm.dll\")) {\n"
                    "            let hooked = crate::nui::install_iat_hooks(handle);\n"
                    "            tracing::info!(path = %path.display(), hooked, \"mods: NUI IAT hooks installed\");\n"
                    "        }\n"
                    "        if path.file_name().is_some_and(|n| n.eq_ignore_ascii_case(\"sixm_host.dll\")) {\n"
                    "            start_sixm_copy_watcher();\n"
                    "        }\n"
                    "        Ok(())\n"
                    "    }"
                ),
            )],
            "crate::nui::install_iat_hooks(handle)",
            dry_run=dry_run,
        ):
            changed.append("apps/winmac/src/mods.rs (sixm IAT hooks)")

    # 8. Guard mouse look polling while NUI wants cursor.
    gi = root / "crates/winmac-hle/src/modules/gameinput.rs"
    if gi.is_file():
        if replace_any_once(
            gi,
            [(
                "            if !Self::enabled() {\n                return PadState::default();\n            }\n            // Prefer native macOS AppKit relative mouse deltas",
                (
                    "            if !Self::enabled() {\n"
                    "                return PadState::default();\n"
                    "            }\n"
                    "            if winmac_gpu::mod_bridge::suppresses_mouse() {\n"
                    "                self.wheel = 0;\n"
                    "                self.last_wheel = 0;\n"
                    "                MOUSE_HELD.store(0, Ordering::Relaxed);\n"
                    "                self.reset_velocity();\n"
                    "                crate::modules::title_controls::drop_motion();\n"
                    "                return PadState::default();\n"
                    "            }\n"
                    "            // Prefer native macOS AppKit relative mouse deltas"
                ),
            )],
            "winmac_gpu::mod_bridge::suppresses_mouse()",
            dry_run=dry_run,
        ):
            changed.append("crates/winmac-hle/src/modules/gameinput.rs (mouse guard)")


def patch_mod_filter(root: Path, dry_run: bool, changed: list[str]) -> None:
    mods_rs = root / "apps/winmac/src/mods.rs"
    if replace_any_once(
        mods_rs,
        [("pub fn load_mods() {", MOD_FILTER_HELPER + "\npub fn load_mods() {")],
        "fn should_skip_mod(",
        dry_run=dry_run,
    ):
        changed.append("apps/winmac/src/mods.rs (mod filter helpers)")

    if replace_any_once(
        mods_rs,
        [
            (
                "    let folders: Vec<Vec<PathBuf>> = dirs.iter().filter_map(|dir| discover_dir(dir)).collect();",
                "    let (skip_all, skip_names) = skip_list_from_env();\n"
                "    let online_only = online_only_from_env();\n"
                "    let folders: Vec<Vec<PathBuf>> = dirs\n"
                "        .iter()\n"
                "        .filter_map(|dir| {\n"
                "            let disabled = disabled_in_loadorder(dir);\n"
                "            let mut files = discover_dir(dir)?;\n"
                "            files.retain(|path| {\n"
                "                if should_skip_mod(path, skip_all, &skip_names, online_only, &disabled) {\n"
                "                    tracing::info!(path = %path.display(), online_only, \"mods: skipped by filter\");\n"
                "                    false\n"
                "                } else {\n"
                "                    true\n"
                "                }\n"
                "            });\n"
                "            Some(files)\n"
                "        })\n"
                "        .collect();",
            ),
            (
                "    let folders: Vec<Vec<PathBuf>> = dirs\n"
                "        .iter()\n"
                "        .filter_map(|dir| {\n"
                "            let entries = std::fs::read_dir(dir).ok()?;\n"
                "            let mut files = Vec::new();\n"
                "            for entry in entries.flatten() {\n"
                "                let path = entry.path();\n"
                "                if path.is_file() && (has_ext(&path, \"dll\") || has_ext(&path, \"asi\")) {\n"
                "                    files.push(path);\n"
                "                }\n"
                "            }\n"
                "            Some(files)\n"
                "        })\n"
                "        .collect();",
                "    let (skip_all, skip_names) = skip_list_from_env();\n"
                "    let online_only = online_only_from_env();\n"
                "    let folders: Vec<Vec<PathBuf>> = dirs\n"
                "        .iter()\n"
                "        .filter_map(|dir| {\n"
                "            let disabled = disabled_in_loadorder(dir);\n"
                "            let entries = std::fs::read_dir(dir).ok()?;\n"
                "            let mut files = Vec::new();\n"
                "            for entry in entries.flatten() {\n"
                "                let path = entry.path();\n"
                "                if path.is_file() && (has_ext(&path, \"dll\") || has_ext(&path, \"asi\")) {\n"
                "                    if should_skip_mod(&path, skip_all, &skip_names, online_only, &disabled) {\n"
                "                        tracing::info!(path = %path.display(), online_only, \"mods: skipped by filter\");\n"
                "                        continue;\n"
                "                    }\n"
                "                    files.push(path);\n"
                "                }\n"
                "            }\n"
                "            Some(files)\n"
                "        })\n"
                "        .collect();",
            ),
        ],
        "let (skip_all, skip_names) = skip_list_from_env();",
        dry_run=dry_run,
    ):
        changed.append("apps/winmac/src/mods.rs (WINMAC_MODS_SKIP / WINMAC_MODS_ONLINE_ONLY)")


def patch_no_f7_fp(root: Path, dry_run: bool, changed: list[str]) -> None:
    gi = root / "crates/winmac-hle/src/modules/gameinput.rs"
    if not gi.is_file():
        raise RuntimeError(f"Expected file not found: {gi}")
    if replace_any_once(
        gi,
        [(
            "            // F7 (VK_F7 = 0x76) toggles first-person camera view on press.\n"
            "            static F7_HELD: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);\n"
            "            let f7 = keys.iter().any(|k| k.virtual_key == 0x76);\n"
            "            if f7 && !F7_HELD.swap(true, std::sync::atomic::Ordering::AcqRel) {\n"
            "                crate::settings::toggle_first_person();\n"
            "            } else if !f7 {\n"
            "                F7_HELD.store(false, std::sync::atomic::Ordering::Release);\n"
            "            }\n"
            "            if f7 {\n"
            "                keys.retain(|k| k.virtual_key != 0x76);\n"
            "            }",
            (
                "            // F7 (VK_F7 = 0x76) toggles first-person camera view on press, unless disabled\n"
                "            // (WINMAC_NO_F7_FP=1) so mods like Kerosene or scripts can use F7.\n"
                "            static F7_DISABLED: std::sync::OnceLock<bool> = std::sync::OnceLock::new();\n"
                "            let f7_off = *F7_DISABLED.get_or_init(|| {\n"
                "                std::env::var(\"WINMAC_NO_F7_FP\").is_ok_and(|v| v == \"1\" || v.eq_ignore_ascii_case(\"true\"))\n"
                "            });\n"
                "            if !f7_off {\n"
                "                static F7_HELD: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);\n"
                "                let f7 = keys.iter().any(|k| k.virtual_key == 0x76);\n"
                "                if f7 && !F7_HELD.swap(true, std::sync::atomic::Ordering::AcqRel) {\n"
                "                    crate::settings::toggle_first_person();\n"
                "                } else if !f7 {\n"
                "                    F7_HELD.store(false, std::sync::atomic::Ordering::Release);\n"
                "                }\n"
                "                if f7 {\n"
                "                    keys.retain(|k| k.virtual_key != 0x76);\n"
                "                }\n"
                "            }"
            ),
        )],
        "WINMAC_NO_F7_FP",
        dry_run=dry_run,
    ):
        changed.append("crates/winmac-hle/src/modules/gameinput.rs (WINMAC_NO_F7_FP)")


def patch_ghost_pe_wipe(root: Path, dry_run: bool, changed: list[str]) -> None:
    run_rs = root / "apps/winmac/src/run.rs"
    if not run_rs.is_file():
        return
    if replace_any_once(
        run_rs,
        [(
            "    let original = patching.is_some().then_some(original);",
            (
                "    let mut original = original;\n"
                "    let original = if patching.is_some() {\n"
                "        Some(original)\n"
                "    } else {\n"
                "        let wipe = original.len().min(4096);\n"
                "        original[..wipe].fill(0);\n"
                "        drop(original);\n"
                "        None\n"
                "    };"
            ),
        )],
        "let wipe = original.len().min(4096);",
        dry_run=dry_run,
    ):
        changed.append("apps/winmac/src/run.rs (wipe original PE header)")
    if replace_any_once(
        run_rs,
        [(
            (
                "    let image = winmac_loader::load(&prepared, &images)?;\n"
                "    // Mapped: the patched bytes (the exe's size, 114 MB) are not needed.\n"
                "    drop(prepared);"
            ),
            (
                "    let image = winmac_loader::load(&prepared, &images)?;\n"
                "    // Mapped: wipe the DOS/PE header before freeing so VirtualQuery scanners\n"
                "    // (e.g. mod loaders) cannot match a retained heap page instead of the\n"
                "    // real mapped image.\n"
                "    let mut prepared = prepared;\n"
                "    let wipe = prepared.bytes.len().min(4096);\n"
                "    prepared.bytes[..wipe].fill(0);\n"
                "    drop(prepared);"
            ),
        )],
        "wipe the DOS/PE header before freeing",
        dry_run=dry_run,
    ):
        changed.append("apps/winmac/src/run.rs (wipe prepared PE header)")
    if replace_any_once(
        run_rs,
        [(
            (
                "    if let (Some(which), Some(original)) = (patching, original) {\n"
                "        let wanted = winmac_loader::masked::wanted_from(Some(&which));\n"
                "        let n =\n"
                "            winmac_loader::masked::patch(image.base() as u64, image.info(), &original, &wanted);\n"
                "        println!(\"masked stores  {n} patched to plain stores\");\n"
                "    }"
            ),
            (
                "    if let (Some(which), Some(mut original)) = (patching, original) {\n"
                "        let wanted = winmac_loader::masked::wanted_from(Some(&which));\n"
                "        let n =\n"
                "            winmac_loader::masked::patch(image.base() as u64, image.info(), &original, &wanted);\n"
                "        println!(\"masked stores  {n} patched to plain stores\");\n"
                "        let wipe = original.len().min(4096);\n"
                "        original[..wipe].fill(0);\n"
                "        drop(original);\n"
                "    }"
            ),
        )],
        "Some(mut original)) = (patching, original)",
        dry_run=dry_run,
    ):
        changed.append("apps/winmac/src/run.rs (wipe masked original PE header)")
    publish_rs = root / "crates/winmac-loader/src/publish.rs"
    if publish_rs.is_file() and replace_any_once(
        publish_rs,
        [(
            "fn holds(path: &Path, bytes: &[u8]) -> bool {\n"
            "    std::fs::read(path).is_ok_and(|existing| existing == bytes)\n"
            "}",
            "fn holds(path: &Path, bytes: &[u8]) -> bool {\n"
            "    use std::io::Read;\n"
            "    let Ok(meta) = std::fs::metadata(path) else {\n"
            "        return false;\n"
            "    };\n"
            "    if meta.len() != bytes.len() as u64 {\n"
            "        return false;\n"
            "    }\n"
            "    let Ok(mut file) = std::fs::File::open(path) else {\n"
            "        return false;\n"
            "    };\n"
            "    let mut buf = [0u8; 64 * 1024];\n"
            "    let mut pos = 0usize;\n"
            "    while pos < bytes.len() {\n"
            "        let want = (bytes.len() - pos).min(buf.len());\n"
            "        match file.read(&mut buf[..want]) {\n"
            "            Ok(0) => return false,\n"
            "            Ok(n) => {\n"
            "                if buf[..n] != bytes[pos..pos + n] {\n"
            "                    return false;\n"
            "                }\n"
            "                pos += n;\n"
            "            }\n"
            "            Err(_) => return false,\n"
            "        }\n"
            "    }\n"
            "    true\n"
            "}",
        )],
        "let mut buf = [0u8; 64 * 1024];",
        dry_run=dry_run,
    ):
        changed.append("crates/winmac-loader/src/publish.rs (stream-compare without PE heap copy)")


def patch_arm64ec_unwind(root: Path, here: Path, dry_run: bool, changed: list[str]) -> None:
    dst_dir = root / "tools/macos/patches-wine12"
    if not dst_dir.is_dir():
        return
    for name in (
        "wine-ntdll-arm64ec-xstate-bounds.patch",
        "wine-ntdll-arm64ec-rtliseccode-bounds.patch",
        "wine-secur32-arm64ec-skip-start-samss.patch",
    ):
        src = here / name
        dst = dst_dir / name
        if not src.is_file():
            continue
        if dst.is_file() and dst.read_bytes() == src.read_bytes():
            continue
        if not dry_run:
            dst.write_bytes(src.read_bytes())
        changed.append(f"tools/macos/patches-wine12/{name}")


def backup_targets(root: Path, rel_paths: list[str]) -> Path:
    backup_dir = root / ".leonida-patch-backup"
    backup_dir.mkdir(parents=True, exist_ok=True)
    for rel in rel_paths:
        src = root / rel
        dst = backup_dir / rel
        if src.is_file() and not dst.is_file():
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)
    return backup_dir


def rollback_targets(root: Path) -> int:
    backup_dir = root / ".leonida-patch-backup"
    if not backup_dir.is_dir():
        print(f"No backup found at {backup_dir}", file=sys.stderr)
        return 1
    restored = 0
    for src in backup_dir.rglob("*"):
        if not src.is_file():
            continue
        rel = src.relative_to(backup_dir)
        dst = root / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)
        restored += 1
    print(f"Restored {restored} file(s) from {backup_dir}")
    return 0


def patch_fg_factor(root: Path, here: Path, dry_run: bool, changed: list[str]) -> None:
    fg_src = here.parent / "winmac-fg-patch"
    if not fg_src.is_dir():
        return
    # 1. Sync bundled 3x / 4x FG bridge headers.
    file_map = [
        ("bridge/fg-triple-clock.h", "tools/metal/bridge/fg-triple-clock.h"),
        ("bridge/fg-triple.h", "tools/metal/bridge/fg-triple.h"),
        ("bridge/fg-settle-source.h", "tools/metal/bridge/fg-settle-source.h"),
        ("bridge/fg-settle.h", "tools/metal/bridge/fg-settle.h"),
        ("bridge/fg-overlay.h", "tools/metal/bridge/fg-overlay.h"),
        ("bridge/mtl4-fx.h", "tools/metal/bridge/mtl4-fx.h"),
        ("bridge/command-errors.h", "tools/metal/bridge/command-errors.h"),
        ("bridge/layer-hud.h", "tools/metal/bridge/layer-hud.h"),
        ("fg-projection/projected.h", "tools/metal/fg-projection/projected.h"),
    ]
    for rel_src, rel_dst in file_map:
        src = fg_src / rel_src
        dst = root / rel_dst
        if not src.is_file():
            continue
        if dst.is_file() and dst.read_bytes() == src.read_bytes():
            continue
        if not dry_run:
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(src.read_bytes())
        changed.append(rel_dst)

    # 2. Wire fg-triple.h into tools/macos/metal-bridge.sh if not already present.
    mb = root / "tools/macos/metal-bridge.sh"
    if not mb.is_file():
        return
    text = mb.read_text(encoding="utf-8")
    if '#include "fg-triple.h"' in text:
        # Guard against an older/reverted anchor writing tex[2] while fg-triple.h
        # presents tex[3] (which causes a pure black screen with 3x/4x FG).
        bad_target = "id<MTLTexture> target = set3 >= 0 ? fg3_sets[set3].tex[2] : drawable.texture;"
        good_target = "id<MTLTexture> target = set3 >= 0 ? fg3_sets[set3].tex[3] : drawable.texture;"
        if bad_target in text:
            if not dry_run:
                atomic_write(mb, text.replace(bad_target, good_target, 1))
            changed.append("tools/macos/metal-bridge.sh (fg3_sets tex[3] fix)")
        return

    repls = [
        (
            "static void mfx_prewarm(void);\n",
            'static void mfx_prewarm(void);\n#include "fg-triple.h"\n#include "command-errors.h"\n',
        ),
        (
            "        u64 before_fg = pace_on() ? now_ns() : 0;\n"
            "        id<CAMetalDrawable> drawable_interp = want_fg ? [layer nextDrawable] : nil;\n"
            "        u64 before_real = before_fg && want_fg ? now_ns() : before_fg;\n"
            "        id<CAMetalDrawable> drawable = [layer nextDrawable];\n",
            "        u64 before_fg = pace_on() ? now_ns() : 0;\n"
            "        BOOL triple = fg3_on() && mfx_fg_enabled && mfx_fg_ok && mfx_fg_mtl4_ok && a->texture && fg_project_enabled && fg_settle_mode() == 1\n"
            "            && mtl4_cmd_active() && mtl4_fx_enabled() && !replay_request(a->frame) && !frame_levels_on();\n"
            "        if (!triple) fg3_drain();\n"
            "        int set3 = triple ? fg3_take() : -1;\n"
            "        if (triple && set3 < 0) { triple = NO; fg3_drain(); }\n"
            "        id<CAMetalDrawable> drawable_interp = want_fg && !triple ? [layer nextDrawable] : nil;\n"
            "        u64 before_real = before_fg && want_fg ? now_ns() : before_fg;\n"
            "        id<CAMetalDrawable> drawable = triple ? nil : [layer nextDrawable];\n",
        ),
        (
            "        if (!drawable) {\n",
            "        if (!drawable && set3 < 0) {\n",
        ),
        (
            "        id<MTLTexture> target = drawable.texture;\n",
            "        id<MTLTexture> target = set3 >= 0 ? fg3_sets[set3].tex[3] : drawable.texture;\n",
        ),
        (
            "        pthread_mutex_lock(&submit_lock);\n",
            "        pthread_mutex_lock(&submit_lock);\n"
            "        if (set3 >= 0) {\n"
            "            fg3_now = set3;\n"
            "            fg3_sent = NO;\n"
            "            BOOL done = present_mtl4_body(a, nil, nil, target, fit, viewport, pipeline, start, before_fg, before_real, real_ns);\n"
            "            fg3_now = -1;\n"
            "            if (!fg3_sent) { fg3_written(fg3_sets[set3].writes, NO); fg3_give_up(set3); }\n"
            "            if (!done) {\n"
            "                pthread_mutex_unlock(&submit_lock);\n"
            "                a->cpu_ns = now_ns() - start;\n"
            "            }\n"
            "            return 0;\n"
            "        }\n",
        ),
    ]
    new_text = text
    for old, new in repls:
        if old not in new_text:
            print(f"note: skipping metal-bridge.sh fg_factor hunk (anchor not found for current WinMac version)", file=sys.stderr)
            return
        new_text = new_text.replace(old, new, 1)
    if not dry_run:
        mb.write_text(new_text, encoding="utf-8")
    changed.append("tools/macos/metal-bridge.sh (fg_factor)")


def run_patches(root: Path, here: Path, features: set[str], dry_run: bool, changed: list[str]) -> None:
    if ("nui" in features) or ("pause_menu" in features):
        patch_bridge_and_nui(root, here, features, dry_run, changed)
    if "mod_filter" in features:
        patch_mod_filter(root, dry_run, changed)
    if "no_f7_fp" in features:
        patch_no_f7_fp(root, dry_run, changed)
    if "ghost_pe_wipe" in features:
        patch_ghost_pe_wipe(root, dry_run, changed)
    if "arm64ec_unwind" in features:
        patch_arm64ec_unwind(root, here, dry_run, changed)
    if "fg_factor" in features:
        patch_fg_factor(root, here, dry_run, changed)


def main() -> int:
    parser = argparse.ArgumentParser(description="Apply WinMac NUI/mod-filter/pause-menu/F7/CrossArch patches.")
    parser.add_argument("root", help="Path to the user's WinMac checkout")
    parser.add_argument("--features", default="nui,mod_filter,pause_menu", help="Comma-separated feature list")
    parser.add_argument("--dry-run", action="store_true", help="Verify anchors without modifying files")
    parser.add_argument("--rollback", action="store_true", help="Restore files from .leonida-patch-backup")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    here = Path(__file__).resolve().parent
    features = {f.strip() for f in args.features.split(",") if f.strip()}

    if not (root / "tools/macos/metal-bridge.sh").is_file():
        print(f"Not a valid WinMac checkout (missing tools/macos/metal-bridge.sh): {root}", file=sys.stderr)
        return 1

    if args.rollback:
        return rollback_targets(root)

    # Always run a full dry-run check first so a broken anchor never half-patches the checkout.
    planned: list[str] = []
    try:
        run_patches(root, here, features, True, planned)
    except Exception as exc:
        print(f"Dry-run failed (no files modified): {exc}", file=sys.stderr)
        return 1

    if args.dry_run:
        print(f"Dry-run OK for {root} ({len(planned)} step(s) would apply)")
        return 0

    if not planned:
        print(f"Already up to date in {root}")
        return 0

    backup_candidates = [
        "tools/macos/metal-bridge.sh",
        "apps/winmac/src/mods.rs",
        "apps/winmac/src/main.rs",
        "apps/winmac/src/run.rs",
        "apps/winmac/src/nui.rs",
        "apps/winmac/src/nui_stage.rs",
        "crates/winmac-loader/src/publish.rs",
    ]
    backup_targets(root, backup_candidates)

    changed: list[str] = []
    try:
        run_patches(root, here, features, False, changed)
    except Exception as exc:
        print(f"Patch error: {exc} — rolling back", file=sys.stderr)
        rollback_targets(root)
        return 1

    # Keep WinMac.app's Setup detection from falsely treating existing ARM64 / FSR 4
    # bridges as "not installed" when metal-bridge.sh's mtime advances.
    if any(step.startswith("tools/macos/metal-bridge.sh") for step in changed):
        mb = root / "tools/macos/metal-bridge.sh"
        mb_mtime = mb.stat().st_mtime if mb.is_file() else None
        if mb_mtime is not None:
            for rel in (
                "target/metal-arm64/aarch64-windows/winmac_metal.dll",
                "target/metal-fsr4/x86_64-windows/winmac_metal.dll",
                "target/metal-fsr4/aarch64-windows/winmac_metal.dll",
            ):
                art = root / rel
                if art.is_file() and art.stat().st_mtime < mb_mtime:
                    os.utime(art, (mb_mtime, mb_mtime))
                    print(f"note: preserved Setup detection mtime on {rel} (rebuild when convenient to pick up latest bridge patch)")
    print(f"Patched WinMac ({len(changed)} step(s)) in {root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

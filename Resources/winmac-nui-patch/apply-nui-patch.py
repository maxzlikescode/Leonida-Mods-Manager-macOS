#!/usr/bin/env python3
"""Idempotently installs the native WKWebView NUI bridge into a WinMac checkout.

RULE: Never bundle, download, or redistribute Apple's Game Porting Toolkit (GPTK /
D3DMetal). Users always supply their own local copy from Apple Developer.
"""
import shutil
import sys
from pathlib import Path


def replace_once(path: Path, old: str, new: str, sentinel: str) -> bool:
    text = path.read_text(encoding="utf-8")
    if sentinel in text:
        return False
    if old not in text:
        raise RuntimeError(f"Could not find expected anchor in {path}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
    return True


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: apply-nui-patch.py <winmac-root> [--features nui,mod_filter,pause_menu]", file=sys.stderr)
        return 2
    root = Path(sys.argv[1]).resolve()
    features = {"nui", "mod_filter", "pause_menu"}
    if len(sys.argv) >= 4 and sys.argv[2] == "--features":
        features = {f.strip() for f in sys.argv[3].split(",") if f.strip()}
    here = Path(__file__).resolve().parent
    if not (root / "tools/macos/metal-bridge.sh").is_file():
        print(f"Not a valid WinMac checkout: {root}", file=sys.stderr)
        return 1

    want_bridge = ("nui" in features) or ("pause_menu" in features)

    # 1. Copy standalone bridge/stage/interceptor files.
    if want_bridge:
        copies = [
            ("metal-bridge-mod.sh", "tools/macos/metal-bridge-mod.sh"),
            ("nui_stage.rs", "crates/winmac-gpu/src/nui_stage.rs"),
            ("mod_bridge.rs", "crates/winmac-gpu/src/mod_bridge.rs"),
        ]
        if "nui" in features:
            copies.append(("nui.rs", "apps/winmac/src/nui.rs"))
        for src, dst in copies:
            target = root / dst
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(here / src, target)

    # 2. Patch tools/macos/metal-bridge.sh (WebKit framework, cursor guard, unix call entries).
    if want_bridge:
        mb = root / "tools/macos/metal-bridge.sh"
        replace_once(mb, "#import <AppKit/AppKit.h>", "#import <AppKit/AppKit.h>\n#import <WebKit/WebKit.h>", "<WebKit/WebKit.h>")
        replace_once(
            mb,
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
            "mod_nui_wants_cursor_now",
        )
        replace_once(
            mb,
            "        if (type == NSEventTypeLeftMouseDown) {\n            if (mouse_captured) {",
            (
                "        if (type == NSEventTypeLeftMouseDown) {\n"
                "            if (mod_nui_wants_cursor_now()) {\n"
                "                if (mouse_captured) set_mouse_captured_main(0);\n"
                "                return event;\n"
                "            }\n"
                "            if (mouse_captured) {"
            ),
            "if (mod_nui_wants_cursor_now()) {\n                if (mouse_captured)",
        )
        replace_once(
            mb,
            '__attribute__((visibility("default"))) const void *__wine_unix_call_funcs[] = {',
            'OBJC\nsh "$(dirname "$0")/metal-bridge-mod.sh" >> "$bridge_src"\ncat <<\'OBJC\' >> "$bridge_src"\n__attribute__((visibility("default"))) const void *__wine_unix_call_funcs[] = {',
            "metal-bridge-mod.sh",
        )
        replace_once(
            mb,
            "    host_memory,\n    hdr_display,\n};",
            "    host_memory,\n    hdr_display,\n    mod_overlay_call,\n    mod_nui_call,\n};",
            "mod_nui_call,",
        )
        replace_once(
            mb,
            "-framework Foundation -framework AppKit",
            "-framework Foundation -framework AppKit -framework WebKit",
            "-framework WebKit",
        )

    # 3. Export mod_bridge and nui_stage in crates/winmac-gpu/src/lib.rs.
    replace_once(
        root / "crates/winmac-gpu/src/lib.rs",
        "pub mod frame_budget;",
        "pub mod frame_budget;\npub mod mod_bridge;\npub mod nui_stage;",
        "pub mod nui_stage;",
    )

    # 4. Add ModOverlay / ModNui call slots to crates/winmac-gpu/src/metal/bridge.rs.
    replace_once(
        root / "crates/winmac-gpu/src/metal/bridge.rs",
        "    HostMemory = 29,\n    HdrDisplay = 30,\n}",
        (
            "    HostMemory = 29,\n    HdrDisplay = 30,\n    ModOverlay = 31,\n    ModNui = 32,\n}\n\n"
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
        ),
        "ModNui = 32",
    )

    # 5. Expose Metal::mod_overlay / Metal::mod_nui in crates/winmac-gpu/src/metal/mod.rs.
    mm = root / "crates/winmac-gpu/src/metal/mod.rs"
    replace_once(mm, "fn metal() -> Option<&'static Metal> {", "pub(crate) fn metal() -> Option<&'static Metal> {", "pub(crate) fn metal()")
    replace_once(
        mm,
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
        "fn mod_nui(",
    )

    # 6. Register mod nui in apps/winmac/src/main.rs.
    replace_once(
        root / "apps/winmac/src/main.rs",
        "mod mods;",
        "mod mods;\n#[cfg(windows)]\nmod nui;",
        "mod nui;",
    )

    # 7. Hook sixm.dll and copied sixm-*.dll modules in apps/winmac/src/mods.rs.
    mods_rs = root / "apps/winmac/src/mods.rs"
    replace_once(
        mods_rs,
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
        "start_sixm_copy_watcher",
    )
    replace_once(
        mods_rs,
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
        "crate::nui::install_iat_hooks(handle)",
    )

    # 8. Guard mouse look polling in crates/winmac-hle/src/modules/gameinput.rs while NUI wants cursor.
    gi = root / "crates/winmac-hle/src/modules/gameinput.rs"
    if gi.is_file():
        replace_once(
            gi,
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
            "winmac_gpu::mod_bridge::suppresses_mouse()",
        )
    # 9. Optional: guard F7 first-person toggle so mods (e.g. Kerosene, Homestead) can use F7.
    if "no_f7_fp" in features and gi.is_file():
        replace_once(
            gi,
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
            "WINMAC_NO_F7_FP",
        )
    print(f"Patched WinMac NUI bridge in {root}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

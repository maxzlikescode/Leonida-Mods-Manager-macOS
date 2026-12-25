//! Mac Mod Bridge C ABI v1 (native overlay — Tier 1 + Tier 2a).
//!
//! Provides a clean, versioned C ABI (`FdsModHostApi`, aligned with `FasterMP`
//! Mod API v4 and `VI:MP` `GameHost`) that Windows `.asi`/`.dll` mods loaded by
//! `fds-run.exe` use to:
//! - Submit dirty-tracked RGBA8/BGRA8 overlay frames directly into the Metal
//!   present pass (both native and MetalFX Frame Generation frames, SDR & HDR10),
//!   at 0 ms GPU cost when hidden and ~0.05 ms when open;
//! - Register per-frame present callbacks;
//! - Route keyboard, mouse, and gamepad focus away from GTA VI while a mod UI
//!   is open, and poll overlay pointer coordinates;
//! - Open a transparent, click-through macOS `WKWebView` NUI overlay pinned to
//!   the game `NSWindow` with two-way JS messaging.

use std::ffi::{CStr, CString, c_char, c_void};
use std::sync::atomic::{AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Mutex, OnceLock};

/// Current C ABI version of [`FdsModHostApi`].
pub const MOD_BRIDGE_ABI_VERSION: u32 = 1;

/// Straight alpha (default) vs premultiplied RGBA8/BGRA8 pixels.
pub const OVERLAY_FLAG_PREMULTIPLIED: u32 = 1 << 0;
/// Input buffer is BGRA8 instead of RGBA8.
pub const OVERLAY_FLAG_BGRA: u32 = 1 << 1;

/// Focus-routing bitmask passed to `set_input_focus`.
pub const FOCUS_KEYBOARD: u32 = 1 << 0;
pub const FOCUS_MOUSE: u32 = 1 << 1;
pub const FOCUS_NUI: u32 = 1 << 2;
pub const FOCUS_GAMEPAD: u32 = 1 << 3;
const FOCUS_ALL_BITS: u32 = FOCUS_KEYBOARD | FOCUS_MOUSE | FOCUS_NUI | FOCUS_GAMEPAD;

/// Per-frame callback signature invoked on the present path right before Metal
/// composites the frame (`width`/`height` are the current viewport pixels, or 0
/// if unknown).
pub type PresentCallback =
    extern "C" fn(frame: u64, width: u32, height: u32, userdata: *mut c_void);

/// Pointer and modifier snapshot returned by `poll_overlay_input`.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct FdsOverlayInputState {
    /// Cursor position in client pixels (top-left origin).
    pub cursor_x: f64,
    pub cursor_y: f64,
    /// Normalized cursor position in `[0.0, 1.0]`.
    pub cursor_nx: f64,
    pub cursor_ny: f64,
    /// Accumulated scroll delta since the previous poll.
    pub scroll_x: f64,
    pub scroll_y: f64,
    /// Mouse button bitmask (`bit 0 = LMB`, `bit 1 = RMB`, `bit 2 = MMB`).
    pub buttons: u32,
    /// Modifier bitmask (`bit 0 = Shift`, `bit 1 = Ctrl`, `bit 2 = Alt/Option`, `bit 3 = Cmd`).
    pub modifiers: u32,
    /// Current viewport size in backing pixels.
    pub viewport_w: u32,
    pub viewport_h: u32,
    /// Active [`FOCUS_*`] bitmask.
    pub focus_mask: u32,
    pub reserved: u32,
}

/// Stable C ABI table passed to `FdsModInit(const FdsModHostApi *)` and
/// returned by `FdsGetModHostApi()`.
#[repr(C)]
pub struct FdsModHostApi {
    pub abi_version: u32,
    pub struct_size: u32,
    /// Mapped base address and virtual image size of the GTA VI executable.
    pub game_image_base: u64,
    pub game_image_size: u64,
    /// NUL-terminated UTF-8 build name (e.g. `"1.0.2.1"`) and BLAKE3 hex hash.
    pub build_name: *const c_char,
    pub build_hash: *const c_char,
    /// NUL-terminated UTF-8 `<data_dir>/mods` and `<data_dir>` paths (Win32 view).
    pub mods_dir: *const c_char,
    pub data_dir: *const c_char,

    /// Returns the live Wine game `HWND` (or `0` before first present).
    pub get_game_hwnd: extern "C" fn() -> u64,
    /// Writes the current viewport pixel dimensions; returns `1` if known, `0` otherwise.
    pub get_viewport_size: extern "C" fn(out_w: *mut u32, out_h: *mut u32) -> i32,
    /// Writes a structured line into the FDS run log (`level`: 0=info, 1=warn, 2=error).
    pub log: extern "C" fn(level: u32, mod_name: *const c_char, message: *const c_char),

    /// Submits a full-frame RGBA8 (or BGRA8 with [`OVERLAY_FLAG_BGRA`]) overlay image.
    /// Passing `pixels == NULL` or `width == 0 || height == 0` hides the overlay.
    /// Returns `1` on success, `0` on invalid arguments or unavailable Metal backend.
    pub overlay_submit: extern "C" fn(
        pixels: *const u8,
        width: u32,
        height: u32,
        stride_bytes: u32,
        flags: u32,
    ) -> i32,
    /// Submits a dirty sub-rectangle `(x, y, w, h)` within a `tex_w x tex_h` overlay.
    pub overlay_submit_rect: extern "C" fn(
        pixels: *const u8,
        tex_w: u32,
        tex_h: u32,
        x: u32,
        y: u32,
        w: u32,
        h: u32,
        stride_bytes: u32,
        flags: u32,
    ) -> i32,
    /// Shows (`visible != 0`) or hides (`visible == 0`) the last submitted overlay frame.
    pub overlay_set_visible: extern "C" fn(visible: u32) -> i32,
    /// Hides the overlay and releases its Metal textures and shadow buffer.
    pub overlay_clear: extern "C" fn() -> i32,

    /// Sets the active input-focus bitmask ([`FOCUS_KEYBOARD`], [`FOCUS_MOUSE`],
    /// [`FOCUS_NUI`], [`FOCUS_GAMEPAD`]), suppressing those channels from GTA VI.
    pub set_input_focus: extern "C" fn(mask: u32) -> i32,
    /// Returns the active input-focus bitmask.
    pub get_input_focus: extern "C" fn() -> u32,
    /// Polls pointer position, mouse buttons, scroll delta, modifiers, and viewport size.
    pub poll_overlay_input: extern "C" fn(out_state: *mut FdsOverlayInputState) -> i32,

    /// Registers a per-frame present callback; returns a non-zero id (or `0` if full/null).
    pub register_present_callback:
        extern "C" fn(cb: Option<PresentCallback>, userdata: *mut c_void) -> u64,
    /// Unregisters a previously registered present callback (`1` if removed, `0` if not found).
    pub unregister_present_callback: extern "C" fn(id: u64) -> i32,

    /// Opens or navigates the transparent click-through `WKWebView` NUI overlay to `url_utf8`.
    pub nui_load_url: extern "C" fn(url_utf8: *const c_char) -> i32,
    /// Loads inline UTF-8 HTML into the `WKWebView` NUI overlay with optional `base_url_utf8`.
    pub nui_load_html: extern "C" fn(html_utf8: *const c_char, base_url_utf8: *const c_char) -> i32,
    /// Shows (`visible != 0`) or hides (`visible == 0`) the `WKWebView` NUI overlay.
    pub nui_set_visible: extern "C" fn(visible: u32) -> i32,
    /// Switches the `WKWebView` between click-through (`0`) and interactive input (`1`).
    pub nui_set_interactive: extern "C" fn(interactive: u32) -> i32,
    /// Evaluates a UTF-8 JavaScript snippet inside the active `WKWebView`.
    pub nui_eval_js: extern "C" fn(js_utf8: *const c_char) -> i32,
    /// Pops the next UTF-8 message sent from JS (`window.fdsMod.send(...)`) into `buf`.
    /// Returns `1` on success (`*out_len == 0` when queue is empty), `0` on error.
    pub nui_poll_message: extern "C" fn(buf: *mut u8, buf_len: u32, out_len: *mut u32) -> i32,
    /// Destroys the `WKWebView` NUI overlay and clears its message queue.
    pub nui_destroy: extern "C" fn() -> i32,
}

// SAFETY: `FdsModHostApi` holds immutable process-lifetime pointers and function
// pointers after `init_host` completes once before any plugin loads.
unsafe impl Send for FdsModHostApi {}
// SAFETY: same as `Send` — immutable process-lifetime pointers and function pointers.
unsafe impl Sync for FdsModHostApi {}

struct HostStrings {
    build_name: CString,
    build_hash: CString,
    mods_dir: CString,
    data_dir: CString,
}

static HOST_STRINGS: OnceLock<HostStrings> = OnceLock::new();
static HOST_API: OnceLock<FdsModHostApi> = OnceLock::new();
static MODS_POSIX_ROOT: OnceLock<String> = OnceLock::new();
static NUI_ROOT_PUSHED: AtomicU32 = AtomicU32::new(0);

static FOCUS_MASK: AtomicU32 = AtomicU32::new(0);
static NUI_FOCUS_BITS: AtomicU32 = AtomicU32::new(0);
const NUI_FOCUS_CURSOR_BIT: u32 = 1 << 0;
const NUI_FOCUS_KEYBOARD_BIT: u32 = 1 << 1;
static VIEWPORT_WH: AtomicU64 = AtomicU64::new(0);
static PRESENT_CB_COUNT: AtomicUsize = AtomicUsize::new(0);
static PRESENT_CB_NEXT_ID: AtomicU64 = AtomicU64::new(1);

const MAX_PRESENT_CALLBACKS: usize = 32;

#[derive(Clone, Copy)]
struct PresentEntry {
    id: u64,
    cb: PresentCallback,
    userdata: usize,
}

static PRESENT_CALLBACKS: Mutex<Vec<PresentEntry>> = Mutex::new(Vec::new());

/// Initializes the process-wide [`FdsModHostApi`] singleton once before plugins
/// are loaded. Subsequent calls return the already-initialized table pointer.
pub fn init_host(
    game_image_base: usize,
    game_image_size: usize,
    build_name: &str,
    build_hash: &str,
    mods_dir: &str,
    data_dir: &str,
) -> *const FdsModHostApi {
    let strings = HOST_STRINGS.get_or_init(|| HostStrings {
        build_name: cstring_lossy(build_name),
        build_hash: cstring_lossy(build_hash),
        mods_dir: cstring_lossy(mods_dir),
        data_dir: cstring_lossy(data_dir),
    });
    let _ = MODS_POSIX_ROOT.set(wine_z_to_posix(mods_dir));
    push_nui_root_if_ready();

    let api = HOST_API.get_or_init(|| FdsModHostApi {
        abi_version: MOD_BRIDGE_ABI_VERSION,
        struct_size: size_of::<FdsModHostApi>() as u32,
        game_image_base: game_image_base as u64,
        game_image_size: game_image_size as u64,
        build_name: strings.build_name.as_ptr(),
        build_hash: strings.build_hash.as_ptr(),
        mods_dir: strings.mods_dir.as_ptr(),
        data_dir: strings.data_dir.as_ptr(),
        get_game_hwnd: abi_get_game_hwnd,
        get_viewport_size: abi_get_viewport_size,
        log: abi_log,
        overlay_submit: abi_overlay_submit,
        overlay_submit_rect: abi_overlay_submit_rect,
        overlay_set_visible: abi_overlay_set_visible,
        overlay_clear: abi_overlay_clear,
        set_input_focus: abi_set_input_focus,
        get_input_focus: abi_get_input_focus,
        poll_overlay_input: abi_poll_overlay_input,
        register_present_callback: abi_register_present_callback,
        unregister_present_callback: abi_unregister_present_callback,
        nui_load_url: abi_nui_load_url,
        nui_load_html: abi_nui_load_html,
        nui_set_visible: abi_nui_set_visible,
        nui_set_interactive: abi_nui_set_interactive,
        nui_eval_js: abi_nui_eval_js,
        nui_poll_message: abi_nui_poll_message,
        nui_destroy: abi_nui_destroy,
    });
    std::ptr::from_ref(api)
}

/// Returns the live Wine game `HWND` (or `0` before first present).
pub fn game_hwnd() -> u64 {
    abi_get_game_hwnd()
}

/// Returns the initialized [`FdsModHostApi`] pointer, or null before [`init_host`].
pub fn host_api_ptr() -> *const FdsModHostApi {
    HOST_API.get().map_or(std::ptr::null(), std::ptr::from_ref)
}

/// Returns the active [`FOCUS_*`] bitmask claimed by open mod overlays.
#[inline]
pub fn input_focus_mask() -> u32 {
    FOCUS_MASK.load(Ordering::Acquire)
}

/// Updates fine-grained NUI stage focus bits (`cursor` mouse routing vs
/// `keyboard` typing routing) independently from the legacy 4-bit [`FOCUS_*`]
/// mask, so clickable HUDs with `SetNuiFocusKeepInput(true)` do not steal keys.
pub(crate) fn set_nui_split_focus(cursor: bool, keyboard: bool) {
    let bits = (u32::from(cursor) * NUI_FOCUS_CURSOR_BIT)
        | (u32::from(keyboard) * NUI_FOCUS_KEYBOARD_BIT);
    NUI_FOCUS_BITS.store(bits, Ordering::Release);
}

/// True when a mod overlay or interactive NUI wants keyboard focus instead of GTA VI.
#[inline]
pub fn suppresses_keyboard() -> bool {
    (input_focus_mask() & (FOCUS_KEYBOARD | FOCUS_NUI)) != 0
        || (NUI_FOCUS_BITS.load(Ordering::Acquire) & NUI_FOCUS_KEYBOARD_BIT) != 0
}

/// True when a mod overlay or interactive NUI wants mouse focus instead of GTA VI.
#[inline]
pub fn suppresses_mouse() -> bool {
    (input_focus_mask() & (FOCUS_MOUSE | FOCUS_NUI)) != 0
        || (NUI_FOCUS_BITS.load(Ordering::Acquire) & NUI_FOCUS_CURSOR_BIT) != 0
}

/// True when a mod overlay explicitly claims gamepad navigation instead of GTA VI.
#[inline]
pub fn suppresses_gamepad() -> bool {
    (input_focus_mask() & FOCUS_GAMEPAD) != 0
}

/// Records the latest viewport size and invokes registered mod present callbacks
/// right before Metal encodes the present pass.
pub fn notify_present(frame: u64, size: Option<(u32, u32)>) {
    if let Some((w, h)) = size {
        VIEWPORT_WH.store((u64::from(w) << 32) | u64::from(h), Ordering::Release);
    }
    if PRESENT_CB_COUNT.load(Ordering::Acquire) == 0 {
        return;
    }
    let packed = VIEWPORT_WH.load(Ordering::Acquire);
    let w = (packed >> 32) as u32;
    let h = packed as u32;
    let snapshot: Vec<PresentEntry> = {
        let guard = PRESENT_CALLBACKS.lock().unwrap_or_else(|e| e.into_inner());
        guard.clone()
    };
    for entry in snapshot {
        (entry.cb)(frame, w, h, entry.userdata as *mut c_void);
    }
}

/// Converts a Wine `Z:\foo\bar` path into a macOS POSIX `/foo/bar` path so
/// `WKWebView` can validate `file://` URLs inside `<data_dir>/mods/`.
pub fn wine_z_to_posix(path: &str) -> String {
    let trimmed = path.trim();
    if let Some(rest) = trimmed
        .strip_prefix("Z:\\")
        .or_else(|| trimmed.strip_prefix("z:\\"))
        .or_else(|| trimmed.strip_prefix("Z:/"))
        .or_else(|| trimmed.strip_prefix("z:/"))
    {
        format!("/{}", rest.replace('\\', "/"))
    } else if trimmed.starts_with('/') {
        trimmed.to_owned()
    } else {
        trimmed.replace('\\', "/")
    }
}

fn cstring_lossy(s: &str) -> CString {
    let clean: String = s.chars().filter(|&c| c != '\0').collect();
    CString::new(clean).unwrap_or_default()
}

fn push_nui_root_if_ready() {
    #[cfg(windows)]
    {
        if NUI_ROOT_PUSHED.load(Ordering::Acquire) != 0 {
            return;
        }
        let Some(root) = MODS_POSIX_ROOT.get() else {
            return;
        };
        if root.is_empty() {
            return;
        }
        let Some(m) = crate::metal::metal() else {
            return;
        };
        let bytes = root.as_bytes();
        let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
            action: crate::metal::bridge::MOD_NUI_ACT_SET_ROOT,
            ptr: bytes.as_ptr() as u64,
            len: bytes.len() as u64,
            ..Default::default()
        });
        if res.ok != 0 {
            NUI_ROOT_PUSHED.store(1, Ordering::Release);
        }
    }
    #[cfg(not(windows))]
    {
        let _ = &NUI_ROOT_PUSHED;
    }
}

extern "C" fn abi_get_game_hwnd() -> u64 {
    #[cfg(windows)]
    {
        crate::metal::layer_hwnd() as u64
    }
    #[cfg(not(windows))]
    {
        0
    }
}

extern "C" fn abi_get_viewport_size(out_w: *mut u32, out_h: *mut u32) -> i32 {
    if out_w.is_null() || out_h.is_null() {
        return 0;
    }
    let packed = VIEWPORT_WH.load(Ordering::Acquire);
    let w = (packed >> 32) as u32;
    let h = packed as u32;
    if w == 0 || h == 0 {
        return 0;
    }
    // SAFETY: checked non-null above; single u32 writes.
    unsafe {
        *out_w = w;
        *out_h = h;
    }
    1
}

extern "C" fn abi_log(level: u32, mod_name: *const c_char, message: *const c_char) {
    let name = if mod_name.is_null() {
        "mod"
    } else {
        // SAFETY: caller provides a NUL-terminated C string.
        unsafe { CStr::from_ptr(mod_name) }.to_str().unwrap_or("mod")
    };
    let text = if message.is_null() {
        ""
    } else {
        // SAFETY: caller provides a NUL-terminated C string.
        unsafe { CStr::from_ptr(message) }.to_str().unwrap_or("")
    };
    match level {
        2.. => tracing::error!(mod_name = name, detail = text, "mod_plugin_logged"),
        1 => tracing::warn!(mod_name = name, detail = text, "mod_plugin_logged"),
        _ => tracing::info!(mod_name = name, detail = text, "mod_plugin_logged"),
    }
}

extern "C" fn abi_overlay_submit(
    pixels: *const u8,
    width: u32,
    height: u32,
    stride_bytes: u32,
    flags: u32,
) -> i32 {
    abi_overlay_submit_rect(pixels, width, height, 0, 0, width, height, stride_bytes, flags)
}

extern "C" fn abi_overlay_submit_rect(
    pixels: *const u8,
    tex_w: u32,
    tex_h: u32,
    x: u32,
    y: u32,
    w: u32,
    h: u32,
    stride_bytes: u32,
    flags: u32,
) -> i32 {
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        let res = m.mod_overlay(crate::metal::bridge::ModOverlayArgs {
            action: crate::metal::bridge::MOD_OV_ACT_SUBMIT,
            pixels: pixels as u64,
            tex_w: u64::from(tex_w),
            tex_h: u64::from(tex_h),
            x: u64::from(x),
            y: u64::from(y),
            w: u64::from(w),
            h: u64::from(h),
            stride: u64::from(stride_bytes),
            flags: u64::from(flags),
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        let _ = (pixels, tex_w, tex_h, x, y, w, h, stride_bytes, flags);
        0
    }
}

extern "C" fn abi_overlay_set_visible(visible: u32) -> i32 {
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        let res = m.mod_overlay(crate::metal::bridge::ModOverlayArgs {
            action: crate::metal::bridge::MOD_OV_ACT_SET_VISIBLE,
            flags: u64::from(visible != 0),
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        let _ = visible;
        0
    }
}

extern "C" fn abi_overlay_clear() -> i32 {
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        let res = m.mod_overlay(crate::metal::bridge::ModOverlayArgs {
            action: crate::metal::bridge::MOD_OV_ACT_CLEAR,
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        0
    }
}

extern "C" fn abi_set_input_focus(mask: u32) -> i32 {
    let clean = mask & FOCUS_ALL_BITS;
    FOCUS_MASK.store(clean, Ordering::Release);
    #[cfg(windows)]
    {
        if let Some(m) = crate::metal::metal() {
            let res = m.mod_overlay(crate::metal::bridge::ModOverlayArgs {
                action: crate::metal::bridge::MOD_OV_ACT_SET_FOCUS,
                flags: u64::from(clean),
                ..Default::default()
            });
            return i32::from(res.ok != 0);
        }
    }
    1
}

extern "C" fn abi_get_input_focus() -> u32 {
    FOCUS_MASK.load(Ordering::Acquire)
}

extern "C" fn abi_poll_overlay_input(out_state: *mut FdsOverlayInputState) -> i32 {
    if out_state.is_null() {
        return 0;
    }
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        let res = m.mod_overlay(crate::metal::bridge::ModOverlayArgs {
            action: crate::metal::bridge::MOD_OV_ACT_POLL_INPUT,
            ..Default::default()
        });
        if res.ok == 0 {
            return 0;
        }
        let state = FdsOverlayInputState {
            cursor_x: res.cursor_x,
            cursor_y: res.cursor_y,
            cursor_nx: res.cursor_nx,
            cursor_ny: res.cursor_ny,
            scroll_x: res.scroll_x,
            scroll_y: res.scroll_y,
            buttons: res.buttons as u32,
            modifiers: res.modifiers as u32,
            viewport_w: res.vp_w as u32,
            viewport_h: res.vp_h as u32,
            focus_mask: res.focus_mask as u32,
            reserved: 0,
        };
        // SAFETY: checked non-null above.
        unsafe { *out_state = state };
        1
    }
    #[cfg(not(windows))]
    {
        0
    }
}

extern "C" fn abi_register_present_callback(
    cb: Option<PresentCallback>,
    userdata: *mut c_void,
) -> u64 {
    let Some(cb) = cb else {
        return 0;
    };
    let mut guard = PRESENT_CALLBACKS.lock().unwrap_or_else(|e| e.into_inner());
    if guard.len() >= MAX_PRESENT_CALLBACKS {
        return 0;
    }
    let id = PRESENT_CB_NEXT_ID.fetch_add(1, Ordering::Relaxed);
    guard.push(PresentEntry {
        id,
        cb,
        userdata: userdata as usize,
    });
    PRESENT_CB_COUNT.store(guard.len(), Ordering::Release);
    id
}

extern "C" fn abi_unregister_present_callback(id: u64) -> i32 {
    if id == 0 {
        return 0;
    }
    let mut guard = PRESENT_CALLBACKS.lock().unwrap_or_else(|e| e.into_inner());
    let before = guard.len();
    guard.retain(|e| e.id != id);
    let removed = guard.len() != before;
    PRESENT_CB_COUNT.store(guard.len(), Ordering::Release);
    i32::from(removed)
}

extern "C" fn abi_nui_load_url(url_utf8: *const c_char) -> i32 {
    if url_utf8.is_null() {
        return 0;
    }
    push_nui_root_if_ready();
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        // SAFETY: caller provides a NUL-terminated UTF-8 string.
        let bytes = unsafe { CStr::from_ptr(url_utf8) }.to_bytes();
        let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
            action: crate::metal::bridge::MOD_NUI_ACT_LOAD_URL,
            ptr: bytes.as_ptr() as u64,
            len: bytes.len() as u64,
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        0
    }
}

extern "C" fn abi_nui_load_html(html_utf8: *const c_char, base_url_utf8: *const c_char) -> i32 {
    if html_utf8.is_null() {
        return 0;
    }
    push_nui_root_if_ready();
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        // SAFETY: caller provides NUL-terminated UTF-8 strings.
        let html = unsafe { CStr::from_ptr(html_utf8) }.to_bytes();
        let (ptr2, len2) = if base_url_utf8.is_null() {
            (0, 0)
        } else {
            let b = unsafe { CStr::from_ptr(base_url_utf8) }.to_bytes();
            (b.as_ptr() as u64, b.len() as u64)
        };
        let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
            action: crate::metal::bridge::MOD_NUI_ACT_LOAD_HTML,
            ptr: html.as_ptr() as u64,
            len: html.len() as u64,
            ptr2,
            len2,
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        let _ = base_url_utf8;
        0
    }
}

extern "C" fn abi_nui_set_visible(visible: u32) -> i32 {
    if visible == 0 {
        FOCUS_MASK.fetch_and(!FOCUS_NUI, Ordering::Release);
        NUI_FOCUS_BITS.store(0, Ordering::Release);
    }
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
            action: crate::metal::bridge::MOD_NUI_ACT_SET_VISIBLE,
            flags: u64::from(visible != 0),
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        0
    }
}

extern "C" fn abi_nui_set_interactive(interactive: u32) -> i32 {
    if interactive != 0 {
        FOCUS_MASK.fetch_or(FOCUS_NUI, Ordering::Release);
    } else {
        FOCUS_MASK.fetch_and(!FOCUS_NUI, Ordering::Release);
    }
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
            action: crate::metal::bridge::MOD_NUI_ACT_SET_INTERACTIVE,
            flags: u64::from(interactive != 0),
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        0
    }
}

extern "C" fn abi_nui_eval_js(js_utf8: *const c_char) -> i32 {
    if js_utf8.is_null() {
        return 0;
    }
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        // SAFETY: caller provides a NUL-terminated UTF-8 string.
        let bytes = unsafe { CStr::from_ptr(js_utf8) }.to_bytes();
        let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
            action: crate::metal::bridge::MOD_NUI_ACT_EVAL_JS,
            ptr: bytes.as_ptr() as u64,
            len: bytes.len() as u64,
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        0
    }
}

extern "C" fn abi_nui_poll_message(buf: *mut u8, buf_len: u32, out_len: *mut u32) -> i32 {
    if buf.is_null() || buf_len == 0 || out_len.is_null() {
        return 0;
    }
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
            action: crate::metal::bridge::MOD_NUI_ACT_POLL_MESSAGE,
            ptr: buf as u64,
            len: u64::from(buf_len),
            ..Default::default()
        });
        if res.ok == 0 {
            return 0;
        }
        // SAFETY: checked non-null above.
        unsafe { *out_len = res.out_len as u32 };
        1
    }
    #[cfg(not(windows))]
    {
        0
    }
}

extern "C" fn abi_nui_destroy() -> i32 {
    FOCUS_MASK.fetch_and(!FOCUS_NUI, Ordering::Release);
    NUI_FOCUS_BITS.store(0, Ordering::Release);
    #[cfg(windows)]
    {
        let Some(m) = crate::metal::metal() else {
            return 0;
        };
        let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
            action: crate::metal::bridge::MOD_NUI_ACT_DESTROY,
            ..Default::default()
        });
        i32::from(res.ok != 0)
    }
    #[cfg(not(windows))]
    {
        0
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wine_z_paths_convert_to_posix() {
        assert_eq!(
            wine_z_to_posix(r"Z:\Users\alice\Library\Application Support\fds\mods"),
            "/Users/alice/Library/Application Support/fds/mods"
        );
        assert_eq!(wine_z_to_posix("z:/tmp/mods"), "/tmp/mods");
        assert_eq!(wine_z_to_posix("/Users/alice/mods"), "/Users/alice/mods");
    }

    #[test]
    fn focus_mask_routes_keyboard_mouse_nui_and_gamepad() {
        abi_set_input_focus(0);
        assert!(!suppresses_keyboard());
        assert!(!suppresses_mouse());
        assert!(!suppresses_gamepad());

        abi_set_input_focus(FOCUS_KEYBOARD);
        assert!(suppresses_keyboard());
        assert!(!suppresses_mouse());
        assert!(!suppresses_gamepad());

        abi_set_input_focus(FOCUS_NUI);
        assert!(suppresses_keyboard());
        assert!(suppresses_mouse());
        assert!(!suppresses_gamepad());

        abi_set_input_focus(FOCUS_GAMEPAD | 0xFFFF_0000);
        assert_eq!(abi_get_input_focus(), FOCUS_GAMEPAD);
        assert!(suppresses_gamepad());

        abi_set_input_focus(0);
    }

    #[test]
    fn present_callbacks_register_invoke_and_unregister() {
        extern "C" fn bump(frame: u64, w: u32, h: u32, ud: *mut c_void) {
            // SAFETY: points to local AtomicU64 for the duration of this test.
            let acc = unsafe { &*(ud.cast::<AtomicU64>()) };
            acc.store(frame * 1_000_000 + u64::from(w) * 1000 + u64::from(h), Ordering::Relaxed);
        }
        let acc = AtomicU64::new(0);
        assert_eq!(abi_register_present_callback(None, std::ptr::null_mut()), 0);
        let id = abi_register_present_callback(Some(bump), (&raw const acc).cast_mut().cast());
        assert_ne!(id, 0);

        notify_present(7, Some((1920, 1080)));
        assert_eq!(acc.load(Ordering::Relaxed), 7_000_000 + 1_920_000 + 1080);

        let (mut w, mut h) = (0u32, 0u32);
        assert_eq!(abi_get_viewport_size(&raw mut w, &raw mut h), 1);
        assert_eq!((w, h), (1920, 1080));

        assert_eq!(abi_unregister_present_callback(id), 1);
        assert_eq!(abi_unregister_present_callback(id), 0);
        acc.store(0, Ordering::Relaxed);
        notify_present(8, None);
        assert_eq!(acc.load(Ordering::Relaxed), 0);
    }

    #[test]
    fn null_abi_pointers_fail_safely() {
        assert_eq!(abi_get_viewport_size(std::ptr::null_mut(), std::ptr::null_mut()), 0);
        assert_eq!(abi_poll_overlay_input(std::ptr::null_mut()), 0);
        assert_eq!(abi_nui_load_url(std::ptr::null()), 0);
        assert_eq!(abi_nui_load_html(std::ptr::null(), std::ptr::null()), 0);
        assert_eq!(abi_nui_eval_js(std::ptr::null()), 0);
        assert_eq!(abi_nui_poll_message(std::ptr::null_mut(), 0, std::ptr::null_mut()), 0);
        assert_eq!(size_of::<FdsOverlayInputState>(), 72);
    }
}

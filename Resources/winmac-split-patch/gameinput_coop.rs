//! In-process input page shared with the 4PlayersCoop plugin (`story_probe.asi`).
//! Ported from 4PlayersCoop (GPL-3.0-or-later, vyksav).
//! The host owns the hardware snapshot and the plugin chooses which source the title sees.

use super::{PADS, PadState};
use std::sync::LazyLock;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};

#[cfg(windows)]
const ADDRESS: usize = 0x5A52_434F_0000;
#[cfg(windows)]
const MAGIC: u32 = 0x504F_4F43;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Route {
    Keyboard,
    Muted,
    Controller(usize),
}

impl Route {
    fn decode(value: u32) -> Option<Self> {
        match value {
            1 => Some(Self::Keyboard),
            2 => Some(Self::Muted),
            3..=6 => Some(Self::Controller((value - 3) as usize)),
            _ => None,
        }
    }

    pub(super) fn apply(self, pads: &mut [Option<PadState>; PADS]) {
        let reading = match self {
            Self::Controller(slot) => pads[slot],
            Self::Keyboard | Self::Muted => None,
        };
        // Preserve the title's device even during a reassignment or disconnect.
        *pads = [Some(reading.unwrap_or_default()), None, None, None];
    }
}

#[repr(C)]
struct PadReading {
    buttons_and_sticks: AtomicU64,
    look: AtomicU32,
}

#[repr(C)]
struct Page {
    magic: AtomicU32,
    version: AtomicU32,
    route: AtomicU32,
    sequence: AtomicU32,
    connected: AtomicU32,
    pads: [PadReading; PADS],
    camera_route: AtomicU32,
    passenger_combat: AtomicU32,
}

const _: () = {
    assert!(std::mem::size_of::<Page>() == 96);
    assert!(std::mem::offset_of!(Page, pads) == 24);
    assert!(std::mem::offset_of!(Page, camera_route) == 88);
    assert!(std::mem::offset_of!(Page, passenger_combat) == 92);
};

static PAGE: LazyLock<Option<&'static Page>> = LazyLock::new(map);

#[cfg(windows)]
fn map() -> Option<&'static Page> {
    use windows_sys::Win32::System::Memory::{
        MEM_COMMIT, MEM_RESERVE, PAGE_READWRITE, VirtualAlloc,
    };

    if std::env::var_os("VICTORY_SCRIPTHOOK").as_deref() != Some("1".as_ref()) {
        return None;
    }
    // SAFETY: fixed convention shared with story_probe.asi. VirtualAlloc fails
    // safely if already occupied. The page lives for the process lifetime.
    let page = unsafe {
        VirtualAlloc(
            ADDRESS as *const _,
            4096,
            MEM_RESERVE | MEM_COMMIT,
            PAGE_READWRITE,
        )
    };
    if page as usize != ADDRESS {
        return None;
    }
    let page = unsafe { &*page.cast::<Page>() };
    page.version.store(1, Ordering::Relaxed);
    page.magic.store(MAGIC, Ordering::Release);
    Some(page)
}

#[cfg(not(windows))]
fn map() -> Option<&'static Page> {
    None
}

fn pack(pad: PadState) -> (u64, u32) {
    let stick = |v: f32| (v.clamp(-1.0, 1.0) * 32767.0).round() as i16 as u16;
    let trigger = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
    let combined = u64::from(pad.buttons & 0xFFFF)
        | (u64::from(trigger(pad.left_trigger)) << 16)
        | (u64::from(trigger(pad.right_trigger)) << 24)
        | (u64::from(stick(pad.left_x)) << 32)
        | (u64::from(stick(pad.left_y)) << 48);
    let look = u32::from(stick(pad.right_x)) | (u32::from(stick(pad.right_y)) << 16);
    (combined, look)
}

pub(super) fn exchange(pads: &[Option<PadState>; PADS]) -> (Option<Route>, Option<Route>) {
    let Some(page) = *PAGE else {
        return (None, None);
    };
    page.sequence.fetch_add(1, Ordering::SeqCst);
    let mut connected = 0;
    for (index, pad) in pads.iter().enumerate() {
        if let Some(pad) = pad {
            connected |= 1 << index;
            let (combined, look) = pack(*pad);
            page.pads[index]
                .buttons_and_sticks
                .store(combined, Ordering::SeqCst);
            page.pads[index].look.store(look, Ordering::SeqCst);
        }
    }
    page.connected.store(connected, Ordering::SeqCst);
    page.sequence.fetch_add(1, Ordering::SeqCst);
    (
        Route::decode(page.route.load(Ordering::Acquire)),
        Route::decode(page.camera_route.load(Ordering::Acquire)),
    )
}

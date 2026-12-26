#!/usr/bin/env python3
"""Self-contained, idempotent, reversible WinMac performance patcher.

Runs against ANY clean or previously patched WinMac checkout on the user's Mac.
- Checks all anchors before writing any file (atomic preflight).
- Writes every file via temp file + os.replace.
- Rolls back the entire batch on error so the checkout is never left half-patched.
- Records applied patch IDs and file checksums in `<winmac-root>/.leonida-perf-patches.json`
  so WinMac updates that overwrite patched files are detected and cleanly reapplied.
- Outputs JSON when `--json` is passed so Leonida Mod Loader can display real status.

RULE: Never bundle, download, or redistribute Apple's Game Porting Toolkit (GPTK /
D3DMetal). No game files, hashes, retail build numbers, or external repo credits.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable


STATE_FILE = ".leonida-perf-patches.json"
HERE = Path(__file__).resolve().parent
FILES_DIR = HERE / "files"


@dataclass
class Edit:
    rel_path: str
    old: str
    new: str
    sentinel: str
    replace_all: bool = False


@dataclass
class NewFile:
    src_name: str
    rel_path: str


@dataclass
class PatchSpec:
    id: str
    title: str
    env_key: str
    env_value: str
    needs_bridge: bool
    edits: list[Edit] = field(default_factory=list)
    new_files: list[NewFile] = field(default_factory=list)


def atomic_write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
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


def read_norm(path: Path) -> tuple[str, str]:
    raw = path.read_text(encoding="utf-8")
    eol = "\r\n" if "\r\n" in raw else "\n"
    return raw.replace("\r\n", "\n"), eol


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()[:16]


def build_specs() -> list[PatchSpec]:
    return [
        # 1. Fit Series S Memory Pools
        PatchSpec(
            id="series_s_pools",
            title="Fit Series S Memory Pools",
            env_key="WINMAC_SERIES_S_POOLS",
            env_value="fit",
            needs_bridge=False,
            new_files=[NewFile("pools.rs", "crates/winmac-ultrawide/src/pools.rs")],
            edits=[
                Edit(
                    "crates/winmac-ultrawide/src/lib.rs",
                    "mod options;\nmod patches;\nmod sys;",
                    "mod options;\nmod patches;\nmod pools;\nmod sys;",
                    "mod pools;",
                ),
                Edit(
                    "crates/winmac-ultrawide/src/patches.rs",
                    "pub fn patch_list(o: &Options, read: Read) -> Result<Vec<Patch>, Vec<usize>> {\n"
                    "    let mut p = Vec::new();\n"
                    "    if let Some(res) = o.res {\n"
                    "        let ui = ui_size(o).unwrap_or(res);\n"
                    "        p.extend(resolution(res, ui, pool_px(o), o.hosted, read).ok_or_else(Vec::new)?);\n"
                    "    }",
                    "/// The patches of `o`'s output size; `fit_pools`: Series S's pools as that size needs them (`crate::pools`).\n"
                    "pub(crate) fn sized(o: &Options, read: Read, fit_pools: bool) -> Option<Vec<Patch>> {\n"
                    "    let Some(res) = o.res else {\n"
                    "        return Some(Vec::new());\n"
                    "    };\n"
                    "    let ui = ui_size(o).unwrap_or(res);\n"
                    "    let mut p = resolution(res, ui, pool_px(o), o.hosted, read)?;\n"
                    "    if fit_pools {\n"
                    "        crate::pools::fit(&mut p, o, ui);\n"
                    "    }\n"
                    "    Some(p)\n"
                    "}\n\n"
                    "pub fn patch_list(o: &Options, read: Read) -> Result<Vec<Patch>, Vec<usize>> {\n"
                    "    let fit_pools = crate::pools::wanted(&|name| std::env::var(name).ok());\n"
                    "    let mut p = sized(o, read, fit_pools).ok_or_else(Vec::new)?;\n"
                    "    if fit_pools && let Some(line) = crate::pools::line(&p) {\n"
                    "        eprintln!(\"{line}\");\n"
                    "    }",
                    "crate::pools::wanted",
                ),
            ],
        ),
        # 2. Drop Duplicate Pipeline Copies
        PatchSpec(
            id="drop_pipeline_copies",
            title="Drop Duplicate Pipeline Copies",
            env_key="WINMAC_DROP_PIPELINE_COPIES",
            env_value="1",
            needs_bridge=False,
            edits=[
                Edit(
                    "crates/winmac-gpu/src/pipeline/metal.rs",
                    "/// The parts of a render pipeline that is made again for other target formats.\n"
                    "struct VariantSource {\n"
                    "    containers: Vec<Vec<u8>>,",
                    "/// Whether `WINMAC_DROP_PIPELINE_COPIES=1` drops the second copy of each\n"
                    "/// render pipeline's shader containers (rebuilding them from the shader cache\n"
                    "/// only if a render-target variant or rain-layer pipeline is needed).\n"
                    "fn drop_pipeline_copies_on() -> bool {\n"
                    "    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();\n"
                    "    *ON.get_or_init(|| {\n"
                    "        let on = crate::switch::on(\"WINMAC_DROP_PIPELINE_COPIES\");\n"
                    "        if on {\n"
                    "            tracing::info!(\"WINMAC_DROP_PIPELINE_COPIES=1: render pipelines release duplicate container copies\");\n"
                    "        }\n"
                    "        on\n"
                    "    })\n"
                    "}\n\n"
                    "/// Each stage's program as the converter takes it: the translation's container with the root signature `layout`\n"
                    "/// gives that stage.\n"
                    "fn stage_containers(stages: &[(Arc<Shader>, Visibility)], layout: &Layout) -> Option<Vec<Vec<u8>>> {\n"
                    "    stages\n"
                    "        .iter()\n"
                    "        .map(|(s, v)| with_root_signature(&s.translated()?.host.dxil, &layout.root.for_stage(*v).serialize()).ok())\n"
                    "        .collect()\n"
                    "}\n\n"
                    "/// The parts of a render pipeline that is made again for other target formats, beside its programs\n"
                    "/// ([`stage_containers`]).\n"
                    "struct VariantSource {\n"
                    "    /// Kept when `WINMAC_DROP_PIPELINE_COPIES` is off; `None` when dropped and rebuilt via [`stage_containers`].\n"
                    "    containers: Option<Vec<Vec<u8>>>,",
                    "fn drop_pipeline_copies_on()",
                ),
                Edit(
                    "crates/winmac-gpu/src/pipeline/metal.rs",
                    "            let src = self.variant_src.as_ref().filter(|s| s.geometry.is_none() && !s.mesh && s.inputs.is_empty() && s.containers.len() > 1)?;\n"
                    "            let started = std::time::Instant::now();\n"
                    "            let Some(targets) = crate::metal::rain_layer::targets(&src.targets) else {\n"
                    "                tracing::warn!(blend = format_args!(\"{:#x}\", src.targets.blend[0]), \"WINMAC_RAIN_LAYER: drops that blend another way stay in the scene\");\n"
                    "                return None;\n"
                    "            };\n"
                    "            match crate::metal::metal()?.render_pipeline(Program::Vertex(&src.containers[0]), Some(&src.containers[1]), &targets, &[]) {",
                    "            let src = self.variant_src.as_ref().filter(|s| s.geometry.is_none() && !s.mesh && s.inputs.is_empty() && self.stages.len() > 1)?;\n"
                    "            let started = std::time::Instant::now();\n"
                    "            let Some(targets) = crate::metal::rain_layer::targets(&src.targets) else {\n"
                    "                tracing::warn!(blend = format_args!(\"{:#x}\", src.targets.blend[0]), \"WINMAC_RAIN_LAYER: drops that blend another way stay in the scene\");\n"
                    "                return None;\n"
                    "            };\n"
                    "            let owned;\n"
                    "            let containers = match src.containers.as_deref() {\n"
                    "                Some(c) => c,\n"
                    "                None => {\n"
                    "                    owned = stage_containers(&self.stages, &self.layout)?;\n"
                    "                    &owned\n"
                    "                }\n"
                    "            };\n"
                    "            match crate::metal::metal()?.render_pipeline(Program::Vertex(&containers[0]), Some(&containers[1]), &targets, &[]) {",
                    "owned = stage_containers(&self.stages, &self.layout)?;",
                ),
                Edit(
                    "crates/winmac-gpu/src/pipeline/metal.rs",
                    "        let Some(m) = crate::metal::metal() else { return self.handle };\n"
                    "        let first = match &src.geometry {\n"
                    "            Some(gs) => Program::Geometry { vertex: &src.containers[0], geometry: gs },\n"
                    "            None if src.mesh => Program::Mesh(&src.containers[0]),\n"
                    "            None => Program::Vertex(&src.containers[0]),\n"
                    "        };\n"
                    "        let fragment = (src.containers.len() > 1).then(|| src.containers[1].as_slice());",
                    "        let Some(m) = crate::metal::metal() else { return self.handle };\n"
                    "        let owned;\n"
                    "        let containers = match src.containers.as_deref() {\n"
                    "            Some(c) => c,\n"
                    "            None => {\n"
                    "                owned = match stage_containers(&self.stages, &self.layout) {\n"
                    "                    Some(c) => c,\n"
                    "                    None => return self.handle,\n"
                    "                };\n"
                    "                &owned\n"
                    "            }\n"
                    "        };\n"
                    "        let first = match &src.geometry {\n"
                    "            Some(gs) => Program::Geometry { vertex: &containers[0], geometry: gs },\n"
                    "            None if src.mesh => Program::Mesh(&containers[0]),\n"
                    "            None => Program::Vertex(&containers[0]),\n"
                    "        };\n"
                    "        let fragment = containers.get(1).map(Vec::as_slice);",
                    "let fragment = containers.get(1).map(Vec::as_slice);",
                ),
                Edit(
                    "crates/winmac-gpu/src/pipeline/metal.rs",
                    "            variant_src: Some(VariantSource {\n"
                    "                containers: containers.clone(),\n"
                    "                glass: glass.clone(),\n"
                    "                geometry: geometry_bytes,\n"
                    "                mesh: is_mesh,\n"
                    "                targets,\n"
                    "                inputs: inputs.clone(),\n"
                    "            }),",
                    "            variant_src: Some(VariantSource {\n"
                    "                containers: (!drop_pipeline_copies_on()).then_some(containers),\n"
                    "                glass,\n"
                    "                geometry: geometry_bytes,\n"
                    "                mesh: is_mesh,\n"
                    "                targets,\n"
                    "                inputs,\n"
                    "            }),",
                    "(!drop_pipeline_copies_on()).then_some(containers)",
                ),
            ],
        ),
        # 3. Demand-Paged Descriptor Tables
        PatchSpec(
            id="zeroed_slot_tables",
            title="Demand-Paged Descriptor Tables",
            env_key="WINMAC_ZEROED_SLOT_TABLES",
            env_value="1",
            needs_bridge=False,
            edits=[
                Edit(
                    "crates/winmac-gpu/src/descriptor/metal.rs",
                    "impl MetalHeap {",
                    "/// Whether `WINMAC_ZEROED_SLOT_TABLES=1` allocates per-slot descriptor tables\n"
                    "/// lazily from zeroed OS pages instead of eagerly initializing every slot.\n"
                    "fn zeroed_slot_tables_on() -> bool {\n"
                    "    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();\n"
                    "    *ON.get_or_init(|| {\n"
                    "        let on = crate::switch::on(\"WINMAC_ZEROED_SLOT_TABLES\");\n"
                    "        if on {\n"
                    "            tracing::info!(\"WINMAC_ZEROED_SLOT_TABLES=1: descriptor slot tables use demand-paged zeroed memory\");\n"
                    "        }\n"
                    "        on\n"
                    "    })\n"
                    "}\n\n"
                    "fn zeroed_slots(len: usize) -> Box<[AtomicU64]> {\n"
                    "    let words = Box::into_raw(vec![0u64; len].into_boxed_slice());\n"
                    "    const { assert!(align_of::<AtomicU64>() == align_of::<u64>()) };\n"
                    "    unsafe { Box::from_raw(words as *mut [AtomicU64]) }\n"
                    "}\n\n"
                    "fn zeroed_bytes(len: usize) -> Box<[std::sync::atomic::AtomicU8]> {\n"
                    "    let bytes = Box::into_raw(vec![0u8; len].into_boxed_slice());\n"
                    "    const { assert!(align_of::<std::sync::atomic::AtomicU8>() == align_of::<u8>()) };\n"
                    "    unsafe { Box::from_raw(bytes as *mut [std::sync::atomic::AtomicU8]) }\n"
                    "}\n\n"
                    "fn zeroed_usizes(len: usize) -> Box<[std::sync::atomic::AtomicUsize]> {\n"
                    "    let words = Box::into_raw(vec![0usize; len].into_boxed_slice());\n"
                    "    const { assert!(align_of::<std::sync::atomic::AtomicUsize>() == align_of::<usize>()) };\n"
                    "    unsafe { Box::from_raw(words as *mut [std::sync::atomic::AtomicUsize]) }\n"
                    "}\n\n"
                    "impl MetalHeap {",
                    "fn zeroed_slot_tables_on()",
                ),
                Edit(
                    "crates/winmac-gpu/src/descriptor/metal.rs",
                    "        let keys = (0..count).map(|_| AtomicU64::new(0)).collect();\n"
                    "        let slot_wraps = (0..count).map(|_| AtomicU64::new(0)).collect();\n"
                    "        let slot_nulls = (0..count).map(|_| AtomicU64::new(0)).collect();\n"
                    "        let slot_levels = (0..count).map(|_| std::sync::atomic::AtomicU8::new(0)).collect();",
                    "        let lazy_tables = zeroed_slot_tables_on();\n"
                    "        let keys = if lazy_tables { zeroed_slots(count as usize) } else { (0..count).map(|_| AtomicU64::new(0)).collect() };\n"
                    "        let slot_wraps = if lazy_tables { zeroed_slots(count as usize) } else { (0..count).map(|_| AtomicU64::new(0)).collect() };\n"
                    "        let slot_nulls = if lazy_tables { zeroed_slots(count as usize) } else { (0..count).map(|_| AtomicU64::new(0)).collect() };\n"
                    "        let slot_levels = if lazy_tables { zeroed_bytes(count as usize) } else { (0..count).map(|_| std::sync::atomic::AtomicU8::new(0)).collect() };",
                    "let lazy_tables = zeroed_slot_tables_on();",
                ),
                Edit(
                    "crates/winmac-gpu/src/descriptor/metal.rs",
                    "            slot_mip_idents: if sampler { Box::default() } else { (0..count).map(|_| AtomicU64::new(0)).collect() },\n"
                    "            slot_shadows: if !sampler && (cfg!(test) || shadow_uses_on()) {\n"
                    "                (0..count).map(|_| std::sync::atomic::AtomicUsize::new(0)).collect()\n"
                    "            } else {\n"
                    "                Box::default()\n"
                    "            },",
                    "            slot_mip_idents: if sampler {\n"
                    "                Box::default()\n"
                    "            } else if lazy_tables {\n"
                    "                zeroed_slots(count as usize)\n"
                    "            } else {\n"
                    "                (0..count).map(|_| AtomicU64::new(0)).collect()\n"
                    "            },\n"
                    "            slot_shadows: if !sampler && (cfg!(test) || shadow_uses_on()) {\n"
                    "                if lazy_tables {\n"
                    "                    zeroed_usizes(count as usize)\n"
                    "                } else {\n"
                    "                    (0..count).map(|_| std::sync::atomic::AtomicUsize::new(0)).collect()\n"
                    "                }\n"
                    "            } else {\n"
                    "                Box::default()\n"
                    "            },",
                    "else if lazy_tables {\n                zeroed_slots(count as usize)",
                ),
            ],
        ),
        # 4. Fast Shader Container Index
        PatchSpec(
            id="spill_list",
            title="Fast Shader Container Index",
            env_key="WINMAC_SPILL_LIST",
            env_value="1",
            needs_bridge=False,
            edits=[
                Edit(
                    "crates/winmac-gpu/src/pipeline.rs",
                    "#[cfg(any(windows, target_os = \"macos\"))]\nstatic SPILL_DIR: OnceLock<std::path::PathBuf> = OnceLock::new();",
                    "#[cfg(any(windows, target_os = \"macos\"))]\nstatic SPILL_DIR: OnceLock<std::path::PathBuf> = OnceLock::new();\n\n"
                    "#[cfg(any(windows, target_os = \"macos\"))]\n"
                    "fn spill_list_on() -> bool {\n"
                    "    static ON: OnceLock<bool> = OnceLock::new();\n"
                    "    *ON.get_or_init(|| {\n"
                    "        let on = crate::switch::on(\"WINMAC_SPILL_LIST\");\n"
                    "        if on {\n"
                    "            tracing::info!(\"WINMAC_SPILL_LIST=1: spilled shader containers will be listed once at startup\");\n"
                    "        }\n"
                    "        on\n"
                    "    })\n"
                    "}\n\n"
                    "#[cfg(any(windows, target_os = \"macos\"))]\n"
                    "static SPILLED_BEFORE: OnceLock<HashMap<[u8; 32], u64>> = OnceLock::new();\n\n"
                    "#[cfg(any(windows, target_os = \"macos\"))]\n"
                    "fn list_spilled(dir: &std::path::Path) -> HashMap<[u8; 32], u64> {\n"
                    "    let mut found = HashMap::new();\n"
                    "    for shard in std::fs::read_dir(dir).into_iter().flatten().flatten() {\n"
                    "        for file in std::fs::read_dir(shard.path()).into_iter().flatten().flatten() {\n"
                    "            let name = file.file_name();\n"
                    "            let Some(hash) = name.to_str().and_then(|n| n.strip_suffix(\".bin\")).and_then(|n| blake3::Hash::from_hex(n).ok())\n"
                    "            else {\n"
                    "                continue;\n"
                    "            };\n"
                    "            if let Ok(m) = file.metadata() {\n"
                    "                found.insert(*hash.as_bytes(), m.len());\n"
                    "            }\n"
                    "        }\n"
                    "    }\n"
                    "    found\n"
                    "}",
                    "fn spill_list_on()",
                ),
                Edit(
                    "crates/winmac-gpu/src/pipeline.rs",
                    "#[cfg(windows)]\nfn spill(shader: &Shader, full: &[u8; 32]) {\n"
                    "    if let Some(dir) = SPILL_DIR.get() {\n"
                    "        spill_to(dir, shader, full);\n"
                    "    }\n"
                    "}\n\n"
                    "/// [`spill`] into `dir`.\n"
                    "#[cfg(windows)]\nfn spill_to(dir: &std::path::Path, shader: &Shader, full: &[u8; 32]) {\n"
                    "    let path = spill_path(dir, full);\n"
                    "    let there = std::fs::File::open(&path).is_ok();",
                    "#[cfg(windows)]\nfn spill(shader: &Shader, full: &[u8; 32]) {\n"
                    "    if let Some(dir) = SPILL_DIR.get() {\n"
                    "        spill_to(dir, SPILLED_BEFORE.get(), shader, full);\n"
                    "    }\n"
                    "}\n\n"
                    "/// [`spill`] into `dir`, which held `before` when the run started (`None`: not known yet).\n"
                    "#[cfg(windows)]\nfn spill_to(dir: &std::path::Path, before: Option<&HashMap<[u8; 32], u64>>, shader: &Shader, full: &[u8; 32]) {\n"
                    "    let path = spill_path(dir, full);\n"
                    "    let there = match before.and_then(|b| b.get(full)) {\n"
                    "        Some(&size) => size == shader.size as u64,\n"
                    "        None => std::fs::File::open(&path).is_ok(),\n"
                    "    };",
                    "spill_to(dir, SPILLED_BEFORE.get(), shader, full);",
                ),
                Edit(
                    "crates/winmac-gpu/src/pipeline.rs",
                    "            tracing::info!(dir = %spill.display(), \"shader containers kept on disk until translated\");\n"
                    "            let _ = SPILL_DIR.set(spill);",
                    "            tracing::info!(dir = %spill.display(), \"shader containers kept on disk until translated\");\n"
                    "            if SPILL_DIR.set(spill).is_ok() && spill_list_on() {\n"
                    "                let _ = std::thread::Builder::new().name(\"winmac-spill-list\".into()).spawn(|| {\n"
                    "                    let started = std::time::Instant::now();\n"
                    "                    let Some(found) = SPILL_DIR.get().map(|dir| list_spilled(dir)) else { return };\n"
                    "                    tracing::info!(containers = found.len(), ms = started.elapsed().as_millis() as u64, \"shader containers on disk listed\");\n"
                    "                    let _ = SPILLED_BEFORE.set(found);\n"
                    "                });\n"
                    "            }",
                    "if SPILL_DIR.set(spill).is_ok() && spill_list_on()",
                ),
            ],
        ),
        # 5. Spread Texture Cache Sweeps
        PatchSpec(
            id="sweep_spread",
            title="Spread Texture Cache Sweeps",
            env_key="WINMAC_METAL_SWEEP_SPREAD",
            env_value="1",
            needs_bridge=False,
            edits=[
                Edit(
                    "crates/winmac-gpu/src/metal/memory.rs",
                    "    if (run_evict_tex || for_target) && latest_frame > 0 {\n"
                    "        super::texture::evict_unused(latest_frame);\n"
                    "    }",
                    "    if (run_evict_tex || for_target) && latest_frame > 0 {\n"
                    "        // Past its target the memory is let go at once, from all the textures.\n"
                    "        let part = (!for_target && super::texture::sweep_spread_on()).then(|| super::texture::sweep_part(latest_frame));\n"
                    "        super::texture::evict_unused(latest_frame, part);\n"
                    "    }",
                    "super::texture::sweep_spread_on()",
                ),
                Edit(
                    "crates/winmac-gpu/src/metal/memory.rs",
                    "    let evict_tex = frame > 0 && frame.is_multiple_of(15);",
                    "    let evict_tex = frame > 0 && (frame.is_multiple_of(super::texture::SWEEP) || super::texture::sweep_spread_on());",
                    "frame.is_multiple_of(super::texture::SWEEP)",
                ),
                Edit(
                    "crates/winmac-gpu/src/metal/texture.rs",
                    "pub(crate) fn evict_unused(frame: u64) {\n"
                    "    tidy_prepared(frame);\n"
                    "    evict_dead_targets(frame);\n"
                    "    evict_stale_pool();\n"
                    "    evict_remade();\n"
                    "    super::poolheap::frame(frame);\n"
                    "    const UNUSED_HIGH: u64 = 256 << 20;\n"
                    "    const UNUSED_LOW: u64 = 64 << 20;\n"
                    "    const TOTAL_HIGH: u64 = 3 << 30;\n"
                    "    const MIN_AGE: u64 = 30;\n"
                    "    let (live_b, unused_b, mut cands) = {\n"
                    "        let (mut lb, mut ub) = (0u64, 0u64);\n"
                    "        let mut cands: Vec<(u64, (MemoryKey, u64), usize, u64)> = Vec::new();\n"
                    "        for s in TEXTURES.iter() {\n"
                    "            let guard = s.0.read().unwrap_or_else(|e| e.into_inner());\n"
                    "            for (&k, t) in &guard.map {\n"
                    "                if t.target {\n"
                    "                    continue;\n"
                    "                }\n"
                    "                if t.live_slots.load(Ordering::Acquire) > 0 {\n"
                    "                    lb += t.est_bytes;\n"
                    "                } else {\n"
                    "                    ub += t.est_bytes;\n"
                    "                    let lu = t.last_used.load(Ordering::Relaxed);\n"
                    "                    if frame.saturating_sub(lu) >= MIN_AGE {\n"
                    "                        cands.push((lu, k, t.memory, t.est_bytes));\n"
                    "                    }\n"
                    "                }\n"
                    "            }\n"
                    "        }\n"
                    "        (lb, ub, cands)\n"
                    "    };",
                    "pub(crate) const SWEEP: u64 = 15;\n\n"
                    "pub(crate) fn sweep_spread_on() -> bool {\n"
                    "    static ON: OnceLock<bool> = OnceLock::new();\n"
                    "    *ON.get_or_init(|| {\n"
                    "        let on = crate::switch::on(\"WINMAC_METAL_SWEEP_SPREAD\");\n"
                    "        if on {\n"
                    "            tracing::info!(\"WINMAC_METAL_SWEEP_SPREAD=1: the textures are looked through a part a frame\");\n"
                    "        }\n"
                    "        on\n"
                    "    })\n"
                    "}\n\n"
                    "pub(crate) fn sweep_part(frame: u64) -> u64 {\n"
                    "    (frame + SWEEP - 1) % SWEEP\n"
                    "}\n\n"
                    "#[derive(Default)]\n"
                    "struct Sweep {\n"
                    "    live: u64,\n"
                    "    unused: u64,\n"
                    "    cands: Vec<(u64, (MemoryKey, u64), usize, u64)>,\n"
                    "}\n\n"
                    "static SWEEP_US: [AtomicU64; 3] = [const { AtomicU64::new(0) }; 3];\n\n"
                    "fn sweep_took(step: usize, since: std::time::Instant) {\n"
                    "    SWEEP_US[step].fetch_max(since.elapsed().as_micros() as u64, Ordering::Relaxed);\n"
                    "}\n\n"
                    "pub(crate) fn evict_unused(frame: u64, part: Option<u64>) {\n"
                    "    let began = std::time::Instant::now();\n"
                    "    if part.is_none_or(|p| p == SWEEP / 2) {\n"
                    "        tidy_prepared(frame);\n"
                    "        evict_dead_targets(frame);\n"
                    "        evict_stale_pool();\n"
                    "        evict_remade();\n"
                    "        super::poolheap::frame(frame);\n"
                    "        sweep_took(0, began);\n"
                    "    }\n"
                    "    const UNUSED_HIGH: u64 = 256 << 20;\n"
                    "    const UNUSED_LOW: u64 = 64 << 20;\n"
                    "    const TOTAL_HIGH: u64 = 3 << 30;\n"
                    "    const MIN_AGE: u64 = 30;\n"
                    "    static FOUND: Mutex<Option<Sweep>> = Mutex::new(None);\n"
                    "    let began = std::time::Instant::now();\n"
                    "    let mut found = FOUND.lock().unwrap_or_else(|e| e.into_inner());\n"
                    "    if part.is_none_or(|p| p == 0) {\n"
                    "        *found = None;\n"
                    "    }\n"
                    "    {\n"
                    "        let Sweep { live: lb, unused: ub, cands } = found.get_or_insert_default();\n"
                    "        for (_, s) in TEXTURES.iter().enumerate().filter(|(i, _)| part.is_none_or(|p| *i as u64 % SWEEP == p)) {\n"
                    "            let guard = s.0.read().unwrap_or_else(|e| e.into_inner());\n"
                    "            for (&k, t) in &guard.map {\n"
                    "                if t.target {\n"
                    "                    continue;\n"
                    "                }\n"
                    "                if t.live_slots.load(Ordering::Acquire) > 0 {\n"
                    "                    *lb += t.est_bytes;\n"
                    "                } else {\n"
                    "                    *ub += t.est_bytes;\n"
                    "                    let lu = t.last_used.load(Ordering::Relaxed);\n"
                    "                    if frame.saturating_sub(lu) >= MIN_AGE {\n"
                    "                        cands.push((lu, k, t.memory, t.est_bytes));\n"
                    "                    }\n"
                    "                }\n"
                    "            }\n"
                    "        }\n"
                    "    }\n"
                    "    sweep_took(1, began);\n"
                    "    if part.is_some_and(|p| p + 1 != SWEEP) {\n"
                    "        return;\n"
                    "    }\n"
                    "    let Sweep { live: live_b, unused: unused_b, mut cands } = found.take().unwrap_or_default();\n"
                    "    drop(found);\n"
                    "    let began = std::time::Instant::now();\n"
                    "    if frame.is_multiple_of(40 * SWEEP) {\n"
                    "        let [tidy, look, go] = SWEEP_US.each_ref().map(|us| us.swap(0, Ordering::Relaxed) as f64 / 1000.0);\n"
                    "        tracing::info!(frame, spread = part.is_some(), tidy_ms = tidy, look_ms = look, let_go_ms = go, unused = cands.len(), \"texture sweep: the longest of each step in one frame\");\n"
                    "    }",
                    "pub(crate) fn sweep_spread_on()",
                ),
            ],
        ),
        # 6. Zero-Allocation Stream Fixups
        PatchSpec(
            id="fast_stream_resolve",
            title="Zero-Allocation Stream Fixups",
            env_key="WINMAC_FAST_STREAM_RESOLVE",
            env_value="1",
            needs_bridge=False,
            edits=[
                Edit(
                    "crates/winmac-gpu/src/metal/memory.rs",
                    "/// Wraps by their start.\nstatic WRAPS: RwLock<BTreeMap<usize, Wrap>> = RwLock::new(BTreeMap::new());",
                    "fn wrapped_run_end_in(map: &BTreeMap<usize, Wrap>, at: usize) -> Option<usize> {\n"
                    "    let (&start, w) = map.range(..=at).next_back()?;\n"
                    "    let mut end = start.saturating_add(w.len);\n"
                    "    if at >= end {\n"
                    "        return None;\n"
                    "    }\n"
                    "    while let Some(next) = map.get(&end) {\n"
                    "        if next.len == 0 {\n"
                    "            break;\n"
                    "        }\n"
                    "        let next_end = end.saturating_add(next.len);\n"
                    "        if next_end == end {\n"
                    "            break;\n"
                    "        }\n"
                    "        end = next_end;\n"
                    "    }\n"
                    "    Some(end)\n"
                    "}\n\n"
                    "pub(crate) fn wrapped_run_end(at: usize) -> Option<usize> {\n"
                    "    let map = WRAPS.read().unwrap_or_else(|e| e.into_inner());\n"
                    "    wrapped_run_end_in(&map, at)\n"
                    "}\n\n"
                    "/// Wraps by their start.\nstatic WRAPS: RwLock<BTreeMap<usize, Wrap>> = RwLock::new(BTreeMap::new());",
                    "pub(crate) fn wrapped_run_end(",
                ),
                Edit(
                    "crates/winmac-gpu/src/descriptor/metal.rs",
                    "impl MetalHeap {",
                    "/// Whether `WINMAC_FAST_STREAM_RESOLVE=1` skips redundant `VirtualQuery` calls\n"
                    "/// across contiguous wrapped memory runs during descriptor sync.\n"
                    "fn fast_stream_resolve_on() -> bool {\n"
                    "    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();\n"
                    "    *ON.get_or_init(|| {\n"
                    "        let on = crate::switch::on(\"WINMAC_FAST_STREAM_RESOLVE\");\n"
                    "        if on {\n"
                    "            tracing::info!(\"WINMAC_FAST_STREAM_RESOLVE=1: fast wrapped-run lookup & zero-alloc stream resolve enabled\");\n"
                    "        }\n"
                    "        on\n"
                    "    })\n"
                    "}\n\n"
                    "impl MetalHeap {",
                    "fn fast_stream_resolve_on()",
                ),
                Edit(
                    "crates/winmac-gpu/src/descriptor/metal.rs",
                    "                let (end, ok) = crate::host::source_region(at as usize);",
                    "                let (end, ok) = if fast_stream_resolve_on() {\n"
                    "                    match crate::metal::memory::wrapped_run_end(at as usize) {\n"
                    "                        Some(end) => (end, true),\n"
                    "                        None => crate::host::source_region(at as usize),\n"
                    "                    }\n"
                    "                } else {\n"
                    "                    crate::host::source_region(at as usize)\n"
                    "                };",
                    "if fast_stream_resolve_on() {\n                    match crate::metal::memory::wrapped_run_end",
                    replace_all=True,
                ),
                Edit(
                    "crates/winmac-gpu/src/metal/stream.rs",
                    "        let mut last_root: Option<(u64, (Handle, u64, u64, u64, Option<u32>))> = None;\n"
                    "        let now: Vec<(Handle, u64, u64, u64, Option<u32>)> = self",
                    "        static FAST_RESOLVE: std::sync::OnceLock<bool> = std::sync::OnceLock::new();\n"
                    "        let mut last_root: Option<(u64, (Handle, u64, u64, u64, Option<u32>))> = None;\n"
                    "        if *FAST_RESOLVE.get_or_init(|| crate::switch::on(\"WINMAC_FAST_STREAM_RESOLVE\")) {\n"
                    "            let mut out: Option<(Vec<u64>, Vec<u128>)> = None;\n"
                    "            for f in &self.fixups {\n"
                    "                let (handle, offset, wrap_offset, gpu, id) =\n"
                    "                    if matches!(f.fix, Fix::PairIndex { .. } | Fix::WrapOffset { .. }) {\n"
                    "                        if let Some((va, res)) = last_root && va == f.va {\n"
                    "                            res\n"
                    "                        } else {\n"
                    "                            let res = resolve(f.va, f.len, true);\n"
                    "                            last_root = Some((f.va, res));\n"
                    "                            res\n"
                    "                        }\n"
                    "                    } else {\n"
                    "                        resolve(f.va, f.len, false)\n"
                    "                    };\n"
                    "                let (cur_words, cur_bytes): (&[u64], &[u128]) = match out.as_ref() {\n"
                    "                    Some((w, b)) => (w, b),\n"
                    "                    None => (&self.words, &self.bytes),\n"
                    "                };\n"
                    "                let differs = match f.fix {\n"
                    "                    Fix::Place { handle: h, offset: o } => cur_words[h] != handle || cur_words[o] != offset,\n"
                    "                    Fix::Gpu { word } => cur_words[word] != gpu,\n"
                    "                    Fix::Bytes { unit, byte } => read_u64(cur_bytes, unit, byte) != gpu,\n"
                    "                    Fix::PairIndex { unit, byte, first, uav } => read_u32(cur_bytes, unit, byte) != super::pages::pair_index_of(first, id) + u32::from(uav),\n"
                    "                    Fix::WrapOffset { unit, byte } => read_u32(cur_bytes, unit, byte) != wrap_offset as u32,\n"
                    "                };\n"
                    "                if !differs { continue; }\n"
                    "                let (words, bytes) = out.get_or_insert_with(|| (self.words.clone(), self.bytes.clone()));\n"
                    "                match f.fix {\n"
                    "                    Fix::Place { handle: h, offset: o } => (words[h], words[o]) = (handle, offset),\n"
                    "                    Fix::Gpu { word } => words[word] = gpu,\n"
                    "                    Fix::Bytes { unit, byte } => unsafe { bytes.as_mut_ptr().cast::<u8>().add(unit * 16 + byte).cast::<u64>().write_unaligned(gpu); },\n"
                    "                    Fix::PairIndex { unit, byte, first, uav } => unsafe { let v = super::pages::pair_index_of(first, id) + u32::from(uav); bytes.as_mut_ptr().cast::<u8>().add(unit * 16 + byte).cast::<u32>().write_unaligned(v); },\n"
                    "                    Fix::WrapOffset { unit, byte } => unsafe { bytes.as_mut_ptr().cast::<u8>().add(unit * 16 + byte).cast::<u32>().write_unaligned(wrap_offset as u32); },\n"
                    "                }\n"
                    "            }\n"
                    "            let (mut words, bytes) = out?;\n"
                    "            let base = bytes.as_ptr() as u64;\n"
                    "            for &(word, at) in &self.patches {\n"
                    "                words[word] = base + at as u64 * 16;\n"
                    "            }\n"
                    "            return Some((words, bytes));\n"
                    "        }\n"
                    "        let now: Vec<(Handle, u64, u64, u64, Option<u32>)> = self",
                    "WINMAC_FAST_STREAM_RESOLVE",
                ),
            ],
        ),
        # 7. Constant-Time Texture Row Bounds
        PatchSpec(
            id="fast_row_bounds",
            title="Constant-Time Texture Row Bounds",
            env_key="WINMAC_FAST_ROW_BOUNDS",
            env_value="1",
            needs_bridge=False,
            edits=[
                Edit(
                    "crates/winmac-formats/src/texture.rs",
                    "    pub fn touched_rows(",
                    "    /// Tight `[lo, hi)` byte span of one row's elements relative to its row base.\n"
                    "    /// Uses O(1) endpoints when `WINMAC_FAST_ROW_BOUNDS=1`, or scans every column otherwise.\n"
                    "    fn row_column_bounds(&self, m: &Mip) -> Option<(usize, usize)> {\n"
                    "        static FAST: std::sync::OnceLock<bool> = std::sync::OnceLock::new();\n"
                    "        let n = self.desc.element_bytes as usize;\n"
                    "        if self.desc.swizzle == Swizzle::LINEAR {\n"
                    "            return Some((0, m.width as usize * n));\n"
                    "        }\n"
                    "        if *FAST.get_or_init(|| std::env::var(\"WINMAC_FAST_ROW_BOUNDS\").is_ok_and(|v| v == \"1\")) {\n"
                    "            let last = m.width.checked_sub(1)?;\n"
                    "            return Some((self.column(m, 0) as usize, self.column(m, last) as usize + n));\n"
                    "        }\n"
                    "        let (mut lo, mut hi) = (usize::MAX, 0usize);\n"
                    "        for x in 0..m.width {\n"
                    "            let c = self.column(m, x) as usize;\n"
                    "            lo = lo.min(c);\n"
                    "            hi = hi.max(c + n);\n"
                    "        }\n"
                    "        (lo < hi).then_some((lo, hi))\n"
                    "    }\n\n"
                    "    pub fn touched_rows(",
                    "fn row_column_bounds(&self, m: &Mip)",
                ),
                Edit(
                    "crates/winmac-formats/src/texture.rs",
                    "        let (lo, hi) = if linear {\n"
                    "            (0, m.width as usize * n)\n"
                    "        } else {\n"
                    "            let (mut lo, mut hi) = (usize::MAX, 0usize);\n"
                    "            for x in 0..m.width {\n"
                    "                let c = self.column(m, x) as usize;\n"
                    "                lo = lo.min(c);\n"
                    "                hi = hi.max(c + n);\n"
                    "            }\n"
                    "            if lo >= hi {\n"
                    "                return None;\n"
                    "            }\n"
                    "            (lo, hi)\n"
                    "        };",
                    "        let (lo, hi) = self.row_column_bounds(m)?;",
                    "let (lo, hi) = self.row_column_bounds(m)?;",
                    replace_all=True,
                ),
            ],
        ),
        # 8. Adaptive Lamp Shadows
        PatchSpec(
            id="lamp_shadows",
            title="Adaptive Lamp Shadows",
            env_key="WINMAC_LAMP_SHADOWS",
            env_value="3",
            needs_bridge=False,
            new_files=[NewFile("lamps.rs", "crates/winmac-gpu/src/lamps.rs")],
            edits=[
                Edit(
                    "crates/winmac-gpu/src/lib.rs",
                    "pub mod frame;",
                    "pub mod frame;\npub mod lamps;",
                    "pub mod lamps;",
                ),
                Edit(
                    "crates/winmac-gpu/src/metal/mod.rs",
                    "        p.cpu_ns += args.cpu_ns;",
                    "        p.cpu_ns += args.cpu_ns;\n        crate::lamps::frame(GPU_NS.load(Ordering::Relaxed));",
                    "crate::lamps::frame(",
                ),
                Edit(
                    "apps/winmac/src/run.rs",
                    "    // macOS port: the longest step the title's clamped timers take in a",
                    "    // macOS port: how many lamps get a new shadow map in a frame (`WINMAC_LAMP_SHADOWS`).\n"
                    "    #[cfg(windows)]\n"
                    "    unsafe { winmac_gpu::lamps::find(image.base() as usize) };\n"
                    "    // macOS port: the longest step the title's clamped timers take in a",
                    "winmac_gpu::lamps::find(",
                ),
            ],
        ),
        # 9. Raise Rosetta Fault Thread Priority
        PatchSpec(
            id="fault_priority",
            title="Raise Rosetta Fault Thread Priority",
            env_key="WINMAC_FAULT_PRIORITY",
            env_value="1",
            needs_bridge=True,
            new_files=[NewFile("fault-priority.h", "tools/metal/bridge/fault-priority.h")],
            edits=[
                Edit(
                    "tools/macos/metal-bridge.sh",
                    '#include "frame-pace.h"',
                    '#include "fault-priority.h"\n#include "frame-pace.h"',
                    '#include "fault-priority.h"',
                ),
                Edit(
                    "tools/macos/metal-bridge.sh",
                    "            queue = [device newCommandQueueWithMaxCommandBufferCount:256];",
                    "            queue = [device newCommandQueueWithMaxCommandBufferCount:256];\n            fault_priority();",
                    "fault_priority();",
                ),
            ],
        ),
        # 10. Compute Clamp Barrier
        PatchSpec(
            id="clamp_barrier",
            title="Compute Clamp Barrier",
            env_key="WINMAC_MTL4_CLAMP_BARRIER",
            env_value="1",
            needs_bridge=True,
            edits=[
                Edit(
                    "tools/metal/bridge/mtl4-cmd-state.h",
                    "static int mtl4_rt_split_n(void)",
                    "static int mtl4_clamp_barrier_on(void)\n"
                    "{\n"
                    "    static int on = -1;\n"
                    "    if (on < 0) {\n"
                    "        const char *e = getenv(\"WINMAC_MTL4_CLAMP_BARRIER\");\n"
                    "        on = (e && strcmp(e, \"1\") == 0) ? 1 : 0;\n"
                    "    }\n"
                    "    return on;\n"
                    "}\n\n"
                    "static int mtl4_rt_split_n(void)",
                    "mtl4_clamp_barrier_on",
                ),
                Edit(
                    "tools/metal/bridge/mtl4-cmd-submit.h",
                    "        const int rt_split = mtl4_rt_split_n();",
                    "        const int rt_split = mtl4_rt_split_n();\n        const int clamp_barrier = mtl4_clamp_barrier_on();",
                    "clamp_barrier = mtl4_clamp_barrier_on()",
                ),
                Edit(
                    "tools/metal/bridge/mtl4-cmd-submit.h",
                    "                            if (profile_cpu) atomic_fetch_add(&ind_clamp_batches, 1);\n"
                    "                            // End and restart compute encoder so the indirect command processor\n"
                    "                            // sees clamped arguments written to `scratch`.\n"
                    "                            M4_END_CE4();\n"
                    "                            M4_PREP_DISPATCH();\n"
                    "                            if (!ok) break;",
                    "                            if (profile_cpu) atomic_fetch_add(&ind_clamp_batches, 1);\n"
                    "                            if (clamp_barrier) {\n"
                    "                                [ce4 barrierAfterEncoderStages:MTLStageDispatch\n"
                    "                                           beforeEncoderStages:MTLStageDispatch\n"
                    "                                             visibilityOptions:MTL4VisibilityOptionDevice];\n"
                    "                                M4_RESET_C();\n"
                    "                            } else {\n"
                    "                                M4_END_CE4();\n"
                    "                                M4_PREP_DISPATCH();\n"
                    "                                if (!ok) break;\n"
                    "                            }",
                    "if (clamp_barrier) {",
                ),
            ],
        ),
        # 11. Reuse Startup MetalFX Scaler
        PatchSpec(
            id="reuse_mfx_prewarm",
            title="Reuse Startup MetalFX Scaler",
            env_key="WINMAC_REUSE_MFX_PREWARM",
            env_value="1",
            needs_bridge=True,
            edits=[
                Edit(
                    "tools/macos/metal-bridge.sh",
                    "static id<MTLFXTemporalScaler> prewarmed;",
                    "static id prewarmed;\nstatic int prewarmed_four;\nstatic id mtl4_make_temporal_scaler(struct mfx_temporal_key key);",
                    "prewarmed_four",
                ),
                Edit(
                    "tools/macos/metal-bridge.sh",
                    "            id<MTLFXTemporalScaler> ready = [mfx_descriptor(key) newTemporalScalerWithDevice:selected];\n"
                    "            pthread_mutex_lock(&prewarm_lock);\n"
                    "            if (ready && !prewarm_consumed) {\n"
                    "                prewarmed = ready;\n"
                    "                prewarm_device = selected;\n"
                    "            }",
                    "            id ready = mtl4_make_temporal_scaler(key);\n"
                    "            int four = ready != nil;\n"
                    "            if (!ready) ready = [mfx_descriptor(key) newTemporalScalerWithDevice:selected];\n"
                    "            pthread_mutex_lock(&prewarm_lock);\n"
                    "            if (ready && !prewarm_consumed) {\n"
                    "                prewarmed = ready;\n"
                    "                prewarmed_four = four;\n"
                    "                prewarm_device = selected;\n"
                    "            }",
                    "mtl4_make_temporal_scaler(key)",
                ),
                Edit(
                    "tools/macos/metal-bridge.sh",
                    "static id<MTLFXTemporalScaler> mfx_take_prewarmed(struct mfx_temporal_key want)\n"
                    "{\n"
                    "    pthread_mutex_lock(&prewarm_lock);\n"
                    "    // The one being made is the one wanted: the rest of its making is shorter than making a second beside it.\n"
                    "    while (prewarm_making && !prewarm_consumed && !memcmp(&prewarm_key, &want, sizeof(want)))\n"
                    "        pthread_cond_wait(&prewarm_done, &prewarm_lock);\n"
                    "    prewarm_consumed = 1;\n"
                    "    id<MTLFXTemporalScaler> ready = prewarmed;",
                    "static id mfx_take_prewarmed(struct mfx_temporal_key want, int four)\n"
                    "{\n"
                    "    pthread_mutex_lock(&prewarm_lock);\n"
                    "    while (prewarm_making && !prewarm_consumed && !memcmp(&prewarm_key, &want, sizeof(want)))\n"
                    "        pthread_cond_wait(&prewarm_done, &prewarm_lock);\n"
                    "    if (prewarmed && prewarmed_four != four) {\n"
                    "        pthread_mutex_unlock(&prewarm_lock);\n"
                    "        return nil;\n"
                    "    }\n"
                    "    prewarm_consumed = 1;\n"
                    "    id ready = prewarmed;",
                    "mfx_take_prewarmed(struct mfx_temporal_key want, int four)",
                ),
                Edit(
                    "tools/macos/metal-bridge.sh",
                    "mfx_take_prewarmed(want)",
                    "mfx_take_prewarmed(want, 0)",
                    "mfx_take_prewarmed(want, 0)",
                ),
                Edit(
                    "tools/metal/bridge/mtl4-cmd-submit.h",
                    "mfx_take_prewarmed(want)",
                    "mfx_take_prewarmed(want, 0)",
                    "mfx_take_prewarmed(want, 0)",
                ),
                Edit(
                    "tools/metal/bridge/mtl4-fx.h",
                    "static id mtl4_get_temporal_scaler(",
                    "static int reuse_mfx_prewarm_on(void)\n"
                    "{\n"
                    "    static int on = -1;\n"
                    "    if (on < 0) {\n"
                    "        const char *v = getenv(\"WINMAC_REUSE_MFX_PREWARM\");\n"
                    "        on = (v && v[0] == '1' && v[1] == '\\0') ? 1 : 0;\n"
                    "    }\n"
                    "    return on;\n"
                    "}\n\n"
                    "static id mtl4_make_temporal_scaler(struct mfx_temporal_key key)\n"
                    "{\n"
                    "    if (!reuse_mfx_prewarm_on()) return nil;\n"
                    "    if (@available(macOS 26.0, *)) {\n"
                    "#ifdef WINMAC_HAVE_FSR4\n"
                    "        if (fsr4_requested()) return nil;\n"
                    "#endif\n"
                    "        if (!mtl4_fx_is_ready || !mtl4_fx_compiler || !mtl4_fx_enabled() || ![MTLFXTemporalScalerDescriptor supportsMetal4FX:device]) return nil;\n"
                    "        return [mfx_descriptor(key) newTemporalScalerWithDevice:device compiler:(id<MTL4Compiler>)mtl4_fx_compiler];\n"
                    "    }\n"
                    "    return nil;\n"
                    "}\n\n"
                    "static id mtl4_get_temporal_scaler(",
                    "reuse_mfx_prewarm_on",
                ),
                Edit(
                    "tools/metal/bridge/mtl4-fx.h",
                    "id<MTL4FXTemporalScaler> s4 = [md newTemporalScalerWithDevice:device compiler:(id<MTL4Compiler>)mtl4_fx_compiler];",
                    "id<MTL4FXTemporalScaler> s4 = (reuse_mfx_prewarm_on() ? mfx_take_prewarmed(want, 1) : nil)\n"
                    "        ?: [md newTemporalScalerWithDevice:device compiler:(id<MTL4Compiler>)mtl4_fx_compiler];",
                    "mfx_take_prewarmed(want, 1)",
                ),
            ],
        ),
    ]


def load_state(root: Path) -> dict:
    path = root / STATE_FILE
    if not path.is_file():
        return {"version": 1, "applied": {}}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict) and isinstance(data.get("applied"), dict):
            return data
    except Exception:
        pass
    return {"version": 1, "applied": {}}


def save_state(root: Path, state: dict) -> None:
    atomic_write(root / STATE_FILE, json.dumps(state, indent=2, sort_keys=True) + "\n")


def patch_status(root: Path, spec: PatchSpec, state: dict) -> tuple[str, str]:
    """Returns (status, detail) where status is one of:
    applied | not_applied | updated_overwritten | incompatible | partial
    """
    present = 0
    applicable = 0
    total = len(spec.new_files) + len(spec.edits)
    missing_reasons: list[str] = []

    for nf in spec.new_files:
        target = root / nf.rel_path
        if target.is_file():
            present += 1
        elif (FILES_DIR / nf.src_name).is_file():
            applicable += 1
        else:
            missing_reasons.append(f"bundled file missing: {nf.src_name}")

    for edit in spec.edits:
        target = root / edit.rel_path
        if not target.is_file():
            missing_reasons.append(f"missing {edit.rel_path}")
            continue
        text, _ = read_norm(target)
        if edit.sentinel in text:
            present += 1
        elif edit.old in text:
            applicable += 1
        else:
            missing_reasons.append(f"anchor changed in {edit.rel_path}")

    was_recorded = spec.id in state.get("applied", {})
    if present == total:
        return "applied", "Installed in WinMac"
    if present + applicable == total:
        if present > 0:
            return "partial", f"{present}/{total} hunks already present"
        if was_recorded:
            return "updated_overwritten", "WinMac update replaced this patch; click Apply Patches to reapply"
        return "not_applied", "Ready to apply"
    return "incompatible", "; ".join(missing_reasons[:2]) or "Incompatible WinMac layout"


def apply_batch(root: Path, specs: list[PatchSpec], dry_run: bool) -> dict:
    state = load_state(root)
    applied_ids: list[str] = []
    skipped_ids: list[str] = []
    failed: dict[str, str] = {}
    needs_bridge = False

    # Preflight: validate every target patch and capture rollback snapshots.
    snapshots: dict[Path, bytes | None] = {}
    to_apply: list[PatchSpec] = []
    for spec in specs:
        st, detail = patch_status(root, spec, state)
        if st == "applied":
            skipped_ids.append(spec.id)
            state["applied"][spec.id] = {"env_key": spec.env_key, "needs_bridge": spec.needs_bridge}
        elif st in ("not_applied", "updated_overwritten", "partial"):
            to_apply.append(spec)
        else:
            failed[spec.id] = detail

    if dry_run:
        return {
            "ok": not failed,
            "applied": [s.id for s in to_apply],
            "skipped": skipped_ids,
            "failed": failed,
            "needs_bridge": any(s.needs_bridge for s in to_apply),
            "needs_rebuild": bool(to_apply),
            "dry_run": True,
        }

    # Execute atomically with full rollback on error.
    try:
        for spec in to_apply:
            for nf in spec.new_files:
                dst = root / nf.rel_path
                if dst not in snapshots:
                    snapshots[dst] = dst.read_bytes() if dst.is_file() else None
                if not dst.is_file():
                    dst.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(FILES_DIR / nf.src_name, dst)

            for edit in spec.edits:
                dst = root / edit.rel_path
                if dst not in snapshots:
                    snapshots[dst] = dst.read_bytes() if dst.is_file() else None
                text, eol = read_norm(dst)
                if edit.sentinel in text:
                    continue
                if edit.old not in text:
                    raise RuntimeError(f"{spec.id}: anchor missing in {edit.rel_path}")
                updated = text.replace(edit.old, edit.new) if edit.replace_all else text.replace(edit.old, edit.new, 1)
                atomic_write(dst, updated.replace("\n", eol))

            applied_ids.append(spec.id)
            if spec.needs_bridge:
                needs_bridge = True
            state["applied"][spec.id] = {
                "env_key": spec.env_key,
                "needs_bridge": spec.needs_bridge,
            }
        save_state(root, state)
    except Exception as exc:
        # Roll back every modified/created file so WinMac is never left inconsistent.
        for path, original in reversed(list(snapshots.items())):
            try:
                if original is None:
                    if path.exists():
                        path.unlink()
                else:
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(original)
            except OSError:
                pass
        return {
            "ok": False,
            "applied": [],
            "skipped": skipped_ids,
            "failed": {"batch": str(exc)},
            "needs_bridge": False,
            "needs_rebuild": False,
        }

    return {
        "ok": not failed,
        "applied": applied_ids,
        "skipped": skipped_ids,
        "failed": failed,
        "needs_bridge": needs_bridge,
        "needs_rebuild": bool(applied_ids),
    }


def revert_batch(root: Path, specs: list[PatchSpec], dry_run: bool) -> dict:
    state = load_state(root)
    reverted_ids: list[str] = []
    skipped_ids: list[str] = []
    failed: dict[str, str] = {}
    needs_bridge = False

    snapshots: dict[Path, bytes | None] = {}
    try:
        for spec in specs:
            st, _ = patch_status(root, spec, state)
            if st == "not_applied" and spec.id not in state.get("applied", {}):
                skipped_ids.append(spec.id)
                continue

            changed_any = False
            can_revert_all = True
            for edit in spec.edits:
                dst = root / edit.rel_path
                if not dst.is_file():
                    continue
                text, _ = read_norm(dst)
                if edit.sentinel in text and edit.new not in text:
                    can_revert_all = False
                    failed[spec.id] = f"Cannot safely auto-revert modified hunk in {edit.rel_path}; runtime switch stays off"
                    break
            if not can_revert_all:
                continue

            if not dry_run:
                for edit in reversed(spec.edits):
                    dst = root / edit.rel_path
                    if not dst.is_file():
                        continue
                    text, eol = read_norm(dst)
                    if edit.new in text:
                        if dst not in snapshots:
                            snapshots[dst] = dst.read_bytes()
                        updated = text.replace(edit.new, edit.old) if edit.replace_all else text.replace(edit.new, edit.old, 1)
                        atomic_write(dst, updated.replace("\n", eol))
                        changed_any = True
                for nf in spec.new_files:
                    dst = root / nf.rel_path
                    if dst.is_file():
                        if dst not in snapshots:
                            snapshots[dst] = dst.read_bytes()
                        dst.unlink()
                        changed_any = True
                state.get("applied", {}).pop(spec.id, None)
            if changed_any or st == "applied":
                reverted_ids.append(spec.id)
                if spec.needs_bridge:
                    needs_bridge = True
            else:
                skipped_ids.append(spec.id)
        if not dry_run:
            save_state(root, state)
    except Exception as exc:
        for path, original in reversed(list(snapshots.items())):
            try:
                if original is None:
                    if path.exists():
                        path.unlink()
                else:
                    path.write_bytes(original)
            except OSError:
                pass
        return {
            "ok": False,
            "reverted": [],
            "skipped": skipped_ids,
            "failed": {"batch": str(exc)},
            "needs_bridge": False,
            "needs_rebuild": False,
        }

    return {
        "ok": not failed,
        "reverted": reverted_ids,
        "skipped": skipped_ids,
        "failed": failed,
        "needs_bridge": needs_bridge,
        "needs_rebuild": bool(reverted_ids),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Automatic WinMac performance patcher")
    parser.add_argument("--root", required=True, help="Path to user's WinMac folder")
    parser.add_argument("--action", choices=["status", "apply", "revert"], default="status")
    parser.add_argument("--patches", default="", help="Comma-separated patch IDs")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    all_specs = build_specs()
    spec_map = {s.id: s for s in all_specs}

    if not (root / "tools/macos/metal-bridge.sh").is_file():
        payload = {"ok": False, "error": f"Not a valid WinMac folder: {root}"}
        print(json.dumps(payload) if args.json else payload["error"], file=sys.stderr if not args.json else sys.stdout)
        return 1

    if args.action == "status":
        state = load_state(root)
        statuses = {}
        for spec in all_specs:
            st, detail = patch_status(root, spec, state)
            statuses[spec.id] = {
                "status": st,
                "detail": detail,
                "env_key": spec.env_key,
                "needs_bridge": spec.needs_bridge,
            }
        payload = {"ok": True, "root": str(root), "patches": statuses}
        if args.json:
            print(json.dumps(payload))
        else:
            for pid, info in statuses.items():
                print(f"{pid:24s} {info['status']:20s} {info['detail']}")
        return 0

    requested = [p.strip() for p in args.patches.split(",") if p.strip()]
    unknown = [p for p in requested if p not in spec_map]
    if unknown:
        payload = {"ok": False, "error": f"Unknown patch ID(s): {', '.join(unknown)}"}
        print(json.dumps(payload) if args.json else payload["error"], file=sys.stderr if not args.json else sys.stdout)
        return 2

    selected = [spec_map[p] for p in requested]
    result = apply_batch(root, selected, args.dry_run) if args.action == "apply" else revert_batch(root, selected, args.dry_run)
    if args.json:
        print(json.dumps(result))
    else:
        print(json.dumps(result, indent=2))
    return 0 if result.get("ok") else 1


if __name__ == "__main__":
    raise SystemExit(main())

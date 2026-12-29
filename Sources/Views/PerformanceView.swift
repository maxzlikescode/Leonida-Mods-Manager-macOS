import Darwin
import SwiftUI

private enum PerformanceTab: String, CaseIterable, Identifiable {
    case patches = "Optional Patches"
    case settings = "Graphics & Performance Settings"

    var id: String { rawValue }
}

private enum ImpactKind {
    case measured(String)
    case expected(String)

    var label: String {
        switch self {
        case .measured(let text): return "Measured · \(text)"
        case .expected(let text): return "Expected · \(text)"
        }
    }

    var isMeasured: Bool {
        if case .measured = self { return true }
        return false
    }
}

private enum DiskPatchStatus: String {
    case unknown
    case applied
    case notApplied = "not_applied"
    case updatedOverwritten = "updated_overwritten"
    case partial
    case incompatible
}

private struct DiskPatchInfo {
    let status: DiskPatchStatus
    let detail: String
    let needsBridge: Bool
}

private struct PatchDescriptor: Identifiable {
    let id: String
    let defaultsKey: String
    let envKey: String
    let title: String
    let summary: String
    let compatibility: String
    let impact: ImpactKind
    let requiresSpill: Bool

    init(
        id: String,
        defaultsKey: String,
        envKey: String,
        title: String,
        summary: String,
        compatibility: String,
        impact: ImpactKind,
        requiresSpill: Bool = false
    ) {
        self.id = id
        self.defaultsKey = defaultsKey
        self.envKey = envKey
        self.title = title
        self.summary = summary
        self.compatibility = compatibility
        self.impact = impact
        self.requiresSpill = requiresSpill
    }
}

private struct PatchGroup: Identifiable {
    let id: String
    let title: String
    let systemImage: String
    let patches: [PatchDescriptor]
}

/// Performance section with two internal tabs:
/// 1. Patches (default): gated by a one-time consent screen ("Apply Patches?").
///    After accepting consent, all individual patches start DISABLED and are only
///    applied to the user's own WinMac folder when enabled and applied via the
///    persistent "Apply Patches" button.
/// 2. Graphics & Performance Settings: conventional resolution, upscaling, memory, and world controls.
struct PerformanceView: View {
    @ObservedObject var store: ModStore
    @AppStorage("perfPatchesConsentAccepted") private var patchesConsentAccepted = false
    @State private var activeTab: PerformanceTab = .patches
    @State private var statusMessage = ""
    @State private var statusIsWarning = false

    // Automatic patcher state
    @State private var diskStatuses: [String: DiskPatchInfo] = [:]
    @State private var isCheckingStatus = false
    @State private var isApplyingPatches = false
    @State private var patcherError: String?

    // Tab 1 — Experimental Patches (EVERY patch starts DISABLED by default)
    @AppStorage("perfOptIn_series_s_pools") private var patchSeriesSPools = false
    @AppStorage("perfOptIn_drop_pipeline_copies") private var patchDropPipelineCopies = false
    @AppStorage("perfOptIn_zeroed_slot_tables") private var patchZeroedSlotTables = false
    @AppStorage("perfOptIn_spill_list") private var patchSpillList = false

    @AppStorage("perfOptIn_sweep_spread") private var patchSweepSpread = false
    @AppStorage("perfOptIn_fast_stream_resolve") private var patchFastStreamResolve = false
    @AppStorage("perfOptIn_fast_row_bounds") private var patchFastRowBounds = false
    @AppStorage("perfOptIn_lamp_shadows") private var patchLampShadows = false

    @AppStorage("perfOptIn_fault_priority") private var patchFaultPriority = false
    @AppStorage("perfOptIn_clamp_barrier") private var patchClampBarrier = false
    @AppStorage("perfOptIn_reuse_mfx_prewarm") private var patchReuseMfxPrewarm = false

    // Additional Vice City / high-density RAM patches (also disabled by default)
    @AppStorage("perfOptIn_split_buf_heaps") private var patchSplitBufHeaps = false
    @AppStorage("perfOptIn_ir_cache_cap") private var patchIrCacheCap = false
    @AppStorage("perfOptIn_pressure_pool_trim") private var patchPressurePoolTrim = false
    @AppStorage("perfOptIn_pressure_evict") private var patchPressureEvict = false
    @AppStorage("perfOptIn_shadow_pressure_sweep") private var patchShadowPressureSweep = false
    @AppStorage("perfOptIn_rt_pressure_evict") private var patchRtPressureEvict = false
    @AppStorage("perfOptIn_pager_pressure_reap") private var patchPagerPressureReap = false

    // Tab 2 — Graphics & Performance Settings
    @AppStorage("perfOutputSize") private var outputSize = "default"
    @AppStorage("perfRenderMode") private var renderMode = "default"
    @AppStorage("perfUpscaler") private var upscaler = "default"
    @AppStorage("perfPresentFilter") private var presentFilter = "default"
    @AppStorage("perfRetina") private var retina = "default"
    @AppStorage("perfFrameGen") private var frameGen = "default"
    @AppStorage("perfFrameGenProject") private var frameGenProject = "default"
    @AppStorage("perfFrameGenFactor") private var frameGenFactor = "default"
    @AppStorage("perfFgFlowDiv") private var fgFlowDiv = "default"
    @AppStorage("perfFgProfile") private var fgProfile = ""
    @State private var pendingFgProfileFactor: String? = nil
    @State private var autoTuneJustApplied = false
    @State private var showImageSection = false
    @State private var showMemoryWorldSection = false
    @State private var showRuntimeSection = false

    @AppStorage("perf16gbPreset") private var preset16gb = false
    @AppStorage("perfSpillShaders") private var spillShaders = false
    @AppStorage("perfMetalGovernor") private var metalGovernor = "default"
    @AppStorage("perfTexMipDrop") private var texMipDrop = "default"

    @AppStorage("perfCrowdDensity") private var crowdDensity = 0.5
    @AppStorage("perfTrafficDensity") private var trafficDensity = 0.5
    @AppStorage("perfDrawScale") private var drawScale = 0.7
    @AppStorage("perfFrameRate") private var frameRate = "default"

    @AppStorage("perfDepthOfField") private var depthOfField = "default"
    @AppStorage("perfVignette") private var vignette = "default"
    @AppStorage("perfDarkEdges") private var darkEdges = "default"
    @AppStorage("perfWireOverlay") private var wireOverlay = "default"

    @AppStorage("perfAudioCushion") private var audioCushion = "default"
    @AppStorage("perfPrewarm") private var prewarm = "auto"
    @AppStorage("perfWineRuntime") private var wineRuntime = "rosetta"
    @AppStorage("launchWithDiagnostics") private var launchWithDiagnostics = false
    @AppStorage("perfNoHangWatchdog") private var noHangWatchdog = false
    @AppStorage("perfFixSkinRgb") private var fixSkinRgb = false
    @AppStorage("perfFixBlackFlicker") private var fixBlackFlicker = false
    @AppStorage("perfHdrXdr") private var hdrXdr = false

    private static let chipName: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return "Apple Silicon" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        return String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines)
    }()

    private static let ramGB: Int = {
        Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)
    }()

    private struct HardwareTuneProfile {
        let label: String
        let familyLabel: String
        let summary: String
        let outputSize: String
        let renderMode: String
        let upscaler: String
        let presentFilter: String
        let retina: String
        let frameGen: String
        let frameGenProject: String
        let frameGenFactor: String
        let fgFlowDiv: String
        let fgProfile: String
        let frameRate: String
        let preset16gb: Bool
        let spillShaders: Bool
        let metalGovernor: String
        let texMipDrop: String
        let crowdDensity: Double
        let trafficDensity: Double
        let drawScale: Double
        let depthOfField: String
        let hdrXdr: Bool
    }

    private static var detectedTuneProfile: HardwareTuneProfile {
        let lower = chipName.lowercased()
        let isPro = lower.contains("pro")
        let isMax = lower.contains("max") || lower.contains("ultra")
        let ram = ramGB
        let lowRam = ram <= 18
        let midRam = ram > 18 && ram <= 28

        let family: Int = {
            if lower.contains("m5") { return 10 }
            if lower.contains("m4") || lower.contains("m3") { return 9 }
            if lower.contains("m2") { return 8 }
            if lower.contains("m1") { return 7 }
            return 9
        }()

        let chipTier = isMax ? "Max/Ultra" : (isPro ? "Pro" : "Base")
        let familyLabel = "Apple Family \(family) · \(chipTier) · \(ram) GB"

        // M5 (Apple family 10): supports motion-projected 3x/4x FG cleanly
        if family >= 10 {
            if lowRam {
                return HardwareTuneProfile(
                    label: "M5 · 16 GB Tuned",
                    familyLabel: familyLabel,
                    summary: "1664×936 · Balanced · 4× FG (Fast flow) · 30 cap · 16 GB preset · Edge guards on",
                    outputSize: "1664x936",
                    renderMode: "balanced",
                    upscaler: "temporal",
                    presentFilter: "linear",
                    retina: "0",
                    frameGen: "1",
                    frameGenProject: "1",
                    frameGenFactor: "4",
                    fgFlowDiv: "default",
                    fgProfile: "4",
                    frameRate: "30",
                    preset16gb: true,
                    spillShaders: true,
                    metalGovernor: "1",
                    texMipDrop: "1",
                    crowdDensity: 0.2,
                    trafficDensity: 0.2,
                    drawScale: 0.5,
                    depthOfField: "0",
                    hdrXdr: false
                )
            } else {
                return HardwareTuneProfile(
                    label: midRam ? "M5 · 24 GB Tuned" : "M5 · 32+ GB Tuned",
                    familyLabel: familyLabel,
                    summary: "1920×1080 · Balanced · 4× FG (Fast flow) · 30 cap · Full texture detail",
                    outputSize: "1920x1080",
                    renderMode: "balanced",
                    upscaler: "temporal",
                    presentFilter: "linear",
                    retina: "0",
                    frameGen: "1",
                    frameGenProject: "1",
                    frameGenFactor: "4",
                    fgFlowDiv: "default",
                    fgProfile: "4",
                    frameRate: "30",
                    preset16gb: midRam,
                    spillShaders: midRam,
                    metalGovernor: midRam ? "1" : "default",
                    texMipDrop: "0",
                    crowdDensity: isMax ? 0.7 : 0.5,
                    trafficDensity: isMax ? 0.7 : 0.5,
                    drawScale: isMax ? 1.0 : 0.8,
                    depthOfField: "default",
                    hdrXdr: false
                )
            }
        }

        // M3 / M4 (Apple family 9): standard 2x MetalFX FG
        if family == 9 {
            if lowRam {
                return HardwareTuneProfile(
                    label: "M3/M4 · 16 GB Tuned",
                    familyLabel: familyLabel,
                    summary: "1280×720 · Balanced · 2× FG · 30 cap · 16 GB preset · Governor on",
                    outputSize: "1280x720",
                    renderMode: "balanced",
                    upscaler: "temporal",
                    presentFilter: "linear",
                    retina: "0",
                    frameGen: "1",
                    frameGenProject: "0",
                    frameGenFactor: "default",
                    fgFlowDiv: "default",
                    fgProfile: "",
                    frameRate: "30",
                    preset16gb: true,
                    spillShaders: true,
                    metalGovernor: "1",
                    texMipDrop: "1",
                    crowdDensity: 0.3,
                    trafficDensity: 0.3,
                    drawScale: 0.6,
                    depthOfField: "0",
                    hdrXdr: false
                )
            } else {
                return HardwareTuneProfile(
                    label: isMax ? "M3/M4 Max · Tuned" : "M3/M4 · 24+ GB Tuned",
                    familyLabel: familyLabel,
                    summary: "\(isMax ? "1920×1080" : "1664×936") · Balanced · 2× FG · 30 cap · Full texture detail",
                    outputSize: isMax ? "1920x1080" : "1664x936",
                    renderMode: "balanced",
                    upscaler: "temporal",
                    presentFilter: "linear",
                    retina: "0",
                    frameGen: "1",
                    frameGenProject: "0",
                    frameGenFactor: "default",
                    fgFlowDiv: "default",
                    fgProfile: "",
                    frameRate: "30",
                    preset16gb: midRam,
                    spillShaders: midRam,
                    metalGovernor: midRam ? "1" : "default",
                    texMipDrop: "0",
                    crowdDensity: isMax ? 0.7 : 0.5,
                    trafficDensity: isMax ? 0.7 : 0.5,
                    drawScale: isMax ? 0.9 : 0.75,
                    depthOfField: "default",
                    hdrXdr: false
                )
            }
        }

        // M1 / M2 (Apple families 7–8): prioritize stability and memory headroom
        let useHigherRes = !lowRam && (family >= 8 && (isPro || isMax))
        return HardwareTuneProfile(
            label: family == 8 ? "M2 · Tuned" : "M1 · Tuned",
            familyLabel: familyLabel,
            summary: "\(useHigherRes ? "1664×936" : "1280×720") · Balanced · 2× FG · 30 cap · Memory safe",
            outputSize: useHigherRes ? "1664x936" : "1280x720",
            renderMode: "balanced",
            upscaler: "temporal",
            presentFilter: "linear",
            retina: "0",
            frameGen: "1",
            frameGenProject: "0",
            frameGenFactor: "default",
            fgFlowDiv: "default",
            fgProfile: "",
            frameRate: "30",
            preset16gb: lowRam || midRam,
            spillShaders: true,
            metalGovernor: "1",
            texMipDrop: lowRam ? "1" : "0",
            crowdDensity: lowRam ? 0.25 : 0.45,
            trafficDensity: lowRam ? 0.25 : 0.45,
            drawScale: lowRam ? 0.5 : 0.65,
            depthOfField: "0",
            hdrXdr: false
        )
    }

    private func applyHardwareAutoTune() {
        let p = Self.detectedTuneProfile
        withAnimation(.easeOut(duration: 0.16)) {
            outputSize = p.outputSize
            renderMode = p.renderMode
            upscaler = p.upscaler
            presentFilter = p.presentFilter
            retina = p.retina
            frameGen = p.frameGen
            frameGenProject = p.frameGenProject
            frameGenFactor = p.frameGenFactor
            fgFlowDiv = p.fgFlowDiv
            fgProfile = p.fgProfile
            frameRate = p.frameRate
            preset16gb = p.preset16gb
            spillShaders = p.spillShaders
            metalGovernor = p.metalGovernor
            texMipDrop = p.texMipDrop
            crowdDensity = p.crowdDensity
            trafficDensity = p.trafficDensity
            drawScale = p.drawScale
            depthOfField = p.depthOfField
            hdrXdr = p.hdrXdr
        }
        showStatus("Applied \(p.label) profile for \(Self.chipName) (\(Self.ramGB) GB).", warning: false)
        withAnimation(.easeOut(duration: 0.18)) {
            autoTuneJustApplied = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation(.easeOut(duration: 0.25)) {
                autoTuneJustApplied = false
            }
        }
    }

    private static let patchGroups: [PatchGroup] = [
        PatchGroup(
            id: "memory",
            title: "Memory & Startup",
            systemImage: "memorychip",
            patches: [
                PatchDescriptor(
                    id: "series_s_pools",
                    defaultsKey: "perfOptIn_series_s_pools",
                    envKey: "WINMAC_SERIES_S_POOLS",
                    title: "Fit Series S Memory Pools",
                    summary: "Sizes render-target and page pools to the active output instead of allocating oversized Series X pools on 16:10 or custom resolutions.",
                    compatibility: "Series S profile · 16:10 or custom output",
                    impact: .expected("~0.9 GB less RAM at 16:10")
                ),
                PatchDescriptor(
                    id: "drop_pipeline_copies",
                    defaultsKey: "perfOptIn_drop_pipeline_copies",
                    envKey: "WINMAC_DROP_PIPELINE_COPIES",
                    title: "Drop Duplicate Pipeline Copies",
                    summary: "Releases the second in-memory copy of each render pipeline's shader containers after creation, rebuilding only if a target variant is needed.",
                    compatibility: "Native Metal",
                    impact: .expected("~90–320 MB less RAM")
                ),
                PatchDescriptor(
                    id: "zeroed_slot_tables",
                    defaultsKey: "perfOptIn_zeroed_slot_tables",
                    envKey: "WINMAC_ZEROED_SLOT_TABLES",
                    title: "Demand-Paged Descriptor Tables",
                    summary: "Backs per-slot descriptor tables with zeroed OS pages so unused slots do not consume physical RAM upfront.",
                    compatibility: "Native Metal",
                    impact: .expected("Lower physical RAM")
                ),
                PatchDescriptor(
                    id: "spill_list",
                    defaultsKey: "perfOptIn_spill_list",
                    envKey: "WINMAC_SPILL_LIST",
                    title: "Fast Shader Container Index",
                    summary: "Indexes spilled shader containers on disk once in the background at startup instead of opening each file individually.",
                    compatibility: "Requires Disk Shader Spill enabled",
                    impact: .expected("Faster warm startup"),
                    requiresSpill: true
                ),
                PatchDescriptor(
                    id: "split_buf_heaps",
                    defaultsKey: "perfOptIn_split_buf_heaps",
                    envKey: "WINMAC_SPLIT_BUF_HEAPS",
                    title: "Separate Staging Buffer Heaps",
                    summary: "Places transient staging and arena buffers in dedicated 32 MiB heaps so long-lived small buffers never pin burst streaming memory.",
                    compatibility: "Native Metal · Requires bridge rebuild",
                    impact: .expected("~64–192+ MB less RAM")
                ),
                PatchDescriptor(
                    id: "ir_cache_cap",
                    defaultsKey: "perfOptIn_ir_cache_cap",
                    envKey: "WINMAC_IR_CACHE_CAP",
                    title: "Bounded Shader IR Cache",
                    summary: "Caps the in-memory Metal shader IR cache at 128 LRU entries and reloads rare misses from the on-disk cache.",
                    compatibility: "Native Metal · Requires bridge rebuild",
                    impact: .expected("~150–400 MB less RAM")
                ),
                PatchDescriptor(
                    id: "pressure_pool_trim",
                    defaultsKey: "perfOptIn_pressure_pool_trim",
                    envKey: "WINMAC_PRESSURE_POOL_TRIM",
                    title: "Faster Staging Pool Drain",
                    summary: "Trims idle upload, read-back, and rect-arena pools sooner under governor pressure to reclaim burst streaming memory.",
                    compatibility: "Native Metal · Governor on",
                    impact: .expected("~150–240 MB peak savings")
                ),
                PatchDescriptor(
                    id: "pressure_evict",
                    defaultsKey: "perfOptIn_pressure_evict",
                    envKey: "WINMAC_PRESSURE_EVICT",
                    title: "Pressure-Scaled Cold Eviction",
                    summary: "Raises per-pass eviction limits for unreferenced cold textures and unexposed wraps when memory is heavily over target.",
                    compatibility: "Native Metal · Governor on",
                    impact: .expected("~100–350 MB peak smoothing")
                ),
                PatchDescriptor(
                    id: "shadow_pressure_sweep",
                    defaultsKey: "perfOptIn_shadow_pressure_sweep",
                    envKey: "WINMAC_SHADOW_PRESSURE_SWEEP",
                    title: "Shrink Idle Typed View Maps",
                    summary: "Releases unshown shadow typed views sooner under pressure and shrinks oversized view lookup tables after eviction.",
                    compatibility: "Native Metal",
                    impact: .expected("~20–100 MB less RAM")
                ),
                PatchDescriptor(
                    id: "rt_pressure_evict",
                    defaultsKey: "perfOptIn_rt_pressure_evict",
                    envKey: "WINMAC_RT_PRESSURE_EVICT",
                    title: "Faster Dead Target Release",
                    summary: "Releases confirmed reset-orphan render targets sooner when memory is over target. Leave off if you see post-cutscene flicker.",
                    compatibility: "Native Metal · Requires target eviction",
                    impact: .expected("~50–300 MB after resets")
                ),
                PatchDescriptor(
                    id: "pager_pressure_reap",
                    defaultsKey: "perfOptIn_pager_pressure_reap",
                    envKey: "WINMAC_PAGER_PRESSURE_REAP",
                    title: "Faster Empty Arena Step Reap",
                    summary: "Returns empty 32 MiB pager steps to macOS after 750 ms instead of 2 s while under governor pressure.",
                    compatibility: "Native Metal · Pager arena on",
                    impact: .expected("~64–192 MB transient savings")
                ),
            ]
        ),
        PatchGroup(
            id: "pacing",
            title: "Frame Pacing & CPU",
            systemImage: "speedometer",
            patches: [
                PatchDescriptor(
                    id: "sweep_spread",
                    defaultsKey: "perfOptIn_sweep_spread",
                    envKey: "WINMAC_METAL_SWEEP_SPREAD",
                    title: "Spread Texture Cache Sweeps",
                    summary: "Distributes the periodic cold-texture scan across 15 frames instead of checking every kept texture during a single present.",
                    compatibility: "Native Metal · Family 10 (M5)",
                    impact: .measured("Removes 4–8 ms hitches (M5 Pro)")
                ),
                PatchDescriptor(
                    id: "fast_stream_resolve",
                    defaultsKey: "perfOptIn_fast_stream_resolve",
                    envKey: "WINMAC_FAST_STREAM_RESOLVE",
                    title: "Zero-Allocation Stream Fixups",
                    summary: "Skips scratch allocations when command stream addresses have not moved and avoids redundant region queries across contiguous wrapped memory.",
                    compatibility: "Native Metal",
                    impact: .expected("Lower CPU & memory churn")
                ),
                PatchDescriptor(
                    id: "fast_row_bounds",
                    defaultsKey: "perfOptIn_fast_row_bounds",
                    envKey: "WINMAC_FAST_ROW_BOUNDS",
                    title: "Constant-Time Texture Row Bounds",
                    summary: "Computes tiled texture row byte spans from the first and last column endpoints instead of scanning every pixel column.",
                    compatibility: "Non-XOR swizzles",
                    impact: .expected("Lower CPU on texture sync")
                ),
                PatchDescriptor(
                    id: "lamp_shadows",
                    defaultsKey: "perfOptIn_lamp_shadows",
                    envKey: "WINMAC_LAMP_SHADOWS",
                    title: "Adaptive Lamp Shadows",
                    summary: "Lowers new dynamic lamp shadow updates (down to 3 per frame, fading smoothly) when night GPU time exceeds 92% of budget.",
                    compatibility: "Supported build · Series S · Family 10",
                    impact: .measured("1.0–1.9 ms faster at night (M5 Pro)")
                ),
            ]
        ),
        PatchGroup(
            id: "metal",
            title: "Metal & Rosetta",
            systemImage: "cpu",
            patches: [
                PatchDescriptor(
                    id: "fault_priority",
                    defaultsKey: "perfOptIn_fault_priority",
                    envKey: "WINMAC_FAULT_PRIORITY",
                    title: "Raise Rosetta Fault Thread Priority",
                    summary: "Places Rosetta's exception thread ahead of busy job threads so writes to guarded memory do not stall behind CPU load.",
                    compatibility: "Apple Silicon with Rosetta",
                    impact: .measured("p99 35–54 → 0.3 ms (M5 Air synthetic)")
                ),
                PatchDescriptor(
                    id: "clamp_barrier",
                    defaultsKey: "perfOptIn_clamp_barrier",
                    envKey: "WINMAC_MTL4_CLAMP_BARRIER",
                    title: "Compute Clamp Barrier",
                    summary: "Orders indirect dispatch clamping with an in-encoder Metal 4 barrier instead of splitting into a new compute encoder per batch.",
                    compatibility: "macOS 26+ · Metal 4 · Indirect compute off",
                    impact: .measured("27 → 2.1 ms GPU (M5 synthetic)")
                ),
                PatchDescriptor(
                    id: "reuse_mfx_prewarm",
                    defaultsKey: "perfOptIn_reuse_mfx_prewarm",
                    envKey: "WINMAC_REUSE_MFX_PREWARM",
                    title: "Reuse Startup MetalFX Scaler",
                    summary: "Prepares the Metal 4 temporal scaler in the background during startup menus so entering gameplay skips scaler creation stalls.",
                    compatibility: "macOS 26+ · MetalFX Temporal (not FSR 4)",
                    impact: .expected("Saves 0.5–1 s stall")
                ),
            ]
        ),
    ]

    private static let allPatches: [PatchDescriptor] = patchGroups.flatMap(\.patches)

    private static let outputChoices: [(id: String, label: String, note: String)] = [
        ("default", "Use WinMac Setting", "Keeps the output size set in WinMac.app"),
        ("1280x720", "1280 × 720 (16:9)", "Fastest overall; ideal for high FPS"),
        ("1280x800", "1280 × 800 (16:10)", "Lightweight MacBook fit; ~0.9 GB saved with Fit Pools"),
        ("1470x918", "1470 × 918 (16:10)", "Balanced MacBook 16:10; ~0.9 GB saved with Fit Pools"),
        ("1664x936", "1664 × 936 (16:9)", "Sharper than 720p while lighter than 1080p"),
        ("1728x1080", "1728 × 1080 (16:10)", "Crisp MacBook 16:10; ~0.9 GB saved with Fit Pools"),
        ("1920x1080", "1920 × 1080 (16:9)", "Stock Series S size"),
    ]

    private var enabledPatchCount: Int {
        Self.allPatches.filter { binding(for: $0.id).wrappedValue }.count
    }

    private var pendingApplyCount: Int {
        Self.allPatches.filter { p in
            let on = binding(for: p.id).wrappedValue
            let st = diskStatuses[p.id]?.status ?? .unknown
            return on && (st == .notApplied || st == .updatedOverwritten || st == .partial)
        }.count
    }

    private func binding(for id: String) -> Binding<Bool> {
        switch id {
        case "series_s_pools": return $patchSeriesSPools
        case "drop_pipeline_copies": return $patchDropPipelineCopies
        case "zeroed_slot_tables": return $patchZeroedSlotTables
        case "spill_list": return $patchSpillList
        case "sweep_spread": return $patchSweepSpread
        case "fast_stream_resolve": return $patchFastStreamResolve
        case "fast_row_bounds": return $patchFastRowBounds
        case "lamp_shadows": return $patchLampShadows
        case "fault_priority": return $patchFaultPriority
        case "clamp_barrier": return $patchClampBarrier
        case "reuse_mfx_prewarm": return $patchReuseMfxPrewarm
        case "split_buf_heaps": return $patchSplitBufHeaps
        case "ir_cache_cap": return $patchIrCacheCap
        case "pressure_pool_trim": return $patchPressurePoolTrim
        case "pressure_evict": return $patchPressureEvict
        case "shadow_pressure_sweep": return $patchShadowPressureSweep
        case "rt_pressure_evict": return $patchRtPressureEvict
        case "pager_pressure_reap": return $patchPagerPressureReap
        default: return .constant(false)
        }
    }

    private var patcherScriptURL: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("winmac-perf-patch/apply-perf-patches.py")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            ScrollView {
                Group {
                    if activeTab == .patches {
                        if patchesConsentAccepted {
                            patchesContent
                                .transition(.opacity)
                        } else {
                            patchesConsentView
                                .transition(.opacity)
                        }
                    } else {
                        settingsContent
                            .transition(.opacity)
                    }
                }
                .padding(24)
            }
        }
        .task(id: patchesConsentAccepted ? (store.repoRoot?.path ?? "") : "locked") {
            if patchesConsentAccepted {
                await refreshPatchStatus()
            }
        }
    }

    private var header: some View {
        PageHeader(
            "Performance",
            subtitle: "Manage optional WinMac performance patches and standard graphics settings."
        ) {
            HStack(spacing: 8) {
                Text("\(Self.chipName) · \(Self.ramGB) GB")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 0.75))
                    .foregroundStyle(.secondary)

                Picker("Performance Section", selection: Binding(
                    get: { activeTab },
                    set: { next in
                        guard next != activeTab else { return }
                        withAnimation(.easeOut(duration: 0.16)) {
                            activeTab = next
                        }
                    }
                )) {
                    ForEach(PerformanceTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    // MARK: - First-Time Consent Screen

    private var patchesConsentView: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 40)

            Image(systemName: "slider.horizontal.below.square.and.square.filled")
                .font(.system(size: 36, weight: .light))
                .foregroundStyle(Theme.accent)
                .frame(width: 68, height: 68)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.accent.opacity(0.11))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Theme.accent.opacity(0.22), lineWidth: 0.75)
                )

            VStack(spacing: 6) {
                Text("Experimental Performance Patches")
                    .font(.title3.weight(.semibold))
                Text("These optional modifications patch your local WinMac installation to improve memory usage and frame pacing. Every patch remains disabled until you choose to turn it on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button("Use Standard Settings") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        activeTab = .settings
                    }
                }
                .controlSize(.large)

                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        patchesConsentAccepted = true
                    }
                } label: {
                    Text("Apply Patches?")
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.large)
            }
            .padding(.top, 4)

            Text("No files are modified unless you individually enable a patch and click Apply Patches.")
                .font(.caption)
                .foregroundStyle(.tertiary)

            Spacer(minLength: 60)
        }
        .frame(maxWidth: .infinity, minHeight: 380)
    }

    // MARK: - Tab 1: Patches

    private var patchesContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Persistent understated Apply Patches toolbar above the list
            HStack(spacing: 10) {
                Button {
                    Task { await applySelectedPatches() }
                } label: {
                    HStack(spacing: 6) {
                        if isApplyingPatches {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                        }
                        Text(isApplyingPatches ? "Applying…" : "Apply Patches")
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 4)
                }
                .buttonStyle(.bordered)
                .tint(pendingApplyCount > 0 ? Theme.accent : .primary)
                .controlSize(.small)
                .disabled(isApplyingPatches || store.repoRoot == nil)
                .help("Applies only the patches you have enabled to your WinMac folder and skips any already installed.")

                if pendingApplyCount > 0 {
                    Text("\(pendingApplyCount) pending")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Theme.accent.opacity(0.14)))
                        .foregroundStyle(Theme.accent)
                } else if !isCheckingStatus && store.repoRoot != nil && enabledPatchCount > 0 {
                    Text("Selected up to date")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if isCheckingStatus {
                    ProgressView().controlSize(.mini)
                }
                Text("\(enabledPatchCount) of \(Self.allPatches.count) enabled")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.secondary)

                Button {
                    Task { await refreshPatchStatus() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(isCheckingStatus || isApplyingPatches)
                .help("Re-check patch status in WinMac folder")
            }
            .padding(.horizontal, 2)

            if store.repoRoot == nil {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.questionmark")
                        .foregroundStyle(.orange)
                    Text("WinMac folder not selected. Choose it in Settings → Tools to apply patches.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Spacer()
                    Button("Choose Folder…") {
                        store.chooseWinMacFolder()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.75))
            }

            if let patcherError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.top, 1)
                    Text(patcherError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Dismiss") { self.patcherError = nil }
                        .controlSize(.mini)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.red.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.red.opacity(0.24), lineWidth: 0.75))
            }

            // Required compact orange warning banner
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                Text("Experimental patches — Use at your own risk. These modifications may cause unexpected behavior or compatibility issues.")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.orange.opacity(0.09))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.75)
            )

            ForEach(Self.patchGroups) { group in
                sectionCard(title: group.title, systemImage: group.systemImage) {
                    VStack(spacing: 0) {
                        ForEach(Array(group.patches.enumerated()), id: \.element.id) { idx, patch in
                            if idx > 0 {
                                Divider().opacity(0.6).padding(.vertical, 2)
                            }
                            PatchRow(
                                patch: patch,
                                isOn: binding(for: patch.id),
                                diskInfo: diskStatuses[patch.id],
                                spillEnabled: spillShaders,
                                onToggle: { newValue in
                                    if patch.requiresSpill && newValue && !spillShaders {
                                        showStatus("Enable Disk Shader Spill in Graphics & Performance Settings to use Fast Shader Container Index.", warning: true)
                                    } else if newValue {
                                        let st = diskStatuses[patch.id]?.status
                                        if st == .applied {
                                            showStatus("\(patch.title) enabled (already installed in WinMac).", warning: false)
                                        } else {
                                            showStatus("\(patch.title) enabled — click Apply Patches to install it.", warning: false)
                                        }
                                    } else {
                                        showStatus("\(patch.title) disabled for next launch.", warning: false)
                                    }
                                }
                            )
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button("Disable All Patches") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        patchSeriesSPools = false
                        patchDropPipelineCopies = false
                        patchZeroedSlotTables = false
                        patchSpillList = false
                        patchSweepSpread = false
                        patchFastStreamResolve = false
                        patchFastRowBounds = false
                        patchLampShadows = false
                        patchFaultPriority = false
                        patchClampBarrier = false
                        patchReuseMfxPrewarm = false
                        patchSplitBufHeaps = false
                        patchIrCacheCap = false
                        patchPressurePoolTrim = false
                        patchPressureEvict = false
                        patchShadowPressureSweep = false
                        patchRtPressureEvict = false
                        patchPagerPressureReap = false
                    }
                    showStatus("All experimental patches disabled. Runtime switches will remain off on launch.", warning: false)
                }
                .controlSize(.small)

                Spacer()

                if !statusMessage.isEmpty {
                    statusLabel
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Tab 2: Graphics & Performance Settings

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            // At-a-glance summary strip of the active setup
            HStack(spacing: 8) {
                StatusBadge(text: outputSize == "default" ? "Output: Auto" : outputSize, color: .secondary)
                StatusBadge(
                    text: frameGen == "0" ? "FG: Off" : "FG: \(frameGenFactor == "default" ? "2" : frameGenFactor)×",
                    color: (frameGenFactor == "3" || frameGenFactor == "4") ? Theme.accent : .secondary
                )
                StatusBadge(text: fgFlowDiv == "2" ? "Flow: Crisp" : "Flow: Fast", color: fgFlowDiv == "2" ? Theme.accent : .secondary)
                StatusBadge(text: frameRate == "default" ? "Cap: Auto" : "\(frameRate) fps", color: .secondary)
                if hdrXdr {
                    StatusBadge(text: "XDR HDR", color: .orange)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)

            // Hardware Auto-Tuner
            let tune = Self.detectedTuneProfile
            SectionSurface(title: "Hardware Auto-Tuner", systemImage: "cpu") {
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(Self.chipName)
                                .font(.subheadline.weight(.semibold))
                            StatusBadge(text: tune.familyLabel, color: Theme.accent)
                        }
                        Text(tune.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 10)
                    Button {
                        applyHardwareAutoTune()
                    } label: {
                        Label(
                            autoTuneJustApplied ? "Applied!" : "Auto-Tune for This Mac",
                            systemImage: autoTuneJustApplied ? "checkmark.circle.fill" : "wand.and.stars"
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(autoTuneJustApplied ? .green : Theme.accent)
                    .controlSize(.small)
                }
            }

            sectionCard(title: "Essentials", systemImage: "gauge.with.dots.needle.67percent") {
                VStack(spacing: 12) {
                    pickerRow(
                        title: "Output Resolution",
                        subtitle: Self.outputChoices.first(where: { $0.id == outputSize })?.note ?? "",
                        selection: $outputSize,
                        choices: Self.outputChoices.map { ($0.id, $0.label) }
                    )
                    Divider().opacity(0.6)
                    pickerRow(
                        title: "Render Quality",
                        subtitle: "Balanced renders at 58% and upscales; Quality uses native render size.",
                        selection: $renderMode,
                        choices: [
                            ("default", "Use WinMac Setting"),
                            ("balanced", "Balanced (58%)"),
                            ("quality", "Quality (Native)"),
                        ]
                    )
                    Divider().opacity(0.6)
                    pickerRow(
                        title: "Upscaler",
                        subtitle: "Converts the internal render size to the output resolution.",
                        selection: $upscaler,
                        choices: [
                            ("default", "Use WinMac Setting"),
                            ("temporal", "MetalFX Temporal"),
                            ("spatial", "MetalFX Spatial"),
                            ("bilinear", "Bilinear (Fastest)"),
                            ("0", "Off"),
                        ]
                    )
                    Divider().opacity(0.6)
                    pickerRow(
                        title: "Frame Rate Limit",
                        subtitle: "Caps rendered frames per second without slowing simulation speed.",
                        selection: $frameRate,
                        choices: [
                            ("default", "Use WinMac Setting"),
                            ("24", "24 fps"),
                            ("30", "30 fps"),
                            ("40", "40 fps"),
                            ("45", "45 fps"),
                            ("60", "60 fps"),
                        ]
                    )
                    Divider().opacity(0.6)
                    pickerRow(
                        title: "Frame Generation",
                        subtitle: "Inserts an interpolated frame between rendered frames (macOS 26+).",
                        selection: $frameGen,
                        choices: [
                            ("default", "Use WinMac Setting"),
                            ("1", "On"),
                            ("0", "Off"),
                        ]
                    )
                    Divider().opacity(0.6)
                    pickerRow(
                        title: "Frame Generation Factor",
                        subtitle: "3× makes two, 4× makes three frames between every two rendered (even 120 Hz cadence at 30 base FPS). Apple M5 · macOS 27.",
                        selection: $frameGenFactor,
                        choices: [
                            ("default", "2× (Default)"),
                            ("2", "2×"),
                            ("3", "3× (Experimental)"),
                            ("4", "4× (Experimental)"),
                        ]
                    )
                    .onChange(of: frameGenFactor) { _, newValue in
                        if newValue == "3" || newValue == "4" {
                            if fgProfile != newValue {
                                pendingFgProfileFactor = newValue
                            }
                        } else {
                            // Returning to 2x / Default clears any active 3x/4x FG profile.
                            fgProfile = ""
                            fgFlowDiv = "default"
                        }
                    }
                    .alert(
                        "Apply \(pendingFgProfileFactor ?? "4")× FG Profile?",
                        isPresented: Binding(
                            get: { pendingFgProfileFactor != nil },
                            set: { if !$0 { pendingFgProfileFactor = nil } }
                        )
                    ) {
                        Button("Apply Profile") {
                            let target = pendingFgProfileFactor ?? "4"
                            frameGen = "1"
                            frameGenProject = "1"
                            fgFlowDiv = "default"
                            presentFilter = "linear"
                            retina = "0"
                            frameRate = "30"
                            fgProfile = target
                            pendingFgProfileFactor = nil
                        }
                        Button("Keep Current Settings", role: .cancel) {
                            fgProfile = ""
                            pendingFgProfileFactor = nil
                        }
                    } message: {
                        let target = pendingFgProfileFactor ?? "4"
                        Text("Optional recommended tuning for \(target)× Frame Generation: Motion Projection On, Present Filter Linear, Retina Off, 30 FPS Cap, Flow Quality Fast (4), Hitch Skip On, and 0.3 sharpening. Switching back to 2× clears this profile.")
                    }
                    Divider().opacity(0.6)
                    pickerRow(
                        title: "FG Flow Quality",
                        subtitle: "Crisp (half-res) cuts smearing on poles, rims & foliage (~1 ms GPU cost); Fast (quarter-res) is lighter.",
                        selection: $fgFlowDiv,
                        choices: [
                            ("default", "Fast (4)"),
                            ("2", "Crisp (2)"),
                        ]
                    )
                }
            }

            sectionCard(title: "Image & Feel", systemImage: "sparkles") {
                DisclosureGroup(isExpanded: $showImageSection) {
                    VStack(spacing: 12) {
                        pickerRow(
                            title: "Present Scaling Filter",
                            subtitle: "How the finished frame scales to fit your window.",
                            selection: $presentFilter,
                            choices: [
                                ("default", "Use WinMac Setting"),
                                ("linear", "Linear"),
                                ("metalfx", "MetalFX (Sharpest)"),
                                ("nearest", "Nearest"),
                            ]
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Motion-Projected Frame Gen",
                            subtitle: "Uses camera and object motion to keep the HUD clean. Apple M5 only.",
                            selection: $frameGenProject,
                            choices: [
                                ("default", "Use WinMac Setting"),
                                ("1", "On"),
                                ("0", "Off"),
                            ]
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Retina Backing",
                            subtitle: "Draws at display pixel density. Turn off if the window stays black.",
                            selection: $retina,
                            choices: [
                                ("default", "Use WinMac Setting"),
                                ("1", "On"),
                                ("0", "Off"),
                            ]
                        )
                        Divider().opacity(0.6)
                        toggleRow(
                            title: "Apple XDR HDR Preset (M5 / MacBook Pro)",
                            subtitle: "Enables HDR10 with WINMAC_HDR_PRESET=xdr, BT.2390 tone mapping, 200-nit HUD cap, and shadow lift so menus don't clip to white.",
                            isOn: $hdrXdr
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Depth of Field",
                            subtitle: "Background blur in cutscenes and aiming.",
                            selection: $depthOfField,
                            choices: [("default", "Use WinMac Setting"), ("1", "On"), ("0", "Off")]
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Vignette",
                            subtitle: "Darkened corners around the frame.",
                            selection: $vignette,
                            choices: [("default", "Use WinMac Setting"), ("1", "On"), ("0", "Off")]
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Dark Screen Edges",
                            subtitle: "Top and bottom edge darkening, strongest at night.",
                            selection: $darkEdges,
                            choices: [("default", "Use WinMac Setting"), ("1", "On"), ("0", "Off")]
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Power-Line Wire Overlay",
                            subtitle: "Redraws thin overhead wires at full resolution. Turn off if they bleed through objects.",
                            selection: $wireOverlay,
                            choices: [("default", "Use WinMac Setting"), ("1", "On"), ("0", "Off")]
                        )
                        Divider().opacity(0.6)
                        toggleRow(
                            title: "Fix Random RGB Skin / Makeup Pixels",
                            subtitle: "Disables relaxed fast-math shader flags and clamps non-finite upscaler pixels to fix corrupted face and NPC skin colors.",
                            isOn: $fixSkinRgb
                        )
                        Divider().opacity(0.6)
                        toggleRow(
                            title: "Fix Random Black Flickers",
                            subtitle: "Stops aggressive post-scene render-target eviction and enables cull waiting to prevent black flashes and blinking scenery.",
                            isOn: $fixBlackFlicker
                        )
                    }
                    .padding(.top, 10)
                } label: {
                    Text("Scaling, HDR, motion projection, visual effects & color fixes")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            sectionCard(title: "Memory & World", systemImage: "internaldrive") {
                DisclosureGroup(isExpanded: $showMemoryWorldSection) {
                    VStack(spacing: 12) {
                        toggleRow(
                            title: "16 GB Memory Preset",
                            subtitle: "Releases empty Metal heaps earlier and trims unused textures under pressure.",
                            isOn: $preset16gb
                        )
                        Divider().opacity(0.6)
                        toggleRow(
                            title: "Disk Shader Spill",
                            subtitle: "Keeps shader containers on disk until needed, saving several hundred MB of RAM.",
                            isOn: $spillShaders
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Texture Memory Governor",
                            subtitle: "Reclaims unused textures when graphics memory nears the working set.",
                            selection: $metalGovernor,
                            choices: [
                                ("default", "Auto"),
                                ("1", "Always On"),
                                ("0", "Off"),
                            ]
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Texture Mip Drop",
                            subtitle: "Drops the largest mip levels to save memory. Higher values soften textures.",
                            selection: $texMipDrop,
                            choices: [
                                ("default", "Use WinMac Setting"),
                                ("0", "Off (Full Detail)"),
                                ("1", "Drop 1 Level (Softer)"),
                                ("2", "Drop 2 Levels (Much Softer)"),
                            ]
                        )
                        Divider().opacity(0.6)
                        sliderRow(
                            title: "Crowd Density",
                            subtitle: "Share of pedestrians spawned. Lower values reduce CPU overhead.",
                            value: $crowdDensity,
                            range: 0.0...1.5
                        )
                        Divider().opacity(0.6)
                        sliderRow(
                            title: "Traffic Density",
                            subtitle: "Share of road and parked vehicles spawned.",
                            value: $trafficDensity,
                            range: 0.0...1.5
                        )
                        Divider().opacity(0.6)
                        sliderRow(
                            title: "Draw Distance Scale",
                            subtitle: "How far objects keep high detail. Lower values reduce GPU and CPU work.",
                            value: $drawScale,
                            range: 0.2...1.5
                        )
                    }
                    .padding(.top, 10)
                } label: {
                    Text("16 GB heap tuning, shader spill, mip drop, crowd, traffic & draw distance")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            sectionCard(title: "Runtime & Advanced", systemImage: "waveform") {
                DisclosureGroup(isExpanded: $showRuntimeSection) {
                    VStack(spacing: 12) {
                        pickerRow(
                            title: "Audio Cushion",
                            subtitle: "Extra audio buffer against crackles under heavy load. Adds the selected latency.",
                            selection: $audioCushion,
                            choices: [
                                ("default", "Use WinMac Setting"),
                                ("0", "Off"),
                                ("10", "10 ms"),
                                ("20", "20 ms"),
                                ("30", "30 ms"),
                            ]
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "CPU Runtime (Wine)",
                            subtitle: arm64RuntimeNote,
                            selection: $wineRuntime,
                            choices: [
                                ("rosetta", "Rosetta 2 (Recommended for Mods)"),
                                ("default", "Inherit WinMac.app (Rosetta for Mods)"),
                                ("arm64-crossarch", "Experimental ARM64 · CrossArch"),
                                ("arm64-fex", "Experimental ARM64 · FEX"),
                            ]
                        )
                        Divider().opacity(0.6)
                        toggleRow(
                            title: "Launch with Diagnostics",
                            subtitle: "Adds WINEDEBUG=+loaddll to trace DLL loading. Increases startup overhead and log size.",
                            isOn: $launchWithDiagnostics
                        )
                        Divider().opacity(0.6)
                        pickerRow(
                            title: "Shader Preparation",
                            subtitle: "Controls when shaders compile relative to gameplay.",
                            selection: $prewarm,
                            choices: [
                                ("auto", "Automatic (Recommended)"),
                                ("1", "Prepare Missing"),
                                ("full", "Full Prepare"),
                                ("0", "Off"),
                            ]
                        )
                        Divider().opacity(0.6)
                        toggleRow(
                            title: "Disable Hang Watchdog",
                            subtitle: "Prevents the game from closing itself during long shader compiles or stalls.",
                            isOn: $noHangWatchdog
                        )
                    }
                    .padding(.top, 10)
                } label: {
                    Text("Audio buffer, Wine runtime, diagnostics, shader prewarm & watchdog")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button("Apply 16 GB Max Savings") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        outputSize = "1470x918"
                        renderMode = "balanced"
                        upscaler = "temporal"
                        preset16gb = true
                        spillShaders = true
                        metalGovernor = "1"
                        texMipDrop = "0"
                        crowdDensity = 0.4
                        trafficDensity = 0.3
                        drawScale = 0.55
                        frameRate = "30"
                    }
                    showStatus("Applied 16 GB standard settings (no experimental patches were enabled).", warning: false)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.small)

                Button("Reset Defaults") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        outputSize = "default"
                        renderMode = "default"
                        upscaler = "default"
                        presentFilter = "default"
                        retina = "default"
                        frameGen = "default"
                        frameGenProject = "default"
                        frameGenFactor = "default"
                        fgFlowDiv = "default"
                        fgProfile = ""
                        preset16gb = true
                        spillShaders = false
                        metalGovernor = "default"
                        texMipDrop = "default"
                        crowdDensity = 0.5
                        trafficDensity = 0.5
                        drawScale = 0.7
                        frameRate = "default"
                        depthOfField = "default"
                        vignette = "default"
                        darkEdges = "default"
                        wireOverlay = "default"
                        audioCushion = "default"
                        prewarm = "auto"
                        wineRuntime = "default"
                        noHangWatchdog = false
                        fixSkinRgb = false
                        fixBlackFlicker = false
                    }
                    showStatus("Graphics & performance settings reset to defaults.", warning: false)
                }
                .controlSize(.small)

                Spacer()

                if !statusMessage.isEmpty {
                    statusLabel
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Automatic WinMac Patcher Bridge

    private nonisolated static func buildToolchainPATH() -> String {
        let home = NSHomeDirectory()
        var parts = ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.cargo/bin"]
        let toolchains = "\(home)/.rustup/toolchains"
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: toolchains) {
            for entry in entries.sorted().reversed() {
                let bin = "\(toolchains)/\(entry)/bin"
                if FileManager.default.fileExists(atPath: "\(bin)/cargo") {
                    parts.append(bin)
                }
            }
        }
        parts += ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        return parts.joined(separator: ":")
    }

    private nonisolated static func runProcess(_ exe: String, _ args: [String], cwd: URL) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = buildToolchainPATH()
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    private func refreshPatchStatus() async {
        guard let root = store.repoRoot, let script = patcherScriptURL,
              FileManager.default.fileExists(atPath: script.path) else {
            diskStatuses = [:]
            return
        }
        isCheckingStatus = true
        defer { isCheckingStatus = false }

        let result: [String: DiskPatchInfo]? = await Task.detached(priority: .utility) {
            guard let (code, out) = try? Self.runProcess(
                "/usr/bin/python3",
                [script.path, "--root", root.path, "--action", "status", "--json"],
                cwd: root
            ), code == 0,
                  let data = out.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let patches = json["patches"] as? [String: [String: Any]] else {
                return nil
            }
            var mapped: [String: DiskPatchInfo] = [:]
            for (id, info) in patches {
                let raw = info["status"] as? String ?? "unknown"
                let detail = info["detail"] as? String ?? ""
                let needsBridge = info["needs_bridge"] as? Bool ?? false
                mapped[id] = DiskPatchInfo(
                    status: DiskPatchStatus(rawValue: raw) ?? .unknown,
                    detail: detail,
                    needsBridge: needsBridge
                )
            }
            return mapped
        }.value

        if let result {
            diskStatuses = result
        }
    }

    private func applySelectedPatches() async {
        guard let root = store.repoRoot else {
            patcherError = "Choose your WinMac folder in Settings → Tools first."
            return
        }
        guard let script = patcherScriptURL, FileManager.default.fileExists(atPath: script.path) else {
            patcherError = "Bundled performance patcher files are missing from the app."
            return
        }
        let selectedIds = Self.allPatches.filter { binding(for: $0.id).wrappedValue }.map(\.id)
        if selectedIds.isEmpty {
            showStatus("No patches enabled. Turn on the patches you want, then click Apply Patches.", warning: true)
            return
        }

        patcherError = nil
        isApplyingPatches = true
        showStatus("Checking selected patches in WinMac…", warning: false)
        defer { isApplyingPatches = false }

        let joined = selectedIds.joined(separator: ",")
        let outcome: Result<(applied: [String], skipped: [String], failed: [String: String], rebuilt: Bool), Error> =
            await Task.detached(priority: .userInitiated) {
                let (code, out) = try Self.runProcess(
                    "/usr/bin/python3",
                    [script.path, "--root", root.path, "--action", "apply", "--patches", joined, "--json"],
                    cwd: root
                )
                guard let data = out.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw FasterMP.Failure("Patcher returned unexpected output (exit \(code)): \(out.prefix(200))")
                }
                if let err = json["error"] as? String {
                    throw FasterMP.Failure(err)
                }
                let applied = json["applied"] as? [String] ?? []
                let skipped = json["skipped"] as? [String] ?? []
                let failed = json["failed"] as? [String: String] ?? [:]
                let needsBridge = json["needs_bridge"] as? Bool ?? false
                let needsRebuild = json["needs_rebuild"] as? Bool ?? false

                if code != 0 && applied.isEmpty {
                    let msg = failed.map { "\($0.key): \($0.value)" }.joined(separator: "; ")
                    throw FasterMP.Failure(msg.isEmpty ? "Patch operation failed." : msg)
                }

                var rebuilt = false
                if needsBridge {
                    let mingw = FileManager.default.fileExists(atPath: "/opt/homebrew/bin/x86_64-w64-mingw32-gcc")
                        ? "/opt/homebrew/bin/x86_64-w64-mingw32-gcc" : "/usr/local/bin/x86_64-w64-mingw32-gcc"
                    let (bCode, bOut) = try Self.runProcess(
                        "/bin/sh",
                        ["tools/macos/metal-bridge.sh", "target/metal", mingw],
                        cwd: root
                    )
                    guard bCode == 0 else {
                        let tail = bOut.components(separatedBy: "\n").suffix(4).joined(separator: " ")
                        throw FasterMP.Failure("Metal bridge rebuild failed: \(tail)")
                    }
                    rebuilt = true
                }
                if needsRebuild {
                    let (cCode, cOut) = try Self.runProcess(
                        "/usr/bin/env",
                        ["cargo", "build", "--release", "-p", "winmac", "--target", "x86_64-pc-windows-gnullvm"],
                        cwd: root
                    )
                    guard cCode == 0 else {
                        let tail = cOut.components(separatedBy: "\n").suffix(4).joined(separator: " ")
                        throw FasterMP.Failure("WinMac rebuild failed: \(tail)")
                    }
                    rebuilt = true
                }
                return (applied, skipped, failed, rebuilt)
            }.result

        await refreshPatchStatus()

        switch outcome {
        case .success(let res):
            if !res.failed.isEmpty {
                let details = res.failed.map { "\($0.key): \($0.value)" }.joined(separator: "; ")
                patcherError = "Some patches could not be applied: \(details)"
            }
            if res.applied.isEmpty && res.failed.isEmpty {
                showStatus("All \(res.skipped.count) enabled patch(es) are already installed. No changes made.", warning: false)
            } else if res.rebuilt {
                showStatus("Applied \(res.applied.count) patch(es) (\(res.skipped.count) already installed) and rebuilt WinMac.", warning: false)
            } else {
                showStatus("Applied \(res.applied.count) patch(es) (\(res.skipped.count) already installed).", warning: false)
            }
        case .failure(let err):
            patcherError = err.localizedDescription
            showStatus("Patching failed — WinMac was rolled back safely.", warning: true)
        }
    }

    // MARK: - Reusable Components

    private var statusLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: statusIsWarning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.caption)
            Text(statusMessage)
                .font(.caption.weight(.medium))
                .lineLimit(2)
        }
        .foregroundStyle(statusIsWarning ? Color.orange : Theme.accent)
        .transition(.opacity)
    }

    private func showStatus(_ message: String, warning: Bool) {
        withAnimation(.easeOut(duration: 0.15)) {
            statusMessage = message
            statusIsWarning = warning
        }
    }

    private var arm64RuntimeNote: String {
        let fm = FileManager.default
        let localWine = store.repoRoot?.appendingPathComponent("target/wine-arm64/bin/wine").path
        let cachedWine = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/winmac-macos-arm64/target/wine-arm64/bin/wine").path
        let installed = (localWine.map { fm.fileExists(atPath: $0) } ?? false) || fm.fileExists(atPath: cachedWine)
        if installed {
            return "Native ARM64 Wine removes Rosetta 2 overhead for WinMac while running x86-64 mods through CrossArch or FEX."
        }
        return "Native ARM64 Wine is not installed yet — run tools/macos/setup-arm64.sh first (or use Rosetta 2)."
    }

    private func sectionCard<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        SectionSurface(title: title, systemImage: systemImage, content: content)
    }

    private func pickerRow(
        title: String,
        subtitle: String,
        selection: Binding<String>,
        choices: [(id: String, label: String)]
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            Picker(title, selection: selection) {
                ForEach(choices, id: \.id) { choice in
                    Text(choice.label).tag(choice.id)
                }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 216)
        }
    }

    private func toggleRow(
        title: String,
        subtitle: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }

    private func sliderRow(
        title: String,
        subtitle: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Theme.accent.opacity(0.12)))
            }
            Slider(value: value, in: range, step: 0.05)
                .controlSize(.small)
        }
    }
}

private struct PatchRow: View {
    let patch: PatchDescriptor
    @Binding var isOn: Bool
    let diskInfo: DiskPatchInfo?
    let spillEnabled: Bool
    let onToggle: (Bool) -> Void

    @State private var isHovering = false

    private var unmetDependency: Bool {
        patch.requiresSpill && !spillEnabled
    }

    private var statusBadge: (label: String, color: Color)? {
        guard let info = diskInfo else { return nil }
        switch info.status {
        case .applied:
            return isOn ? ("Applied", Theme.accent) : ("Installed · Off", .secondary)
        case .notApplied, .partial:
            return isOn ? ("Pending apply", .orange) : nil
        case .updatedOverwritten:
            return ("Updated · Reapply", .orange)
        case .incompatible:
            return ("Incompatible", .red)
        case .unknown:
            return nil
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(patch.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isOn ? .primary : .secondary)

                    Text(patch.impact.label)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(
                                patch.impact.isMeasured
                                    ? Theme.accent.opacity(isOn ? 0.14 : 0.07)
                                    : Color.primary.opacity(isOn ? 0.07 : 0.04)
                            )
                        )
                        .foregroundStyle(
                            patch.impact.isMeasured
                                ? (isOn ? Theme.accent : .secondary)
                                : .secondary
                        )

                    if let badge = statusBadge {
                        Text(badge.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(badge.color)
                    }
                }

                Text(patch.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    Text(patch.compatibility)
                        .font(.caption2)
                        .foregroundStyle(unmetDependency && isOn ? Color.orange : Color.secondary.opacity(0.8))
                    if unmetDependency && isOn {
                        Text("· Enable Disk Shader Spill")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                }
            }

            Spacer(minLength: 8)

            Toggle(patch.title, isOn: Binding(
                get: { isOn },
                set: { next in
                    withAnimation(.easeOut(duration: 0.14)) {
                        isOn = next
                    }
                    onToggle(next)
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.top, 2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovering ? Color.primary.opacity(0.035) : Color.clear)
        )
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = inside
            }
        }
    }
}

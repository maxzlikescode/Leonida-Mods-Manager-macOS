import Foundation

enum CompatibilityVerdict: String {
    case compatible = "Compatible"
    case partial = "Runs with Caveats"
    case incompatible = "Incompatible"
}

enum SafetyVerdict: String {
    case clean = "Clean"
    case review = "Review"
    case caution = "Caution"
}

enum FindingLevel {
    case ok
    case info
    case warn
    case error
}

struct Finding: Identifiable {
    let id = UUID()
    let level: FindingLevel
    let title: String
    let detail: String
}

struct AnalyzedFile: Identifiable {
    let id = UUID()
    let relativePath: String
    let fileName: String
    let size: Int64
    let isPlugin: Bool
    let isOverride: Bool
    let isSkippedExe: Bool
    let arch: String?
    let installTarget: String? // relative path inside mods/
    let sourceURL: URL
}

struct ModAnalysisReport: Identifiable {
    let id = UUID()
    let sourceURL: URL
    let displayName: String
    let isZip: Bool
    let stagingDir: URL? // temp dir for extracted zip (cleaned up on cancel/after install)
    let verdict: CompatibilityVerdict
    let safety: SafetyVerdict
    let summary: String
    let files: [AnalyzedFile]
    let installableFiles: [AnalyzedFile]
    let findings: [Finding]
}

enum ModAnalyzer {
    private static let asiHosts: Set<String> = ["vicehook.dll"]
    private static let knownHostBridges: Set<String> = ["sixm_host.dll", "vise_core.dll"]
    private static let overlayIpcMarker = "Local\\gta6master.v1."

    // Proxy, helper-library and disabled-folder rules are adapted from
    // Florida Driving Sim's apps/fds-run/src/mods.rs (GPL-3.0-or-later).
    static let proxyStubs: Set<String> = [
        "dxgi.dll", "d3d12.dll", "d3d11.dll", "dinput8.dll", "xinput1_4.dll",
        "xinput1_3.dll", "version.dll", "winmm.dll", "bink2w64.dll", "dsound.dll"
    ]

    static func isHelperLibrary(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard lower.hasSuffix(".dll") else { return false }
        let exact = ["ucrtbase.dll", "dxil.dll", "dxcompiler.dll", "zlib1.dll", "zlibwapi.dll",
                     "libcurl.dll", "libssl.dll", "libcrypto.dll", "d3dx9_43.dll", "d3dx11_43.dll"]
        let prefixes = ["vcruntime", "msvcp", "msvcr", "concrt", "vccorlib", "api-ms-", "ext-ms-",
                        "d3dcompiler_", "lua5", "luau", "luajit", "minhook", "libgcc_", "libstdc++",
                        "libwinpthread", "libssl-", "libcrypto-"]
        return exact.contains(lower) || prefixes.contains { lower.hasPrefix($0) }
    }

    /// A mod folder is zipped first, so it gets the same checks as an archive.
    private static func analyzeFolder(url: URL) -> ModAnalysisReport {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("\(url.lastPathComponent).zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", url.path, zip.path]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return analyzeSingleFile(url: url)
        }
        return process.terminationStatus == 0 ? analyzeZip(url: zip) : analyzeSingleFile(url: url)
    }

    static func analyze(url: URL) -> ModAnalysisReport {
        if url.hasDirectoryPath { return analyzeFolder(url: url) }
        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
            return analyzeZip(url: url)
        }
        return analyzeSingleFile(url: url)
    }

    private static func analyzeSingleFile(url: URL) -> ModAnalysisReport {
        let fm = FileManager.default
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let attrs = try? fm.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? Int64) ?? 0
        var findings: [Finding] = []
        var hasError = false
        var hasWarn = false
        var safety: SafetyVerdict = .clean

        if ext != "dll" && ext != "asi" {
            findings.append(Finding(
                level: .error,
                title: "Unsupported file type",
                detail: "Expected a .dll, .asi, or .zip mod archive (got .\(ext.isEmpty ? "none" : ext))."
            ))
            let item = AnalyzedFile(
                relativePath: name, fileName: name, size: size,
                isPlugin: false, isOverride: false, isSkippedExe: ext == "exe",
                arch: nil, installTarget: nil, sourceURL: url
            )
            return ModAnalysisReport(
                sourceURL: url, displayName: name, isZip: false, stagingDir: nil,
                verdict: .incompatible, safety: .clean,
                summary: "This file type cannot be loaded directly as a WinMac mod.",
                files: [item], installableFiles: [], findings: findings
            )
        }

        let peResult = inspectPlugin(url: url, relativeName: name)
        findings.append(contentsOf: peResult.findings)
        if peResult.isError { hasError = true }
        if peResult.isWarn { hasWarn = true }
        safety = maxSafety(safety, peResult.safety)

        let item = AnalyzedFile(
            relativePath: name, fileName: name, size: size,
            isPlugin: true, isOverride: false, isSkippedExe: false,
            arch: peResult.arch, installTarget: name, sourceURL: url
        )

        let verdict: CompatibilityVerdict = hasError ? .incompatible : (hasWarn ? .partial : .compatible)
        let summary: String
        switch verdict {
        case .compatible:
            summary = "Ready to install into your WinMac mods folder."
        case .partial:
            summary = "Can load on WinMac, with a few caveats noted below."
        case .incompatible:
            summary = "This plugin cannot run on WinMac as-is."
        }

        return ModAnalysisReport(
            sourceURL: url, displayName: name, isZip: false, stagingDir: nil,
            verdict: verdict, safety: safety, summary: summary,
            files: [item], installableFiles: [item], findings: findings
        )
    }

    /// VISE plugins do nothing when WinMac loads them directly.
    private static func isVisePlugin(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "asi" else { return false }
        if url.lastPathComponent.lowercased() == "vise-luau.asi" { return true }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
        return data.range(of: Data("vise_plugin_init".utf8)) != nil
    }

    private static func analyzeZip(url: URL) -> ModAnalysisReport {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("winmac-mod-inspect-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            return ModAnalysisReport(
                sourceURL: url, displayName: url.lastPathComponent, isZip: true, stagingDir: nil,
                verdict: .incompatible, safety: .clean,
                summary: "Could not create a temporary folder to inspect this archive.",
                files: [], installableFiles: [],
                findings: [Finding(level: .error, title: "Extraction error", detail: error.localizedDescription)]
            )
        }

        // Use Python's zipfile module so non-ASCII filenames in Windows zips never abort extraction.
        let extractScript = """
        import hashlib, pathlib, sys, zipfile
        src = sys.argv[1]
        dst = pathlib.Path(sys.argv[2])
        with zipfile.ZipFile(src, 'r') as z:
            for info in z.infolist():
                if info.is_dir():
                    continue
                name = info.filename.replace('\\\\', '/')
                parts = [p for p in name.split('/') if p not in ('', '.', '..')]
                if not parts:
                    continue
                safe_parts = []
                for p in parts:
                    try:
                        p.encode('ascii')
                        safe_parts.append(p)
                    except UnicodeEncodeError:
                        # Same name in, same name out, so files stay together. Keep the extension.
                        ext = pathlib.PurePosixPath(p).suffix
                        ext = ext if ext.isascii() else ''
                        safe_parts.append('non_ascii_' + hashlib.sha1(p.encode('utf-8')).hexdigest()[:8] + ext)
                out = dst.joinpath(*safe_parts)
                out.parent.mkdir(parents=True, exist_ok=True)
                out.write_bytes(z.read(info))
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = ["-c", extractScript, url.path, tempDir.path]
        let errPipe = Pipe()
        proc.standardError = errPipe
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return ModAnalysisReport(
                sourceURL: url, displayName: url.lastPathComponent, isZip: true, stagingDir: tempDir,
                verdict: .incompatible, safety: .clean,
                summary: "Could not run archive extractor.",
                files: [], installableFiles: [],
                findings: [Finding(level: .error, title: "Extractor failed", detail: error.localizedDescription)]
            )
        }
        if proc.terminationStatus != 0 {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "Unknown zip error"
            return ModAnalysisReport(
                sourceURL: url, displayName: url.lastPathComponent, isZip: true, stagingDir: tempDir,
                verdict: .incompatible, safety: .clean,
                summary: "This ZIP archive could not be extracted.",
                files: [], installableFiles: [],
                findings: [Finding(level: .error, title: "Invalid ZIP", detail: errText.trimmingCharacters(in: .whitespacesAndNewlines))]
            )
        }

        // Enumerate extracted files
        var allFiles: [AnalyzedFile] = []
        var installable: [AnalyzedFile] = []
        var findings: [Finding] = []
        var hasError = false
        var hasWarn = false
        var safety: SafetyVerdict = .clean
        var pluginNames = Set<String>()
        var overrideCount = 0
        var companionCount = 0
        var luaScriptCount = 0
        var skippedExeCount = 0
        // Plugins built for another CPU, judged after we know whether a 64-bit copy exists.
        var otherArch: [(item: AnalyzedFile, result: PluginInspection)] = []
        var x64Names = Set<String>()
        let companionDirs: Set<String> = [
            "scripts", "thumbs", "plugins", "data", "configs", "assets",
            "fonts", "music", "radio-menu-theme", "linux-bridge", "profiles",
            "artwork", "ui", "media", "images", "icons", "textures", "locale", "locales", "lang",
        ]
        let companionExts: Set<String> = ["tsv", "csv", "ini", "toml", "json", "cfg", "lua", "luau", "png", "jpg", "jpeg", "webp", "lsix", "ttf", "otf"]
        let proxyDllNames: Set<String> = ["dinput8.dll", "winmm.dll", "version.dll", "dsound.dll", "xinput1_3.dll", "xinput1_4.dll"]

        let basePath = tempDir.resolvingSymlinksInPath().path
        if let enumerator = fm.enumerator(at: tempDir, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) {
            var urls: [URL] = []
            for case let fileURL as URL in enumerator {
                let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey])
                if vals?.isRegularFile == true {
                    urls.append(fileURL)
                }
            }
            urls.sort { $0.path < $1.path }

            for fileURL in urls {
                let resolvedPath = fileURL.resolvingSymlinksInPath().path
                let rel = resolvedPath.hasPrefix(basePath + "/")
                    ? String(resolvedPath.dropFirst(basePath.count + 1))
                    : fileURL.lastPathComponent
                let fileName = fileURL.lastPathComponent
                let ext = fileURL.pathExtension.lowercased()
                let size = ((try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map(Int64.init) ?? 0
                let lowerParts = rel.lowercased().split(separator: "/").map(String.init)

                // Mod authors park unused files in these.
                if fileName.hasPrefix("._") || lowerParts.dropLast().contains(where: { $0 == "disabled" || $0 == "__macosx" || $0.hasPrefix(".") }) {
                    continue
                }

                if let ovIdx = lowerParts.firstIndex(of: "override"), ovIdx < lowerParts.count - 1 {
                    let subRel = rel.split(separator: "/").dropFirst(ovIdx).joined(separator: "/")
                    let item = AnalyzedFile(
                        relativePath: rel, fileName: fileName, size: size,
                        isPlugin: false, isOverride: true, isSkippedExe: false,
                        arch: nil, installTarget: subRel, sourceURL: fileURL
                    )
                    allFiles.append(item)
                    installable.append(item)
                    overrideCount += 1
                    continue
                }

                if ext == "dll" || ext == "asi" {
                    let peResult = inspectPlugin(url: fileURL, relativeName: rel)
                    let wrongArch = peResult.arch != nil && peResult.arch != "x86-64"
                    if !wrongArch {
                        findings.append(contentsOf: peResult.findings)
                        if peResult.isError { hasError = true }
                        if peResult.isWarn { hasWarn = true }
                        safety = maxSafety(safety, peResult.safety)
                        if peResult.arch == "x86-64" { x64Names.insert(fileName.lowercased()) }
                    }
                    pluginNames.insert(fileName.lowercased())

                    if proxyDllNames.contains(fileName.lowercased()) {
                        hasWarn = true
                        findings.append(Finding(
                            level: .warn,
                            title: "Windows proxy DLL detected (\(fileName))",
                            detail: "Proxy DLL loaders are not needed on WinMac — WinMac loads .asi and .dll mods directly from mods/."
                        ))
                    }

                    // Preserve relative path under mods/ or plugins/ if the zip already has one.
                    let targetRel: String
                    if let modsIdx = lowerParts.firstIndex(of: "mods"), modsIdx < lowerParts.count - 1 {
                        targetRel = rel.split(separator: "/").dropFirst(modsIdx + 1).joined(separator: "/")
                    } else if let plugIdx = lowerParts.firstIndex(of: "plugins"), plugIdx < lowerParts.count - 1 {
                        // WinMac loads only the top of mods/, but VISE loads its own plugins from mods/plugins/.
                        let keep = isVisePlugin(fileURL) ? plugIdx : plugIdx + 1
                        targetRel = rel.split(separator: "/").dropFirst(keep).joined(separator: "/")
                    } else {
                        targetRel = fileName
                    }

                    let item = AnalyzedFile(
                        relativePath: rel, fileName: fileName, size: size,
                        isPlugin: true, isOverride: false, isSkippedExe: false,
                        arch: peResult.arch, installTarget: targetRel, sourceURL: fileURL
                    )
                    if wrongArch {
                        otherArch.append((item, peResult))
                    } else {
                        allFiles.append(item)
                        installable.append(item)
                    }
                } else if ext == "exe" {
                    skippedExeCount += 1
                    allFiles.append(AnalyzedFile(
                        relativePath: rel, fileName: fileName, size: size,
                        isPlugin: false, isOverride: false, isSkippedExe: true,
                        arch: nil, installTarget: nil, sourceURL: fileURL
                    ))
                } else if companionExts.contains(ext) && !fileName.lowercased().hasPrefix("install") && !fileName.lowercased().hasPrefix("sha256") && fileName != ".DS_Store" {
                    // Preserve companion data/scripts/config files inside mods/ (e.g. TSVs, Lua scripts, thumbnails, INIs).
                    let targetRel: String
                    if let modsIdx = lowerParts.firstIndex(of: "mods"), modsIdx < lowerParts.count - 1 {
                        targetRel = rel.split(separator: "/").dropFirst(modsIdx + 1).joined(separator: "/")
                    } else if let plugIdx = lowerParts.firstIndex(of: "plugins"), plugIdx < lowerParts.count - 1 {
                        targetRel = rel.split(separator: "/").dropFirst(plugIdx + 1).joined(separator: "/")
                    } else if let dirIdx = lowerParts.firstIndex(where: { companionDirs.contains($0) }), dirIdx < lowerParts.count - 1 {
                        targetRel = rel.split(separator: "/").dropFirst(dirIdx).joined(separator: "/")
                    } else {
                        targetRel = fileName
                    }
                    if ext == "lua" { luaScriptCount += 1 }
                    companionCount += 1
                    let item = AnalyzedFile(
                        relativePath: rel, fileName: fileName, size: size,
                        isPlugin: false, isOverride: false, isSkippedExe: false,
                        arch: nil, installTarget: targetRel, sourceURL: fileURL
                    )
                    allFiles.append(item)
                    installable.append(item)
                } else {
                    allFiles.append(AnalyzedFile(
                        relativePath: rel, fileName: fileName, size: size,
                        isPlugin: false, isOverride: false, isSkippedExe: false,
                        arch: nil, installTarget: nil, sourceURL: fileURL
                    ))
                }
            }
        }

        for (item, result) in otherArch {
            if x64Names.contains(item.fileName.lowercased()) {
                // Installing both would let one overwrite the other, so leave this one out.
                allFiles.append(AnalyzedFile(
                    relativePath: item.relativePath, fileName: item.fileName, size: item.size,
                    isPlugin: false, isOverride: false, isSkippedExe: false,
                    arch: item.arch, installTarget: nil, sourceURL: item.sourceURL
                ))
                findings.append(Finding(
                    level: .info,
                    title: "Skipping \(item.relativePath)",
                    detail: "The archive also has a 64-bit copy of this file, which will be installed instead."
                ))
            } else {
                allFiles.append(item)
                installable.append(item)
                findings.append(contentsOf: result.findings)
                if result.isError { hasError = true }
                if result.isWarn { hasWarn = true }
                safety = maxSafety(safety, result.safety)
            }
        }

        // A proxy DLL next to a real plugin is only a loader stub. VISE bundles keep theirs.
        let names = installable.filter { $0.isPlugin }.map { $0.fileName.lowercased() }
        if !names.contains("vise_core.dll"),
           names.contains(where: { !proxyStubs.contains($0) && !isHelperLibrary($0) }) {
            for stub in installable where stub.isPlugin && proxyStubs.contains(stub.fileName.lowercased()) {
                findings.append(Finding(level: .info, title: "Leaving out \(stub.fileName)",
                                        detail: "It is a Windows loader stub. The plugin beside it loads without it."))
            }
            installable.removeAll { $0.isPlugin && proxyStubs.contains($0.fileName.lowercased()) }
        }

        let sharedTargets = Dictionary(grouping: installable) { ($0.installTarget ?? "").lowercased() }
            .filter { $0.value.count > 1 }
        for (target, items) in sharedTargets.sorted(by: { $0.key < $1.key }) {
            hasWarn = true
            findings.append(Finding(
                level: .warn,
                title: "\(items.count) files would be saved as \(target)",
                detail: "Only the last one is kept: \(items.map(\.relativePath).joined(separator: ", ")). Check the mod's readme for which version you need."
            ))
        }

        if pluginNames.contains("sixm_host.dll") && pluginNames.contains("sixm.dll") {
            findings.insert(Finding(
                level: .ok,
                title: "SixM / FasterMP host bridge detected",
                detail: "WinMac will automatically wire LARP_GAME_EXE, LARP_MODS, SIXM_CLIENT_DLL, and the direct Metal overlay bridge (F8 / F9)."
            ), at: 0)
        } else if pluginNames.contains("sixm.dll") && !pluginNames.contains("sixm_host.dll") {
            hasWarn = true
            findings.append(Finding(
                level: .warn,
                title: "Missing sixm_host.dll",
                detail: "sixm.dll usually requires sixm_host.dll beside it to initialize inside WinMac."
            ))
        }

        if pluginNames.contains(where: { asiHosts.contains($0) }) {
            hasWarn = true
            findings.append(Finding(
                level: .warn,
                title: "ViceHook / VINCO detected (Wine Direct2D caveat)",
                detail: "ViceHook binds natives and loads .asi scripts on WinMac, but its Direct2D DC overlay fails under Wine ('overlay: no Direct2D DC target, drawing is off'), so the F4 menu will not draw natively. Also single-player only — disable sixm_host.dll to avoid black screens after loading."
            ))
        }

        if overrideCount > 0 {
            findings.append(Finding(
                level: .ok,
                title: "\(overrideCount) loose-file override(s)",
                detail: "Files inside override/ will shadow G:\\... automatically without modifying your game dump."
            ))
        }

        if companionCount > 0 {
            findings.append(Finding(
                level: .ok,
                title: "\(companionCount) companion mod file(s) preserved",
                detail: "Configs, TSV catalogs, images, and Lua scripts (\(luaScriptCount) .lua) will keep their folder layout inside mods/."
            ))
        }

        if skippedExeCount > 0 {
            findings.append(Finding(
                level: .info,
                title: "Skipping \(skippedExeCount) Windows .exe file(s)",
                detail: "WinMac loads mod DLLs natively at launch—external Windows injector/launcher executables are not installed."
            ))
        }

        if installable.isEmpty {
            hasError = true
            findings.append(Finding(
                level: .error,
                title: "No usable mod files found",
                detail: "No .dll, .asi, or override/ files were found inside this archive."
            ))
        }

        let verdict: CompatibilityVerdict
        if installable.isEmpty || hasError {
            verdict = .incompatible
        } else if hasWarn {
            verdict = .partial
        } else {
            verdict = .compatible
        }

        let summary: String
        switch verdict {
        case .compatible:
            summary = "Ready to add \(installable.count) item(s) to your WinMac mods folder."
        case .partial:
            summary = "Can run on WinMac (\(installable.count) installable item(s)), with caveats listed below."
        case .incompatible:
            summary = "This archive cannot run on WinMac as-is."
        }

        return ModAnalysisReport(
            sourceURL: url, displayName: url.lastPathComponent, isZip: true, stagingDir: tempDir,
            verdict: verdict, safety: safety, summary: summary,
            files: allFiles, installableFiles: installable, findings: findings
        )
    }

    private struct PluginInspection {
        var arch: String?
        var findings: [Finding] = []
        var isError = false
        var isWarn = false
        var safety: SafetyVerdict = .clean
    }

    private static func inspectPlugin(url: URL, relativeName: String) -> PluginInspection {
        var res = PluginInspection()
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            res.isError = true
            res.findings.append(Finding(level: .error, title: relativeName, detail: "Could not read file."))
            return res
        }
        guard data.count >= 0x40, data[0] == 0x4D, data[1] == 0x5A else {
            res.isError = true
            res.findings.append(Finding(level: .error, title: "\(relativeName): Not a Windows PE", detail: "Missing MZ header."))
            return res
        }
        let peOff = readU32(data, 0x3C)
        guard peOff >= 0x40, peOff + 24 <= data.count,
              data[peOff] == 0x50, data[peOff + 1] == 0x45, data[peOff + 2] == 0, data[peOff + 3] == 0 else {
            res.isError = true
            res.findings.append(Finding(level: .error, title: "\(relativeName): Invalid PE header", detail: "Missing PE signature."))
            return res
        }

        let machine = readU16(data, peOff + 4)
        let numSec = readU16(data, peOff + 6)
        let optSz = readU16(data, peOff + 20)
        let optOff = peOff + 24

        switch machine {
        case 0x8664:
            res.arch = "x86-64"
        case 0x014C:
            res.arch = "x86 (32-bit)"
            res.isError = true
            res.findings.append(Finding(
                level: .error,
                title: "\(relativeName): 32-bit DLL",
                detail: "WinMac runs 64-bit x86-64 Xbox Series binaries; 32-bit plugins cannot load."
            ))
            return res
        case 0xAA64:
            res.arch = "ARM64"
            res.isError = true
            res.findings.append(Finding(
                level: .error,
                title: "\(relativeName): Windows ARM64 DLL",
                detail: "WinMac expects x86-64 Windows plugins inside Wine."
            ))
            return res
        default:
            res.arch = String(format: "0x%04X", machine)
            res.isError = true
            res.findings.append(Finding(
                level: .error,
                title: "\(relativeName): Unsupported architecture (\(res.arch!))",
                detail: "Only x86-64 Windows DLL/ASI plugins are supported."
            ))
            return res
        }

        // Parse sections
        let secOff = optOff + optSz
        var sections: [(name: String, va: Int, vsz: Int, rawPtr: Int, rawSz: Int)] = []
        for i in 0..<numSec {
            let off = secOff + i * 40
            guard off + 40 <= data.count else { break }
            let nameData = data.subdata(in: off..<(off + 8))
            let sname = String(data: nameData, encoding: .ascii)?.trimmingCharacters(in: .controlCharacters) ?? ""
            let vsz = readU32(data, off + 8)
            let vrva = readU32(data, off + 12)
            let rsz = readU32(data, off + 16)
            let rptr = readU32(data, off + 20)
            sections.append((sname, vrva, vsz, rptr, rsz))
        }

        func rvaToOff(_ rva: Int) -> Int? {
            for s in sections {
                if rva >= s.va && rva < s.va + max(s.vsz, s.rawSz) {
                    let off = s.rawPtr + (rva - s.va)
                    if off >= 0 && off < s.rawPtr + s.rawSz && off < data.count {
                        return off
                    }
                }
            }
            return nil
        }

        func readCStr(_ off: Int) -> String {
            var end = off
            let limit = min(data.count, off + 256)
            while end < limit && data[end] != 0 { end += 1 }
            return String(data: data.subdata(in: off..<end), encoding: .ascii) ?? ""
        }

        // Parse exports
        var exports = Set<String>()
        var imports = Set<String>()
        if optOff + 128 <= data.count {
            let expRva = readU32(data, optOff + 112)
            if expRva > 0, let eo = rvaToOff(expRva), eo + 40 <= data.count {
                let nNames = readU32(data, eo + 24)
                let anRva = readU32(data, eo + 32)
                if let ano = rvaToOff(anRva) {
                    for i in 0..<min(nNames, 200) {
                        guard ano + i * 4 + 4 <= data.count else { break }
                        let nrva = readU32(data, ano + i * 4)
                        if let no = rvaToOff(nrva) {
                            exports.insert(readCStr(no))
                        }
                    }
                }
            }

            // Parse imports
            let impRva = readU32(data, optOff + 120)
            if impRva > 0, var io = rvaToOff(impRva) {
                while io + 20 <= data.count {
                    let oft = readU32(data, io)
                    let nameRva = readU32(data, io + 12)
                    let ft = readU32(data, io + 16)
                    if oft == 0 && nameRva == 0 && ft == 0 { break }
                    if let no = rvaToOff(nameRva) {
                        imports.insert(readCStr(no).lowercased())
                    }
                    io += 20
                }
            }
        }

        // Positive compatibility detections
        if exports.contains("WinMacModInit") {
            res.findings.append(Finding(
                level: .ok,
                title: "\(relativeName): Native WinMacModInit API",
                detail: "Built specifically for WinMac with direct game base/pattern helpers."
            ))
        }

        if exports.contains("vise_plugin_init") {
            res.findings.append(Finding(
                level: .ok,
                title: "\(relativeName): VISE plugin detected",
                detail: "WinMac natively bootstraps mods/vise/vise_core.dll so vise_plugin_init plugins (like Custom Radio) can load inside mods/vise/plugins/."
            ))
        }

        let lowerName = url.lastPathComponent.lowercased()
        let overlayMarkerBytes = Data(overlayIpcMarker.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        if data.range(of: overlayMarkerBytes) != nil {
            res.findings.append(Finding(
                level: .ok,
                title: "\(relativeName): Loader IPC supported natively",
                detail: "WinMac automatically creates the shared-memory handshake and game-window hook (no external .exe injector needed)."
            ))
        }

        if knownHostBridges.contains(lowerName) {
            res.findings.append(Finding(
                level: .ok,
                title: "\(relativeName): Known host bridge",
                detail: "x86-64 PE host bridge supported by WinMac."
            ))
        } else {
            res.findings.append(Finding(
                level: .ok,
                title: "\(relativeName): Valid x86-64 PE",
                detail: "Matches WinMac's Wine x86-64 runtime."
            ))
        }

        // Graphics / renderer notes
        if imports.contains("d3d12.dll") && !lowerName.contains("sixm") {
            res.isWarn = true
            res.findings.append(Finding(
                level: .warn,
                title: "\(relativeName): Imports d3d12.dll",
                detail: "WinMac uses native Metal instead of Windows D3D12. D3D12/ReShade hooks will not render over Metal."
            ))
        } else if imports.contains("d3d11.dll") {
            res.findings.append(Finding(
                level: .info,
                title: "\(relativeName): Uses D3D11 overlay window",
                detail: "Separate D3D11 overlay windows can work alongside Metal through Wine."
            ))
        }

        // WebView2 caveat
        if containsAscii(data, "WebView2") {
            res.isWarn = true
            res.findings.append(Finding(
                level: .warn,
                title: "\(relativeName): Uses WebView2 NUI",
                detail: "Edge WebView2 is not installed under macOS Wine; the mod may fall back to its classic UI."
            ))
        }

        // Network & security heuristics
        let netDlls = imports.intersection(["ws2_32.dll", "winhttp.dll", "wininet.dll"])
        if !netDlls.isEmpty {
            res.findings.append(Finding(
                level: .info,
                title: "\(relativeName): Network access (\(netDlls.sorted().joined(separator: ", ")))",
                detail: "Normal for multiplayer clients/updaters; review if this is a single-player-only mod."
            ))
        }

        let cautionTokens = [
            "CurrentVersion\\Run", "Login Data", "CryptUnprotectData",
            "discord.com/api/webhooks", "api.telegram.org", "metamask", "exodus"
        ]
        var hitCaution: [String] = []
        for token in cautionTokens {
            if containsAsciiCaseInsensitive(data, token) {
                hitCaution.append(token)
            }
        }
        if !hitCaution.isEmpty {
            res.safety = .caution
            res.isWarn = true
            res.findings.append(Finding(
                level: .warn,
                title: "\(relativeName): Suspicious strings detected",
                detail: "Matched: \(hitCaution.joined(separator: ", ")). Only install if you fully trust the source."
            ))
        }

        let reviewTokens = ["schtasks", "certutil", "bitsadmin"]
        var hitReview: [String] = []
        for token in reviewTokens {
            if containsAsciiCaseInsensitive(data, token) {
                hitReview.append(token)
            }
        }
        if !hitReview.isEmpty {
            res.safety = maxSafety(res.safety, .review)
            res.findings.append(Finding(
                level: .info,
                title: "\(relativeName): System tool references",
                detail: "Matched: \(hitReview.joined(separator: ", "))."
            ))
        }

        return res
    }

    private static func maxSafety(_ a: SafetyVerdict, _ b: SafetyVerdict) -> SafetyVerdict {
        func rank(_ s: SafetyVerdict) -> Int {
            switch s {
            case .clean: return 0
            case .review: return 1
            case .caution: return 2
            }
        }
        return rank(a) >= rank(b) ? a : b
    }

    private static func readU16(_ data: Data, _ off: Int) -> Int {
        Int(data[off]) | (Int(data[off + 1]) << 8)
    }

    private static func readU32(_ data: Data, _ off: Int) -> Int {
        Int(data[off])
            | (Int(data[off + 1]) << 8)
            | (Int(data[off + 2]) << 16)
            | (Int(data[off + 3]) << 24)
    }

    private static func containsAscii(_ data: Data, _ needle: String) -> Bool {
        data.range(of: Data(needle.utf8)) != nil
    }

    private static func containsAsciiCaseInsensitive(_ data: Data, _ needle: String) -> Bool {
        let low = Array(needle.lowercased().utf8)
        guard !low.isEmpty, data.count >= low.count else { return false }
        let limit = data.count - low.count
        var i = 0
        // Fast scan bounded for large binaries (check first 32 MB)
        let cap = min(limit, 32 * 1024 * 1024)
        while i <= cap {
            let b = data[i]
            let lb = (b >= 65 && b <= 90) ? b + 32 : b
            if lb == low[0] {
                var ok = true
                for j in 1..<low.count {
                    let bj = data[i + j]
                    let lbj = (bj >= 65 && bj <= 90) ? bj + 32 : bj
                    if lbj != low[j] { ok = false; break }
                }
                if ok { return true }
            }
            i += 1
        }
        return false
    }
}

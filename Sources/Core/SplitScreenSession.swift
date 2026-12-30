import Combine
import Foundation
import GameController
import SwiftUI

enum SplitScreenLayout: String, CaseIterable, Identifiable {
    case sharedScreen = "shared_screen"
    case sideBySide = "side_by_side"
    case topBottom = "top_bottom"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sharedScreen: return "Shared Screen"
        case .sideBySide: return "Side-by-Side"
        case .topBottom: return "Top / Bottom"
        }
    }

    var icon: String {
        switch self {
        case .sharedScreen: return "rectangle.fill"
        case .sideBySide: return "rectangle.split.2x1"
        case .topBottom: return "rectangle.split.1x2"
        }
    }
}

enum SplitInputDevice: Hashable, Identifiable {
    case keyboardMouse
    case controller(index: Int, name: String)

    var id: String {
        switch self {
        case .keyboardMouse: return "kbm"
        case .controller(let idx, _): return "ctrl_\(idx)"
        }
    }

    var label: String {
        switch self {
        case .keyboardMouse: return "Keyboard & Mouse"
        case .controller(let idx, let name): return "Controller \(idx + 1) · \(name)"
        }
    }

    var isKeyboardMouse: Bool {
        if case .keyboardMouse = self { return true }
        return false
    }

    var wireKind: String {
        isKeyboardMouse ? "keyboard_mouse" : "controller"
    }

    var controllerIndex: Int {
        if case .controller(let idx, _) = self { return idx }
        return -1
    }
}

@MainActor
final class SplitScreenSession: ObservableObject {
    @Published var isActive: Bool = false
    @Published var layout: SplitScreenLayout = .sideBySide
    @Published var mode: MultiplayerMode = .storyStart
    @Published var p1Protagonist: Protagonist = .jason
    @Published var p2Protagonist: Protagonist = .lucia
    @Published var p1Device: SplitInputDevice = .keyboardMouse
    @Published var p2Device: SplitInputDevice = .keyboardMouse
    @Published var connectedControllers: [SplitInputDevice] = []
    @Published var statusMessage: String = ""
    @Published var saveStatus: String = ""

    private var cancellables: Set<AnyCancellable> = []
    private weak var modsStore: ModStore?

    // UserDefaults keys shared with ModStore singleplayer launch prompt.
    static let pendingPromptKey = "splitScreenPendingSingleplayerPrompt"
    static let lastModeKey = "splitScreenLastMode"
    static let backupOriginalPathKey = "splitScreenBackupOriginalPath"
    static let backupFolderNameKey = "splitScreenBackupFolderName"

    static var splitScreenSavesRoot: URL {
        SavesView.savesRoot.deletingLastPathComponent().appendingPathComponent("SplitScreenSaves", isDirectory: true)
    }

    static var splitScreenBackupRoot: URL {
        SavesView.savesRoot.deletingLastPathComponent().appendingPathComponent("SplitScreenBackups/singleplayer_backup", isDirectory: true)
    }

    var availableDevices: [SplitInputDevice] {
        [.keyboardMouse] + connectedControllers
    }

    /// Strict validation matching LAN rules + macOS single-cursor constraint.
    var validationError: String? {
        if p1Protagonist == p2Protagonist {
            return "Players must choose different protagonists (one Jason, one Lucia)."
        }
        if p1Device.isKeyboardMouse && p2Device.isKeyboardMouse {
            return "Two Keyboard & Mouse players are not supported because macOS only has one cursor. Connect a controller for Player 2."
        }
        if case let .controller(i1, _) = p1Device,
           case let .controller(i2, _) = p2Device,
           i1 == i2 {
            return "Both players cannot use the same controller. Assign a different controller to Player 2."
        }
        if case let .controller(idx, _) = p1Device, idx >= connectedControllers.count {
            return "Player 1's selected controller is disconnected."
        }
        if case let .controller(idx, _) = p2Device, idx >= connectedControllers.count {
            return "Player 2's selected controller is disconnected."
        }
        return nil
    }

    var canStart: Bool {
        validationError == nil
    }

    init() {
        refreshControllers()
        // Auto-assign first connected controller to Player 2 when available.
        if let firstCtrl = connectedControllers.first {
            p2Device = firstCtrl
        }
        NotificationCenter.default.publisher(for: .GCControllerDidConnect)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshControllers() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshControllers() }
            .store(in: &cancellables)
    }

    func attachStore(_ store: ModStore) {
        self.modsStore = store
    }

    func refreshControllers() {
        let ctrls = GCController.controllers().enumerated().map { idx, ctrl in
            let name = ctrl.vendorName?.trimmingCharacters(in: .whitespacesAndNewlines)
            return SplitInputDevice.controller(index: idx, name: (name?.isEmpty == false ? name! : "Gamepad"))
        }
        connectedControllers = ctrls
        // Keep P2 on a valid controller if one just connected and P2 had KB+M clash.
        if !isActive, p1Device.isKeyboardMouse, p2Device.isKeyboardMouse, let first = ctrls.first {
            p2Device = first
        }
    }

    func setProtagonist(_ choice: Protagonist, forPlayer player: Int) {
        guard !isActive else { return }
        if player == 1 {
            p1Protagonist = choice
        } else {
            p2Protagonist = choice
        }
    }

    func setDevice(_ device: SplitInputDevice, forPlayer player: Int) {
        guard !isActive else { return }
        if player == 1 {
            p1Device = device
        } else {
            p2Device = device
        }
    }

    func setMode(_ newMode: MultiplayerMode) {
        guard !isActive else { return }
        mode = newMode
        prepareSplitScreenSave(for: newMode, markPendingPrompt: false)
    }

    func startSession() {
        if let err = validationError {
            statusMessage = err
            return
        }
        prepareSplitScreenSave(for: mode, markPendingPrompt: true)
        isActive = true
        let modeName: String = (mode == .storyHostSave) ? "Story (Current Save)" : mode.shortLabel
        statusMessage = "Split-screen active (\(layout.label) · \(modeName)) — \(p1Protagonist.displayName) vs \(p2Protagonist.displayName). Character swapping is locked."
        writeSplitScreenConfig()
    }

    func stopSession() {
        isActive = false
        statusMessage = "Split-screen stopped. Next time you launch Singleplayer, you'll be asked whether to continue the split-screen save or restore your backed-up save."
        writeSplitScreenConfig()
    }

    func setLayout(_ newLayout: SplitScreenLayout) {
        layout = newLayout
        if isActive {
            writeSplitScreenConfig()
        }
    }

    // MARK: - Singleplayer Story Save Backup & Restore

    func backupSingleplayerSaveIfNeeded() {
        let fm = FileManager.default
        guard let latest = Self.latestStorySaveFolder() else {
            saveStatus = "No existing Singleplayer Story save found yet to back up."
            return
        }
        do {
            try fm.createDirectory(at: Self.splitScreenBackupRoot, withIntermediateDirectories: true)
            let folderName = latest.lastPathComponent
            let backupDst = Self.splitScreenBackupRoot.appendingPathComponent(folderName, isDirectory: true)
            if fm.fileExists(atPath: backupDst.path) {
                try fm.removeItem(at: backupDst)
            }
            try fm.copyItem(at: latest, to: backupDst)
            let defaults = UserDefaults.standard
            defaults.set(latest.path, forKey: Self.backupOriginalPathKey)
            defaults.set(folderName, forKey: Self.backupFolderNameKey)
            saveStatus = "Singleplayer Story save backed up safely to SplitScreenBackups."
        } catch {
            saveStatus = "Could not back up Singleplayer save: \(error.localizedDescription)"
        }
    }

    func prepareSplitScreenSave(for targetMode: MultiplayerMode, markPendingPrompt: Bool) {
        let fm = FileManager.default
        let dst = Self.splitScreenSavesRoot.appendingPathComponent(targetMode.rawValue, isDirectory: true)
        do {
            if markPendingPrompt {
                backupSingleplayerSaveIfNeeded()
                let defaults = UserDefaults.standard
                defaults.set(true, forKey: Self.pendingPromptKey)
                defaults.set(targetMode.rawValue, forKey: Self.lastModeKey)
            }
            try fm.createDirectory(at: dst, withIntermediateDirectories: true)
            if targetMode == .storyHostSave {
                if let latest = Self.latestStorySaveFolder() {
                    let snap = dst.appendingPathComponent("current_save_snapshot", isDirectory: true)
                    if fm.fileExists(atPath: snap.path) { try fm.removeItem(at: snap) }
                    try fm.copyItem(at: latest, to: snap)
                    saveStatus = "Copied current Story save into SplitScreenSaves/\(targetMode.rawValue) (original backed up)."
                } else {
                    saveStatus = "Split-screen folder ready (no current Story save found yet)."
                }
            } else if targetMode == .freeRoam {
                saveStatus = "Free Roam isolated in SplitScreenSaves/free_roam (story disabled, spawns at last safehouse)."
            } else {
                saveStatus = "Fresh Story save isolated in SplitScreenSaves/story_start (original backed up)."
            }
        } catch {
            saveStatus = "Could not prepare split-screen save folder: \(error.localizedDescription)"
        }
    }

    static func hasPendingSingleplayerPrompt() -> Bool {
        UserDefaults.standard.bool(forKey: pendingPromptKey)
    }

    static func lastModeDisplayName() -> String {
        let raw = UserDefaults.standard.string(forKey: lastModeKey) ?? MultiplayerMode.storyStart.rawValue
        guard let mode = MultiplayerMode(rawValue: raw) else { return "Story" }
        return mode == .storyHostSave ? "Story (Current Save)" : mode.shortLabel
    }

    @discardableResult
    static func continueSplitScreenSaveStatic() -> String {
        UserDefaults.standard.set(false, forKey: pendingPromptKey)
        return "Continuing Split-Screen save (\(lastModeDisplayName())). Your Singleplayer backup remains safe in SplitScreenBackups."
    }

    @discardableResult
    static func restoreSingleplayerBackupStatic() -> String {
        let fm = FileManager.default
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: pendingPromptKey)

        guard let originalPath = defaults.string(forKey: backupOriginalPathKey),
              let folderName = defaults.string(forKey: backupFolderNameKey) else {
            return "No Singleplayer backup metadata found — launching existing save."
        }
        let backupSrc = splitScreenBackupRoot.appendingPathComponent(folderName, isDirectory: true)
        guard fm.fileExists(atPath: backupSrc.path) else {
            return "Singleplayer backup folder not found — launching existing save."
        }
        let originalURL = URL(fileURLWithPath: originalPath, isDirectory: true)
        do {
            try fm.createDirectory(at: originalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: originalURL.path) {
                try fm.removeItem(at: originalURL)
            }
            try fm.copyItem(at: backupSrc, to: originalURL)
            return "Restored your backed-up Singleplayer Story save."
        } catch {
            return "Could not restore backup: \(error.localizedDescription)"
        }
    }

    private static func latestStorySaveFolder() -> URL? {
        let fm = FileManager.default
        let root = SavesView.savesRoot
        func children(_ url: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        }
        func mtime(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        return children(root)
            .flatMap { children($0.appendingPathComponent("saves")) }
            .flatMap(children)
            .filter { $0.lastPathComponent.hasPrefix("00000000-0000-0000-0000-") }
            .max { mtime($0) < mtime($1) }
    }

    private func writeSplitScreenConfig() {
        guard let mods = modsStore?.modsDir else { return }
        let fm = FileManager.default
        let dir = mods.appendingPathComponent("scripts/lml_duo", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let v1: [String: Double]
        let v2: [String: Double]
        switch layout {
        case .sharedScreen:
            v1 = ["x": 0.0, "y": 0.0, "w": 1.0, "h": 1.0]
            v2 = ["x": 0.0, "y": 0.0, "w": 1.0, "h": 1.0]
        case .topBottom:
            v1 = ["x": 0.0, "y": 0.0, "w": 1.0, "h": 0.5]
            v2 = ["x": 0.0, "y": 0.5, "w": 1.0, "h": 0.5]
        case .sideBySide:
            v1 = ["x": 0.0, "y": 0.0, "w": 0.5, "h": 1.0]
            v2 = ["x": 0.5, "y": 0.0, "w": 0.5, "h": 1.0]
        }
        let isFreeRoam = (mode == .freeRoam)

        let payload: [String: Any] = [
            "in_session": isActive,
            "split_screen": isActive,
            "split_layout": layout.rawValue,
            "session_mode": mode.rawValue,
            "free_roam": isActive && isFreeRoam,
            "disable_story": isActive && isFreeRoam,
            "disable_story_missions": isActive && isFreeRoam,
            "disable_story_cutscenes": isActive && isFreeRoam,
            "disable_story_calls": isActive && isFreeRoam,
            "disable_chapter_restrictions": isActive && isFreeRoam,
            "spawn_policy": (isActive && isFreeRoam) ? "end_of_story_last_safehouse" : "default",
            "isolated_save_dir": "SplitScreenSaves/\(mode.rawValue)",
            "singleplayer_backup_ready": fm.fileExists(atPath: Self.splitScreenBackupRoot.path),
            "swap_disabled": isActive,
            "block_partner_calls": isActive,
            "block_partner_texts": isActive,
            "block_ambient_partner_texts": isActive,
            "allow_other_texts": true,
            "p1_protagonist": p1Protagonist.rawValue,
            "p1_device": p1Device.wireKind,
            "p1_controller_index": p1Device.controllerIndex,
            "p1_viewport": v1,
            "p2_protagonist": p2Protagonist.rawValue,
            "p2_device": p2Device.wireKind,
            "p2_controller_index": p2Device.controllerIndex,
            "p2_viewport": v2,
            "player_count": isActive ? 2 : 0,
            "max_players": 2,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else { return }
        // Write dedicated split_screen.json so LocalMultiplayerSession.writeLockFile() can never overwrite it.
        try? data.write(to: dir.appendingPathComponent("split_screen.json"), options: .atomic)
        try? data.write(to: dir.appendingPathComponent("mp_lock.json"), options: .atomic)
    }
}

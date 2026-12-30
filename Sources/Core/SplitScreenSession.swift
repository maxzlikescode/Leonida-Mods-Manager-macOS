import Combine
import Foundation
import GameController
import SwiftUI

enum SplitScreenLayout: String, CaseIterable, Identifiable {
    case sideBySide = "side_by_side"
    case topBottom = "top_bottom"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sideBySide: return "Side-by-Side"
        case .topBottom: return "Top / Bottom"
        }
    }

    var icon: String {
        switch self {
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
    @Published var p1Protagonist: Protagonist = .jason
    @Published var p2Protagonist: Protagonist = .lucia
    @Published var p1Device: SplitInputDevice = .keyboardMouse
    @Published var p2Device: SplitInputDevice = .keyboardMouse
    @Published var connectedControllers: [SplitInputDevice] = []
    @Published var statusMessage: String = ""

    private var cancellables: Set<AnyCancellable> = []
    private weak var modsStore: ModStore?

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

    func startSession() {
        if let err = validationError {
            statusMessage = err
            return
        }
        isActive = true
        statusMessage = "Split-screen active (\(layout.label)) — \(p1Protagonist.displayName) vs \(p2Protagonist.displayName). Character swapping is locked."
        writeSplitScreenConfig()
    }

    func stopSession() {
        isActive = false
        statusMessage = "Split-screen stopped. Character swapping unlocked."
        writeSplitScreenConfig()
    }

    func setLayout(_ newLayout: SplitScreenLayout) {
        layout = newLayout
        if isActive {
            writeSplitScreenConfig()
        }
    }

    private func writeSplitScreenConfig() {
        guard let mods = modsStore?.modsDir else { return }
        let fm = FileManager.default
        let dir = mods.appendingPathComponent("scripts/lml_duo", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let v1: [String: Double] = (layout == .topBottom)
            ? ["x": 0.0, "y": 0.0, "w": 1.0, "h": 0.5]
            : ["x": 0.0, "y": 0.0, "w": 0.5, "h": 1.0]
        let v2: [String: Double] = (layout == .topBottom)
            ? ["x": 0.0, "y": 0.5, "w": 1.0, "h": 0.5]
            : ["x": 0.5, "y": 0.0, "w": 0.5, "h": 1.0]

        let payload: [String: Any] = [
            "in_session": isActive,
            "split_screen": isActive,
            "split_layout": layout.rawValue,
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
        try? data.write(to: dir.appendingPathComponent("mp_lock.json"), options: .atomic)
    }
}

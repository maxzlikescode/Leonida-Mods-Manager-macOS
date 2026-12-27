import Foundation

// MARK: - Physical Mac Key Model & Normalization

struct MacKeySpec: Identifiable, Hashable, Sendable {
    let id: String          // canonical physical key ID (matches Blender node `key_<id>`)
    let label: String       // display legend
    let shortLabel: String
    let isModifier: Bool
}

enum KeyModifier: String, CaseIterable, Hashable, Codable, Sendable, Comparable {
    case control = "⌃"
    case option = "⌥"
    case command = "⌘"
    case shift = "⇧"

    var sortOrder: Int {
        switch self {
        case .control: return 0
        case .option: return 1
        case .command: return 2
        case .shift: return 3
        }
    }

    static func < (lhs: KeyModifier, rhs: KeyModifier) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    var displayName: String {
        switch self {
        case .control: return "Control"
        case .option: return "Option"
        case .command: return "Command"
        case .shift: return "Shift"
        }
    }
}

struct NormalizedShortcut: Hashable, Sendable {
    let keyId: String              // canonical physical key ID (e.g. "k", "f8", "return")
    let keyLabel: String           // e.g. "K", "F8", "Return"
    let modifiers: [KeyModifier]   // sorted canonical Mac modifiers

    var displayString: String {
        if modifiers.isEmpty { return keyLabel }
        return modifiers.map(\.rawValue).joined(separator: " + ") + " + " + keyLabel
    }

    var rawConfigValue: String {
        if modifiers.isEmpty { return keyLabel }
        let mods = modifiers.map {
            switch $0 {
            case .control: return "Ctrl"
            case .option: return "Alt"
            case .command: return "Cmd"
            case .shift: return "Shift"
            }
        }.joined(separator: "+")
        return "\(mods)+\(keyLabel)"
    }
}

enum KeyNormalizer {
    static let allMacKeys: [MacKeySpec] = [
        // Row 0 — Function row
        MacKeySpec(id: "esc", label: "Escape", shortLabel: "esc", isModifier: false),
        MacKeySpec(id: "f1", label: "F1", shortLabel: "F1", isModifier: false),
        MacKeySpec(id: "f2", label: "F2", shortLabel: "F2", isModifier: false),
        MacKeySpec(id: "f3", label: "F3", shortLabel: "F3", isModifier: false),
        MacKeySpec(id: "f4", label: "F4", shortLabel: "F4", isModifier: false),
        MacKeySpec(id: "f5", label: "F5", shortLabel: "F5", isModifier: false),
        MacKeySpec(id: "f6", label: "F6", shortLabel: "F6", isModifier: false),
        MacKeySpec(id: "f7", label: "F7", shortLabel: "F7", isModifier: false),
        MacKeySpec(id: "f8", label: "F8", shortLabel: "F8", isModifier: false),
        MacKeySpec(id: "f9", label: "F9", shortLabel: "F9", isModifier: false),
        MacKeySpec(id: "f10", label: "F10", shortLabel: "F10", isModifier: false),
        MacKeySpec(id: "f11", label: "F11", shortLabel: "F11", isModifier: false),
        MacKeySpec(id: "f12", label: "F12", shortLabel: "F12", isModifier: false),
        MacKeySpec(id: "f13", label: "F13", shortLabel: "F13", isModifier: false),
        MacKeySpec(id: "f14", label: "F14", shortLabel: "F14", isModifier: false),
        MacKeySpec(id: "f15", label: "F15", shortLabel: "F15", isModifier: false),
        MacKeySpec(id: "f16", label: "F16", shortLabel: "F16", isModifier: false),
        MacKeySpec(id: "f17", label: "F17", shortLabel: "F17", isModifier: false),
        MacKeySpec(id: "f18", label: "F18", shortLabel: "F18", isModifier: false),
        MacKeySpec(id: "f19", label: "F19", shortLabel: "F19", isModifier: false),

        // Row 1 — Number row
        MacKeySpec(id: "grave", label: "` ~", shortLabel: "`", isModifier: false),
        MacKeySpec(id: "1", label: "1", shortLabel: "1", isModifier: false),
        MacKeySpec(id: "2", label: "2", shortLabel: "2", isModifier: false),
        MacKeySpec(id: "3", label: "3", shortLabel: "3", isModifier: false),
        MacKeySpec(id: "4", label: "4", shortLabel: "4", isModifier: false),
        MacKeySpec(id: "5", label: "5", shortLabel: "5", isModifier: false),
        MacKeySpec(id: "6", label: "6", shortLabel: "6", isModifier: false),
        MacKeySpec(id: "7", label: "7", shortLabel: "7", isModifier: false),
        MacKeySpec(id: "8", label: "8", shortLabel: "8", isModifier: false),
        MacKeySpec(id: "9", label: "9", shortLabel: "9", isModifier: false),
        MacKeySpec(id: "0", label: "0", shortLabel: "0", isModifier: false),
        MacKeySpec(id: "minus", label: "- _", shortLabel: "-", isModifier: false),
        MacKeySpec(id: "equal", label: "= +", shortLabel: "=", isModifier: false),
        MacKeySpec(id: "delete", label: "Delete", shortLabel: "delete", isModifier: false),

        // Row 2 — Top alpha
        MacKeySpec(id: "tab", label: "Tab", shortLabel: "tab", isModifier: false),
        MacKeySpec(id: "q", label: "Q", shortLabel: "Q", isModifier: false),
        MacKeySpec(id: "w", label: "W", shortLabel: "W", isModifier: false),
        MacKeySpec(id: "e", label: "E", shortLabel: "E", isModifier: false),
        MacKeySpec(id: "r", label: "R", shortLabel: "R", isModifier: false),
        MacKeySpec(id: "t", label: "T", shortLabel: "T", isModifier: false),
        MacKeySpec(id: "y", label: "Y", shortLabel: "Y", isModifier: false),
        MacKeySpec(id: "u", label: "U", shortLabel: "U", isModifier: false),
        MacKeySpec(id: "i", label: "I", shortLabel: "I", isModifier: false),
        MacKeySpec(id: "o", label: "O", shortLabel: "O", isModifier: false),
        MacKeySpec(id: "p", label: "P", shortLabel: "P", isModifier: false),
        MacKeySpec(id: "lbracket", label: "[ {", shortLabel: "[", isModifier: false),
        MacKeySpec(id: "rbracket", label: "] }", shortLabel: "]", isModifier: false),
        MacKeySpec(id: "backslash", label: "\\ |", shortLabel: "\\", isModifier: false),

        // Row 3 — Home alpha
        MacKeySpec(id: "capslock", label: "Caps Lock", shortLabel: "caps", isModifier: true),
        MacKeySpec(id: "a", label: "A", shortLabel: "A", isModifier: false),
        MacKeySpec(id: "s", label: "S", shortLabel: "S", isModifier: false),
        MacKeySpec(id: "d", label: "D", shortLabel: "D", isModifier: false),
        MacKeySpec(id: "f", label: "F", shortLabel: "F", isModifier: false),
        MacKeySpec(id: "g", label: "G", shortLabel: "G", isModifier: false),
        MacKeySpec(id: "h", label: "H", shortLabel: "H", isModifier: false),
        MacKeySpec(id: "j", label: "J", shortLabel: "J", isModifier: false),
        MacKeySpec(id: "k", label: "K", shortLabel: "K", isModifier: false),
        MacKeySpec(id: "l", label: "L", shortLabel: "L", isModifier: false),
        MacKeySpec(id: "semicolon", label: "; :", shortLabel: ";", isModifier: false),
        MacKeySpec(id: "quote", label: "' \"", shortLabel: "'", isModifier: false),
        MacKeySpec(id: "return", label: "Return", shortLabel: "return", isModifier: false),

        // Row 4 — Bottom alpha
        MacKeySpec(id: "lshift", label: "Shift (Left)", shortLabel: "⇧", isModifier: true),
        MacKeySpec(id: "z", label: "Z", shortLabel: "Z", isModifier: false),
        MacKeySpec(id: "x", label: "X", shortLabel: "X", isModifier: false),
        MacKeySpec(id: "c", label: "C", shortLabel: "C", isModifier: false),
        MacKeySpec(id: "v", label: "V", shortLabel: "V", isModifier: false),
        MacKeySpec(id: "b", label: "B", shortLabel: "B", isModifier: false),
        MacKeySpec(id: "n", label: "N", shortLabel: "N", isModifier: false),
        MacKeySpec(id: "m", label: "M", shortLabel: "M", isModifier: false),
        MacKeySpec(id: "comma", label: ", <", shortLabel: ",", isModifier: false),
        MacKeySpec(id: "period", label: ". >", shortLabel: ".", isModifier: false),
        MacKeySpec(id: "slash", label: "/ ?", shortLabel: "/", isModifier: false),
        MacKeySpec(id: "rshift", label: "Shift (Right)", shortLabel: "⇧", isModifier: true),

        // Row 5 — Mac modifiers & Spacebar
        MacKeySpec(id: "fn", label: "Fn / Globe", shortLabel: "fn", isModifier: true),
        MacKeySpec(id: "lctrl", label: "Control (Left)", shortLabel: "⌃", isModifier: true),
        MacKeySpec(id: "lopt", label: "Option (Left)", shortLabel: "⌥", isModifier: true),
        MacKeySpec(id: "lcmd", label: "Command (Left)", shortLabel: "⌘", isModifier: true),
        MacKeySpec(id: "space", label: "Space", shortLabel: "space", isModifier: false),
        MacKeySpec(id: "rcmd", label: "Command (Right)", shortLabel: "⌘", isModifier: true),
        MacKeySpec(id: "ropt", label: "Option (Right)", shortLabel: "⌥", isModifier: true),
        MacKeySpec(id: "rctrl", label: "Control (Right)", shortLabel: "⌃", isModifier: true),

        // Navigation & Editing cluster
        MacKeySpec(id: "ins", label: "Insert / Fn", shortLabel: "ins", isModifier: false),
        MacKeySpec(id: "home", label: "Home", shortLabel: "home", isModifier: false),
        MacKeySpec(id: "pageup", label: "Page Up", shortLabel: "pg up", isModifier: false),
        MacKeySpec(id: "fwddelete", label: "Forward Delete", shortLabel: "del ⌦", isModifier: false),
        MacKeySpec(id: "end", label: "End", shortLabel: "end", isModifier: false),
        MacKeySpec(id: "pagedown", label: "Page Down", shortLabel: "pg dn", isModifier: false),
        MacKeySpec(id: "up", label: "Arrow Up", shortLabel: "↑", isModifier: false),
        MacKeySpec(id: "left", label: "Arrow Left", shortLabel: "←", isModifier: false),
        MacKeySpec(id: "down", label: "Arrow Down", shortLabel: "↓", isModifier: false),
        MacKeySpec(id: "right", label: "Arrow Right", shortLabel: "→", isModifier: false),

        // Numeric keypad
        MacKeySpec(id: "clear", label: "Clear / Num Lock", shortLabel: "clear", isModifier: false),
        MacKeySpec(id: "kp_equal", label: "Numpad =", shortLabel: "=", isModifier: false),
        MacKeySpec(id: "kp_slash", label: "Numpad /", shortLabel: "/", isModifier: false),
        MacKeySpec(id: "kp_star", label: "Numpad *", shortLabel: "*", isModifier: false),
        MacKeySpec(id: "kp_7", label: "Numpad 7", shortLabel: "7", isModifier: false),
        MacKeySpec(id: "kp_8", label: "Numpad 8", shortLabel: "8", isModifier: false),
        MacKeySpec(id: "kp_9", label: "Numpad 9", shortLabel: "9", isModifier: false),
        MacKeySpec(id: "kp_minus", label: "Numpad -", shortLabel: "-", isModifier: false),
        MacKeySpec(id: "kp_4", label: "Numpad 4", shortLabel: "4", isModifier: false),
        MacKeySpec(id: "kp_5", label: "Numpad 5", shortLabel: "5", isModifier: false),
        MacKeySpec(id: "kp_6", label: "Numpad 6", shortLabel: "6", isModifier: false),
        MacKeySpec(id: "kp_plus", label: "Numpad +", shortLabel: "+", isModifier: false),
        MacKeySpec(id: "kp_1", label: "Numpad 1", shortLabel: "1", isModifier: false),
        MacKeySpec(id: "kp_2", label: "Numpad 2", shortLabel: "2", isModifier: false),
        MacKeySpec(id: "kp_3", label: "Numpad 3", shortLabel: "3", isModifier: false),
        MacKeySpec(id: "kp_enter", label: "Numpad Enter", shortLabel: "enter", isModifier: false),
        MacKeySpec(id: "kp_0", label: "Numpad 0", shortLabel: "0", isModifier: false),
        MacKeySpec(id: "kp_dot", label: "Numpad .", shortLabel: ".", isModifier: false),
    ]

    static let specById: [String: MacKeySpec] = Dictionary(uniqueKeysWithValues: allMacKeys.map { ($0.id, $0) })

    static func spec(for id: String) -> MacKeySpec? {
        specById[id]
    }

    /// Maps Windows Virtual-Key (VK) numeric codes to canonical Mac physical key IDs.
    static func keyId(fromVK vk: UInt32) -> String? {
        switch vk {
        case 0x08: return "delete"
        case 0x09: return "tab"
        case 0x0D: return "return"
        case 0x10, 0xA0: return "lshift"
        case 0xA1: return "rshift"
        case 0x11, 0xA2: return "lctrl"
        case 0xA3: return "rctrl"
        case 0x12, 0xA4: return "lopt"
        case 0xA5: return "ropt"
        case 0x14: return "capslock"
        case 0x1B: return "esc"
        case 0x20: return "space"
        case 0x21: return "pageup"
        case 0x22: return "pagedown"
        case 0x23: return "end"
        case 0x24: return "home"
        case 0x25: return "left"
        case 0x26: return "up"
        case 0x27: return "right"
        case 0x28: return "down"
        case 0x2D: return "ins"
        case 0x2E: return "fwddelete"
        case 0x30...0x39: return String(UnicodeScalar(vk)!)
        case 0x41...0x5A: return String(UnicodeScalar(vk + 32)!)
        case 0x5B: return "lcmd"
        case 0x5C: return "rcmd"
        case 0x60...0x69: return "kp_\(vk - 0x60)"
        case 0x6A: return "kp_star"
        case 0x6B: return "kp_plus"
        case 0x6D: return "kp_minus"
        case 0x6E: return "kp_dot"
        case 0x6F: return "kp_slash"
        case 0x70...0x82: return "f\(vk - 0x6F)" // F1..F19
        case 0x90: return "clear"
        case 0xBA: return "semicolon"
        case 0xBB: return "equal"
        case 0xBC: return "comma"
        case 0xBD: return "minus"
        case 0xBE: return "period"
        case 0xBF: return "slash"
        case 0xC0: return "grave"
        case 0xDB: return "lbracket"
        case 0xDC: return "backslash"
        case 0xDD: return "rbracket"
        case 0xDE: return "quote"
        default: return nil
        }
    }

    static func modifiers(fromWinFlags flags: UInt32) -> [KeyModifier] {
        var out: [KeyModifier] = []
        if flags & 0x0002 != 0 { out.append(.control) } // MOD_CONTROL
        if flags & 0x0001 != 0 { out.append(.option) }  // MOD_ALT
        if flags & 0x0008 != 0 { out.append(.command) } // MOD_WIN
        if flags & 0x0004 != 0 { out.append(.shift) }   // MOD_SHIFT
        return out.sorted()
    }

    /// Parses raw strings such as `"F8"`, `"Ctrl+Alt+K"`, `"⌘+K"`, `"VK_F5"`, `"ImGuiKey_P"`, `"0x77"`, `"119"`.
    static func parseShortcut(_ raw: String) -> NormalizedShortcut? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if ["auto", "none", "unbound", "disabled", "null", "nil", "true", "false", "0"].contains(lower) {
            return nil
        }

        // Hex or decimal VK code
        if lower.hasPrefix("0x"), let code = UInt32(lower.dropFirst(2), radix: 16), let id = keyId(fromVK: code) {
            return NormalizedShortcut(keyId: id, keyLabel: spec(for: id)?.label ?? id.uppercased(), modifiers: [])
        }
        if let code = UInt32(trimmed), code >= 0x08 && code <= 0xDE, let id = keyId(fromVK: code) {
            return NormalizedShortcut(keyId: id, keyLabel: spec(for: id)?.label ?? id.uppercased(), modifiers: [])
        }

        // Split modifier combos on '+'
        let parts = trimmed
            .components(separatedBy: "+")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard !parts.isEmpty else { return nil }

        var mods: Set<KeyModifier> = []
        var keyToken: String?

        for (idx, part) in parts.enumerated() {
            let p = part.lowercased()
                .replacingOccurrences(of: "vk_", with: "")
                .replacingOccurrences(of: "imguikey_", with: "")
                .replacingOccurrences(of: "dik_", with: "")
                .replacingOccurrences(of: "keycode.", with: "")
                .replacingOccurrences(of: "keys.", with: "")

            if parts.count > 1 && idx < parts.count - 1 {
                switch p {
                case "ctrl", "control", "lctrl", "rctrl", "lcontrol", "rcontrol", "⌃":
                    mods.insert(.control)
                    continue
                case "alt", "opt", "option", "menu", "lalt", "ralt", "lopt", "ropt", "⌥":
                    mods.insert(.option)
                    continue
                case "cmd", "command", "win", "super", "meta", "lwin", "rwin", "lcmd", "rcmd", "⌘":
                    mods.insert(.command)
                    continue
                case "shift", "lshift", "rshift", "⇧":
                    mods.insert(.shift)
                    continue
                default:
                    break
                }
            }
            keyToken = part
        }

        guard let rawKey = keyToken, let id = canonicalKeyId(rawKey) else { return nil }
        let label = spec(for: id)?.label ?? rawKey.uppercased()
        return NormalizedShortcut(keyId: id, keyLabel: label, modifiers: mods.sorted())
    }

    static func canonicalKeyId(_ token: String) -> String? {
        var t = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["vk_", "imguikey_", "dik_", "keycode.", "keys.", "sdlk_", "key_"] {
            if t.hasPrefix(prefix) { t = String(t.dropFirst(prefix.count)) }
        }
        t = t.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "_", with: "")

        if specById[t] != nil { return t }

        switch t {
        case "escape": return "esc"
        case "return", "enter", "ret": return "return"
        case "back", "backspace", "del", "delete": return "delete"
        case "forwarddelete", "fwddelete", "fwddel": return "fwddelete"
        case "insert", "ins": return "ins"
        case "pgup", "pageup", "prior": return "pageup"
        case "pgdn", "pagedown", "next": return "pagedown"
        case "home": return "home"
        case "end": return "end"
        case "up", "uparrow", "arrowup": return "up"
        case "down", "downarrow", "arrowdown": return "down"
        case "left", "leftarrow", "arrowleft": return "left"
        case "right", "rightarrow", "arrowright": return "right"
        case "space", "spacebar": return "space"
        case "tab": return "tab"
        case "caps", "capslock", "capital": return "capslock"
        case "numlock", "clear": return "clear"
        case "ctrl", "control", "lctrl", "lcontrol": return "lctrl"
        case "rctrl", "rcontrol": return "rctrl"
        case "alt", "opt", "option", "lalt", "lopt", "lmenu": return "lopt"
        case "ralt", "ropt", "rmenu": return "ropt"
        case "cmd", "command", "win", "super", "lcmd", "lwin": return "lcmd"
        case "rcmd", "rwin": return "rcmd"
        case "shift", "lshift": return "lshift"
        case "rshift": return "rshift"
        case "tilde", "grave", "backtick", "`", "~": return "grave"
        case "minus", "oemminus", "hyphen", "-": return "minus"
        case "equal", "equals", "oemplus", "plus", "=": return "equal"
        case "lbracket", "leftbracket", "oem4", "[": return "lbracket"
        case "rbracket", "rightbracket", "oem6", "]": return "rbracket"
        case "backslash", "oem5", "\\": return "backslash"
        case "semicolon", "oem1", ";": return "semicolon"
        case "quote", "apostrophe", "oem7", "'": return "quote"
        case "comma", "oemcomma", ",": return "comma"
        case "period", "dot", "oemperiod", ".": return "period"
        case "slash", "oem2", "/": return "slash"
        case "numpad0", "keypad0", "kp0": return "kp_0"
        case "numpad1", "keypad1", "kp1": return "kp_1"
        case "numpad2", "keypad2", "kp2": return "kp_2"
        case "numpad3", "keypad3", "kp3": return "kp_3"
        case "numpad4", "keypad4", "kp4": return "kp_4"
        case "numpad5", "keypad5", "kp5": return "kp_5"
        case "numpad6", "keypad6", "kp6": return "kp_6"
        case "numpad7", "keypad7", "kp7": return "kp_7"
        case "numpad8", "keypad8", "kp8": return "kp_8"
        case "numpad9", "keypad9", "kp9": return "kp_9"
        case "add", "numpadplus", "kpplus": return "kp_plus"
        case "subtract", "numpadminus", "kpminus": return "kp_minus"
        case "multiply", "numpadstar", "kpstar": return "kp_star"
        case "divide", "numpadslash", "kpslash": return "kp_slash"
        case "decimal", "numpaddot", "kpdot": return "kp_dot"
        case "numpadenter", "kpenter": return "kp_enter"
        case "numpadequal", "kpequal": return "kp_equal"
        case "globe", "fn": return "fn"
        default:
            if t.count == 1, let ch = t.first, ch.isLetter || ch.isNumber {
                return String(ch)
            }
            if t.hasPrefix("f"), let num = Int(t.dropFirst()), (1...19).contains(num) {
                return "f\(num)"
            }
            return nil
        }
    }
}

// MARK: - Keybind Record, Provenance, Conflict & Group Models

enum BindingConfidence: String, Sendable, Comparable {
    case confirmed = "Confirmed"
    case probable = "Probable"
    case unresolved = "Unresolved"

    private var rank: Int {
        switch self {
        case .confirmed: return 2
        case .probable: return 1
        case .unresolved: return 0
        }
    }

    static func < (lhs: BindingConfidence, rhs: BindingConfidence) -> Bool {
        lhs.rank < rhs.rank
    }
}

enum DiscoveryMethod: String, Sendable {
    case loaderConfig = "Loader Setting"
    case iniFile = "INI / CFG / TOML"
    case jsonFile = "JSON Config"
    case xmlFile = "XML Config"
    case luaScript = "Lua / Luau Script"
    case managedDotNet = ".NET Metadata"
    case nativePECallSite = "Native PE Call-Site"
    case nativePEPattern = "Native PE Input Ref"
}

enum KeybindEditSource: Sendable {
    case loader(field: String)
    case ini(url: URL, key: String)
    case script(url: URL, originalKey: String)
    case readOnly
}

struct DiscoveredKeybind: Identifiable, Sendable {
    let id: String
    let modId: String              // normalized grouping key
    let modName: String            // display group name
    let action: String
    let sourceLabel: String
    let method: DiscoveryMethod
    let confidence: BindingConfidence
    let editSource: KeybindEditSource
    var rawValue: String
    var shortcut: NormalizedShortcut?

    var isEditable: Bool {
        if case .readOnly = editSource { return false }
        return true
    }

    var dedupKey: String {
        let k = shortcut?.keyId ?? rawValue.lowercased()
        let m = shortcut?.modifiers.map(\.rawValue).joined(separator: ",") ?? ""
        return "\(modId)|\(k)|\(m)|\(action.lowercased())"
    }
}

struct KeybindModGroup: Identifiable, Sendable {
    let id: String
    let modName: String
    let bindingIndices: [Int]
    let hasConflict: Bool

    var count: Int { bindingIndices.count }
}

enum KeyUsageState: Sendable, Equatable {
    case unused
    case single(modName: String)
    case conflict(modNames: [String])

    var tintKind: Int {
        switch self {
        case .unused: return 0
        case .single: return 1
        case .conflict: return 2
        }
    }
}

struct BinaryScanReport: Identifiable, Sendable {
    let id: String
    let fileName: String
    let modName: String
    let format: String             // e.g. "PE32+ Native (x64)", "PE32+ .NET Managed", "Unsupported"
    let methodsAttempted: [String]
    let inputAPIsFound: [String]
    let bindingsFound: Int
    let note: String
}

struct KeybindScanResult: Sendable {
    let bindings: [DiscoveredKeybind]
    let binaryReports: [BinaryScanReport]
    let filesScanned: Int
    let durationMs: Int
}

// MARK: - Conflict & Group Helpers (pure, unit-testable)

enum KeybindAnalyzer {
    /// Computes physical key usage strictly by **unique mods**, not binding record count.
    /// Modifier keys are NOT marked occupied just because they appear inside a combo like ⌘+K.
    static func usageMap(for bindings: [DiscoveredKeybind]) -> [String: KeyUsageState] {
        var modsByKey: [String: (ids: Set<String>, names: [String])] = [:]
        for b in bindings {
            guard let keyId = b.shortcut?.keyId else { continue }
            var entry = modsByKey[keyId] ?? (ids: [], names: [])
            if entry.ids.insert(b.modId).inserted {
                entry.names.append(b.modName)
            }
            modsByKey[keyId] = entry
        }
        var result: [String: KeyUsageState] = [:]
        for (keyId, entry) in modsByKey {
            if entry.ids.count == 1, let only = entry.names.first {
                result[keyId] = .single(modName: only)
            } else if entry.ids.count >= 2 {
                result[keyId] = .conflict(modNames: entry.names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
            }
        }
        return result
    }

    static func bindingsUsing(keyId: String, in bindings: [DiscoveredKeybind]) -> [DiscoveredKeybind] {
        bindings.filter { $0.shortcut?.keyId == keyId }
            .sorted {
                if $0.modName != $1.modName {
                    return $0.modName.localizedCaseInsensitiveCompare($1.modName) == .orderedAscending
                }
                return $0.action.localizedCaseInsensitiveCompare($1.action) == .orderedAscending
            }
    }

    static func deduplicate(_ list: [DiscoveredKeybind]) -> [DiscoveredKeybind] {
        var bestByKey: [String: DiscoveredKeybind] = [:]
        var order: [String] = []
        for item in list {
            let k = item.dedupKey
            if let existing = bestByKey[k] {
                // Keep the higher-confidence or editable record
                if item.confidence > existing.confidence || (item.isEditable && !existing.isEditable) {
                    bestByKey[k] = item
                }
            } else {
                bestByKey[k] = item
                order.append(k)
            }
        }
        return order.compactMap { bestByKey[$0] }
    }

    static func groups(
        for bindings: [DiscoveredKeybind],
        matchingIndices: [Int],
        usage: [String: KeyUsageState]
    ) -> [KeybindModGroup] {
        var grouped: [String: (name: String, indices: [Int], conflict: Bool)] = [:]
        for idx in matchingIndices {
            let b = bindings[idx]
            let isConf: Bool = {
                guard let keyId = b.shortcut?.keyId else { return false }
                if case .conflict = usage[keyId] { return true }
                return false
            }()
            var entry = grouped[b.modId] ?? (name: b.modName, indices: [], conflict: false)
            entry.indices.append(idx)
            entry.conflict = entry.conflict || isConf
            grouped[b.modId] = entry
        }
        return grouped
            .map { KeybindModGroup(id: $0.key, modName: $0.value.name, bindingIndices: $0.value.indices, hasConflict: $0.value.conflict) }
            .sorted {
                if $0.id == "leonida-loader" { return true }
                if $1.id == "leonida-loader" { return false }
                if $0.hasConflict != $1.hasConflict { return $0.hasConflict && !$1.hasConflict }
                return $0.modName.localizedCaseInsensitiveCompare($1.modName) == .orderedAscending
            }
    }

    static func matches(query: String, binding: DiscoveredKeybind) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return binding.modName.localizedCaseInsensitiveContains(q)
            || binding.action.localizedCaseInsensitiveContains(q)
            || binding.rawValue.localizedCaseInsensitiveContains(q)
            || binding.sourceLabel.localizedCaseInsensitiveContains(q)
            || binding.method.rawValue.localizedCaseInsensitiveContains(q)
            || (binding.shortcut?.displayString.localizedCaseInsensitiveContains(q) ?? false)
            || (binding.shortcut?.keyId.localizedCaseInsensitiveContains(q) ?? false)
            || (binding.shortcut?.modifiers.contains(where: { $0.displayName.localizedCaseInsensitiveContains(q) || $0.rawValue.contains(q) }) ?? false)
    }
}

// MARK: - PE32/PE32+ & .NET Static Binary Inspector (Read-Only, Zero Execution)

private struct PESection {
    let name: String
    let virtualAddress: UInt32
    let virtualSize: UInt32
    let rawPointer: UInt32
    let rawSize: UInt32

    func contains(rva: UInt32) -> Bool {
        let span = max(virtualSize, rawSize)
        return rva >= virtualAddress && rva < virtualAddress &+ span
    }

    func fileOffset(for rva: UInt32) -> Int? {
        guard contains(rva: rva) else { return nil }
        let delta = rva - virtualAddress
        guard delta < rawSize else { return nil }
        return Int(rawPointer) + Int(delta)
    }
}

enum BinaryKeybindInspector {
    private static let inputAPINames: Set<String> = [
        "GetAsyncKeyState", "GetKeyState", "GetKeyboardState",
        "RegisterHotKey", "UnregisterHotKey", "GetRawInputData",
        "SetWindowsHookExW", "SetWindowsHookExA", "DirectInput8Create",
        "MapVirtualKeyW", "MapVirtualKeyA", "PeekMessageW", "PeekMessageA",
    ]

    private static let keyPatternRegex = try! NSRegularExpression(
        pattern: #"\b(VK_(?:F[1-9]|F1[0-9]|INSERT|DELETE|HOME|END|PRIOR|NEXT|SPACE|TAB|RETURN|ESCAPE|SHIFT|CONTROL|MENU|[A-Z0-9])|ImGuiKey_(?:F[1-9]|F1[0-9]|[A-Z0-9]|Insert|Delete|Home|End|PageUp|PageDown|Space|Tab|Enter|Escape))\b"#,
        options: []
    )

    static func inspect(url: URL, modId: String, modName: String, relLabel: String) -> (bindings: [DiscoveredKeybind], report: BinaryScanReport) {
        let fileName = url.lastPathComponent
        guard let fh = try? FileHandle(forReadingFrom: url) else {
            return ([], BinaryScanReport(id: url.path, fileName: fileName, modName: modName, format: "Unreadable", methodsAttempted: [], inputAPIsFound: [], bindingsFound: 0, note: "Could not open file for reading."))
        }
        defer { try? fh.close() }
        // Read up to 16 MiB for static PE inspection
        guard let data = try? fh.read(upToCount: 16 * 1024 * 1024), data.count >= 128 else {
            return ([], BinaryScanReport(id: url.path, fileName: fileName, modName: modName, format: "Invalid / Too small", methodsAttempted: [], inputAPIsFound: [], bindingsFound: 0, note: "File is smaller than a PE header."))
        }
        return inspectBytes(data, filePath: url.path, fileName: fileName, modId: modId, modName: modName, relLabel: relLabel)
    }

    static func inspectBytes(
        _ data: Data,
        filePath: String,
        fileName: String,
        modId: String,
        modName: String,
        relLabel: String
    ) -> (bindings: [DiscoveredKeybind], report: BinaryScanReport) {
        let bytes = [UInt8](data)
        func u16(_ o: Int) -> UInt16? {
            guard o >= 0 && o + 2 <= bytes.count else { return nil }
            return UInt16(bytes[o]) | (UInt16(bytes[o + 1]) << 8)
        }
        func u32(_ o: Int) -> UInt32? {
            guard o >= 0 && o + 4 <= bytes.count else { return nil }
            return UInt32(bytes[o]) | (UInt32(bytes[o + 1]) << 8) | (UInt32(bytes[o + 2]) << 16) | (UInt32(bytes[o + 3]) << 24)
        }
        func u64(_ o: Int) -> UInt64? {
            guard let lo = u32(o), let hi = u32(o + 4) else { return nil }
            return UInt64(lo) | (UInt64(hi) << 32)
        }
        func cString(_ o: Int, maxLen: Int = 128) -> String? {
            guard o >= 0 && o < bytes.count else { return nil }
            var end = o
            while end < bytes.count && end - o < maxLen && bytes[end] != 0 {
                end += 1
            }
            guard end > o else { return nil }
            return String(decoding: bytes[o..<end], as: UTF8.self)
        }

        guard bytes[0] == 0x4D, bytes[1] == 0x5A, let peOff = u32(0x3C).map(Int.init),
              peOff + 24 < bytes.count,
              bytes[peOff] == 0x50, bytes[peOff + 1] == 0x45, bytes[peOff + 2] == 0, bytes[peOff + 3] == 0 else {
            return ([], BinaryScanReport(id: filePath, fileName: fileName, modName: modName, format: "Unsupported", methodsAttempted: ["PE Header"], inputAPIsFound: [], bindingsFound: 0, note: "Not a valid PE/COFF binary."))
        }

        let machine = u16(peOff + 4) ?? 0
        let numSections = Int(u16(peOff + 6) ?? 0)
        let optSize = Int(u16(peOff + 20) ?? 0)
        let optOff = peOff + 24
        guard let optMagic = u16(optOff), optMagic == 0x020B || optMagic == 0x010B else {
            return ([], BinaryScanReport(id: filePath, fileName: fileName, modName: modName, format: "Unsupported PE", methodsAttempted: ["PE Header"], inputAPIsFound: [], bindingsFound: 0, note: "Unrecognized PE optional header."))
        }
        let isPE64 = (optMagic == 0x020B)
        let ddOff = optOff + (isPE64 ? 112 : 96)
        let secOff = optOff + optSize

        var sections: [PESection] = []
        for i in 0..<min(numSections, 64) {
            let s = secOff + i * 40
            guard s + 40 <= bytes.count else { break }
            let nameBytes = bytes[s..<(s + 8)].prefix(while: { $0 != 0 })
            let name = String(decoding: nameBytes, as: UTF8.self)
            sections.append(PESection(
                name: name,
                virtualAddress: u32(s + 12) ?? 0,
                virtualSize: u32(s + 8) ?? 0,
                rawPointer: u32(s + 20) ?? 0,
                rawSize: u32(s + 16) ?? 0
            ))
        }

        func rvaToOff(_ rva: UInt32) -> Int? {
            if rva == 0 { return nil }
            for sec in sections {
                if let o = sec.fileOffset(for: rva), o < bytes.count { return o }
            }
            return nil
        }

        let clrRva = u32(ddOff + 14 * 8) ?? 0
        let isManaged = clrRva != 0
        let archLabel = machine == 0x8664 ? "x64" : (machine == 0x014C ? "x86" : (machine == 0xAA64 ? "ARM64" : String(format: "0x%x", machine)))
        let formatLabel = "\(isPE64 ? "PE32+" : "PE32") \(isManaged ? ".NET Managed" : "Native") (\(archLabel))"

        var methodsAttempted: [String] = ["PE Header", "Section Table"]
        var inputAPIsFound: [String] = []
        var bindings: [DiscoveredKeybind] = []

        // ------------------------------------------------------------------
        // Path A: Managed .NET Assembly Metadata Inspection
        // ------------------------------------------------------------------
        if isManaged, let clrOff = rvaToOff(clrRva) {
            methodsAttempted.append(".NET CLR Metadata (#Strings / #US)")
            if let metaRva = u32(clrOff + 8), let metaOff = rvaToOff(metaRva),
               metaOff + 16 < bytes.count, u32(metaOff) == 0x424A_5342 /* BSJB */ {
                let verLen = Int(u32(metaOff + 12) ?? 0)
                let flagsOff = metaOff + 16 + verLen
                let streamCount = Int(u16(flagsOff + 2) ?? 0)
                var pos = flagsOff + 4
                var stringsRange: Range<Int>?
                var usRange: Range<Int>?

                for _ in 0..<min(streamCount, 16) {
                    guard let sOff = u32(pos), let sSize = u32(pos + 4),
                          let sName = cString(pos + 8, maxLen: 16) else { break }
                    let absStart = metaOff + Int(sOff)
                    let absEnd = min(bytes.count, absStart + Int(sSize))
                    if absStart < absEnd {
                        if sName == "#Strings" { stringsRange = absStart..<absEnd }
                        if sName == "#US" { usRange = absStart..<absEnd }
                    }
                    let paddedName = (sName.count + 4) & ~3
                    pos += 8 + paddedName
                }

                if let sr = stringsRange {
                    let metaText = String(decoding: bytes[sr], as: UTF8.self)
                    for api in ["GetAsyncKeyState", "GetKeyState", "RegisterHotKey", "KeyEventArgs", "IsKeyDown", "OnKeyDown", "Hotkey"] {
                        if metaText.contains(api) { inputAPIsFound.append(api) }
                    }
                }
                if let ur = usRange {
                    // Decode UTF-16LE user string hints (e.g. "F8", "Ctrl+K", "VK_F6")
                    let usText = extractUTF16Strings(bytes[ur])
                    var seenKeys = Set<String>()
                    for s in usText where s.count >= 2 && s.count <= 20 {
                        if let sc = KeyNormalizer.parseShortcut(s), seenKeys.insert(sc.keyId).inserted, seenKeys.count <= 12 {
                            bindings.append(DiscoveredKeybind(
                                id: "\(filePath)::net::\(sc.keyId)",
                                modId: modId,
                                modName: modName,
                                action: "Detected .NET Key (\(s))",
                                sourceLabel: relLabel,
                                method: .managedDotNet,
                                confidence: .probable,
                                editSource: .readOnly,
                                rawValue: sc.displayString,
                                shortcut: sc
                            ))
                        }
                    }
                }
            }
            let note = bindings.isEmpty
                ? "Inspected .NET metadata; no static hotkey literals correlated."
                : "Found \(bindings.count) probable binding(s) in .NET metadata."
            return (bindings, BinaryScanReport(
                id: filePath, fileName: fileName, modName: modName, format: formatLabel,
                methodsAttempted: methodsAttempted, inputAPIsFound: Array(Set(inputAPIsFound)).sorted(),
                bindingsFound: bindings.count, note: note
            ))
        }

        // ------------------------------------------------------------------
        // Path B: Native PE32/PE32+ Import Table + x64 Call-Site Scanner
        // ------------------------------------------------------------------
        var iatSlotsByAPI: [String: UInt32] = [:]
        if let impRva = u32(ddOff + 1 * 8), impRva != 0, let impStart = rvaToOff(impRva) {
            methodsAttempted.append("Import Directory (IAT)")
            var desc = impStart
            var count = 0
            while desc + 20 <= bytes.count && count < 128 {
                let oft = u32(desc) ?? 0
                let nameRva = u32(desc + 12) ?? 0
                let ft = u32(desc + 16) ?? 0
                if oft == 0 && nameRva == 0 && ft == 0 { break }
                let thunkRva = oft != 0 ? oft : ft
                if let thunkStart = rvaToOff(thunkRva) {
                    let stride = isPE64 ? 8 : 4
                    var idx = 0
                    while idx < 1024 {
                        let tOff = thunkStart + idx * stride
                        let entryVal: UInt64 = isPE64 ? (u64(tOff) ?? 0) : UInt64(u32(tOff) ?? 0)
                        if entryVal == 0 { break }
                        let isOrdinal = isPE64 ? ((entryVal & (1 << 63)) != 0) : ((entryVal & (1 << 31)) != 0)
                        if !isOrdinal, let ibnOff = rvaToOff(UInt32(entryVal & 0x7FFF_FFFF)),
                           let apiName = cString(ibnOff + 2, maxLen: 64), inputAPINames.contains(apiName) {
                            inputAPIsFound.append(apiName)
                            iatSlotsByAPI[apiName] = ft &+ UInt32(idx * stride)
                        }
                        idx += 1
                    }
                }
                desc += 20
                count += 1
            }
        }

        // Parse exports for input callback visibility
        var inputExports: [String] = []
        if let expRva = u32(ddOff + 0), expRva != 0, let expOff = rvaToOff(expRva) {
            methodsAttempted.append("Export Directory")
            let numNames = Int(u32(expOff + 24) ?? 0)
            let namesRva = u32(expOff + 32) ?? 0
            if let namesOff = rvaToOff(namesRva) {
                for i in 0..<min(numNames, 512) {
                    guard let nr = u32(namesOff + i * 4), let no = rvaToOff(nr), let name = cString(no, maxLen: 64) else { continue }
                    let l = name.lowercased()
                    if l.contains("key") || l.contains("hotkey") || l.contains("input") || l.contains("keyboard") {
                        inputExports.append(name)
                    }
                }
            }
        }

        // Static x86-64 RIP-relative call-site scan for GetAsyncKeyState / GetKeyState / RegisterHotKey
        if isPE64 && machine == 0x8664 && !iatSlotsByAPI.isEmpty {
            let targetAPIs = iatSlotsByAPI.filter { $0.key == "GetAsyncKeyState" || $0.key == "GetKeyState" || $0.key == "RegisterHotKey" }
            if !targetAPIs.isEmpty {
                methodsAttempted.append("x64 Call-Site Analysis (.text)")
                var seenCallKeys = Set<String>()
                for sec in sections where sec.name.lowercased().hasPrefix(".text") {
                    let start = Int(sec.rawPointer)
                    let end = min(bytes.count, start + Int(sec.rawSize))
                    guard start < end && end - start >= 6 else { continue }
                    var i = start
                    while i + 6 <= end {
                        // Match `FF 15 <disp32>` (call qword ptr [rip + disp32])
                        if bytes[i] == 0xFF && bytes[i + 1] == 0x15 {
                            let disp = Int32(bitPattern: u32(i + 2) ?? 0)
                            let nextRva = Int64(sec.virtualAddress) + Int64(i - start + 6)
                            let targetRva = UInt32(truncatingIfNeeded: nextRva + Int64(disp))
                            for (api, slotRva) in targetAPIs where slotRva == targetRva {
                                if api == "GetAsyncKeyState" || api == "GetKeyState" {
                                    // Look back up to 20 bytes for `B9 <imm32>` (mov ecx, VK_*)
                                    if let vk = findImm32MovECX(bytes, before: i, window: 20),
                                       let keyId = KeyNormalizer.keyId(fromVK: vk),
                                       // Filter out noisy mouse buttons / generic modifier polls unless paired with real keys
                                       vk >= 0x08 && !["lshift", "rshift", "lctrl", "rctrl", "lopt", "ropt", "lcmd", "rcmd"].contains(keyId),
                                       seenCallKeys.insert("\(api)|\(keyId)").inserted,
                                       seenCallKeys.count <= 24 {
                                        let label = KeyNormalizer.spec(for: keyId)?.label ?? keyId.uppercased()
                                        let sc = NormalizedShortcut(keyId: keyId, keyLabel: label, modifiers: [])
                                        bindings.append(DiscoveredKeybind(
                                            id: "\(filePath)::call::\(api)::\(keyId)",
                                            modId: modId,
                                            modName: modName,
                                            action: "\(api)(\(label))",
                                            sourceLabel: relLabel,
                                            method: .nativePECallSite,
                                            confidence: .confirmed,
                                            editSource: .readOnly,
                                            rawValue: label,
                                            shortcut: sc
                                        ))
                                    }
                                } else if api == "RegisterHotKey" {
                                    if let (vk, modFlags) = findRegisterHotKeyArgs(bytes, before: i, window: 32),
                                       let keyId = KeyNormalizer.keyId(fromVK: vk),
                                       seenCallKeys.insert("hk|\(keyId)|\(modFlags)").inserted {
                                        let label = KeyNormalizer.spec(for: keyId)?.label ?? keyId.uppercased()
                                        let mods = KeyNormalizer.modifiers(fromWinFlags: modFlags)
                                        let sc = NormalizedShortcut(keyId: keyId, keyLabel: label, modifiers: mods)
                                        bindings.append(DiscoveredKeybind(
                                            id: "\(filePath)::hk::\(keyId)::\(modFlags)",
                                            modId: modId,
                                            modName: modName,
                                            action: "Registered Hotkey",
                                            sourceLabel: relLabel,
                                            method: .nativePECallSite,
                                            confidence: .confirmed,
                                            editSource: .readOnly,
                                            rawValue: sc.displayString,
                                            shortcut: sc
                                        ))
                                    }
                                }
                            }
                            i += 6
                            continue
                        }
                        i += 1
                    }
                }
            }
        }

        // Only scan .rdata/.data for explicit VK_*/ImGuiKey_* constants if we ALSO saw input APIs
        if bindings.isEmpty && !inputAPIsFound.isEmpty {
            methodsAttempted.append("Correlated .rdata Key Constants")
            var seen = Set<String>()
            for sec in sections where sec.name.lowercased().hasPrefix(".rdata") || sec.name.lowercased().hasPrefix(".data") {
                let start = Int(sec.rawPointer)
                let end = min(bytes.count, start + min(Int(sec.rawSize), 4 * 1024 * 1024))
                guard start < end else { continue }
                let str = String(decoding: bytes[start..<end], as: UTF8.self)
                let nsRange = NSRange(str.startIndex..<str.endIndex, in: str)
                for match in keyPatternRegex.matches(in: str, range: nsRange) {
                    guard seen.count < 8, let r = Range(match.range(at: 1), in: str) else { continue }
                    let tok = String(str[r])
                    if let sc = KeyNormalizer.parseShortcut(tok), seen.insert(sc.keyId).inserted {
                        bindings.append(DiscoveredKeybind(
                            id: "\(filePath)::pat::\(sc.keyId)",
                            modId: modId,
                            modName: modName,
                            action: "Key Constant (\(tok))",
                            sourceLabel: relLabel,
                            method: .nativePEPattern,
                            confidence: .probable,
                            editSource: .readOnly,
                            rawValue: sc.displayString,
                            shortcut: sc
                        ))
                    }
                }
            }
        }

        let apisSorted = Array(Set(inputAPIsFound + inputExports)).sorted()
        let note: String
        if !bindings.isEmpty {
            note = "Extracted \(bindings.count) binding(s) via static PE inspection."
        } else if !apisSorted.isEmpty {
            note = "Imports/exports keyboard APIs (\(apisSorted.prefix(3).joined(separator: ", "))) — keys may be computed dynamically at runtime."
        } else {
            note = "No keyboard input APIs or static bindings found in this binary."
        }

        return (bindings, BinaryScanReport(
            id: filePath,
            fileName: fileName,
            modName: modName,
            format: formatLabel,
            methodsAttempted: methodsAttempted,
            inputAPIsFound: apisSorted,
            bindingsFound: bindings.count,
            note: note
        ))
    }

    private static func findImm32MovECX(_ bytes: [UInt8], before callPos: Int, window: Int) -> UInt32? {
        let low = max(0, callPos - window)
        var j = callPos - 5
        while j >= low {
            // `B9 <imm32>` -> mov ecx, imm32
            if bytes[j] == 0xB9 {
                let v = UInt32(bytes[j + 1]) | (UInt32(bytes[j + 2]) << 8) | (UInt32(bytes[j + 3]) << 16) | (UInt32(bytes[j + 4]) << 24)
                if v >= 0x08 && v <= 0xDE { return v }
            }
            j -= 1
        }
        return nil
    }

    private static func findRegisterHotKeyArgs(_ bytes: [UInt8], before callPos: Int, window: Int) -> (vk: UInt32, mods: UInt32)? {
        let low = max(0, callPos - window)
        var vk: UInt32?
        var mods: UInt32 = 0
        var j = callPos - 6
        while j >= low {
            // `41 B9 <imm32>` -> mov r9d, vk
            if bytes[j] == 0x41 && bytes[j + 1] == 0xB9 {
                vk = UInt32(bytes[j + 2]) | (UInt32(bytes[j + 3]) << 8) | (UInt32(bytes[j + 4]) << 16) | (UInt32(bytes[j + 5]) << 24)
            }
            // `41 B8 <imm32>` -> mov r8d, fsModifiers
            if bytes[j] == 0x41 && bytes[j + 1] == 0xB8 {
                mods = UInt32(bytes[j + 2]) | (UInt32(bytes[j + 3]) << 8) | (UInt32(bytes[j + 4]) << 16) | (UInt32(bytes[j + 5]) << 24)
            }
            j -= 1
        }
        guard let v = vk, v >= 0x08 && v <= 0xDE else { return nil }
        return (v, mods)
    }

    private static func extractUTF16Strings(_ slice: ArraySlice<UInt8>) -> [String] {
        var out: [String] = []
        var cur: [UInt16] = []
        let arr = Array(slice)
        var i = 0
        while i + 1 < arr.count {
            let code = UInt16(arr[i]) | (UInt16(arr[i + 1]) << 8)
            if code >= 0x20 && code <= 0x7E {
                cur.append(code)
            } else {
                if cur.count >= 2 && cur.count <= 24 {
                    out.append(String(utf16CodeUnits: cur, count: cur.count))
                }
                cur.removeAll(keepingCapacity: true)
            }
            i += 2
        }
        return out
    }
}

// MARK: - Unified Detection Engine (Single Source of Truth)

enum KeybindEngine {
    private static let scriptKeyRegex = try! NSRegularExpression(
        pattern: #"\b(?:key|hotkey|toggle_key|menu_key|open_key|bind_key)\s*=\s*"([^"]{1,24})""#,
        options: [.caseInsensitive]
    )
    private static let luaBindCallRegex = try! NSRegularExpression(
        pattern: #"\b(?:register_keybind|add_hotkey|bindKey|onKey|IsKeyPressed|IsKeyDown)\s*\(\s*"([^"]{1,24})"(?:\s*,\s*"([^"]{1,48})")?"#,
        options: [.caseInsensitive]
    )
    private static let xmlAttrRegex = try! NSRegularExpression(
        pattern: #"(?:key|hotkey|keybind|shortcut|bind)="([^"]{1,24})""#,
        options: [.caseInsensitive]
    )

    static func isKeybindName(_ key: String) -> Bool {
        let lower = key.lowercased()
        if lower.hasSuffix("_pad") || lower.contains("pad_combo") || lower.contains("gamepad") || lower.contains("controller") {
            return false
        }
        return lower == "key"
            || lower == "bind"
            || lower.hasSuffix("_key")
            || lower.hasSuffix("hotkey")
            || lower.hasSuffix("_bind")
            || lower.hasSuffix("keybind")
            || lower.contains("toggle_key")
            || lower.contains("menu_key")
            || lower.contains("console_key")
            || lower.contains("reload_key")
            || lower.contains("open_key")
            || lower.contains("close_key")
            || lower.contains("shortcut")
    }

    static func prettyActionName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .capitalized
    }

    private static let skipBinaryNames: Set<String> = [
        "vise_core.dll", "xinput1_4.dll", "sixm.dll", "sixm_host.dll",
        "vicelua.asi", "vise-luau.asi", "vise-vfs.asi", "vise-textures.asi",
        "vise-mnk.asi", "vise-menu.asi"
    ]

    static func scan(
        mods: URL,
        installed: [(id: String, fileName: String, url: URL, enabled: Bool)],
        loaderKeybinds: ModKeybindConfig
    ) -> KeybindScanResult {
        let started = Date()
        let fm = FileManager.default
        let skipDirs: Set<String> = [
            "artwork", "locales", "override", "pricedown", "xmas", "thumbs",
            "examples", "lib", ".disabled", ".parked-for-online", ".sixm-ui", "vise-licenses"
        ]

        var raw: [DiscoveredKeybind] = []

        // 0. Built-in Loader & Online shortcuts
        let loaderItems: [(String, String, String)] = [
            ("modsHudKey", "Mod Status HUD (global overlay)", loaderKeybinds.modsHudKey),
            ("sixmMenuKey", "Online / SixM Menu", loaderKeybinds.sixmMenuKey),
            ("sixmConsoleKey", "Online / SixM Console", loaderKeybinds.sixmConsoleKey),
        ]
        for (field, action, val) in loaderItems {
            raw.append(DiscoveredKeybind(
                id: "loader::\(field)",
                modId: "leonida-loader",
                modName: "Leonida Mod Loader",
                action: action,
                sourceLabel: "Built-in Hotkey",
                method: .loaderConfig,
                confidence: .confirmed,
                editSource: .loader(field: field),
                rawValue: val.uppercased(),
                shortcut: KeyNormalizer.parseShortcut(val)
            ))
        }

        func walk(_ dir: URL, depth: Int) -> [URL] {
            guard depth <= 3 else { return [] }
            let entries = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            var files: [URL] = []
            for url in entries {
                let name = url.lastPathComponent.lowercased()
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDir {
                    if skipDirs.contains(name) || name.hasPrefix(".") { continue }
                    files += walk(url, depth: depth + 1)
                } else {
                    files.append(url)
                }
            }
            return files
        }

        let allFiles = walk(mods, depth: 0).sorted { $0.path < $1.path }

        // 1. INI / CFG / TOML
        for url in allFiles where ["ini", "cfg", "toml"].contains(url.pathExtension.lowercased()) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let modName = modNameFor(fileURL: url, modsRoot: mods)
            let modId = modName.lowercased()
            let relLabel = url.path.replacingOccurrences(of: mods.path + "/", with: "mods/")
            var currentSection = ""

            for line in text.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix(";") { continue }
                if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                    currentSection = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                    continue
                }
                guard let eq = trimmed.firstIndex(of: "=") else { continue }
                let key = trimmed[..<eq].trimmingCharacters(in: .whitespaces)
                var val = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if let comment = val.firstIndex(of: ";") { val = String(val[..<comment]).trimmingCharacters(in: .whitespaces) }
                if val.hasPrefix("\""), val.hasSuffix("\""), val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
                let lowerKey = key.lowercased()
                if lowerKey.hasPrefix("keybind.") {
                    let parts = val.split(separator: "|").map(String.init)
                    if parts.count >= 6 {
                        raw.append(DiscoveredKeybind(
                            id: "\(url.path)::\(lowerKey)",
                            modId: modId,
                            modName: modName,
                            action: "\(parts[4]) → \(parts[5])",
                            sourceLabel: relLabel,
                            method: .iniFile,
                            confidence: .confirmed,
                            editSource: .readOnly,
                            rawValue: parts[0],
                            shortcut: KeyNormalizer.parseShortcut(parts[0])
                        ))
                    }
                    continue
                }
                guard isKeybindName(key), !val.isEmpty, val.count <= 24 else { continue }
                if ["0", "1", "true", "false"].contains(val.lowercased()) { continue }
                let actionBase = prettyActionName(key)
                let action = currentSection.isEmpty ? actionBase : "\(currentSection): \(actionBase)"
                raw.append(DiscoveredKeybind(
                    id: "\(url.path)::\(currentSection)::\(lowerKey)",
                    modId: modId,
                    modName: modName,
                    action: action,
                    sourceLabel: relLabel,
                    method: .iniFile,
                    confidence: .confirmed,
                    editSource: .ini(url: url, key: key),
                    rawValue: val,
                    shortcut: KeyNormalizer.parseShortcut(val)
                ))
            }
        }

        // 2. JSON (recursive up to depth 5)
        for url in allFiles where url.pathExtension.lowercased() == "json" {
            guard let data = try? Data(contentsOf: url), data.count < 512 * 1024,
                  let obj = try? JSONSerialization.jsonObject(with: data) else { continue }
            let modName = modNameFor(fileURL: url, modsRoot: mods)
            let modId = modName.lowercased()
            let relLabel = url.path.replacingOccurrences(of: mods.path + "/", with: "mods/")
            collectJSONKeybinds(obj, prefix: "", depth: 0, url: url, modId: modId, modName: modName, relLabel: relLabel, out: &raw)
        }

        // 3. XML configs
        for url in allFiles where url.pathExtension.lowercased() == "xml" {
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.count < 512 * 1024 else { continue }
            let modName = modNameFor(fileURL: url, modsRoot: mods)
            let modId = modName.lowercased()
            let relLabel = url.path.replacingOccurrences(of: mods.path + "/", with: "mods/")
            let ns = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in xmlAttrRegex.matches(in: text, range: ns) {
                guard let r = Range(match.range(at: 1), in: text) else { continue }
                let val = String(text[r])
                guard let sc = KeyNormalizer.parseShortcut(val) else { continue }
                raw.append(DiscoveredKeybind(
                    id: "\(url.path)::xml::\(sc.keyId)::\(match.range.location)",
                    modId: modId,
                    modName: modName,
                    action: "XML Binding (\(val))",
                    sourceLabel: relLabel,
                    method: .xmlFile,
                    confidence: .probable,
                    editSource: .readOnly,
                    rawValue: sc.displayString,
                    shortcut: sc
                ))
            }
        }

        // 4. Lua / Luau scripts
        for url in allFiles where ["lua", "luau"].contains(url.pathExtension.lowercased()) && url.path.contains("/scripts/") {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let modName = modNameFor(fileURL: url, modsRoot: mods)
            let modId = modName.lowercased()
            let relLabel = url.path.replacingOccurrences(of: mods.path + "/", with: "mods/")
            let ns = NSRange(text.startIndex..<text.endIndex, in: text)
            var matched = false
            if let m = scriptKeyRegex.firstMatch(in: text, range: ns), let r = Range(m.range(at: 1), in: text) {
                let val = String(text[r])
                matched = true
                raw.append(DiscoveredKeybind(
                    id: "\(url.path)::script_key",
                    modId: modId,
                    modName: modName,
                    action: "Open / Toggle Key",
                    sourceLabel: relLabel,
                    method: .luaScript,
                    confidence: .confirmed,
                    editSource: .script(url: url, originalKey: val),
                    rawValue: val,
                    shortcut: KeyNormalizer.parseShortcut(val)
                ))
            }
            for m in luaBindCallRegex.matches(in: text, range: ns) {
                guard let r1 = Range(m.range(at: 1), in: text) else { continue }
                let val = String(text[r1])
                guard let sc = KeyNormalizer.parseShortcut(val) else { continue }
                let label: String
                if m.range(at: 2).location != NSNotFound, let r2 = Range(m.range(at: 2), in: text) {
                    label = String(text[r2])
                } else {
                    label = matched ? "Script Binding (\(sc.displayString))" : "Open / Toggle Key"
                }
                raw.append(DiscoveredKeybind(
                    id: "\(url.path)::luacall::\(sc.keyId)::\(m.range.location)",
                    modId: modId,
                    modName: modName,
                    action: label,
                    sourceLabel: relLabel,
                    method: .luaScript,
                    confidence: .confirmed,
                    editSource: .readOnly,
                    rawValue: sc.displayString,
                    shortcut: sc
                ))
            }
        }

        // 5. First-class DLL / ASI Inspection (ALWAYS runs on enabled mod binaries — never silently skips!)
        var reports: [BinaryScanReport] = []
        for mod in installed where mod.enabled {
            let lower = mod.fileName.lowercased()
            if skipBinaryNames.contains(lower) { continue }
            let modName = mod.url.deletingPathExtension().lastPathComponent
            let modId = modName.lowercased()
            let relLabel = mod.url.path.replacingOccurrences(of: mods.path + "/", with: "mods/")
            let (dllBindings, report) = BinaryKeybindInspector.inspect(url: mod.url, modId: modId, modName: modName, relLabel: relLabel)
            raw.append(contentsOf: dllBindings)
            reports.append(report)
        }

        reports.sort { $0.fileName.localizedCaseInsensitiveCompare($1.fileName) == .orderedAscending }
        let deduped = KeybindAnalyzer.deduplicate(raw)
        let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)

        return KeybindScanResult(
            bindings: deduped,
            binaryReports: reports,
            filesScanned: allFiles.count + installed.filter(\.enabled).count,
            durationMs: elapsedMs
        )
    }

    private static func modNameFor(fileURL: URL, modsRoot: URL) -> String {
        let parent = fileURL.deletingLastPathComponent()
        let parentName = parent.lastPathComponent
        let lowerParent = parentName.lowercased()
        if parent.path == modsRoot.path || lowerParent == "plugins" || lowerParent == "scripts" {
            return fileURL.deletingPathExtension().lastPathComponent
        }
        return parentName
    }

    private static func collectJSONKeybinds(
        _ node: Any,
        prefix: String,
        depth: Int,
        url: URL,
        modId: String,
        modName: String,
        relLabel: String,
        out: inout [DiscoveredKeybind]
    ) {
        guard depth <= 5 else { return }
        if let dict = node as? [String: Any] {
            for (k, v) in dict {
                let path = prefix.isEmpty ? k : "\(prefix).\(k)"
                if isKeybindName(k), let str = v as? String, !str.isEmpty, str.count <= 24 {
                    out.append(DiscoveredKeybind(
                        id: "\(url.path)::\(path.lowercased())",
                        modId: modId,
                        modName: modName,
                        action: prettyActionName(prefix.isEmpty ? k : "\(prefix): \(k)"),
                        sourceLabel: relLabel,
                        method: .jsonFile,
                        confidence: .confirmed,
                        editSource: .readOnly,
                        rawValue: str,
                        shortcut: KeyNormalizer.parseShortcut(str)
                    ))
                } else {
                    collectJSONKeybinds(v, prefix: path, depth: depth + 1, url: url, modId: modId, modName: modName, relLabel: relLabel, out: &out)
                }
            }
        } else if let arr = node as? [Any] {
            for (idx, item) in arr.enumerated() where idx < 64 {
                collectJSONKeybinds(item, prefix: "\(prefix)[\(idx)]", depth: depth + 1, url: url, modId: modId, modName: modName, relLabel: relLabel, out: &out)
            }
        }
    }
}

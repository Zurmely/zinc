import AppKit
import Carbon.HIToolbox
import Foundation

struct HotKeyCombination: Equatable, Codable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    static let defaultPanel = HotKeyCombination(
        keyCode: UInt32(kVK_ANSI_V),
        carbonModifiers: UInt32(optionKey | shiftKey)
    )

    var displayString: String {
        HotKeyCombination.displayString(keyCode: keyCode, carbonModifiers: carbonModifiers)
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var flags = NSEvent.ModifierFlags()
        if carbonModifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if carbonModifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    static func displayString(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        var parts: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if carbonModifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if carbonModifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if carbonModifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        parts.append(keyDisplayName(for: keyCode))
        return parts.joined()
    }

    /// Carbon ANSI letter/digit key codes are not contiguous — never match them with
    /// ClosedRange patterns like `kVK_ANSI_0 ... kVK_ANSI_9` (0x1D...0x19 traps).
    private static func keyDisplayName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            return "Key \(keyCode)"
        }
    }

    /// Lowercase letter/digit for `NSMenuItem.keyEquivalent`, or empty if not mappable.
    static func keyEquivalentCharacter(for keyCode: UInt32) -> String {
        let name = keyDisplayName(for: keyCode)
        if name.count == 1, let scalar = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(scalar) {
            return name.lowercased()
        }
        return ""
    }
}

/// User-configurable global shortcut for opening the clip panel.
final class ShortcutSettings: ObservableObject {
    static let shared = ShortcutSettings()

    private enum Keys {
        static let panelKeyCode = "zinc.shortcut.panelKeyCode"
        static let panelModifiers = "zinc.shortcut.panelModifiers"
    }

    @Published var panelHotKey: HotKeyCombination {
        didSet {
            guard panelHotKey != oldValue else { return }
            UserDefaults.standard.set(Int(panelHotKey.keyCode), forKey: Keys.panelKeyCode)
            UserDefaults.standard.set(Int(panelHotKey.carbonModifiers), forKey: Keys.panelModifiers)
            NotificationCenter.default.post(name: .zincShortcutSettingsDidChange, object: nil)
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        if let keyCode = defaults.object(forKey: Keys.panelKeyCode) as? Int,
           let modifiers = defaults.object(forKey: Keys.panelModifiers) as? Int {
            panelHotKey = HotKeyCombination(keyCode: UInt32(keyCode), carbonModifiers: UInt32(modifiers))
        } else {
            panelHotKey = .defaultPanel
        }
    }
}

extension Notification.Name {
    static let zincShortcutSettingsDidChange = Notification.Name("ZincShortcutSettingsDidChange")
}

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
        if carbonModifiers & UInt32(controlKey) != 0 {
            flags.insert(.control)
        }
        if carbonModifiers & UInt32(optionKey) != 0 {
            flags.insert(.option)
        }
        if carbonModifiers & UInt32(shiftKey) != 0 {
            flags.insert(.shift)
        }
        if carbonModifiers & UInt32(cmdKey) != 0 {
            flags.insert(.command)
        }
        return flags
    }

    static func displayString(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        var parts: [String] = []
        if carbonModifiers & UInt32(controlKey) != 0 {
            parts.append("⌃")
        }
        if carbonModifiers & UInt32(optionKey) != 0 {
            parts.append("⌥")
        }
        if carbonModifiers & UInt32(shiftKey) != 0 {
            parts.append("⇧")
        }
        if carbonModifiers & UInt32(cmdKey) != 0 {
            parts.append("⌘")
        }
        parts.append(keyDisplayName(for: keyCode))
        return parts.joined()
    }

    /// Carbon ANSI letter/digit key codes are not contiguous — never match them with
    /// ClosedRange patterns like `kVK_ANSI_0 ... kVK_ANSI_9` (0x1D...0x19 traps).
    private static func keyDisplayName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: "A"
        case kVK_ANSI_B: "B"
        case kVK_ANSI_C: "C"
        case kVK_ANSI_D: "D"
        case kVK_ANSI_E: "E"
        case kVK_ANSI_F: "F"
        case kVK_ANSI_G: "G"
        case kVK_ANSI_H: "H"
        case kVK_ANSI_I: "I"
        case kVK_ANSI_J: "J"
        case kVK_ANSI_K: "K"
        case kVK_ANSI_L: "L"
        case kVK_ANSI_M: "M"
        case kVK_ANSI_N: "N"
        case kVK_ANSI_O: "O"
        case kVK_ANSI_P: "P"
        case kVK_ANSI_Q: "Q"
        case kVK_ANSI_R: "R"
        case kVK_ANSI_S: "S"
        case kVK_ANSI_T: "T"
        case kVK_ANSI_U: "U"
        case kVK_ANSI_V: "V"
        case kVK_ANSI_W: "W"
        case kVK_ANSI_X: "X"
        case kVK_ANSI_Y: "Y"
        case kVK_ANSI_Z: "Z"
        case kVK_ANSI_0: "0"
        case kVK_ANSI_1: "1"
        case kVK_ANSI_2: "2"
        case kVK_ANSI_3: "3"
        case kVK_ANSI_4: "4"
        case kVK_ANSI_5: "5"
        case kVK_ANSI_6: "6"
        case kVK_ANSI_7: "7"
        case kVK_ANSI_8: "8"
        case kVK_ANSI_9: "9"
        case kVK_Space: "Space"
        case kVK_Return: "↩"
        case kVK_Tab: "⇥"
        case kVK_Escape: "⎋"
        case kVK_Delete: "⌫"
        case kVK_ForwardDelete: "⌦"
        case kVK_LeftArrow: "←"
        case kVK_RightArrow: "→"
        case kVK_UpArrow: "↑"
        case kVK_DownArrow: "↓"
        default:
            "Key \(keyCode)"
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
           let modifiers = defaults.object(forKey: Keys.panelModifiers) as? Int
        {
            panelHotKey = HotKeyCombination(keyCode: UInt32(keyCode), carbonModifiers: UInt32(modifiers))
        } else {
            panelHotKey = .defaultPanel
        }
    }
}

extension Notification.Name {
    static let zincShortcutSettingsDidChange = Notification.Name("ZincShortcutSettingsDidChange")
}

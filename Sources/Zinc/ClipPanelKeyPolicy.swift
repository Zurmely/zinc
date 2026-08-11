import Carbon.HIToolbox
import Foundation

/// Actions produced by the clip panel key-handling decision table.
enum ClipPanelKeyAction: Equatable {
    case quit
    case escape
    case toggleDetail
    case moveFocus(delta: Int, extending: Bool)
    case copy
    case delete
    case toggleMultiSelect
}

/// Pure decision logic for panel keyboard shortcuts.
///
/// Character-based chords (Cmd+C, Cmd+Q) use `charactersIgnoringModifiers` so they
/// stay layout-independent. Physical keys (arrows, Escape, Tab, Return, Delete)
/// use virtual key codes.
enum ClipPanelKeyPolicy {
    static func action(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        command: Bool,
        shift: Bool,
        hasActiveTextSelection: Bool,
        searchTextIsEmpty: Bool
    ) -> ClipPanelKeyAction? {
        let character = charactersIgnoringModifiers?.lowercased()

        if command, character == "q" {
            return .quit
        }

        switch Int(keyCode) {
        case kVK_Escape:
            return .escape
        case kVK_Tab where !shift:
            return .toggleDetail
        case kVK_DownArrow:
            return .moveFocus(delta: 1, extending: shift)
        case kVK_UpArrow:
            return .moveFocus(delta: -1, extending: shift)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            return .copy
        case kVK_Delete, kVK_ForwardDelete:
            // macOS convention: Cmd+Delete removes items. Plain Delete edits search.
            return command ? .delete : nil
        case kVK_Space where searchTextIsEmpty:
            return .toggleMultiSelect
        default:
            break
        }

        if command, character == "c" {
            // Let the system copy a partial text selection (detail preview / search field).
            return hasActiveTextSelection ? nil : .copy
        }

        return nil
    }
}

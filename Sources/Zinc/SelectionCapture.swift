import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ZincCore

enum SelectionCapture {
    static let syntheticUserData: Int64 = 0x5A49_4E43 // "ZINC"

    private static let pasteboardPollNanos: UInt64 = 10_000_000 // 10 ms
    private static let settlePollNanos: UInt64 = 25_000_000 // 25 ms
    private static let copyKeyGapNanos: UInt64 = 8_000_000 // 8 ms
    private static let pasteboardTimeout: TimeInterval = 0.5
    private static let maxSettlePasses = 10

    /// Captures the current selection.
    ///
    /// Prefers `AXSelectedText` so most text selections never touch the clipboard.
    /// Falls back to synthesizing Cmd+C (then restoring the pasteboard) when
    /// Accessibility cannot read a non-empty selection — e.g. some Electron apps,
    /// image-only selections, or when Accessibility is denied.
    static func captureSelection() async -> RichSelection? {
        // AXSelectedText avoids the clipboard round-trip for most text selections.
        if let axSelection = captureViaAccessibility() {
            NSLog("Zinc: captured \(axSelection.plainText.count) characters via Accessibility")
            return axSelection
        }

        return await captureViaCopyCommand()
    }

    /// Reads the focused element's selected text through the Accessibility API.
    private static func captureViaAccessibility() -> RichSelection? {
        let systemWide = AXUIElementCreateSystemWide()

        var focusedElementRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedElementRef
        ) == .success,
            let focusedElementRef
        else {
            return nil
        }

        let focusedElement = focusedElementRef as! AXUIElement

        var selectedTextRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            focusedElement,
            kAXSelectedTextAttribute as CFString,
            &selectedTextRef
        ) == .success,
            let selectedText = selectedTextRef as? String
        else {
            return nil
        }

        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        return RichSelection(plainText: trimmed, html: nil, images: [])
    }

    /// Cmd+C fallback: snapshot → copy → restore only if `changeCount` moved.
    private static func captureViaCopyCommand() async -> RichSelection? {
        let pasteboard = NSPasteboard.general
        let originalChangeCount = pasteboard.changeCount
        let snapshot = PasteboardSnapshot.capture(from: pasteboard)

        guard await postCopyCommand() else {
            NSLog("Zinc: failed to post Cmd+C")
            // changeCount never moved — leave the clipboard untouched.
            return nil
        }

        let captured = await waitForNewPasteboardContent(
            pasteboard: pasteboard,
            originalChangeCount: originalChangeCount
        )

        // Only rewrite the pasteboard when our synthetic copy actually changed it.
        // A failed / empty capture must not bump changeCount or pollute clipboard managers.
        if PasteboardSnapshotSupport.shouldRestorePasteboard(
            pasteboardChanged: pasteboard.changeCount != originalChangeCount
        ) {
            snapshot.restore(to: pasteboard)
        }

        if captured == nil {
            NSLog("Zinc: no content captured")
        } else {
            NSLog("Zinc: captured \(captured!.plainText.count) characters")
        }
        return captured
    }

    private static func postCopyCommand() async -> Bool {
        // Private source so physical Shift is not inherited into the synthetic event.
        guard let source = CGEventSource(stateID: .privateState) else { return false }
        source.localEventsSuppressionInterval = 0.0

        let keyCode = CGKeyCode(kVK_ANSI_C)

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            return false
        }

        keyDown.flags = CGEventFlags.maskCommand
        keyUp.flags = CGEventFlags.maskCommand
        keyDown.setIntegerValueField(.eventSourceUserData, value: syntheticUserData)
        keyUp.setIntegerValueField(.eventSourceUserData, value: syntheticUserData)

        keyDown.post(tap: .cghidEventTap)
        try? await Task.sleep(nanoseconds: copyKeyGapNanos)
        keyUp.post(tap: .cghidEventTap)
        return true
    }

    private static func waitForNewPasteboardContent(
        pasteboard: NSPasteboard,
        originalChangeCount: Int
    ) async -> RichSelection? {
        let deadline = Date().addingTimeInterval(pasteboardTimeout)
        while Date() < deadline {
            if pasteboard.changeCount != originalChangeCount {
                return await waitForStableSelection(from: pasteboard)
            }
            try? await Task.sleep(nanoseconds: pasteboardPollNanos)
        }
        return nil
    }

    /// Read, wait, read again until the pasteboard flavor set stops changing.
    private static func waitForStableSelection(from pasteboard: NSPasteboard) async -> RichSelection? {
        var previousSignature: String?
        var previousSelection: RichSelection?

        for _ in 0 ..< maxSettlePasses {
            let signature = pasteboardSignature(pasteboard)
            let selection = RichSelection.read(from: pasteboard)

            if let previousSignature, previousSignature == signature {
                return selection ?? previousSelection
            }

            previousSignature = signature
            previousSelection = selection
            try? await Task.sleep(nanoseconds: settlePollNanos)
        }

        return previousSelection ?? RichSelection.read(from: pasteboard)
    }

    private static func pasteboardSignature(_ pasteboard: NSPasteboard) -> String {
        let types = (pasteboard.types ?? []).map(\.rawValue).sorted()
        let itemCount = pasteboard.pasteboardItems?.count ?? 0
        let plainLength = pasteboard.string(forType: .string)?.count ?? 0
        let htmlLength = pasteboard.data(forType: .html)?.count ?? 0
        return "\(itemCount)|\(plainLength)|\(htmlLength)|\(types.joined(separator: ","))"
    }

    static func isSyntheticEvent(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == syntheticUserData
    }
}

/// Pure pasteboard snapshot policy shared with unit tests.
enum PasteboardSnapshotSupport {
    static let promiseTypeIdentifiers: Set<String> = [
        "com.apple.pasteboard.promised-file-content-type",
        "com.apple.pasteboard.promised-file-url",
        "com.apple.pasteboard.promised-file-name",
        "com.apple.NSFilePromiseItemMetaData",
        "Apple files promise pasteboard type",
        "NSPromiseContentsPboardType",
    ]

    /// Markers written on Zinc restore so well-behaved clipboard managers skip the entry.
    static let restoreMarkerTypeIdentifiers: [String] = [
        PasteboardPrivacy.transientType,
        PasteboardPrivacy.autoGeneratedType,
    ]

    static func shouldRestorePasteboard(pasteboardChanged: Bool) -> Bool {
        pasteboardChanged
    }

    /// Promise / file-promise flavors cannot be faithfully re-published after materialization.
    static func shouldSkipTypeOnCapture(_ typeIdentifier: String) -> Bool {
        if promiseTypeIdentifiers.contains(typeIdentifier) {
            return true
        }
        // Catch dynamic UTIs and vendor variants that encode "promise" / "promised".
        let lowered = typeIdentifier.lowercased()
        if lowered.contains("promised") || lowered.contains("promise") {
            return true
        }
        return false
    }
}

/// Ordered snapshot of concrete pasteboard flavors (promise types omitted).
private struct PasteboardSnapshot {
    /// Per-item flavor list preserved in declaration order (not a Dictionary).
    let items: [[(type: NSPasteboard.PasteboardType, data: Data)]]

    static func capture(from pasteboard: NSPasteboard) -> PasteboardSnapshot {
        var items: [[(type: NSPasteboard.PasteboardType, data: Data)]] = []
        for item in pasteboard.pasteboardItems ?? [] {
            var entry: [(type: NSPasteboard.PasteboardType, data: Data)] = []
            for type in item.types {
                if PasteboardSnapshotSupport.shouldSkipTypeOnCapture(type.rawValue) {
                    continue
                }
                if let data = item.data(forType: type) {
                    entry.append((type: type, data: data))
                }
            }
            items.append(entry)
        }
        return PasteboardSnapshot(items: items)
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }

        let restored: [NSPasteboardItem] = items.enumerated().map { index, entry in
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            // Mark the restore write itself as ephemeral / auto-generated.
            if index == 0 {
                for marker in PasteboardSnapshotSupport.restoreMarkerTypeIdentifiers {
                    item.setData(Data(), forType: NSPasteboard.PasteboardType(marker))
                }
            }
            return item
        }
        pasteboard.writeObjects(restored)
    }
}

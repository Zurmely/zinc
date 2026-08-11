import AppKit
import SwiftUI
import ZincCore

final class ClipPanelController: NSWindowController, NSWindowDelegate {
    static let shared = ClipPanelController()

    private var previousApp: NSRunningApplication?
    private var localKeyMonitor: Any?
    private var hostingView: NSHostingView<ClipListView>?
    private let viewModel = ClipPanelViewModel()
    private var openedAt: Date?
    private var hasRestoredFrame = false

    private init() {
        let defaultRect = NSRect(origin: .zero, size: PanelGeometry.defaultSize)
        let panel = NSPanel(
            contentRect: defaultRect,
            styleMask: [.titled, .fullSizeContentView, .closable, .resizable],
            backing: .buffered,
            defer: false
        )

        // Keyable floating panel so the search field can accept typing.
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = PanelGeometry.minSize
        panel.maxSize = PanelGeometry.maxSize
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        super.init(window: panel)
        panel.delegate = self

        panel.setFrameAutosaveName(PanelGeometry.frameAutosaveName)
        hasRestoredFrame = panel.setFrameUsingName(PanelGeometry.frameAutosaveName)

        viewModel.onClose = { [weak self] in
            self?.closePanel()
        }

        let hosting = NSHostingView(rootView: ClipListView(viewModel: viewModel))
        hosting.frame = panel.contentView?.bounds ?? defaultRect
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        hostingView = hosting

        NotificationCenter.default.addObserver(
            forName: .zincUndoDeleteRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            _ = self?.viewModel.undoDelete()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func toggle() {
        if window?.isVisible == true {
            closePanel()
        } else {
            openPanel()
        }
    }

    func openPanel(selecting clipID: UUID? = nil) {
        guard let panel = window else { return }

        previousApp = NSWorkspace.shared.frontmostApplication
        positionPanel(panel)

        viewModel.prepareForDisplay()
        let clips = viewModel.filteredClips(from: ClipStore.shared.clips)
        if let clipID, let index = clips.firstIndex(where: { $0.id == clipID }) {
            viewModel.selectOnly(index: index, in: clips)
            viewModel.isDetailExpanded = true
        } else if !clips.isEmpty {
            viewModel.selectOnly(index: 0, in: clips)
        }

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        openedAt = Date()

        installKeyMonitor()

        // Focus the search field after the window is key.
        // Skip when opening a specific clip — detail view is the focus.
        if clipID == nil {
            DispatchQueue.main.async {
                self.viewModel.focusSearchToken += 1
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.viewModel.focusSearchToken += 1
            }
        }
    }

    func closePanel() {
        removeKeyMonitor()
        openedAt = nil
        if let panel = window {
            panel.saveFrame(usingName: PanelGeometry.frameAutosaveName)
            hasRestoredFrame = true
        }
        window?.orderOut(nil)
        viewModel.resetTransientState()

        if let previousApp, previousApp != NSRunningApplication.current {
            previousApp.activate()
        }
        previousApp = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        // Ignore resign events that happen while the panel is still opening.
        if let openedAt, Date().timeIntervalSince(openedAt) < 0.3 {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !window.isKeyWindow, window.isVisible else { return }
            self.closePanel()
        }
    }

    func windowDidResize(_ notification: Notification) {
        window?.saveFrame(usingName: PanelGeometry.frameAutosaveName)
        hasRestoredFrame = true
    }

    func windowDidMove(_ notification: Notification) {
        window?.saveFrame(usingName: PanelGeometry.frameAutosaveName)
        hasRestoredFrame = true
    }

    /// Keep an autosaved frame when it is still on-screen; otherwise center on the mouse's display.
    private func positionPanel(_ panel: NSWindow) {
        let size = clamp(panel.frame.size)
        if hasRestoredFrame, PanelGeometry.isFrameOnScreen(panel.frame) {
            // Respect the user's last position/size — do not recenter.
            if panel.frame.size != size {
                var frame = panel.frame
                frame.size = size
                panel.setFrame(frame, display: true)
            }
            return
        }

        let screen = PanelGeometry.screenContainingMouse()
        panel.setFrame(PanelGeometry.centeredFrame(size: size, on: screen), display: true)
    }

    private func clamp(_ size: NSSize) -> NSSize {
        NSSize(
            width: min(PanelGeometry.maxSize.width, max(PanelGeometry.minSize.width, size.width)),
            height: min(PanelGeometry.maxSize.height, max(PanelGeometry.minSize.height, size.height))
        )
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.viewModel.handleKeyEvent(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
        localKeyMonitor = nil
    }
}

/// Shared state between the panel controller and SwiftUI view.
final class ClipPanelViewModel: ObservableObject {
    @Published var searchText = ""
    @Published var selectedIDs: Set<UUID> = []
    @Published var focusedIndex = 0
    @Published var focusSearchToken = 0
    @Published var isDetailExpanded = false
    @Published var deleteUndoMessage: String?
    @Published var showDeleteUndoAffordance = false

    /// Anchor index for Shift-click / Shift-arrow range selection.
    private var selectionAnchorIndex = 0
    private var undoBannerWorkItem: DispatchWorkItem?

    var onClose: (() -> Void)?

    func prepareForDisplay() {
        searchText = ""
        selectedIDs = []
        focusedIndex = 0
        selectionAnchorIndex = 0
        isDetailExpanded = false
        // Keep undo affordance across reopen within the same session if still valid.
        if !ClipStore.shared.canUndoDelete {
            clearDeleteUndoAffordance()
        }
    }

    func resetTransientState() {
        searchText = ""
        selectedIDs = []
        focusedIndex = 0
        selectionAnchorIndex = 0
        isDetailExpanded = false
    }

    /// Returns true if the event was handled (and should be swallowed).
    func handleKeyEvent(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Cmd+Q — quit.
        if mods.contains(.command), event.charactersIgnoringModifiers == "q" {
            NSApp.terminate(nil)
            return true
        }

        // Cmd+Z — undo last delete.
        if mods.contains(.command), !mods.contains(.shift), event.keyCode == 6 {
            return undoDelete()
        }

        // Esc — collapse expanded detail first, then close panel.
        if event.keyCode == 53 {
            if isDetailExpanded {
                isDetailExpanded = false
                return true
            }
            onClose?()
            return true
        }

        let store = ClipStore.shared
        let clips = filteredClips(from: store.clips)

        // Tab — toggle expanded detail view.
        if event.keyCode == 48, !mods.contains(.shift) {
            if !clips.isEmpty {
                isDetailExpanded.toggle()
            }
            return true
        }

        switch event.keyCode {
        case 125: // Down
            moveFocus(by: 1, in: clips, extending: mods.contains(.shift))
            return true
        case 126: // Up
            moveFocus(by: -1, in: clips, extending: mods.contains(.shift))
            return true
        case 36, 76: // Return
            copySelectedAndClose(from: store, clips: clips)
            return true
        case 51, 117: // Delete / Forward Delete
            // macOS convention: Cmd+Delete removes items. Plain Delete edits search.
            if mods.contains(.command) {
                deleteSelected(from: store, clips: clips)
                return true
            }
            return false
        case 8: // C
            if mods.contains(.command) {
                // Let the system copy a partial text selection (detail preview / search field).
                if hasActiveTextSelection {
                    return false
                }
                copySelectedAndClose(from: store, clips: clips)
                return true
            }
            return false
        case 49: // Space — toggle multi-select on focused row when not typing a query space meaningfully
            // Allow Space to toggle selection when search is empty (Spotlight/Finder-like).
            if searchText.isEmpty, let clip = clipAtFocusedIndex(in: clips) {
                toggleSelection(clip.id)
                return true
            }
            return false
        default:
            return false
        }
    }

    /// True when the key window’s first responder is an `NSTextView` with a non-empty selection
    /// (SwiftUI selectable `Text` and the search field editor both use this).
    private var hasActiveTextSelection: Bool {
        guard let textView = NSApp.keyWindow?.firstResponder as? NSTextView else {
            return false
        }
        return textView.selectedRange().length > 0
    }

    func filteredClips(from clips: [Clip]) -> [Clip] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return clips }
        return clips.filter { $0.searchBlob.contains(query) }
    }

    func moveFocus(by delta: Int, in clips: [Clip], extending: Bool = false) {
        guard !clips.isEmpty else { return }
        focusedIndex = (focusedIndex + delta + clips.count) % clips.count

        if extending {
            selectRange(from: selectionAnchorIndex, to: focusedIndex, in: clips)
        } else {
            // Keep single-selection in sync with keyboard focus.
            let clip = clips[focusedIndex]
            selectedIDs = [clip.id]
            selectionAnchorIndex = focusedIndex
        }
    }

    func clipAtFocusedIndex(in clips: [Clip]) -> Clip? {
        guard clips.indices.contains(focusedIndex) else { return nil }
        return clips[focusedIndex]
    }

    func selectOnly(index: Int, in clips: [Clip]) {
        guard clips.indices.contains(index) else { return }
        focusedIndex = index
        selectionAnchorIndex = index
        selectedIDs = [clips[index].id]
    }

    func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    func cmdClick(index: Int, in clips: [Clip]) {
        guard clips.indices.contains(index) else { return }
        focusedIndex = index
        selectionAnchorIndex = index
        toggleSelection(clips[index].id)
    }

    func shiftClick(index: Int, in clips: [Clip]) {
        guard clips.indices.contains(index) else { return }
        focusedIndex = index
        selectRange(from: selectionAnchorIndex, to: index, in: clips)
    }

    private func selectRange(from: Int, to: Int, in clips: [Clip]) {
        guard !clips.isEmpty else { return }
        let lo = max(0, min(from, to))
        let hi = min(clips.count - 1, max(from, to))
        selectedIDs = Set(clips[lo...hi].map(\.id))
    }

    func copySelectedAndClose(from store: ClipStore, clips: [Clip]) {
        let ids: [UUID]
        if !selectedIDs.isEmpty {
            ids = clips.filter { selectedIDs.contains($0.id) }.map(\.id)
        } else if let clip = clipAtFocusedIndex(in: clips) {
            ids = [clip.id]
        } else {
            return
        }

        let texts = clips.filter { ids.contains($0.id) }.map(\.text)
        guard !texts.isEmpty else { return }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(texts.joined(separator: "\n"), forType: .string)
        onClose?()
    }

    func deleteSelected(from store: ClipStore, clips: [Clip]) {
        let ids: Set<UUID>
        if !selectedIDs.isEmpty {
            ids = selectedIDs
        } else if let clip = clipAtFocusedIndex(in: clips) {
            ids = [clip.id]
        } else {
            return
        }

        let oldFocus = focusedIndex
        let removedCount = store.remove(ids: ids)
        guard removedCount > 0 else { return }
        selectedIDs.subtract(ids)

        let remaining = filteredClips(from: store.clips)
        if remaining.isEmpty {
            focusedIndex = 0
            selectionAnchorIndex = 0
        } else {
            focusedIndex = min(oldFocus, remaining.count - 1)
            selectionAnchorIndex = focusedIndex
            if selectedIDs.isEmpty {
                selectedIDs = [remaining[focusedIndex].id]
            }
        }

        presentDeleteUndoAffordance(count: removedCount)
    }

    @discardableResult
    func undoDelete() -> Bool {
        guard let restored = ClipStore.shared.undoLastDelete(), !restored.isEmpty else {
            return false
        }

        let clips = filteredClips(from: ClipStore.shared.clips)
        if let first = restored.first, let index = clips.firstIndex(where: { $0.id == first.id }) {
            selectOnly(index: index, in: clips)
        }
        clearDeleteUndoAffordance()
        return true
    }

    private func presentDeleteUndoAffordance(count: Int) {
        deleteUndoMessage = count == 1 ? "Deleted — Undo" : "Deleted \(count) — Undo"
        showDeleteUndoAffordance = true

        undoBannerWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.clearDeleteUndoAffordance()
        }
        undoBannerWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func clearDeleteUndoAffordance() {
        undoBannerWorkItem?.cancel()
        undoBannerWorkItem = nil
        showDeleteUndoAffordance = false
        deleteUndoMessage = nil
    }
}

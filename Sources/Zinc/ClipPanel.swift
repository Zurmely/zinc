import AppKit
import SwiftUI
import ZincCore

final class ClipPanelController: NSWindowController, NSWindowDelegate {
    static let shared = ClipPanelController()

    private static let panelSize = PanelGeometry.defaultSize

    private var previousApp: NSRunningApplication?
    private var localKeyMonitor: Any?
    private var hostingView: NSHostingView<ClipListView>?
    private let viewModel = ClipPanelViewModel()
    private var openedAt: Date?
    private var hasRestoredFrame = false

    private init() {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: PanelGeometry.defaultSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        // Keyable floating panel so the search field can accept typing.
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovable = true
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

        // AppKit drag bar *above* SwiftUI — NSHostingView ignores mouseDownCanMoveWindow.
        let root = NSView(frame: NSRect(origin: .zero, size: Self.panelSize))
        root.wantsLayer = true
        root.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: ClipListView(viewModel: viewModel))
        hosting.frame = root.bounds
        hosting.autoresizingMask = [.width, .height]

        let dragHeight: CGFloat = 24
        let dragBar = PanelWindowDragBarView(frame: NSRect(
            x: 0,
            y: Self.panelSize.height - dragHeight,
            width: Self.panelSize.width,
            height: dragHeight
        ))
        dragBar.autoresizingMask = [.width, .minYMargin]

        root.addSubview(hosting)
        root.addSubview(dragBar) // must be on top to receive clicks
        panel.contentView = root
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
        let clips = viewModel.filteredClips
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
@MainActor
final class ClipPanelViewModel: ObservableObject {
    /// Raw search field text. Filtering is debounced via `debouncedQuery`.
    @Published var selectedAppFilters: Set<String> = []
    @Published var selectedContentTypeFilters: Set<String> = []

    @Published var searchText = "" {
        didSet { scheduleDebouncedQueryUpdate() }
    }

    /// Published once per query/clips change — views must not re-filter on read.
    @Published private(set) var filteredClips: [Clip] = []

    @Published var selectedIDs: Set<UUID> = []
    @Published var focusedIndex = 0
    @Published var focusSearchToken = 0
    @Published var isDetailExpanded = false
    @Published var deleteUndoMessage: String?
    @Published var showDeleteUndoAffordance = false

    /// Anchor index for Shift-click / Shift-arrow range selection.
    private var selectionAnchorIndex = 0
    private var undoBannerWorkItem: DispatchWorkItem?

    private var debouncedQuery = ""
    private var debounceTask: Task<Void, Never>?
    private var filterTask: Task<Void, Never>?
    private var filterGeneration = 0
    private var clipsObserver: NSObjectProtocol?

    private static let searchDebounceNanoseconds: UInt64 = 120_000_000
    /// Histories at or above this size filter off the main thread.
    private static let offMainFilterThreshold = 400

    var onClose: (() -> Void)?

    init() {
        filteredClips = ClipStore.shared.clips
        clipsObserver = NotificationCenter.default.addObserver(
            forName: .clipsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.recomputeFilteredClips()
            }
        }
    }

    deinit {
        if let clipsObserver {
            NotificationCenter.default.removeObserver(clipsObserver)
        }
        debounceTask?.cancel()
        filterTask?.cancel()
    }

    func prepareForDisplay() {
        debounceTask?.cancel()
        filterTask?.cancel()
        searchText = ""
        debouncedQuery = ""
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
        debounceTask?.cancel()
        filterTask?.cancel()
        searchText = ""
        debouncedQuery = ""
        selectedIDs = []
        focusedIndex = 0
        selectionAnchorIndex = 0
        isDetailExpanded = false
        filteredClips = []
    }

    /// Returns true if the event was handled (and should be swallowed).
    func handleKeyEvent(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let action = ClipPanelKeyPolicy.action(
            keyCode: event.keyCode,
            charactersIgnoringModifiers: event.charactersIgnoringModifiers,
            command: mods.contains(.command),
            shift: mods.contains(.shift),
            hasActiveTextSelection: hasActiveTextSelection,
            searchTextIsEmpty: searchText.isEmpty
        ) else {
            return false
        }

        let store = ClipStore.shared
        let clips = filteredClips

        switch action {
        case .quit:
            NSApp.terminate(nil)
            return true
        case .escape:
            if isDetailExpanded {
                isDetailExpanded = false
            } else {
                onClose?()
            }
            return true
        case .toggleDetail:
            if !clips.isEmpty {
                isDetailExpanded.toggle()
            }
            return true
        case .moveFocus(let delta, let extending):
            moveFocus(by: delta, in: clips, extending: extending)
            return true
        case .jumpToEdge(let first, let extending):
            let index = first ? 0 : max(clips.count - 1, 0)
            moveFocus(to: index, in: clips, extending: extending)
            return true
        case .copy(let plainText):
            let format: ClipCopyFormat = plainText ? .plainText : .markdown
            copySelectedAndClose(clips: clips, format: format)
            return true
        case .delete:
            deleteSelected(from: store, clips: clips)
            return true
        case .toggleMultiSelect:
            if let clip = clipAtFocusedIndex(in: clips) {
                toggleSelection(clip.id)
                return true
            }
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

    private func scheduleDebouncedQueryUpdate() {
        let trimmed = ClipSearch.normalizedQuery(searchText)
        debounceTask?.cancel()

        // Clearing the query should update immediately.
        if trimmed.isEmpty {
            debouncedQuery = ""
            recomputeFilteredClips()
            return
        }

        debounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.searchDebounceNanoseconds)
            guard let self, !Task.isCancelled else { return }
            self.debouncedQuery = trimmed
            self.recomputeFilteredClips()
        }
    }

    private func recomputeFilteredClips() {
        filterTask?.cancel()
        filterGeneration += 1
        let generation = filterGeneration
        let query = debouncedQuery
        let appFilters = selectedAppFilters
        let typeFilters = selectedContentTypeFilters
        let clips = ClipStore.shared.clips

        let applyFacetFilters: ([Clip]) -> [Clip] = { input in
            input.filter { clip in
                if !appFilters.isEmpty, !appFilters.contains(clip.appName) {
                    return false
                }
                if !typeFilters.isEmpty {
                    let label = MarkdownPreviewStore.shared.document(for: clip).contentTypeLabel
                    if !typeFilters.contains(label) {
                        return false
                    }
                }
                return true
            }
            .sorted(by: Clip.displayOrder)
        }

        guard !query.isEmpty else {
            filteredClips = applyFacetFilters(clips)
            return
        }

        if clips.count < Self.offMainFilterThreshold {
            filteredClips = applyFacetFilters(ClipSearch.filter(clips, query: query))
            return
        }

        filterTask = Task { @MainActor [weak self] in
            let searched = await Task.detached(priority: .userInitiated) {
                ClipSearch.filter(clips, query: query)
            }.value
            guard let self, !Task.isCancelled, generation == self.filterGeneration else { return }
            self.filteredClips = applyFacetFilters(searched)
        }
    }

    func moveFocus(by delta: Int, in clips: [Clip], extending: Bool = false) {
        guard !clips.isEmpty else { return }
        moveFocus(to: focusedIndex + delta, in: clips, extending: extending)
    }

    func moveFocus(to index: Int, in clips: [Clip], extending: Bool = false) {
        guard !clips.isEmpty else { return }
        // Clamp — never wrap. Wrapping breaks Shift-range selection at the edges.
        focusedIndex = min(max(index, 0), clips.count - 1)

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

    func toggleAppFilter(_ appName: String) {
        if selectedAppFilters.contains(appName) {
            selectedAppFilters.remove(appName)
        } else {
            selectedAppFilters.insert(appName)
        }
        recomputeFilteredClips()
    }

    func toggleContentTypeFilter(_ contentType: String) {
        if selectedContentTypeFilters.contains(contentType) {
            selectedContentTypeFilters.remove(contentType)
        } else {
            selectedContentTypeFilters.insert(contentType)
        }
        recomputeFilteredClips()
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

    func copySelectedAndClose(
        clips: [Clip],
        format: ClipCopyFormat = .markdown
    ) {
        let ids: [UUID]
        if !selectedIDs.isEmpty {
            ids = clips.filter { selectedIDs.contains($0.id) }.map(\.id)
        } else if let clip = clipAtFocusedIndex(in: clips) {
            ids = [clip.id]
        } else {
            return
        }

        let selected = clips.filter { ids.contains($0.id) }
        guard !selected.isEmpty else { return }
        guard ClipCopy.writeToPasteboard(selected, format: format) else { return }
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

        // Ensure the published list is current before adjusting focus
        // (clipsDidChange may hop via Task).
        recomputeFilteredClips()
        let remaining = filteredClips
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

        recomputeFilteredClips()
        let clips = filteredClips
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

/// Top chrome that owns window dragging. SwiftUI/`NSHostingView` does not honor
/// `mouseDownCanMoveWindow`, so we call `performDrag` from AppKit directly.
private final class PanelWindowDragBarView: NSView {
    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let gripWidth: CGFloat = 36
        let gripHeight: CGFloat = 4
        let rect = NSRect(
            x: (bounds.width - gripWidth) / 2,
            y: (bounds.height - gripHeight) / 2,
            width: gripWidth,
            height: gripHeight
        )
        NSColor.secondaryLabelColor.withAlphaComponent(0.45).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
    }
}

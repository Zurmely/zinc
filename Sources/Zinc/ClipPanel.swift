import AppKit
import SwiftUI
import ZincCore

typealias ClipPanelController = ClipWindowController

final class ClipWindowController: NSWindowController, NSWindowDelegate {
    static let shared = ClipWindowController()

    private var previousApp: NSRunningApplication?
    private var localKeyMonitor: Any?
    private var hostingView: NSHostingView<ClipListView>?
    private let viewModel = ClipPanelViewModel()
    private var openedAt: Date?
    private var searchAccessory: NSTitlebarAccessoryViewController?
    private var presentationMode: ZincPresentationMode
    private var hasAcquiredRegularPolicy = false

    private static let defaultSize = NSSize(width: 900, height: 560)
    private static let minWindowSize = NSSize(width: 680, height: 420)
    private static let frameAutosaveName = "ZincMainWindow"

    private init() {
        presentationMode = PresentationSettings.shared.mode
        viewModel.presentationMode = presentationMode

        let window = Self.makeWindow(for: presentationMode)
        super.init(window: window)
        window.delegate = self

        viewModel.onClose = { [weak self] in
            self?.closePanel()
        }

        let hosting = NSHostingView(rootView: makeClipListView())
        configureHosting(hosting, in: window)
        hostingView = hosting

        if presentationMode == .window {
            installSearchAccessory(on: window)
        }

        NotificationCenter.default.addObserver(
            forName: .zincPresentationModeDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handlePresentationModeChange()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Window factories

    private static func makeWindow(for mode: ZincPresentationMode) -> NSWindow {
        switch mode {
        case .overlay:
            return makeOverlayPanel()
        case .window:
            return makeMainWindow()
        }
    }

    private static func makeOverlayPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )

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
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true

        return panel
    }

    private static func makeMainWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: centeredFrame(size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Zinc"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.contentMinSize = minWindowSize
        window.setFrameAutosaveName(frameAutosaveName)
        window.isRestorable = true
        return window
    }

    private static func centeredFrame(size: NSSize) -> NSRect {
        guard let screen = NSScreen.main else {
            return NSRect(origin: .zero, size: size)
        }
        let screenFrame = screen.visibleFrame
        let origin = NSPoint(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.midY - size.height / 2 + 40
        )
        return NSRect(origin: origin, size: size)
    }

    private func makeClipListView() -> ClipListView {
        ClipListView(viewModel: viewModel, presentationMode: presentationMode)
    }

    private func configureHosting(_ hosting: NSHostingView<ClipListView>, in window: NSWindow) {
        hosting.rootView = makeClipListView()
        hosting.frame = window.contentLayoutRect
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
    }

    private func installSearchAccessory(on window: NSWindow) {
        removeSearchAccessory(from: window)

        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .bottom

        let searchBar = ClipSearchBar(viewModel: viewModel)
        let hosting = NSHostingView(rootView: searchBar)
        hosting.frame = NSRect(x: 0, y: 0, width: window.frame.width, height: 44)
        hosting.autoresizingMask = [.width]
        accessory.view = hosting

        window.addTitlebarAccessoryViewController(accessory)
        searchAccessory = accessory
    }

    private func removeSearchAccessory(from window: NSWindow) {
        guard let searchAccessory else { return }
        if let index = window.titlebarAccessoryViewControllers.firstIndex(of: searchAccessory) {
            window.removeTitlebarAccessoryViewController(at: index)
        }
        self.searchAccessory = nil
    }

    // MARK: - Mode switching

    private func handlePresentationModeChange() {
        let newMode = PresentationSettings.shared.mode
        guard newMode != presentationMode else { return }

        let wasVisible = window?.isVisible == true
        let selectingClipID = viewModel.clipAtFocusedIndex(
            in: viewModel.filteredClips(from: ClipStore.shared.clips)
        )?.id

        if presentationMode == .window, hasAcquiredRegularPolicy {
            ActivationPolicyCoordinator.releaseRegular()
            hasAcquiredRegularPolicy = false
        }

        rebuildWindow(for: newMode)

        if wasVisible {
            openPanel(selecting: selectingClipID)
        }
    }

    private func rebuildWindow(for mode: ZincPresentationMode) {
        let oldWindow = window
        let wasKey = oldWindow?.isKeyWindow == true
        let hosting = hostingView

        if let oldWindow {
            removeSearchAccessory(from: oldWindow)
        }

        presentationMode = mode
        viewModel.presentationMode = mode

        let newWindow = Self.makeWindow(for: mode)
        self.window = newWindow
        newWindow.delegate = self

        if let hosting {
            configureHosting(hosting, in: newWindow)
        } else {
            let newHosting = NSHostingView(rootView: makeClipListView())
            configureHosting(newHosting, in: newWindow)
            hostingView = newHosting
        }

        if mode == .window {
            installSearchAccessory(on: newWindow)
        }

        oldWindow?.delegate = nil
        oldWindow?.orderOut(nil)

        if wasKey, newWindow.isVisible {
            newWindow.makeKey()
        }
    }

    // MARK: - Public API

    func toggle() {
        if window?.isVisible == true {
            closePanel()
        } else {
            openPanel()
        }
    }

    func openPanel(selecting clipID: UUID? = nil) {
        rebuildWindowIfNeeded()
        guard let window else { return }

        if presentationMode == .overlay {
            previousApp = NSWorkspace.shared.frontmostApplication
            centerOverlayPanel(window)
        } else {
            previousApp = nil
            ActivationPolicyCoordinator.acquireRegular()
            hasAcquiredRegularPolicy = true
        }

        viewModel.prepareForDisplay()
        let clips = viewModel.filteredClips(from: ClipStore.shared.clips)
        if let clipID, let index = clips.firstIndex(where: { $0.id == clipID }) {
            viewModel.selectOnly(index: index, in: clips)
            viewModel.isDetailExpanded = true
        } else if !clips.isEmpty {
            viewModel.selectOnly(index: 0, in: clips)
        }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if presentationMode == .overlay {
            window.orderFrontRegardless()
        }
        openedAt = Date()

        installKeyMonitor()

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
        dismissPanel(restorePreviousApp: presentationMode == .overlay)
    }

    private func dismissPanel(restorePreviousApp: Bool) {
        removeKeyMonitor()
        openedAt = nil
        viewModel.resetTransientState()

        if restorePreviousApp, let previousApp, previousApp != NSRunningApplication.current {
            previousApp.activate()
        }
        previousApp = nil

        if presentationMode == .window, hasAcquiredRegularPolicy {
            ActivationPolicyCoordinator.releaseRegular()
            hasAcquiredRegularPolicy = false
        }

        window?.orderOut(nil)
    }

    private func rebuildWindowIfNeeded() {
        let currentMode = PresentationSettings.shared.mode
        guard currentMode != presentationMode else { return }
        rebuildWindow(for: currentMode)
    }

    private func centerOverlayPanel(_ window: NSWindow) {
        if let screen = NSScreen.main {
            let screenFrame = screen.visibleFrame
            let panelSize = window.frame.size
            let origin = NSPoint(
                x: screenFrame.midX - panelSize.width / 2,
                y: screenFrame.midY - panelSize.height / 2 + 40
            )
            window.setFrame(NSRect(origin: origin, size: panelSize), display: true)
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        guard presentationMode == .overlay else { return }

        if let openedAt, Date().timeIntervalSince(openedAt) < 0.3 {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !window.isKeyWindow, window.isVisible else { return }
            self.closePanel()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismissPanel(restorePreviousApp: false)
        return false
    }

    // MARK: - Key monitor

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

    var presentationMode: ZincPresentationMode = .overlay

    /// Anchor index for Shift-click / Shift-arrow range selection.
    private var selectionAnchorIndex = 0

    var onClose: (() -> Void)?

    func prepareForDisplay() {
        searchText = ""
        selectedIDs = []
        focusedIndex = 0
        selectionAnchorIndex = 0
        isDetailExpanded = false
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

        // Cmd+W — close window (window mode).
        if presentationMode == .window,
           mods.contains(.command),
           event.charactersIgnoringModifiers == "w" {
            NSApp.keyWindow?.performClose(nil)
            return true
        }

        // Esc — behavior depends on presentation mode.
        if event.keyCode == 53 {
            if isDetailExpanded {
                isDetailExpanded = false
                return true
            }
            if presentationMode == .window {
                if !searchText.isEmpty {
                    searchText = ""
                    return true
                }
                return false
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
            if mods.contains(.command) {
                deleteSelected(from: store, clips: clips)
                return true
            }
            return false
        case 8: // C
            if mods.contains(.command) {
                if hasActiveTextSelection {
                    return false
                }
                copySelectedAndClose(from: store, clips: clips)
                return true
            }
            return false
        case 49: // Space
            if searchText.isEmpty, let clip = clipAtFocusedIndex(in: clips) {
                toggleSelection(clip.id)
                return true
            }
            return false
        default:
            return false
        }
    }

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
        if presentationMode == .overlay {
            onClose?()
        }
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
        store.remove(ids: ids)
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
    }
}

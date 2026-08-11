import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers
import ZincCore

struct SettingsView: View {
    @ObservedObject private var settings = ShiftFilterSettings.shared
    @ObservedObject private var shortcutSettings = ShortcutSettings.shared
    @ObservedObject private var exportSettings = ExportSettings.shared
    @ObservedObject private var launchAtLogin = LaunchAtLoginController.shared
    @ObservedObject private var hudSettings = HUDSettings.shared
    @ObservedObject private var retentionSettings = RetentionSettings.shared
    @Environment(\.appearsActive) private var appearsActive
    @State private var selectedExcludedIDs = Set<String>()
    @State private var holdDurationText = ""
    @State private var doubleTapWindowText = ""
    @State private var maxClipCountText = ""
    @State private var maxAgeDaysText = ""
    @FocusState private var holdDurationFocused: Bool
    @FocusState private var doubleTapWindowFocused: Bool
    @FocusState private var maxClipCountFocused: Bool
    @FocusState private var maxAgeDaysFocused: Bool

    var body: some View {
        Form {
            generalSection
            shortcutsSection
            doubleTapSection
            mouseSection
            holdDurationSection
            excludedAppsSection
            hudSection
            retentionSection
            exportSection
            vaultMaintenanceSection
            debugSection
        }
        .formStyle(.grouped)
        .padding(12)
        .frame(width: 480, height: 760)
        .onAppear {
            holdDurationText = "\(settings.maxHoldDurationMs)"
            doubleTapWindowText = "\(settings.doubleTapWindowMs)"
            launchAtLogin.refresh()
        }
        .onDisappear {
            commitHoldDurationText()
            commitDoubleTapWindowText()
            commitMaxClipCountText()
            commitMaxAgeDaysText()
        }
        .onChange(of: appearsActive) { _, active in
            if active {
                launchAtLogin.refresh()
            }
        }
        .onChange(of: settings.doubleShiftEnabled) { _, _ in
            NotificationCenter.default.post(name: .zincShiftFilterSettingsDidChange, object: nil)
        }
        .onChange(of: settings.triggerKey) { _, _ in
            NotificationCenter.default.post(name: .zincShiftFilterSettingsDidChange, object: nil)
        }
    }

    private var generalSection: some View {
        Section {
            Toggle(
                "Launch at login",
                isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                )
            )
            Text("Starts Zinc automatically when you log in to macOS so double-tap capture is always available.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if launchAtLogin.requiresApproval {
                Text("Registered, but macOS still needs approval in Login Items.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Login Items…") {
                    launchAtLogin.openLoginItemsSettings()
                }
            }

            if let message = launchAtLogin.lastErrorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("General")
        }
    }

    private var shortcutsSection: some View {
        Section {
            HStack {
                Text("Show clip panel")
                Spacer()
                HotkeyRecorderButton()
            }
            .accessibilityElement(children: .combine)
            Text(
                "Opens the saved-clips panel from anywhere. If registration fails, another app may already use this shortcut."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
        } header: {
            Text("Shortcuts")
        }
    }

    private var doubleTapSection: some View {
        Section {
            Toggle("Enable double-tap capture", isOn: $settings.doubleShiftEnabled)
                .accessibilityHint("Quickly tap a modifier key twice to capture the current selection.")
            Text("Quickly tap a modifier key twice to capture the current selection.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)

            if settings.doubleShiftEnabled {
                Picker("Trigger key", selection: $settings.triggerKey) {
                    ForEach(DoubleTapTriggerKey.allCases) { key in
                        Text(key.displayName).tag(key)
                    }
                }

                HStack(spacing: 6) {
                    Text("Double-tap window")
                    Spacer()
                    TextField("", text: $doubleTapWindowText)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 72)
                        .focused($doubleTapWindowFocused)
                        .accessibilityLabel("Double-tap window")
                        .accessibilityValue("\(doubleTapWindowText) milliseconds")
                        .onSubmit { commitDoubleTapWindowText() }
                        .onChange(of: doubleTapWindowText) { _, newValue in
                            let filtered = newValue.filter(\.isNumber)
                            if filtered != newValue {
                                doubleTapWindowText = filtered
                            }
                        }
                        .onChange(of: doubleTapWindowFocused) { _, focused in
                            if !focused {
                                commitDoubleTapWindowText()
                            }
                        }
                    Text("ms")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Slider(
                    value: Binding(
                        get: { Double(settings.doubleTapWindowMs) },
                        set: { newValue in
                            settings.doubleTapWindowMs = Int(newValue.rounded())
                            doubleTapWindowText = "\(settings.doubleTapWindowMs)"
                        }
                    ),
                    in: Double(ShiftFilterSettings.minDoubleTapWindowMs) ...
                        Double(ShiftFilterSettings.maxDoubleTapWindowMs),
                    step: 25
                )
                Text("Maximum time between the two taps. Zinc's own windows always ignore this trigger.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        } header: {
            Text("Double-Tap Capture")
        }
    }

    private var mouseSection: some View {
        Section {
            Toggle("Ignore Shift while a mouse button is held", isOn: $settings.ignoreMouseDown)
                .accessibilityHint("Prevents false captures during Shift+drag resize in design tools like Figma.")
            Text("Prevents false captures during Shift+drag resize in design tools like Figma.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        } header: {
            Text("Mouse")
        }
    }

    private var holdDurationSection: some View {
        Section {
            Toggle("Require short modifier taps", isOn: $settings.requireShortTaps)
                .accessibilityHint("Longer holds will not arm double-tap capture.")
            Text("Longer holds (for example constraining proportions) will not arm double-tap capture.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)

            if settings.requireShortTaps {
                HStack(spacing: 6) {
                    Text("Max hold")
                    Spacer()
                    TextField("", text: $holdDurationText)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                        .frame(width: 72)
                        .focused($holdDurationFocused)
                        .accessibilityLabel("Max hold")
                        .accessibilityValue("\(holdDurationText) milliseconds")
                        .onSubmit { commitHoldDurationText() }
                        .onChange(of: holdDurationText) { _, newValue in
                            let filtered = newValue.filter(\.isNumber)
                            if filtered != newValue {
                                holdDurationText = filtered
                            }
                        }
                        .onChange(of: holdDurationFocused) { _, focused in
                            if !focused {
                                commitHoldDurationText()
                            }
                        }
                    Text("ms")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Slider(
                    value: Binding(
                        get: { Double(settings.maxHoldDurationMs) },
                        set: { newValue in
                            settings.maxHoldDurationMs = Int(newValue.rounded())
                            holdDurationText = "\(settings.maxHoldDurationMs)"
                        }
                    ),
                    in: Double(ShiftFilterSettings.minHoldDurationMs) ... Double(ShiftFilterSettings.maxHoldDurationMs),
                    step: 10
                )
            }
        } header: {
            Text("Hold Duration")
        }
    }

    private var excludedAppsSection: some View {
        Section {
            if settings.excludedBundleIDs.isEmpty {
                Text("No apps excluded")
                    .foregroundStyle(.secondary)
            } else {
                List(selection: $selectedExcludedIDs) {
                    ForEach(settings.excludedBundleIDs, id: \.self) { bundleID in
                        HStack(spacing: 10) {
                            Image(nsImage: AppIconCache.icon(forBundleID: bundleID))
                                .resizable()
                                .frame(width: 24, height: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(settings.displayName(for: bundleID))
                                Text(bundleID)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(settings.displayName(for: bundleID)), \(bundleID)")
                        .tag(bundleID)
                    }
                }
                .frame(minHeight: 120, maxHeight: 180)
                .listStyle(.bordered(alternatesRowBackgrounds: true))
            }

            HStack {
                Button("Add Application…") {
                    addApplication()
                }
                Button("Remove") {
                    settings.removeExcludedBundleIDs(selectedExcludedIDs)
                    selectedExcludedIDs.removeAll()
                }
                .disabled(selectedExcludedIDs.isEmpty)
                Spacer()
            }

            Text(
                "Double-tap capture is disabled in these apps. \(shortcutSettings.panelHotKey.displayString) still works."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Excluded Apps")
        }
    }

    private var vaultMaintenanceSection: some View {
        Section {
            Button("Reindex from Vault…") {
                NotificationCenter.default.post(name: .zincReindexFromVault, object: nil)
            }
            Button("Export Archive…") {
                NotificationCenter.default.post(name: .zincExportArchive, object: nil)
            }
            Button("Import Archive…") {
                NotificationCenter.default.post(name: .zincImportArchive, object: nil)
            }

            Text(
                "Reindex rebuilds clips.json from Markdown front matter (merge by id). Export packs the vault plus index; import restores both."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Text(
                "Zinc does not watch the vault for external edits (for example in Obsidian). After changing Markdown files outside Zinc, use Reindex from Vault to refresh the panel."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Vault")
        }
    }

    private var retentionSection: some View {
        Section {
            HStack(spacing: 6) {
                Text("Max clips")
                Spacer()
                TextField("", text: $maxClipCountText)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 72)
                    .focused($maxClipCountFocused)
                    .onSubmit { commitMaxClipCountText() }
                    .onChange(of: maxClipCountText) { _, newValue in
                        let filtered = newValue.filter(\.isNumber)
                        if filtered != newValue {
                            maxClipCountText = filtered
                        }
                    }
                    .onChange(of: maxClipCountFocused) { _, focused in
                        if !focused {
                            commitMaxClipCountText()
                        }
                    }
            }
            Text("0 keeps unlimited history. Oldest clips are removed first when the limit is exceeded.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text("Max age")
                Spacer()
                TextField("", text: $maxAgeDaysText)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 72)
                    .focused($maxAgeDaysFocused)
                    .onSubmit { commitMaxAgeDaysText() }
                    .onChange(of: maxAgeDaysText) { _, newValue in
                        let filtered = newValue.filter(\.isNumber)
                        if filtered != newValue {
                            maxAgeDaysText = filtered
                        }
                    }
                    .onChange(of: maxAgeDaysFocused) { _, focused in
                        if !focused {
                            commitMaxAgeDaysText()
                        }
                    }
                Text("days")
                    .foregroundStyle(.secondary)
            }
            Text(
                "0 disables age-based cleanup. Index text is capped (~4 KB per clip); full content stays in the vault."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Retention")
        }
    }

    private var hudSection: some View {
        Section {
            Toggle("Show save confirmation", isOn: $hudSettings.hudEnabled)
            Toggle("Play sound on save", isOn: $hudSettings.soundEnabled)

            Picker("Position", selection: $hudSettings.corner) {
                ForEach(HUDCorner.allCases) { corner in
                    Text(corner.displayName).tag(corner)
                }
            }
            .disabled(!hudSettings.hudEnabled)

            HStack(spacing: 6) {
                Text("Duration")
                Spacer()
                Text(String(format: "%.1f s", hudSettings.durationSeconds))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(
                value: $hudSettings.durationSeconds,
                in: HUDSettings.minDuration ... HUDSettings.maxDuration,
                step: 0.1
            )
            .disabled(!hudSettings.hudEnabled)

            Text(
                "⌘-click the confirmation pill to open that clip in the panel. Reduce Motion uses a cross-fade instead of the expand animation."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        } header: {
            Text("Save Confirmation")
        }
    }

    private var exportSection: some View {
        Section {
            Toggle("Download remote images", isOn: $exportSettings.downloadRemoteImages)
                .accessibilityHint(
                    "Fetches HTTP images from captured HTML and saves them locally. Off by default for privacy."
                )
            Text(
                "When enabled, Zinc fetches HTTP(S) images referenced in captured HTML and saves them locally. Off by default for privacy."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityHidden(true)
        } header: {
            Text("Export")
        }
    }

    private var debugSection: some View {
        Section {
            Toggle("Write debug log to disk", isOn: Binding(
                get: { ZincLogger.fileLoggingEnabled },
                set: { ZincLogger.fileLoggingEnabled = $0 }
            ))
            .accessibilityHint("When enabled, logs are written asynchronously with rotation.")
            Text("Off by default. When enabled, logs are written asynchronously with rotation (~1 MB).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        } header: {
            Text("Diagnostics")
        }
    }

    private func commitHoldDurationText() {
        guard let value = Int(holdDurationText) else {
            holdDurationText = "\(settings.maxHoldDurationMs)"
            return
        }
        settings.maxHoldDurationMs = value
        holdDurationText = "\(settings.maxHoldDurationMs)"
    }

    private func commitDoubleTapWindowText() {
        guard let value = Int(doubleTapWindowText) else {
            doubleTapWindowText = "\(settings.doubleTapWindowMs)"
            return
        }
        settings.doubleTapWindowMs = value
        doubleTapWindowText = "\(settings.doubleTapWindowMs)"
    }

    private func commitMaxClipCountText() {
        guard let value = Int(maxClipCountText) else {
            maxClipCountText = "\(retentionSettings.maxClipCount)"
            return
        }
        let previous = retentionSettings.maxClipCount
        retentionSettings.maxClipCount = value
        maxClipCountText = "\(retentionSettings.maxClipCount)"
        if retentionSettings.maxClipCount != previous {
            ClipStore.shared.applyRetentionPolicyFromSettings()
        }
    }

    private func commitMaxAgeDaysText() {
        guard let value = Int(maxAgeDaysText) else {
            maxAgeDaysText = "\(retentionSettings.maxAgeDays)"
            return
        }
        let previous = retentionSettings.maxAgeDays
        retentionSettings.maxAgeDays = value
        maxAgeDaysText = "\(retentionSettings.maxAgeDays)"
        if retentionSettings.maxAgeDays != previous {
            ClipStore.shared.applyRetentionPolicyFromSettings()
        }
    }

    private func addApplication() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Add"
        panel.message = "Choose apps where double-tap capture should be disabled."

        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            guard let bundle = Bundle(url: url),
                  let bundleID = bundle.bundleIdentifier,
                  !bundleID.isEmpty else { continue }
            if bundleID == Bundle.main.bundleIdentifier {
                continue
            }
            settings.addExcludedBundleID(bundleID)
        }
    }
}

private struct HotkeyRecorderButton: View {
    @ObservedObject private var shortcutSettings = ShortcutSettings.shared
    @StateObject private var recorder = HotkeyRecorderModel()

    var body: some View {
        Button(recorder.isRecording ? "Press shortcut…" : shortcutSettings.panelHotKey.displayString) {
            if recorder.isRecording {
                recorder.stopRecording()
            } else {
                recorder.startRecording { keyCode, carbonMods in
                    shortcutSettings.panelHotKey = HotKeyCombination(
                        keyCode: keyCode,
                        carbonModifiers: carbonMods
                    )
                }
            }
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Show clip panel shortcut")
        .accessibilityValue(
            recorder.isRecording
                ? "Recording, press a shortcut"
                : shortcutSettings.panelHotKey.displayString
        )
        .accessibilityHint("Records a new global shortcut for opening the clip panel")
        .onDisappear {
            recorder.stopRecording()
        }
    }
}

@MainActor
private final class HotkeyRecorderModel: ObservableObject {
    @Published private(set) var isRecording = false
    private var monitor: Any?

    func startRecording(onCapture: @escaping (UInt32, UInt32) -> Void) {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let carbonMods = Self.carbonModifiers(from: event.modifierFlags)
            guard carbonMods != 0 else { return event }

            Task { @MainActor in
                onCapture(UInt32(event.keyCode), carbonMods)
                self?.stopRecording()
            }
            return nil
        }
    }

    func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        let mask = flags.intersection(.deviceIndependentFlagsMask)
        var result: UInt32 = 0
        if mask.contains(.control) {
            result |= UInt32(controlKey)
        }
        if mask.contains(.option) {
            result |= UInt32(optionKey)
        }
        if mask.contains(.shift) {
            result |= UInt32(shiftKey)
        }
        if mask.contains(.command) {
            result |= UInt32(cmdKey)
        }
        return result
    }
}

final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()
    private var didCenterOnce = false

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Zinc Settings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 480)
        window.setFrameAutosaveName("ZincSettings")
        window.contentView = NSHostingView(rootView: SettingsView())
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showSettings() {
        NSApp.activate(ignoringOtherApps: true)
        guard let window else { return }
        if !didCenterOnce, !window.setFrameUsingName("ZincSettings") {
            window.center()
        }
        didCenterOnce = true
        window.makeKeyAndOrderFront(nil)
    }
}

extension Notification.Name {
    static let zincShiftFilterSettingsDidChange = Notification.Name("ZincShiftFilterSettingsDidChange")
    static let zincUndoDeleteRequested = Notification.Name("ZincUndoDeleteRequested")
}

import AppKit
import Carbon.HIToolbox
import CoreSpotlight

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let shiftMonitor = ShiftShiftMonitor.shared
    private let hotKeyCenter = HotKeyCenter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        setupMonitors()
        observeVaultHealth()
        // Verify vault writability at launch so a missing/unmounted drive is visible immediately.
        _ = VaultSettings.ensureVaultExists(reportFailure: true)
        updateStatusItemAppearance()
        // Ask for Accessibility after monitors are wired (alert is async, single dialog).
        Permissions.requestAccessibilityIfNeeded()
        // Offer recovery if clips.json was corrupt (quarantined on load).
        ClipIndexRecoveryAlert.presentIfNeeded()
        // Offer launch-at-login once Accessibility is already granted (never silently enable).
        DispatchQueue.main.async {
            LaunchAtLoginController.shared.promptIfAppropriate()
        }
    }

    /// Accessory apps need an explicit main menu for Cmd+Q to work.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "Zinc")
        appMenu.addItem(
            withTitle: "About Zinc",
            action: #selector(showAbout),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Settings…",
            action: #selector(showSettings),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Zinc",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: #selector(undoDeleteFromMenu(_:)), keyEquivalent: "z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func undoDeleteFromMenu(_ sender: Any?) {
        // Prefer the panel’s undo path when it is open so selection restores correctly.
        if ClipPanelController.shared.window?.isVisible == true {
            NotificationCenter.default.post(name: .zincUndoDeleteRequested, object: nil)
            return
        }
        _ = ClipStore.shared.undoLastDelete()
    }

    func applicationWillTerminate(_ notification: Notification) {
        ClipStore.shared.flushPendingSavesSynchronously()
        shiftMonitor.stop()
        hotKeyCenter.unregister()
    }

    private func setupStatusItem() {
        // Create once at launch only. Never recreate from a runloop callback — doing so
        // causes infinite NSStatusBarWindow allocation (port leak) on macOS 26.
        guard statusItem == nil else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "ZincStatusItem"
        item.isVisible = true

        if let button = item.button {
            button.setAccessibilityTitle("Zinc")
        }

        statusItem = item
        rebuildStatusMenu()
        updateStatusItemAppearance()
    }

    private func rebuildStatusMenu() {
        let menu = NSMenu()

        if shiftMonitor.isBlockedByAccessibility {
            let status = NSMenuItem(
                title: "Double-Shift inactive — Accessibility permission needed",
                action: nil,
                keyEquivalent: ""
            )
            status.isEnabled = false
            menu.addItem(status)

            menu.addItem(
                withTitle: "Grant Accessibility Permission…",
                action: #selector(fixAccessibility),
                keyEquivalent: ""
            )
            menu.addItem(.separator())
        }

        let panelItem = menu.addItem(withTitle: "Show Saved Clips", action: #selector(showPanel), keyEquivalent: "")
        applyPanelShortcut(to: panelItem)
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Zinc Folder", action: #selector(openVaultFolder), keyEquivalent: "")
        menu.addItem(withTitle: "Choose Zinc Folder…", action: #selector(chooseVaultFolder), keyEquivalent: "")
        menu.addItem(withTitle: "Reindex from Vault…", action: #selector(reindexFromVault), keyEquivalent: "")
        menu.addItem(withTitle: "Export Archive…", action: #selector(exportArchive), keyEquivalent: "")
        menu.addItem(withTitle: "Import Archive…", action: #selector(importArchive), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Clear All Clips", action: #selector(clearClips), keyEquivalent: "")

        if !shiftMonitor.isBlockedByAccessibility {
            menu.addItem(withTitle: "Open Accessibility Settings", action: #selector(openAccessibility), keyEquivalent: "")
            menu.addItem(.separator())
        }

        menu.addItem(withTitle: "About Zinc", action: #selector(showAbout), keyEquivalent: "")
        menu.addItem(withTitle: "Quit Zinc", action: #selector(quit), keyEquivalent: "q")

        statusItem?.menu = menu
    }

    private func setupMonitors() {
        shiftMonitor.onDoubleShift = { [weak self] in
            self?.updateStatusItemAppearance()
        }
        shiftMonitor.onMonitoringBecameActive = {
            SaveHUD.showMonitorActive()
            // First Accessibility grant — offer launch-at-login with an explicit prompt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                LaunchAtLoginController.shared.promptIfAppropriate()
            }
        }
        shiftMonitor.start()

        hotKeyCenter.onHotKey = {
            ClipPanelController.shared.toggle()
        }
        registerPanelHotKey()

        NotificationCenter.default.addObserver(
            forName: .zincShortcutSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.registerPanelHotKey()
            self?.updatePanelMenuShortcut()
        }

        NotificationCenter.default.addObserver(
            forName: .zincShiftFilterSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.restartShiftMonitor()
        }

        NotificationCenter.default.addObserver(
            forName: .clipsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateStatusItemAppearance()
        }

        NotificationCenter.default.addObserver(
            forName: .zincMonitoringStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildStatusMenu()
            self?.updateStatusItemAppearance()
        }
    }

    private func observeVaultHealth() {
        NotificationCenter.default.addObserver(
            forName: .zincVaultHealthDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateStatusItemAppearance()
        }

        NotificationCenter.default.addObserver(
            forName: .zincChooseVaultFolder,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.chooseVaultFolder()
        }

        NotificationCenter.default.addObserver(
            forName: .zincOpenSettings,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.showSettings()
        }

        NotificationCenter.default.addObserver(
            forName: .zincReindexFromVault,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reindexFromVault()
        }
        NotificationCenter.default.addObserver(
            forName: .zincExportArchive,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.exportArchive()
        }
        NotificationCenter.default.addObserver(
            forName: .zincImportArchive,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.importArchive()
        }

    }

    @objc private func showPanel() {
        ClipPanelController.shared.openPanel()
    }

    @objc private func showAbout(_ sender: Any?) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        let repoURL = URL(string: "https://github.com/Zurmely/zinc")!
        let credits = NSAttributedString(
            string: repoURL.absoluteString,
            attributes: [
                .link: repoURL,
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.linkColor,
            ]
        )

        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: version,
            .version: build,
            .credits: credits,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func showSettings() {
        SettingsWindowController.shared.showSettings()
    }

    @objc private func openVaultFolder() {
        _ = VaultSettings.ensureVaultExists(reportFailure: true)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: VaultSettings.vaultURL.path)
    }

    @objc private func chooseVaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose where Zinc saves Markdown captures."
        panel.directoryURL = VaultSettings.vaultURL

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let oldURL = VaultSettings.vaultURL.standardizedFileURL
        let newURL = url.standardizedFileURL
        guard newURL.path != oldURL.path else { return }

        // Refuse an unwritable destination before prompting to migrate.
        switch VaultSettings.verifyWritable(at: newURL) {
        case .success:
            break
        case .failure(let error):
            ErrorReporter.report(error)
            return
        }

        let alert = NSAlert()
        alert.messageText = "Move existing captures?"
        alert.informativeText = "Zinc can move your Markdown files into the new folder, or leave them where they are. Either way, existing clips stay usable."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Move Captures")
        alert.addButton(withTitle: "Keep in Place")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            VaultMigration.changeVault(to: newURL, migrateFiles: true)
            openVaultFolder()
        case .alertSecondButtonReturn:
            VaultMigration.changeVault(to: newURL, migrateFiles: false)
            openVaultFolder()
        default:
            break
        }
    }


    @objc private func exportArchive() {
        _ = VaultSettings.ensureVaultExists(reportFailure: true)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "Zinc-Export.zip"
        panel.message = "Export your Markdown vault and clip index as a zip archive."
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ClipStore.shared.exportArchive(to: url)
            let done = NSAlert()
            done.messageText = "Export Complete"
            done.informativeText = "Saved archive to \(url.lastPathComponent)."
            done.alertStyle = .informational
            done.addButton(withTitle: "OK")
            done.runModal()
        } catch {
            ErrorReporter.report(.archiveFailed(error))
        }
    }

    @objc private func importArchive() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Import a Zinc archive (vault + clips.json)."
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let confirm = NSAlert()
        confirm.messageText = "Import Archive?"
        confirm.informativeText = "This replaces your current clip index and vault files with the archive contents."
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: "Import")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        do {
            let count = try ClipStore.shared.importArchive(from: url)
            updateStatusItemAppearance()
            let done = NSAlert()
            done.messageText = "Import Complete"
            done.informativeText = "Restored \(count) clip\(count == 1 ? "" : "s") from the archive."
            done.alertStyle = .informational
            done.addButton(withTitle: "OK")
            done.runModal()
        } catch {
            ErrorReporter.report(.archiveFailed(error))
        }
    }

    @objc private func reindexFromVault() {
        let alert = NSAlert()
        alert.messageText = "Reindex from Vault?"
        alert.informativeText = "Zinc will scan your Markdown vault and rebuild the clip index from front matter. Existing index entries are kept when they share an id with a vault file."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Reindex")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            let count = ClipStore.shared.reindexFromVault()
            updateStatusItemAppearance()
            let done = NSAlert()
            done.messageText = count == 1 ? "1 clip indexed" : "\(count) clips indexed"
            done.informativeText = "Clip history was rebuilt from Markdown files in your Zinc folder."
            done.alertStyle = .informational
            done.addButton(withTitle: "OK")
            done.runModal()
        }
    }

    @objc private func clearClips() {
        let alert = NSAlert()
        alert.messageText = "Clear all saved clips?"
        alert.informativeText = "This cannot be undone from Zinc. Exported Markdown files will be moved to the Trash. Index entries will be permanently removed."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Clear All Clips")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            ClipStore.shared.clear()
            updateStatusItemAppearance()
        }
    }

    @objc private func openAccessibility() {
        Permissions.openAccessibilitySettings()
    }

    @objc private func fixAccessibility() {
        Permissions.showAccessibilityAlert()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func registerPanelHotKey() {
        let hotKey = ShortcutSettings.shared.panelHotKey
        let result = hotKeyCenter.register(keyCode: hotKey.keyCode, modifiers: hotKey.carbonModifiers)
        if let message = result.failureMessage {
            showHotKeyRegistrationAlert(message)
        }
    }

    private func restartShiftMonitor() {
        shiftMonitor.stop()
        shiftMonitor.start()
        rebuildStatusMenu()
        updateStatusItemAppearance()
    }

    private func showHotKeyRegistrationAlert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Panel Shortcut Unavailable"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            showSettings()
        }
    }

    private func updatePanelMenuShortcut() {
        guard let menu = statusItem?.menu,
              let item = menu.items.first(where: { $0.action == #selector(showPanel) }) else { return }
        applyPanelShortcut(to: item)
    }

    private func applyPanelShortcut(to item: NSMenuItem) {
        let hotKey = ShortcutSettings.shared.panelHotKey
        item.keyEquivalent = keyEquivalentCharacter(for: hotKey.keyCode)
        item.keyEquivalentModifierMask = hotKey.cocoaModifiers
    }

    private func keyEquivalentCharacter(for keyCode: UInt32) -> String {
        // Carbon ANSI key codes are not contiguous (e.g. 0=0x1D, 9=0x19), so range
        // patterns like `kVK_ANSI_0 ... kVK_ANSI_9` trap with lowerBound > upperBound.
        switch Int(keyCode) {
        case kVK_ANSI_A: return "a"
        case kVK_ANSI_B: return "b"
        case kVK_ANSI_C: return "c"
        case kVK_ANSI_D: return "d"
        case kVK_ANSI_E: return "e"
        case kVK_ANSI_F: return "f"
        case kVK_ANSI_G: return "g"
        case kVK_ANSI_H: return "h"
        case kVK_ANSI_I: return "i"
        case kVK_ANSI_J: return "j"
        case kVK_ANSI_K: return "k"
        case kVK_ANSI_L: return "l"
        case kVK_ANSI_M: return "m"
        case kVK_ANSI_N: return "n"
        case kVK_ANSI_O: return "o"
        case kVK_ANSI_P: return "p"
        case kVK_ANSI_Q: return "q"
        case kVK_ANSI_R: return "r"
        case kVK_ANSI_S: return "s"
        case kVK_ANSI_T: return "t"
        case kVK_ANSI_U: return "u"
        case kVK_ANSI_V: return "v"
        case kVK_ANSI_W: return "w"
        case kVK_ANSI_X: return "x"
        case kVK_ANSI_Y: return "y"
        case kVK_ANSI_Z: return "z"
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
        default:
            return ""
        }
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }

        let blocked = shiftMonitor.isBlockedByAccessibility
        button.image = Self.menuBarImage(blocked: blocked)
        button.image?.isTemplate = true

        if blocked {
            button.toolTip = "Zinc — Double-Shift inactive (Accessibility permission needed)"
            return
        }

        if VaultSettings.lastHealthError != nil {
            button.toolTip = "Zinc — vault unavailable (\(VaultSettings.vaultURL.path))"
            return
        }

        let count = ClipStore.shared.clips.count
        button.toolTip = count == 1 ? "Zinc — 1 clip saved" : "Zinc — \(count) clips saved"
    }

    private static func menuBarImage(blocked: Bool) -> NSImage {
        if blocked,
           let warning = NSImage(
            systemSymbolName: "exclamationmark.triangle",
            accessibilityDescription: "Zinc — Accessibility needed"
           ) {
            warning.isTemplate = true
            return warning
        }

        if let url = Bundle.main.url(forResource: "MenubarIcon", withExtension: "svg"),
           let image = NSImage(contentsOf: url) {
            image.size = NSSize(width: 16, height: 16)
            image.isTemplate = true
            image.accessibilityDescription = "Zinc"
            return image
        }

        let fallback = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "Zinc") ?? NSImage()
        fallback.isTemplate = true
        return fallback
    }
}

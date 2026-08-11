import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let shiftMonitor = ShiftShiftMonitor()
    private let hotKeyCenter = HotKeyCenter()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupStatusItem()
        setupMonitors()
        observeVaultHealth()
        // Verify vault writability at launch so a missing/unmounted drive is visible immediately.
        _ = VaultSettings.ensureVaultExists(reportFailure: true)
        updateStatusTooltip()
        // Ask for Accessibility after monitors are wired (alert is async, single dialog).
        Permissions.requestAccessibilityIfNeeded()
        // Offer recovery if clips.json could not be decoded.
        ClipIndexRecoveryAlert.presentIfNeeded()
    }

    /// Accessory apps need an explicit main menu for Cmd+Q to work.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "Zinc")
        appMenu.addItem(
            withTitle: "About Zinc",
            action: nil,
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
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    func applicationWillTerminate(_ notification: Notification) {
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
            let image = Self.menuBarImage()
            button.image = image
            button.image?.isTemplate = true
            button.setAccessibilityTitle("Zinc")
        }

        let menu = NSMenu()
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
        menu.addItem(withTitle: "Open Accessibility Settings", action: #selector(openAccessibility), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Zinc", action: #selector(quit), keyEquivalent: "q")

        item.menu = menu
        statusItem = item
    }

    private func setupMonitors() {
        shiftMonitor.onDoubleShift = { [weak self] in
            self?.updateStatusTooltip()
        }
        shiftMonitor.onMonitoringBecameActive = {
            SaveHUD.showMonitorActive()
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
            self?.updateStatusTooltip()
        }
    }

    private func observeVaultHealth() {
        NotificationCenter.default.addObserver(
            forName: .zincVaultHealthDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateStatusTooltip()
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

    @objc private func reindexFromVault() {
        let alert = NSAlert()
        alert.messageText = "Reindex from Vault?"
        alert.informativeText = "Zinc will scan your Markdown vault and rebuild the clip index from front matter. Existing index entries are kept when they share an id with a vault file."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Reindex")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            let count = ClipStore.shared.reindexFromVault()
            updateStatusTooltip()
            let done = NSAlert()
            done.messageText = count == 1 ? "1 clip indexed" : "\(count) clips indexed"
            done.informativeText = "Clip history was rebuilt from Markdown files in your Zinc folder."
            done.alertStyle = .informational
            done.addButton(withTitle: "OK")
            done.runModal()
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
            let zincError = (error as? ZincError) ?? .archiveFailed(message: error.localizedDescription)
            ErrorReporter.report(zincError)
        }
    }

    @objc private func importArchive() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose a Zinc export archive to restore."
        panel.prompt = "Import"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let confirm = NSAlert()
        confirm.messageText = "Import archive?"
        confirm.informativeText = "This replaces your current clip index and vault contents with the archive. Existing vault files not in the archive will be removed."
        confirm.alertStyle = .warning
        confirm.addButton(withTitle: "Import")
        confirm.addButton(withTitle: "Cancel")
        guard confirm.runModal() == .alertFirstButtonReturn else { return }

        do {
            let count = try ClipStore.shared.importArchive(from: url)
            updateStatusTooltip()
            let done = NSAlert()
            done.messageText = "Import Complete"
            done.informativeText = count == 1 ? "Restored 1 clip." : "Restored \(count) clips."
            done.alertStyle = .informational
            done.addButton(withTitle: "OK")
            done.runModal()
        } catch {
            let zincError = (error as? ZincError) ?? .archiveFailed(message: error.localizedDescription)
            ErrorReporter.report(zincError)
        }
    }

    @objc private func clearClips() {
        let alert = NSAlert()
        alert.messageText = "Clear all saved clips?"
        alert.informativeText = "This cannot be undone. Exported Markdown files will be moved to the Trash."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")

        if alert.runModal() == .alertFirstButtonReturn {
            ClipStore.shared.clear()
            updateStatusTooltip()
        }
    }

    @objc private func openAccessibility() {
        Permissions.openAccessibilitySettings()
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
        switch Int(keyCode) {
        case kVK_ANSI_A ... kVK_ANSI_Z:
            let scalar = UnicodeScalar(Int(keyCode) - Int(kVK_ANSI_A) + Int(UnicodeScalar("a").value))!
            return String(Character(scalar))
        case kVK_ANSI_0 ... kVK_ANSI_9:
            return String(Int(keyCode) - kVK_ANSI_0)
        default:
            return ""
        }
    }

    private func updateStatusTooltip() {
        if VaultSettings.lastHealthError != nil {
            statusItem?.button?.toolTip = "Zinc — vault unavailable (\(VaultSettings.vaultURL.path))"
            return
        }

        let count = ClipStore.shared.clips.count
        statusItem?.button?.toolTip = count == 1 ? "Zinc — 1 clip saved" : "Zinc — \(count) clips saved"
    }

    private static func menuBarImage() -> NSImage {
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

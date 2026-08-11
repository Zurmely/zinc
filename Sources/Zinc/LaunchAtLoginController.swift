import AppKit
import Foundation
import ServiceManagement

/// Launch-at-login state backed by `SMAppService.mainApp` (system source of truth).
@MainActor
final class LaunchAtLoginController: ObservableObject {
    static let shared = LaunchAtLoginController()

    private enum Keys {
        static let didPrompt = "zinc.launchAtLogin.didPrompt"
    }

    @Published private(set) var status: SMAppService.Status = .notRegistered
    @Published private(set) var isEnabled = false
    @Published private(set) var lastErrorMessage: String?

    private var didPrompt: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.didPrompt) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.didPrompt) }
    }

    private init() {
        refresh()
    }

    func refresh() {
        status = SMAppService.mainApp.status
        isEnabled = status == .enabled
    }

    var requiresApproval: Bool {
        status == .requiresApproval
    }

    /// Enables or disables launch at login. Failures are surfaced to the user.
    func setEnabled(_ enabled: Bool) {
        lastErrorMessage = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
            if enabled && status == .requiresApproval {
                showRequiresApprovalAlert()
            }
        } catch {
            refresh()
            let message = error.localizedDescription
            lastErrorMessage = message
            ZincLogger.info("Launch at login \(enabled ? "register" : "unregister") failed: \(message)")
            showRegistrationFailureAlert(tryingToEnable: enabled, message: message)
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// After Accessibility is available, offer launch-at-login once (explicit prompt, never silent).
    func promptIfAppropriate() {
        guard Permissions.isAccessibilityTrusted else { return }
        refresh()
        if isEnabled {
            didPrompt = true
            return
        }
        guard !didPrompt else { return }
        didPrompt = true

        let alert = NSAlert()
        alert.messageText = "Launch Zinc at Login?"
        alert.informativeText = """
        Zinc needs to be running to catch selections. Turn on Launch at Login so it starts automatically when you log in.
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Enable")
        alert.addButton(withTitle: "Not Now")

        if alert.runModal() == .alertFirstButtonReturn {
            setEnabled(true)
        }
    }

    private func showRegistrationFailureAlert(tryingToEnable: Bool, message: String) {
        let alert = NSAlert()
        alert.messageText = tryingToEnable
            ? "Couldn't Enable Launch at Login"
            : "Couldn't Disable Launch at Login"
        alert.informativeText = """
        \(message)

        You can also manage Zinc under System Settings → General → Login Items & Extensions.
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open Login Items")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            openLoginItemsSettings()
        }
    }

    private func showRequiresApprovalAlert() {
        let alert = NSAlert()
        alert.messageText = "Approval Required"
        alert.informativeText = """
        Zinc is registered as a login item, but macOS needs your approval before it can launch at login.

        Open Login Items and allow Zinc in the background items list.
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Open Login Items")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            openLoginItemsSettings()
        }
    }
}

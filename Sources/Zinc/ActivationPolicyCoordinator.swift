import AppKit

/// Switches between `.accessory` (menubar-only) and `.regular` (Dock icon) at runtime.
enum ActivationPolicyCoordinator {
    private static var claims = 0

    static func acquireRegular() {
        claims += 1
        guard claims == 1 else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func releaseRegular() {
        guard claims > 0 else { return }
        claims -= 1
        guard claims == 0 else { return }
        NSApp.setActivationPolicy(.accessory)
    }
}

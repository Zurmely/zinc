import AppKit
import Foundation

/// Presents recovery options when `clips.json` could not be decoded.
enum ClipIndexRecoveryAlert {
    static func presentIfNeeded(from store: ClipStore = .shared) {
        guard store.pendingRecovery != nil else { return }

        // Defer so launch / menu wiring can finish first (same pattern as Permissions).
        DispatchQueue.main.async {
            present(store: store)
        }
    }

    private static func present(store: ClipStore) {
        let detail = store.pendingRecovery?.message ?? "Unknown error"
        let alert = NSAlert()
        alert.messageText = "Clip History Could Not Be Read"
        alert.informativeText = """
        Zinc could not read your saved clip index (\(detail)).

        Your Markdown vault files are still on disk. You can rebuild the history from the vault, or start with an empty index.
        """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Reindex from Vault")
        alert.addButton(withTitle: "Start Empty")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            let count = store.reindexFromVault()
            NSLog("Zinc: reindexed \(count) clip(s) from vault after corrupt index")
        default:
            store.dismissRecoveryOffer()
            NSLog("Zinc: user dismissed corrupt-index recovery; starting empty")
        }
    }
}

import Foundation

enum ZincError: Error, LocalizedError, Equatable {
    case vaultUnavailable(path: String, message: String)
    case vaultNotWritable(path: String, message: String)
    case exportDirectoryFailed(message: String)
    case archiveFailed(message: String)
    case markdownWriteFailed(message: String)
    case imageWriteFailed(message: String)
    case indexSaveFailed(message: String)
    case indexLoadFailed(message: String)
    case trashFailed(path: String, message: String)

    enum RecoveryAction: Equatable {
        case chooseVaultFolder
        case openSettings
    }

    var errorDescription: String? {
        switch self {
        case let .vaultUnavailable(path, message):
            "Vault unavailable at \(path): \(message)"
        case let .vaultNotWritable(path, message):
            "Vault not writable at \(path): \(message)"
        case let .exportDirectoryFailed(message):
            "Failed to create export directory: \(message)"
        case let .archiveFailed(message):
            message
        case let .markdownWriteFailed(message):
            "Failed to write markdown: \(message)"
        case let .imageWriteFailed(message):
            "Failed to write image: \(message)"
        case let .indexSaveFailed(message):
            "Failed to save clip index: \(message)"
        case let .indexLoadFailed(message):
            "Failed to load clip index: \(message)"
        case let .trashFailed(path, message):
            "Failed to trash \(path): \(message)"
        }
    }

    /// Compact title shown in the failure HUD.
    var hudTitle: String {
        switch self {
        case .vaultUnavailable, .vaultNotWritable:
            "Couldn't save — vault unavailable"
        case .exportDirectoryFailed, .markdownWriteFailed, .imageWriteFailed:
            "Couldn't save — write failed"
        case .indexSaveFailed:
            "Couldn't save — index unavailable"
        case .indexLoadFailed:
            "Couldn't load clips"
        case .trashFailed:
            "Couldn't move to Trash"
        case .archiveFailed:
            "Couldn't complete archive"
        }
    }

    var hudHint: String? {
        switch recoveryAction {
        case .chooseVaultFolder:
            "Cmd+Click to choose folder"
        case .openSettings:
            "Cmd+Click for Settings"
        case nil:
            nil
        }
    }

    var recoveryAction: RecoveryAction? {
        switch self {
        case .vaultUnavailable, .vaultNotWritable, .exportDirectoryFailed,
             .markdownWriteFailed, .imageWriteFailed:
            .chooseVaultFolder
        case .indexSaveFailed, .indexLoadFailed:
            .openSettings
        case .trashFailed:
            .chooseVaultFolder
        case .archiveFailed:
            nil
        }
    }

    static func archiveFailed(_ underlying: Error) -> ZincError {
        .archiveFailed(message: underlying.localizedDescription)
    }

    static func vaultUnavailable(path: String, underlying: Error) -> ZincError {
        .vaultUnavailable(path: path, message: underlying.localizedDescription)
    }

    static func vaultNotWritable(path: String, underlying: Error) -> ZincError {
        .vaultNotWritable(path: path, message: underlying.localizedDescription)
    }

    static func exportDirectoryFailed(_ underlying: Error) -> ZincError {
        .exportDirectoryFailed(message: underlying.localizedDescription)
    }

    static func markdownWriteFailed(_ underlying: Error) -> ZincError {
        .markdownWriteFailed(message: underlying.localizedDescription)
    }

    static func imageWriteFailed(_ underlying: Error) -> ZincError {
        .imageWriteFailed(message: underlying.localizedDescription)
    }

    static func indexSaveFailed(_ underlying: Error) -> ZincError {
        .indexSaveFailed(message: underlying.localizedDescription)
    }

    static func indexLoadFailed(_ underlying: Error) -> ZincError {
        .indexLoadFailed(message: underlying.localizedDescription)
    }

    static func trashFailed(path: String, underlying: Error) -> ZincError {
        .trashFailed(path: path, message: underlying.localizedDescription)
    }
}

extension Notification.Name {
    static let zincVaultHealthDidChange = Notification.Name("ZincVaultHealthDidChange")
    static let zincChooseVaultFolder = Notification.Name("ZincChooseVaultFolder")
    static let zincOpenSettings = Notification.Name("ZincOpenSettings")
    static let zincReindexFromVault = Notification.Name("ZincReindexFromVault")
    static let zincExportArchive = Notification.Name("ZincExportArchive")
    static let zincImportArchive = Notification.Name("ZincImportArchive")
}

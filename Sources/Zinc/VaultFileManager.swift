import Foundation
import ZincCore

/// A vault item moved to Trash, with enough info to put it back.
struct TrashedVaultItem: Equatable {
    let originalURL: URL
    let trashedURL: URL
}

enum VaultFileManager {
    private static let queue = DispatchQueue(label: "com.zurmely.zinc.vault-trash")

    /// Copies every item under `sourceVault` into `destinationVault`, overwriting conflicts.
    static func copyVaultContents(
        from sourceVault: URL,
        to destinationVault: URL,
        fileManager: FileManager = .default
    ) throws {
        try fileManager.createDirectory(at: destinationVault, withIntermediateDirectories: true)
        let contents = try fileManager.contentsOfDirectory(
            at: sourceVault,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for item in contents {
            let destination = destinationVault.appendingPathComponent(item.lastPathComponent)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: item, to: destination)
        }
    }

    /// Removes all non-hidden items inside the vault root (does not delete the root itself).
    static func clearVaultContents(
        at vaultURL: URL,
        fileManager: FileManager = .default
    ) throws {
        guard fileManager.fileExists(atPath: vaultURL.path) else { return }
        let contents = try fileManager.contentsOfDirectory(
            at: vaultURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for item in contents {
            try fileManager.removeItem(at: item)
        }
    }


    static func trashInBackground(markdownPaths: [String]) {
        guard !markdownPaths.isEmpty else { return }
        queue.async {
            _ = trashAndRecord(markdownPaths: markdownPaths)
        }
    }

    /// Moves markdown (+ sibling assets) to Trash and returns restore records.
    @discardableResult
    static func trashAndRecord(markdownPaths: [String]) -> [TrashedVaultItem] {
        let vaultRoot = VaultSettings.vaultURL
        let fileManager = FileManager.default
        var trashed: [TrashedVaultItem] = []

        for path in markdownPaths {
            let markdownURL = VaultPathSafety.resolveMarkdownURL(path, vaultRoot: vaultRoot)
            let storedIsAbsolute = VaultPathSafety.isAbsolutePath(path)

            if storedIsAbsolute {
                // Keep-in-place / legacy absolute paths may live outside the current vault root.
                // Only trash tracked markdown exports (and their sibling assets folder).
                guard markdownURL.pathExtension.lowercased() == "md" else {
                    ErrorReporter.log(
                        .trashFailed(
                            path: path,
                            message: "Refusing to trash non-markdown path"
                        )
                    )
                    continue
                }
            } else {
                guard VaultPathSafety.contains(markdownURL, vaultRoot: vaultRoot) else {
                    ErrorReporter.log(
                        .trashFailed(
                            path: path,
                            message: "Refusing to trash path outside vault"
                        )
                    )
                    continue
                }
            }

            let parentDirectory = markdownURL.deletingLastPathComponent()
            let baseName = markdownURL.deletingPathExtension().lastPathComponent
            let assetsURL = parentDirectory.appendingPathComponent("\(baseName)-assets", isDirectory: true)

            if let item = trashItem(at: assetsURL, fileManager: fileManager) {
                trashed.append(item)
            }
            if let item = trashItem(at: markdownURL, fileManager: fileManager) {
                trashed.append(item)
            }

            if VaultPathSafety.contains(parentDirectory, vaultRoot: vaultRoot) {
                pruneEmptyDirectories(startingAt: parentDirectory, vaultRoot: vaultRoot, fileManager: fileManager)
            }
        }

        return trashed
    }

    static func trash(markdownPaths: [String]) {
        _ = trashAndRecord(markdownPaths: markdownPaths)
    }

    /// Restores previously trashed vault items to their original paths.
    static func restoreFromTrash(_ items: [TrashedVaultItem]) {
        let fileManager = FileManager.default
        // Restore markdown before assets so parent dirs exist; reverse of trash order is fine too.
        for item in items.reversed() {
            restoreItem(item, fileManager: fileManager)
        }
    }

    private static func trashItem(at url: URL, fileManager: FileManager) -> TrashedVaultItem? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        do {
            var resulting: NSURL?
            try fileManager.trashItem(at: url, resultingItemURL: &resulting)
            guard let trashedURL = resulting as URL? else { return nil }
            return TrashedVaultItem(originalURL: url, trashedURL: trashedURL)
        } catch {
            ErrorReporter.report(.trashFailed(path: url.path, underlying: error))
            return nil
        }
    }

    private static func restoreItem(_ item: TrashedVaultItem, fileManager: FileManager) {
        guard fileManager.fileExists(atPath: item.trashedURL.path) else { return }

        let destination = item.originalURL
        let parent = destination.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.moveItem(at: item.trashedURL, to: destination)
        } catch {
            ErrorReporter.report(.trashFailed(path: destination.path, underlying: error))
        }
    }

    private static func pruneEmptyDirectories(
        startingAt directory: URL,
        vaultRoot: URL,
        fileManager: FileManager
    ) {
        var current = directory.standardizedFileURL

        // `contains` rejects the vault root itself, so pruning cannot remove or escape the root.
        while VaultPathSafety.contains(current, vaultRoot: vaultRoot) {
            guard fileManager.fileExists(atPath: current.path) else {
                current = current.deletingLastPathComponent()
                continue
            }

            let contents = (try? fileManager.contentsOfDirectory(atPath: current.path)) ?? ["placeholder"]
            let meaningful = contents.filter { $0 != ".DS_Store" }
            guard meaningful.isEmpty else { break }

            do {
                try fileManager.trashItem(at: current, resultingItemURL: nil)
            } catch {
                ErrorReporter.log(
                    .trashFailed(path: current.path, underlying: error)
                )
                break
            }

            current = current.deletingLastPathComponent()
        }
    }
}

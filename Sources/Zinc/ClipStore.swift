import Foundation
import ZincCore

extension Notification.Name {
    static let clipsDidChange = Notification.Name("ZincClipsDidChange")
}

enum ClipAddResult: Equatable {
    case added(indexSaved: Bool)
    case deduplicated(existingID: UUID)
}

/// Describes a recoverable failure loading `clips.json`.
struct ClipIndexRecoveryOffer: Equatable {
    let preservedCorruptURL: URL
    let backupAvailable: Bool
}

final class ClipStore: ObservableObject {
    static let shared = ClipStore()

    /// Placeholder index text used when the pasteboard has no plain text.
    /// These collide across distinct captures, so they only dedupe against the newest clip.
    private static let nonUniqueIndexTexts: Set<String> = ["[Image]", "[Rich content]"]

    @Published private(set) var clips: [Clip] = []
    @Published private(set) var canUndoDelete = false

    /// Set when the on-disk index could not be decoded. Cleared after the user
    /// recovers (backup / reindex) or dismisses and starts empty.
    private(set) var pendingRecovery: ClipIndexRecoveryOffer?

    private let indexFile: ClipIndexFile
    private let syncSettings = SyncSettings.shared
    private var isApplyingRemoteChanges = false
    private var deleteUndoStack: [ClipDeleteUndoRecord] = []
    private let maxUndoDepth = 20

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let zincDir = appSupport.appendingPathComponent("Zinc", isDirectory: true)
        try? FileManager.default.createDirectory(at: zincDir, withIntermediateDirectories: true)
        indexFile = ClipIndexFile(directoryURL: zincDir)

        load()
        normalizeMarkdownPathsToRelativeIfNeeded()
        configureSync()
    }

    private func invalidatePreviews(ids: Set<UUID>) {
        Task { @MainActor in
            MarkdownPreviewStore.shared.invalidate(ids: ids)
        }
    }

    private func clearPreviews() {
        Task { @MainActor in
            MarkdownPreviewStore.shared.clear()
        }
    }

    private func reloadPreview(for clip: Clip) {
        Task { @MainActor in
            MarkdownPreviewStore.shared.invalidate(ids: [clip.id])
            MarkdownPreviewStore.shared.loadIfNeeded(for: clip)
        }
    }

    /// Inserts a new clip, or bumps an existing duplicate to the top.
    /// Callers must skip vault export when the result is `.deduplicated`.
    @discardableResult
    func add(_ clip: Clip) -> ClipAddResult {
        if let existingIndex = indexOfDuplicate(for: clip.text) {
            var existing = clips.remove(at: existingIndex)
            existing.savedAt = clip.savedAt
            existing.modifiedAt = clip.savedAt
            clips.insert(existing, at: 0)
            clips.sort(by: Clip.displayOrder)
            save()
            ClipSpotlightIndexer.index(existing)
            pushToCloudIfNeeded(save: [existing])
            NotificationCenter.default.post(name: .clipsDidChange, object: nil)
            return .deduplicated(existingID: existing.id)
        }

        clips.insert(clip, at: 0)
        clips.sort(by: Clip.displayOrder)
        let indexSaved = save()
        ClipSpotlightIndexer.index(clip)
        pushToCloudIfNeeded(save: [clip])
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        return .added(indexSaved: indexSaved)
    }

    /// Content-based dedupe across stored clips (not only the newest).
    private func indexOfDuplicate(for text: String) -> Int? {
        if Self.nonUniqueIndexTexts.contains(text) {
            guard let first = clips.first, first.text == text else { return nil }
            return 0
        }
        return clips.firstIndex(where: { $0.text == text })
    }

    func remove(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let paths = clips.filter { ids.contains($0.id) }.compactMap(\.markdownPath)
        let previousCount = clips.count
        clips.removeAll { ids.contains($0.id) }
        guard clips.count < previousCount else { return }
        SystemSounds.playTrash()
        save()
        ClipSpotlightIndexer.delete(ids: ids)
        MarkdownPreviewStore.shared.invalidate(ids: ids)
        pushDeleteUndo(ClipDeleteUndoRecord(clips: removedClips, trashedItems: trashedItems))
        pushToCloudIfNeeded(delete: ids)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        return removedClips.count
    }

    /// Restores the most recent undoable delete. Returns the restored clips, or nil.
    @discardableResult
    func undoLastDelete() -> [Clip]? {
        guard let record = deleteUndoStack.popLast() else { return nil }
        canUndoDelete = !deleteUndoStack.isEmpty

        VaultFileManager.restoreFromTrash(record.trashedItems)

        var byID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        for clip in record.clips {
            byID[clip.id] = clip
        }
        clips = byID.values.sorted { $0.savedAt > $1.savedAt }
        save()

        for clip in record.clips {
            MarkdownPreviewStore.shared.invalidate(ids: [clip.id])
            MarkdownPreviewStore.shared.loadIfNeeded(for: clip)
        }

        pushToCloudIfNeeded(save: record.clips)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        return record.clips
    }

    func clear() {
        guard !clips.isEmpty else { return }
        let ids = Set(clips.map(\.id))
        let paths = clips.compactMap(\.markdownPath)
        clips.removeAll()
        // Clear All is intentionally not undoable from Zinc.
        deleteUndoStack.removeAll()
        canUndoDelete = false
        SystemSounds.playTrash()
        save()
        clearPreviews()
        VaultFileManager.trashInBackground(markdownPaths: paths)
        pushToCloudIfNeeded(delete: ids)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
    }

    private func pushDeleteUndo(_ record: ClipDeleteUndoRecord) {
        deleteUndoStack.append(record)
        if deleteUndoStack.count > maxUndoDepth {
            deleteUndoStack.removeFirst(deleteUndoStack.count - maxUndoDepth)
        }
        canUndoDelete = true
    }

    func setMarkdownPath(_ path: String, for id: UUID) {
        let apply = { [self] in
            guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
            clips[index].markdownPath = path
            save()
            ClipSpotlightIndexer.index(clips[index])
            // Export finishes after the clip is first shown as plain-text fallback —
            // invalidate and reload so the panel picks up the real markdown file.
            reloadPreview(for: clips[index])
            NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        }

        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    func setPinned(_ isPinned: Bool, for id: UUID) {
        let apply = { [self] in
            guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
            guard clips[index].isPinned != isPinned else { return }
            clips[index].isPinned = isPinned
            clips[index].modifiedAt = Date()
            let updated = clips[index]
            clips.sort(by: Clip.displayOrder)
            save()
            MarkdownExporter.shared.updatePinnedFrontMatter(for: updated)
            ClipSpotlightIndexer.index(updated)
            pushToCloudIfNeeded(save: [updated])
            NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        }

        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// Rewrites stored markdown paths after the vault root changes.
    func rewriteMarkdownPathsAfterVaultChange(oldRoot: URL, newRoot: URL, didMigrate: Bool) {
        let apply = { [self] in
            var changed = false
            for index in clips.indices {
                guard let stored = clips[index].markdownPath else { continue }
                let resolved: URL
                if VaultPathSafety.isAbsolutePath(stored) {
                    resolved = URL(fileURLWithPath: stored).standardizedFileURL
                } else {
                    resolved = VaultPathSafety.resolveMarkdownURL(stored, vaultRoot: oldRoot)
                }

                let updated: String
                if didMigrate {
                    if let relative = VaultPathSafety.relativePath(of: resolved, to: oldRoot), !relative.isEmpty {
                        updated = relative
                    } else if let relative = VaultPathSafety.relativePath(of: resolved, to: newRoot), !relative.isEmpty {
                        updated = relative
                    } else {
                        updated = resolved.path
                    }
                } else if VaultPathSafety.contains(resolved, vaultRoot: oldRoot) {
                    updated = resolved.path
                } else if let relative = VaultPathSafety.relativePath(of: resolved, to: newRoot), !relative.isEmpty {
                    updated = relative
                } else {
                    updated = resolved.path
                }

                if clips[index].markdownPath != updated {
                    clips[index].markdownPath = updated
                    changed = true
                }
            }

            guard changed else { return }
            save()
            clearPreviews()
            NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        }

        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// Converts absolute paths under the current vault into portable relative paths.
    private func normalizeMarkdownPathsToRelativeIfNeeded() {
        var changed = false
        let root = VaultSettings.vaultURL
        for index in clips.indices {
            guard let stored = clips[index].markdownPath, VaultPathSafety.isAbsolutePath(stored) else { continue }
            let url = URL(fileURLWithPath: stored)
            guard let relative = VaultPathSafety.relativePath(of: url, to: root), !relative.isEmpty else { continue }
            clips[index].markdownPath = relative
            changed = true
        }
        if changed {
            save()
        }
    }

    func handleSyncEnabledChanged(_ enabled: Bool) {
        Task { @MainActor in
            await ClipSyncCoordinator.shared.setEnabled(enabled, clips: clips)
        }
    }

    private func configureSync() {
        Task { @MainActor in
            ClipSyncCoordinator.shared.configure(store: self)
            if syncSettings.iCloudSyncEnabled {
                await ClipSyncCoordinator.shared.setEnabled(true, clips: clips)
            }
        }
    }

    private func pushToCloudIfNeeded(save: [Clip] = [], delete: Set<UUID> = []) {
        guard syncSettings.iCloudSyncEnabled, !isApplyingRemoteChanges else { return }
        Task { @MainActor in
            await ClipSyncCoordinator.shared.pushLocalChanges(save: save, delete: delete)
        }
    }

    fileprivate func applyRemoteUpserts(_ upserts: [Clip]) {
        guard !upserts.isEmpty else { return }
        isApplyingRemoteChanges = true
        defer { isApplyingRemoteChanges = false }

        var byID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        for upsert in upserts {
            if let existing = byID[upsert.id] {
                if upsert.modifiedAt >= existing.modifiedAt {
                    var merged = upsert
                    merged.markdownPath = existing.markdownPath
                    byID[upsert.id] = merged
                }
            } else {
                byID[upsert.id] = upsert
            }
        }

        clips = byID.values.sorted(by: Clip.displayOrder)
        save()
        ClipSpotlightIndexer.indexMany(upserts)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
    }

    fileprivate func applyRemoteDeletes(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        isApplyingRemoteChanges = true
        defer { isApplyingRemoteChanges = false }

        let paths = clips.filter { ids.contains($0.id) }.compactMap(\.markdownPath)
        let before = clips.count
        clips.removeAll { ids.contains($0.id) }
        guard clips.count < before else { return }

        save()
        invalidatePreviews(ids: ids)
        VaultFileManager.trashInBackground(markdownPaths: paths)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
    }

    /// Restores the rolling backup of the last good index, if available.
    @discardableResult
    func restoreFromBackup() -> Bool {
        guard let restored = indexFile.loadBackup() else { return false }
        clips = restored
        pendingRecovery = nil
        save()
        MarkdownPreviewStore.shared.clear()
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        return true
    }

    /// Rebuilds the index from Markdown files in the vault (merge by id).
    @discardableResult
    func reindexFromVault(vaultURL: URL = VaultSettings.vaultURL) -> Int {
        let vaultClips = VaultReindexer.reindex(vaultURL: vaultURL)
        clips = VaultReindexer.merge(existing: clips, fromVault: vaultClips)
        pendingRecovery = nil
        normalizeMarkdownPathsToRelativeIfNeeded()
        save()
        MarkdownPreviewStore.shared.clear()
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        return clips.count
    }


    func exportArchive(to destinationZIP: URL) throws {
        try VaultArchive.export(
            indexURL: fileURL,
            vaultURL: VaultSettings.vaultURL,
            to: destinationZIP
        )
    }

    @discardableResult
    func importArchive(from zipURL: URL) throws -> Int {
        let imported = try VaultArchive.importArchive(
            from: zipURL,
            indexURL: fileURL,
            vaultURL: VaultSettings.vaultURL
        )
        clips = imported
        _ = save()
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        return imported.count
    }


    /// Clears the recovery offer without restoring — user chose to start empty.
    /// The quarantined corrupt file is left untouched on disk.
    func dismissRecoveryOffer() {
        pendingRecovery = nil
    }

    private func load() {
        switch indexFile.load() {
        case .missing:
            clips = []
        case .loaded(let loaded):
            clips = loaded
        case .corrupt(let preservedURL):
            ErrorReporter.log(
                .indexLoadFailed(
                    message: "Corrupt clip index preserved at \(preservedURL.path)"
                )
            )
            clips = []
            pendingRecovery = ClipIndexRecoveryOffer(
                preservedCorruptURL: preservedURL,
                backupAvailable: indexFile.hasBackup
            )
        }
    }

    @discardableResult
    private func save() -> Bool {
        do {
            try indexFile.save(clips)
            return true
        } catch {
            ErrorReporter.report(.indexSaveFailed(error))
            return false
        }
    }
}

@MainActor
final class ClipSyncCoordinator {
    static let shared = ClipSyncCoordinator()

    private weak var store: ClipStore?
    private let cloudSync = ClipCloudSync.shared

    private init() {}

    func configure(store: ClipStore) {
        self.store = store
        cloudSync.onRemoteUpserts = { [weak store] upserts in
            store?.applyRemoteUpserts(upserts)
        }
        cloudSync.onRemoteDeletes = { [weak store] ids in
            store?.applyRemoteDeletes(ids)
        }
    }

    func setEnabled(_ enabled: Bool, clips: [Clip]) async {
        if enabled {
            await cloudSync.start()
            cloudSync.uploadAll(clips)
            cloudSync.fetchChanges()
        } else {
            cloudSync.stop()
        }
    }

    func pushLocalChanges(save: [Clip], delete: Set<UUID>) async {
        guard SyncSettings.shared.iCloudSyncEnabled else { return }
        for clip in save {
            cloudSync.enqueueSave(clip)
        }
        if !delete.isEmpty {
            cloudSync.enqueueDelete(ids: delete)
        }
    }

    var status: ClipCloudSync.Status {
        cloudSync.status
    }

    var lastSyncedAt: Date? {
        cloudSync.lastSyncedAt
    }
}

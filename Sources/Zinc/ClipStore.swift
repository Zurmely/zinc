import Foundation
import ZincCore

extension Notification.Name {
    static let clipsDidChange = Notification.Name("ZincClipsDidChange")
}

enum ClipAddResult: Equatable {
    case added(indexSaved: Bool)
    case deduplicated(existingID: UUID)
}

/// One undoable delete batch (index entries + trashed vault files).
struct ClipDeleteUndoRecord {
    let clips: [Clip]
    let trashedItems: [TrashedVaultItem]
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
    private var fileURL: URL { indexFile.fileURL }
    private let syncSettings = SyncSettings.shared
    private let retentionSettings = RetentionSettings.shared
    private var isApplyingRemoteChanges = false
    private var deleteUndoStack: [ClipDeleteUndoRecord] = []
    private let maxUndoDepth = 20

    private let saveQueue = DispatchQueue(label: "com.zurmely.zinc.clip-index-save")
    private var pendingSaveSnapshot: [Clip]?
    private var saveWorkItem: DispatchWorkItem?
    private let saveDebounceNanoseconds: UInt64 = 250_000_000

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
            clearPreviews()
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
        let indexed = ClipIndexIO.clipWithBoundedText(clip)

        if let existingIndex = indexOfDuplicate(for: indexed.text) {
            var existing = clips.remove(at: existingIndex)
            existing.savedAt = indexed.savedAt
            existing.modifiedAt = indexed.savedAt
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
        // Persistence is coalesced on a background queue; in-memory index is already updated.
        return .added(indexSaved: true)
    }

    /// Content-based dedupe across stored clips (not only the newest).
    private func indexOfDuplicate(for text: String) -> Int? {
        if Self.nonUniqueIndexTexts.contains(text) {
            guard let first = clips.first, first.text == text else { return nil }
            return 0
        }
        return clips.firstIndex(where: { $0.text == text })
    }

    @discardableResult
    func remove(ids: Set<UUID>) -> Int {
        guard !ids.isEmpty else { return 0 }
        let removedClips = clips.filter { ids.contains($0.id) }
        guard !removedClips.isEmpty else { return 0 }

        let paths = removedClips.compactMap(\.markdownPath)
        let trashedItems = VaultFileManager.trashAndRecord(markdownPaths: paths)

        clips.removeAll { ids.contains($0.id) }
        SystemSounds.playTrash()
        save()
        ClipSpotlightIndexer.delete(ids: ids)
        invalidatePreviews(ids: ids)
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
            reloadPreview(for: clip)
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
            scheduleSave()
        }
    }

    /// Re-apply retention after Settings changes (count / age).
    func applyRetentionPolicyFromSettings() {
        let apply = { [self] in
            let changed = applyRetentionInPlace(pushDeletesToCloud: true)
            guard changed else { return }
            scheduleSave()
            NotificationCenter.default.post(name: .clipsDidChange, object: nil)
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// Best-effort plain text for pasteboard copy. Prefers vault body when index text is truncated.
    func plainTextForCopy(_ clip: Clip) -> String {
        if clip.text.count >= ClipIndexIO.maxIndexTextCount,
           let path = clip.markdownPath {
            let fileURL = VaultSettings.resolveMarkdownURL(path)
            if let contents = try? String(contentsOf: fileURL, encoding: .utf8) {
                return Self.markdownBody(from: contents)
            }
        }
        return clip.text
    }

    func flushPendingSavesSynchronously() {
        saveQueue.sync {
            saveWorkItem?.cancel()
            saveWorkItem = nil
            if let snapshot = pendingSaveSnapshot {
                pendingSaveSnapshot = nil
                persist(snapshot)
            }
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
            let bounded = ClipIndexIO.clipWithBoundedText(upsert)
            if let existing = byID[bounded.id] {
                if bounded.modifiedAt >= existing.modifiedAt {
                    var merged = bounded
                    merged.markdownPath = existing.markdownPath
                    byID[bounded.id] = merged
                }
            } else {
                byID[bounded.id] = bounded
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
        clearPreviews()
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
        clearPreviews()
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

    private func applyRetentionAndSave(pushDeletesToCloud: Bool) {
        _ = applyRetentionInPlace(pushDeletesToCloud: pushDeletesToCloud)
        scheduleSave()
    }

    @discardableResult
    private func applyRetentionInPlace(pushDeletesToCloud: Bool) -> Bool {
        let before = clips
        let after = ClipIndexIO.applyingRetention(
            before,
            maxCount: retentionSettings.maxClipCount,
            maxAgeDays: retentionSettings.maxAgeDays
        )
        guard after.count < before.count else { return false }

        let keptIDs = Set(after.map(\.id))
        let removed = before.filter { !keptIDs.contains($0.id) }
        clips = after

        let removedIDs = Set(removed.map(\.id))
        let paths = removed.compactMap(\.markdownPath)
        invalidatePreviews(ids: removedIDs)
        VaultFileManager.trashInBackground(markdownPaths: paths)
        if pushDeletesToCloud {
            pushToCloudIfNeeded(delete: removedIDs)
        }
        return true
    }

    @discardableResult
    private func save() -> Bool {
        scheduleSave()
        return true
    }

    private func scheduleSave() {
        let snapshot = clips.map(ClipIndexIO.clipWithBoundedText)
        saveQueue.async { [weak self] in
            guard let self else { return }
            self.pendingSaveSnapshot = snapshot
            self.saveWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                guard let pending = self.pendingSaveSnapshot else { return }
                self.pendingSaveSnapshot = nil
                self.saveWorkItem = nil
                self.persist(pending)
            }
            self.saveWorkItem = work
            self.saveQueue.asyncAfter(
                deadline: .now() + .nanoseconds(Int(self.saveDebounceNanoseconds)),
                execute: work
            )
        }
    }

    private func persist(_ clipsToWrite: [Clip]) {
        do {
            try indexFile.save(clipsToWrite)
        } catch {
            DispatchQueue.main.async {
                ErrorReporter.report(.indexSaveFailed(error))
            }
        }
    }

    private static func markdownBody(from contents: String) -> String {
        let lines = contents.components(separatedBy: .newlines)
        guard lines.first == "---" else {
            return contents.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var index = 1
        while index < lines.count, lines[index] != "---" {
            index += 1
        }
        let bodyStart = index + 1
        guard bodyStart < lines.count else { return "" }
        return lines[bodyStart...]
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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

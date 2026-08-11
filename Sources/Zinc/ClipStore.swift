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

final class ClipStore: ObservableObject {
    static let shared = ClipStore()

    /// Placeholder index text used when the pasteboard has no plain text.
    /// These collide across distinct captures, so they only dedupe against the newest clip.
    private static let nonUniqueIndexTexts: Set<String> = ["[Image]", "[Rich content]"]

    @Published private(set) var clips: [Clip] = []
    @Published private(set) var canUndoDelete = false

    private let fileURL: URL
    private let syncSettings = SyncSettings.shared
    private var isApplyingRemoteChanges = false
    private var deleteUndoStack: [ClipDeleteUndoRecord] = []
    private let maxUndoDepth = 20

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let zincDir = appSupport.appendingPathComponent("Zinc", isDirectory: true)
        try? FileManager.default.createDirectory(at: zincDir, withIntermediateDirectories: true)
        fileURL = zincDir.appendingPathComponent("clips.json")

        load()
        normalizeMarkdownPathsToRelativeIfNeeded()
        configureSync()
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
            save()
            pushToCloudIfNeeded(save: [existing])
            NotificationCenter.default.post(name: .clipsDidChange, object: nil)
            return .deduplicated(existingID: existing.id)
        }

        clips.insert(clip, at: 0)
        let indexSaved = save()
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

    /// Removes clips and records an undo entry (index + vault files when possible).
    @discardableResult
    func remove(ids: Set<UUID>) -> Int {
        guard !ids.isEmpty else { return 0 }
        let removedClips = clips.filter { ids.contains($0.id) }
        guard !removedClips.isEmpty else { return 0 }

        let paths = removedClips.compactMap(\.markdownPath)
        // Trash synchronously so undo can put files back immediately.
        let trashedItems = VaultFileManager.trashAndRecord(markdownPaths: paths)

        clips.removeAll { ids.contains($0.id) }
        SystemSounds.playTrash()
        save()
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
        MarkdownPreviewStore.shared.clear()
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
            // Export finishes after the clip is first shown as plain-text fallback —
            // invalidate and reload so the panel picks up the real markdown file.
            MarkdownPreviewStore.shared.invalidate(ids: [id])
            MarkdownPreviewStore.shared.loadIfNeeded(for: clips[index])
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
            MarkdownPreviewStore.shared.clear()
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

        clips = byID.values.sorted { $0.savedAt > $1.savedAt }
        save()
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
        MarkdownPreviewStore.shared.invalidate(ids: ids)
        VaultFileManager.trashInBackground(markdownPaths: paths)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            clips = try ClipCodec.decode(data)
        } catch {
            ErrorReporter.report(.indexLoadFailed(error), presentHUD: false)
            clips = []
        }
    }

    @discardableResult
    private func save() -> Bool {
        do {
            let data = try ClipCodec.encode(clips)
            let tempURL = fileURL.appendingPathExtension("tmp")
            try data.write(to: tempURL, options: .atomic)
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
            try FileManager.default.moveItem(at: tempURL, to: fileURL)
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

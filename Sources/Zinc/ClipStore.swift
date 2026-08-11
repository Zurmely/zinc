import Foundation
import ZincCore

extension Notification.Name {
    static let clipsDidChange = Notification.Name("ZincClipsDidChange")
}

enum ClipAddResult: Equatable {
    case added(indexSaved: Bool)
    case deduplicated(existingID: UUID)
}

final class ClipStore: ObservableObject {
    static let shared = ClipStore()

    /// Placeholder index text used when the pasteboard has no plain text.
    /// These collide across distinct captures, so they only dedupe against the newest clip.
    private static let nonUniqueIndexTexts: Set<String> = ["[Image]", "[Rich content]"]

    @Published private(set) var clips: [Clip] = []

    private let fileURL: URL
    private let syncSettings = SyncSettings.shared
    private let retentionSettings = RetentionSettings.shared
    private var isApplyingRemoteChanges = false

    private let saveQueue = DispatchQueue(label: "com.zurmely.zinc.clip-index-save")
    private var pendingSaveSnapshot: [Clip]?
    private var saveWorkItem: DispatchWorkItem?
    private let saveDebounceNanoseconds: UInt64 = 250_000_000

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
        let indexed = ClipIndexIO.clipWithBoundedText(clip)

        if let existingIndex = indexOfDuplicate(for: indexed.text) {
            var existing = clips.remove(at: existingIndex)
            existing.savedAt = indexed.savedAt
            existing.modifiedAt = indexed.savedAt
            clips.insert(existing, at: 0)
            applyRetentionAndSave(pushDeletesToCloud: true)
            pushToCloudIfNeeded(save: [existing])
            NotificationCenter.default.post(name: .clipsDidChange, object: nil)
            return .deduplicated(existingID: existing.id)
        }

        clips.insert(indexed, at: 0)
        applyRetentionAndSave(pushDeletesToCloud: true)
        pushToCloudIfNeeded(save: [indexed])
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

    func remove(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let paths = clips.filter { ids.contains($0.id) }.compactMap(\.markdownPath)
        let removed = clips.count
        clips.removeAll { ids.contains($0.id) }
        guard clips.count < removed else { return }
        SystemSounds.playTrash()
        scheduleSave()
        MarkdownPreviewStore.shared.invalidate(ids: ids)
        VaultFileManager.trashInBackground(markdownPaths: paths)
        pushToCloudIfNeeded(delete: ids)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
    }

    func clear() {
        guard !clips.isEmpty else { return }
        let ids = Set(clips.map(\.id))
        let paths = clips.compactMap(\.markdownPath)
        clips.removeAll()
        SystemSounds.playTrash()
        scheduleSave()
        MarkdownPreviewStore.shared.clear()
        VaultFileManager.trashInBackground(markdownPaths: paths)
        pushToCloudIfNeeded(delete: ids)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
    }

    func setMarkdownPath(_ path: String, for id: UUID) {
        let apply = { [self] in
            guard let index = clips.firstIndex(where: { $0.id == id }) else { return }
            clips[index].markdownPath = path
            scheduleSave()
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
            scheduleSave()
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

        clips = byID.values.sorted { $0.savedAt > $1.savedAt }
        applyRetentionAndSave(pushDeletesToCloud: false)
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

        scheduleSave()
        MarkdownPreviewStore.shared.invalidate(ids: ids)
        VaultFileManager.trashInBackground(markdownPaths: paths)
        NotificationCenter.default.post(name: .clipsDidChange, object: nil)
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            clips = try ClipCodec.decode(data).map(ClipIndexIO.clipWithBoundedText)
            _ = applyRetentionInPlace(pushDeletesToCloud: false)
        } catch {
            ErrorReporter.report(.indexLoadFailed(error), presentHUD: false)
            clips = []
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
        MarkdownPreviewStore.shared.invalidate(ids: removedIDs)
        VaultFileManager.trashInBackground(markdownPaths: paths)
        if pushDeletesToCloud {
            pushToCloudIfNeeded(delete: removedIDs)
        }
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
            let data = try ClipCodec.encode(clipsToWrite)
            try ClipIndexIO.writeAtomically(data, to: fileURL)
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

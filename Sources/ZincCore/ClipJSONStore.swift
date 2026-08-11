import Foundation

public final class ClipJSONStore: ObservableObject {
    @Published public private(set) var clips: [Clip] = []

    private let indexFile: ClipIndexFile

    public init(filename: String = "clips.json", subdirectory: String = "Zinc") {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = appSupport.appendingPathComponent(subdirectory, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        indexFile = ClipIndexFile(directoryURL: directory, filename: filename)
        load()
    }

    public func replaceAll(_ clips: [Clip]) {
        self.clips = clips
        save()
    }

    public func applyRemoteUpserts(_ upserts: [Clip]) {
        guard !upserts.isEmpty else { return }

        var byID = Dictionary(uniqueKeysWithValues: clips.map { ($0.id, $0) })
        for upsert in upserts {
            if let existing = byID[upsert.id] {
                if upsert.modifiedAt >= existing.modifiedAt {
                    byID[upsert.id] = merge(existing: existing, remote: upsert)
                }
            } else {
                byID[upsert.id] = upsert
            }
        }

        clips = byID.values.sorted { $0.savedAt > $1.savedAt }
        save()
    }

    public func applyRemoteDeletes(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let before = clips.count
        clips.removeAll { ids.contains($0.id) }
        guard clips.count < before else { return }
        save()
    }

    public func remove(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let before = clips.count
        clips.removeAll { ids.contains($0.id) }
        guard clips.count < before else { return }
        save()
    }

    private func merge(existing: Clip, remote: Clip) -> Clip {
        var merged = remote
        if let markdownPath = existing.markdownPath {
            merged.markdownPath = markdownPath
        }
        return merged
    }

    private func load() {
        switch indexFile.load() {
        case .missing:
            break
        case .loaded(let loaded):
            clips = loaded
        case .corrupt(let preservedURL):
            NSLog("Zinc: failed to load clips cache; preserved corrupt index at \(preservedURL.path)")
            clips = []
        }
    }

    private func save() {
        do {
            try indexFile.save(clips)
        } catch {
            NSLog("Zinc: failed to save clips cache: \(error)")
        }
    }
}

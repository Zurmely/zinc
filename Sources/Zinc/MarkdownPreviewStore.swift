import Foundation
import ZincCore

@MainActor
final class MarkdownPreviewStore: ObservableObject {
    static let shared = MarkdownPreviewStore()

    static let maxCachedDocuments = 100

    /// Bounded LRU of parsed preview documents. Single source of truth for UI.
    @Published private(set) var documents: [UUID: MarkdownDocument] = [:]
    @Published private(set) var pendingExportIDs: Set<UUID> = []

    private let queue = DispatchQueue(label: "com.zurmely.zinc.preview-load", qos: .userInitiated)
    private var loadGeneration: [UUID: Int] = [:]
    /// Most-recently used at the end.
    private var lruOrder: [UUID] = []

    private init() {}

    /// Pure lookup: returns a cached document or an uncached fallback.
    /// Does not mutate published state or schedule loads.
    func document(for clip: Clip) -> MarkdownDocument {
        if let cached = documents[clip.id] {
            return cached
        }
        return MarkdownDocument.fallback(from: clip.text)
    }

    func loadIfNeeded(for clip: Clip) {
        let clipID = clip.id
        // Prefer the store's current clip so we see markdownPath after export.
        let latest = ClipStore.shared.clips.first(where: { $0.id == clipID }) ?? clip
        let generation = nextGeneration(for: clipID)

        let markdownPath = latest.markdownPath
        let fallbackText = latest.text

        queue.async { [weak self] in
            let document: MarkdownDocument

            if let path = markdownPath {
                let fileURL = VaultSettings.resolveMarkdownURL(path)
                if FileManager.default.fileExists(atPath: fileURL.path),
                   let contents = try? String(contentsOf: fileURL, encoding: .utf8)
                {
                    document = MarkdownDocument.parse(fileContents: contents)
                } else {
                    document = MarkdownDocument.fallback(from: fallbackText)
                }
            } else {
                document = MarkdownDocument.fallback(from: fallbackText)
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                guard loadGeneration[clipID] == generation else { return }
                insertDocument(document, for: clipID)
            }
        }
    }

    func markExportPending(_ clipID: UUID) {
        pendingExportIDs.insert(clipID)
    }

    func markExportComplete(_ clipID: UUID) {
        pendingExportIDs.remove(clipID)
        invalidate(ids: [clipID])
    }

    func isExportPending(_ clipID: UUID) -> Bool {
        pendingExportIDs.contains(clipID)
    }

    func invalidate(ids: Set<UUID>) {
        for id in ids {
            documents.removeValue(forKey: id)
            lruOrder.removeAll { $0 == id }
            // Removing the generation entry cancels in-flight loads
            // (`loadGeneration[id] == generation` fails) and prunes the map.
            loadGeneration.removeValue(forKey: id)
        }
    }

    func clear() {
        documents.removeAll()
        lruOrder.removeAll()
        loadGeneration.removeAll()
    }

    private func insertDocument(_ document: MarkdownDocument, for id: UUID) {
        documents[id] = document
        touchLRU(id)
        evictIfNeeded()
    }

    private func touchLRU(_ id: UUID) {
        lruOrder.removeAll { $0 == id }
        lruOrder.append(id)
    }

    private func evictIfNeeded() {
        while lruOrder.count > Self.maxCachedDocuments {
            let evicted = lruOrder.removeFirst()
            documents.removeValue(forKey: evicted)
            loadGeneration.removeValue(forKey: evicted)
        }
    }

    private func nextGeneration(for id: UUID) -> Int {
        let value = (loadGeneration[id] ?? 0) + 1
        loadGeneration[id] = value
        return value
    }
}

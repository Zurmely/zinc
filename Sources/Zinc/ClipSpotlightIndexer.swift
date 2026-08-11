import CoreSpotlight
import Foundation
import UniformTypeIdentifiers
import ZincCore

/// Indexes clips in Core Spotlight so system search can open `zinc://clip/<uuid>`.
enum ClipSpotlightIndexer {
    static let domainIdentifier = "com.zurmely.zinc.clips"

    /// Concealed pasteboard content is refused at capture (`PasteboardPrivacy`).
    /// Password-manager / built-in exclusions are never indexed even if present in the store.
    static func shouldIndex(_ clip: Clip) -> Bool {
        !CaptureExclusions.shouldRefuseCapture(bundleID: clip.bundleID)
    }

    static func index(_ clip: Clip) {
        guard shouldIndex(clip) else {
            delete(ids: [clip.id])
            return
        }

        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = clip.contextLabel
        attributes.displayName = clip.contextLabel
        attributes.contentDescription = clip.preview
        attributes.textContent = clip.text
        attributes.keywords = [clip.appName, "zinc", "clip"].filter { !$0.isEmpty }
        attributes.contentURL = ZincDeepLink.clipURL(id: clip.id)
        if let pageURL = clip.pageURL, !pageURL.isEmpty {
            attributes.keywords = (attributes.keywords ?? []) + [pageURL]
        }

        let item = CSSearchableItem(
            uniqueIdentifier: clip.id.uuidString,
            domainIdentifier: domainIdentifier,
            attributeSet: attributes
        )
        item.expirationDate = .distantFuture

        CSSearchableIndex.default().indexSearchableItems([item]) { error in
            if let error {
                ZincLogger.info("Spotlight index failed for \(clip.id): \(error.localizedDescription)")
            }
        }
    }

    static func indexMany(_ clips: [Clip]) {
        let indexable = clips.filter(shouldIndex)
        let excludedIDs = clips.filter { !shouldIndex($0) }.map(\.id)
        if !excludedIDs.isEmpty {
            delete(ids: Set(excludedIDs))
        }
        guard !indexable.isEmpty else { return }

        let items = indexable.map { clip -> CSSearchableItem in
            let attributes = CSSearchableItemAttributeSet(contentType: .text)
            attributes.title = clip.contextLabel
            attributes.displayName = clip.contextLabel
            attributes.contentDescription = clip.preview
            attributes.textContent = clip.text
            attributes.keywords = [clip.appName, "zinc", "clip"].filter { !$0.isEmpty }
            attributes.contentURL = ZincDeepLink.clipURL(id: clip.id)
            if let pageURL = clip.pageURL, !pageURL.isEmpty {
                attributes.keywords = (attributes.keywords ?? []) + [pageURL]
            }
            let item = CSSearchableItem(
                uniqueIdentifier: clip.id.uuidString,
                domainIdentifier: domainIdentifier,
                attributeSet: attributes
            )
            item.expirationDate = .distantFuture
            return item
        }

        CSSearchableIndex.default().indexSearchableItems(items) { error in
            if let error {
                ZincLogger.info("Spotlight bulk index failed: \(error.localizedDescription)")
            }
        }
    }

    static func delete(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let identifiers = ids.map(\.uuidString)
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: identifiers) { error in
            if let error {
                ZincLogger.info("Spotlight delete failed: \(error.localizedDescription)")
            }
        }
    }

    static func deleteAll() {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domainIdentifier]) { error in
            if let error {
                ZincLogger.info("Spotlight domain delete failed: \(error.localizedDescription)")
            }
        }
    }

    /// Replaces the domain index with the current clip list (skips excluded sources).
    static func reindexAll(_ clips: [Clip]) {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domainIdentifier]) { error in
            if let error {
                ZincLogger.info("Spotlight reindex clear failed: \(error.localizedDescription)")
            }
            indexMany(clips)
        }
    }
}

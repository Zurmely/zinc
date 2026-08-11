import Foundation

public enum ClipSearch {
    /// Trims whitespace; does not allocate a lowercased copy.
    public static func normalizedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Case- and diacritic-insensitive match via `localizedStandardContains`.
    public static func matches(_ clip: Clip, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        if clip.text.localizedStandardContains(query) {
            return true
        }
        if clip.appName.localizedStandardContains(query) {
            return true
        }
        if let pageTitle = clip.pageTitle, pageTitle.localizedStandardContains(query) {
            return true
        }
        if let pageURL = clip.pageURL, pageURL.localizedStandardContains(query) {
            return true
        }
        return false
    }

    public static func filter(_ clips: [Clip], query: String) -> [Clip] {
        let normalized = normalizedQuery(query)
        guard !normalized.isEmpty else { return clips }
        return clips.filter { matches($0, query: normalized) }
    }
}

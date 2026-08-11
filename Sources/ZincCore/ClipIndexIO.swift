import Foundation

/// Bounded-index helpers for `clips.json`: text caps, retention, and atomic writes.
public enum ClipIndexIO {
    /// Soft cap for per-clip text stored in the JSON index (~4 KB of UTF-16 units).
    /// Full content remains in the vault markdown file.
    public static let maxIndexTextCount = 4_096

    public static func boundedText(_ text: String) -> String {
        guard text.count > maxIndexTextCount else { return text }
        let end = text.index(text.startIndex, offsetBy: maxIndexTextCount)
        return String(text[..<end])
    }

    public static func clipWithBoundedText(_ clip: Clip) -> Clip {
        let bounded = boundedText(clip.text)
        guard bounded != clip.text else { return clip }
        return Clip(
            id: clip.id,
            text: bounded,
            savedAt: clip.savedAt,
            modifiedAt: clip.modifiedAt,
            appName: clip.appName,
            bundleID: clip.bundleID,
            pageURL: clip.pageURL,
            pageTitle: clip.pageTitle,
            markdownPath: clip.markdownPath
        )
    }

    /// Newest-first clips trimmed by optional max age and/or max count.
    /// `maxCount` / `maxAgeDays` of `0` mean unlimited.
    public static func applyingRetention(
        _ clips: [Clip],
        maxCount: Int,
        maxAgeDays: Int,
        now: Date = Date()
    ) -> [Clip] {
        var result = clips
        if maxAgeDays > 0 {
            let cutoff = Calendar.current.date(byAdding: .day, value: -maxAgeDays, to: now) ?? now
            result = result.filter { $0.savedAt >= cutoff }
        }
        if maxCount > 0, result.count > maxCount {
            result = Array(result.prefix(maxCount))
        }
        return result
    }

    /// Atomically replace `fileURL` using a temporary file + `FileManager.replaceItemAt`.
    public static func writeAtomically(_ data: Data, to fileURL: URL) throws {
        let directory = fileURL.deletingLastPathComponent()
        let tempURL = directory.appendingPathComponent(
            ".\(fileURL.lastPathComponent).\(UUID().uuidString).tmp"
        )
        try data.write(to: tempURL, options: .atomic)

        if FileManager.default.fileExists(atPath: fileURL.path) {
            _ = try FileManager.default.replaceItemAt(fileURL, withItemAt: tempURL)
        } else {
            try FileManager.default.moveItem(at: tempURL, to: fileURL)
        }
    }
}

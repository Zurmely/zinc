import AppKit
import Foundation
import UniformTypeIdentifiers
import ZincCore

/// How selected clips are written to the pasteboard.
enum ClipCopyFormat {
    /// Prefer the exported Markdown file body; include image bytes for image clips.
    case markdown
    /// Prefer the plain-text index snapshot (never placeholder strings).
    case plainText
}

/// Builds pasteboard payloads from saved clips without ever copying `[Image]` / `[Rich content]`.
enum ClipCopy {
    static let placeholderTexts: Set<String> = ["[Image]", "[Rich content]"]

    /// Resolves the string flavor for a single clip.
    static func text(for clip: Clip, format: ClipCopyFormat) -> String {
        switch format {
        case .markdown:
            if let body = exportedMarkdownBody(for: clip), !body.isEmpty {
                return body
            }
            return usableIndexText(for: clip)
        case .plainText:
            let plain = usableIndexText(for: clip)
            if !plain.isEmpty {
                return plain
            }
            // Last resort: exported body is better than a placeholder or silence for rich clips.
            return exportedMarkdownBody(for: clip) ?? ""
        }
    }

    /// Joins multiple clip texts with a blank line so Markdown blocks stay distinct.
    static func joinedText(for clips: [Clip], format: ClipCopyFormat) -> String {
        clips
            .map { text(for: $0, format: format) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// First on-disk image referenced by the clip's Markdown export, if any.
    static func firstImage(for clip: Clip) -> (data: Data, type: NSPasteboard.PasteboardType)? {
        guard let path = clip.markdownPath else { return nil }
        let markdownURL = VaultSettings.resolveMarkdownURL(path)
        guard FileManager.default.fileExists(atPath: markdownURL.path),
              let contents = try? String(contentsOf: markdownURL, encoding: .utf8)
        else {
            return nil
        }

        let document = MarkdownDocument.parse(fileContents: contents)
        guard let relative = document.firstImagePath else { return nil }

        let baseURL = markdownURL.deletingLastPathComponent().standardizedFileURL
        let imageURL = baseURL.appendingPathComponent(relative).standardizedFileURL
        // Reject `../` escapes out of the clip's export directory.
        let basePath = baseURL.path.hasSuffix("/") ? baseURL.path : baseURL.path + "/"
        guard imageURL.path.hasPrefix(basePath) else { return nil }

        guard let data = try? Data(contentsOf: imageURL), !data.isEmpty else { return nil }
        let ext = imageURL.pathExtension.lowercased()
        return (data, pasteboardType(forExtension: ext, data: data))
    }

    /// Writes the best available flavors for the given clips, then returns whether anything was written.
    @discardableResult
    static func writeToPasteboard(_ clips: [Clip], format: ClipCopyFormat) -> Bool {
        guard !clips.isEmpty else { return false }

        let stringPayload = joinedText(for: clips, format: format)
        let imagePayload = clips.count == 1 ? firstImage(for: clips[0]) : nil

        // Never put placeholder-only strings on the clipboard.
        let safeString: String? = {
            guard !stringPayload.isEmpty else { return nil }
            if Self.placeholderTexts.contains(stringPayload) {
                return nil
            }
            return stringPayload
        }()

        guard safeString != nil || imagePayload != nil else { return false }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        if let imagePayload {
            pasteboard.setData(imagePayload.data, forType: imagePayload.type)
        }
        if let safeString {
            pasteboard.setString(safeString, forType: .string)
        }

        return true
    }

    // MARK: - Internals

    static func usableIndexText(for clip: Clip) -> String {
        let trimmed = clip.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || placeholderTexts.contains(trimmed) {
            return ""
        }
        return trimmed
    }

    static func exportedMarkdownBody(for clip: Clip) -> String? {
        guard let path = clip.markdownPath else { return nil }
        let fileURL = VaultSettings.resolveMarkdownURL(path)
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let contents = try? String(contentsOf: fileURL, encoding: .utf8)
        else {
            return nil
        }
        let body = MarkdownDocument.body(from: contents)
        return body.isEmpty ? nil : body
    }

    private static func pasteboardType(forExtension ext: String, data: Data) -> NSPasteboard.PasteboardType {
        switch ext {
        case "png":
            return .png
        case "jpg", "jpeg":
            return NSPasteboard.PasteboardType(UTType.jpeg.identifier)
        case "gif":
            return NSPasteboard.PasteboardType(UTType.gif.identifier)
        case "heic":
            return NSPasteboard.PasteboardType(UTType.heic.identifier)
        case "tif", "tiff":
            return .tiff
        case "webp":
            return NSPasteboard.PasteboardType(UTType.webP.identifier)
        default:
            if let detected = RichSelection.detectedImageExtension(for: data) {
                return pasteboardType(forExtension: detected, data: data)
            }
            return .png
        }
    }
}

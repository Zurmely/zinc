import Foundation

enum HTMLToMarkdown {
    struct ImageReference {
        let originalSource: String
        let markdownSource: String
    }

    /// Rendering state threaded through conversion so nested structure and escaping
    /// are decided in context instead of via post-hoc string surgery.
    private struct RenderContext {
        var listDepth: Int = 0
        var insideListItem: Bool = false
        var escape: EscapeContext = .text
        /// When true, the leading checkbox `<input>` in a list item has already been
        /// consumed as a task-list marker and should be skipped.
        var skipLeadingCheckbox: Bool = false

        enum EscapeContext {
            /// Body prose: escape characters that would start Markdown constructs.
            case text
            /// Headings: avoid littering with unnecessary backslashes.
            case heading
            /// Link label text: escape `]` so it cannot close the label early.
            case linkText
            /// Code / pre: leave content untouched aside from NBSP normalization.
            case code
        }
    }

    static func convert(_ html: String) -> (markdown: String, imageReferences: [ImageReference]) {
        // Parse from a Unicode string — never via UTF-8 Data. XMLDocument(data:) with a
        // `<meta charset="utf-8">` (common from Chrome/Cursor) double-encodes and produces
        // mojibake like "Â" (from NBSP) and "â€™" (from curly quotes).
        let normalized = extractHTMLDocument(html)
        let options: XMLDocument.Options = [.documentTidyHTML]
        guard let document = try? XMLDocument(xmlString: normalized, options: options),
              let root = document.rootElement()
        else {
            return (html, [])
        }

        var imageReferences: [ImageReference] = []
        let body = root.elements(forName: "body").first ?? root
        var markdown = convertChildren(of: body, context: RenderContext(), imageReferences: &imageReferences)
        markdown = collapseBlankLines(markdown)
        return (markdown.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines), imageReferences)
    }

    /// Strips CF_HTML clipboard headers (`Version:0.9` / StartHTML / …) when present.
    private static func extractHTMLDocument(_ raw: String) -> String {
        guard raw.hasPrefix("Version:") else { return raw }

        let utf8 = Array(raw.utf8)
        var startHTML: Int?
        var endHTML: Int?
        var startFragment: Int?
        var endFragment: Int?

        for line in raw.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = String(line)
            if text.hasPrefix("StartHTML:") {
                startHTML = Int(text.dropFirst("StartHTML:".count).trimmingCharacters(in: .whitespaces))
            } else if text.hasPrefix("EndHTML:") {
                endHTML = Int(text.dropFirst("EndHTML:".count).trimmingCharacters(in: .whitespaces))
            } else if text.hasPrefix("StartFragment:") {
                startFragment = Int(text.dropFirst("StartFragment:".count).trimmingCharacters(in: .whitespaces))
            } else if text.hasPrefix("EndFragment:") {
                endFragment = Int(text.dropFirst("EndFragment:".count).trimmingCharacters(in: .whitespaces))
            } else if text.hasPrefix("<") {
                break
            }
        }

        if let start = startFragment, let end = endFragment,
           start >= 0, end > start, end <= utf8.count
        {
            return String(decoding: utf8[start ..< end], as: UTF8.self)
        }
        if let start = startHTML, let end = endHTML,
           start >= 0, end > start, end <= utf8.count
        {
            return String(decoding: utf8[start ..< end], as: UTF8.self)
        }
        if let index = raw.firstIndex(of: "<") {
            return String(raw[index...])
        }
        return raw
    }

    private static func convertChildren(
        of element: XMLElement,
        context: RenderContext,
        imageReferences: inout [ImageReference]
    ) -> String {
        var parts: [String] = []
        var ctx = context
        for child in element.children ?? [] {
            if child.kind == .text {
                let value = child.stringValue ?? ""
                if !value.isEmpty {
                    parts.append(escapeText(value, context: ctx.escape))
                }
            } else if let childElement = child as? XMLElement {
                if ctx.skipLeadingCheckbox {
                    if isCheckboxInput(childElement) {
                        ctx.skipLeadingCheckbox = false
                        continue
                    }
                    if firstCheckbox(in: childElement) != nil {
                        // Wrapper (e.g. label) that contains the leading checkbox.
                        parts.append(convertElement(childElement, context: ctx, imageReferences: &imageReferences))
                        ctx.skipLeadingCheckbox = false
                        continue
                    }
                }
                parts.append(convertElement(childElement, context: ctx, imageReferences: &imageReferences))
            }
        }
        return parts.joined()
    }

    private static func convertElement(
        _ element: XMLElement,
        context: RenderContext,
        imageReferences: inout [ImageReference]
    ) -> String {
        let tag = element.name?.lowercased() ?? ""

        switch tag {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            var headingContext = context
            headingContext.escape = .heading
            let children = convertChildren(of: element, context: headingContext, imageReferences: &imageReferences)
            let level = Int(String(tag.last!)) ?? 1
            let text = children.trimmingCharacters(in: .whitespacesAndNewlines)
            return softBlock("\(String(repeating: "#", count: level)) \(text)", context: context)

        case "p", "div", "section", "article", "main", "header", "footer", "figure", "figcaption":
            let children = convertChildren(of: element, context: context, imageReferences: &imageReferences)
            let trimmed = children.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "" : softBlock(trimmed, context: context)

        case "br":
            return "\n"

        case "hr":
            return softBlock("---", context: context)

        case "strong", "b":
            let children = convertChildren(of: element, context: context, imageReferences: &imageReferences)
            return wrapInline(children, prefix: "**", suffix: "**")

        case "em", "i":
            let children = convertChildren(of: element, context: context, imageReferences: &imageReferences)
            return wrapInline(children, prefix: "*", suffix: "*")

        case "code":
            var codeContext = context
            codeContext.escape = .code
            let children = convertChildren(of: element, context: codeContext, imageReferences: &imageReferences)
            if children.contains("\n") {
                return softBlock(
                    "```\n\(children.trimmingCharacters(in: .whitespacesAndNewlines))\n```",
                    context: context
                )
            }
            return "`\(children.trimmingCharacters(in: .whitespacesAndNewlines))`"

        case "pre":
            var codeContext = context
            codeContext.escape = .code
            let code = element.elements(forName: "code").first
            let content = code.map {
                convertChildren(of: $0, context: codeContext, imageReferences: &imageReferences)
            } ?? convertChildren(of: element, context: codeContext, imageReferences: &imageReferences)
            return softBlock(
                "```\n\(content.trimmingCharacters(in: .whitespacesAndNewlines))\n```",
                context: context
            )

        case "a":
            var linkContext = context
            linkContext.escape = .linkText
            let children = convertChildren(of: element, context: linkContext, imageReferences: &imageReferences)
            let href = element.attribute(forName: "href")?.stringValue ?? ""
            let text = children.trimmingCharacters(in: .whitespacesAndNewlines)
            if href.isEmpty {
                return text
            }
            if text.isEmpty {
                return href
            }
            return "[\(text)](\(escapeLinkDestination(href)))"

        case "img":
            let src = element.attribute(forName: "src")?.stringValue ?? ""
            let alt = element.attribute(forName: "alt")?.stringValue ?? "image"
            if src.isEmpty {
                return ""
            }
            let placeholder = imagePlaceholder(index: imageReferences.count)
            let ref = ImageReference(originalSource: src, markdownSource: placeholder)
            imageReferences.append(ref)
            return "![\(escapeAlt(alt))](\(placeholder))"

        case "blockquote":
            let children = convertChildren(of: element, context: context, imageReferences: &imageReferences)
            let lines = children
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: "\n")
                .map { "> \($0)" }
                .joined(separator: "\n")
            return softBlock(lines, context: context)

        case "ul":
            return convertList(element, ordered: false, context: context, imageReferences: &imageReferences)

        case "ol":
            return convertList(element, ordered: true, context: context, imageReferences: &imageReferences)

        case "li":
            return convertChildren(of: element, context: context, imageReferences: &imageReferences)

        case "table":
            return convertTable(element, context: context, imageReferences: &imageReferences)

        case "thead", "tbody", "tfoot", "tr", "th", "td":
            return convertChildren(of: element, context: context, imageReferences: &imageReferences)

        case "input":
            // Task-list checkboxes are consumed by convertList; stray inputs are dropped.
            return ""

        case "span", "font", "mark", "sub", "sup", "u", "s", "del", "ins", "small", "label":
            return convertChildren(of: element, context: context, imageReferences: &imageReferences)

        case "head", "style", "script", "meta", "link", "title", "noscript":
            return ""

        default:
            return convertChildren(of: element, context: context, imageReferences: &imageReferences)
        }
    }

    private static func convertList(
        _ element: XMLElement,
        ordered: Bool,
        context: RenderContext,
        imageReferences: inout [ImageReference]
    ) -> String {
        var lines: [String] = []
        var index = 1
        let indent = String(repeating: "  ", count: context.listDepth)

        for child in element.children ?? [] {
            guard let item = child as? XMLElement, item.name?.lowercased() == "li" else { continue }

            let checkbox = leadingCheckboxState(in: item)
            var itemContext = context
            itemContext.insideListItem = true
            itemContext.listDepth = context.listDepth + 1
            itemContext.skipLeadingCheckbox = checkbox != nil

            let content = convertChildren(of: item, context: itemContext, imageReferences: &imageReferences)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            let marker: String = if let checked = checkbox {
                checked ? "- [x]" : "- [ ]"
            } else if ordered {
                "\(index)."
            } else {
                "-"
            }

            lines.append(formatListItem(indent: indent, marker: marker, content: content))
            index += 1
        }

        let joined = lines.joined(separator: "\n")
        if context.insideListItem {
            // Nested list: single leading newline, no blank-line block wrapper.
            return joined.isEmpty ? "" : "\n" + joined
        }
        return softBlock(joined, context: context)
    }

    /// Formats a list item so nested list lines keep depth-correct indentation
    /// while non-list continuation lines are indented under the marker.
    private static func formatListItem(indent: String, marker: String, content: String) -> String {
        if content.isEmpty {
            return "\(indent)\(marker)"
        }

        let contentLines = content.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var output: [String] = []
        var isFirstNonEmpty = true

        for line in contentLines {
            if line.isEmpty {
                continue
            }
            if isFirstNonEmpty {
                output.append("\(indent)\(marker) \(line)")
                isFirstNonEmpty = false
            } else if line.hasPrefix(" ") || line.hasPrefix("\t") {
                // Nested list (or already-indented) content — keep absolute indent.
                output.append(line)
            } else {
                output.append("\(indent)  \(line)")
            }
        }

        if output.isEmpty {
            return "\(indent)\(marker)"
        }
        return output.joined(separator: "\n")
    }

    /// Returns `true`/`false` for checked state when the list item begins with a checkbox input.
    private static func leadingCheckboxState(in item: XMLElement) -> Bool? {
        for child in item.children ?? [] {
            if child.kind == .text {
                let value = (child.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    return nil
                }
                continue
            }
            guard let element = child as? XMLElement else { continue }
            if isCheckboxInput(element) {
                return checkboxIsChecked(element)
            }
            // Checkbox wrapped in a label/span as the first element.
            if let nested = firstCheckbox(in: element) {
                return checkboxIsChecked(nested)
            }
            return nil
        }
        return nil
    }

    private static func firstCheckbox(in element: XMLElement) -> XMLElement? {
        if isCheckboxInput(element) {
            return element
        }
        for child in element.children ?? [] {
            guard let childElement = child as? XMLElement else { continue }
            if let found = firstCheckbox(in: childElement) {
                return found
            }
        }
        return nil
    }

    private static func isCheckboxInput(_ element: XMLElement) -> Bool {
        guard element.name?.lowercased() == "input" else { return false }
        let type = element.attribute(forName: "type")?.stringValue?.lowercased() ?? ""
        return type == "checkbox"
    }

    private static func checkboxIsChecked(_ element: XMLElement) -> Bool {
        // HTML: presence of `checked` (any value, or valueless) means checked.
        if element.attribute(forName: "checked") != nil {
            return true
        }
        let aria = element.attribute(forName: "aria-checked")?.stringValue?.lowercased()
        return aria == "true"
    }

    private static func convertTable(
        _ element: XMLElement,
        context: RenderContext,
        imageReferences: inout [ImageReference]
    ) -> String {
        var rows: [[String]] = []
        collectTableRows(from: element, into: &rows, context: context, imageReferences: &imageReferences)
        guard !rows.isEmpty else { return "" }

        let header = rows[0]
        let separator = header.map { _ in "---" }
        var lines = [formatTableRow(header), formatTableRow(separator)]
        if rows.count > 1 {
            lines.append(contentsOf: rows.dropFirst().map(formatTableRow))
        }
        return softBlock(lines.joined(separator: "\n"), context: context)
    }

    private static func collectTableRows(
        from element: XMLElement,
        into rows: inout [[String]],
        context: RenderContext,
        imageReferences: inout [ImageReference]
    ) {
        let tag = element.name?.lowercased() ?? ""
        if tag == "tr" {
            let cells = element.children?.compactMap { $0 as? XMLElement }
                .filter { ["th", "td"].contains($0.name?.lowercased()) }
                .map {
                    convertChildren(of: $0, context: context, imageReferences: &imageReferences)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "|", with: "\\|")
                        .replacingOccurrences(of: "\n", with: " ")
                } ?? []
            if !cells.isEmpty {
                rows.append(cells)
            }
            return
        }

        for child in element.children ?? [] {
            guard let childElement = child as? XMLElement else { continue }
            collectTableRows(from: childElement, into: &rows, context: context, imageReferences: &imageReferences)
        }
    }

    private static func formatTableRow(_ cells: [String]) -> String {
        "| " + cells.joined(separator: " | ") + " |"
    }

    private static func wrapInline(_ text: String, prefix: String, suffix: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return "\(prefix)\(trimmed)\(suffix)"
    }

    /// Block spacing that collapses to a single newline inside list items.
    private static func softBlock(_ text: String, context: RenderContext) -> String {
        if context.insideListItem {
            return text.isEmpty ? "" : "\(text)\n"
        }
        return "\n\n\(text)\n\n"
    }

    private static func escapeText(_ text: String, context: RenderContext.EscapeContext) -> String {
        // Normalize NBSP to a regular space so markdown stays clean.
        var result = text.replacingOccurrences(of: "\u{00A0}", with: " ")
        switch context {
        case .code:
            return result
        case .heading:
            // Headings should not be littered with backslashes; only protect backticks
            // and existing backslashes.
            result = result.replacingOccurrences(of: "\\", with: "\\\\")
            result = result.replacingOccurrences(of: "`", with: "\\`")
            return result
        case .linkText:
            result = result.replacingOccurrences(of: "\\", with: "\\\\")
            result = result.replacingOccurrences(of: "]", with: "\\]")
            return result
        case .text:
            let replacements: [(String, String)] = [
                ("\\", "\\\\"),
                ("*", "\\*"),
                ("_", "\\_"),
                ("`", "\\`"),
                ("[", "\\["),
                ("]", "\\]"),
                ("#", "\\#"),
            ]
            for (from, to) in replacements {
                result = result.replacingOccurrences(of: from, with: to)
            }
            return result
        }
    }

    /// Escapes a link destination so spaces and parentheses do not break `](...)`.
    private static func escapeLinkDestination(_ href: String) -> String {
        let needsBrackets = href.contains(where: { ch in
            ch == " " || ch == "(" || ch == ")" || ch == "<" || ch == ">" || ch == "\t"
        })
        guard needsBrackets else { return href }
        // Angle-bracket destinations allow spaces/parens; escape `>` so the closer is unambiguous.
        let escaped = href.replacingOccurrences(of: ">", with: "%3E")
        return "<\(escaped)>"
    }

    private static func escapeAlt(_ text: String) -> String {
        text.replacingOccurrences(of: "]", with: "\\]")
    }

    /// Stable token substituted by the exporter; never appears in real URLs or link targets.
    static func imagePlaceholder(index: Int) -> String {
        "zinc-image-placeholder-\(index)"
    }

    /// Collapse runs of 3+ newlines to a double newline in a single linear pass.
    private static func collapseBlankLines(_ text: String) -> String {
        var result = String()
        result.reserveCapacity(text.count)
        var newlineRun = 0
        for character in text {
            if character == "\n" {
                newlineRun += 1
                if newlineRun <= 2 {
                    result.append(character)
                }
            } else {
                newlineRun = 0
                result.append(character)
            }
        }
        return result
    }
}

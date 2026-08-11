import Foundation
import XCTest
@testable import ZincCore
@testable import ZincLib

final class FrontMatterTitleTests: XCTestCase {

    // MARK: - ZINC-021: emit-then-parse round-trip

    private let awkwardTitles: [(String, String)] = [
        ("\"Hello,\" she said", "leading and trailing quote marks"),
        ("say \"hello\"", "embedded quotes"),
        ("\"quoted\"", "fully quoted phrase"),
        ("ends with \"", "trailing quote"),
        ("\" starts with", "leading quote"),
        ("back\\slash and \"quotes\"", "backslash and quotes"),
        ("Title: with # hash", "colon and hash"),
        ("  padded title  ", "surrounding whitespace"),
        ("line\nbreak title", "newline in title"),
        ("true", "boolean-looking"),
        ("42", "numeric-looking"),
    ]

    func testFrontMatterTitleRoundTrip() {
        for (title, label) in awkwardTitles {
            let escaped = YamlEscape.escape(title)
            let document = """
            ---
            title: \(escaped)
            app: Notes
            ---

            Body text.
            """
            let parsed = MarkdownDocument.parse(fileContents: document)
            XCTAssertEqual(parsed.frontMatter["title"], title, label)
        }
    }

    func testExporterRoundTripPreservesAwkwardPageTitle() {
        for (title, label) in awkwardTitles {
            let clip = Clip(
                text: "body",
                appName: "Safari",
                bundleID: "com.apple.Safari",
                pageTitle: title
            )
            let markdown = MarkdownExporter.shared.buildDocument(clip: clip, body: "Body text.")
            let parsed = MarkdownDocument.parse(fileContents: markdown)
            XCTAssertEqual(parsed.frontMatter["title"], title, label)
            XCTAssertNotNil(parsed.frontMatter["title"], "every clip must have a title (\(label))")
        }
    }

    // MARK: - Title derivation for non-browser clips

    func testDeriveTitlePrefersPageTitle() {
        let title = MarkdownExporter.deriveTitle(
            pageTitle: "Page Title",
            body: "# Heading\n\nFirst line"
        )
        XCTAssertEqual(title, "Page Title")
    }

    func testDeriveTitleUsesFirstHeadingWhenNoPageTitle() {
        let title = MarkdownExporter.deriveTitle(
            pageTitle: nil,
            body: "# My Heading\n\nParagraph follows."
        )
        XCTAssertEqual(title, "My Heading")
    }

    func testDeriveTitleUsesFirstLineWhenNoHeading() {
        let title = MarkdownExporter.deriveTitle(
            pageTitle: nil,
            body: "Just a plain paragraph.\n\nMore text."
        )
        XCTAssertEqual(title, "Just a plain paragraph.")
    }

    func testDeriveTitleSkipsBlankLines() {
        let title = MarkdownExporter.deriveTitle(
            pageTitle: "",
            body: "\n\n  First real line\n"
        )
        XCTAssertEqual(title, "First real line")
    }

    func testDeriveTitleFallbackWhenBodyEmpty() {
        let title = MarkdownExporter.deriveTitle(pageTitle: nil, body: "   \n\n  ")
        XCTAssertEqual(title, "Untitled")
    }

    func testNonBrowserClipAlwaysGetsTitleInFrontMatter() {
        let clip = Clip(
            text: "Selection from Notes",
            appName: "Notes",
            bundleID: "com.apple.Notes",
            pageTitle: nil
        )
        let markdown = MarkdownExporter.shared.buildDocument(
            clip: clip,
            body: "Selection from Notes"
        )
        let parsed = MarkdownDocument.parse(fileContents: markdown)
        XCTAssertEqual(parsed.frontMatter["title"], "Selection from Notes")
    }

    func testNonBrowserClipWithHeadingGetsHeadingTitle() {
        let clip = Clip(
            text: "body",
            appName: "TextEdit",
            bundleID: "com.apple.TextEdit",
            pageTitle: nil
        )
        let markdown = MarkdownExporter.shared.buildDocument(
            clip: clip,
            body: "## Meeting notes\n\n- item one"
        )
        let parsed = MarkdownDocument.parse(fileContents: markdown)
        XCTAssertEqual(parsed.frontMatter["title"], "Meeting notes")
    }
}

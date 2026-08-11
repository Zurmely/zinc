import Foundation
import XCTest
@testable import ZincLib

final class HTMLToMarkdownTests: XCTestCase {
    func testHeadingsParagraphsAndInlineStyles() {
        let html = """
        <h1>Title</h1>
        <p>Hello <strong>bold</strong> and <em>italic</em> with <code>code</code>.</p>
        """
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("# Title"))
        XCTAssertTrue(markdown.contains("**bold**"))
        XCTAssertTrue(markdown.contains("*italic*"))
        XCTAssertTrue(markdown.contains("`code`"))
    }

    func testUnorderedAndOrderedLists() {
        let html = """
        <ul><li>one</li><li>two</li></ul>
        <ol><li>first</li><li>second</li></ol>
        """
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("- one"))
        XCTAssertTrue(markdown.contains("- two"))
        XCTAssertTrue(markdown.contains("1. first"))
        XCTAssertTrue(markdown.contains("2. second"))
    }

    func testLinksAndBlockquote() {
        let html = """
        <p><a href="https://example.com">Example</a></p>
        <blockquote><p>quoted</p></blockquote>
        """
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("[Example](https://example.com)"))
        XCTAssertTrue(markdown.contains("> quoted"))
    }

    func testImageProducesPlaceholderReference() {
        let html = #"<img src="https://cdn.example/a.png" alt="photo">"#
        let converted = HTMLToMarkdown.convert(html)
        XCTAssertEqual(converted.imageReferences.count, 1)
        XCTAssertEqual(converted.imageReferences[0].originalSource, "https://cdn.example/a.png")
        XCTAssertEqual(converted.imageReferences[0].markdownSource, "zinc-image-placeholder-0")
        XCTAssertTrue(converted.markdown.contains("![photo](zinc-image-placeholder-0)"))
    }

    func testCFHTMLHeaderFallsBackToFirstTagWhenOffsetsInvalid() {
        // Out-of-range StartFragment/EndFragment should still recover at the first `<`.
        let raw = """
        Version:0.9
        StartHTML:0000009999
        EndHTML:0000009999
        StartFragment:0000009999
        EndFragment:0000009999

        <p>Hello <strong>world</strong></p>
        """
        let markdown = HTMLToMarkdown.convert(raw).markdown
        XCTAssertTrue(markdown.contains("**world**"), markdown)
        XCTAssertTrue(markdown.contains("Hello"), markdown)
    }

    func testInvalidHTMLFallsBackToRawInput() {
        let raw = "not really html {{"
        let converted = HTMLToMarkdown.convert(raw)
        XCTAssertEqual(converted.markdown, raw)
        XCTAssertTrue(converted.imageReferences.isEmpty)
    }

    func testImagePlaceholderIndexHelper() {
        XCTAssertEqual(HTMLToMarkdown.imagePlaceholder(index: 0), "zinc-image-placeholder-0")
        XCTAssertEqual(HTMLToMarkdown.imagePlaceholder(index: 3), "zinc-image-placeholder-3")
    }

    func testHorizontalRuleAndPreCode() {
        let html = "<hr><pre><code>line1\nline2</code></pre>"
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("---"))
        XCTAssertTrue(markdown.contains("```"))
        XCTAssertTrue(markdown.contains("line1\nline2"))
    }
}

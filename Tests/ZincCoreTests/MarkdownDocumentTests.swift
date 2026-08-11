import Foundation
import XCTest
@testable import ZincLib

final class MarkdownDocumentTests: XCTestCase {
    func testParseFrontMatterAndBody() {
        let contents = """
        ---
        title: "Hello"
        app: Safari
        ---
        # Heading

        Paragraph text.
        """
        let doc = MarkdownDocument.parse(fileContents: contents)
        XCTAssertEqual(doc.frontMatter["title"], "Hello")
        XCTAssertEqual(doc.frontMatter["app"], "Safari")
        XCTAssertEqual(doc.blocks.count, 2)
        XCTAssertEqual(doc.blocks[0], .heading(level: 1, text: "Heading"))
        XCTAssertEqual(doc.blocks[1], .paragraph("Paragraph text."))
    }

    func testParseWithoutFrontMatter() {
        let doc = MarkdownDocument.parse(fileContents: "Just text")
        XCTAssertTrue(doc.frontMatter.isEmpty)
        XCTAssertEqual(doc.blocks, [.paragraph("Just text")])
    }

    func testParseListsCodeQuoteTableImageAndRule() {
        let contents = """
        - a
        - b

        1. one
        2. two

        > quoted

        ```
        code
        ```

        | h1 | h2 |
        | --- | --- |
        | c1 | c2 |

        ![alt](assets/img.png)

        ---
        """
        let doc = MarkdownDocument.parse(fileContents: contents)
        XCTAssertTrue(doc.blocks.contains(.bullet(["a", "b"])))
        XCTAssertTrue(doc.blocks.contains(.numbered(["one", "two"])))
        XCTAssertTrue(doc.blocks.contains(.quote("quoted")))
        XCTAssertTrue(doc.blocks.contains(.code("code")))
        XCTAssertTrue(doc.blocks.contains(.table(rows: [["h1", "h2"], ["c1", "c2"]])))
        XCTAssertTrue(doc.blocks.contains(.image(relativePath: "assets/img.png", alt: "alt")))
        XCTAssertTrue(doc.blocks.contains(.rule))
    }

    func testContentTypeLabels() {
        XCTAssertEqual(
            MarkdownDocument.parse(fileContents: "![x](a.png)").contentTypeLabel,
            "Image"
        )
        XCTAssertEqual(
            MarkdownDocument.parse(fileContents: "```\ncode\n```").contentTypeLabel,
            "Code"
        )
        XCTAssertEqual(
            MarkdownDocument.parse(fileContents: "# Title\n\nBody").contentTypeLabel,
            "Rich text"
        )
        XCTAssertEqual(
            MarkdownDocument.parse(fileContents: "See https://example.com").contentTypeLabel,
            "Link"
        )
        XCTAssertEqual(
            MarkdownDocument.parse(fileContents: "plain").contentTypeLabel,
            "Text"
        )
    }

    func testFirstImagePathAndFallback() {
        let withImage = MarkdownDocument.parse(fileContents: "![a](path/one.png)\n\ntext")
        XCTAssertEqual(withImage.firstImagePath, "path/one.png")

        let fallback = MarkdownDocument.fallback(from: "clip text")
        XCTAssertTrue(fallback.frontMatter.isEmpty)
        XCTAssertEqual(fallback.blocks, [.paragraph("clip text")])
        XCTAssertNil(fallback.firstImagePath)
    }

    func testHeadingLevelClampedAndParagraphJoinsLines() {
        let doc = MarkdownDocument.parse(fileContents: "####### Deep\n\nline one\nline two")
        XCTAssertEqual(doc.blocks[0], .heading(level: 6, text: "Deep"))
        XCTAssertEqual(doc.blocks[1], .paragraph("line one line two"))
    }
}

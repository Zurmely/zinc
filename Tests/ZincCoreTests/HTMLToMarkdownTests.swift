import XCTest
@testable import ZincLib

final class HTMLToMarkdownTests: XCTestCase {

    // MARK: - Nested lists (ZINC-020)

    func testThreeLevelNestedUnorderedListIndentation() {
        let html = """
        <ul>
          <li>Level 1
            <ul>
              <li>Level 2
                <ul>
                  <li>Level 3</li>
                </ul>
              </li>
            </ul>
          </li>
        </ul>
        """
        let markdown = HTMLToMarkdown.convert(html).markdown
        let lines = markdown.split(separator: "\n").map(String.init)

        XCTAssertTrue(lines.contains("- Level 1"), "top-level item: \(markdown)")
        XCTAssertTrue(lines.contains("  - Level 2"), "second-level indent: \(markdown)")
        XCTAssertTrue(lines.contains("    - Level 3"), "third-level indent: \(markdown)")

        // Nested lists must not be blank-line-separated chunks.
        XCTAssertFalse(markdown.contains("Level 1\n\n"), "no blank line after Level 1 before nested list: \(markdown)")
    }

    func testNestedOrderedListKeepsDepth() {
        let html = """
        <ol>
          <li>One
            <ol>
              <li>One-A
                <ol>
                  <li>One-A-i</li>
                </ol>
              </li>
            </ol>
          </li>
        </ol>
        """
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("1. One"), markdown)
        XCTAssertTrue(markdown.contains("  1. One-A"), markdown)
        XCTAssertTrue(markdown.contains("    1. One-A-i"), markdown)
    }

    // MARK: - Task lists

    func testTaskListPreservesCheckedState() {
        let html = """
        <ul>
          <li><input type="checkbox"> Unchecked item</li>
          <li><input type="checkbox" checked> Checked item</li>
          <li><input type="checkbox" checked="checked"> Also checked</li>
        </ul>
        """
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("- [ ] Unchecked item"), markdown)
        XCTAssertTrue(markdown.contains("- [x] Checked item"), markdown)
        XCTAssertTrue(markdown.contains("- [x] Also checked"), markdown)
        XCTAssertFalse(markdown.contains("- Unchecked"), "must not fall back to plain bullets: \(markdown)")
    }

    func testTaskListCheckboxInsideLabel() {
        let html = """
        <ul>
          <li><label><input type="checkbox"> Wrap me</label></li>
          <li><label><input type="checkbox" checked> Done wrap</label></li>
        </ul>
        """
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("- [ ] Wrap me"), markdown)
        XCTAssertTrue(markdown.contains("- [x] Done wrap"), markdown)
    }

    // MARK: - Link escaping

    func testLinkDestinationWithSpacesAndParentheses() {
        // HTML tidy may percent-encode spaces in href; parentheses must still force
        // an angle-bracket destination so the Markdown link stays valid.
        let html = #"<a href="https://example.com/path (1)/a b">label</a>"#
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.hasPrefix("[label](<https://example.com/path"), markdown)
        XCTAssertTrue(markdown.contains("(1)"), "parentheses must survive: \(markdown)")
        XCTAssertTrue(markdown.hasSuffix(">)"), "angle-bracket destination: \(markdown)")
        XCTAssertFalse(
            markdown.contains("](https://example.com/path (1)"),
            "must not emit a bare destination containing spaces/parens: \(markdown)"
        )
    }

    func testLinkDestinationWithParenthesesOnly() {
        let html = #"<a href="https://example.com/foo(1)">label</a>"#
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertEqual(markdown, "[label](<https://example.com/foo(1)>)")
    }

    func testLinkTextEscapesClosingBracket() {
        let html = #"<a href="https://example.com">text]more</a>"#
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains(#"[text\]more](https://example.com)"#), markdown)
    }

    func testHeadingDoesNotOverEscape() {
        let html = "<h1>Hello *world* and #hash</h1>"
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.hasPrefix("# Hello"), markdown)
        XCTAssertFalse(markdown.contains("\\*"), "heading must not escape asterisks: \(markdown)")
        XCTAssertFalse(markdown.contains("\\#"), "heading must not escape hash: \(markdown)")
        XCTAssertTrue(markdown.contains("*world*"), markdown)
        XCTAssertTrue(markdown.contains("#hash"), markdown)
    }

    func testLinkTextDoesNotOverEscapeEmphasis() {
        let html = #"<a href="https://example.com">hello_world</a>"#
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("[hello_world](https://example.com)"), markdown)
        XCTAssertFalse(markdown.contains("\\_"), markdown)
    }

    // MARK: - Blank-line collapse

    func testCollapseBlankLinesIsSinglePassEquivalent() {
        // Many adjacent block wrappers used to leave long runs of newlines that the
        // quadratic while-loop collapsed; the single-pass path must yield at most one blank line.
        let html = "<p>A</p><p></p><p></p><p>B</p><div><div><p>C</p></div></div>"
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertFalse(markdown.contains("\n\n\n"), "no triple newlines: \(markdown.debugDescription)")
        XCTAssertTrue(markdown.contains("A"), markdown)
        XCTAssertTrue(markdown.contains("B"), markdown)
        XCTAssertTrue(markdown.contains("C"), markdown)
    }

    func testLongRunOfBlankLinesCollapsesLinearly() {
        // Synthetic stress: many empty block siblings should not leave \n\n\n.
        let emptyParas = String(repeating: "<p></p>", count: 200)
        let html = "<p>Start</p>\(emptyParas)<p>End</p>"
        let markdown = HTMLToMarkdown.convert(html).markdown
        XCTAssertTrue(markdown.contains("Start"), markdown)
        XCTAssertTrue(markdown.contains("End"), markdown)
        XCTAssertFalse(markdown.contains("\n\n\n"), markdown.debugDescription)
        // Exactly one blank line between Start and End (allowing trimming).
        XCTAssertTrue(markdown.contains("Start\n\nEnd") || markdown.contains("Start\nEnd"), markdown)
    }
}

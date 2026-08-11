import AppKit
import Foundation
import XCTest
import ZincCore
@testable import ZincLib

final class ClipCopyTests: XCTestCase {
    private var tempVault: URL!

    override func setUpWithError() throws {
        tempVault = FileManager.default.temporaryDirectory
            .appendingPathComponent("zinc-clip-copy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempVault, withIntermediateDirectories: true)
        UserDefaults.standard.set(tempVault.path, forKey: "zinc.vaultPath")
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removeObject(forKey: "zinc.vaultPath")
        if let tempVault {
            try? FileManager.default.removeItem(at: tempVault)
        }
    }

    func testMarkdownBodyStripsFrontMatter() {
        let contents = """
        ---
        id: abc
        app: Safari
        ---

        Hello **world**

        ![image](assets/image-1.png)
        """
        let body = MarkdownDocument.body(from: contents)
        XCTAssertEqual(body, "Hello **world**\n\n![image](assets/image-1.png)")
    }

    func testUsableIndexTextRejectsPlaceholders() {
        let imageClip = Clip(text: "[Image]", appName: "Safari", bundleID: "com.apple.Safari")
        let richClip = Clip(text: "[Rich content]", appName: "Safari", bundleID: "com.apple.Safari")
        let plainClip = Clip(text: "hello", appName: "Safari", bundleID: "com.apple.Safari")

        XCTAssertEqual(ClipCopy.usableIndexText(for: imageClip), "")
        XCTAssertEqual(ClipCopy.usableIndexText(for: richClip), "")
        XCTAssertEqual(ClipCopy.usableIndexText(for: plainClip), "hello")
    }

    func testMarkdownFormatPrefersExportedBodyOverPlaceholder() throws {
        let relative = "2026-08/10/Safari/note.md"
        let fileURL = tempVault.appendingPathComponent(relative)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let contents = """
        ---
        id: \(UUID().uuidString)
        ---

        # Heading

        Rich paragraph
        """
        try contents.write(to: fileURL, atomically: true, encoding: .utf8)

        let clip = Clip(
            text: "[Rich content]",
            appName: "Safari",
            bundleID: "com.apple.Safari",
            markdownPath: relative
        )

        XCTAssertEqual(ClipCopy.text(for: clip, format: .markdown), "# Heading\n\nRich paragraph")
        XCTAssertEqual(ClipCopy.text(for: clip, format: .plainText), "# Heading\n\nRich paragraph")
    }

    func testPlainTextFormatPrefersIndexWhenPresent() throws {
        let relative = "note.md"
        let fileURL = tempVault.appendingPathComponent(relative)
        try "---\nid: x\n---\n\n# From file\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let clip = Clip(
            text: "index snapshot",
            appName: "TextEdit",
            bundleID: "com.apple.TextEdit",
            markdownPath: relative
        )

        XCTAssertEqual(ClipCopy.text(for: clip, format: .plainText), "index snapshot")
        XCTAssertEqual(ClipCopy.text(for: clip, format: .markdown), "# From file")
    }

    func testJoinedTextUsesBlankLineSeparator() {
        let a = Clip(text: "one", appName: "A", bundleID: "a")
        let b = Clip(text: "two", appName: "B", bundleID: "b")
        XCTAssertEqual(ClipCopy.joinedText(for: [a, b], format: .plainText), "one\n\ntwo")
    }

    func testJoinedTextSkipsPlaceholdersWithoutExport() {
        let image = Clip(text: "[Image]", appName: "A", bundleID: "a")
        let plain = Clip(text: "hello", appName: "B", bundleID: "b")
        XCTAssertEqual(ClipCopy.joinedText(for: [image, plain], format: .markdown), "hello")
    }

    func testImageCopyWritesImageDataNotPlaceholder() throws {
        let assetsName = "clip-assets"
        let relativeMD = "clip.md"
        let mdURL = tempVault.appendingPathComponent(relativeMD)
        let assetsDir = tempVault.appendingPathComponent(assetsName, isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        // 1x1 PNG
        let pngData = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
        ))
        let imageURL = assetsDir.appendingPathComponent("image-1.png")
        try pngData.write(to: imageURL)

        let contents = """
        ---
        id: \(UUID().uuidString)
        ---

        ![image](\(assetsName)/image-1.png)
        """
        try contents.write(to: mdURL, atomically: true, encoding: .utf8)

        let clip = Clip(
            text: "[Image]",
            appName: "Preview",
            bundleID: "com.apple.Preview",
            markdownPath: relativeMD
        )

        let image = try XCTUnwrap(ClipCopy.firstImage(for: clip))
        XCTAssertEqual(image.type, .png)
        XCTAssertEqual(image.data, pngData)

        XCTAssertTrue(ClipCopy.writeToPasteboard([clip], format: .markdown))

        let pasteboard = NSPasteboard.general
        let written = pasteboard.data(forType: .png)
        XCTAssertEqual(written, pngData)

        let string = pasteboard.string(forType: .string)
        XCTAssertNotEqual(string, "[Image]")
        XCTAssertEqual(string, "![image](\(assetsName)/image-1.png)")
    }

    func testWriteNeverPutsPlaceholderAlone() {
        let clip = Clip(text: "[Image]", appName: "A", bundleID: "a")
        XCTAssertFalse(ClipCopy.writeToPasteboard([clip], format: .markdown))
    }
}

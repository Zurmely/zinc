import Foundation
import XCTest
@testable import ZincCore

final class VaultReindexerTests: XCTestCase {
    func testMergePrefersExistingOnConflict() {
        let id = UUID()
        let existing = Clip(
            id: id,
            text: "in-memory",
            savedAt: Date(timeIntervalSince1970: 100),
            appName: "A",
            bundleID: "a"
        )
        let vault = Clip(
            id: id,
            text: "from-vault",
            savedAt: Date(timeIntervalSince1970: 200),
            appName: "B",
            bundleID: "b"
        )
        let other = Clip(
            id: UUID(),
            text: "only-vault",
            savedAt: Date(timeIntervalSince1970: 300),
            appName: "C",
            bundleID: "c",
            markdownPath: "y.md"
        )

        let merged = VaultReindexer.merge(existing: [existing], fromVault: [vault, other])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged.first?.text, "only-vault")
        XCTAssertEqual(merged.first(where: { $0.id == id })?.text, "in-memory")
    }

    func testMergeIsIdempotent() {
        let clip = Clip(
            id: UUID(),
            text: "once",
            savedAt: Date(timeIntervalSince1970: 1),
            appName: "App",
            bundleID: "app"
        )
        let first = VaultReindexer.merge(existing: [], fromVault: [clip])
        let second = VaultReindexer.merge(existing: first, fromVault: [clip])
        XCTAssertEqual(first, second)
    }

    func testReindexWalksVaultMarkdown() throws {
        let vault = FileManager.default.temporaryDirectory
            .appendingPathComponent("zinc-vault-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: vault) }

        let folder = vault
            .appendingPathComponent("2026-08", isDirectory: true)
            .appendingPathComponent("02", isDirectory: true)
            .appendingPathComponent("Safari", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let id = UUID()
        let md = """
        ---
        id: \(id.uuidString)
        app: Safari
        bundle: com.apple.Safari
        url: https://example.com
        title: Example
        saved: 2026-08-02T12:00:00Z
        ---

        Captured text
        """
        try md.write(to: folder.appendingPathComponent("note.md"), atomically: true, encoding: .utf8)

        let clips = VaultReindexer.reindex(vaultURL: vault)
        XCTAssertEqual(clips.count, 1)
        XCTAssertEqual(clips[0].id, id)
        XCTAssertEqual(clips[0].text, "Captured text")
        XCTAssertEqual(clips[0].appName, "Safari")
        XCTAssertEqual(clips[0].bundleID, "com.apple.Safari")
        XCTAssertEqual(clips[0].pageURL, "https://example.com")
        XCTAssertEqual(clips[0].pageTitle, "Example")
        XCTAssertEqual(clips[0].markdownPath, "2026-08/02/Safari/note.md")
    }

    func testClipFromMarkdownRequiresID() {
        let md = """
        ---
        app: Safari
        bundle: com.apple.Safari
        saved: 2026-08-02T12:00:00Z
        ---

        No id
        """
        XCTAssertNil(VaultReindexer.clip(fromMarkdown: md, markdownPath: "x.md"))
    }
}

import XCTest
@testable import ZincCore
@testable import ZincLib

final class ClipPinTests: XCTestCase {
    func testDecodeMissingIsPinnedDefaultsToFalse() throws {
        let id = UUID()
        let json = """
        [{
          "id": "\(id.uuidString)",
          "text": "hello",
          "savedAt": "2024-01-01T12:00:00Z",
          "appName": "Safari",
          "bundleID": "com.apple.Safari"
        }]
        """
        let jsonData = Data(json.utf8)

        let clips = try ClipCodec.decode(jsonData)
        XCTAssertEqual(clips.count, 1)
        XCTAssertFalse(clips[0].isPinned)
    }

    func testDisplayOrderPinsFirst() {
        let olderPinned = Clip(
            text: "pinned",
            savedAt: Date(timeIntervalSince1970: 1),
            appName: "Safari",
            bundleID: "com.apple.Safari",
            isPinned: true
        )
        let newerUnpinned = Clip(
            text: "fresh",
            savedAt: Date(timeIntervalSince1970: 100),
            appName: "Safari",
            bundleID: "com.apple.Safari",
            isPinned: false
        )

        let ordered = [newerUnpinned, olderPinned].sorted(by: Clip.displayOrder)
        XCTAssertEqual(ordered.map(\.text), ["pinned", "fresh"])
    }

    func testUpsertFrontMatterPinned() {
        let original = """
        ---
        id: ABC
        app: "Safari"
        saved: 2024-01-01T12:00:00Z
        ---

        body
        """

        let pinned = MarkdownExporter.upsertFrontMatterValue(in: original, key: "pinned", value: "true")
        XCTAssertTrue(pinned.contains("pinned: true"))
        XCTAssertTrue(pinned.contains("app: \"Safari\""))

        let cleared = MarkdownExporter.upsertFrontMatterValue(in: pinned, key: "pinned", value: nil)
        XCTAssertFalse(cleared.contains("pinned:"))
    }
}

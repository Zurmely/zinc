import XCTest
@testable import ZincCore

final class ClipSearchTests: XCTestCase {
    private func clip(text: String, appName: String = "Safari", title: String? = nil, url: String? = nil) -> Clip {
        Clip(text: text, appName: appName, bundleID: "com.apple.Safari", pageURL: url, pageTitle: title)
    }

    func testEmptyQueryReturnsAll() {
        let clips = [clip(text: "Hello"), clip(text: "World")]
        XCTAssertEqual(ClipSearch.filter(clips, query: "   ").count, 2)
    }

    func testCaseInsensitiveMatch() {
        let clips = [clip(text: "Café Menu"), clip(text: "Other")]
        let result = ClipSearch.filter(clips, query: "cafe")
        XCTAssertEqual(result.map(\.text), ["Café Menu"])
    }

    func testMatchesAppNameAndURL() {
        let clips = [
            clip(text: "body", appName: "Notes"),
            clip(text: "body", appName: "Safari", title: "Docs", url: "https://example.com/zinc"),
        ]
        XCTAssertEqual(ClipSearch.filter(clips, query: "notes").count, 1)
        XCTAssertEqual(ClipSearch.filter(clips, query: "example.com").count, 1)
        XCTAssertEqual(ClipSearch.filter(clips, query: "Docs").count, 1)
    }

    func testNormalizedQueryDoesNotLowercase() {
        let query = ClipSearch.normalizedQuery("  Café  ")
        XCTAssertEqual(query, "Café")
    }
}

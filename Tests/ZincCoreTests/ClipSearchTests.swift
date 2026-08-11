import Foundation
import XCTest
@testable import ZincCore

final class ClipSearchTests: XCTestCase {
    private func clip(
        text: String,
        appName: String = "Safari",
        pageTitle: String? = nil,
        pageURL: String? = nil
    ) -> Clip {
        Clip(
            text: text,
            appName: appName,
            bundleID: "com.apple.Safari",
            pageURL: pageURL,
            pageTitle: pageTitle
        )
    }

    func testEmptyAndWhitespaceQueryReturnsAll() {
        let clips = [clip(text: "Hello"), clip(text: "World")]
        XCTAssertEqual(ClipSearch.filter(clips, query: ""), clips)
        XCTAssertEqual(ClipSearch.filter(clips, query: "   \n\t"), clips)
    }

    func testCaseAndDiacriticInsensitiveMatch() {
        let clips = [clip(text: "Café Menu"), clip(text: "Other")]
        let result = ClipSearch.filter(clips, query: "cafe")
        XCTAssertEqual(result.map(\.text), ["Café Menu"])
    }

    func testMatchesAppNameTitleAndURL() {
        let clips = [
            clip(text: "body", appName: "Notes"),
            clip(text: "body", appName: "Safari", pageTitle: "Docs", pageURL: "https://example.com/zinc"),
        ]
        XCTAssertEqual(ClipSearch.filter(clips, query: "notes").map(\.appName), ["Notes"])
        XCTAssertEqual(ClipSearch.filter(clips, query: "example.com").count, 1)
        XCTAssertEqual(ClipSearch.filter(clips, query: "Docs").count, 1)
    }

    func testNonMatchingQueryReturnsEmpty() {
        let clips = [clip(text: "only this")]
        XCTAssertTrue(ClipSearch.filter(clips, query: "zzz").isEmpty)
    }

    func testNormalizedQueryTrimsWithoutLowercasing() {
        XCTAssertEqual(ClipSearch.normalizedQuery("  Café  "), "Café")
    }

    func testMatchesHelper() {
        let clip = clip(text: "Hello World", pageTitle: "Greeting")
        XCTAssertTrue(ClipSearch.matches(clip, query: "hello"))
        XCTAssertTrue(ClipSearch.matches(clip, query: "greeting"))
        XCTAssertFalse(ClipSearch.matches(clip, query: "missing"))
        XCTAssertTrue(ClipSearch.matches(clip, query: ""))
    }
}

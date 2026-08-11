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
        let clips = [
            clip(text: "alpha"),
            clip(text: "beta"),
        ]
        XCTAssertEqual(ClipSearch.filter(clips, query: ""), clips)
        XCTAssertEqual(ClipSearch.filter(clips, query: "   \n\t"), clips)
    }

    func testMatchesTextCaseInsensitively() {
        let clips = [clip(text: "Hello World"), clip(text: "other")]
        let result = ClipSearch.filter(clips, query: "hello")
        XCTAssertEqual(result.map(\.text), ["Hello World"])
    }

    func testMatchesAppName() {
        let clips = [
            clip(text: "x", appName: "Notes"),
            clip(text: "y", appName: "Mail"),
        ]
        let result = ClipSearch.filter(clips, query: "mail")
        XCTAssertEqual(result.map(\.appName), ["Mail"])
    }

    func testMatchesPageTitleAndURL() {
        let clips = [
            clip(text: "a", pageTitle: "Release Notes", pageURL: "https://example.com/r"),
            clip(text: "b", pageTitle: "Inbox", pageURL: "https://mail.example.com"),
        ]
        XCTAssertEqual(ClipSearch.filter(clips, query: "release").map(\.text), ["a"])
        XCTAssertEqual(ClipSearch.filter(clips, query: "mail.example").map(\.text), ["b"])
    }

    func testNonMatchingQueryReturnsEmpty() {
        let clips = [clip(text: "only this")]
        XCTAssertTrue(ClipSearch.filter(clips, query: "zzz").isEmpty)
    }
}

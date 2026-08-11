import XCTest
@testable import ZincCore

final class ClipIndexIOTests: XCTestCase {
    func testBoundedTextCapsLongContent() {
        let long = String(repeating: "a", count: ClipIndexIO.maxIndexTextCount + 50)
        let bounded = ClipIndexIO.boundedText(long)
        XCTAssertEqual(bounded.count, ClipIndexIO.maxIndexTextCount)
    }

    func testBoundedTextLeavesShortContentAlone() {
        XCTAssertEqual(ClipIndexIO.boundedText("hello"), "hello")
    }

    func testRetentionByCountKeepsNewest() {
        let now = Date()
        let clips = (0 ..< 5).map { index in
            Clip(
                text: "c\(index)",
                savedAt: now.addingTimeInterval(TimeInterval(-index)),
                appName: "App",
                bundleID: "app"
            )
        }
        let kept = ClipIndexIO.applyingRetention(clips, maxCount: 2, maxAgeDays: 0, now: now)
        XCTAssertEqual(kept.map(\.text), ["c0", "c1"])
    }

    func testRetentionByAgeDropsOldClips() {
        let now = Date()
        let recent = Clip(
            text: "new",
            savedAt: now.addingTimeInterval(-3600),
            appName: "App",
            bundleID: "app"
        )
        let old = Clip(
            text: "old",
            savedAt: now.addingTimeInterval(-10 * 24 * 3600),
            appName: "App",
            bundleID: "app"
        )
        let kept = ClipIndexIO.applyingRetention([recent, old], maxCount: 0, maxAgeDays: 7, now: now)
        XCTAssertEqual(kept.map(\.text), ["new"])
    }

    func testZeroLimitsAreUnlimited() {
        let clips = [
            Clip(text: "a", appName: "App", bundleID: "app"),
            Clip(text: "b", appName: "App", bundleID: "app"),
        ]
        let kept = ClipIndexIO.applyingRetention(clips, maxCount: 0, maxAgeDays: 0)
        XCTAssertEqual(kept.count, 2)
    }
}

import XCTest
@testable import ZincCore

/// Coverage for the extractable exclusion / self-app suppression policy.
///
/// Remaining gap (ZINC-042 / ZINC-043): the full double-tap state machine in
/// `ShiftShiftMonitor` (armedUntil, secondPressStarted, contaminated, hold duration,
/// mouse-down, successful double-tap) still lives behind `NSEvent` monitors and the
/// `ShiftShiftMonitor.shared` singleton. Extracting a pure reducer is tracked separately
/// and is intentionally out of scope here.
final class DoubleShiftTriggerPolicyTests: XCTestCase {
    func testSuppressesWhenZincIsFrontmost() {
        XCTAssertTrue(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "com.example.Zinc",
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: []
            )
        )
    }

    func testDoesNotSuppressZincBasedOnExclusionList() {
        XCTAssertTrue(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "com.example.Zinc",
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: ["com.other.App"]
            )
        )
    }

    func testSuppressesListedApps() {
        XCTAssertTrue(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "com.other.App",
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: ["com.other.App"]
            )
        )
    }

    func testDoesNotSuppressUnlistedApps() {
        XCTAssertFalse(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "com.other.App",
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: []
            )
        )
    }

    func testDoesNotSuppressWhenFrontmostUnknown() {
        XCTAssertFalse(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: nil,
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: []
            )
        )
    }

    func testDoesNotSuppressEmptyFrontmostBundleID() {
        XCTAssertFalse(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "",
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: [""]
            )
        )
    }

    func testDoesNotSuppressWhenZincBundleIDUnknownEvenIfIDsMatchList() {
        XCTAssertFalse(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "com.example.Zinc",
                zincBundleID: nil,
                excludedBundleIDs: []
            )
        )
    }

    func testSuppressesExcludedAppAmongMany() {
        XCTAssertTrue(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "com.excluded.Two",
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: ["com.excluded.One", "com.excluded.Two", "com.excluded.Three"]
            )
        )
        XCTAssertFalse(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "com.allowed.App",
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: ["com.excluded.One", "com.excluded.Two"]
            )
        )
    }

    func testZincFrontmostWinsOverExclusionListMismatch() {
        // Zinc itself is suppressed even when not present on the exclusion list.
        XCTAssertTrue(
            DoubleShiftTriggerPolicy.shouldSuppress(
                frontmostBundleID: "com.example.Zinc",
                zincBundleID: "com.example.Zinc",
                excludedBundleIDs: ["com.other.App"]
            )
        )
    }
}

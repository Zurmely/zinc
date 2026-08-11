import AppKit
import Carbon.HIToolbox
import Foundation
import XCTest
import ZincCore
@testable import ZincLib

/// Exercises extractable panel selection / focus helpers.
/// Full `handleKeyEvent(_:)` remains NSEvent-coupled and is not exhaustively covered here.
final class ClipPanelKeyHandlingTests: XCTestCase {
    private func makeClips(_ texts: [String]) -> [Clip] {
        texts.map { Clip(text: $0, appName: "Test", bundleID: "com.example.Test") }
    }

    @MainActor
    func testPrepareForDisplayClearsSearchAndSelection() {
        let vm = ClipPanelViewModel()
        let clips = makeClips(["a", "b"])
        vm.selectOnly(index: 1, in: clips)
        vm.searchText = "pending"
        vm.isDetailExpanded = true

        vm.prepareForDisplay()

        XCTAssertEqual(vm.searchText, "")
        XCTAssertTrue(vm.selectedIDs.isEmpty)
        XCTAssertEqual(vm.focusedIndex, 0)
        XCTAssertFalse(vm.isDetailExpanded)
    }

    @MainActor
    func testMoveFocusClampsAtEdgesAndUpdatesSingleSelection() {
        let vm = ClipPanelViewModel()
        let clips = makeClips(["a", "b", "c"])
        vm.selectOnly(index: 0, in: clips)

        vm.moveFocus(by: 1, in: clips)
        XCTAssertEqual(vm.focusedIndex, 1)
        XCTAssertEqual(vm.selectedIDs, [clips[1].id])

        vm.moveFocus(by: 1, in: clips)
        vm.moveFocus(by: 1, in: clips) // would wrap under old behavior; clamp stays on last
        XCTAssertEqual(vm.focusedIndex, 2)
        XCTAssertEqual(vm.selectedIDs, [clips[2].id])

        vm.moveFocus(by: -10, in: clips)
        XCTAssertEqual(vm.focusedIndex, 0)
        XCTAssertEqual(vm.selectedIDs, [clips[0].id])
    }

    @MainActor
    func testMoveFocusExtendingSelectsRangeFromAnchor() {
        let vm = ClipPanelViewModel()
        let clips = makeClips(["a", "b", "c", "d"])
        vm.selectOnly(index: 1, in: clips)

        vm.moveFocus(by: 2, in: clips, extending: true)
        XCTAssertEqual(vm.focusedIndex, 3)
        XCTAssertEqual(vm.selectedIDs, Set(clips[1 ... 3].map(\.id)))
    }

    @MainActor
    func testShiftClickAndCmdClickSelection() {
        let vm = ClipPanelViewModel()
        let clips = makeClips(["a", "b", "c"])
        vm.selectOnly(index: 0, in: clips)

        vm.shiftClick(index: 2, in: clips)
        XCTAssertEqual(vm.selectedIDs, Set(clips.map(\.id)))
        XCTAssertEqual(vm.focusedIndex, 2)

        vm.cmdClick(index: 1, in: clips)
        XCTAssertEqual(vm.selectedIDs, Set([clips[0].id, clips[2].id]))
        XCTAssertEqual(vm.focusedIndex, 1)
    }

    @MainActor
    func testToggleSelectionAndEmptyMoveFocusIsNoOp() {
        let vm = ClipPanelViewModel()
        let clips = makeClips(["only"])
        vm.selectOnly(index: 0, in: clips)
        let id = clips[0].id

        vm.toggleSelection(id)
        XCTAssertTrue(vm.selectedIDs.isEmpty)
        vm.toggleSelection(id)
        XCTAssertEqual(vm.selectedIDs, [id])

        vm.moveFocus(by: 1, in: [])
        XCTAssertEqual(vm.focusedIndex, 0)
    }

    func testHotKeyCombinationDisplayStringForSafeKeyCodes() {
        XCTAssertEqual(
            HotKeyCombination.displayString(
                keyCode: UInt32(kVK_ANSI_A),
                carbonModifiers: UInt32(optionKey | shiftKey)
            ),
            "⌥⇧A"
        )
        XCTAssertEqual(
            HotKeyCombination.displayString(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: 0),
            "A"
        )
        // Digit key codes are NOT an ascending ClosedRange (0=0x1D, 9=0x19).
        XCTAssertEqual(
            HotKeyCombination.displayString(keyCode: UInt32(kVK_ANSI_0), carbonModifiers: UInt32(cmdKey)),
            "⌘0"
        )
        XCTAssertEqual(
            HotKeyCombination.displayString(keyCode: UInt32(kVK_ANSI_V), carbonModifiers: UInt32(optionKey | shiftKey)),
            "⌥⇧V"
        )
        XCTAssertEqual(HotKeyCombination.keyEquivalentCharacter(for: UInt32(kVK_ANSI_V)), "v")
        XCTAssertEqual(HotKeyCombination.keyEquivalentCharacter(for: UInt32(kVK_ANSI_0)), "0")
    }

    func testClampHoldDurationAndDoubleTapWindow() {
        XCTAssertEqual(ShiftFilterSettings.clampHoldDuration(0), ShiftFilterSettings.minHoldDurationMs)
        XCTAssertEqual(ShiftFilterSettings.clampHoldDuration(10000), ShiftFilterSettings.maxHoldDurationMs)
        XCTAssertEqual(
            ShiftFilterSettings.clampHoldDuration(ShiftFilterSettings.defaultMaxHoldDurationMs),
            ShiftFilterSettings.defaultMaxHoldDurationMs
        )

        XCTAssertEqual(
            ShiftFilterSettings.clampDoubleTapWindow(0),
            ShiftFilterSettings.minDoubleTapWindowMs
        )
        XCTAssertEqual(
            ShiftFilterSettings.clampDoubleTapWindow(10000),
            ShiftFilterSettings.maxDoubleTapWindowMs
        )
    }
}

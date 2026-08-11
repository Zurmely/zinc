import Carbon.HIToolbox
import XCTest
@testable import ZincLib

final class ClipPanelKeyPolicyTests: XCTestCase {
    func testCmdQQuits() {
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_ANSI_Q), characters: "q", command: true),
            .quit
        )
    }

    func testEscape() {
        XCTAssertEqual(action(keyCode: UInt16(kVK_Escape)), .escape)
    }

    func testTabTogglesDetailWithoutShift() {
        XCTAssertEqual(action(keyCode: UInt16(kVK_Tab)), .toggleDetail)
        XCTAssertNil(action(keyCode: UInt16(kVK_Tab), shift: true))
    }

    func testArrowNavigation() {
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_DownArrow)),
            .moveFocus(delta: 1, extending: false)
        )
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_UpArrow), shift: true),
            .moveFocus(delta: -1, extending: true)
        )
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_DownArrow), command: true),
            .jumpToEdge(first: false, extending: false)
        )
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_UpArrow), command: true, shift: true),
            .jumpToEdge(first: true, extending: true)
        )
    }

    func testReturnAndKeypadEnterCopy() {
        XCTAssertEqual(action(keyCode: UInt16(kVK_Return)), .copy(plainText: false))
        XCTAssertEqual(action(keyCode: UInt16(kVK_ANSI_KeypadEnter)), .copy(plainText: false))
        XCTAssertEqual(action(keyCode: UInt16(kVK_Return), shift: true), .copy(plainText: true))
    }

    func testDeleteRequiresCommand() {
        XCTAssertEqual(action(keyCode: UInt16(kVK_Delete), command: true), .delete)
        XCTAssertEqual(action(keyCode: UInt16(kVK_ForwardDelete), command: true), .delete)
        XCTAssertNil(action(keyCode: UInt16(kVK_Delete)))
        XCTAssertNil(action(keyCode: UInt16(kVK_ForwardDelete)))
    }

    func testCmdCIsCharacterBased() {
        // Physical key code for ANSI I (Dvorak "C") must not matter — only the character.
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_ANSI_I), characters: "c", command: true),
            .copy(plainText: false)
        )
        // QWERTY C key without a "c" character (wrong layout mapping) does not copy.
        XCTAssertNil(action(keyCode: UInt16(kVK_ANSI_C), characters: "i", command: true))
        // Caps Lock / uppercase still copies.
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_ANSI_C), characters: "C", command: true),
            .copy(plainText: false)
        )
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_ANSI_C), characters: "c", command: true, shift: true),
            .copy(plainText: true)
        )
    }

    func testCmdCPassesThroughActiveTextSelection() {
        XCTAssertNil(
            action(
                keyCode: UInt16(kVK_ANSI_C),
                characters: "c",
                command: true,
                hasActiveTextSelection: true
            )
        )
    }

    func testSpaceTogglesOnlyWhenSearchEmpty() {
        XCTAssertEqual(
            action(keyCode: UInt16(kVK_Space), searchTextIsEmpty: true),
            .toggleMultiSelect
        )
        XCTAssertNil(action(keyCode: UInt16(kVK_Space), searchTextIsEmpty: false))
    }

    func testUnknownKeysPassThrough() {
        XCTAssertNil(action(keyCode: UInt16(kVK_ANSI_A), characters: "a"))
    }

    private func action(
        keyCode: UInt16,
        characters: String? = nil,
        command: Bool = false,
        shift: Bool = false,
        hasActiveTextSelection: Bool = false,
        searchTextIsEmpty: Bool = true
    ) -> ClipPanelKeyAction? {
        ClipPanelKeyPolicy.action(
            keyCode: keyCode,
            charactersIgnoringModifiers: characters,
            command: command,
            shift: shift,
            hasActiveTextSelection: hasActiveTextSelection,
            searchTextIsEmpty: searchTextIsEmpty
        )
    }
}

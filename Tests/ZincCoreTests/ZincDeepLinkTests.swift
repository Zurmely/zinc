import XCTest
@testable import ZincLib

final class ZincDeepLinkTests: XCTestCase {
    func testParseClipURL() throws {
        let id = try XCTUnwrap(UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-EF1234567890"))
        let url = try XCTUnwrap(URL(string: "zinc://clip/\(id.uuidString)"))
        XCTAssertEqual(ZincDeepLink.parse(url), .openClip(id))
    }

    func testParseClipURLCaseInsensitiveScheme() throws {
        let id = UUID()
        let url = try XCTUnwrap(URL(string: "Zinc://Clip/\(id.uuidString)"))
        XCTAssertEqual(ZincDeepLink.parse(url), .openClip(id))
    }

    func testRejectsUnknownHost() throws {
        let url = try XCTUnwrap(URL(string: "zinc://other/\(UUID().uuidString)"))
        XCTAssertNil(ZincDeepLink.parse(url))
    }

    func testRejectsInvalidUUID() throws {
        let url = try XCTUnwrap(URL(string: "zinc://clip/not-a-uuid"))
        XCTAssertNil(ZincDeepLink.parse(url))
    }

    func testClipURLRoundTrip() {
        let id = UUID()
        XCTAssertEqual(ZincDeepLink.parse(ZincDeepLink.clipURL(id: id)), .openClip(id))
    }
}

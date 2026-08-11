import Foundation
import XCTest
@testable import ZincCore

final class ClipIndexFileTests: XCTestCase {
    private var tempDirectory: URL!
    private var indexFile: ClipIndexFile!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("zinc-index-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        indexFile = ClipIndexFile(directoryURL: tempDirectory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDirectory)
        tempDirectory = nil
        indexFile = nil
    }

    func testValidVersionedLoad() throws {
        let clips = [sampleClip(text: "hello")]
        try indexFile.save(clips)

        let data = try Data(contentsOf: indexFile.fileURL)
        let document = try ClipCodec.makeDecoder().decode(ClipIndexDocument.self, from: data)
        XCTAssertEqual(document.version, ClipIndexDocument.currentVersion)
        XCTAssertEqual(document.clips, clips)

        let result = indexFile.load()
        XCTAssertEqual(result, .loaded(clips))
    }

    func testLegacyBareArrayLoad() throws {
        let clips = [sampleClip(text: "legacy")]
        let encoder = ClipCodec.makeEncoder()
        let data = try encoder.encode(clips)
        XCTAssertEqual(data.first, UInt8(ascii: "["))
        try data.write(to: indexFile.fileURL)

        let result = indexFile.load()
        XCTAssertEqual(result, .loaded(clips))
    }

    func testCorruptLoadPreservesFileAndDoesNotOverwrite() throws {
        let corruptBytes = Data("{not-valid-json".utf8)
        try corruptBytes.write(to: indexFile.fileURL)

        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let stamped = ClipIndexFile(
            directoryURL: tempDirectory,
            now: { fixedNow }
        )
        let result = stamped.load()

        guard case .corrupt(let preservedURL) = result else {
            return XCTFail("expected corrupt result, got \(result)")
        }

        XCTAssertTrue(preservedURL.lastPathComponent.hasPrefix("clips.corrupt-"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: preservedURL.path))
        XCTAssertEqual(try Data(contentsOf: preservedURL), corruptBytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stamped.fileURL.path))

        // A subsequent save must create a fresh clips.json without touching the quarantine.
        try stamped.save([sampleClip(text: "fresh")])
        XCTAssertTrue(FileManager.default.fileExists(atPath: stamped.fileURL.path))
        XCTAssertEqual(try Data(contentsOf: preservedURL), corruptBytes)
        XCTAssertNotEqual(try Data(contentsOf: stamped.fileURL), corruptBytes)
    }

    func testAtomicReplaceKeepsPreviousContentsUntilSwap() throws {
        let first = [sampleClip(text: "first")]
        let second = [sampleClip(text: "second")]
        try indexFile.save(first)

        let before = try Data(contentsOf: indexFile.fileURL)
        try indexFile.save(second)
        let after = try Data(contentsOf: indexFile.fileURL)

        XCTAssertNotEqual(before, after)
        XCTAssertEqual(indexFile.load(), .loaded(second))

        // Rolling backup holds the previous good index.
        XCTAssertTrue(indexFile.hasBackup)
        XCTAssertEqual(indexFile.loadBackup(), first)

        // Live file must remain valid JSON for the whole operation — never absent.
        XCTAssertTrue(FileManager.default.fileExists(atPath: indexFile.fileURL.path))
    }

    func testMissingFileReturnsMissing() {
        XCTAssertEqual(indexFile.load(), .missing)
    }

    func testSaveCreatesVersionedEnvelopeOnFirstWrite() throws {
        try indexFile.save([sampleClip(text: "one")])
        let data = try Data(contentsOf: indexFile.fileURL)
        let document = try ClipCodec.makeDecoder().decode(ClipIndexDocument.self, from: data)
        XCTAssertEqual(document.version, 1)
        XCTAssertEqual(document.clips.count, 1)
    }
}

private func sampleClip(text: String) -> Clip {
    Clip(
        id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
        text: text,
        savedAt: Date(timeIntervalSince1970: 1_700_000_000),
        appName: "TestApp",
        bundleID: "com.example.test"
    )
}

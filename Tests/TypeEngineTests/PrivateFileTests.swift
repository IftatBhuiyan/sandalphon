import XCTest
@testable import TypeEngine

final class PrivateFileTests: XCTestCase {
    func testTheFileAndItsFolderArePrivateAndALinkIsNotFollowed() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("sandalphon-private-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("kept/user.json")
        XCTAssertTrue(PrivateFile.write(Data("one".utf8), to: file))
        XCTAssertEqual(try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try fm.attributesOfItem(atPath: file.deletingLastPathComponent().path)[.posixPermissions] as? Int, 0o700)

        // Someone puts a link where the file goes: the write replaces the link and leaves its target alone.
        let other = root.appendingPathComponent("other.txt")
        try Data("theirs".utf8).write(to: other)
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: other)
        XCTAssertTrue(PrivateFile.write(Data("two".utf8), to: file))
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "theirs")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "two")
        XCTAssertEqual(try fm.attributesOfItem(atPath: file.path)[FileAttributeKey.type] as? FileAttributeType, FileAttributeType.typeRegular)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), ["user.json"])
    }
}

import XCTest
@testable import Search

@MainActor
final class BirchUpdateTests: XCTestCase {
    func testOnlyNewerBuildForThisInstallationIsOffered() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let binary = root.appendingPathComponent("Pending.app/Contents/MacOS/Birch")
        try files.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let receipt = root.appendingPathComponent("ready.json")
        func write(_ build: Int) throws {
            try JSONEncoder().encode(BirchUpdate(version: "1.0.31", build: build, previous: 10,
                commit: String(repeating: "a", count: 40))).write(to: receipt)
        }
        try write(11)
        XCTAssertNil(BirchUpdate.read(in: root, installed: 10))
        for file in [binary, root.appendingPathComponent("update.py")] {
            try Data().write(to: file)
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        XCTAssertNil(BirchUpdate.read(in: root, installed: 9))
        let update = try XCTUnwrap(BirchUpdate.read(in: root, installed: 10))
        XCTAssertEqual(UpdateNotice.shown(.ready(update), on: true, hidden: 0)?.build, 11)
        try write(10)
        XCTAssertNil(BirchUpdate.read(in: root, installed: 10))
        try write(8)
        XCTAssertNil(BirchUpdate.read(in: root, installed: 10))
    }
}

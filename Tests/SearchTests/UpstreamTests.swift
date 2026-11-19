import XCTest
@testable import Search

/// fork: the update notice compares upstream's version, number by number,
/// never the build (a timestamp every Birch build would win on).
final class UpstreamTests: XCTestCase {
    func testNewerIsNumericComponentByComponent() {
        XCTAssertTrue(Upstream.isNewer("1.0.16", than: "1.0.15"))
        XCTAssertTrue(Upstream.isNewer("1.0.15", than: "1.0.14"))
        XCTAssertTrue(Upstream.isNewer("1.1", than: "1.0.15"))
        XCTAssertTrue(Upstream.isNewer("1.0.10", than: "1.0.9"), "numbers, not text")
        XCTAssertTrue(Upstream.isNewer("2.0", than: "1.9.99"))
        XCTAssertFalse(Upstream.isNewer("1.0.15", than: "1.0.15"))
        XCTAssertFalse(Upstream.isNewer("1.0.15.0", than: "1.0.15"), "a trailing zero is the same version")
        XCTAssertFalse(Upstream.isNewer("1.0.9", than: "1.0.10"))
        XCTAssertFalse(Upstream.isNewer("", than: "1.0.15"))
    }

    func testTheBaseMatchesTheUpstreamFile() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let recorded = try String(contentsOf: root.appendingPathComponent("UPSTREAM"), encoding: .utf8)
        XCTAssertEqual(recorded.split(separator: " ").first.map(String.init), Upstream.version,
                       "bump Upstream.version and UPSTREAM together")
    }
}

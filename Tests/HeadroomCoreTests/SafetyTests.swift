import XCTest
@testable import HeadroomCore

final class SafetyTests: XCTestCase {
    let home = NSHomeDirectory()

    func testRefusesProtectedFolders() {
        for p in [home, "\(home)/Library", "\(home)/Library/Developer", "\(home)/Desktop", "/", "/Applications"] {
            XCTAssertThrowsError(try Safety.check(p), "should refuse \(p)")
        }
    }

    func testRefusesRelativeAndDotDot() {
        XCTAssertThrowsError(try Safety.check("Projects/foo/node_modules"))
        XCTAssertThrowsError(try Safety.check("\(home)/Projects/../Library/Keychains"))
    }

    func testRefusesMissingAndOutsideHome() throws {
        XCTAssertThrowsError(try Safety.check("\(home)/definitely-not-here-\(UUID().uuidString)/x"))
        let outside = "/private/var/tmp/headroom-outside-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: outside + "/junk", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: outside) }
        Safety.setUserRoots([])
        XCTAssertThrowsError(try Safety.check(outside + "/junk"), "outside home and scan roots")
    }

    func testAllowsFolderInsideUserRootButNotTheRootItself() throws {
        let root = try Fixture.makeRoot()
        defer { Fixture.remove(root) }
        Safety.setUserRoots([root])
        try FileManager.default.createDirectory(atPath: root + "/app/node_modules", withIntermediateDirectories: true)
        XCTAssertNoThrow(try Safety.check(root + "/app/node_modules"))
        XCTAssertThrowsError(try Safety.check(root), "the scan root itself is protected")
    }

    func testSymlinkedParentCantEscape() throws {
        let root = try Fixture.makeRoot()
        defer { Fixture.remove(root) }
        Safety.setUserRoots([root])
        // root/link -> ~/Library ; root/link/Keychains resolves to a protected folder
        try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: home + "/Library")
        XCTAssertThrowsError(try Safety.check(root + "/link/Keychains"))
    }
}

enum Fixture {
    /// A throwaway folder inside the user's home (so it passes the home check), removed after each test.
    static func makeRoot() throws -> String {
        let root = NSHomeDirectory() + "/.headroom-test-fixtures/\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return root
    }
    static func remove(_ root: String) {
        try? FileManager.default.removeItem(atPath: root)
        try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/.headroom-test-fixtures")
    }
    static func write(_ path: String, bytes: Int = 4096) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: URL(fileURLWithPath: path))
    }
}

import XCTest
@testable import HeadroomCore

final class CleanerTests: XCTestCase {
    func item(_ action: CleanAction, path: String? = nil, blocked: String? = nil) -> CleanupItem {
        CleanupItem(id: UUID().uuidString, section: .projects, title: "headroom-test", path: path, bytes: 10, action: action, blockedReason: blocked)
    }

    func testTrashMovesFixtureToTrash() async throws {
        let root = try Fixture.makeRoot()
        defer { Fixture.remove(root) }
        Safety.setUserRoots([root])
        let target = root + "/app/node_modules-headroom-test-\(UUID().uuidString.prefix(6))"
        try Fixture.write(target + "/pkg/index.js")
        let r = await Cleaner().perform(item(.trash([target])))
        XCTAssertTrue(r.succeeded, r.message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target))
        // Clean the copy out of the Trash again.
        let trashed = NSHomeDirectory() + "/.Trash/" + (target as NSString).lastPathComponent
        try? FileManager.default.removeItem(atPath: trashed)
    }

    func testPermanentDelete() async throws {
        let root = try Fixture.makeRoot()
        defer { Fixture.remove(root) }
        Safety.setUserRoots([root])
        let target = root + "/app/dist"
        try Fixture.write(target + "/main.js")
        let r = await Cleaner().perform(item(.trash([target])), options: CleanOptions(deletePermanently: true))
        XCTAssertTrue(r.succeeded, r.message)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target))
    }

    func testRefusesProtectedPathEvenIfAScannerAsked() async {
        let r = await Cleaner().perform(item(.trash([NSHomeDirectory() + "/Library"])))
        XCTAssertFalse(r.succeeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library"))
    }

    func testBlockedItemIsSkipped() async throws {
        let root = try Fixture.makeRoot()
        defer { Fixture.remove(root) }
        Safety.setUserRoots([root])
        try Fixture.write(root + "/a/b/file")
        let r = await Cleaner().perform(item(.trash([root + "/a/b"]), blocked: "Booted"))
        XCTAssertFalse(r.succeeded)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/a/b/file"))
    }

    func testCommandRunsAndReportsFailure() async {
        let ok = await Cleaner().perform(item(.command(CommandSpec("/bin/echo", ["cleaned"]))))
        XCTAssertTrue(ok.succeeded, ok.message)
        let bad = await Cleaner().perform(item(.command(CommandSpec("/usr/bin/false", []))))
        XCTAssertFalse(bad.succeeded)
    }

    func testDropNeedsExactTypedName() async {
        let t = DatabaseTarget(engine: .postgres, database: "something", dataDirectory: "/nonexistent", port: 1, socketDirectory: "/nonexistent", user: nil)
        let r = await Cleaner().perform(item(.dropDatabase(t)), options: CleanOptions(typedConfirmation: "somethin"))
        XCTAssertFalse(r.succeeded)
        XCTAssertTrue(r.message.contains("didn't match"))
    }
}

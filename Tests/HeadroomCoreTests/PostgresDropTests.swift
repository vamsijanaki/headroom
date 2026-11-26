import XCTest
@testable import HeadroomCore

/// Spins up a throwaway Postgres cluster (Unix socket only, no TCP, its own data folder in /tmp),
/// then checks that DROP works on it and is refused when the data directory doesn't match.
/// Skipped when Homebrew's initdb isn't installed. Never touches any other server.
final class PostgresDropTests: XCTestCase {
    var base = ""
    var bin = ""
    let port = 54329

    override func setUp() async throws {
        let candidates = ["/opt/homebrew/opt/postgresql@17/bin", "/opt/homebrew/opt/postgresql@16/bin", "/opt/homebrew/bin"]
        guard let b = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0 + "/initdb") }) else {
            throw XCTSkip("initdb not installed")
        }
        bin = b
        base = "/tmp/hrpg\(getpid())"
        try? FileManager.default.removeItem(atPath: base)
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        let initdb = try await Shell.run(bin + "/initdb", ["-D", base + "/data", "-A", "trust", "-U", NSUserName()], timeout: 120)
        XCTAssertTrue(initdb.succeeded, initdb.stderr)
        let start = try await Shell.run(bin + "/pg_ctl", ["-D", base + "/data", "-l", base + "/log", "-w", "-o",
                                                         "-p \(port) -k \(base) -c listen_addresses=''", "start"], timeout: 60)
        XCTAssertTrue(start.succeeded, start.stderr + start.stdout)
        let create = try await Shell.run(bin + "/createdb", ["-h", base, "-p", String(port), "headroom_throwaway"], timeout: 30)
        XCTAssertTrue(create.succeeded, create.stderr)
    }

    override func tearDown() async throws {
        guard !base.isEmpty else { return }
        _ = try? await Shell.run(bin + "/pg_ctl", ["-D", base + "/data", "-m", "immediate", "stop"], timeout: 60)
        try? FileManager.default.removeItem(atPath: base)
    }

    func databases() async throws -> [String] {
        let t = DatabaseTarget(engine: .postgres, database: "", dataDirectory: base + "/data", port: port, socketDirectory: base, user: NSUserName())
        let (_, out) = try await DatabaseScanner.psql(t, sql: "SELECT datname FROM pg_database", tool: bin + "/psql")
        return out.split(separator: "\n").map(String.init)
    }

    func testRefusesWhenDataDirectoryDiffers() async throws {
        let wrong = DatabaseTarget(engine: .postgres, database: "headroom_throwaway", dataDirectory: "/opt/homebrew/var/postgresql@17",
                                   port: port, socketDirectory: base, user: NSUserName())
        do {
            try await DatabaseDropper.drop(wrong)
            XCTFail("should refuse")
        } catch {}
        let dbs = try await databases()
        XCTAssertTrue(dbs.contains("headroom_throwaway"))
    }

    func testRefusesSystemDatabase() async throws {
        let sys = DatabaseTarget(engine: .postgres, database: "postgres", dataDirectory: base + "/data", port: port, socketDirectory: base, user: NSUserName())
        do { try await DatabaseDropper.drop(sys); XCTFail("should refuse") } catch {}
    }

    func testDropsAfterVerifying() async throws {
        let t = DatabaseTarget(engine: .postgres, database: "headroom_throwaway", dataDirectory: base + "/data", port: port, socketDirectory: base, user: NSUserName())
        try await DatabaseDropper.drop(t)
        let dbs = try await databases()
        XCTAssertFalse(dbs.contains("headroom_throwaway"))
    }
}

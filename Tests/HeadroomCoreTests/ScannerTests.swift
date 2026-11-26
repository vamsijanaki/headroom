import XCTest
@testable import HeadroomCore

final class ScannerTests: XCTestCase {
    func testClassifyNeedsEvidence() {
        XCTAssertNotNil(ProjectScanner.classify(name: "node_modules", parentName: "app", siblings: []))
        XCTAssertNil(ProjectScanner.classify(name: "Pods", parentName: "ios", siblings: ["README.md"]))
        XCTAssertNotNil(ProjectScanner.classify(name: "Pods", parentName: "ios", siblings: ["Podfile"]))
        XCTAssertNil(ProjectScanner.classify(name: "build", parentName: "docs", siblings: ["index.md"]))
        XCTAssertNotNil(ProjectScanner.classify(name: "build", parentName: "app", siblings: ["build.gradle"]))
        XCTAssertNil(ProjectScanner.classify(name: "dist", parentName: "x", siblings: ["setup.cfg"]))
        XCTAssertNotNil(ProjectScanner.classify(name: "dist", parentName: "x", siblings: ["package.json"]))
        XCTAssertNotNil(ProjectScanner.classify(name: "target", parentName: "x", siblings: ["Cargo.toml"]))
        XCTAssertNil(ProjectScanner.classify(name: "target", parentName: "x", siblings: []))
        XCTAssertNil(ProjectScanner.classify(name: ".venv", parentName: "x", siblings: []))
        XCTAssertNotNil(ProjectScanner.classify(name: ".venv", parentName: "x", siblings: ["pyproject.toml"]))
    }

    func testProjectScanFindsJunkAndGroupsByRepo() async throws {
        let root = try Fixture.makeRoot()
        defer { Fixture.remove(root) }
        // A monorepo with git, an npm app, an RN app with Pods and Android build, plus a source folder that must stay.
        try FileManager.default.createDirectory(atPath: root + "/mono/.git", withIntermediateDirectories: true)
        try Fixture.write(root + "/mono/package-lock.json")
        try Fixture.write(root + "/mono/packages/web/package.json")
        try Fixture.write(root + "/mono/packages/web/node_modules/react/index.js", bytes: 200_000)
        try Fixture.write(root + "/mono/packages/web/dist/main.js", bytes: 50_000)
        try Fixture.write(root + "/mono/packages/web/src/app.ts")
        try Fixture.write(root + "/rn/ios/Podfile")
        try Fixture.write(root + "/rn/ios/Pods/Thing/thing.m", bytes: 30_000)
        try Fixture.write(root + "/rn/android/app/build.gradle")
        try Fixture.write(root + "/rn/android/app/build/out.apk", bytes: 80_000)
        try Fixture.write(root + "/notes/build/keep.md") // no build system next to it: not junk

        let report = try await ProjectScanner(roots: [root]).scan { _, _ in }
        let titles = Set(report.items.map(\.title))
        XCTAssertTrue(titles.contains("packages/web/node_modules"), "\(titles)")
        XCTAssertTrue(titles.contains("packages/web/dist"))
        XCTAssertTrue(titles.contains("ios/Pods"))
        XCTAssertTrue(titles.contains("android/app/build"))
        XCTAssertFalse(report.items.contains { $0.path?.hasSuffix("notes/build") == true })
        XCTAssertFalse(report.items.contains { $0.path?.contains("/src") == true })
        // Monorepo items group under the git root.
        XCTAssertEqual(Set(report.items.filter { $0.title.hasPrefix("packages/") }.compactMap(\.group)), [root + "/mono"])
        XCTAssertTrue(report.items.allSatisfy { $0.bytes > 0 })
    }

    func testParsers() {
        XCTAssertEqual(DevEnvScanner.parseEtime("05:03"), 303)
        XCTAssertEqual(DevEnvScanner.parseEtime("01:00:00"), 3600)
        XCTAssertEqual(DevEnvScanner.parseEtime("2-00:00:10"), 172_810)
        XCTAssertEqual(ByteFormat.parse("1.5GB"), 1_500_000_000)
        XCTAssertEqual(ByteFormat.parse("512MB (40%)"), 512_000_000)
        XCTAssertEqual(ByteFormat.parse("0B"), 0)
        XCTAssertEqual(XcodeScanner.runtimeDisplayName("com.apple.CoreSimulator.SimRuntime.iOS-26-5"), "iOS 26.5")
        let snaps = DiskOverview.parseTmutil("Snapshots for disk /:\ncom.apple.os.update-ABC\ncom.apple.TimeMachine.2026-11-20-101500.local\n")
        XCTAssertEqual(snaps.map(\.kind), [.osUpdate, .timeMachine])
        XCTAssertNotNil(snaps[1].date)
        XCTAssertEqual(DatabaseScanner.dataDirArg("/x/bin/postgres -D /Users/a/Library/Application Support/DBngin/pg -p 5432"),
                       "/Users/a/Library/Application Support/DBngin/pg")
        XCTAssertEqual(DatabaseDropper.quoteIdentifier("we\"ird", quote: "\""), "\"we\"\"ird\"")
        XCTAssertEqual(DevEnvScanner.classify(process: "Google Chrome", command: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", cwd: NSHomeDirectory()), .app)
        XCTAssertEqual(DevEnvScanner.classify(process: "node", command: "node next dev", cwd: NSHomeDirectory() + "/p"), .devServer)
    }
}

import Foundation
import HeadroomCore

// Read-only report of every scanner. Never deletes anything.
// Usage: headroom-cli [section ...]   (sections: overview caches projects xcode android docker aiData databases devEnv)

let args = Set(CommandLine.arguments.dropFirst())
func want(_ s: SectionID) -> Bool { args.isEmpty || args.contains(s.rawValue) }
let quiet: ProgressHandler = { _, _ in }

func printReport(_ r: SectionReport, limit: Int = 12) {
    print("\n== \(r.section.title) — \(ByteFormat.string(r.totalBytes)) found, \(ByteFormat.string(r.reclaimableBytes)) cleanable, \(r.items.count) items")
    for i in r.info { print("   \(i.label): \(i.value)") }
    for n in r.notes { print("   note: \(n)") }
    for t in r.tips { print("   tip: \(t.prefix(140))…") }
    for item in r.items.sorted(by: { $0.bytes > $1.bytes }).prefix(limit) {
        let badges = item.badges.map(\.text).joined(separator: ", ")
        let blocked = item.blockedReason.map { " [blocked: \($0)]" } ?? ""
        print(String(format: "   %10@  ", ByteFormat.string(item.bytes) as NSString) + "\(item.group.map { "[\($0.abbreviatingHome)] " } ?? "")\(item.title)  \(badges.isEmpty ? "" : "(\(badges))") → \(item.action?.verb ?? "–")\(blocked)")
    }
}

let start = Date()
if want(.overview) {
    let d = await DiskOverview.scan()
    print("== Disk: \(d.volumeName) total \(ByteFormat.string(d.total)), used \(ByteFormat.string(d.used)), free \(ByteFormat.string(d.available)), purgeable \(ByteFormat.string(d.purgeable)), trash \(ByteFormat.string(d.trashBytes))")
    for s in d.snapshots { print("   snapshot: \(s.friendlyName) — \(s.name) purgeable=\(s.purgeable.map(String.init) ?? "?")") }
}
let scanners: [any SectionScanner] = [CacheScanner(), ProjectScanner(roots: ProcessInfo.processInfo.environment["HEADROOM_ROOTS"].map { $0.split(separator: ":").map(String.init) } ?? [NSHomeDirectory() + "/Projects"]), XcodeScanner(), AndroidScanner(), DockerScanner(), AIDataScanner()]
await withTaskGroup(of: SectionReport?.self) { group in
    for s in scanners where want(s.section) { group.addTask { try? await s.scan(progress: quiet) } }
    for await r in group { if let r { printReport(r) } }
}
if want(.databases) {
    print("\n== Databases")
    for s in await DatabaseScanner.scan(progress: quiet) {
        print("   \(s.engine.rawValue) \(s.name) [\(s.source)] running=\(s.isRunning) identified=\(s.identified) \(ByteFormat.string(s.dataBytes)) — \(s.statusNote)")
        for db in s.databases.prefix(8) { print("      \(ByteFormat.string(db.bytes))  \(db.name)\(db.dropTarget != nil ? "  (droppable)" : "")") }
    }
}
if want(.devEnv) {
    let e = await DevEnvScanner.scan(progress: quiet)
    print("\n== Dev environment")
    for r in e.runtimes { print("   \(r.name): \(r.version ?? "not found") \(r.manager.map { "via \($0)" } ?? "") \(r.versions.isEmpty ? "" : "[\(r.versions.joined(separator: ", "))]")") }
    for p in e.ports { print("   :\(p.port) \(p.process) pid \(p.pid) \(p.kind.rawValue) up \(p.uptime ?? "") \(p.cwd?.abbreviatingHome ?? "")\(p.isStray ? " STRAY" : "")") }
    for i in e.oldNodeVersions { print("   \(ByteFormat.string(i.bytes)) \(i.title)") }
}
print(String(format: "\nScanned in %.1fs", Date().timeIntervalSince(start)))

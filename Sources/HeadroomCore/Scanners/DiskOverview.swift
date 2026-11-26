import Foundation

public struct LocalSnapshot: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable { case osUpdate, timeMachine, other }
    public var id: String { name }
    public var name: String
    public var kind: Kind
    public var purgeable: Bool?
    public var date: Date?

    public var friendlyName: String {
        switch kind {
        case .osUpdate: return name.hasSuffix("MSUPrepareUpdate") ? "macOS update (preparing)" : "macOS update"
        case .timeMachine: return "Time Machine"
        case .other: return "Other"
        }
    }

    public init(name: String, kind: Kind, purgeable: Bool? = nil, date: Date? = nil) {
        self.name = name; self.kind = kind; self.purgeable = purgeable; self.date = date
    }
}

public struct DiskStatus: Sendable {
    public var volumeName: String
    public var total: Int64
    /// Free right now, as `df` reports it.
    public var available: Int64
    /// Free once macOS purges caches and other purgeable data ("important usage").
    public var availableForImportant: Int64
    public var trashBytes: Int64
    public var snapshots: [LocalSnapshot]

    public var used: Int64 { max(0, total - available) }
    public var purgeable: Int64 { max(0, availableForImportant - available) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
    public var osUpdateSnapshots: [LocalSnapshot] { snapshots.filter { $0.kind == .osUpdate } }

    public static let snapshotExplanation = """
    macOS keeps "com.apple.os.update" snapshots while a system update is downloaded or waiting to install. \
    A snapshot is a frozen copy of the disk, so anything you delete afterwards stays on disk until the snapshot \
    goes away. That's why deleting files sometimes frees nothing. Install (or finish) the pending macOS update \
    and restart: macOS removes these snapshots and the space comes back. Time Machine snapshots are thinned \
    automatically when space runs low.
    """

    public init(volumeName: String, total: Int64, available: Int64, availableForImportant: Int64, trashBytes: Int64, snapshots: [LocalSnapshot]) {
        self.volumeName = volumeName; self.total = total; self.available = available; self.availableForImportant = availableForImportant; self.trashBytes = trashBytes; self.snapshots = snapshots
    }
}

public enum DiskOverview {
    /// Quick free-space reading (used by the menu bar every few minutes).
    public static func quickFree() -> (free: Int64, total: Int64)? {
        let url = URL(fileURLWithPath: "/")
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity else { return nil }
        return (free, Int64(total))
    }

    public static func scan() async -> DiskStatus {
        let url = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey]
        let v = try? url.resourceValues(forKeys: keys)
        let total = Int64(v?.volumeTotalCapacity ?? 0)
        let available = Int64(v?.volumeAvailableCapacity ?? 0)
        let important = v?.volumeAvailableCapacityForImportantUsage ?? available

        async let snaps = snapshots()
        async let trash = FileSize.of(NSHomeDirectory() + "/.Trash")
        return DiskStatus(volumeName: v?.volumeLocalizedName ?? "Macintosh HD", total: total, available: available,
                          availableForImportant: important, trashBytes: await trash, snapshots: await snaps)
    }

    static func snapshots() async -> [LocalSnapshot] {
        guard let out = await Shell.output("/usr/bin/tmutil", ["listlocalsnapshots", "/"]) else { return [] }
        var list = parseTmutil(out)
        // diskutil tells us whether each snapshot is purgeable (no sudo needed).
        if let du = await Shell.output("/usr/sbin/diskutil", ["apfs", "listSnapshots", "/"]) {
            let purge = parseDiskutilPurgeable(du)
            for i in list.indices { list[i].purgeable = purge[list[i].name] }
        }
        return list
    }

    public static func parseTmutil(_ out: String) -> [LocalSnapshot] {
        out.split(separator: "\n").compactMap { line -> LocalSnapshot? in
            let name = line.trimmingCharacters(in: .whitespaces)
            guard name.hasPrefix("com.apple") else { return nil }
            let kind: LocalSnapshot.Kind = name.hasPrefix("com.apple.os.update") ? .osUpdate
                : name.hasPrefix("com.apple.TimeMachine") ? .timeMachine : .other
            var date: Date?
            if kind == .timeMachine {
                // com.apple.TimeMachine.2026-11-20-101500.local
                let parts = name.split(separator: ".")
                if let stamp = parts.first(where: { $0.count == 17 && $0.first?.isNumber == true }) {
                    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX")
                    date = f.date(from: String(stamp))
                }
            }
            return LocalSnapshot(name: name, kind: kind, purgeable: nil, date: date)
        }
    }

    static func parseDiskutilPurgeable(_ out: String) -> [String: Bool] {
        var map: [String: Bool] = [:]
        var current: String?
        for raw in out.split(separator: "\n") {
            let line = raw.replacingOccurrences(of: "|", with: " ").trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Name:") { current = line.dropFirst(5).trimmingCharacters(in: .whitespaces) }
            if line.hasPrefix("Purgeable:"), let c = current { map[c] = line.lowercased().contains("yes") }
        }
        return map
    }
}

import Foundation

public struct CleanResult: Identifiable, Sendable {
    public var id: String { item.id }
    public var item: CleanupItem
    public var succeeded: Bool
    public var message: String
    public var freedEstimate: Int64
    public init(item: CleanupItem, succeeded: Bool, message: String, freedEstimate: Int64) {
        self.item = item; self.succeeded = succeeded; self.message = message; self.freedEstimate = freedEstimate
    }
}

public struct CleanOptions: Sendable {
    /// Delete permanently instead of moving to the Trash. Off by default.
    public var deletePermanently = false
    /// Required for database drops: the text the user typed.
    public var typedConfirmation: String?
    public init(deletePermanently: Bool = false, typedConfirmation: String? = nil) {
        self.deletePermanently = deletePermanently; self.typedConfirmation = typedConfirmation
    }
}

/// Performs clean actions one at a time and writes each to an audit log.
public actor Cleaner {
    public static let shared = Cleaner()
    public init() {}

    public func perform(_ items: [CleanupItem], options: CleanOptions = .init(),
                        progress: (@Sendable (Int, Int, String) -> Void)? = nil) async -> [CleanResult] {
        var results: [CleanResult] = []
        for (i, item) in items.enumerated() {
            if Task.isCancelled { break }
            progress?(i, items.count, item.title)
            let r = await perform(item, options: options)
            results.append(r)
            AuditLog.append(r, permanent: options.deletePermanently)
        }
        progress?(items.count, items.count, "Done")
        return results
    }

    public func perform(_ item: CleanupItem, options: CleanOptions = .init()) async -> CleanResult {
        guard let action = item.action else {
            return CleanResult(item: item, succeeded: false, message: "Nothing to do for this item.", freedEstimate: 0)
        }
        if let reason = item.blockedReason {
            return CleanResult(item: item, succeeded: false, message: "Skipped: \(reason).", freedEstimate: 0)
        }
        do {
            switch action {
            case .trash(let paths):
                var moved = 0
                for p in paths {
                    try Safety.check(p)
                    if options.deletePermanently {
                        try FileManager.default.removeItem(atPath: p)
                    } else {
                        try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)
                    }
                    moved += 1
                }
                let verb = options.deletePermanently ? "Deleted" : "Moved to Trash"
                return CleanResult(item: item, succeeded: true, message: "\(verb) (\(moved) item\(moved == 1 ? "" : "s")).", freedEstimate: item.bytes)

            case .command(let spec):
                let r = try await Shell.run(spec.tool, spec.arguments, timeout: spec.timeout)
                guard r.succeeded else { throw ShellError.failed(spec.display, r.status, r.stderr.isEmpty ? r.stdout : r.stderr) }
                let lastLine = r.stdout.split(separator: "\n").last.map(String.init) ?? ""
                return CleanResult(item: item, succeeded: true, message: "Ran \(spec.display). \(lastLine)".trimmingCharacters(in: .whitespaces), freedEstimate: item.bytes)

            case .dropDatabase(let target):
                guard options.typedConfirmation == target.database else {
                    return CleanResult(item: item, succeeded: false, message: "Not dropped: the typed name didn't match.", freedEstimate: 0)
                }
                try await DatabaseDropper.drop(target)
                return CleanResult(item: item, succeeded: true, message: "Dropped database \(target.database).", freedEstimate: item.bytes)

            case .stopProcess(let pid):
                guard pid > 1, getpgid(pid) >= 0 else {
                    return CleanResult(item: item, succeeded: false, message: "Process \(pid) is no longer running.", freedEstimate: 0)
                }
                if kill(pid, SIGTERM) != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM) }
                return CleanResult(item: item, succeeded: true, message: "Sent stop signal to process \(pid).", freedEstimate: 0)
            }
        } catch {
            return CleanResult(item: item, succeeded: false, message: error.localizedDescription, freedEstimate: 0)
        }
    }
}

/// Append-only JSON Lines log of every action in ~/Library/Application Support/Headroom/history.jsonl.
public enum AuditLog {
    public static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Headroom")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("history.jsonl")
    }

    static func append(_ r: CleanResult, permanent: Bool) {
        let entry: [String: Any] = [
            "date": ISO8601DateFormatter().string(from: Date()),
            "section": r.item.section.rawValue,
            "title": r.item.title,
            "path": r.item.path ?? "",
            "action": r.item.action?.verb ?? "",
            "permanent": permanent,
            "bytes": r.item.bytes,
            "ok": r.succeeded,
            "message": r.message,
        ]
        guard var line = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
        line.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: url)
        }
    }
}

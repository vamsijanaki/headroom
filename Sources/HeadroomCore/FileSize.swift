import Foundation

public enum FileSize {
    /// Allocated size of a file or folder in bytes, using `du -sk` (fast, C, handles huge trees).
    /// Returns 0 for missing paths. Hard links are counted once within the path.
    public static func of(_ path: String) async -> Int64 {
        guard FileManager.default.fileExists(atPath: path) else { return 0 }
        guard let r = try? await Shell.run("/usr/bin/du", ["-skx", path], timeout: 900) else { return 0 }
        // du exits 1 when some subfolder can't be read but still prints the total.
        let first = r.stdout.split(separator: "\t").first.map(String.init) ?? ""
        return (Int64(first.trimmingCharacters(in: .whitespaces)) ?? 0) * 1024
    }

    /// Sizes of many paths, measured in parallel (each path separately so hard links are attributed fairly).
    public static func of(_ paths: [String], concurrency: Int = 12,
                          onEach: (@Sendable (Int, Int) -> Void)? = nil) async -> [String: Int64] {
        var result: [String: Int64] = [:]
        let unique = Array(Set(paths))
        var done = 0
        await withTaskGroup(of: (String, Int64).self) { group in
            var iterator = unique.makeIterator()
            for _ in 0..<min(concurrency, unique.count) {
                if let p = iterator.next() { group.addTask { (p, await of(p)) } }
            }
            while let (p, size) = await group.next() {
                result[p] = size
                done += 1
                onEach?(done, unique.count)
                if Task.isCancelled { group.cancelAll(); break }
                if let next = iterator.next() { group.addTask { (next, await of(next)) } }
            }
        }
        return result
    }

    public static func modificationDate(_ path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    /// Newest modification date among a folder's direct children (cheap "last touched" signal).
    public static func newestChildDate(_ path: String, excluding: Set<String> = []) -> Date? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return modificationDate(path) }
        var newest: Date?
        for n in names where !excluding.contains(n) && n != ".DS_Store" {
            if let d = modificationDate("\(path)/\(n)"), d > (newest ?? .distantPast) { newest = d }
        }
        return newest ?? modificationDate(path)
    }

    public static func children(_ path: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
            .filter { $0 != ".DS_Store" }
            .sorted()
            .map { "\(path)/\($0)" }
    }

    public static func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    public static func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
}

public enum ByteFormat {
    public static func string(_ bytes: Int64) -> String {
        if bytes <= 0 { return "Zero KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Parses Docker-style sizes like "1.23GB", "512MB (40%)", "0B".
    public static func parse(_ text: String) -> Int64 {
        let s = text.split(separator: " ").first.map(String.init) ?? text
        let scanner = Foundation.Scanner(string: s)
        guard let value = scanner.scanDouble() else { return 0 }
        let unit = s[s.index(s.startIndex, offsetBy: scanner.currentIndex.utf16Offset(in: s))...].uppercased()
        let mult: Double
        switch unit {
        case "KB", "K", "KIB": mult = 1_000
        case "MB", "M", "MIB": mult = 1_000_000
        case "GB", "G", "GIB": mult = 1_000_000_000
        case "TB", "T", "TIB": mult = 1_000_000_000_000
        default: mult = 1
        }
        return Int64(value * mult)
    }
}

public extension String {
    /// "~/Projects/foo" style display path.
    var abbreviatingHome: String {
        let h = NSHomeDirectory()
        return hasPrefix(h) ? "~" + dropFirst(h.count) : self
    }
    var lastPathComponent: String { (self as NSString).lastPathComponent }
    var deletingLastPathComponent: String { (self as NSString).deletingLastPathComponent }
}

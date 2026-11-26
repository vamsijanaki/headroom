import Foundation

public enum SafetyError: Error, LocalizedError {
    case refused(String, String)
    public var errorDescription: String? {
        switch self {
        case .refused(let path, let why): return "Refused to touch \(path.abbreviatingHome): \(why)"
        }
    }
}

/// Last line of defence before anything leaves the disk. Every trash or delete goes through `check`.
public enum Safety {
    private final class Roots: @unchecked Sendable {
        let lock = NSLock()
        var extra: [String] = []
    }
    private static let roots = Roots()

    /// Scan roots chosen by the user (may live outside the home folder, e.g. an external volume).
    public static func setUserRoots(_ paths: [String]) {
        roots.lock.lock(); roots.extra = paths.map(normalize); roots.lock.unlock()
    }
    static var userRoots: [String] {
        roots.lock.lock(); defer { roots.lock.unlock() }; return roots.extra
    }

    static func normalize(_ p: String) -> String {
        var s = (p as NSString).standardizingPath
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// Folders that are never removed themselves, whatever a scanner says.
    public static var protectedPaths: Set<String> {
        let h = normalize(NSHomeDirectory())
        var set: Set<String> = ["/", "/Users", "/System", "/Library", "/Applications", "/private", "/usr", "/opt", "/opt/homebrew", "/Volumes", h]
        for sub in ["Library", "Library/Application Support", "Library/Caches", "Library/Developer", "Library/Developer/Xcode",
                    "Library/Developer/CoreSimulator", "Library/Keychains", "Library/Mobile Documents", "Library/Containers",
                    "Library/Android", "Library/Android/sdk", "Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music",
                    "Projects", "Developer", "Code", "src", ".ssh", ".gnupg", ".config", ".claude", ".android", ".gradle",
                    ".cargo", ".rustup", ".nvm", ".cache", ".local", ".local/share", "go", ".Trash"] {
            set.insert("\(h)/\(sub)")
        }
        for r in userRoots { set.insert(r) }
        return set
    }

    /// Throws unless `path` is something we may move to the Trash or delete.
    public static func check(_ rawPath: String) throws {
        guard rawPath.hasPrefix("/") else { throw SafetyError.refused(rawPath, "not an absolute path") }
        if rawPath.split(separator: "/").contains("..") { throw SafetyError.refused(rawPath, "path contains ..") }
        let path = normalize(rawPath)
        guard FileManager.default.fileExists(atPath: path) || isSymlink(path) else {
            throw SafetyError.refused(path, "it no longer exists")
        }
        if protectedPaths.contains(path) { throw SafetyError.refused(path, "it is a protected folder") }

        // Resolve symlinks in the parent so a link can't smuggle us somewhere else; the item itself,
        // if it is a link, is removed as a link.
        let parent = (path as NSString).deletingLastPathComponent
        let resolvedParent = normalize((parent as NSString).resolvingSymlinksInPath)
        let resolved = resolvedParent + "/" + (path as NSString).lastPathComponent
        if protectedPaths.contains(resolved) { throw SafetyError.refused(path, "it resolves to a protected folder") }

        let home = normalize(NSHomeDirectory())
        let allowedRoots = [home] + userRoots
        guard let root = allowedRoots.first(where: { resolved.hasPrefix($0 + "/") }) else {
            throw SafetyError.refused(path, "it is outside your home folder and your scan folders")
        }
        // Require at least two levels below the root (e.g. ~/.npm/_cacache, never ~/.npm).
        let depth = resolved.dropFirst(root.count).split(separator: "/").count
        if depth < 2 && !isKnownShallowCache(resolved) {
            throw SafetyError.refused(path, "it is too close to the top of \(root.abbreviatingHome)")
        }
    }

    static func isKnownShallowCache(_ path: String) -> Bool {
        let h = normalize(NSHomeDirectory())
        return ["\(h)/.npm", "\(h)/.pnpm-store", "\(h)/.bun", "\(h)/.yarn"].contains(path)
    }

    static func isSymlink(_ path: String) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
    }
}

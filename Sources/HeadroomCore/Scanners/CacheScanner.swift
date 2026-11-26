import Foundation

public struct CacheScanner: SectionScanner {
    public let section = SectionID.caches
    public init() {}

    struct Entry: Sendable {
        var id: String
        var name: String
        var symbol: String
        var tool: String?
        /// Resolves the cache folder(s). May call the tool itself.
        var paths: @Sendable () async -> [String]
        /// The tool's own clean command, used when the tool is installed.
        var command: CommandSpec?
        var note: String?
        var risk: Risk = .safe
    }

    static var entries: [Entry] {
        let h = NSHomeDirectory()
        return [
            Entry(id: "npm", name: "npm", symbol: "shippingbox", tool: "npm",
                  paths: { ["\(h)/.npm/_cacache"] },
                  command: CommandSpec("npm", ["cache", "clean", "--force"])),
            Entry(id: "pnpm", name: "pnpm store", symbol: "shippingbox", tool: "pnpm",
                  paths: {
                      if let p = await Shell.output("pnpm", ["store", "path"]) { return [p] }
                      return ["\(h)/Library/pnpm/store", "\(h)/.local/share/pnpm/store", "\(h)/.pnpm-store"]
                  },
                  command: CommandSpec("pnpm", ["store", "prune"]),
                  note: "`pnpm store prune` removes only packages no project references, so it frees less than the full size."),
            Entry(id: "yarn", name: "Yarn", symbol: "shippingbox", tool: "yarn",
                  paths: {
                      if let p = await Shell.output("yarn", ["cache", "dir"]), p.hasPrefix("/") { return [p] }
                      return ["\(h)/Library/Caches/Yarn"]
                  },
                  command: CommandSpec("yarn", ["cache", "clean"])),
            Entry(id: "bun", name: "Bun", symbol: "shippingbox", tool: "bun",
                  paths: { ["\(h)/.bun/install/cache"] },
                  command: CommandSpec("bun", ["pm", "cache", "rm"])),
            Entry(id: "homebrew", name: "Homebrew", symbol: "mug", tool: "brew",
                  paths: {
                      if let p = await Shell.output("brew", ["--cache"]) { return [p] }
                      return ["\(h)/Library/Caches/Homebrew"]
                  },
                  command: CommandSpec("brew", ["cleanup", "--prune=all"], timeout: 900),
                  note: "Also removes old versions of installed formulae."),
            Entry(id: "cocoapods", name: "CocoaPods", symbol: "leaf", tool: "pod",
                  paths: { ["\(h)/Library/Caches/CocoaPods"] },
                  command: CommandSpec("pod", ["cache", "clean", "--all"])),
            Entry(id: "uv", name: "uv", symbol: "chevron.left.forwardslash.chevron.right", tool: "uv",
                  paths: {
                      if let p = await Shell.output("uv", ["cache", "dir"]) { return [p] }
                      return ["\(h)/.cache/uv"]
                  },
                  command: CommandSpec("uv", ["cache", "clean"])),
            Entry(id: "pip", name: "pip", symbol: "chevron.left.forwardslash.chevron.right", tool: "pip3",
                  paths: { ["\(h)/Library/Caches/pip"] },
                  command: CommandSpec("pip3", ["cache", "purge"])),
            Entry(id: "gradle", name: "Gradle", symbol: "gearshape.2", tool: nil,
                  paths: { ["\(h)/.gradle/caches", "\(h)/.gradle/wrapper/dists"] },
                  command: nil,
                  note: "Gradle has no clean command; the folders go to the Trash. Stop Gradle daemons first (`gradle --stop`)."),
            Entry(id: "go-mod", name: "Go modules", symbol: "g.circle", tool: "go",
                  paths: {
                      if let p = await Shell.output("go", ["env", "GOMODCACHE"]) { return [p] }
                      return ["\(h)/go/pkg/mod"]
                  },
                  command: CommandSpec("go", ["clean", "-modcache"])),
            Entry(id: "go-build", name: "Go build cache", symbol: "g.circle", tool: "go",
                  paths: {
                      if let p = await Shell.output("go", ["env", "GOCACHE"]) { return [p] }
                      return ["\(h)/Library/Caches/go-build"]
                  },
                  command: CommandSpec("go", ["clean", "-cache"])),
            Entry(id: "cargo", name: "Cargo registry", symbol: "gearshape", tool: nil,
                  paths: { ["\(h)/.cargo/registry/cache", "\(h)/.cargo/registry/src", "\(h)/.cargo/git/checkouts"] },
                  command: nil,
                  note: "Downloaded crate sources. Cargo fetches them again on the next build."),
            Entry(id: "playwright", name: "Playwright browsers", symbol: "theatermasks", tool: nil,
                  paths: { ["\(h)/Library/Caches/ms-playwright"] }, command: nil, risk: .moderate),
            Entry(id: "puppeteer", name: "Puppeteer browsers", symbol: "theatermasks", tool: nil,
                  paths: { ["\(h)/.cache/puppeteer"] }, command: nil, risk: .moderate),
            Entry(id: "electron", name: "Electron downloads", symbol: "bolt", tool: nil,
                  paths: { ["\(h)/Library/Caches/electron", "\(h)/Library/Caches/electron-builder"] }, command: nil),
            Entry(id: "node-gyp", name: "node-gyp headers", symbol: "wrench.and.screwdriver", tool: nil,
                  paths: { ["\(h)/Library/Caches/node-gyp"] }, command: nil),
            Entry(id: "react-native", name: "React Native", symbol: "atom", tool: nil,
                  paths: { ["\(h)/Library/Caches/ReactNative"] }, command: nil),
            Entry(id: "jetbrains", name: "JetBrains IDE caches", symbol: "curlybraces", tool: nil,
                  paths: { ["\(h)/Library/Caches/JetBrains"] }, command: nil),
            Entry(id: "cypress", name: "Cypress", symbol: "checkmark.seal", tool: nil,
                  paths: { ["\(h)/Library/Caches/Cypress"] }, command: nil, risk: .moderate),
        ]
    }

    public func scan(progress: @escaping ProgressHandler) async throws -> SectionReport {
        var report = SectionReport(section: section)
        let entries = Self.entries
        progress("Finding cache folders…", 0)

        // Resolve paths concurrently (some call the tool).
        let resolved: [(Entry, [String])] = await withTaskGroup(of: (Int, [String]).self) { group in
            for (i, e) in entries.enumerated() { group.addTask { (i, await e.paths()) } }
            var out = Array(repeating: [String](), count: entries.count)
            for await (i, p) in group { out[i] = p.filter { FileSize.exists($0) } }
            return entries.indices.map { (entries[$0], out[$0]) }
        }.filter { !$0.1.isEmpty }

        let allPaths = resolved.flatMap(\.1)
        let sizes = await FileSize.of(allPaths) { done, total in
            progress("Measuring caches (\(done)/\(total))", Double(done) / Double(max(total, 1)))
        }
        try Task.checkCancellation()

        for (e, paths) in resolved {
            let bytes = paths.reduce(Int64(0)) { $0 + (sizes[$1] ?? 0) }
            guard bytes > 0 else { continue }
            let toolInstalled = e.tool.map { Shell.which($0) != nil } ?? false
            let action: CleanAction = (toolInstalled && e.command != nil) ? .command(e.command!) : .trash(paths)
            var badges: [Badge] = []
            if case .command = action { badges.append(Badge("Own command", .info)) }
            report.items.append(CleanupItem(
                id: "cache.\(e.id)", section: section, title: e.name,
                subtitle: paths.map(\.abbreviatingHome).joined(separator: ", "),
                path: paths.first, bytes: bytes,
                lastModified: paths.compactMap { FileSize.modificationDate($0) }.max(),
                symbol: e.symbol, badges: badges, risk: e.risk, action: action, note: e.note))
        }
        report.items.sort { $0.bytes > $1.bytes }
        report.info = [InfoRow("Caches found", "\(report.items.count)")]
        progress("Done", 1)
        return report
    }
}

import Foundation

public struct JunkKind: Hashable, Sendable {
    public var label: String
    public var symbol: String
    public var risk: Risk
    public var rebuild: String
}

public struct ProjectScanner: SectionScanner {
    public let section = SectionID.projects
    public var roots: [String]
    public var maxDepth: Int
    public init(roots: [String], maxDepth: Int = 9) { self.roots = roots; self.maxDepth = maxDepth }

    static let skipNames: Set<String> = [".git", ".hg", ".svn", "Library", "Applications", ".Trash", ".idea", ".vscode",
                                         "Pictures", "Movies", "Music", ".cache", ".npm", ".pnpm-store"]
    static let skipExtensions: Set<String> = ["app", "xcarchive", "photoslibrary", "framework", "xcframework",
                                              "bundle", "xcassets", "playground", "dSYM"]

    /// Decides whether a folder is regenerable junk, using the files next to it as evidence.
    public static func classify(name: String, parentName: String, siblings: Set<String>) -> JunkKind? {
        let gradle = !siblings.isDisjoint(with: ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts", "gradlew"])
        switch name {
        case "node_modules":
            return JunkKind(label: "node_modules", symbol: "shippingbox", risk: .safe, rebuild: "npm/pnpm/yarn install")
        case "Pods" where siblings.contains("Podfile") || siblings.contains("Podfile.lock"):
            return JunkKind(label: "CocoaPods", symbol: "leaf", risk: .safe, rebuild: "pod install")
        case "build" where gradle:
            return JunkKind(label: "Gradle build output", symbol: "gearshape.2", risk: .safe, rebuild: "./gradlew build")
        case "build" where parentName == "ios" || siblings.contains(where: { $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") }):
            return JunkKind(label: "Xcode build output", symbol: "hammer", risk: .safe, rebuild: "Build in Xcode")
        case "build" where siblings.contains("pubspec.yaml"):
            return JunkKind(label: "Flutter build output", symbol: "bird", risk: .safe, rebuild: "flutter build")
        case ".gradle" where gradle:
            return JunkKind(label: "Gradle project cache", symbol: "gearshape.2", risk: .safe, rebuild: "./gradlew build")
        case ".cxx" where gradle:
            return JunkKind(label: "Android native build", symbol: "gearshape.2", risk: .safe, rebuild: "./gradlew build")
        case ".next", ".nuxt", ".svelte-kit", ".turbo", ".parcel-cache", ".angular", ".docusaurus", ".expo":
            return JunkKind(label: "\(name) cache", symbol: "bolt", risk: .safe, rebuild: "Next build or dev run")
        case "dist" where siblings.contains("package.json"):
            return JunkKind(label: "dist (build output)", symbol: "archivebox", risk: .safe, rebuild: "npm run build")
        case "target" where siblings.contains("Cargo.toml"):
            return JunkKind(label: "Rust target", symbol: "gearshape", risk: .safe, rebuild: "cargo build")
        case "target" where siblings.contains("pom.xml") || siblings.contains("build.sbt"):
            return JunkKind(label: "JVM target", symbol: "cup.and.saucer", risk: .safe, rebuild: "mvn package")
        case "DerivedData":
            return JunkKind(label: "DerivedData", symbol: "hammer", risk: .safe, rebuild: "Build in Xcode")
        case ".dart_tool" where siblings.contains("pubspec.yaml"):
            return JunkKind(label: "Dart tool cache", symbol: "bird", risk: .safe, rebuild: "flutter pub get")
        case ".venv", "venv":
            guard !siblings.isDisjoint(with: ["pyproject.toml", "requirements.txt", "setup.py", "uv.lock", "Pipfile"]) else { return nil }
            return JunkKind(label: "Python virtualenv", symbol: "chevron.left.forwardslash.chevron.right", risk: .moderate, rebuild: "uv sync / pip install")
        default:
            return nil
        }
    }

    struct Found: Sendable { var path: String; var kind: JunkKind }

    func walk(_ dir: String, depth: Int, out: inout [Found]) {
        if Task.isCancelled { return }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        let siblings = Set(names)
        let parentName = dir.lastPathComponent
        for n in names {
            let path = dir + "/" + n
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            if let kind = Self.classify(name: n, parentName: parentName, siblings: siblings) {
                out.append(Found(path: path, kind: kind))
                continue
            }
            if Self.skipNames.contains(n) || Self.skipExtensions.contains((n as NSString).pathExtension) { continue }
            if depth < maxDepth { walk(path, depth: depth + 1, out: &out) }
        }
    }

    public struct ProjectInfo: Sendable {
        public var path: String
        public var lastActivity: Date?
        public var packageManager: String?
    }

    static func projectRoot(for junk: String, within root: String) -> String {
        var dir = junk.deletingLastPathComponent
        let start = dir
        while dir.hasPrefix(root) && dir.count >= root.count {
            if FileSize.exists(dir + "/.git") { return dir }
            if dir == root { break }
            dir = dir.deletingLastPathComponent
        }
        // No git repo: use the parent, stepping out of ios/ and android/ subfolders.
        var project = start
        // Step out of platform subfolders: rn/android/app → rn, rn/ios → rn. A project that is itself named "app" stays put.
        while project.count > root.count {
            let name = project.lastPathComponent, parent = project.deletingLastPathComponent
            if name == "app" && parent.lastPathComponent == "android" { project = parent; continue }
            if ["ios", "android", "macos"].contains(name) { project = parent; continue }
            break
        }
        return project
    }

    static func projectInfo(_ path: String) -> ProjectInfo {
        let ignore: Set<String> = ["node_modules", ".git", ".next", ".turbo", "dist", "build", "Pods", "target", ".DS_Store"]
        var dates: [Date] = []
        if let d = FileSize.newestChildDate(path, excluding: ignore) { dates.append(d) }
        for g in [".git/logs/HEAD", ".git/index", ".git/FETCH_HEAD"] {
            if let d = FileSize.modificationDate(path + "/" + g) { dates.append(d) }
        }
        let pm: String?
        if FileSize.exists(path + "/pnpm-lock.yaml") { pm = "pnpm" }
        else if FileSize.exists(path + "/yarn.lock") { pm = "Yarn" }
        else if FileSize.exists(path + "/bun.lockb") || FileSize.exists(path + "/bun.lock") { pm = "Bun" }
        else if FileSize.exists(path + "/package-lock.json") { pm = "npm" }
        else { pm = nil }
        return ProjectInfo(path: path, lastActivity: dates.max(), packageManager: pm)
    }

    public func scan(progress: @escaping ProgressHandler) async throws -> SectionReport {
        var report = SectionReport(section: section)
        let roots = self.roots.filter { FileSize.isDirectory($0) }
        if roots.isEmpty {
            report.notes.append("None of the scan folders exist. Add a folder in Settings.")
            return report
        }
        progress("Looking for dependency and build folders…", nil)

        // Walk each top-level folder of each root in parallel.
        var found: [(Found, String)] = []
        await withTaskGroup(of: [(Found, String)].self) { group in
            for root in roots {
                let top = FileSize.children(root)
                // Junk directly inside the root itself.
                group.addTask {
                    var out: [Found] = []
                    let names = Set(top.map(\.lastPathComponent))
                    for t in top where FileSize.isDirectory(t) {
                        if let k = Self.classify(name: t.lastPathComponent, parentName: root.lastPathComponent, siblings: names) {
                            out.append(Found(path: t, kind: k))
                        }
                    }
                    return out.map { ($0, root) }
                }
                for t in top where FileSize.isDirectory(t) {
                    let name = t.lastPathComponent
                    let names = Set(top.map(\.lastPathComponent))
                    if Self.classify(name: name, parentName: root.lastPathComponent, siblings: names) != nil { continue }
                    if Self.skipNames.contains(name) { continue }
                    group.addTask {
                        var out: [Found] = []
                        walk(t, depth: 1, out: &out)
                        return out.map { ($0, root) }
                    }
                }
            }
            for await chunk in group {
                found += chunk
                progress("Found \(found.count) folders…", nil)
            }
        }
        try Task.checkCancellation()

        let sizes = await FileSize.of(found.map(\.0.path)) { done, total in
            progress("Measuring \(done) of \(total)", Double(done) / Double(max(total, 1)))
        }
        try Task.checkCancellation()

        var infos: [String: ProjectInfo] = [:]
        let now = Date()
        var npmYarnBytes: Int64 = 0
        var npmYarnProjects = Set<String>()
        for (f, root) in found {
            let bytes = sizes[f.path] ?? 0
            guard bytes > 0 else { continue }
            let proj = Self.projectRoot(for: f.path, within: root)
            let info = infos[proj] ?? Self.projectInfo(proj)
            infos[proj] = info
            let rel = f.path.hasPrefix(proj + "/") ? String(f.path.dropFirst(proj.count + 1)) : f.path.lastPathComponent
            var badges: [Badge] = []
            if let d = info.lastActivity {
                let days = now.timeIntervalSince(d) / 86_400
                if days > 180 { badges.append(Badge("Inactive \(Int(days / 30)) mo", .warning)) }
                else if days > 60 { badges.append(Badge("Quiet \(Int(days / 30)) mo", .neutral)) }
            }
            if f.kind.label == "node_modules", let pm = info.packageManager, pm == "npm" || pm == "Yarn" {
                npmYarnBytes += bytes; npmYarnProjects.insert(proj)
            }
            report.items.append(CleanupItem(
                id: f.path, section: section, title: rel, subtitle: f.kind.label + " · rebuild with " + f.kind.rebuild,
                path: f.path, bytes: bytes, lastModified: info.lastActivity,
                group: proj, groupDetail: [proj.abbreviatingHome, info.packageManager].compactMap { $0 }.joined(separator: " · "),
                groupDate: info.lastActivity, symbol: f.kind.symbol, badges: badges, risk: f.kind.risk,
                action: .trash([f.path])))
        }
        report.items.sort { $0.bytes > $1.bytes }
        report.info = [
            InfoRow("Projects", "\(Set(report.items.compactMap(\.group)).count)"),
            InfoRow("Folders", "\(report.items.count)"),
            InfoRow("Scanned", roots.map(\.abbreviatingHome).joined(separator: ", ")),
        ]
        if npmYarnBytes > 500_000_000 {
            report.tips.append("""
            \(npmYarnProjects.count) projects use npm or Yarn and hold \(ByteFormat.string(npmYarnBytes)) of node_modules. \
            pnpm keeps one copy of each package on disk and hard-links it into every project, which usually cuts this by more than half. \
            To convert a project: `corepack enable pnpm && pnpm import && rm -rf node_modules && pnpm install`.
            """)
        }
        progress("Done", 1)
        return report
    }
}

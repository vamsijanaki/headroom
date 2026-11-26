import Foundation

public struct RuntimeInfo: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public var name: String
    public var symbol: String
    public var version: String?
    public var path: String?
    public var manager: String?
    /// Other installed versions (e.g. nvm, rbenv, uv), with sizes when cheap to measure.
    public var versions: [String]
    public var note: String?

    public init(name: String, symbol: String, version: String? = nil, path: String? = nil, manager: String? = nil, versions: [String], note: String? = nil) {
        self.name = name; self.symbol = symbol; self.version = version; self.path = path; self.manager = manager; self.versions = versions; self.note = note
    }
}

public struct ListeningPort: Identifiable, Hashable, Sendable {
    public var id: String { "\(pid):\(port)" }
    public var port: Int
    public var address: String
    public var pid: Int32
    public var process: String
    public var command: String
    public var cwd: String?
    public var uptime: String?
    public var uptimeSeconds: Int
    public var kind: Kind
    public enum Kind: String, Sendable { case devServer = "Dev server", database = "Database", app = "App", system = "System" }
    /// A dev server running for more than a day: probably forgotten.
    public var isStray: Bool { kind == .devServer && uptimeSeconds > 86_400 }

    public init(port: Int, address: String, pid: Int32, process: String, command: String, cwd: String? = nil, uptime: String? = nil, uptimeSeconds: Int, kind: Kind) {
        self.port = port; self.address = address; self.pid = pid; self.process = process; self.command = command; self.cwd = cwd; self.uptime = uptime; self.uptimeSeconds = uptimeSeconds; self.kind = kind
    }
}

public struct DevEnvReport: Sendable {
    public var runtimes: [RuntimeInfo] = []
    public var ports: [ListeningPort] = []
    public var oldNodeVersions: [CleanupItem] = []

    public init(runtimes: [RuntimeInfo] = [], ports: [ListeningPort] = [], oldNodeVersions: [CleanupItem] = []) {
        self.runtimes = runtimes; self.ports = ports; self.oldNodeVersions = oldNodeVersions
    }
}

public enum DevEnvScanner {
    public static func scan(progress: @escaping ProgressHandler) async -> DevEnvReport {
        progress("Checking runtimes and ports…", nil)
        async let runtimes = runtimes()
        async let ports = listeningPorts()
        async let nodeItems = nodeVersionItems()
        let r = DevEnvReport(runtimes: await runtimes, ports: await ports, oldNodeVersions: await nodeItems)
        progress("Done", 1)
        return r
    }

    static func firstLine(_ s: String?) -> String? { s?.split(separator: "\n").first.map { String($0).trimmingCharacters(in: .whitespaces) } }

    static func runtimes() async -> [RuntimeInfo] {
        let h = NSHomeDirectory()
        async let node = Shell.output("node", ["--version"])
        async let python = Shell.output("python3", ["--version"])
        async let uvPy = Shell.output("uv", ["python", "list", "--only-installed"], timeout: 20)
        async let ruby = Shell.output("ruby", ["--version"])
        async let rbenv = Shell.output("rbenv", ["versions", "--bare"])
        async let java = Shell.run("/usr/libexec/java_home", ["-V"], timeout: 10)
        async let javaVersion = Shell.run("java", ["-version"], timeout: 10)
        async let xcode = Shell.output("xcodebuild", ["-version"])
        async let xcodePath = Shell.output("xcode-select", ["-p"])
        async let go = Shell.output("go", ["version"])
        async let rust = Shell.output("rustc", ["--version"])
        async let bun = Shell.output("bun", ["--version"])
        async let deno = Shell.output("deno", ["--version"])
        async let brew = Shell.output("brew", ["--version"])
        async let docker = Shell.output("docker", ["--version"])
        async let git = Shell.output("git", ["--version"])
        async let pnpm = Shell.output("pnpm", ["--version"])

        var list: [RuntimeInfo] = []
        let nvmVersions = FileSize.children("\(h)/.nvm/versions/node").map(\.lastPathComponent).sorted { compareVersions($0, $1) == .orderedDescending }
        let fnmVersions = (FileSize.children("\(h)/Library/Application Support/fnm/node-versions") + FileSize.children("\(h)/.local/share/fnm/node-versions")).map(\.lastPathComponent)
        let voltaVersions = FileSize.children("\(h)/.volta/tools/image/node").map(\.lastPathComponent)
        let nodeManager = !nvmVersions.isEmpty ? "nvm" : !fnmVersions.isEmpty ? "fnm" : !voltaVersions.isEmpty ? "Volta" : nil
        list.append(RuntimeInfo(name: "Node.js", symbol: "hexagon", version: await node, path: Shell.which("node"), manager: nodeManager,
                                versions: nvmVersions + fnmVersions + voltaVersions,
                                note: await pnpm.map { "pnpm \($0)" }))

        var uvVersions: [String] = []
        for line in (await uvPy)?.split(separator: "\n") ?? [] {
            if let v = line.split(separator: " ").first.map(String.init), !uvVersions.contains(v) { uvVersions.append(v) }
        }
        let pyenv = FileSize.children("\(h)/.pyenv/versions").map(\.lastPathComponent)
        list.append(RuntimeInfo(name: "Python", symbol: "chevron.left.forwardslash.chevron.right", version: await python, path: Shell.which("python3"),
                                manager: !uvVersions.isEmpty ? "uv" : !pyenv.isEmpty ? "pyenv" : nil, versions: uvVersions + pyenv, note: nil))

        let rb = (await rbenv)?.split(separator: "\n").map(String.init) ?? []
        list.append(RuntimeInfo(name: "Ruby", symbol: "diamond", version: firstLine(await ruby), path: Shell.which("ruby"),
                                manager: rb.isEmpty ? nil : "rbenv", versions: rb, note: nil))

        var javaVersions: [String] = []
        if let j = try? await java {
            // java_home -V prints to stderr: "    17.0.12 (arm64) "Homebrew" - "OpenJDK 17" /path"
            javaVersions = (j.stderr + j.stdout).split(separator: "\n").compactMap { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                guard let first = t.first, first.isNumber else { return nil }
                return t.split(separator: " ").first.map(String.init)
            }
        }
        let javaLine = (try? await javaVersion).flatMap { firstLine($0.stderr.isEmpty ? $0.stdout : $0.stderr) }
        list.append(RuntimeInfo(name: "Java", symbol: "cup.and.saucer", version: javaLine ?? javaVersions.first, path: Shell.which("java"),
                                manager: nil, versions: javaVersions, note: nil))

        list.append(RuntimeInfo(name: "Xcode", symbol: "hammer", version: (await xcode)?.replacingOccurrences(of: "\n", with: " · "),
                                path: await xcodePath, manager: nil, versions: [], note: nil))

        if let sdk = AndroidScanner.sdkRoot {
            let platforms = FileSize.children(sdk + "/platforms").map(\.lastPathComponent)
            let bt = FileSize.children(sdk + "/build-tools").map(\.lastPathComponent)
            list.append(RuntimeInfo(name: "Android SDK", symbol: "apps.iphone", version: platforms.sorted { compareVersions($0, $1) == .orderedDescending }.first,
                                    path: sdk, manager: nil, versions: platforms, note: bt.isEmpty ? nil : "Build tools " + bt.joined(separator: ", ")))
        }
        if let g = await go { list.append(RuntimeInfo(name: "Go", symbol: "g.circle", version: g.replacingOccurrences(of: "go version ", with: ""), path: Shell.which("go"), versions: [])) }
        if let r = await rust { list.append(RuntimeInfo(name: "Rust", symbol: "gearshape", version: r, path: Shell.which("rustc"), versions: [])) }
        if let b = await bun { list.append(RuntimeInfo(name: "Bun", symbol: "hare", version: b, path: Shell.which("bun"), versions: [])) }
        if let d = firstLine(await deno) { list.append(RuntimeInfo(name: "Deno", symbol: "tortoise", version: d, path: Shell.which("deno"), versions: [])) }
        if let b = firstLine(await brew) { list.append(RuntimeInfo(name: "Homebrew", symbol: "mug", version: b, path: Shell.which("brew"), versions: [])) }
        if let d = await docker { list.append(RuntimeInfo(name: "Docker", symbol: "cube.box", version: d, path: Shell.which("docker"), versions: [])) }
        if let g = await git { list.append(RuntimeInfo(name: "Git", symbol: "arrow.triangle.branch", version: g, path: Shell.which("git"), versions: [])) }
        return list
    }

    /// Old nvm Node versions are often several hundred MB each.
    static func nodeVersionItems() async -> [CleanupItem] {
        let base = NSHomeDirectory() + "/.nvm/versions/node"
        let dirs = FileSize.children(base).filter(FileSize.isDirectory)
        guard dirs.count > 1 else { return [] }
        let current = await Shell.output("node", ["--version"])
        let defaultAlias = (try? String(contentsOfFile: NSHomeDirectory() + "/.nvm/alias/default", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sizes = await FileSize.of(dirs)
        return dirs.map { d in
            let v = d.lastPathComponent
            let inUse = v == current || (defaultAlias.map { v.hasPrefix("v" + $0.trimmingCharacters(in: CharacterSet(charactersIn: "v"))) } ?? false)
            return CleanupItem(id: d, section: .devEnv, title: "Node \(v)", subtitle: d.abbreviatingHome, path: d, bytes: sizes[d] ?? 0,
                               lastModified: FileSize.modificationDate(d), group: "nvm Node versions", symbol: "hexagon",
                               badges: inUse ? [Badge("Current", .good)] : [], risk: .moderate, action: .trash([d]),
                               blockedReason: inUse ? "This is your current or default Node" : nil)
        }
    }

    static func listeningPorts() async -> [ListeningPort] {
        guard let out = await Shell.output("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"], timeout: 15) else { return [] }
        var entries: [(Int32, String, String)] = [] // pid, cmd, address
        var pid: Int32 = 0, cmd = ""
        for line in out.split(separator: "\n") {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())
            switch tag {
            case "p": pid = Int32(value) ?? 0
            case "c": cmd = value
            case "n": entries.append((pid, cmd, value))
            default: break
            }
        }
        let pids = Array(Set(entries.map(\.0))).filter { $0 > 0 }
        guard !pids.isEmpty else { return [] }
        let pidList = pids.map(String.init).joined(separator: ",")
        async let psOut = Shell.output("/bin/ps", ["-o", "pid=,etime=,command=", "-p", pidList])
        async let cwdOut = Shell.output("/usr/sbin/lsof", ["-a", "-d", "cwd", "-p", pidList, "-F", "pn"], timeout: 15)

        var info: [Int32: (String, String)] = [:]
        for line in (await psOut ?? "").split(separator: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            if parts.count == 3, let p = Int32(parts[0]) { info[p] = (String(parts[1]), String(parts[2])) }
        }
        var cwds: [Int32: String] = [:]
        var cur: Int32 = 0
        for line in (await cwdOut ?? "").split(separator: "\n") {
            if line.hasPrefix("p") { cur = Int32(line.dropFirst()) ?? 0 }
            if line.hasPrefix("n") { cwds[cur] = String(line.dropFirst()) }
        }

        var seen = Set<String>()
        var ports: [ListeningPort] = []
        for (p, c, addr) in entries {
            guard let colon = addr.lastIndex(of: ":"), let port = Int(addr[addr.index(after: colon)...]) else { continue }
            let key = "\(p):\(port)"
            if seen.contains(key) { continue }
            seen.insert(key)
            let (etime, command) = info[p] ?? ("", c)
            let cwd = cwds[p]
            ports.append(ListeningPort(port: port, address: String(addr[..<colon]), pid: p, process: c, command: command,
                                       cwd: cwd == "/" ? nil : cwd, uptime: etime, uptimeSeconds: parseEtime(etime),
                                       kind: classify(process: c, command: command, cwd: cwd)))
        }
        return ports.sorted { ($0.kind == .devServer ? 0 : 1, $0.port) < ($1.kind == .devServer ? 0 : 1, $1.port) }
    }

    public static func classify(process: String, command: String, cwd: String?) -> ListeningPort.Kind {
        let p = process.lowercased(), c = command.lowercased()
        if ["postgres", "mysqld", "redis-ser", "redis-server", "mongod", "memcached"].contains(where: { p.hasPrefix($0) }) { return .database }
        if c.contains(".app/contents") || c.hasPrefix("/applications/") { return .app }
        if c.hasPrefix("/system/") || c.hasPrefix("/usr/libexec/") || c.hasPrefix("/usr/sbin/") { return .system }
        // First word of the process name, e.g. "node", "python3.12" → "python".
        let word = String(p.prefix { $0.isLetter || $0 == "-" })
        let devTokens: Set<String> = ["node", "next", "vite", "webpack", "bun", "deno", "python", "uvicorn", "gunicorn", "flask", "rails",
                                      "puma", "ruby", "php", "java", "gradle", "metro", "expo", "go", "air", "cargo", "hugo", "jekyll",
                                      "esbuild", "turbo", "wrangler", "workerd", "firecrawl-local", "caddy", "nginx", "httpd", "ngrok"]
        if devTokens.contains(word) || devTokens.contains(where: { word.hasPrefix($0 + "-") }) { return .devServer }
        if let cwd, cwd.hasPrefix(NSHomeDirectory() + "/"), !c.hasPrefix("/system") && !c.hasPrefix("/usr/libexec") { return .devServer }
        return .system
    }

    /// ps etime: [[dd-]hh:]mm:ss
    public static func parseEtime(_ s: String) -> Int {
        var days = 0
        var rest = Substring(s)
        if let dash = rest.firstIndex(of: "-") { days = Int(rest[..<dash]) ?? 0; rest = rest[rest.index(after: dash)...] }
        let parts = rest.split(separator: ":").compactMap { Int($0) }
        var secs = 0
        for p in parts { secs = secs * 60 + p }
        return days * 86_400 + secs
    }
}

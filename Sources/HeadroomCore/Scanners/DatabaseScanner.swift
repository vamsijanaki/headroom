import Foundation

public struct DatabaseInfo: Identifiable, Hashable, Sendable {
    public var id: String { name + (oid ?? "") }
    public var name: String
    public var oid: String?
    public var bytes: Int64
    public var lastModified: Date?
    public var isSystem: Bool
    /// Set only when the server is running and positively identified.
    public var dropTarget: DatabaseTarget?

    public init(name: String, oid: String? = nil, bytes: Int64, lastModified: Date? = nil, isSystem: Bool, dropTarget: DatabaseTarget? = nil) {
        self.name = name; self.oid = oid; self.bytes = bytes; self.lastModified = lastModified; self.isSystem = isSystem; self.dropTarget = dropTarget
    }
}

public struct DatabaseServer: Identifiable, Hashable, Sendable {
    public var id: String { engine.rawValue + ":" + (dataDirectory ?? name) }
    public var engine: DatabaseTarget.Engine
    public var name: String
    public var source: String
    public var version: String?
    public var dataDirectory: String?
    public var port: Int?
    public var isRunning: Bool
    public var pid: Int32?
    /// True when we connected and the server reported this exact data directory.
    public var identified: Bool
    public var statusNote: String
    public var dataBytes: Int64
    public var databases: [DatabaseInfo]

    public init(engine: DatabaseTarget.Engine, name: String, source: String, version: String? = nil, dataDirectory: String? = nil, port: Int? = nil, isRunning: Bool, pid: Int32? = nil, identified: Bool, statusNote: String, dataBytes: Int64, databases: [DatabaseInfo]) {
        self.engine = engine; self.name = name; self.source = source; self.version = version; self.dataDirectory = dataDirectory; self.port = port; self.isRunning = isRunning; self.pid = pid; self.identified = identified; self.statusNote = statusNote; self.dataBytes = dataBytes; self.databases = databases
    }
}

public enum DatabaseScanner {
    static let pgSystem: Set<String> = ["postgres", "template0", "template1"]
    static let mysqlSystem: Set<String> = ["mysql", "sys", "performance_schema", "information_schema"]

    struct Proc { var pid: Int32; var command: String }

    static func processes() async -> [Proc] {
        guard let out = await Shell.output("/bin/ps", ["-axo", "pid=,command="]) else { return [] }
        return out.split(separator: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let sp = t.firstIndex(of: " "), let pid = Int32(t[..<sp]) else { return nil }
            return Proc(pid: pid, command: String(t[sp...]).trimmingCharacters(in: .whitespaces))
        }
    }

    static func resolved(_ p: String) -> String {
        var s = ((p as NSString).resolvingSymlinksInPath as NSString).standardizingPath
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }

    public static func scan(progress: @escaping ProgressHandler) async -> [DatabaseServer] {
        progress("Looking for database servers…", nil)
        let procs = await processes()
        async let pg = postgresServers(procs: procs)
        async let my = mysqlServers(procs: procs)
        async let rd = redisServers(procs: procs)
        async let dk = dockerServers()
        let all = await pg + my + rd + dk
        progress("Done", 1)
        return all.sorted { ($0.isRunning ? 0 : 1, $0.engine.rawValue, $0.name) < ($1.isRunning ? 0 : 1, $1.engine.rawValue, $1.name) }
    }

    // MARK: PostgreSQL

    struct Candidate { var dir: String; var name: String; var source: String; var version: String?; var binaries: String? }

    static func dbnginEngines() -> [[String: Any]] {
        let plist = NSHomeDirectory() + "/Library/Application Support/com.tinyapp.DBngin/Data/DBEngines.plist"
        return (NSArray(contentsOfFile: plist) as? [[String: Any]]) ?? []
    }

    static func postgresCandidates(procs: [Proc]) -> [Candidate] {
        var list: [Candidate] = []
        for base in ["/opt/homebrew/var", "/usr/local/var"] {
            for p in FileSize.children(base) where p.lastPathComponent.hasPrefix("postgres") && FileSize.exists(p + "/PG_VERSION") {
                list.append(Candidate(dir: p, name: p.lastPathComponent, source: "Homebrew", version: nil, binaries: nil))
            }
        }
        for e in dbnginEngines() where (e["Type"] as? String) == "PostgreSQL" {
            if let dir = e["DBPath"] as? String {
                list.append(Candidate(dir: dir, name: (e["Name"] as? String) ?? dir.lastPathComponent, source: "DBngin",
                                      version: e["Version"] as? String, binaries: (e["Binaries"] as? String).map { $0 + "/bin" }))
            }
        }
        for p in FileSize.children(NSHomeDirectory() + "/Library/Application Support/Postgres") where p.lastPathComponent.hasPrefix("var-") {
            list.append(Candidate(dir: p, name: "Postgres.app " + p.lastPathComponent.dropFirst(4), source: "Postgres.app", version: nil,
                                  binaries: "/Applications/Postgres.app/Contents/Versions/latest/bin"))
        }
        // Running servers we don't know about yet.
        let known = Set(list.map { resolved($0.dir) })
        for p in procs where isPostmaster(p.command) {
            if let d = dataDirArg(p.command), !known.contains(resolved(d)) {
                list.append(Candidate(dir: d, name: d.lastPathComponent, source: "Other", version: nil, binaries: nil))
            }
        }
        return list
    }

    static func isPostmaster(_ command: String) -> Bool {
        let exe = command.split(separator: " ").first.map(String.init) ?? ""
        return (exe.hasSuffix("/postgres") || exe == "postgres") && command.contains(" -D ")
    }

    /// Value after `-D`, allowing spaces in the path (it runs to the next " -x" flag or the end).
    static func dataDirArg(_ command: String) -> String? {
        guard let r = command.range(of: " -D ") else { return nil }
        var rest = String(command[r.upperBound...])
        if let next = rest.range(of: " -", options: []) { rest = String(rest[..<next.lowerBound]) }
        rest = rest.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        return rest.isEmpty ? nil : rest
    }

    struct PostmasterPID { var pid: Int32; var dataDir: String; var port: Int; var socketDir: String? }

    static func readPostmasterPID(_ dir: String) -> PostmasterPID? {
        guard let text = try? String(contentsOfFile: dir + "/postmaster.pid", encoding: .utf8) else { return nil }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.count >= 4, let pid = Int32(lines[0]), let port = Int(lines[3]) else { return nil }
        let sock = lines.count > 4 && !lines[4].isEmpty ? lines[4] : nil
        return PostmasterPID(pid: pid, dataDir: lines[1], port: port, socketDir: sock)
    }

    static func psqlArgs(_ t: DatabaseTarget, user: String, sql: String) -> [String] {
        var a = ["-X", "-w", "-A", "-t", "-F", "\t", "-v", "ON_ERROR_STOP=1", "-p", String(t.port), "-U", user, "-d", "postgres", "-c", sql]
        if let s = t.socketDirectory { a = ["-h", s] + a }
        return a
    }

    static func psqlTool(_ binaries: String?) -> String {
        if let b = binaries, FileManager.default.isExecutableFile(atPath: b + "/psql") { return b + "/psql" }
        return "psql"
    }

    /// Runs SQL on the server and returns (user that worked, stdout). Tries the macOS user, then `postgres`.
    static func psql(_ t: DatabaseTarget, sql: String, tool: String = "psql") async throws -> (String, String) {
        var lastError = "couldn't connect"
        for user in [t.user, NSUserName(), "postgres"].compactMap({ $0 }) {
            do {
                let r = try await Shell.run(tool, psqlArgs(t, user: user, sql: sql), timeout: 20, env: ["PGCONNECT_TIMEOUT": "4"])
                if r.succeeded { return (user, r.stdout) }
                lastError = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                if !lastError.contains("role") && !lastError.contains("authentication") && !lastError.contains("password") { break }
            } catch { lastError = error.localizedDescription; break }
        }
        throw ShellError.failed("psql", 1, lastError)
    }

    static func postgresServers(procs: [Proc]) async -> [DatabaseServer] {
        let candidates = postgresCandidates(procs: procs)
        let postmasters = procs.filter { isPostmaster($0.command) }
        return await withTaskGroup(of: DatabaseServer.self) { group in
            for c in candidates { group.addTask { await postgresServer(c, postmasters: postmasters) } }
            var out: [DatabaseServer] = []
            for await s in group { out.append(s) }
            return out
        }
    }

    static func postgresServer(_ c: Candidate, postmasters: [Proc]) async -> DatabaseServer {
        let dir = resolved(c.dir)
        let version = c.version ?? (try? String(contentsOfFile: c.dir + "/PG_VERSION", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        var server = DatabaseServer(engine: .postgres, name: c.name, source: c.source, version: version, dataDirectory: c.dir,
                                    port: nil, isRunning: false, pid: nil, identified: false, statusNote: "Stopped",
                                    dataBytes: 0, databases: [])
        async let totalBytes = FileSize.of(c.dir)

        // Is a postmaster process running *with this data directory*? A stale postmaster.pid is not enough.
        let pm = readPostmasterPID(c.dir)
        let proc = postmasters.first { p in dataDirArg(p.command).map(resolved) == dir }
        if let proc {
            server.isRunning = true
            server.pid = proc.pid
            server.port = pm?.port
            if let pm, pm.pid == proc.pid {
                let target = DatabaseTarget(engine: .postgres, database: "", dataDirectory: c.dir, port: pm.port, socketDirectory: pm.socketDir, user: nil)
                do {
                    let tool = psqlTool(c.binaries)
                    let (user, reported) = try await psql(target, sql: "SHOW data_directory", tool: tool)
                    if resolved(reported.trimmingCharacters(in: .whitespacesAndNewlines)) == dir {
                        server.identified = true
                        server.statusNote = "Running on port \(pm.port) · verified"
                        var t = target; t.user = user
                        let (_, rows) = try await psql(t, sql: "SELECT datname, oid, pg_database_size(datname) FROM pg_database WHERE datallowconn ORDER BY 3 DESC", tool: tool)
                        for line in rows.split(separator: "\n") {
                            let f = line.split(separator: "\t").map(String.init)
                            guard f.count >= 3 else { continue }
                            var dt = t; dt.database = f[0]
                            let sys = pgSystem.contains(f[0])
                            server.databases.append(DatabaseInfo(
                                name: f[0], oid: f[1], bytes: Int64(f[2]) ?? 0,
                                lastModified: FileSize.newestChildDate(c.dir + "/base/" + f[1]),
                                isSystem: sys, dropTarget: sys ? nil : dt))
                        }
                    } else {
                        server.statusNote = "Port \(pm.port) answers for a different data directory. Not touching it."
                    }
                } catch {
                    server.statusNote = "Running on port \(pm.port), but couldn't sign in: \(error.localizedDescription.prefix(160))"
                }
            } else {
                server.statusNote = "Running, but its postmaster.pid doesn't match. Not touching it."
            }
        } else if pm != nil {
            server.statusNote = "Stopped (left a stale postmaster.pid)"
        }

        if !server.identified {
            // Offline view: sizes per database folder; names need the server running.
            let oids = FileSize.children(c.dir + "/base").filter { FileSize.isDirectory($0) && Int($0.lastPathComponent) != nil }
            let sizes = await FileSize.of(oids)
            for o in oids {
                let oid = o.lastPathComponent
                let builtin = ["1", "4", "5"].contains(oid)
                server.databases.append(DatabaseInfo(
                    name: builtin ? "System database (OID \(oid))" : "Database OID \(oid)", oid: oid,
                    bytes: sizes[o] ?? 0, lastModified: FileSize.newestChildDate(o), isSystem: builtin, dropTarget: nil))
            }
            server.databases.sort { $0.bytes > $1.bytes }
        }
        server.dataBytes = await totalBytes
        return server
    }

    // MARK: MySQL

    static func mysqlServers(procs: [Proc]) async -> [DatabaseServer] {
        var dirs: [(String, String, String)] = [] // dir, name, source
        for base in ["/opt/homebrew/var/mysql", "/usr/local/var/mysql"] where FileSize.isDirectory(base) {
            dirs.append((base, "mysql", "Homebrew"))
        }
        for e in dbnginEngines() where ((e["Type"] as? String) ?? "").lowercased().contains("mysql") || ((e["Type"] as? String) ?? "").lowercased().contains("maria") {
            if let d = e["DBPath"] as? String { dirs.append((d, (e["Name"] as? String) ?? "MySQL", "DBngin")) }
        }
        let mysqlds = procs.filter { $0.command.split(separator: " ").first?.hasSuffix("mysqld") == true }
        for p in mysqlds {
            if let d = flag("--datadir=", in: p.command), !dirs.contains(where: { resolved($0.0) == resolved(d) }) {
                dirs.append((d, d.lastPathComponent, "Other"))
            }
        }
        var out: [DatabaseServer] = []
        for (dir, name, source) in dirs {
            var s = DatabaseServer(engine: .mysql, name: name, source: source, version: nil, dataDirectory: dir, port: nil,
                                   isRunning: false, pid: nil, identified: false, statusNote: "Stopped", dataBytes: 0, databases: [])
            let proc = mysqlds.first { flag("--datadir=", in: $0.command).map(resolved) == resolved(dir) }
            var socket: String?
            if let proc {
                s.isRunning = true; s.pid = proc.pid
                s.port = flag("--port=", in: proc.command).flatMap(Int.init) ?? 3306
                socket = flag("--socket=", in: proc.command) ?? "/tmp/mysql.sock"
                if let r = try? await Shell.run("mysql", ["-u", "root", "-S", socket!, "-N", "-B", "-e", "SELECT @@datadir"], timeout: 10),
                   r.succeeded, resolved(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) == resolved(dir) {
                    s.identified = true
                    s.statusNote = "Running on port \(s.port!) · verified"
                } else {
                    s.statusNote = "Running on port \(s.port!), but couldn't sign in as root without a password"
                }
            }
            let dbDirs = FileSize.children(dir).filter { FileSize.isDirectory($0) && !$0.lastPathComponent.hasPrefix("#") }
            let sizes = await FileSize.of(dbDirs + [dir])
            s.dataBytes = sizes[dir] ?? 0
            for d in dbDirs {
                let n = d.lastPathComponent
                let sys = mysqlSystem.contains(n)
                let target = (s.identified && !sys)
                    ? DatabaseTarget(engine: .mysql, database: n, dataDirectory: dir, port: s.port ?? 3306, socketDirectory: socket, user: "root")
                    : nil
                s.databases.append(DatabaseInfo(name: n, oid: nil, bytes: sizes[d] ?? 0, lastModified: FileSize.newestChildDate(d),
                                                isSystem: sys, dropTarget: target))
            }
            s.databases.sort { $0.bytes > $1.bytes }
            out.append(s)
        }
        return out
    }

    static func flag(_ prefix: String, in command: String) -> String? {
        command.split(separator: " ").first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    // MARK: Redis

    static func redisServers(procs: [Proc]) async -> [DatabaseServer] {
        var out: [DatabaseServer] = []
        for p in procs where p.command.split(separator: " ").first?.hasSuffix("redis-server") == true {
            let addr = p.command.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let port = Int(addr.split(separator: ":").last ?? "") ?? 6379
            var dir: String?, file = "dump.rdb"
            if let r = await Shell.output("redis-cli", ["-p", String(port), "CONFIG", "GET", "dir"], timeout: 5) {
                dir = r.split(separator: "\n").last.map(String.init)
            }
            if let r = await Shell.output("redis-cli", ["-p", String(port), "CONFIG", "GET", "dbfilename"], timeout: 5) {
                file = r.split(separator: "\n").last.map(String.init) ?? file
            }
            var bytes: Int64 = 0
            if let dir { bytes = await FileSize.of(dir + "/" + file) }
            let source = p.command.contains("/opt/homebrew") ? "Homebrew" : p.command.contains("DBngin") ? "DBngin" : "Running process"
            out.append(DatabaseServer(engine: .redis, name: "redis :\(port)", source: source, version: nil, dataDirectory: dir,
                                      port: port, isRunning: true, pid: p.pid, identified: false,
                                      statusNote: "Running on port \(port). Redis has no per-database drop here.",
                                      dataBytes: bytes, databases: []))
        }
        return out
    }

    // MARK: Docker

    static func dockerServers() async -> [DatabaseServer] {
        guard Shell.which("docker") != nil,
              let out = await Shell.output("docker", ["ps", "-a", "--format", "{{.Names}}\t{{.Image}}\t{{.State}}\t{{.Ports}}"], timeout: 10)
        else { return [] }
        return out.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 3 else { return nil }
            let image = f[1].lowercased()
            let engine: DatabaseTarget.Engine? = image.contains("postgres") ? .postgres
                : (image.contains("mysql") || image.contains("mariadb")) ? .mysql : image.contains("redis") ? .redis : nil
            guard let engine else { return nil }
            return DatabaseServer(engine: engine, name: f[0], source: "Docker (\(f[1]))", version: nil, dataDirectory: nil, port: nil,
                                  isRunning: f[2] == "running", pid: nil, identified: false,
                                  statusNote: "Managed by Docker. Clean it up from the Docker section.", dataBytes: 0, databases: [])
        }
    }
}

/// Drops a database only after re-checking that the server is the one we identified.
public enum DatabaseDropper {
    public static func quoteIdentifier(_ name: String, quote: Character) -> String {
        let q = String(quote)
        return q + name.replacingOccurrences(of: q, with: q + q) + q
    }

    public static func drop(_ t: DatabaseTarget) async throws {
        switch t.engine {
        case .postgres:
            guard !DatabaseScanner.pgSystem.contains(t.database), !t.database.isEmpty else {
                throw SafetyError.refused(t.database, "system databases are never dropped")
            }
            let (_, reported) = try await DatabaseScanner.psql(t, sql: "SHOW data_directory")
            guard DatabaseScanner.resolved(reported.trimmingCharacters(in: .whitespacesAndNewlines)) == DatabaseScanner.resolved(t.dataDirectory) else {
                throw SafetyError.refused(t.dataDirectory, "the server on port \(t.port) is no longer the one that was scanned")
            }
            _ = try await DatabaseScanner.psql(t, sql: "DROP DATABASE \(quoteIdentifier(t.database, quote: "\""))")
        case .mysql:
            guard !DatabaseScanner.mysqlSystem.contains(t.database), !t.database.isEmpty, let sock = t.socketDirectory else {
                throw SafetyError.refused(t.database, "system databases are never dropped")
            }
            let check = try await Shell.run("mysql", ["-u", t.user ?? "root", "-S", sock, "-N", "-B", "-e", "SELECT @@datadir"], timeout: 10)
            guard check.succeeded, DatabaseScanner.resolved(check.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) == DatabaseScanner.resolved(t.dataDirectory) else {
                throw SafetyError.refused(t.dataDirectory, "couldn't re-identify the MySQL server")
            }
            let r = try await Shell.run("mysql", ["-u", t.user ?? "root", "-S", sock, "-e", "DROP DATABASE \(quoteIdentifier(t.database, quote: "`"))"], timeout: 120)
            guard r.succeeded else { throw ShellError.failed("mysql", r.status, r.stderr) }
        case .redis:
            throw SafetyError.refused(t.database, "Redis databases aren't dropped by Headroom")
        }
    }
}

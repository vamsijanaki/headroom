import Foundation

public struct ShellResult: Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    public var succeeded: Bool { status == 0 }
}

public enum ShellError: Error, LocalizedError {
    case notFound(String)
    case timedOut(String)
    case failed(String, Int32, String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let tool): return "\(tool) isn't installed or isn't on the PATH."
        case .timedOut(let cmd): return "\(cmd) took too long and was stopped."
        case .failed(let cmd, let code, let err):
            let tail = err.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(cmd) exited with code \(code)\(tail.isEmpty ? "" : ": \(tail.suffix(400))")"
        }
    }
}

/// Runs command-line tools without a shell (arguments are never interpolated into a command string).
/// GUI apps start with a minimal PATH, so we build one from the user's login shell plus the usual
/// developer tool locations (Homebrew, nvm, rbenv, uv, cargo, Android command-line tools).
public enum Shell {
    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var path: [String]?
        var which: [String: String?] = [:]
    }
    private static let cache = Cache()

    public static var home: String { NSHomeDirectory() }

    static var knownDirectories: [String] {
        let h = home
        var dirs: [String] = []
        // nvm: newest installed version first
        let nvm = "\(h)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm) {
            let sorted = versions.filter { $0.hasPrefix("v") }.sorted { compareVersions($0, $1) == .orderedDescending }
            dirs += sorted.map { "\(nvm)/\($0)/bin" }
        }
        dirs += [
            "\(h)/.volta/bin", "\(h)/.local/share/fnm/aliases/default/bin",
            "\(h)/Library/Application Support/fnm/aliases/default/bin",
            "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin",
            "\(h)/.local/bin", "\(h)/.cargo/bin", "\(h)/.bun/bin", "\(h)/.deno/bin",
            "\(h)/.rbenv/shims", "\(h)/.pyenv/shims", "\(h)/go/bin",
            "\(h)/.orbstack/bin", "/Applications/Docker.app/Contents/Resources/bin",
            "/opt/homebrew/share/android-commandlinetools/cmdline-tools/latest/bin",
            "\(h)/Library/Android/sdk/cmdline-tools/latest/bin",
            "\(h)/Library/Android/sdk/platform-tools", "\(h)/Library/Android/sdk/emulator",
            "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ]
        return dirs
    }

    /// The PATH used for every tool we run.
    public static func searchPath() -> [String] {
        cache.lock.lock()
        if let p = cache.path { cache.lock.unlock(); return p }
        cache.lock.unlock()

        var result: [String] = []
        // Login shell PATH (picks up `brew shellenv` and similar from .zprofile). Bounded to 4 seconds.
        if let login = try? runSync("/bin/zsh", ["-l", "-c", "printf %s \"$PATH\""], timeout: 4), login.succeeded {
            result += login.stdout.split(separator: ":").map(String.init)
        }
        for d in knownDirectories where !result.contains(d) { result.append(d) }
        result = result.filter { FileManager.default.fileExists(atPath: $0) }

        cache.lock.lock(); cache.path = result; cache.lock.unlock()
        return result
    }

    public static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath().joined(separator: ":")
        env["HOME"] = home
        env["NO_COLOR"] = "1"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["LC_ALL"] = "en_US.UTF-8"
        return env
    }

    /// Absolute path of a tool, or nil when it isn't installed.
    public static func which(_ tool: String) -> String? {
        if tool.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: tool) ? tool : nil }
        cache.lock.lock()
        if let hit = cache.which[tool] { cache.lock.unlock(); return hit }
        cache.lock.unlock()
        let found = searchPath().map { "\($0)/\(tool)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
        cache.lock.lock(); cache.which[tool] = found; cache.lock.unlock()
        return found
    }

    /// Runs a tool asynchronously. Cancelling the calling task terminates the process.
    @discardableResult
    public static func run(_ tool: String, _ args: [String], timeout: TimeInterval = 60, cwd: String? = nil, env extra: [String: String] = [:]) async throws -> ShellResult {
        guard let exe = which(tool) else { throw ShellError.notFound(tool) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        process.environment = environment.merging(extra) { $1 }
        if let cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err

        let outBox = DataBox(), errBox = DataBox()
        let group = DispatchGroup()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<ShellResult, Error>) in
                let timedOut = Flag()
                process.terminationHandler = { p in
                    group.notify(queue: .global()) {
                        if timedOut.value {
                            cont.resume(throwing: ShellError.timedOut(([tool] + args).joined(separator: " ")))
                        } else {
                            cont.resume(returning: ShellResult(
                                status: p.terminationStatus,
                                stdout: String(decoding: outBox.data, as: UTF8.self),
                                stderr: String(decoding: errBox.data, as: UTF8.self)))
                        }
                    }
                }
                group.enter(); group.enter()
                do {
                    try process.run()
                } catch {
                    group.leave(); group.leave()
                    process.terminationHandler = nil
                    cont.resume(throwing: error)
                    return
                }
                DispatchQueue.global().async { outBox.data = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                DispatchQueue.global().async { errBox.data = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning { timedOut.value = true; process.terminate() }
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }

    /// Synchronous variant used only for quick bootstrap calls.
    static func runSync(_ exe: String, _ args: [String], timeout: TimeInterval) throws -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let box = DataBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { box.data = out.fileHandleForReading.readDataToEndOfFile(); done.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            throw ShellError.timedOut(exe)
        }
        process.waitUntilExit()
        return ShellResult(status: process.terminationStatus, stdout: String(decoding: box.data, as: UTF8.self), stderr: "")
    }

    /// Convenience: stdout of a command, trimmed, or nil on any failure.
    public static func output(_ tool: String, _ args: [String], timeout: TimeInterval = 15, env: [String: String] = [:]) async -> String? {
        guard let r = try? await run(tool, args, timeout: timeout, env: env), r.succeeded else { return nil }
        let s = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

final class DataBox: @unchecked Sendable { var data = Data() }
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

/// Compares "v24.1.0" / "3.12.4" style versions numerically.
public func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
    func parts(_ s: String) -> [Int] {
        s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
    }
    let pa = parts(a), pb = parts(b)
    for i in 0..<max(pa.count, pb.count) {
        let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
        if x != y { return x < y ? .orderedAscending : .orderedDescending }
    }
    return .orderedSame
}

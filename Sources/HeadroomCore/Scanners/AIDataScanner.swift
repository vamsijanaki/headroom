import Foundation

public struct AIDataScanner: SectionScanner {
    public let section = SectionID.aiData
    public init() {}

    public func scan(progress: @escaping ProgressHandler) async throws -> SectionReport {
        var report = SectionReport(section: section)
        let h = NSHomeDirectory()
        progress("Reading Claude Code, Cursor, VS Code and model caches…", nil)

        struct Pending { var item: CleanupItem; var path: String }
        var pending: [Pending] = []

        // Claude Code transcripts, one folder per project.
        let claude = "\(h)/.claude/projects"
        for dir in FileSize.children(claude) where FileSize.isDirectory(dir) {
            let files = FileSize.children(dir).filter { $0.hasSuffix(".jsonl") }
            let cwd = Self.claudeProjectPath(dir: dir, files: files)
            var badges = [Badge("\(files.count) session\(files.count == 1 ? "" : "s")", .neutral)]
            if let cwd, !FileSize.exists(cwd) { badges.append(Badge("Folder gone", .warning)) }
            pending.append(Pending(item: CleanupItem(
                id: dir, section: section, title: cwd?.abbreviatingHome ?? dir.lastPathComponent,
                subtitle: dir.abbreviatingHome, path: dir, bytes: 0, lastModified: FileSize.newestChildDate(dir),
                group: "Claude Code transcripts", groupDetail: "Your chat history per project, used by --resume and the desktop app.",
                symbol: "text.bubble", badges: badges, risk: .data, action: .trash([dir])), path: dir))
        }

        // Cursor and VS Code workspace storage.
        for (app, folder) in [("Cursor", "Cursor"), ("VS Code", "Code")] {
            let base = "\(h)/Library/Application Support/\(folder)"
            guard FileSize.isDirectory(base) else { continue }
            for ws in FileSize.children(base + "/User/workspaceStorage") where FileSize.isDirectory(ws) {
                let target = Self.workspaceTarget(ws)
                var badges: [Badge] = []
                if let t = target, t.hasPrefix("/"), !FileSize.exists(t) { badges.append(Badge("Folder gone", .warning)) }
                pending.append(Pending(item: CleanupItem(
                    id: ws, section: section, title: target?.abbreviatingHome ?? ws.lastPathComponent,
                    subtitle: "\(app) workspace · \(ws.lastPathComponent.prefix(8))", path: ws, bytes: 0,
                    lastModified: FileSize.newestChildDate(ws), group: "\(app) workspace storage",
                    groupDetail: "Per-folder state: chat history, indexes, open editors.",
                    symbol: "macwindow", badges: badges, risk: .data, action: .trash([ws])), path: ws))
            }
            for c in ["Cache", "CachedData", "CachedExtensionVSIXs", "Code Cache", "GPUCache", "logs"] where FileSize.exists(base + "/" + c) {
                let p = base + "/" + c
                pending.append(Pending(item: CleanupItem(
                    id: p, section: section, title: "\(app) · \(c)", subtitle: p.abbreviatingHome, path: p, bytes: 0,
                    lastModified: FileSize.modificationDate(p), group: "Editor caches",
                    groupDetail: "Safe to clear while the editor is closed.", symbol: "tray.full", risk: .safe,
                    action: .trash([p])), path: p))
            }
        }

        // Hugging Face models and datasets.
        let hub = ProcessInfo.processInfo.environment["HF_HOME"].map { $0 + "/hub" } ?? "\(h)/.cache/huggingface/hub"
        for m in FileSize.children(hub) where FileSize.isDirectory(m) && (m.lastPathComponent.hasPrefix("models--") || m.lastPathComponent.hasPrefix("datasets--")) {
            let parts = m.lastPathComponent.components(separatedBy: "--")
            let name = parts.dropFirst().joined(separator: "/")
            pending.append(Pending(item: CleanupItem(
                id: m, section: section, title: name, subtitle: parts.first == "models" ? "Model" : "Dataset", path: m, bytes: 0,
                lastModified: FileSize.newestChildDate(m), group: "Hugging Face cache",
                groupDetail: "Downloaded again on next use.", symbol: "brain", risk: .moderate, action: .trash([m])), path: m))
        }

        // Ollama models (removed with `ollama rm`).
        if Shell.which("ollama") != nil, let list = await Shell.output("ollama", ["list"]) {
            for line in list.split(separator: "\n").dropFirst() {
                let cols = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
                guard cols.count >= 4 else { continue }
                let bytes = ByteFormat.parse(cols[2] + cols[3])
                report.items.append(CleanupItem(
                    id: "ollama.\(cols[0])", section: section, title: cols[0], subtitle: "Ollama model", bytes: bytes,
                    group: "Ollama models", symbol: "brain", risk: .moderate, action: .command(CommandSpec("ollama", ["rm", cols[0]]))))
            }
        }

        let sizes = await FileSize.of(pending.map(\.path)) { d, t in
            progress("Measuring (\(d)/\(t))", Double(d) / Double(max(t, 1)))
        }
        try Task.checkCancellation()
        for var p in pending {
            p.item.bytes = sizes[p.path] ?? 0
            if p.item.bytes > 0 { report.items.append(p.item) }
        }
        report.items.sort { $0.bytes > $1.bytes }
        let claudeTotal = report.items.filter { $0.group == "Claude Code transcripts" }.reduce(Int64(0)) { $0 + $1.bytes }
        report.info.append(InfoRow("Claude Code transcripts", ByteFormat.string(claudeTotal)))
        report.notes.append("Nothing here is selected for you. These folders hold your history; pick only what you no longer need.")
        progress("Done", 1)
        return report
    }

    /// Reads the project folder a Claude Code transcript belongs to from its "cwd" field.
    static func claudeProjectPath(dir: String, files: [String]) -> String? {
        for f in files.prefix(3) {
            guard let h = FileHandle(forReadingAtPath: f) else { continue }
            let data = h.readData(ofLength: 64 * 1024); try? h.close()
            let text = String(decoding: data, as: UTF8.self)
            if let r = text.range(of: "\"cwd\":\"") {
                let rest = text[r.upperBound...]
                if let end = rest.firstIndex(of: "\"") { return String(rest[..<end]).replacingOccurrences(of: "\\/", with: "/") }
            }
        }
        return nil
    }

    static func workspaceTarget(_ ws: String) -> String? {
        guard let data = FileManager.default.contents(atPath: ws + "/workspace.json"),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let uri = (obj["folder"] as? String) ?? (obj["workspace"] as? String) else { return nil }
        if let url = URL(string: uri), url.isFileURL {
            let path = url.path
            return path.hasSuffix("workspace.json") ? "Multi-root workspace" : path
        }
        return uri
    }
}

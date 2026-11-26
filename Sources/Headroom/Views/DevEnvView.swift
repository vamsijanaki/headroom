import SwiftUI
import HeadroomCore

struct DevEnvView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.inactiveDaysKey) private var inactiveDays = 90
    @State private var showAllPorts = false

    var ports: [ListeningPort] {
        let all = model.devEnv?.ports ?? []
        return showAllPorts ? all : all.filter { $0.kind == .devServer || $0.kind == .database }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionHeader(section: .devEnv)
                if let env = model.devEnv {
                    Text("Runtimes").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
                        ForEach(env.runtimes) { RuntimeCard(runtime: $0) }
                    }

                    HStack {
                        Text("Listening ports").font(.headline)
                        let stray = env.ports.filter(\.isStray).count
                        if stray > 0 { BadgeView(badge: Badge("\(stray) running over a day", .warning)) }
                        Spacer()
                        Toggle("Show apps and system services", isOn: $showAllPorts).toggleStyle(.checkbox).font(.callout)
                    }
                    .padding(.top, 6)
                    Card(padding: 0) {
                        if ports.isEmpty {
                            Text("Nothing listening on dev ports.").foregroundStyle(.secondary).padding(16)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(ports.enumerated()), id: \.element.id) { idx, p in
                                    if idx > 0 { Divider().padding(.leading, 16) }
                                    PortRow(port: p)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    if !env.oldNodeVersions.isEmpty {
                        Text("Node versions (nvm)").font(.headline).padding(.top, 6)
                        let maxB = max(1, env.oldNodeVersions.map(\.bytes).max() ?? 1)
                        Card(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(env.oldNodeVersions) { ItemRow(item: $0, maxBytes: maxB, inactiveDays: inactiveDays, showAge: true) }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .padding(24)
            .padding(.bottom, 60)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { SelectionBar(section: .devEnv) }
        .task { if model.state(.devEnv) == .idle { model.scan(.devEnv) } }
    }
}

struct RuntimeCard: View {
    var runtime: RuntimeInfo
    var body: some View {
        Card(padding: 14) {
            HStack(alignment: .top, spacing: 12) {
                SymbolTile(symbol: runtime.symbol, tint: runtime.version == nil ? .gray : .mint, size: 30)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(runtime.name).font(.callout.weight(.semibold))
                        if let m = runtime.manager { BadgeView(badge: Badge(m, .info)) }
                    }
                    Text(runtime.version ?? "Not installed").font(.caption.monospaced())
                        .foregroundStyle(runtime.version == nil ? .tertiary : .secondary).lineLimit(2)
                    if !runtime.versions.isEmpty {
                        Text("\(runtime.versions.count) installed: " + runtime.versions.prefix(5).joined(separator: ", ") + (runtime.versions.count > 5 ? "…" : ""))
                            .font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                    }
                    if let n = runtime.note { Text(n).font(.caption2).foregroundStyle(.tertiary).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 78, alignment: .topLeading)
            .help(runtime.path ?? "")
        }
    }
}

struct PortRow: View {
    @Environment(AppModel.self) private var model
    var port: ListeningPort

    var kindColor: Color {
        switch port.kind {
        case .devServer: .mint
        case .database: .pink
        case .app: .blue
        case .system: .gray
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: ":\(port.port)")
                .font(.system(.callout, design: .monospaced).weight(.semibold))
                .frame(width: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(port.process).font(.callout.weight(.medium))
                    BadgeView(badge: Badge(port.kind.rawValue, port.kind == .devServer ? .good : .neutral))
                    if port.isStray { BadgeView(badge: Badge("Up \(port.uptime ?? "") · forgotten?", .warning)) }
                }
                Text(port.cwd?.abbreviatingHome ?? port.command)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(port.command)
            }
            Spacer()
            Text(verbatim: "pid \(port.pid)").font(.caption.monospaced()).foregroundStyle(.tertiary)
            Text(port.uptime ?? "").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 90, alignment: .trailing)
            Button("Open") { if let u = URL(string: "http://localhost:\(port.port)") { NSWorkspace.shared.open(u) } }
                .controlSize(.small).disabled(port.kind != .devServer)
            Button("Stop…") {
                let item = CleanupItem(id: "port.\(port.id)", section: .devEnv, title: "\(port.process) on :\(port.port)",
                                       subtitle: port.cwd?.abbreviatingHome, bytes: 0, symbol: "stop.circle",
                                       action: .stopProcess(pid: port.pid))
                model.requestCleanup(.devEnv, items: [item])
            }
            .controlSize(.small)
            .disabled(port.kind != .devServer)
            .help(port.kind == .devServer ? "Send SIGTERM to pid \(port.pid)" : "Only dev servers can be stopped from Headroom")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .contextMenu {
            Button("Copy Command") { copyToPasteboard(port.command) }
            if let c = port.cwd { Button("Reveal Folder") { revealInFinder(c) } }
        }
    }
}

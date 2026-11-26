import SwiftUI
import HeadroomCore

struct DatabasesView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.inactiveDaysKey) private var inactiveDays = 90

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeader(section: .databases, total: model.reclaimable(.databases), totalLabel: "on disk")
                NoteBanner(text: "Databases can only be dropped on a server that is running **and** reports the same data directory Headroom scanned. Stopped servers and servers that share a port are shown read-only. Every drop needs you to type the database name.",
                           symbol: "lock.shield.fill", tint: .pink)
                if model.servers.isEmpty, case .done = model.state(.databases) {
                    EmptyStateView(symbol: "cylinder", title: "No database servers found",
                                   message: "Looked for Homebrew, DBngin, Postgres.app and Docker servers.")
                }
                ForEach(model.servers) { server in
                    ServerCard(server: server, inactiveDays: inactiveDays)
                }
            }
            .padding(24)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .task { if model.state(.databases) == .idle { model.scan(.databases) } }
        .sheet(item: Binding(get: { model.pendingDrop }, set: { model.pendingDrop = $0 })) { drop in
            DropDatabaseSheet(drop: drop)
        }
    }
}

struct ServerCard: View {
    @Environment(AppModel.self) private var model
    var server: DatabaseServer
    var inactiveDays: Int
    @State private var expanded = true

    var engineSymbol: String {
        switch server.engine {
        case .postgres: "cylinder.split.1x2.fill"
        case .mysql: "cylinder.fill"
        case .redis: "bolt.horizontal.fill"
        }
    }

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    SymbolTile(symbol: engineSymbol, tint: server.engine == .postgres ? .blue : server.engine == .mysql ? .orange : .red, size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(server.name).font(.headline)
                            BadgeView(badge: Badge(server.engine.rawValue + (server.version.map { " \($0)" } ?? ""), .neutral))
                            BadgeView(badge: Badge(server.source, .info))
                        }
                        HStack(spacing: 6) {
                            Circle().fill(server.isRunning ? .green : .secondary.opacity(0.5)).frame(width: 7, height: 7)
                            Text(server.statusNote).lineLimit(2)
                            if server.identified {
                                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).help("Connected and verified the data directory")
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        if let dir = server.dataDirectory {
                            Text(dir.abbreviatingHome).font(.caption.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer()
                    Text(formatBytes(server.dataBytes)).font(.title3.weight(.semibold)).monospacedDigit()
                    if !server.databases.isEmpty {
                        Button { withAnimation(.snappy) { expanded.toggle() } } label: {
                            Image(systemName: "chevron.down").rotationEffect(.degrees(expanded ? 0 : -90))
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(16)
                .contextMenu {
                    if let d = server.dataDirectory { Button("Reveal Data Folder") { revealInFinder(d) } }
                }

                if expanded && !server.databases.isEmpty {
                    Divider()
                    let maxBytes = max(1, server.databases.map(\.bytes).max() ?? 1)
                    VStack(spacing: 0) {
                        ForEach(Array(server.databases.enumerated()), id: \.element.id) { idx, db in
                            if idx > 0 { Divider().padding(.leading, 16) }
                            HStack(spacing: 12) {
                                Image(systemName: db.isSystem ? "gearshape" : "tablecells")
                                    .foregroundStyle(.secondary).frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(db.name).font(.body.weight(.medium)).lineLimit(1)
                                    if db.isSystem { Text("System database").font(.caption).foregroundStyle(.tertiary) }
                                }
                                Spacer()
                                AgeText(date: db.lastModified, inactiveDays: inactiveDays).frame(width: 110, alignment: .trailing)
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text(formatBytes(db.bytes)).font(.callout.weight(.semibold)).monospacedDigit()
                                    SizeBar(fraction: Double(db.bytes) / Double(maxBytes), tint: .pink).frame(width: 90)
                                }
                                .frame(width: 100)
                                Button("Drop…") { model.pendingDrop = PendingDrop(server: server, database: db) }
                                    .controlSize(.small)
                                    .disabled(db.dropTarget == nil)
                                    .help(db.dropTarget == nil
                                          ? (db.isSystem ? "System databases are never dropped" : "Start the server so Headroom can identify it")
                                          : "DROP DATABASE \(db.name)")
                            }
                            .padding(.horizontal, 16).padding(.vertical, 7)
                        }
                    }
                    .padding(.vertical, 4)
                    if !server.identified && server.engine == .postgres {
                        Text("Names appear once the server is running and verified. Until then databases are shown by their folder (OID).")
                            .font(.caption).foregroundStyle(.tertiary).padding(.horizontal, 16).padding(.bottom, 12)
                    }
                }
            }
        }
    }
}

struct DropDatabaseSheet: View {
    @Environment(AppModel.self) private var model
    var drop: PendingDrop
    @State private var typed = ""
    @State private var running = false
    @State private var result: CleanResult?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 30)).foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Drop \(drop.database.name)?").font(.title3.weight(.semibold))
                    Text("This permanently deletes the database and everything in it (\(formatBytes(drop.database.bytes))). It can't be undone.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow { Text("Server").foregroundStyle(.secondary); Text("\(drop.server.name) · \(drop.server.engine.rawValue) · \(drop.server.source)") }
                GridRow { Text("Port").foregroundStyle(.secondary); Text(drop.server.port.map(String.init) ?? "–") }
                GridRow { Text("Data folder").foregroundStyle(.secondary); Text(drop.server.dataDirectory?.abbreviatingHome ?? "–").font(.callout.monospaced()) }
                GridRow { Text("Runs").foregroundStyle(.secondary); Text("DROP DATABASE \(drop.database.name)").font(.callout.monospaced()) }
            }
            .font(.callout)
            Text("Headroom re-checks that the server still reports this data folder right before dropping.")
                .font(.caption).foregroundStyle(.tertiary)
            if let result {
                Label(result.message, systemImage: result.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .foregroundStyle(result.succeeded ? .green : .red)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Type **\(drop.database.name)** to confirm").font(.callout)
                    TextField(drop.database.name, text: $typed).textFieldStyle(.roundedBorder).font(.body.monospaced())
                        .disabled(running)
                }
            }
            HStack {
                Spacer()
                if result != nil {
                    Button("Done") { model.pendingDrop = nil }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Cancel", role: .cancel) { model.pendingDrop = nil }.keyboardShortcut(.cancelAction)
                    Button(role: .destructive) {
                        running = true
                        Task {
                            result = await model.runDrop(drop, typed: typed)
                            running = false
                        }
                    } label: { running ? AnyView(ProgressView().controlSize(.small)) : AnyView(Text("Drop Database")) }
                        .buttonStyle(.borderedProminent).tint(.red)
                        .disabled(typed != drop.database.name || running)
                }
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}

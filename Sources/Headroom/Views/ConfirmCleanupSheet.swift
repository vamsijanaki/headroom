import SwiftUI
import HeadroomCore

/// Shows exactly what will go, how, and how big, before anything happens.
struct ConfirmCleanupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var pending: PendingCleanup

    @State private var permanent = false
    @State private var acknowledged = false

    var total: Int64 { pending.items.reduce(0) { $0 + $1.bytes } }
    var hasData: Bool { pending.items.contains { $0.risk == .data } }
    var hasTrash: Bool { pending.items.contains { if case .trash = $0.action { return true }; return false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let results = model.cleanupResults {
                resultsView(results)
            } else if model.isCleaning {
                progressView
            } else {
                confirmView
            }
        }
        .frame(width: 680, height: 560)
    }

    var confirmView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                SymbolTile(symbol: pending.section.symbol, tint: pending.section.tint, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Clean up \(pending.items.count) item\(pending.items.count == 1 ? "" : "s")?").font(.title3.weight(.semibold))
                    Text("About \(formatBytes(total)). Here is exactly what happens to each one.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            Divider()
            List {
                ForEach(pending.items) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: icon(item.action)).foregroundStyle(item.risk == .data ? .orange : .secondary).frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.group.map { "\($0.lastPathComponent) · " } ?? "").foregroundStyle(.secondary) + Text(item.title).fontWeight(.medium)
                                if item.risk == .data { RiskBadge(risk: .data) }
                            }
                            Text(actionText(item)).font(.caption.monospaced()).foregroundStyle(.secondary)
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Text(formatBytes(item.bytes)).monospacedDigit().font(.callout)
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if hasTrash {
                    Toggle(isOn: $permanent) {
                        Text("Delete permanently instead of moving to the Trash").foregroundStyle(permanent ? .red : .primary)
                    }
                    .toggleStyle(.checkbox)
                    Text(permanent ? "Space comes back right away, and the files can't be recovered."
                                   : "Items go to the Trash and can be put back. Space returns when you empty the Trash.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if hasData {
                    Toggle("I understand some of these hold my own data (history, archives, emulators or volumes).", isOn: $acknowledged)
                        .toggleStyle(.checkbox)
                }
                HStack {
                    Text("Commands run with your user account, never with sudo. Every action is logged.")
                        .font(.caption).foregroundStyle(.tertiary)
                    Spacer()
                    Button("Cancel", role: .cancel) { model.pendingCleanup = nil }
                        .keyboardShortcut(.cancelAction)
                    Button(role: .destructive) {
                        Task { await model.runCleanup(pending, options: CleanOptions(deletePermanently: permanent)) }
                    } label: {
                        Text(permanent ? "Delete \(formatBytes(total))" : "Clean up \(formatBytes(total))")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(permanent ? .red : pending.section.tint)
                    .disabled(hasData && !acknowledged)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
    }

    var progressView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView(value: Double(model.cleaningProgress.0), total: Double(max(model.cleaningProgress.1, 1)))
                .frame(width: 320)
            Text("Working on \(model.cleaningProgress.2)…").foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    func resultsView(_ results: [CleanResult]) -> some View {
        let ok = results.filter(\.succeeded)
        let freed = ok.reduce(Int64(0)) { $0 + $1.freedEstimate }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: ok.count == results.count ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: 36)).foregroundStyle(ok.count == results.count ? .green : .orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(ok.count) of \(results.count) done").font(.title3.weight(.semibold))
                    Text("About \(formatBytes(freed)) cleaned. The section is being rescanned.").font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            Divider()
            List(results) { r in
                HStack(alignment: .top) {
                    Image(systemName: r.succeeded ? "checkmark" : "xmark").foregroundStyle(r.succeeded ? .green : .red).frame(width: 16)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.item.title).fontWeight(.medium)
                        Text(r.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            Divider()
            HStack {
                Button("Show Log") { NSWorkspace.shared.activateFileViewerSelecting([AuditLog.url]) }
                Spacer()
                Button("Done") { model.pendingCleanup = nil; model.cleanupResults = nil }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
        }
    }

    func icon(_ a: CleanAction?) -> String {
        switch a {
        case .trash: "trash"
        case .command: "terminal"
        case .dropDatabase: "cylinder.split.1x2"
        case .stopProcess: "stop.circle"
        case nil: "questionmark"
        }
    }

    func actionText(_ item: CleanupItem) -> String {
        switch item.action {
        case .trash(let paths): return (permanent ? "Delete " : "Trash ") + paths.map(\.abbreviatingHome).joined(separator: "\n      ")
        case .command(let c): return "$ " + c.display
        case .dropDatabase(let t): return "DROP DATABASE \(t.database)"
        case .stopProcess(let pid): return "kill -TERM \(pid)"
        case nil: return ""
        }
    }
}

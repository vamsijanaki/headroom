import SwiftUI
import HeadroomCore

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        } detail: {
            detail
                .navigationTitle(model.selection?.title ?? "Headroom")
                .toolbar { toolbar }
        }
        .sheet(item: $model.pendingCleanup) { pending in
            ConfirmCleanupSheet(pending: pending)
                .interactiveDismissDisabled(model.isCleaning)
        }
        .task {
            if model.disk == nil { model.scan(.overview) }
        }
    }

    @ViewBuilder var detail: some View {
        switch model.selection ?? .overview {
        case .overview: OverviewView()
        case .projects: CleanupListView(section: .projects, collapsedByDefault: true).id(SectionID.projects)
        case .databases: DatabasesView()
        case .devEnv: DevEnvView()
        case let s: CleanupListView(section: s).id(s)
        }
    }

    @ToolbarContentBuilder var toolbar: some ToolbarContent {
        if model.selection == .projects {
            ToolbarItem {
                RootsMenu()
            }
        }
        ToolbarItem(placement: .primaryAction) {
            if model.isScanningAny {
                Button { model.cancelAll() } label: { Label("Stop Scanning", systemImage: "stop.fill") }
                    .help("Cancel every running scan")
            } else {
                Button { model.scanAll() } label: { Label("Scan All", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Scan every section in parallel (read-only)")
            }
        }
    }
}

struct RootsMenu: View {
    @Environment(AppModel.self) private var model
    @State private var roots = Prefs.roots

    var body: some View {
        Menu {
            Section("Scanning") {
                ForEach(roots, id: \.self) { r in
                    Button { remove(r) } label: { Label(r.abbreviatingHome, systemImage: "minus.circle") }
                }
            }
            Button("Add Folder…") { add() }
            Button("Reset to ~/Projects") { roots = Prefs.defaultRoots; save() }
        } label: {
            Label("Folders", systemImage: "folder.badge.gearshape")
        }
        .help("Choose which folders the project scan walks")
    }

    func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Scan These Folders"
        if panel.runModal() == .OK {
            for url in panel.urls where !roots.contains(url.path) { roots.append(url.path) }
            save()
        }
    }
    func remove(_ r: String) { roots.removeAll { $0 == r }; save() }
    func save() {
        Prefs.roots = roots
        Safety.setUserRoots(roots)
        model.scan(.projects)
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            row(.overview)
            Section("Clean up") {
                ForEach([SectionID.caches, .projects, .xcode, .android, .docker, .aiData]) { row($0) }
            }
            Section("Inspect") {
                row(.databases)
                row(.devEnv)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { FreeSpaceFooter().padding(12) }
    }

    func row(_ s: SectionID) -> some View {
        HStack(spacing: 9) {
            SymbolTile(symbol: s.symbol, tint: s.tint, size: 22)
            Text(s.title)
            Spacer()
            if model.state(s).isScanning {
                ProgressView().controlSize(.mini)
            } else if s.isCleanable || s == .databases, model.reclaimable(s) > 0 {
                Text(formatBytes(model.reclaimable(s)))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .tag(s)
    }
}

struct FreeSpaceFooter: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let used = model.quickTotal > 0 ? 1 - Double(model.quickFree) / Double(model.quickTotal) : 0
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "internaldrive").foregroundStyle(.secondary)
                Text("\(formatBytes(model.quickFree)) available").font(.caption.weight(.medium))
                Spacer()
            }
            SizeBar(fraction: used, tint: used > 0.9 ? .red : used > 0.75 ? .orange : .blue)
        }
        .padding(10)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

import SwiftUI
import HeadroomCore

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionHeader(section: .overview)
                if let disk = model.disk {
                    DiskHeroCard(disk: disk)
                    reclaimableCard
                    SnapshotsCard(disk: disk)
                } else if model.state(.overview).isScanning {
                    ProgressView("Reading the disk…").frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    EmptyStateView(symbol: "internaldrive", title: "Scan your Mac",
                                   message: "Press Scan All in the toolbar. Scanning only reads; nothing is changed or deleted.")
                }
            }
            .padding(24)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
    }

    var cleanableSections: [SectionID] { SectionID.allCases.filter(\.isCleanable) }

    @ViewBuilder var reclaimableCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("What's taking space").font(.headline)
                    Spacer()
                    if model.totalReclaimable > 0 {
                        Text("\(formatBytes(model.totalReclaimable)) found across dev folders")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                let tiles = cleanableSections.map {
                    TreemapTile(id: $0.rawValue, label: $0.title, value: Double(model.reclaimable($0)), color: $0.tint, symbol: $0.symbol)
                } + [TreemapTile(id: SectionID.databases.rawValue, label: "Databases", value: Double(model.reclaimable(.databases)),
                                 color: SectionID.databases.tint, symbol: SectionID.databases.symbol)]
                if tiles.contains(where: { $0.value > 0 }) {
                    TreemapView(tiles: tiles, valueText: { formatBytes(Int64($0)) }) { tile in
                        model.selection = SectionID(rawValue: tile.id)
                    }
                    .frame(height: 230)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 10)], spacing: 10) {
                    ForEach(cleanableSections + [.databases, .devEnv]) { s in
                        SectionTile(section: s)
                    }
                }
            }
        }
    }
}

struct SectionTile: View {
    @Environment(AppModel.self) private var model
    var section: SectionID
    @State private var hover = false

    var body: some View {
        Button { model.selection = section } label: {
            HStack(spacing: 10) {
                SymbolTile(symbol: section.symbol, tint: section.tint, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title).font(.callout.weight(.medium)).foregroundStyle(.primary)
                    Group {
                        if model.state(section).isScanning { Text("Scanning…") }
                        else if section == .devEnv { Text(devSummary) }
                        else if model.reclaimable(section) > 0 { Text(formatBytes(model.reclaimable(section))).monospacedDigit() }
                        else if case .done = model.state(section) { Text("Nothing found") }
                        else { Text("Not scanned") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(hover ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.quinary), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    var devSummary: String {
        guard let env = model.devEnv else { return "Not scanned" }
        let dev = env.ports.filter { $0.kind == .devServer }.count
        return "\(env.runtimes.count) runtimes · \(dev) dev server\(dev == 1 ? "" : "s")"
    }
}

struct DiskHeroCard: View {
    var disk: DiskStatus

    var body: some View {
        Card(padding: 20) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(disk.volumeName).font(.headline)
                        Text("\(formatBytes(disk.total)) total").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(formatBytes(disk.availableForImportant))
                            .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                        Text("available").font(.caption).foregroundStyle(.secondary)
                    }
                }
                CapacityBar(disk: disk).frame(height: 16)
                HStack(spacing: 22) {
                    legend("Used", formatBytes(disk.used), .blue)
                    legend("Purgeable", formatBytes(disk.purgeable), .cyan.opacity(0.55))
                    legend("Free now", formatBytes(disk.available), .secondary.opacity(0.25))
                    Spacer()
                    if disk.trashBytes > 0 {
                        Button {
                            NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.Trash"))
                        } label: {
                            Label("Trash holds \(formatBytes(disk.trashBytes))", systemImage: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Space from items moved to the Trash returns when you empty it in Finder.")
                    }
                }
                .font(.caption)
                Text("Purgeable space is held by caches and other data macOS deletes on its own when an app needs room.")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    func legend(_ title: String, _ value: String, _ color: some ShapeStyle) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).foregroundStyle(.secondary)
            Text(value).fontWeight(.medium).monospacedDigit()
        }
    }
}

struct CapacityBar: View {
    var disk: DiskStatus
    var body: some View {
        GeometryReader { geo in
            let total = max(Double(disk.total), 1)
            let usedW = geo.size.width * Double(max(0, disk.used - disk.purgeable)) / total
            let purgeW = geo.size.width * Double(disk.purgeable) / total
            HStack(spacing: 0) {
                Rectangle().fill(LinearGradient(colors: [.indigo, .blue], startPoint: .leading, endPoint: .trailing))
                    .frame(width: usedW)
                Rectangle().fill(.cyan.opacity(0.55)).frame(width: purgeW)
                Rectangle().fill(.quaternary)
            }
            .clipShape(Capsule())
        }
    }
}

struct SnapshotsCard: View {
    var disk: DiskStatus
    @State private var expanded = false

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "camera.metering.matrix").foregroundStyle(.blue)
                    Text("Local snapshots").font(.headline)
                    Spacer()
                    Text("\(disk.snapshots.count)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                if disk.snapshots.isEmpty {
                    Text("No local snapshots. Deleted files free their space right away.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    if !disk.osUpdateSnapshots.isEmpty {
                        NoteBanner(text: "**\(disk.osUpdateSnapshots.count) macOS update snapshot\(disk.osUpdateSnapshots.count == 1 ? "" : "s") on this Mac.** " + DiskStatus.snapshotExplanation,
                                   symbol: "exclamationmark.triangle.fill", tint: .orange)
                        HStack {
                            Button {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension") {
                                    NSWorkspace.shared.open(url)
                                }
                            } label: { Label("Open Software Update", systemImage: "arrow.down.circle") }
                            Spacer()
                        }
                    } else {
                        Text(DiskStatus.snapshotExplanation).font(.callout).foregroundStyle(.secondary)
                    }
                    DisclosureGroup(isExpanded: $expanded) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(disk.snapshots) { s in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(s.friendlyName).font(.callout.weight(.medium)).frame(width: 190, alignment: .leading)
                                    Text(s.name).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                        .textSelection(.enabled)
                                    Spacer()
                                    if let p = s.purgeable {
                                        BadgeView(badge: p ? Badge("Purgeable", .good) : Badge("Not purgeable", .neutral))
                                    }
                                }
                            }
                            Text("Read with `tmutil listlocalsnapshots /` and `diskutil apfs listSnapshots /`. Headroom doesn't delete snapshots: macOS owns them.")
                                .font(.caption).foregroundStyle(.tertiary).padding(.top, 4)
                        }
                        .padding(.top, 6)
                    } label: {
                        Text("Show snapshots").font(.callout)
                    }
                }
            }
        }
    }
}

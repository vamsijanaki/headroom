import SwiftUI
import HeadroomCore

enum SortOrder: String, CaseIterable, Identifiable {
    case size = "Size", age = "Oldest first", name = "Name"
    var id: String { rawValue }
}

struct ItemGroup: Identifiable {
    var id: String
    var title: String
    var detail: String?
    var date: Date?
    var items: [CleanupItem]
    var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
}

/// The list used by every cleanable section.
struct CleanupListView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.inactiveDaysKey) private var inactiveDays = 90
    var section: SectionID
    /// Groups start collapsed (Projects has a hundred of them).
    var collapsedByDefault = false

    @State private var search = ""
    @State private var sort: SortOrder = .size
    @State private var onlyInactive = false
    @State private var expanded: Set<String> = []
    @State private var collapsed: Set<String> = []

    var report: SectionReport? { section == .devEnv ? nil : model.reports[section] }
    var allItems: [CleanupItem] { model.items(section) }

    var filtered: [CleanupItem] {
        var list = allItems
        if !search.isEmpty {
            list = list.filter { i in
                [i.title, i.subtitle ?? "", i.group ?? "", i.path ?? ""].contains { $0.localizedCaseInsensitiveContains(search) }
            }
        }
        if onlyInactive {
            let cutoff = Date().addingTimeInterval(-Double(inactiveDays) * 86_400)
            list = list.filter { ($0.groupDate ?? $0.lastModified ?? .distantPast) < cutoff }
        }
        return list
    }

    var groups: [ItemGroup] {
        var dict: [String: ItemGroup] = [:]
        var order: [String] = []
        for i in filtered {
            let key = i.group ?? ""
            if dict[key] == nil {
                order.append(key)
                dict[key] = ItemGroup(id: key, title: key.isEmpty ? "Items" : key.abbreviatingHome, detail: i.groupDetail, date: i.groupDate, items: [])
            }
            dict[key]!.items.append(i)
        }
        var list = order.compactMap { dict[$0] }
        for idx in list.indices { list[idx].items.sort(by: itemOrder) }
        switch sort {
        case .size: list.sort { $0.bytes > $1.bytes }
        case .age: list.sort { ($0.date ?? $0.items.compactMap(\.lastModified).max() ?? .distantFuture) < ($1.date ?? $1.items.compactMap(\.lastModified).max() ?? .distantFuture) }
        case .name: list.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        return list
    }

    func itemOrder(_ a: CleanupItem, _ b: CleanupItem) -> Bool {
        switch sort {
        case .size: a.bytes > b.bytes
        case .age: (a.lastModified ?? .distantFuture) < (b.lastModified ?? .distantFuture)
        case .name: a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    var maxBytes: Int64 { max(1, allItems.map(\.bytes).max() ?? 1) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14, pinnedViews: []) {
                SectionHeader(section: section, total: model.reclaimable(section) > 0 ? model.reclaimable(section) : nil)
                if let report {
                    ForEach(report.notes, id: \.self) { NoteBanner(text: $0) }
                    ForEach(report.tips, id: \.self) { NoteBanner(text: $0, symbol: "lightbulb.fill", tint: .yellow) }
                    if !report.info.isEmpty { InfoStrip(rows: report.info) }
                }
                if !allItems.isEmpty {
                    controls
                    ForEach(groups) { g in
                        GroupBlock(group: g, section: section, maxBytes: maxBytes, inactiveDays: inactiveDays,
                                   isExpanded: isExpanded(g), toggleExpanded: { toggleExpanded(g) },
                                   showHeader: groups.count > 1 || g.id != "")
                    }
                } else if case .done = model.state(section), report?.notes.isEmpty ?? true {
                    EmptyStateView(symbol: "checkmark.seal", title: "All tidy", message: "Nothing to clean here right now.")
                }
            }
            .padding(24)
            .padding(.bottom, 60)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom) { SelectionBar(section: section) }
        .task { if model.state(section) == .idle { model.scan(section) } }
    }

    func isExpanded(_ g: ItemGroup) -> Bool {
        collapsedByDefault ? expanded.contains(g.id) : !collapsed.contains(g.id)
    }
    func toggleExpanded(_ g: ItemGroup) {
        withAnimation(.snappy(duration: 0.2)) {
            if collapsedByDefault {
                if expanded.contains(g.id) { expanded.remove(g.id) } else { expanded.insert(g.id) }
            } else {
                if collapsed.contains(g.id) { collapsed.remove(g.id) } else { collapsed.insert(g.id) }
            }
        }
    }

    var controls: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Filter", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 7))
            .frame(maxWidth: 240)

            Picker("Sort", selection: $sort) {
                ForEach(SortOrder.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()

            if allItems.contains(where: { $0.lastModified != nil || $0.groupDate != nil }) {
                Toggle("Inactive \(inactiveDays)+ days", isOn: $onlyInactive).toggleStyle(.checkbox)
            }
            Spacer()
            Menu {
                Button("Select everything shown") { model.setSelected(filtered, true, in: section) }
                Button("Select items that regenerate") { model.setSelected(filtered.filter { $0.risk == .safe }, true, in: section) }
                Button("Select inactive (\(inactiveDays)+ days)") {
                    let cutoff = Date().addingTimeInterval(-Double(inactiveDays) * 86_400)
                    model.setSelected(filtered.filter { ($0.groupDate ?? $0.lastModified ?? .distantFuture) < cutoff }, true, in: section)
                }
                Divider()
                Button("Select none") { model.selected[section] = [] }
                if collapsedByDefault {
                    Divider()
                    Button("Expand all") { expanded = Set(groups.map(\.id)) }
                    Button("Collapse all") { expanded = [] }
                }
            } label: {
                Label("Select", systemImage: "checklist")
            }
            .fixedSize()
        }
        .controlSize(.regular)
    }
}

struct InfoStrip: View {
    var rows: [InfoRow]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(rows) { r in
                    HStack(spacing: 5) {
                        Text(r.label).foregroundStyle(.secondary)
                        Text(r.value).fontWeight(.medium).lineLimit(1)
                    }
                    .font(.caption)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.quinary, in: Capsule())
                }
            }
        }
    }
}

struct GroupBlock: View {
    @Environment(AppModel.self) private var model
    var group: ItemGroup
    var section: SectionID
    var maxBytes: Int64
    var inactiveDays: Int
    var isExpanded: Bool
    var toggleExpanded: () -> Void
    var showHeader: Bool

    var selectable: [CleanupItem] { group.items.filter(\.isActionable) }
    var selectedCount: Int { selectable.filter { (model.selected[section] ?? []).contains($0.id) }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showHeader { header }
            if isExpanded || !showHeader {
                VStack(spacing: 0) {
                    ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { Divider().padding(.leading, 74) }
                        ItemRow(item: item, maxBytes: maxBytes, inactiveDays: inactiveDays, showAge: true)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5))
    }

    var header: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { !selectable.isEmpty && selectedCount == selectable.count },
                set: { model.setSelected(selectable, $0, in: section) }
            )) { EmptyView() }
            .toggleStyle(.checkbox)
            .disabled(selectable.isEmpty)
            .opacity(selectable.isEmpty ? 0.3 : 1)
            .overlay {
                if selectedCount > 0 && selectedCount < selectable.count {
                    Rectangle().fill(.tint).frame(width: 7, height: 2).allowsHitTesting(false)
                }
            }

            Button(action: toggleExpanded) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title.lastPathComponent.isEmpty ? group.title : (section == .projects ? group.title.lastPathComponent : group.title))
                            .font(.headline).lineLimit(1)
                        HStack(spacing: 6) {
                            if let d = group.detail { Text(d).lineLimit(1).truncationMode(.middle) }
                            Text("· \(group.items.count) item\(group.items.count == 1 ? "" : "s")")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let date = group.date {
                        VStack(alignment: .trailing, spacing: 1) {
                            AgeText(date: date, inactiveDays: inactiveDays)
                            Text("last activity").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .frame(width: 110, alignment: .trailing)
                    }
                    Text(formatBytes(group.bytes)).font(.callout.weight(.semibold)).monospacedDigit()
                        .frame(width: 90, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contextMenu {
            if section == .projects {
                Button("Reveal Project in Finder") { revealInFinder(group.id) }
                Button("Copy Path") { copyToPasteboard(group.id) }
            }
        }
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    var item: CleanupItem
    var maxBytes: Int64
    var inactiveDays: Int
    var showAge: Bool
    @State private var hover = false

    var isSelected: Bool { (model.selected[item.section] ?? []).contains(item.id) }

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { isSelected }, set: { _ in model.toggle(item) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .disabled(!item.isActionable)
                .opacity(item.isActionable ? 1 : 0.3)
                .help(item.blockedReason ?? (item.action?.verb ?? "Nothing to do"))

            Image(systemName: item.symbol ?? "doc")
                .font(.system(size: 15))
                .foregroundStyle(item.section.tint)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    ForEach(item.badges, id: \.self) { BadgeView(badge: $0) }
                    if item.risk != .safe { RiskBadge(risk: item.risk) }
                }
                HStack(spacing: 6) {
                    if let s = item.subtitle {
                        Text(s).lineLimit(1).truncationMode(.middle)
                    }
                    if let reason = item.blockedReason {
                        Text("· \(reason)").foregroundStyle(.orange)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if let note = item.note, hover || isSelected {
                    Text(LocalizedStringKey(note)).font(.caption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            if showAge {
                AgeText(date: item.lastModified, inactiveDays: inactiveDays).frame(width: 100, alignment: .trailing)
            }
            VStack(alignment: .trailing, spacing: 4) {
                Text(formatBytes(item.bytes)).font(.callout.weight(.semibold)).monospacedDigit()
                SizeBar(fraction: Double(item.bytes) / Double(maxBytes), tint: item.section.tint).frame(width: 90)
            }
            .frame(width: 100, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(isSelected ? AnyShapeStyle(item.section.tint.opacity(0.08)) : AnyShapeStyle(.clear))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture { model.toggle(item) }
        .contextMenu {
            if let p = item.path {
                Button("Reveal in Finder") { revealInFinder(p) }
                Button("Copy Path") { copyToPasteboard(p) }
            }
            if item.isActionable {
                Divider()
                Button("\(item.action!.verb)…") { model.requestCleanup(item.section, items: [item]) }
            }
        }
    }
}

struct SelectionBar: View {
    @Environment(AppModel.self) private var model
    var section: SectionID

    var body: some View {
        let items = model.selectedItems(section)
        if !items.isEmpty {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(items.count) selected").font(.callout.weight(.semibold))
                    Text(summary(items)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Deselect") { model.selected[section] = [] }
                Button {
                    model.requestCleanup(section)
                } label: {
                    Label("Review & clean \(formatBytes(items.reduce(0) { $0 + $1.bytes }))", systemImage: "sparkles")
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.borderedProminent)
                .tint(section.tint)
                .keyboardShortcut(.delete, modifiers: .command)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.horizontal, 24).padding(.bottom, 14)
            .frame(maxWidth: 1100)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    func summary(_ items: [CleanupItem]) -> String {
        let trash = items.filter { if case .trash = $0.action { return true }; return false }.count
        let cmds = items.count - trash
        var parts: [String] = []
        if trash > 0 { parts.append("\(trash) to Trash") }
        if cmds > 0 { parts.append("\(cmds) command\(cmds == 1 ? "" : "s")") }
        if items.contains(where: { $0.risk == .data }) { parts.append("includes your data") }
        return parts.joined(separator: " · ")
    }
}

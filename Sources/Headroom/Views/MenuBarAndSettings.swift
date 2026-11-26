import SwiftUI
import HeadroomCore

struct MenuBarPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let used = model.quickTotal > 0 ? 1 - Double(model.quickFree) / Double(model.quickTotal) : 0
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SymbolTile(symbol: "internaldrive.fill", tint: .blue, size: 26)
                Text("Headroom").font(.headline)
                Spacer()
                Button { model.refreshQuickFree(); model.scan(.overview) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh")
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(formatBytes(model.quickFree)).font(.system(size: 26, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("available").foregroundStyle(.secondary)
                    Spacer()
                    Text("of \(formatBytes(model.quickTotal))").font(.caption).foregroundStyle(.secondary)
                }
                SizeBar(fraction: used, tint: used > 0.9 ? .red : used > 0.75 ? .orange : .blue).frame(height: 8)
            }
            if let disk = model.disk {
                if !disk.osUpdateSnapshots.isEmpty {
                    Label("macOS update snapshots are holding deleted files", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                if disk.purgeable > 0 {
                    Text("\(formatBytes(disk.purgeable)) purgeable by macOS").font(.caption).foregroundStyle(.secondary)
                }
            }
            if model.totalReclaimable > 0 {
                Divider()
                ForEach(SectionID.allCases.filter { $0.isCleanable && model.reclaimable($0) > 0 }.sorted { model.reclaimable($0) > model.reclaimable($1) }.prefix(5)) { s in
                    Button {
                        model.selection = s
                        openMain()
                    } label: {
                        HStack {
                            SymbolTile(symbol: s.symbol, tint: s.tint, size: 18)
                            Text(s.title)
                            Spacer()
                            Text(formatBytes(model.reclaimable(s))).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.callout)
                }
            }
            Divider()
            HStack {
                Button("Open Headroom") { openMain() }.buttonStyle(.borderedProminent)
                Button(model.isScanningAny ? "Scanning…" : "Scan All") { model.scanAll(); openMain() }
                    .disabled(model.isScanningAny)
                Spacer()
                SettingsLink { Image(systemName: "gearshape") }.buttonStyle(.borderless)
                Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }.buttonStyle(.borderless).help("Quit Headroom")
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    func openMain() {
        openWindow(id: "main")
        NSApp.activate()
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Prefs.inactiveDaysKey) private var inactiveDays = 90
    @AppStorage(Prefs.appearanceKey) private var appearance = "system"
    @AppStorage(Prefs.reminderKey) private var reminder = true
    @AppStorage(Prefs.reminderWeekdayKey) private var weekday = 2
    @AppStorage(Prefs.reminderHourKey) private var hour = 10
    @AppStorage(Prefs.lowSpaceKey) private var lowSpaceGB = 30
    @AppStorage(Prefs.showMenuBarKey) private var showMenuBar = true
    @State private var launchAtLogin = Scheduler.launchAtLogin

    var body: some View {
        TabView {
            Form {
                Section("Projects") {
                    LabeledContent("Scan folders") {
                        VStack(alignment: .trailing) {
                            ForEach(Prefs.roots, id: \.self) { Text($0.abbreviatingHome).font(.callout.monospaced()) }
                            Text("Change them from the Folders button in Project Junk.").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Call a project inactive after", selection: $inactiveDays) {
                        Text("30 days").tag(30); Text("60 days").tag(60); Text("90 days").tag(90)
                        Text("6 months").tag(180); Text("1 year").tag(365)
                    }
                }
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        Text("Match System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                    Toggle("Show free space in the menu bar", isOn: $showMenuBar)
                    Toggle("Open at login", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { Scheduler.launchAtLogin = launchAtLogin }
                        .disabled(!Scheduler.available)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section {
                    Toggle("Remind me to tidy up every week", isOn: $reminder)
                    Picker("Day", selection: $weekday) {
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }
                    .disabled(!reminder)
                    Picker("Time", selection: $hour) {
                        ForEach(7...21, id: \.self) { h in Text(String(format: "%02d:00", h)).tag(h) }
                    }
                    .disabled(!reminder)
                } footer: {
                    Text("The reminder opens Headroom and runs a read-only scan. Nothing is ever deleted on a schedule.")
                }
                Section {
                    Picker("Alert me when free space drops below", selection: $lowSpaceGB) {
                        Text("Never").tag(0); Text("10 GB").tag(10); Text("20 GB").tag(20); Text("30 GB").tag(30)
                        Text("50 GB").tag(50); Text("100 GB").tag(100)
                    }
                } footer: {
                    Text("Checked every two minutes while Headroom is running, at most one alert every six hours.")
                }
                if !Scheduler.available {
                    Text("Notifications need the bundled app (Headroom.app), not `swift run`.").font(.caption).foregroundStyle(.orange)
                }
            }
            .formStyle(.grouped)
            .onChange(of: reminder) { Scheduler.updateWeeklyReminder() }
            .onChange(of: weekday) { Scheduler.updateWeeklyReminder() }
            .onChange(of: hour) { Scheduler.updateWeeklyReminder() }
            .tabItem { Label("Schedule", systemImage: "calendar.badge.clock") }

            Form {
                Section("How Headroom stays safe") {
                    Label("Scans only read. Nothing changes until you confirm a list that shows every path, size and command.", systemImage: "eye")
                    Label("Prefers each tool's own clean command (pnpm store prune, brew cleanup, simctl delete…).", systemImage: "terminal")
                    Label("Moves files to the Trash by default; permanent delete is opt-in per cleanup.", systemImage: "trash")
                    Label("Refuses protected folders (home, Library, your scan folders themselves) and anything outside your home or scan folders.", systemImage: "lock.shield")
                    Label("Drops a database only on a running server that reports the scanned data folder, after you type its name.", systemImage: "cylinder.split.1x2")
                    Label("Never uses sudo and never deletes on a schedule.", systemImage: "hand.raised")
                }
                Section {
                    Button("Show Action Log in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AuditLog.url]) }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Safety", systemImage: "checkmark.shield") }
        }
        .frame(width: 560, height: 440)
    }
}

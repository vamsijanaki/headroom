import SwiftUI
import UserNotifications
import HeadroomCore

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var onScanRequest: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Scheduler.available {
            UNUserNotificationCenter.current().delegate = self
            Scheduler.updateWeeklyReminder()
        }
        // `swift run` starts us as a background process; make sure the window comes forward.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !UserDefaults.standard.bool(forKey: Prefs.showMenuBarKey)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run {
            NSApp.activate()
            onScanRequest?()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

@main
struct HeadroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()
    @AppStorage(Prefs.appearanceKey) private var appearance = "system"
    @AppStorage(Prefs.showMenuBarKey) private var showMenuBar = true

    var body: some Scene {
        Window("Headroom", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(colorScheme)
                .onAppear {
                    delegate.onScanRequest = { model.scanAll() }
                    applyAppearance()
                    if ProcessInfo.processInfo.arguments.contains("--scan-all") { model.scanAll() }
                    if let i = ProcessInfo.processInfo.arguments.firstIndex(of: "--section"),
                       i + 1 < ProcessInfo.processInfo.arguments.count,
                       let s = SectionID(rawValue: ProcessInfo.processInfo.arguments[i + 1]) {
                        model.selection = s
                    }
                }
                .onChange(of: appearance) { applyAppearance() }
        }
        .defaultSize(width: 1180, height: 780)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Scan All") { model.scanAll() }.keyboardShortcut("r", modifiers: .command)
            }
            CommandGroup(replacing: .help) {
                Button("Headroom on GitHub") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/vamsijanaki/headroom")!)
                }
                Button("Show Action Log") { NSWorkspace.shared.activateFileViewerSelecting([AuditLog.url]) }
            }
        }

        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarPanel().environment(model)
        } label: {
            Label {
                Text(menuBarText)
            } icon: {
                Image(systemName: "internaldrive")
            }
            .labelStyle(.titleAndIcon)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().environment(model).preferredColorScheme(colorScheme)
        }
    }

    var menuBarText: String {
        let gb = Double(model.quickFree) / 1_000_000_000
        return gb >= 100 ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
    }

    var colorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    func applyAppearance() {
        NSApp.appearance = switch appearance {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }
}

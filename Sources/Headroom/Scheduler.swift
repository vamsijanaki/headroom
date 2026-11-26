import Foundation
import UserNotifications
import ServiceManagement
import HeadroomCore

/// Weekly "time for a tidy-up" reminder and low-space alerts. Headroom never deletes on a schedule:
/// a reminder only opens the app and starts a read-only scan.
enum Scheduler {
    static let reminderID = "headroom.weekly-reminder"

    /// Notifications need a real app bundle (not `swift run`).
    static var available: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    static func requestAuthorization() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func updateWeeklyReminder() {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [reminderID])
        let d = UserDefaults.standard
        guard d.bool(forKey: Prefs.reminderKey) else { return }
        requestAuthorization()
        var when = DateComponents()
        when.weekday = d.integer(forKey: Prefs.reminderWeekdayKey)
        when.hour = d.integer(forKey: Prefs.reminderHourKey)
        let content = UNMutableNotificationContent()
        content.title = "Time for a disk check-up"
        content.body = "Open Headroom to scan caches, project junk and simulators. Nothing is deleted without you."
        content.userInfo = ["action": "scan"]
        center.add(UNNotificationRequest(identifier: reminderID, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: true)))
    }

    static func notifyLowSpace(free: Int64) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = "Running low on disk space"
        content.body = "\(ByteFormat.string(free)) free. Open Headroom to see what can go."
        content.userInfo = ["action": "scan"]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "headroom.low-space", content: content, trigger: nil))
    }

    static var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() } catch {
                NSLog("Headroom: launch at login change failed: \(error)")
            }
        }
    }
}

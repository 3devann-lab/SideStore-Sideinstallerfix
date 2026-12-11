//
//  RefreshReminders.swift
//  SideStore
//

#if os(iOS)
import Foundation
import UserNotifications
import CoreData

@MainActor
enum RefreshReminders {
    nonisolated static let category = "SideStore.RefreshReminder"
    nonisolated static let refreshAction = "SideStore.RefreshNow"
    private nonisolated static let prefix = "SideStore.Reminder."
    private nonisolated static let leadTimes: [TimeInterval] = [48 * 3_600, 12 * 3_600]

    static func registerCategory() {
        let refresh = UNNotificationAction(identifier: refreshAction,
                                           title: NSLocalizedString("Refresh Now", comment: ""),
                                           options: [.foreground])
        let category = UNNotificationCategory(identifier: category, actions: [refresh], intentIdentifiers: [], options: [])
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { existing in
            var categories = existing.filter { $0.identifier != Self.category }
            categories.insert(category)
            center.setNotificationCategories(categories)
        }
    }

    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            Task { @MainActor in reschedule() }
        }
    }

    static func reschedule() {
        let center = UNUserNotificationCenter.current()
        guard DatabaseManager.shared.isStarted else { return }

        let enabled = UserDefaults.standard.refreshRemindersEnabled
        let apps = InstalledApp.fetchAppsForRefreshingAll(in: DatabaseManager.shared.viewContext)
            .map { (name: $0.name, expires: $0.expirationDate) }

        center.getPendingNotificationRequests { requests in
            let old = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard enabled else { return }

            let now = Date()
            var groups: [Date: [String]] = [:]
            for app in apps {
                for lead in leadTimes {
                    let fire = app.expires.addingTimeInterval(-lead)
                    guard fire > now.addingTimeInterval(60) else { continue }
                    let bucket = Date(timeIntervalSince1970: (fire.timeIntervalSince1970 / 3_600).rounded(.down) * 3_600)
                    groups[bucket, default: []].append(app.name)
                }
            }

            for (date, names) in groups.sorted(by: { $0.key < $1.key }).prefix(48) {
                let content = UNMutableNotificationContent()
                let hours = Int((apps.filter { names.contains($0.name) }.map(\.expires).min() ?? date).timeIntervalSince(date) / 3_600)
                content.title = names.count == 1
                    ? String(format: NSLocalizedString("%@ expires soon", comment: ""), names[0])
                    : String(format: NSLocalizedString("%d apps expire soon", comment: ""), names.count)
                content.body = String(format: NSLocalizedString("About %d hours left. Join Wi-Fi with the WireGuard tunnel on and tap Refresh Now. %@", comment: ""),
                                      max(1, hours), names.count == 1 ? "" : names.joined(separator: ", "))
                content.sound = .default
                content.categoryIdentifier = category
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                let request = UNNotificationRequest(identifier: prefix + String(Int(date.timeIntervalSince1970)),
                                                    content: content, trigger: trigger)
                center.add(request)
            }
        }
    }

    static func handle(_ response: UNNotificationResponse) {
        guard response.notification.request.content.categoryIdentifier == category else { return }
        SmartRefresh.forceNext = true
        SmartRefresh.scheduleCheck()
    }
}
#endif

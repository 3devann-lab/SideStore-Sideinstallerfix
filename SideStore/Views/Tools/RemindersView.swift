//
//  RemindersView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UserNotifications

struct RemindersView: View {
    private struct Upcoming: Identifiable {
        let id: String
        let title: String
        let date: Date
    }

    @State private var enabled = UserDefaults.standard.refreshRemindersEnabled
    @State private var authorized: Bool?
    @State private var upcoming: [Upcoming] = []

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("Reminders", comment: "")) {
            ToolSection(NSLocalizedString("Refresh reminders", comment: ""), icon: "bell.badge.fill") {
                Toggle(NSLocalizedString("Remind me before apps expire", comment: ""), isOn: $enabled)
                    .onChange(of: enabled) { value in
                        UserDefaults.standard.refreshRemindersEnabled = value
                        if value { RefreshReminders.requestPermission() }
                        RefreshReminders.reschedule()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { load() }
                    }
                Text(NSLocalizedString("You get a notification 2 days and 12 hours before apps expire. Tap Refresh Now on it and SideStore opens and refreshes them. Refreshing still needs Wi-Fi and the WireGuard tunnel.", comment: ""))
                    .font(.footnote)
                    .foregroundColor(.secondary)
                if authorized == false {
                    Label(NSLocalizedString("Notifications are off for SideStore. Turn them on in Settings › Notifications › SideStore.", comment: ""),
                          systemImage: "bell.slash.fill")
                        .font(.footnote)
                        .foregroundColor(.orange)
                    SwiftUI.Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    } label: {
                        Label(NSLocalizedString("Open Settings", comment: ""), systemImage: "gear").frame(maxWidth: .infinity)
                    }
                    .glassButton()
                }
            }
            ToolSection(NSLocalizedString("Coming up", comment: ""), icon: "calendar") {
                if upcoming.isEmpty {
                    Text(enabled
                         ? NSLocalizedString("Nothing scheduled yet. Reminders appear here once you have apps installed.", comment: "")
                         : NSLocalizedString("Reminders are off.", comment: ""))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                ForEach(upcoming) { item in
                    HStack {
                        Image(systemName: "bell.fill").foregroundColor(.orange)
                        Text(item.title).font(.subheadline)
                        Spacer()
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .onAppear {
            RefreshReminders.reschedule()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { load() }
        }
    }

    private func load() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                authorized = status == .notDetermined ? nil : (status == .authorized || status == .provisional)
            }
        }
        center.getPendingNotificationRequests { requests in
            let items = requests
                .filter { $0.content.categoryIdentifier == RefreshReminders.category }
                .compactMap { request -> Upcoming? in
                    guard let trigger = request.trigger as? UNCalendarNotificationTrigger,
                          let date = trigger.nextTriggerDate() else { return nil }
                    return Upcoming(id: request.identifier, title: request.content.title, date: date)
                }
                .sorted { $0.date < $1.date }
            DispatchQueue.main.async { upcoming = items }
        }
    }
}

struct SetupReplayView: View {
    @Environment(\.dismiss) private var dismiss

    init() {}

    var body: some View {
        OnboardingView(onFinish: { dismiss() })
            .navigationBarHidden(true)
    }
}
#endif

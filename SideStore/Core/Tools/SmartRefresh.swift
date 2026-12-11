//
//  SmartRefresh.swift
//  SideStore
//

#if os(iOS)
import UIKit
import CoreData

@MainActor
enum SmartRefresh {
    private static var isRunning = false

    static func scheduleCheck() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await runIfNeeded()
        }
    }

    static func appsNeedingRefresh(in context: NSManagedObjectContext) -> [InstalledApp] {
        let now = Date()
        let threshold = now.addingTimeInterval(TimeInterval(UserDefaults.standard.smartRefreshDays) * 86_400)
        return InstalledApp.fetchAppsForRefreshingAll(in: context).filter { app in
            guard !app.isRefreshing, app.expirationDate < threshold else { return false }
            if app.bundleIdentifier == StoreApp.altstoreAppID {
                return app.expirationDate < now.addingTimeInterval(86_400)
            }
            return true
        }
    }

    static func runIfNeeded() async {
        let defaults = UserDefaults.standard
        guard defaults.smartRefreshEnabled, !isRunning,
              DatabaseManager.shared.isStarted, AuthManager.shared.isAuthenticated,
              UIApplication.shared.applicationState == .active else { return }
        if let last = defaults.lastSmartRefreshDate, Date().timeIntervalSince(last) < 3_600 { return }

        let apps = appsNeedingRefresh(in: DatabaseManager.shared.viewContext)
        guard !apps.isEmpty else { return }

        isRunning = true
        guard case .success = await isMinimuxerReady() else {
            isRunning = false
            return
        }
        defaults.lastSmartRefreshDate = Date()

        let presenter = UIGlass.topViewController()
        if let presenter {
            let text = String(format: NSLocalizedString("Refreshing %d app(s) that expire soon", comment: ""), apps.count)
            ToastView(text: text, detailText: apps.map(\.name).joined(separator: ", ")).show(in: presenter)
        }

        let group = AppManager.shared.refresh(apps, presentingViewController: presenter)
        group.completionHandler = { results in
            DispatchQueue.main.async {
                isRunning = false
                let failures = results.values.filter {
                    if case .failure(let error) = $0, !(error is CancellationError) { return true }
                    return false
                }
                guard let presenter = UIGlass.topViewController() else { return }
                if failures.isEmpty {
                    ToastView(text: NSLocalizedString("Apps refreshed", comment: ""), detailText: nil).show(in: presenter)
                } else {
                    let text = String(format: NSLocalizedString("%d app(s) couldn't refresh", comment: ""), failures.count)
                    ToastView(text: text, detailText: NSLocalizedString("Open Tools › Troubleshooter for help.", comment: ""), opensLog: true).show(in: presenter)
                }
            }
        }
    }
}
#endif

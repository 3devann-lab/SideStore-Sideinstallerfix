//
//  PipelineActivity.swift
//  SideStore
//

import Foundation
import CoreData

enum PipelineActivity {
    enum Kind: String {
        case install
        case update
        case refresh
    }

    struct Item {
        let bundleID: String
        let name: String
        let source: URL?
        let sourceName: String?
        let previousExpiry: Date?
    }

    struct Token {
        let kind: Kind
        let items: [Item]
    }

    static let didFinish = Notification.Name("SideStorePipelineDidFinish")

    private static func read<T>(_ app: AppProtocol, _ body: () -> T) -> T {
        if let object = app as? NSManagedObject, let context = object.managedObjectContext {
            var value: T?
            context.performAndWait { value = body() }
            return value!
        }
        return body()
    }

    static func began(_ operations: [AppOperation], progress: Progress) -> Token? {
        guard let first = operations.first else { return nil }
        let kind: Kind
        switch first {
        case .install, .reinstall: kind = .install
        case .update: kind = .update
        case .refresh: kind = .refresh
        default: return nil
        }

        let items: [Item] = operations.map { operation in
            let app = operation.app
            return read(app) {
                let expiry = (app as? InstalledApp)?.expirationDate
                let sourceName = app.storeApp?.source?.name
                return Item(bundleID: operation.bundleIdentifier, name: app.name, source: app.url, sourceName: sourceName, previousExpiry: expiry)
            }
        }

        let token = Token(kind: kind, items: items)
        #if os(iOS)
        let title: String
        switch kind {
        case .refresh:
            title = items.count == 1
                ? String(format: NSLocalizedString("Refreshing %@", comment: ""), items[0].name)
                : String(format: NSLocalizedString("Refreshing %d apps", comment: ""), items.count)
        case .install:
            title = String(format: NSLocalizedString("Installing %@", comment: ""), items.first?.name ?? "")
        case .update:
            title = String(format: NSLocalizedString("Updating %@", comment: ""), items.first?.name ?? "")
        }
        let detail = items.map(\.name).joined(separator: ", ")
        let activityKind: LiveActivityKind = kind == .refresh ? .refresh : .install
        Task { @MainActor in
            LiveActivityManager.shared.start(activityKind, title: title, detail: detail, progress: progress)
        }
        #endif
        return token
    }

    static func finished(_ token: Token?, results: [String: Result<InstalledApp, Error>], error: Error?) {
        guard let token else { return }
        var successes = 0
        var failures: [(Item, Error)] = []

        for item in token.items {
            let result = results[item.bundleID] ?? error.map { .failure($0) }
            switch result {
            case .success(let installedApp):
                successes += 1
                let newExpiry: Date? = {
                    guard let context = installedApp.managedObjectContext else { return nil }
                    var date: Date?
                    context.performAndWait { date = installedApp.expirationDate }
                    return date
                }()
                switch token.kind {
                case .install:
                    SideloadStats.shared.record(.install(bundleID: item.bundleID, name: item.name, source: item.sourceName))
                case .update:
                    SideloadStats.shared.record(.update(bundleID: item.bundleID, name: item.name))
                case .refresh:
                    var gained = 0.0
                    if let old = item.previousExpiry, let new = newExpiry {
                        gained = new.timeIntervalSince(max(old, Date())) / 86_400
                    }
                    SideloadStats.shared.record(.refresh(bundleID: item.bundleID, name: item.name, daysGained: gained))
                }
            case .failure(let failure):
                if failure is CancellationError { continue }
                failures.append((item, failure))
                SideloadStats.shared.record(.failure)
            case .none:
                break
            }
        }

        #if os(iOS)
        let kind = token.kind
        let total = token.items.count
        let failureList = failures
        let succeeded = successes
        Task { @MainActor in
            let failed = !failureList.isEmpty
            let title: String
            if failed {
                title = total == 1
                    ? NSLocalizedString("Something went wrong", comment: "")
                    : String(format: NSLocalizedString("%d of %d failed", comment: ""), failureList.count, total)
            } else {
                switch kind {
                case .refresh: title = NSLocalizedString("Apps refreshed", comment: "")
                case .install: title = NSLocalizedString("Installed", comment: "")
                case .update: title = NSLocalizedString("Updated", comment: "")
                }
            }
            let detail = failed ? (failureList.first?.1.localizedDescription ?? "") : token.items.map(\.name).joined(separator: ", ")
            if succeeded == 0 && !failed {
                LiveActivityManager.shared.cancel()
            } else {
                LiveActivityManager.shared.finish(title: title, detail: detail, failed: failed)
            }

            if kind != .refresh, let (item, failure) = failureList.first {
                InstallDoctor.shared.handleFailure(appName: item.name, bundleID: item.bundleID, source: item.source, error: failure)
            }

            switch kind {
            case .refresh: ScriptTriggers.fire(.afterRefresh)
            case .install, .update: ScriptTriggers.fire(.afterInstall)
            }
            NotificationCenter.default.post(name: didFinish, object: nil)
        }
        #endif
    }
}

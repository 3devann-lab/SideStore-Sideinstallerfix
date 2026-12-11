//
//  LiveActivityManager.swift
//  SideStore
//

#if os(iOS)
import Foundation
import UIKit
#if canImport(ActivityKit)
import ActivityKit
#endif

extension UserDefaults {
    var liveActivitiesEnabled: Bool {
        get { object(forKey: "liveActivitiesEnabled") as? Bool ?? true }
        set { set(newValue, forKey: "liveActivitiesEnabled") }
    }
}

enum LiveActivityKind: String {
    case refresh
    case install
    case pairing
    case jit
}

@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    private var current: AnyObject?
    private var watcher: Task<Void, Never>?
    private var lastProgress: Double = -1

    private init() {}

    var isAvailable: Bool {
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            return UserDefaults.standard.liveActivitiesEnabled && ActivityAuthorizationInfo().areActivitiesEnabled
        }
        #endif
        return false
    }

    func start(_ kind: LiveActivityKind, title: String, detail: String, code: String? = nil, progress: Progress? = nil) {
        guard isAvailable else { return }
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            endAllNow()
            let attributes = SideStoreActivityAttributes(kind: SideStoreActivityAttributes.Kind(rawValue: kind.rawValue) ?? .refresh,
                                                         accentHex: ThemeManager.shared.primaryColor.hexString)
            let state = SideStoreActivityAttributes.ContentState(title: title, detail: detail, progress: 0, code: code)
            do {
                let activity: Activity<SideStoreActivityAttributes>
                if #available(iOS 16.2, *) {
                    activity = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil), pushType: nil)
                } else {
                    activity = try Activity.request(attributes: attributes, contentState: state, pushType: nil)
                }
                current = activity
                lastProgress = -1
                if let progress { watch(progress, title: title, detail: detail) }
            } catch {
                debugLog("[LiveActivity] request failed: \(error)")
            }
        }
        #endif
    }

    func update(title: String, detail: String, progress: Double, code: String? = nil) {
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *), let activity = current as? Activity<SideStoreActivityAttributes> {
            let state = SideStoreActivityAttributes.ContentState(title: title, detail: detail, progress: progress, code: code)
            Task {
                if #available(iOS 16.2, *) {
                    await activity.update(ActivityContent(state: state, staleDate: nil))
                } else {
                    await activity.update(using: state)
                }
            }
        }
        #endif
    }

    func finish(title: String, detail: String, failed: Bool) {
        watcher?.cancel()
        watcher = nil
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *), let activity = current as? Activity<SideStoreActivityAttributes> {
            current = nil
            let state = SideStoreActivityAttributes.ContentState(title: title, detail: detail, progress: 1, finished: true, failed: failed)
            let dismissal = ActivityUIDismissalPolicy.after(Date().addingTimeInterval(failed ? 60 * 15 : 60 * 4))
            Task {
                if #available(iOS 16.2, *) {
                    await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: dismissal)
                } else {
                    await activity.end(using: state, dismissalPolicy: dismissal)
                }
            }
        }
        #endif
    }

    func cancel() {
        watcher?.cancel()
        watcher = nil
        endAllNow()
    }

    private func watch(_ progress: Progress, title: String, detail: String) {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let fraction = min(max(progress.fractionCompleted, 0), 1)
                if abs(fraction - self.lastProgress) >= 0.03 {
                    self.lastProgress = fraction
                    self.update(title: title, detail: detail, progress: fraction)
                }
            }
        }
    }

    private func endAllNow() {
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            current = nil
            for activity in Activity<SideStoreActivityAttributes>.activities {
                Task {
                    if #available(iOS 16.2, *) {
                        await activity.end(nil, dismissalPolicy: .immediate)
                    } else {
                        await activity.end(dismissalPolicy: .immediate)
                    }
                }
            }
        }
        #endif
    }
}
#endif

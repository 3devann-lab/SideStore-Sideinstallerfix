//
//  SideloadStats.swift
//  SideStore
//

import Foundation
import CoreData

struct SideloadAppStat: Codable, Hashable {
    var name: String
    var installs: Int = 0
    var refreshes: Int = 0
    var jit: Int = 0

    var score: Int { installs * 3 + refreshes + jit * 2 }
}

struct SideloadYearStats: Codable {
    var year: Int
    var installs = 0
    var updates = 0
    var refreshes = 0
    var failures = 0
    var daysSaved: Double = 0
    var jitLaunches = 0
    var locationsSet = 0
    var scriptsRun = 0
    var certificateSigns = 0
    var doctorFixes = 0
    var pairings = 0
    var apps: [String: SideloadAppStat] = [:]
    var sources: [String: Int] = [:]
    var activeDays: Set<String> = []
    var hours: [Int] = Array(repeating: 0, count: 24)
    var firstEvent: Date?
    var backfilled = false

    var topApp: SideloadAppStat? { apps.values.max { $0.score < $1.score } }
    var topSource: (name: String, count: Int)? {
        sources.max { $0.value < $1.value }.map { ($0.key, $0.value) }
    }
    var busiestHour: Int? {
        guard let peak = hours.max(), peak > 0 else { return nil }
        return hours.firstIndex(of: peak)
    }
    var totalActions: Int { installs + updates + refreshes + jitLaunches + locationsSet + scriptsRun + certificateSigns }
}

enum SideloadEvent {
    case install(bundleID: String, name: String, source: String?)
    case update(bundleID: String, name: String)
    case refresh(bundleID: String, name: String, daysGained: Double)
    case failure
    case jit(bundleID: String, name: String)
    case location
    case script
    case certificateSign
    case doctorFix
    case pairing
}

final class SideloadStats: @unchecked Sendable {
    static let shared = SideloadStats()
    static let didChange = Notification.Name("SideloadStatsDidChange")

    private let lock = NSLock()
    private let defaults = UserDefaults.standard

    private init() {}

    private func key(_ year: Int) -> String { "sideloadStats.\(year)" }

    static var currentYear: Int { Calendar.current.component(.year, from: Date()) }

    func stats(for year: Int = SideloadStats.currentYear) -> SideloadYearStats {
        lock.lock()
        defer { lock.unlock() }
        return load(year)
    }

    private func load(_ year: Int) -> SideloadYearStats {
        guard let data = defaults.data(forKey: key(year)),
              let stats = try? JSONDecoder().decode(SideloadYearStats.self, from: data) else {
            return SideloadYearStats(year: year)
        }
        return stats
    }

    private func save(_ stats: SideloadYearStats) {
        if let data = try? JSONEncoder().encode(stats) {
            defaults.set(data, forKey: key(stats.year))
        }
    }

    func record(_ event: SideloadEvent) {
        let now = Date()
        lock.lock()
        var stats = load(Self.currentYear)
        if stats.firstEvent == nil { stats.firstEvent = now }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        stats.activeDays.insert(formatter.string(from: now))
        let hour = Calendar.current.component(.hour, from: now)
        if stats.hours.count == 24 { stats.hours[hour] += 1 }

        switch event {
        case .install(let bundleID, let name, let source):
            stats.installs += 1
            stats.apps[bundleID, default: SideloadAppStat(name: name)].installs += 1
            if let source, !source.isEmpty { stats.sources[source, default: 0] += 1 }
        case .update(let bundleID, let name):
            stats.updates += 1
            stats.apps[bundleID, default: SideloadAppStat(name: name)].installs += 1
        case .refresh(let bundleID, let name, let daysGained):
            stats.refreshes += 1
            stats.daysSaved += max(daysGained, 0)
            stats.apps[bundleID, default: SideloadAppStat(name: name)].refreshes += 1
        case .failure:
            stats.failures += 1
        case .jit(let bundleID, let name):
            stats.jitLaunches += 1
            stats.apps[bundleID, default: SideloadAppStat(name: name)].jit += 1
        case .location:
            stats.locationsSet += 1
        case .script:
            stats.scriptsRun += 1
        case .certificateSign:
            stats.certificateSigns += 1
        case .doctorFix:
            stats.doctorFixes += 1
        case .pairing:
            stats.pairings += 1
        }
        save(stats)
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    @MainActor
    func backfillIfNeeded(context: NSManagedObjectContext) {
        let year = Self.currentYear
        lock.lock()
        var stats = load(year)
        guard !stats.backfilled else {
            lock.unlock()
            return
        }
        let calendar = Calendar.current
        for app in InstalledApp.fetchActiveApps(in: context) where app.bundleIdentifier != StoreApp.altstoreAppID {
            guard calendar.component(.year, from: app.installedDate) == year else { continue }
            if stats.apps[app.bundleIdentifier] == nil {
                stats.installs += 1
                var stat = SideloadAppStat(name: app.name)
                stat.installs = 1
                stats.apps[app.bundleIdentifier] = stat
                if let source = app.storeApp?.source?.name { stats.sources[source, default: 0] += 1 }
                if stats.firstEvent.map({ app.installedDate < $0 }) ?? true { stats.firstEvent = app.installedDate }
            }
        }
        stats.backfilled = true
        save(stats)
        lock.unlock()
    }
}

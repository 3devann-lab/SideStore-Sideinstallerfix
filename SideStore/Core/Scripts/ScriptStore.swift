//
//  ScriptStore.swift
//  SideStore
//

#if os(iOS)
import Foundation
import UIKit

enum ScriptTrigger: String, Codable, CaseIterable, Identifiable {
    case manual
    case appOpen
    case afterRefresh
    case afterInstall
    case url
    case shortcut

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manual: return NSLocalizedString("Manual", comment: "")
        case .appOpen: return NSLocalizedString("When SideStore opens", comment: "")
        case .afterRefresh: return NSLocalizedString("After a refresh", comment: "")
        case .afterInstall: return NSLocalizedString("After an install", comment: "")
        case .url: return NSLocalizedString("From a sidestore:// link", comment: "")
        case .shortcut: return NSLocalizedString("From Shortcuts", comment: "")
        }
    }

    var icon: String {
        switch self {
        case .manual: return "hand.tap"
        case .appOpen: return "app.badge"
        case .afterRefresh: return "arrow.triangle.2.circlepath"
        case .afterInstall: return "square.and.arrow.down"
        case .url: return "link"
        case .shortcut: return "square.stack.3d.up"
        }
    }

    static var automatic: [ScriptTrigger] { [.appOpen, .afterRefresh, .afterInstall, .url, .shortcut] }
}

struct SideStoreScript: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var triggers: Set<ScriptTrigger> = []
    var enabled = true
    var lastRun: Date?
    var lastSucceeded: Bool?
    var lastMessage: String?
    var runCount = 0
}

@MainActor
final class ScriptStore: ObservableObject {
    static let shared = ScriptStore()

    @Published private(set) var scripts: [SideStoreScript] = []

    let directory: URL
    private var indexURL: URL { directory.appendingPathComponent("scripts.json") }
    private var running: [UUID: ScriptRun] = [:]
    private var lastAutoRun: [UUID: Date] = [:]

    private init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        directory = documents.appendingPathComponent("Scripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let list = try? JSONDecoder().decode([SideStoreScript].self, from: data) else { return }
        scripts = list
    }

    private func save() {
        if let data = try? JSONEncoder().encode(scripts) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func fileURL(for script: SideStoreScript) -> URL {
        directory.appendingPathComponent("\(script.id.uuidString).js")
    }

    func source(of script: SideStoreScript) -> String {
        (try? String(contentsOf: fileURL(for: script), encoding: .utf8)) ?? ""
    }

    @discardableResult
    func create(name: String, source: String, triggers: Set<ScriptTrigger> = []) -> SideStoreScript {
        var unique = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if unique.isEmpty { unique = NSLocalizedString("Untitled Script", comment: "") }
        let base = unique
        var index = 2
        while scripts.contains(where: { $0.name.caseInsensitiveCompare(unique) == .orderedSame }) {
            unique = "\(base) \(index)"
            index += 1
        }
        let script = SideStoreScript(name: unique, triggers: triggers)
        try? source.write(to: fileURL(for: script), atomically: true, encoding: .utf8)
        scripts.append(script)
        save()
        return script
    }

    func update(_ script: SideStoreScript, source: String? = nil) {
        guard let index = scripts.firstIndex(where: { $0.id == script.id }) else { return }
        scripts[index] = script
        if let source { try? source.write(to: fileURL(for: script), atomically: true, encoding: .utf8) }
        save()
    }

    func delete(_ script: SideStoreScript) {
        running[script.id]?.cancel()
        try? FileManager.default.removeItem(at: fileURL(for: script))
        scripts.removeAll { $0.id == script.id }
        save()
    }

    func importFile(at url: URL) throws -> SideStoreScript {
        let source = try String(contentsOf: url, encoding: .utf8)
        return create(name: url.deletingPathExtension().lastPathComponent, source: source)
    }

    func script(named name: String) -> SideStoreScript? {
        scripts.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func isRunning(_ script: SideStoreScript) -> Bool { running[script.id] != nil }

    func stop(_ script: SideStoreScript) { running[script.id]?.cancel() }

    @discardableResult
    func run(_ script: SideStoreScript, trigger: ScriptTrigger, console: ScriptConsole? = nil,
             source override: String? = nil, completion: ((Result<Void, Error>) -> Void)? = nil) -> Bool {
        guard running[script.id] == nil else { return false }
        let code = override ?? source(of: script)
        let timeout: TimeInterval = trigger == .manual ? 600 : (trigger == .shortcut ? 25 : 120)
        let run = ScriptRun(name: script.name, source: code, trigger: trigger, console: console, timeout: timeout)
        running[script.id] = run
        SideloadStats.shared.record(.script)
        run.start { [weak self] result in
            guard let self else { return }
            self.running[script.id] = nil
            if var current = self.scripts.first(where: { $0.id == script.id }) {
                current.lastRun = Date()
                current.runCount += 1
                switch result {
                case .success:
                    current.lastSucceeded = true
                    current.lastMessage = nil
                case .failure(let error):
                    current.lastSucceeded = false
                    current.lastMessage = error.localizedDescription
                }
                self.update(current)
            }
            completion?(result)
        }
        objectWillChange.send()
        return true
    }

    func fireAutomatic(_ trigger: ScriptTrigger) {
        let now = Date()
        for script in scripts where script.enabled && script.triggers.contains(trigger) {
            if trigger == .appOpen, let last = lastAutoRun[script.id], now.timeIntervalSince(last) < 600 { continue }
            lastAutoRun[script.id] = now
            run(script, trigger: trigger)
        }
    }
}

enum ScriptTriggers {
    static func fire(_ trigger: ScriptTrigger) {
        DispatchQueue.main.async {
            ScriptStore.shared.fireAutomatic(trigger)
        }
    }

    @MainActor
    static func runFromURL(named name: String) -> Bool {
        guard let script = ScriptStore.shared.script(named: name) else {
            if let presenter = UIGlass.topViewController() {
                ToastView(text: String(format: NSLocalizedString("No script named “%@”", comment: ""), name), detailText: nil).show(in: presenter)
            }
            return false
        }
        guard script.enabled, script.triggers.contains(.url) else {
            if let presenter = UIGlass.topViewController() {
                ToastView(text: String(format: NSLocalizedString("“%@” can't be run from links", comment: ""), script.name),
                          detailText: NSLocalizedString("Turn on “From a sidestore:// link” in the script's triggers.", comment: "")).show(in: presenter)
            }
            return false
        }
        return ScriptStore.shared.run(script, trigger: .url)
    }
}
#endif

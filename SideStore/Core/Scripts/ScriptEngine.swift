//
//  ScriptEngine.swift
//  SideStore
//

#if os(iOS)
import Foundation
import UIKit
import CoreData
import JavaScriptCore
import UserNotifications
import Minimuxer

enum ScriptError: LocalizedError {
    case cancelled
    case timedOut
    case syntax(String)
    case notFound(String)
    case badArgument(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: return NSLocalizedString("The script was stopped.", comment: "")
        case .timedOut: return NSLocalizedString("The script ran too long and was stopped.", comment: "")
        case .syntax(let message): return message
        case .notFound(let what): return String(format: NSLocalizedString("Couldn't find %@.", comment: ""), what)
        case .badArgument(let message): return message
        }
    }
}

struct ScriptLogLine: Identifiable, Hashable {
    enum Level: String { case log, warn, error, info }

    let id = UUID()
    let level: Level
    let text: String
    let date = Date()
}

@MainActor
final class ScriptConsole: ObservableObject {
    @Published private(set) var lines: [ScriptLogLine] = []
    @Published var isRunning = false

    func append(_ line: ScriptLogLine) {
        lines.append(line)
        if lines.count > 500 { lines.removeFirst(lines.count - 500) }
    }

    func clear() { lines.removeAll() }
}

private final class ScriptThread: Thread {
    private var runLoop: CFRunLoop?
    private var keepRunning = true
    private let ready = DispatchSemaphore(value: 0)

    func startAndWait() {
        stackSize = 4 << 20
        start()
        ready.wait()
    }

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        RunLoop.current.add(NSMachPort(), forMode: .default)
        ready.signal()
        while keepRunning {
            autoreleasepool { _ = RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
    }

    func perform(_ block: @escaping () -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    func stop() {
        perform {
            self.keepRunning = false
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
    }
}

final class ScriptRun: @unchecked Sendable {
    let name: String
    let trigger: ScriptTrigger
    let console: ScriptConsole?

    private let source: String
    private let timeout: TimeInterval
    private let thread = ScriptThread()
    private var context: JSContext!
    private let lock = NSLock()
    private var _cancelled = false
    private var finished = false
    private var completion: ((Result<Void, Error>) -> Void)?

    private static var retained: [ObjectIdentifier: ScriptRun] = [:]

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }

    init(name: String, source: String, trigger: ScriptTrigger, console: ScriptConsole?, timeout: TimeInterval) {
        self.name = name
        self.source = source
        self.trigger = trigger
        self.console = console
        self.timeout = timeout
    }

    func start(completion: @escaping (Result<Void, Error>) -> Void) {
        self.completion = completion
        DispatchQueue.main.async { ScriptRun.retained[ObjectIdentifier(self)] = self }
        Task { @MainActor in self.console?.isRunning = true }
        thread.name = "SideStore.Script.\(name)"
        thread.startAndWait()
        thread.perform { self.boot() }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish(.failure(ScriptError.timedOut))
        }
    }

    func cancel() {
        finish(.failure(ScriptError.cancelled))
    }

    private func finish(_ result: Result<Void, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        _cancelled = true
        let completion = self.completion
        self.completion = nil
        lock.unlock()

        switch result {
        case .success: log(.info, NSLocalizedString("Finished", comment: ""))
        case .failure(let error): log(.error, error.localizedDescription)
        }
        thread.perform {
            self.context?.exceptionHandler = nil
            self.context = nil
        }
        thread.stop()
        DispatchQueue.main.async {
            self.console?.isRunning = false
            completion?(result)
            ScriptRun.retained[ObjectIdentifier(self)] = nil
        }
    }

    private func log(_ level: ScriptLogLine.Level, _ text: String) {
        let line = ScriptLogLine(level: level, text: text)
        DispatchQueue.main.async { self.console?.append(line) }
    }

    private func boot() {
        guard let context = JSContext(virtualMachine: JSVirtualMachine()) else {
            finish(.failure(ScriptError.syntax("JavaScriptCore is unavailable.")))
            return
        }
        self.context = context
        context.name = name
        context.exceptionHandler = { [weak self] _, exception in
            guard let self else { return }
            let message = exception?.toString() ?? "Error"
            let line = exception?.objectForKeyedSubscript("line")?.toInt32() ?? 0
            self.log(.error, line > 0 ? "Line \(line): \(message)" : message)
        }
        installAPI(in: context)
        context.evaluateScript(ScriptRun.prelude)

        let wrapped = "(async () => {" + source + "\n})()"
        guard let promise = context.evaluateScript(wrapped), promise.isObject,
              promise.hasProperty("then") else {
            finish(.failure(ScriptError.syntax(NSLocalizedString("The script has a syntax error. Check the console.", comment: ""))))
            return
        }
        let done: @convention(block) (JSValue?) -> Void = { [weak self] _ in self?.finish(.success(())) }
        let failed: @convention(block) (JSValue?) -> Void = { [weak self] error in
            let message = error?.toString() ?? "Error"
            self?.finish(.failure(ScriptError.syntax(message)))
        }
        promise.invokeMethod("then", withArguments: [unsafeBitCast(done, to: AnyObject.self),
                                                     unsafeBitCast(failed, to: AnyObject.self)])
    }

    private func jsError(_ error: Error) -> Any {
        JSValue(newErrorFromMessage: error.localizedDescription, in: context) as Any
    }

    private func promise(_ work: @escaping @MainActor () async throws -> Any?) -> JSValue {
        let context = self.context!
        return JSValue(newPromiseIn: context) { [weak self] resolve, reject in
            guard let self, let resolve, let reject else { return }
            Task { @MainActor in
                let result: Result<Any?, Error>
                if self.isCancelled {
                    result = .failure(ScriptError.cancelled)
                } else {
                    do { result = .success(try await work()) } catch { result = .failure(error) }
                }
                self.thread.perform {
                    guard !self.isCancelled, self.context != nil else { return }
                    switch result {
                    case .success(let value): resolve.call(withArguments: [value ?? NSNull()])
                    case .failure(let error): reject.call(withArguments: [self.jsError(error)])
                    }
                }
            }
        }
    }

    private func describe(_ value: JSValue) -> String {
        if value.isUndefined { return "undefined" }
        if value.isNull { return "null" }
        if value.isString || value.isNumber || value.isBoolean { return value.toString() }
        if value.hasProperty("message"), value.hasProperty("stack") { return value.toString() }
        let json = context.objectForKeyedSubscript("JSON")?.invokeMethod("stringify", withArguments: [value, NSNull(), 2])
        return json?.toString() ?? value.toString()
    }

    private func logger(_ level: ScriptLogLine.Level) -> @convention(block) () -> Void {
        return { [weak self] in
            guard let self else { return }
            let args = (JSContext.currentArguments() as? [JSValue]) ?? []
            self.log(level, args.map(self.describe).joined(separator: " "))
        }
    }

    private func installAPI(in context: JSContext) {
        let console = JSValue(newObjectIn: context)!
        console.setObject(unsafeBitCast(logger(.log), to: AnyObject.self), forKeyedSubscript: "log" as NSString)
        console.setObject(unsafeBitCast(logger(.info), to: AnyObject.self), forKeyedSubscript: "info" as NSString)
        console.setObject(unsafeBitCast(logger(.warn), to: AnyObject.self), forKeyedSubscript: "warn" as NSString)
        console.setObject(unsafeBitCast(logger(.error), to: AnyObject.self), forKeyedSubscript: "error" as NSString)
        context.setObject(console, forKeyedSubscript: "console" as NSString)

        let api = JSValue(newObjectIn: context)!
        func add<T>(_ name: String, _ block: T) {
            api.setObject(unsafeBitCast(block, to: AnyObject.self), forKeyedSubscript: name as NSString)
        }

        add("log", logger(.log))
        api.setObject(["trigger": trigger.rawValue, "script": name], forKeyedSubscript: "context" as NSString)

        let apps: @convention(block) () -> JSValue = { in
            self.promise { try await ScriptAPI.apps() }
        }
        add("apps", apps)

        let refreshAll: @convention(block) () -> JSValue = { in
            self.promise { try await ScriptAPI.refresh(bundleIDs: nil) }
        }
        add("refreshAll", refreshAll)

        let refresh: @convention(block) (JSValue) -> JSValue = { value in
            let ids: [String]
            if value.isArray { ids = (value.toArray() as? [String]) ?? [] } else { ids = [value.toString()] }
            return self.promise { try await ScriptAPI.refresh(bundleIDs: ids) }
        }
        add("refresh", refresh)

        let install: @convention(block) (String) -> JSValue = { url in
            self.promise { try await ScriptAPI.install(url) }
        }
        add("install", install)

        let notify: @convention(block) (String, JSValue) -> JSValue = { title, body in
            let text = body.isUndefined ? "" : body.toString() ?? ""
            return self.promise { await ScriptAPI.notify(title: title, body: text) }
        }
        add("notify", notify)

        let alert: @convention(block) (String, JSValue) -> JSValue = { title, body in
            let text = body.isUndefined ? nil : body.toString()
            return self.promise { await ScriptAPI.alert(title: title, message: text) }
        }
        add("alert", alert)

        let confirm: @convention(block) (String, JSValue) -> JSValue = { title, body in
            let text = body.isUndefined ? nil : body.toString()
            return self.promise { await ScriptAPI.confirm(title: title, message: text) }
        }
        add("confirm", confirm)

        let wifi: @convention(block) () -> JSValue = { in
            self.promise { minimuxer.network.isWifiSatisfied }
        }
        add("wifi", wifi)

        let tunnel: @convention(block) () -> JSValue = { in
            self.promise {
                if case .success = await isMinimuxerReady() { return true }
                return false
            }
        }
        add("tunnel", tunnel)

        let battery: @convention(block) () -> JSValue = { in
            self.promise { ScriptAPI.battery() }
        }
        add("battery", battery)

        let device: @convention(block) () -> JSValue = { in
            self.promise { ScriptAPI.device() }
        }
        add("device", device)

        let setLocation: @convention(block) (Double, Double) -> JSValue = { lat, lon in
            self.promise {
                guard (-90...90).contains(lat), (-180...180).contains(lon) else {
                    throw ScriptError.badArgument(NSLocalizedString("Latitude or longitude is out of range.", comment: ""))
                }
                try await LocationSimulator.shared.set(latitude: lat, longitude: lon)
                return true
            }
        }
        add("setLocation", setLocation)

        let clearLocation: @convention(block) () -> JSValue = { in
            self.promise { try await LocationSimulator.shared.clear(); return true }
        }
        add("clearLocation", clearLocation)

        let jit: @convention(block) (String) -> JSValue = { bundleID in
            self.promise { try await ScriptAPI.jit(bundleID) }
        }
        add("jit", jit)

        let open: @convention(block) (String) -> JSValue = { link in
            self.promise {
                guard let url = URL(string: link) else { throw ScriptError.badArgument("Bad URL: \(link)") }
                return await UIApplication.shared.open(url)
            }
        }
        add("openURL", open)

        let wait: @convention(block) (Double) -> JSValue = { ms in
            self.promise {
                let nanos = UInt64(max(0, min(ms, 600_000)) * 1_000_000)
                try await Task.sleep(nanoseconds: nanos)
                return nil
            }
        }
        add("wait", wait)

        let fetch: @convention(block) (String, JSValue) -> JSValue = { url, options in
            let dict = options.isObject ? (options.toDictionary() as? [String: Any]) ?? [:] : [:]
            return self.promise { try await ScriptAPI.fetch(url, options: dict) }
        }
        add("_fetch", fetch)

        let storage = JSValue(newObjectIn: context)!
        let get: @convention(block) (String) -> JSValue = { key in
            guard let data = UserDefaults.standard.data(forKey: "script.storage.\(key)"),
                  let value = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) else {
                return JSValue(nullIn: JSContext.current())
            }
            return JSValue(object: value, in: JSContext.current())
        }
        let set: @convention(block) (String, JSValue) -> Void = { key, value in
            if value.isUndefined || value.isNull {
                UserDefaults.standard.removeObject(forKey: "script.storage.\(key)")
                return
            }
            if let object = value.toObject(),
               let data = try? JSONSerialization.data(withJSONObject: object, options: .fragmentsAllowed) {
                UserDefaults.standard.set(data, forKey: "script.storage.\(key)")
            }
        }
        storage.setObject(unsafeBitCast(get, to: AnyObject.self), forKeyedSubscript: "get" as NSString)
        storage.setObject(unsafeBitCast(set, to: AnyObject.self), forKeyedSubscript: "set" as NSString)
        api.setObject(storage, forKeyedSubscript: "storage" as NSString)

        context.setObject(api, forKeyedSubscript: "sidestore" as NSString)
    }

    private static let prelude = """
    globalThis.wait = (ms) => sidestore.wait(ms);
    globalThis.sleep = globalThis.wait;
    globalThis.setTimeout = (fn, ms) => { sidestore.wait(ms || 0).then(() => fn()); return 0; };
    globalThis.fetch = async (url, options) => {
      const r = await sidestore._fetch(String(url), options || {});
      return { status: r.status, ok: r.ok, headers: r.headers, text: async () => r.body, json: async () => JSON.parse(r.body) };
    };
    sidestore.expiring = async (days) => {
      const list = await sidestore.apps();
      return list.filter(a => a.daysLeft <= (days === undefined ? 2 : days));
    };
    """
}

@MainActor
enum ScriptAPI {
    private static func ensureDatabase() async throws {
        if !DatabaseManager.shared.isStarted { try await DatabaseManager.shared.start() }
    }

    private static func activeApps() async throws -> [InstalledApp] {
        try await ensureDatabase()
        let request = InstalledApp.fetchRequest() as NSFetchRequest<InstalledApp>
        request.predicate = NSPredicate(format: "%K == YES", #keyPath(InstalledApp.isActive))
        request.sortDescriptors = [NSSortDescriptor(keyPath: \InstalledApp.expirationDate, ascending: true)]
        return try DatabaseManager.shared.viewContext.fetch(request)
    }

    static func apps() async throws -> [[String: Any]] {
        let formatter = ISO8601DateFormatter()
        return try await activeApps().map { app in
            let days = app.expirationDate.timeIntervalSinceNow / 86_400
            return [
                "name": app.name,
                "bundleID": app.bundleIdentifier,
                "installedBundleID": app.resignedBundleIdentifier,
                "version": app.version,
                "expires": formatter.string(from: app.expirationDate),
                "refreshed": formatter.string(from: app.refreshedDate),
                "daysLeft": (days * 10).rounded() / 10,
                "isSideStore": app.bundleIdentifier == StoreApp.altstoreAppID,
            ]
        }
    }

    static func refresh(bundleIDs: [String]?) async throws -> [String: Any] {
        try await ensureDatabase()
        let context = DatabaseManager.shared.viewContext
        var apps = InstalledApp.fetchAppsForRefreshingAll(in: context).filter { !$0.isRefreshing }
        if let bundleIDs {
            let wanted = Set(bundleIDs)
            apps = apps.filter { wanted.contains($0.bundleIdentifier) || wanted.contains($0.resignedBundleIdentifier) }
            if apps.isEmpty { throw ScriptError.notFound(bundleIDs.joined(separator: ", ")) }
        }
        guard !apps.isEmpty else { return ["refreshed": [String](), "failed": [String]()] }

        let names = Dictionary(apps.map { ($0.bundleIdentifier, $0.name) }, uniquingKeysWith: { a, _ in a })
        let results: [String: Result<InstalledApp, Error>] = await withCheckedContinuation { continuation in
            let group = AppManager.shared.refresh(apps, presentingViewController: UIGlass.topViewController())
            group.completionHandler = { results in continuation.resume(returning: results) }
        }
        var refreshed: [String] = []
        var failed: [[String: String]] = []
        for (bundleID, result) in results {
            let name = names[bundleID] ?? bundleID
            switch result {
            case .success: refreshed.append(name)
            case .failure(let error): failed.append(["name": name, "error": error.localizedDescription])
            }
        }
        RefreshReminders.reschedule()
        return ["refreshed": refreshed, "failed": failed]
    }

    static func install(_ link: String) async throws -> [String: Any] {
        guard let url = URL(string: link), url.scheme?.hasPrefix("http") == true || url.isFileURL else {
            throw ScriptError.badArgument("Bad URL: \(link)")
        }
        try await ensureDatabase()
        let installed: InstalledApp = try await withCheckedThrowingContinuation { continuation in
            AppManager.shared.install(.url(url), presentingViewController: UIGlass.topViewController()) { result in
                continuation.resume(with: result)
            }
        }
        return ["name": installed.name, "bundleID": installed.bundleIdentifier]
    }

    static func notify(title: String, body: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: "script.\(UUID().uuidString)", content: content, trigger: nil)
        return (try? await center.add(request)) != nil
    }

    static func alert(title: String, message: String?) async -> Bool {
        await withCheckedContinuation { continuation in
            guard let presenter = UIGlass.topViewController() else { continuation.resume(returning: false); return }
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default) { _ in
                continuation.resume(returning: true)
            })
            presenter.present(alert, animated: true)
        }
    }

    static func confirm(title: String, message: String?) async -> Bool {
        await withCheckedContinuation { continuation in
            guard let presenter = UIGlass.topViewController() else { continuation.resume(returning: false); return }
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in
                continuation.resume(returning: false)
            })
            alert.addAction(UIAlertAction(title: NSLocalizedString("OK", comment: ""), style: .default) { _ in
                continuation.resume(returning: true)
            })
            presenter.present(alert, animated: true)
        }
    }

    static func battery() -> [String: Any] {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let charging = device.batteryState == .charging || device.batteryState == .full
        let level = device.batteryLevel < 0 ? -1 : Int((device.batteryLevel * 100).rounded())
        return ["level": level, "charging": charging, "lowPower": ProcessInfo.processInfo.isLowPowerModeEnabled]
    }

    static func device() -> [String: Any] {
        let device = UIDevice.current
        return ["name": device.name, "model": device.model, "system": device.systemVersion,
                "sideStore": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""]
    }

    static func jit(_ bundleID: String) async throws -> [String: Any] {
        let apps = try await activeApps()
        let name = apps.first { $0.bundleIdentifier == bundleID || $0.resignedBundleIdentifier == bundleID }?.name ?? bundleID
        let target = apps.first { $0.bundleIdentifier == bundleID }?.resignedBundleIdentifier ?? bundleID
        let options = JITLaunchOptions(removeMemoryLimit: UserDefaults.standard.jitRemoveMemoryLimit)
        let result = try await JITLauncher.shared.launch(bundleID: target, name: name, options: options)
        return ["pid": Double(result.pid), "fallback": result.usedFallback]
    }

    static func fetch(_ link: String, options: [String: Any]) async throws -> [String: Any] {
        guard let url = URL(string: link), url.scheme == "https" || url.scheme == "http" else {
            throw ScriptError.badArgument("Bad URL: \(link)")
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = (options["method"] as? String)?.uppercased() ?? "GET"
        if let headers = options["headers"] as? [String: Any] {
            for (key, value) in headers { request.setValue("\(value)", forHTTPHeaderField: key) }
        }
        if let body = options["body"] {
            if let text = body as? String {
                request.httpBody = Data(text.utf8)
            } else if JSONSerialization.isValidJSONObject(body) {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                if request.value(forHTTPHeaderField: "Content-Type") == nil {
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                }
            }
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        var headers: [String: String] = [:]
        http?.allHeaderFields.forEach { headers["\($0.key)".lowercased()] = "\($0.value)" }
        let body = String(data: data.prefix(5_000_000), encoding: .utf8) ?? ""
        return ["status": status, "ok": (200..<300).contains(status), "headers": headers, "body": body]
    }
}
#endif

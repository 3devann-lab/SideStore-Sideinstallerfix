//
//  VersionBackups.swift
//  SideStore
//

#if os(iOS)
import Foundation

enum VersionBackups {
    struct Entry: Identifiable, Hashable {
        let url: URL
        let version: String
        let date: Date
        let size: Int64
        var id: URL { url }
    }

    static var root: URL {
        FileOps.documents.appendingPathComponent("Backups", isDirectory: true)
    }

    static func folder(for bundleID: String) -> URL {
        root.appendingPathComponent(bundleID, isDirectory: true)
    }

    static func entries(for bundleID: String) -> [Entry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(for: bundleID), includingPropertiesForKeys: keys)) ?? []
        return files
            .filter { $0.pathExtension.lowercased() == "ipa" }
            .map { url in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return Entry(url: url,
                             version: url.deletingPathExtension().lastPathComponent,
                             date: values?.contentModificationDate ?? .distantPast,
                             size: Int64(values?.fileSize ?? 0))
            }
            .sorted { $0.date > $1.date }
    }

    static func hasBackup(bundleID: String, version: String) -> Bool {
        FileManager.default.fileExists(atPath: destination(bundleID: bundleID, version: version).path)
    }

    private static func destination(bundleID: String, version: String) -> URL {
        let safe = version.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return folder(for: bundleID).appendingPathComponent("\(safe.isEmpty ? "unknown" : safe).ipa")
    }

    private static func stage(appURL: URL) throws -> URL {
        let fm = FileManager.default
        var app = appURL
        if appURL.pathExtension.lowercased() != "app" {
            let contents = (try? fm.contentsOfDirectory(at: appURL, includingPropertiesForKeys: nil)) ?? []
            guard let found = contents.first(where: { $0.pathExtension.lowercased() == "app" }) else { throw IPAEditorError.noAppBundle }
            app = found
        }
        let work = fm.temporaryDirectory.appendingPathComponent("Backup-\(UUID().uuidString)", isDirectory: true)
        let payload = work.appendingPathComponent("Payload", isDirectory: true)
        try fm.createDirectory(at: payload, withIntermediateDirectories: true)
        try fm.copyItem(at: app, to: payload.appendingPathComponent(app.lastPathComponent))
        return work
    }

    private static func pack(_ work: URL, bundleID: String, version: String) throws -> URL {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: work) }
        try fm.createDirectory(at: folder(for: bundleID), withIntermediateDirectories: true)
        let target = destination(bundleID: bundleID, version: version)
        let temp = target.appendingPathExtension("partial")
        try? fm.removeItem(at: temp)
        try fm.zipDirectory(at: work, to: temp, compressionLevel: .standard)
        try? fm.removeItem(at: target)
        try fm.moveItem(at: temp, to: target)
        prune(bundleID: bundleID)
        return target
    }

    static func save(appURL: URL, bundleID: String, version: String) throws -> URL {
        try pack(try stage(appURL: appURL), bundleID: bundleID, version: version)
    }

    static func archiveBeforeUpdate(_ app: InstalledApp) {
        guard UserDefaults.standard.keepVersionBackups else { return }
        let bundleID = app.bundleIdentifier
        let version = app.version
        guard !hasBackup(bundleID: bundleID, version: version),
              let work = try? stage(appURL: app.fileURL) else { return }
        Task.detached(priority: .utility) {
            _ = try? pack(work, bundleID: bundleID, version: version)
        }
    }

    static func prune(bundleID: String) {
        let keep = UserDefaults.standard.versionBackupsPerApp
        for entry in entries(for: bundleID).dropFirst(keep) {
            try? FileManager.default.removeItem(at: entry.url)
        }
    }

    static func delete(_ entry: Entry) {
        try? FileManager.default.removeItem(at: entry.url)
    }
}
#endif

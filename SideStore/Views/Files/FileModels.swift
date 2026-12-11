//
//  FileModels.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import SideSign

struct FileEntry: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    let size: Int64
    let modified: Date?

    var id: URL { url }
    var name: String { url.lastPathComponent }
    var ext: String { url.pathExtension.lowercased() }

    var kind: Kind {
        if isDirectory { return ext == "app" || ext == "appex" || ext == "framework" ? .bundle : .folder }
        switch ext {
        case "ipa", "tipa": return .ipa
        case "zip": return .archive
        case "plist", "entitlements", "mobileprovision": return ext == "mobileprovision" ? .other : .plist
        case "png", "jpg", "jpeg", "heic", "gif", "webp": return .image
        default:
            return Self.textExtensions.contains(ext) ? .text : .other
        }
    }

    enum Kind {
        case folder, bundle, ipa, archive, plist, image, text, other
    }

    static let textExtensions: Set<String> = [
        "txt", "json", "xml", "strings", "conf", "js", "md", "log", "html", "css", "csv",
        "yml", "yaml", "sh", "swift", "c", "h", "m", "py", "ini", "cfg", "storyboard", "xib"
    ]

    var icon: String {
        switch kind {
        case .folder: return "folder.fill"
        case .bundle: return "shippingbox.fill"
        case .ipa: return "app.badge.fill"
        case .archive: return "doc.zipper"
        case .plist: return "list.bullet.rectangle.fill"
        case .image: return "photo.fill"
        case .text: return "doc.text.fill"
        case .other: return "doc.fill"
        }
    }

    var tint: Color {
        switch kind {
        case .folder, .bundle: return .sideStorePrimary
        case .ipa: return .blue
        case .archive: return .orange
        case .plist: return .teal
        case .image: return .pink
        case .text: return .gray
        case .other: return .secondary
        }
    }
}

enum FileSort: String, CaseIterable {
    case name, date, size

    var title: String {
        switch self {
        case .name: return NSLocalizedString("Name", comment: "")
        case .date: return NSLocalizedString("Date", comment: "")
        case .size: return NSLocalizedString("Size", comment: "")
        }
    }
}

@MainActor
final class FolderModel: ObservableObject {
    let url: URL
    @Published var entries: [FileEntry] = []
    @Published var sort: FileSort = .name {
        didSet { reload() }
    }
    @Published var busyMessage: String?
    @Published var errorMessage: String?

    init(url: URL) {
        self.url = url
    }

    func reload() {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [])) ?? []
        var result = urls.compactMap { item -> FileEntry? in
            let values = try? item.resourceValues(forKeys: Set(keys))
            return FileEntry(url: item,
                             isDirectory: values?.isDirectory ?? false,
                             size: Int64(values?.fileSize ?? 0),
                             modified: values?.contentModificationDate)
        }
        result.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            switch sort {
            case .name: return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            case .date: return (lhs.modified ?? .distantPast) > (rhs.modified ?? .distantPast)
            case .size: return lhs.size > rhs.size
            }
        }
        entries = result
    }

    func run(_ message: String, _ work: @escaping @Sendable () throws -> Void) {
        busyMessage = message
        Task {
            let error = await Task.detached(priority: .userInitiated) { () -> Error? in
                do {
                    try work()
                    return nil
                } catch {
                    return error
                }
            }.value
            busyMessage = nil
            if let error { errorMessage = error.localizedDescription }
            reload()
        }
    }

    func createFolder(named name: String) {
        perform { try FileManager.default.createDirectory(at: FileOps.uniqueURL(self.url.appendingPathComponent(name)), withIntermediateDirectories: false) }
    }

    func createTextFile(named name: String) {
        perform {
            let target = FileOps.uniqueURL(self.url.appendingPathComponent(name.contains(".") ? name : name + ".txt"))
            try Data().write(to: target)
        }
    }

    func rename(_ entry: FileEntry, to newName: String) {
        perform {
            let target = entry.url.deletingLastPathComponent().appendingPathComponent(newName)
            guard target != entry.url else { return }
            try FileManager.default.moveItem(at: entry.url, to: FileOps.uniqueURL(target))
        }
    }

    func duplicate(_ entry: FileEntry) {
        let source = entry.url
        run(NSLocalizedString("Duplicating…", comment: "")) {
            try FileManager.default.copyItem(at: source, to: FileOps.uniqueURL(source))
        }
    }

    func delete(_ entry: FileEntry) {
        perform { try FileManager.default.removeItem(at: entry.url) }
    }

    func unzip(_ entry: FileEntry) {
        let source = entry.url
        let folder = url
        run(NSLocalizedString("Extracting…", comment: "")) {
            let target = FileOps.uniqueURL(folder.appendingPathComponent(source.deletingPathExtension().lastPathComponent))
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            do {
                try FileManager.default.unzipArchive(at: source, to: target)
            } catch {
                try? FileManager.default.removeItem(at: target)
                throw error
            }
        }
    }

    func compress(_ entry: FileEntry, asIPA: Bool = false) {
        let source = entry.url
        let folder = url
        run(NSLocalizedString("Compressing…", comment: "")) {
            let ext = asIPA ? "ipa" : "zip"
            let target = FileOps.uniqueURL(folder.appendingPathComponent(source.deletingPathExtension().lastPathComponent).appendingPathExtension(ext))
            try FileOps.zip(source, to: target)
        }
    }

    func importItems(_ urls: [URL]) {
        let folder = url
        run(NSLocalizedString("Importing…", comment: "")) {
            for source in urls {
                let scoped = source.startAccessingSecurityScopedResource()
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                try FileManager.default.copyItem(at: source, to: FileOps.uniqueURL(folder.appendingPathComponent(source.lastPathComponent)))
            }
        }
    }

    private func perform(_ work: () throws -> Void) {
        do {
            try work()
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
    }
}

enum FileOps {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let folder = url.deletingLastPathComponent()
        var index = 2
        while true {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            let candidate = folder.appendingPathComponent(name)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            index += 1
        }
    }

    static func zip(_ source: URL, to target: URL) throws {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory)
        if isDirectory.boolValue {
            try FileManager.default.zipDirectory(at: source, to: target, compressionLevel: .standard)
        } else {
            let staging = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: source, to: staging.appendingPathComponent(source.lastPathComponent))
            try FileManager.default.zipDirectory(at: staging, to: target, compressionLevel: .standard)
        }
    }

    static func formattedSize(_ size: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let item as URL in enumerator {
            total += Int64((try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    @MainActor
    static func install(_ url: URL) {
        NotificationCenter.default.post(name: AppDelegate.importAppDeepLinkNotification, object: nil,
                                        userInfo: [AppDelegate.importAppDeepLinkURLKey: url])
    }
}
#endif

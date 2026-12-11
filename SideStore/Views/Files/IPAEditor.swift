//
//  IPAEditor.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import SideSign

enum IPAEditorError: LocalizedError {
    case noAppBundle
    case unreadableInfoPlist

    var errorDescription: String? {
        switch self {
        case .noAppBundle: return NSLocalizedString("This IPA has no app inside its Payload folder.", comment: "")
        case .unreadableInfoPlist: return NSLocalizedString("The app's Info.plist couldn't be read.", comment: "")
        }
    }
}

struct IPAOptions: Equatable {
    var name = ""
    var bundleID = ""
    var version = ""
    var build = ""
    var minimumOS = ""
    var fileSharing = false
    var allDevices = false
    var removeSupportedDevices = false
    var proMotion = false
    var gameMode = false
    var removeRequiresFullScreen = false
    var removeExtensions = false
    var removeWatchApp = false
    var removeURLSchemes = false
    var overwriteOriginal = false
}

@MainActor
final class IPAEditorModel: ObservableObject {
    let ipaURL: URL

    @Published var isLoading = true
    @Published var isSaving = false
    @Published var loadError: String?
    @Published var saveError: String?
    @Published var savedURL: URL?

    @Published var options = IPAOptions()
    @Published var icon: UIImage?
    @Published var newIcon: UIImage?
    @Published var appSize: Int64 = 0
    @Published var extensionCount = 0
    @Published var hasWatchApp = false
    @Published var hasSupportedDevices = false
    @Published var urlSchemeCount = 0
    @Published var entitlementKeys: [String] = []
    @Published var entitlementsEdited = false
    @Published var pendingInjections: [URL] = []
    @Published var injectionReport: InjectionReport?
    @Published var linkedTweakLibraries: [String] = []

    private(set) var original = IPAOptions()
    private(set) var workDirectory: URL?
    private(set) var appURL: URL?

    let makeCloneOnLoad: Bool

    init(ipaURL: URL, makeClone: Bool = false) {
        self.ipaURL = ipaURL
        self.makeCloneOnLoad = makeClone
    }

    deinit {
        if let workDirectory {
            try? FileManager.default.removeItem(at: workDirectory)
        }
    }

    var infoPlistURL: URL? { appURL?.appendingPathComponent("Info.plist") }

    var hasChanges: Bool {
        options != original || newIcon != nil || entitlementsEdited || !pendingInjections.isEmpty
    }

    var prepareEntitlementsURLAvailable: Bool { appURL != nil }

    var entitlementsFileURL: URL? { appURL?.appendingPathComponent(IPAEntitlementsFile.name) }

    func prepareEntitlementsFile() -> URL? {
        guard let appURL, let fileURL = entitlementsFileURL else { return nil }
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            let current = ALTApplication(fileURL: appURL)?.entitlements ?? [:]
            let plist = current.mapValues { $0 as Any }
            guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else { return nil }
            try? data.write(to: fileURL, options: .atomic)
        }
        return fileURL
    }

    func readEntitlements() {
        guard let appURL else { return }
        if let fileURL = entitlementsFileURL, let parsed = Self.readPlist(fileURL) {
            entitlementKeys = parsed.plist.keys.sorted()
        } else {
            entitlementKeys = (ALTApplication(fileURL: appURL)?.entitlements ?? [:]).keys.sorted()
        }
        let executable = (Self.readPlist(appURL.appendingPathComponent("Info.plist"))?.plist["CFBundleExecutable"] as? String) ?? ""
        let libraries = MachOInjector.linkedLibraries(of: appURL.appendingPathComponent(executable))
        linkedTweakLibraries = libraries.filter { $0.hasPrefix("@rpath/") || $0.hasPrefix("@executable_path/") }
            .map { ($0 as NSString).lastPathComponent }
    }

    func addInjections(_ urls: [URL]) {
        guard let workDirectory else { return }
        let staging = workDirectory.deletingLastPathComponent().appendingPathComponent(workDirectory.lastPathComponent + "-inject", isDirectory: true)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let destination = staging.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: destination)
            do {
                try FileManager.default.copyItem(at: url, to: destination)
                if !pendingInjections.contains(destination) { pendingInjections.append(destination) }
            } catch {
                saveError = error.localizedDescription
            }
        }
    }

    func prepareClone() {
        let base = original.bundleID.isEmpty ? "com.sidestore.clone" : original.bundleID
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        options.bundleID = "\(base).clone\(suffix)"
        options.name = original.name + " 2"
        options.overwriteOriginal = false
    }

    func load() async {
        guard workDirectory == nil else { return }
        isLoading = true
        let source = ipaURL
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(URL, URL), Error> in
            do {
                let work = FileManager.default.temporaryDirectory
                    .appendingPathComponent("IPAEditor", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                try FileManager.default.unzipArchive(at: source, to: work)
                let payload = work.appendingPathComponent("Payload", isDirectory: true)
                let contents = (try? FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)) ?? []
                guard let app = contents.first(where: { $0.pathExtension.lowercased() == "app" }) else {
                    try? FileManager.default.removeItem(at: work)
                    throw IPAEditorError.noAppBundle
                }
                return .success((work, app))
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(let (work, app)):
            workDirectory = work
            appURL = app
            do {
                try readInfo()
                readEntitlements()
                if makeCloneOnLoad { prepareClone() }
                appSize = await Task.detached { FileOps.directorySize(app) }.value
            } catch {
                loadError = error.localizedDescription
            }
        case .failure(let error):
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    func readInfo() throws {
        guard let appURL, let info = Self.readPlist(appURL.appendingPathComponent("Info.plist"))?.plist else {
            throw IPAEditorError.unreadableInfoPlist
        }

        var opts = IPAOptions()
        opts.name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? appURL.deletingPathExtension().lastPathComponent
        opts.bundleID = info["CFBundleIdentifier"] as? String ?? ""
        opts.version = info["CFBundleShortVersionString"] as? String ?? ""
        opts.build = info["CFBundleVersion"] as? String ?? ""
        opts.minimumOS = info["MinimumOSVersion"] as? String ?? ""
        opts.fileSharing = (info["UIFileSharingEnabled"] as? Bool ?? false) && (info["LSSupportsOpeningDocumentsInPlace"] as? Bool ?? false)
        let families = (info["UIDeviceFamily"] as? [Int]) ?? []
        opts.allDevices = families.contains(1) && families.contains(2)
        opts.proMotion = info["CADisableMinimumFrameDurationOnPhone"] as? Bool ?? false
        opts.gameMode = info["GCSupportsGameMode"] as? Bool ?? false
        opts.overwriteOriginal = options.overwriteOriginal

        hasSupportedDevices = info["UISupportedDevices"] != nil
        urlSchemeCount = ((info["CFBundleURLTypes"] as? [[String: Any]]) ?? []).count
        let fm = FileManager.default
        let plugins = (try? fm.contentsOfDirectory(atPath: appURL.appendingPathComponent("PlugIns").path)) ?? []
        let extensions = (try? fm.contentsOfDirectory(atPath: appURL.appendingPathComponent("Extensions").path)) ?? []
        extensionCount = plugins.count + extensions.count
        hasWatchApp = fm.fileExists(atPath: appURL.appendingPathComponent("Watch").path)
        icon = Self.findIcon(in: appURL, info: info)

        original = opts
        options = opts
    }

    func reloadAfterRawEdit() {
        do {
            try readInfo()
        } catch {
            saveError = error.localizedDescription
        }
    }

    func save() async {
        guard let appURL, let workDirectory, let infoURL = infoPlistURL else { return }
        isSaving = true
        saveError = nil
        defer { isSaving = false }

        do {
            guard let parsed = Self.readPlist(infoURL) else { throw IPAEditorError.unreadableInfoPlist }
            var info = parsed.plist
            let format = parsed.format
            let opts = options
            let oldID = original.bundleID

            if opts.name != original.name {
                info["CFBundleDisplayName"] = opts.name
                info["CFBundleName"] = opts.name
            }
            info["CFBundleIdentifier"] = opts.bundleID
            info["CFBundleShortVersionString"] = opts.version
            info["CFBundleVersion"] = opts.build
            if !opts.minimumOS.isEmpty { info["MinimumOSVersion"] = opts.minimumOS }

            if opts.fileSharing {
                info["UIFileSharingEnabled"] = true
                info["LSSupportsOpeningDocumentsInPlace"] = true
            } else if original.fileSharing {
                info["UIFileSharingEnabled"] = false
                info["LSSupportsOpeningDocumentsInPlace"] = false
            }
            if opts.allDevices { info["UIDeviceFamily"] = [1, 2] }
            if opts.removeSupportedDevices { info.removeValue(forKey: "UISupportedDevices") }
            if opts.proMotion {
                info["CADisableMinimumFrameDurationOnPhone"] = true
            } else {
                info.removeValue(forKey: "CADisableMinimumFrameDurationOnPhone")
            }
            if opts.gameMode {
                info["GCSupportsGameMode"] = true
            } else {
                info.removeValue(forKey: "GCSupportsGameMode")
            }
            if opts.removeRequiresFullScreen { info.removeValue(forKey: "UIRequiresFullScreen") }
            if opts.removeURLSchemes { info.removeValue(forKey: "CFBundleURLTypes") }

            if let newIcon {
                try Self.writeIcon(newIcon, into: appURL, info: &info)
            }

            let data = try PropertyListSerialization.data(fromPropertyList: info, format: format, options: 0)
            try data.write(to: infoURL, options: .atomic)

            let injections = pendingInjections
            if !injections.isEmpty {
                injectionReport = try await Task.detached(priority: .userInitiated) {
                    try MachOInjector.inject(injections, into: appURL)
                }.value
                pendingInjections = []
            }

            let newID = opts.bundleID
            let removeExtensions = opts.removeExtensions
            let removeWatch = opts.removeWatchApp
            let destination: URL
            if opts.overwriteOriginal {
                destination = ipaURL
            } else {
                let base = ipaURL.deletingPathExtension().lastPathComponent
                destination = FileOps.uniqueURL(ipaURL.deletingLastPathComponent().appendingPathComponent("\(base) (edited).ipa"))
            }

            try await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                if removeExtensions {
                    try? fm.removeItem(at: appURL.appendingPathComponent("PlugIns"))
                    try? fm.removeItem(at: appURL.appendingPathComponent("Extensions"))
                } else if newID != oldID && !oldID.isEmpty {
                    try Self.rewriteNestedBundleIDs(in: appURL, from: oldID, to: newID)
                }
                if removeWatch {
                    try? fm.removeItem(at: appURL.appendingPathComponent("Watch"))
                }
                try? fm.removeItem(at: appURL.appendingPathComponent("_CodeSignature"))

                let temp = workDirectory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".ipa")
                try fm.zipDirectory(at: workDirectory, to: temp, compressionLevel: .standard)
                if fm.fileExists(atPath: destination.path) {
                    _ = try fm.replaceItemAt(destination, withItemAt: temp)
                } else {
                    try fm.moveItem(at: temp, to: destination)
                }
            }.value

            newIcon = nil
            entitlementsEdited = false
            try readInfo()
            readEntitlements()
            savedURL = destination
        } catch {
            saveError = error.localizedDescription
        }
    }

    nonisolated static func readPlist(_ url: URL) -> (plist: [String: Any], format: PropertyListSerialization.PropertyListFormat)? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else { return nil }
        return (plist, format)
    }

    nonisolated static func rewriteNestedBundleIDs(in appURL: URL, from oldID: String, to newID: String) throws {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: appURL, includingPropertiesForKeys: nil) else { return }
        for case let url as URL in enumerator where url.lastPathComponent == "Info.plist" {
            let parent = url.deletingLastPathComponent()
            guard parent != appURL, ["appex", "app"].contains(parent.pathExtension.lowercased()) else { continue }
            guard let parsed = readPlist(url) else { continue }
            var plist = parsed.plist
            let format = parsed.format
            var changed = false
            for key in ["CFBundleIdentifier", "WKCompanionAppBundleIdentifier"] {
                if let value = plist[key] as? String, value.hasPrefix(oldID) {
                    plist[key] = newID + value.dropFirst(oldID.count)
                    changed = true
                }
            }
            if var ext = plist["NSExtension"] as? [String: Any],
               var attributes = ext["NSExtensionAttributes"] as? [String: Any],
               let value = attributes["WKAppBundleIdentifier"] as? String, value.hasPrefix(oldID) {
                attributes["WKAppBundleIdentifier"] = newID + value.dropFirst(oldID.count)
                ext["NSExtensionAttributes"] = attributes
                plist["NSExtension"] = ext
                changed = true
            }
            if changed {
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
                try data.write(to: url, options: .atomic)
            }
        }
    }

    static func findIcon(in appURL: URL, info: [String: Any]) -> UIImage? {
        var names: [String] = []
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = info[key] as? [String: Any],
               let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
               let files = primary["CFBundleIconFiles"] as? [String] {
                names.append(contentsOf: files)
            }
        }
        if let files = info["CFBundleIconFiles"] as? [String] { names.append(contentsOf: files) }
        if let file = info["CFBundleIconFile"] as? String { names.append(file) }
        if names.isEmpty { names = ["AppIcon"] }

        let contents = (try? FileManager.default.contentsOfDirectory(at: appURL, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let candidates = contents.filter { url in
            let file = url.lastPathComponent
            return url.pathExtension.lowercased() == "png" && names.contains { file.hasPrefix($0) }
        }
        let best = candidates.max { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let r = (try? rhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return l < r
        }
        guard let best, let data = try? Data(contentsOf: best) else { return nil }
        return UIImage(data: data)
    }

    static func writeIcon(_ image: UIImage, into appURL: URL, info: inout [String: Any]) throws {
        let sizes: [(String, CGFloat)] = [
            ("SideStoreIcon60x60@2x.png", 120),
            ("SideStoreIcon60x60@3x.png", 180),
            ("SideStoreIcon76x76@2x~ipad.png", 152),
            ("SideStoreIcon83.5x83.5@2x~ipad.png", 167)
        ]
        for (name, side) in sizes {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
            let rendered = renderer.image { context in
                UIColor.black.setFill()
                context.fill(CGRect(x: 0, y: 0, width: side, height: side))
                let scale = max(side / image.size.width, side / image.size.height)
                let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                image.draw(in: CGRect(x: (side - drawSize.width) / 2, y: (side - drawSize.height) / 2,
                                      width: drawSize.width, height: drawSize.height))
            }
            guard let png = rendered.pngData() else { continue }
            try png.write(to: appURL.appendingPathComponent(name), options: .atomic)
        }

        info["CFBundleIcons"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["SideStoreIcon60x60"]]]
        info["CFBundleIcons~ipad"] = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["SideStoreIcon60x60", "SideStoreIcon76x76", "SideStoreIcon83.5x83.5"]]]
        info.removeValue(forKey: "CFBundleIconFiles")
        info.removeValue(forKey: "CFBundleIconFile")
    }
}

struct CropTarget: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct LazyEntitlementsEditor: View {
    @ObservedObject var model: IPAEditorModel

    var body: some View {
        if let url = model.prepareEntitlementsFile() {
            TextFileEditorView(url: url, onSave: {
                model.entitlementsEdited = true
                model.readEntitlements()
            })
        } else {
            Text(NSLocalizedString("The entitlements couldn't be read.", comment: ""))
        }
    }
}

struct IPAEditorView: View {
    @StateObject private var model: IPAEditorModel
    @State private var showIconPicker = false
    @State private var showInjectPicker = false
    @State private var cropImage: CropTarget?

    init(ipaURL: URL, makeClone: Bool = false) {
        _model = StateObject(wrappedValue: IPAEditorModel(ipaURL: ipaURL, makeClone: makeClone))
    }

    var body: some View {
        pickers(screen)
            .task { await model.load() }
    }

    private var screen: some View {
        ZStack {
            SideStoreBackground()

            if model.isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(NSLocalizedString("Opening IPA…", comment: "")).foregroundColor(.secondary)
                }
            } else if let error = model.loadError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .foregroundColor(.orange)
                    Text(error).multilineTextAlignment(.center)
                }
                .padding(32)
            } else {
                editor
            }

            if model.isSaving {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(NSLocalizedString("Packing IPA…", comment: "")).font(.subheadline.weight(.semibold))
                }
                .padding(24)
                .glassCard(cornerRadius: 20)
            }
        }
        .navigationTitle(model.ipaURL.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                SwiftUI.Button(NSLocalizedString("Save", comment: "")) {
                    Task { await model.save() }
                }
                .disabled(!model.hasChanges || model.isSaving || model.isLoading)
            }
        }
    }

    private func pickers<Content: View>(_ content: Content) -> some View {
        content
        .fileImporter(isPresented: $showIconPicker, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                cropImage = CropTarget(image: image)
            }
        }
        .sheet(item: $cropImage) { target in
            IconCropView(image: target.image, onDone: { cropped in
                model.newIcon = cropped
                cropImage = nil
            }, onCancel: { cropImage = nil })
        }
        .background(
            Color.clear.fileImporter(isPresented: $showInjectPicker, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.addInjections(urls) }
            }
        )
        .alert(NSLocalizedString("Couldn't Save IPA", comment: ""),
               isPresented: Binding(get: { model.saveError != nil }, set: { if !$0 { model.saveError = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(model.saveError ?? "")
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(spacing: 18) {
                header

                if let saved = model.savedURL {
                    savedCard(saved)
                }

                section(NSLocalizedString("App Info", comment: ""), icon: "info.circle.fill") {
                    field(NSLocalizedString("Name", comment: ""), text: $model.options.name)
                    field(NSLocalizedString("Bundle ID", comment: ""), text: $model.options.bundleID, monospaced: true)
                    field(NSLocalizedString("Version", comment: ""), text: $model.options.version, keyboard: .numbersAndPunctuation)
                    field(NSLocalizedString("Build", comment: ""), text: $model.options.build, keyboard: .numbersAndPunctuation)
                    field(NSLocalizedString("Minimum iOS", comment: ""), text: $model.options.minimumOS, keyboard: .decimalPad)
                }

                SwiftUI.Button { model.prepareClone() } label: {
                    Label(NSLocalizedString("Make a Clone (new bundle ID)", comment: ""), systemImage: "square.on.square")
                        .frame(maxWidth: .infinity)
                }
                .glassButton()

                entitlementsSection
                injectionSection

                section(NSLocalizedString("Tweaks", comment: ""), icon: "slider.horizontal.3") {
                    toggle(NSLocalizedString("File sharing in Files app", comment: ""), isOn: $model.options.fileSharing)
                    toggle(NSLocalizedString("Support iPhone and iPad", comment: ""), isOn: $model.options.allDevices)
                    toggle(NSLocalizedString("Unlock 120Hz ProMotion", comment: ""), isOn: $model.options.proMotion)
                    toggle(NSLocalizedString("Game Mode", comment: ""), isOn: $model.options.gameMode)
                    toggle(NSLocalizedString("Allow iPad multitasking", comment: ""), isOn: $model.options.removeRequiresFullScreen)
                    if model.hasSupportedDevices {
                        toggle(NSLocalizedString("Remove device restrictions", comment: ""), isOn: $model.options.removeSupportedDevices)
                    }
                    if model.urlSchemeCount > 0 {
                        toggle(String(format: NSLocalizedString("Remove URL schemes (%d)", comment: ""), model.urlSchemeCount), isOn: $model.options.removeURLSchemes)
                    }
                }

                section(NSLocalizedString("Bundle", comment: ""), icon: "shippingbox.fill") {
                    if model.extensionCount > 0 {
                        toggle(String(format: NSLocalizedString("Remove app extensions (%d)", comment: ""), model.extensionCount),
                               isOn: $model.options.removeExtensions,
                               footnote: NSLocalizedString("Each extension uses an App ID. Removing them saves App IDs on free accounts.", comment: ""))
                    }
                    if model.hasWatchApp {
                        toggle(NSLocalizedString("Remove Apple Watch app", comment: ""), isOn: $model.options.removeWatchApp)
                    }
                    toggle(NSLocalizedString("Overwrite original IPA", comment: ""), isOn: $model.options.overwriteOriginal)

                    if let infoURL = model.infoPlistURL {
                        NavigationLink(destination: TextFileEditorView(url: infoURL, onSave: { model.reloadAfterRawEdit() })) {
                            linkLabel(NSLocalizedString("Edit Info.plist", comment: ""), icon: "list.bullet.rectangle")
                        }
                        .buttonStyle(.plain)
                    }
                    if let appURL = model.appURL {
                        NavigationLink(destination: FolderView(url: appURL)) {
                            linkLabel(NSLocalizedString("Browse App Contents", comment: ""), icon: "folder")
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(NSLocalizedString("SideStore re-signs the app when you install it, so editing the IPA here is safe.", comment: ""))
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

    private var entitlementsSection: some View {
        section(NSLocalizedString("Entitlements", comment: ""), icon: "checkmark.shield.fill") {
            if model.entitlementKeys.isEmpty {
                Text(NSLocalizedString("The app binary has no entitlements.", comment: ""))
                    .font(.footnote).foregroundColor(.secondary)
            }
            ForEach(model.entitlementKeys, id: \.self) { key in
                Text(key)
                    .font(.caption.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if model.prepareEntitlementsURLAvailable {
                NavigationLink(destination: LazyEntitlementsEditor(model: model)) {
                    linkLabel(NSLocalizedString("Edit Entitlements", comment: ""), icon: "pencil")
                }
                .buttonStyle(.plain)
            }
            Text(NSLocalizedString("SideStore applies these when it signs the app. Free accounts only get entitlements Apple allows for them (app groups, keychain, increased memory and a few more); others are dropped.", comment: ""))
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    private var injectionSection: some View {
        section(NSLocalizedString("Inject Tweaks", comment: ""), icon: "syringe.fill") {
            ForEach(model.pendingInjections, id: \.self) { url in
                HStack {
                    Label(url.lastPathComponent, systemImage: "shippingbox")
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer()
                    SwiftUI.Button(role: .destructive) {
                        model.pendingInjections.removeAll { $0 == url }
                    } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                }
            }
            if !model.linkedTweakLibraries.isEmpty {
                Text(String(format: NSLocalizedString("Already loads: %@", comment: ""), model.linkedTweakLibraries.joined(separator: ", ")))
                    .font(.caption2).foregroundColor(.secondary)
            }
            if let report = model.injectionReport {
                if !report.injected.isEmpty {
                    Label(String(format: NSLocalizedString("Injected %@", comment: ""), report.injected.joined(separator: ", ")), systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundColor(.green)
                }
                if !report.needsSubstrate.isEmpty {
                    Label(String(format: NSLocalizedString("%@ needs CydiaSubstrate. Also inject a CydiaSubstrate.framework (for example ElleKit's) or the app will crash on launch.", comment: ""), report.needsSubstrate.joined(separator: ", ")), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundColor(.orange)
                }
            }
            SwiftUI.Button { showInjectPicker = true } label: {
                Label(NSLocalizedString("Add .dylib, .framework or .deb", comment: ""), systemImage: "plus.circle").frame(maxWidth: .infinity)
            }
            .glassButton()
            Text(NSLocalizedString("Tweaks are added to Frameworks and loaded at launch. Tweaks built for jailbreaks may need CydiaSubstrate and can crash; .deb files with zstd or bzip2 compression aren't supported. Keep the original IPA in case a tweak breaks the app.", comment: ""))
                .font(.caption2).foregroundColor(.secondary)
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            SwiftUI.Button { showIconPicker = true } label: {
                ZStack(alignment: .bottomTrailing) {
                    Group {
                        if let image = model.newIcon ?? model.icon {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "app.dashed")
                                .resizable()
                                .scaledToFit()
                                .padding(20)
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)

                    Image(systemName: "pencil.circle.fill")
                        .font(.system(size: 26))
                        .foregroundColor(.white)
                        .background(Circle().fill(Color.sideStorePrimary))
                        .offset(x: 6, y: 6)
                }
            }
            .buttonStyle(.plain)

            Text(model.options.name.isEmpty ? model.ipaURL.lastPathComponent : model.options.name)
                .font(.system(.title2, design: .rounded).weight(.bold))
            Text("\(model.options.bundleID) · \(model.options.version) (\(model.options.build))")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Text(String(format: NSLocalizedString("%@ unpacked", comment: ""), FileOps.formattedSize(model.appSize)))
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCard(cornerRadius: 26)
    }

    private func savedCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(format: NSLocalizedString("Saved as %@", comment: ""), url.lastPathComponent), systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.green)
            HStack(spacing: 12) {
                SwiftUI.Button { FileOps.install(url) } label: {
                    Label(NSLocalizedString("Install", comment: ""), systemImage: "arrow.down.app")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
                SwiftUI.Button { UIGlass.share([url]) } label: {
                    Label(NSLocalizedString("Share", comment: ""), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .glassButton()
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 20, tint: .green)
    }

    private func section<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundColor(.sideStorePrimary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22)
    }

    private func field(_ title: String, text: Binding<String>, monospaced: Bool = false, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            TextField(title, text: text)
                .font(monospaced ? .system(.body, design: .monospaced) : .body)
                .keyboardType(keyboard)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .padding(10)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func toggle(_ title: String, isOn: Binding<Bool>, footnote: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(title, isOn: isOn)
                .tint(.sideStorePrimary)
            if let footnote {
                Text(footnote)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
    }

    private func linkLabel(_ title: String, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}
#endif

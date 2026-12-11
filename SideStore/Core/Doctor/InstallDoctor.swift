//
//  InstallDoctor.swift
//  SideStore
//

#if os(iOS)
import Foundation
import UIKit
import SwiftUI
import SideSign

extension UserDefaults {
    var installDoctorEnabled: Bool {
        get { object(forKey: "installDoctorEnabled") as? Bool ?? true }
        set { set(newValue, forKey: "installDoctorEnabled") }
    }

    var installDoctorAutoFix: Bool {
        get { bool(forKey: "installDoctorAutoFix") }
        set { set(newValue, forKey: "installDoctorAutoFix") }
    }
}

enum DoctorFix: String, CaseIterable, Identifiable, Hashable {
    case removeExtensions
    case lowerMinimumOS
    case allDevices
    case newBundleID
    case cleanSignature

    var id: String { rawValue }

    var title: String {
        switch self {
        case .removeExtensions: return NSLocalizedString("Remove extensions, widgets and Watch app", comment: "")
        case .lowerMinimumOS: return NSLocalizedString("Lower the minimum iOS version", comment: "")
        case .allDevices: return NSLocalizedString("Allow iPhone and iPad", comment: "")
        case .newBundleID: return NSLocalizedString("Give it a new bundle ID", comment: "")
        case .cleanSignature: return NSLocalizedString("Clean old signatures and junk files", comment: "")
        }
    }

    var detail: String {
        switch self {
        case .removeExtensions: return NSLocalizedString("Each extension needs its own App ID. Removing them frees slots and avoids most extension errors.", comment: "")
        case .lowerMinimumOS: return NSLocalizedString("Lets it install on your iOS version. Some features may not work if the app really needs a newer iOS.", comment: "")
        case .allDevices: return NSLocalizedString("Removes the device restriction so iOS accepts it on this model.", comment: "")
        case .newBundleID: return NSLocalizedString("Installs as a separate app so it doesn't clash with a copy that's already on your iPhone.", comment: "")
        case .cleanSignature: return NSLocalizedString("Deletes leftover signature files that make iOS reject the app.", comment: "")
        }
    }

    var isSafeForAuto: Bool { self != .newBundleID }
}

struct DoctorDiagnosis: Identifiable {
    enum Action {
        case troubleshooter
        case signIn
        case certificates
        case appIDs
        case retry
        case none
    }

    let id = UUID()
    let appName: String
    let bundleID: String
    let source: URL?
    let errorText: String
    let title: String
    let explanation: String
    let fixes: [DoctorFix]
    let action: Action
    let canFix: Bool
}

enum InstallDoctorError: LocalizedError {
    case noSource
    case encrypted
    case noApp

    var errorDescription: String? {
        switch self {
        case .noSource: return NSLocalizedString("SideStore doesn't have a copy of this app to fix. Download it again and retry.", comment: "")
        case .encrypted: return NSLocalizedString("This IPA is encrypted (it came straight from the App Store). Encrypted apps can't be sideloaded, and SideStore won't decrypt them.", comment: "")
        case .noApp: return NSLocalizedString("No app was found inside the IPA.", comment: "")
        }
    }
}

@MainActor
final class InstallDoctor {
    static let shared = InstallDoctor()

    private var recentAutoFixes: [String: Date] = [:]

    private init() {}

    func handleFailure(appName: String, bundleID: String, source: URL?, error: Error) {
        guard UserDefaults.standard.installDoctorEnabled else { return }
        let diagnosis = diagnose(appName: appName, bundleID: bundleID, source: source, error: error)

        if UserDefaults.standard.installDoctorAutoFix, diagnosis.canFix,
           !diagnosis.fixes.isEmpty, diagnosis.fixes.allSatisfy(\.isSafeForAuto),
           recentAutoFixes[bundleID].map({ Date().timeIntervalSince($0) > 600 }) ?? true {
            recentAutoFixes[bundleID] = Date()
            let name = appName
            if let top = UIGlass.topViewController() {
                ToastView(text: String(format: NSLocalizedString("Install Doctor is fixing %@", comment: ""), name),
                          detailText: diagnosis.fixes.map(\.title).joined(separator: ", ")).show(in: top)
            }
            Task {
                do {
                    try await self.applyAndInstall(diagnosis, fixes: Set(diagnosis.fixes))
                } catch {
                    self.present(diagnosis)
                }
            }
            return
        }

        AppLock.shared.whenUnlocked { [weak self] in self?.present(diagnosis) }
    }

    func present(_ diagnosis: DoctorDiagnosis) {
        guard let top = UIGlass.topViewController() else { return }
        weak var hostRef: UIViewController?
        let view = InstallDoctorSheet(diagnosis: diagnosis) { hostRef?.dismiss(animated: true) }
        let host = UIHostingController(rootView: view)
        hostRef = host
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        top.present(host, animated: true)
    }

    func diagnose(appName: String, bundleID: String, source: URL?, error: Error) -> DoctorDiagnosis {
        let nsError = error as NSError
        var text = [error.localizedDescription, nsError.localizedFailureReason ?? "", String(describing: error)].joined(separator: " ")
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " " + underlying.localizedDescription + " " + String(describing: underlying)
        }
        let lower = text.lowercased()
        func has(_ words: String...) -> Bool { words.contains { lower.contains($0.lowercased()) } }
        let errorText = error.localizedDescription

        func make(_ title: String, _ explanation: String, _ fixes: [DoctorFix], _ action: DoctorDiagnosis.Action = .none) -> DoctorDiagnosis {
            DoctorDiagnosis(appName: appName, bundleID: bundleID, source: source, errorText: errorText, title: title,
                            explanation: explanation, fixes: fixes, action: action, canFix: source != nil && !fixes.isEmpty)
        }

        if let portalError = error as? DeveloperPortalError, case .maximumAppIDLimitReached = portalError {
            return make(NSLocalizedString("Out of App IDs", comment: ""),
                        NSLocalizedString("Free Apple IDs can create 10 App IDs a week and each extension uses one. Removing the extensions usually lets it install now. You can also sign it with your own certificate.", comment: ""),
                        [.removeExtensions], .appIDs)
        }
        if has("maximum app id", "app id limit", "maximumappidlimit") {
            return make(NSLocalizedString("Out of App IDs", comment: ""),
                        NSLocalizedString("Free Apple IDs can create 10 App IDs a week and each extension uses one. Removing the extensions usually lets it install now.", comment: ""),
                        [.removeExtensions], .appIDs)
        }
        if has("encrypted", "cryptid", "fairplay") {
            return make(NSLocalizedString("Encrypted IPA", comment: ""), InstallDoctorError.encrypted.localizedDescription, [])
        }
        if has("devicesosversiontoolow", "deviceosversiontoolow", "minimumosversion", "requires a newer version", "requires ios", "minimum os") {
            return make(NSLocalizedString("Needs a newer iOS", comment: ""),
                        NSLocalizedString("The app says it needs a newer iOS than yours. SideStore can lower that number so it installs.", comment: ""),
                        [.lowerMinimumOS])
        }
        if has("uidevicefamily", "devicefamily", "uisupporteddevices", "not compatible with this", "incompatible device", "requiredcapabilities") {
            return make(NSLocalizedString("Device restriction", comment: ""),
                        NSLocalizedString("The app is limited to other devices. SideStore can remove that limit.", comment: ""),
                        [.allDevices, .lowerMinimumOS])
        }
        if has("mismatchedapplicationidentifier", "already installed", "upgrade", "different team", "applicationidentifier", "identifier mismatch") {
            return make(NSLocalizedString("Clashes with an installed app", comment: ""),
                        NSLocalizedString("A copy with the same bundle ID is already on your iPhone, signed by someone else. SideStore can install this one as a separate app.", comment: ""),
                        [.newBundleID, .cleanSignature])
        }
        if has("entitlement", "not permitted by the provisioning profile", "0xe8008016", "0xe800801c") {
            return make(NSLocalizedString("Unsupported features", comment: ""),
                        NSLocalizedString("The app or its extensions ask for things a free account can't sign. Removing the extensions fixes this most of the time.", comment: ""),
                        [.removeExtensions, .cleanSignature])
        }
        if has("applicationverificationfailed", "verification", "code signature", "0xe8008", "signature") {
            return make(NSLocalizedString("iOS rejected the signature", comment: ""),
                        NSLocalizedString("Leftover files from the original signature or broken extensions often cause this. SideStore can clean them up and retry.", comment: ""),
                        [.cleanSignature, .removeExtensions])
        }
        if has("no space", "not enough space", "insufficient", "disk full") {
            return make(NSLocalizedString("Not enough storage", comment: ""),
                        NSLocalizedString("Free up space on your iPhone, then try again.", comment: ""), [], .retry)
        }
        if let operationError = error as? OperationError, operationError == .notAuthenticated {
            return make(NSLocalizedString("Not signed in", comment: ""), NSLocalizedString("Sign in with your Apple ID in Settings, then try again.", comment: ""), [], .signIn)
        }
        if let operationError = error as? OperationError {
            switch operationError {
            case .certificateRevoked, .certificateExpired, .customCertificateRevoked, .customCertificateExpired:
                return make(NSLocalizedString("Signing certificate problem", comment: ""),
                            NSLocalizedString("Your signing certificate was revoked or expired. Open Certificates to make a new one, then retry.", comment: ""), [], .certificates)
            case .noConnection, .notReachable, .noVPN, .noDevice, .invalidVPN, .minimuxerNotStarted, .invalidPairingFile, .pairingNotComplete:
                return make(NSLocalizedString("Can't reach your iPhone", comment: ""),
                            NSLocalizedString("The WireGuard tunnel or pairing file isn't working right now. The Troubleshooter can walk you through it.", comment: ""), [], .troubleshooter)
            default:
                break
            }
        }
        if nsError.domain == NSURLErrorDomain || has("internet connection", "timed out", "network") {
            return make(NSLocalizedString("Download failed", comment: ""),
                        NSLocalizedString("The download didn't finish. Check your connection and try again.", comment: ""), [], .retry)
        }
        return make(NSLocalizedString("Install failed", comment: ""),
                    NSLocalizedString("SideStore isn't sure what went wrong, but cleaning the IPA and removing extensions fixes many installs.", comment: ""),
                    [.cleanSignature, .removeExtensions])
    }

    // MARK: Fixing

    func applyAndInstall(_ diagnosis: DoctorDiagnosis, fixes: Set<DoctorFix>, progress: ((String) -> Void)? = nil) async throws {
        guard let source = diagnosis.source else { throw InstallDoctorError.noSource }
        progress?(NSLocalizedString("Getting the app…", comment: ""))
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Doctor-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let local = try await Self.localCopy(of: source, in: work)
        progress?(NSLocalizedString("Fixing…", comment: ""))
        let ipa = try await Task.detached(priority: .userInitiated) {
            try Self.patch(local, fixes: fixes, work: work)
        }.value

        progress?(NSLocalizedString("Installing…", comment: ""))
        SideloadStats.shared.record(.doctorFix)
        _ = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<InstalledApp, Error>) in
            AppManager.shared.install(.url(ipa), presentingViewController: UIGlass.topViewController()) { result in
                continuation.resume(with: result)
            }
        }
        try? FileManager.default.removeItem(at: work)
    }

    private static func localCopy(of source: URL, in work: URL) async throws -> URL {
        if source.isFileURL {
            let destination = work.appendingPathComponent("Source-" + source.lastPathComponent)
            try FileManager.default.copyItem(at: source, to: destination)
            return destination
        }
        let (temporary, _) = try await URLSession.shared.download(from: source)
        let destination = work.appendingPathComponent("Source.ipa")
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }

    nonisolated private static func readPlist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
    }

    nonisolated private static func writePlist(_ dictionary: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
    }

    nonisolated static func isEncrypted(executable url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 64 * 1024) else { return false }

        func u32(_ data: Data, _ offset: Int, bigEndian: Bool = false) -> UInt32 {
            guard offset + 4 <= data.count else { return 0 }
            let value = data.subdata(in: offset..<offset + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            return bigEndian ? UInt32(bigEndian: value) : UInt32(littleEndian: value)
        }

        func check(slice: Data) -> Bool {
            let magic = u32(slice, 0)
            let is64 = magic == 0xFEEDFACF
            guard is64 || magic == 0xFEEDFACE else { return false }
            let commands = Int(u32(slice, 16))
            var offset = is64 ? 32 : 28
            for _ in 0..<commands {
                let cmd = u32(slice, offset)
                let size = Int(u32(slice, offset + 4))
                if cmd == 0x21 || cmd == 0x2C {
                    return u32(slice, offset + 16) != 0
                }
                guard size > 0 else { break }
                offset += size
                if offset >= slice.count { break }
            }
            return false
        }

        let magic = u32(header, 0, bigEndian: true)
        if magic == 0xCAFEBABE || magic == 0xCAFEBABF {
            let count = Int(u32(header, 4, bigEndian: true))
            let wide = magic == 0xCAFEBABF
            for index in 0..<min(count, 8) {
                let entry = 8 + index * (wide ? 32 : 20)
                let sliceOffset = wide
                    ? Int(header.subdata(in: entry + 8..<entry + 16).withUnsafeBytes { UInt64(bigEndian: $0.loadUnaligned(as: UInt64.self)) })
                    : Int(u32(header, entry + 8, bigEndian: true))
                try? handle.seek(toOffset: UInt64(sliceOffset))
                if let slice = try? handle.read(upToCount: 64 * 1024), check(slice: slice) { return true }
            }
            return false
        }
        return check(slice: header)
    }

    nonisolated private static func patch(_ source: URL, fixes: Set<DoctorFix>, work: URL) throws -> URL {
        let fileManager = FileManager.default
        let appURL: URL
        if source.pathExtension.lowercased() == "app" {
            appURL = source
        } else {
            let unpacked = work.appendingPathComponent("Unpacked", isDirectory: true)
            try fileManager.createDirectory(at: unpacked, withIntermediateDirectories: true)
            appURL = try fileManager.unzipAppBundle(at: source, to: unpacked)
        }

        let infoURL = appURL.appendingPathComponent("Info.plist")
        guard var info = readPlist(infoURL) else { throw InstallDoctorError.noApp }
        if let executable = info["CFBundleExecutable"] as? String, isEncrypted(executable: appURL.appendingPathComponent(executable)) {
            throw InstallDoctorError.encrypted
        }

        if fixes.contains(.removeExtensions) {
            for folder in ["PlugIns", "Extensions", "Watch", "com.apple.WatchPlaceholder", "AppClips"] {
                try? fileManager.removeItem(at: appURL.appendingPathComponent(folder))
            }
        }
        if fixes.contains(.lowerMinimumOS) {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            info["MinimumOSVersion"] = "\(version.majorVersion).\(version.minorVersion)"
            info.removeValue(forKey: "LSMinimumSystemVersion")
        }
        if fixes.contains(.allDevices) {
            info["UIDeviceFamily"] = [1, 2]
            info.removeValue(forKey: "UISupportedDevices")
            info.removeValue(forKey: "UIRequiredDeviceCapabilities")
        }
        if fixes.contains(.newBundleID), let bundleID = info["CFBundleIdentifier"] as? String {
            let suffix = String(UUID().uuidString.prefix(4)).lowercased()
            let newID = bundleID + ".ss" + suffix
            info["CFBundleIdentifier"] = newID
            if let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String {
                info["CFBundleDisplayName"] = name + " 2"
            }
            for folder in ["PlugIns", "Extensions"] {
                let directory = appURL.appendingPathComponent(folder)
                for item in (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] {
                    let extInfoURL = item.appendingPathComponent("Info.plist")
                    guard var extInfo = readPlist(extInfoURL), let extID = extInfo["CFBundleIdentifier"] as? String else { continue }
                    extInfo["CFBundleIdentifier"] = extID.hasPrefix(bundleID) ? newID + extID.dropFirst(bundleID.count) : newID + "." + extID
                    try writePlist(extInfo, to: extInfoURL)
                }
            }
        }
        try writePlist(info, to: infoURL)

        if fixes.contains(.cleanSignature) {
            let enumerator = fileManager.enumerator(at: appURL, includingPropertiesForKeys: nil)
            var junk: [URL] = []
            while let item = enumerator?.nextObject() as? URL {
                let name = item.lastPathComponent
                if name == "_CodeSignature" || name == "SC_Info" || name == ".DS_Store" || name == "__MACOSX" || name == "embedded.mobileprovision" {
                    junk.append(item)
                }
            }
            junk.forEach { try? fileManager.removeItem(at: $0) }
        }

        return try fileManager.zipAppBundle(at: appURL)
    }
}

struct InstallDoctorSheet: View {
    let diagnosis: DoctorDiagnosis
    let onClose: () -> Void

    @State private var selected: Set<DoctorFix>
    @State private var busy: String?
    @State private var failure: String?

    init(diagnosis: DoctorDiagnosis, onClose: @escaping () -> Void) {
        self.diagnosis = diagnosis
        self.onClose = onClose
        _selected = State(initialValue: Set(diagnosis.fixes))
    }

    var body: some View {
        NavigationView {
            ZStack {
                SideStoreBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 14) {
                            Image(systemName: "stethoscope")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 58, height: 58)
                                .background(Circle().fill(LinearGradient(colors: [.red, .pink], startPoint: .top, endPoint: .bottom)))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(diagnosis.title).font(.title3.weight(.bold))
                                Text(diagnosis.appName).font(.callout).foregroundColor(.secondary)
                            }
                        }
                        Text(diagnosis.explanation).font(.body)
                        Text(diagnosis.errorText)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard(cornerRadius: 14)

                        if !diagnosis.fixes.isEmpty {
                            Text(NSLocalizedString("Fixes", comment: "")).font(.headline)
                            ForEach(diagnosis.fixes) { fix in
                                SwiftUI.Button {
                                    if selected.contains(fix) { selected.remove(fix) } else { selected.insert(fix) }
                                } label: {
                                    HStack(alignment: .top, spacing: 12) {
                                        Image(systemName: selected.contains(fix) ? "checkmark.circle.fill" : "circle")
                                            .foregroundColor(selected.contains(fix) ? .green : .secondary)
                                            .font(.title3)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(fix.title).font(.body.weight(.semibold)).foregroundColor(.primary)
                                            Text(fix.detail).font(.caption).foregroundColor(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(12)
                                    .glassCard(cornerRadius: 16)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let failure {
                            Label(failure, systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundColor(.orange)
                        }

                        if let busy {
                            HStack { ProgressView(); Text(busy) }
                        } else {
                            actions
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(NSLocalizedString("Install Doctor", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    SwiftUI.Button(NSLocalizedString("Close", comment: ""), action: onClose)
                }
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if diagnosis.canFix {
            SwiftUI.Button {
                fix()
            } label: {
                Label(NSLocalizedString("Fix and Retry", comment: ""), systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true, tint: .green)
            .disabled(selected.isEmpty)
        } else if !diagnosis.fixes.isEmpty {
            Text(NSLocalizedString("SideStore doesn't have a copy of this app to fix. Download it again from its source.", comment: ""))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        switch diagnosis.action {
        case .troubleshooter:
            secondary(NSLocalizedString("Open Troubleshooter", comment: ""), "stethoscope") { open(AnyView(TroubleshooterView())) }
        case .certificates:
            secondary(NSLocalizedString("Open Certificates", comment: ""), "checkmark.seal") { open(AnyView(CertificatesView())) }
        case .appIDs:
            secondary(NSLocalizedString("Open App IDs", comment: ""), "number.square") { open(AnyView(AppIDManagerView())) }
            secondary(NSLocalizedString("Sign with a certificate instead", comment: ""), "signature") { open(AnyView(CertificateSignerView())) }
        case .signIn, .retry, .none:
            EmptyView()
        }
        Toggle(NSLocalizedString("Fix automatically next time", comment: ""), isOn: Binding(
            get: { UserDefaults.standard.installDoctorAutoFix },
            set: { UserDefaults.standard.installDoctorAutoFix = $0 }
        ))
        .font(.callout)
    }

    private func secondary(_ title: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        SwiftUI.Button(action: action) {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .glassButton()
    }

    private func open(_ view: AnyView) {
        onClose()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            ToolsPresenter.present(view, from: UIGlass.topViewController())
        }
    }

    private func fix() {
        failure = nil
        busy = NSLocalizedString("Starting…", comment: "")
        let chosen = selected
        Task { @MainActor in
            do {
                try await InstallDoctor.shared.applyAndInstall(diagnosis, fixes: chosen) { step in busy = step }
                busy = nil
                onClose()
            } catch {
                busy = nil
                failure = error.localizedDescription
            }
        }
    }
}

struct InstallDoctorSettingsView: View {
    @State private var enabled = UserDefaults.standard.installDoctorEnabled
    @State private var autoFix = UserDefaults.standard.installDoctorAutoFix

    var body: some View {
        ToolScreen(NSLocalizedString("Install Doctor", comment: "")) {
            HStack(spacing: 14) {
                Image(systemName: "stethoscope")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 58, height: 58)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [.mint, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)))
                VStack(alignment: .leading, spacing: 4) {
                    Text(NSLocalizedString("Install Doctor", comment: "")).font(.title3.weight(.bold))
                    Text(NSLocalizedString("When an install fails, the Doctor explains why and can patch the IPA and try again.", comment: ""))
                        .font(.callout).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .glassCard(tint: .teal)

            ToolSection(NSLocalizedString("Settings", comment: ""), icon: "gearshape.fill") {
                Toggle(NSLocalizedString("Open the Doctor when an install fails", comment: ""), isOn: $enabled)
                    .onChange(of: enabled) { UserDefaults.standard.installDoctorEnabled = $0 }
                Toggle(NSLocalizedString("Fix and retry automatically", comment: ""), isOn: $autoFix)
                    .onChange(of: autoFix) { UserDefaults.standard.installDoctorAutoFix = $0 }
                    .disabled(!enabled)
                Text(NSLocalizedString("Automatic fixes never change the bundle ID, and only run once every 10 minutes so a broken IPA can't loop.", comment: ""))
                    .font(.caption).foregroundColor(.secondary)
            }

            ToolSection(NSLocalizedString("What it can fix", comment: ""), icon: "bandage.fill") {
                ForEach(DoctorFix.allCases) { fix in
                    SetupBullet(icon: "checkmark.circle.fill", tint: .green, title: fix.title, detail: fix.detail)
                }
            }

            ToolSection(NSLocalizedString("What it can't fix", comment: ""), icon: "xmark.octagon.fill") {
                SetupBullet(icon: "lock.fill", tint: .red, title: NSLocalizedString("Encrypted IPAs", comment: ""),
                            detail: NSLocalizedString("IPAs pulled straight from the App Store are encrypted. You need a decrypted copy.", comment: ""))
                SetupBullet(icon: "link.badge.plus", tint: .orange, title: NSLocalizedString("Source updates", comment: ""),
                            detail: NSLocalizedString("A patched app is installed from a file, so it won't get updates from its source anymore.", comment: ""))
            }
        }
    }
}
#endif

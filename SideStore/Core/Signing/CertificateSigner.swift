//
//  CertificateSigner.swift
//  SideStore
//

import Foundation
import UIKit
import Security
import CoreData
import SideSign
import CodeSignKit

enum CertificateSignerError: LocalizedError {
    case badCertificate(String)
    case badProfile
    case profileMismatch
    case missingIdentity
    case noAppBundle
    case deviceNotInProfile

    var errorDescription: String? {
        switch self {
        case .badCertificate(let reason):
            return String(format: NSLocalizedString("Couldn't open the certificate: %@. Check the password.", comment: ""), reason)
        case .badProfile:
            return NSLocalizedString("That provisioning profile couldn't be read.", comment: "")
        case .profileMismatch:
            return NSLocalizedString("The profile wasn't made for this certificate. Use the .mobileprovision that came with the .p12.", comment: "")
        case .missingIdentity:
            return NSLocalizedString("The certificate's private key is missing. Import it again.", comment: "")
        case .noAppBundle:
            return NSLocalizedString("No app was found inside that file.", comment: "")
        case .deviceNotInProfile:
            return NSLocalizedString("This iPhone isn't listed in the profile, so iOS will refuse the app. Ask for a profile that includes this device.", comment: "")
        }
    }
}

struct SignerIdentity: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case enterprise
        case adHoc
        case development
    }

    let id: String
    var name: String
    var serial: String
    var teamID: String
    var teamName: String
    var profileName: String
    var appIDPattern: String
    var certificateExpiry: Date
    var profileExpiry: Date
    var deviceIDs: [String]
    var kind: Kind
    var addedDate: Date

    var expiry: Date { min(certificateExpiry, profileExpiry) }
    var isWildcard: Bool { appIDPattern.hasSuffix("*") }

    var kindLabel: String {
        switch kind {
        case .enterprise: return NSLocalizedString("Enterprise", comment: "")
        case .adHoc: return NSLocalizedString("Ad Hoc", comment: "")
        case .development: return NSLocalizedString("Development", comment: "")
        }
    }
}

struct CertificateSignedApp: Codable, Identifiable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    var name: String
    var version: String
    var identityID: String
    var signedDate: Date
    var expiry: Date
    var archivePath: String?
    var isSideStoreApp: Bool
}

enum SignerStatus: Equatable {
    case checking
    case valid
    case revoked
    case expired
    case unknown(String)
}

enum SignerKeychain {
    private static let service = "SideStore.CertificateSigner"

    static func save(_ data: Data, account: String) throws {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

final class CertificateSigner: @unchecked Sendable {
    static let shared = CertificateSigner()
    static let didChange = Notification.Name("CertificateSignerDidChange")

    private let identitiesKey = "signerIdentities"
    private let appsKey = "certificateSignedApps"
    private let lock = NSLock()

    private init() {}

    var rootURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("CertificateSigner", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private var archiveURL: URL {
        let url = rootURL.appendingPathComponent("Apps", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Stored data

    var identities: [SignerIdentity] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: identitiesKey),
              let list = try? JSONDecoder().decode([SignerIdentity].self, from: data) else { return [] }
        return list
    }

    private func saveIdentities(_ list: [SignerIdentity]) {
        lock.lock()
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: identitiesKey) }
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    var signedApps: [CertificateSignedApp] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: appsKey),
              let list = try? JSONDecoder().decode([CertificateSignedApp].self, from: data) else { return [] }
        return list
    }

    private func saveApps(_ list: [CertificateSignedApp]) {
        lock.lock()
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: appsKey) }
        lock.unlock()
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func identity(withID id: String) -> SignerIdentity? {
        identities.first { $0.id == id }
    }

    func signedApp(for bundleID: String) -> CertificateSignedApp? {
        signedApps.first { $0.bundleID == bundleID }
    }

    static func isCertificateManaged(_ bundleID: String) -> Bool {
        shared.signedApps.contains { $0.bundleID == bundleID && $0.isSideStoreApp }
    }

    private func profileURL(for id: String) -> URL {
        rootURL.appendingPathComponent("\(id).mobileprovision")
    }

    func profile(for identity: SignerIdentity) throws -> ALTProvisioningProfile {
        let data = try Data(contentsOf: profileURL(for: identity.id))
        return try ALTProvisioningProfile(data: data)
    }

    func keyStore(for identity: SignerIdentity) throws -> (Data, String, ALTCertificate) {
        guard let p12 = SignerKeychain.load(account: identity.id + ".p12") else { throw CertificateSignerError.missingIdentity }
        let password = SignerKeychain.load(account: identity.id + ".password").flatMap { String(data: $0, encoding: .utf8) } ?? ""
        do {
            let store = try ALTCertificate(p12Data: p12, password: password.isEmpty ? nil : password)
            return (p12, password, store)
        } catch {
            throw CertificateSignerError.badCertificate(error.localizedDescription)
        }
    }

    // MARK: Import

    private static func profileDictionary(_ data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), options: [], in: start.lowerBound..<data.count) else { return nil }
        let xml = data.subdata(in: start.lowerBound..<end.upperBound)
        return try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil) as? [String: Any]
    }

    @discardableResult
    func importIdentity(p12: Data, password: String, profileData: Data) throws -> SignerIdentity {
        let store: ALTCertificate
        do {
            store = try ALTCertificate(p12Data: p12, password: password.isEmpty ? nil : password)
        } catch {
            throw CertificateSignerError.badCertificate(error.localizedDescription)
        }
        guard let profile = try? ALTProvisioningProfile(data: profileData),
              let dictionary = Self.profileDictionary(profileData) else {
            throw CertificateSignerError.badProfile
        }
        let leaf = store.certificate
        let profileCertificates = profile.certificates
        if !profileCertificates.isEmpty, !profileCertificates.contains(where: { $0.serialNumberHex == leaf.serialNumberHex }) {
            throw CertificateSignerError.profileMismatch
        }

        let allDevices = dictionary["ProvisionsAllDevices"] as? Bool ?? false
        let entitlements = dictionary["Entitlements"] as? [String: Any] ?? [:]
        let getTaskAllow = entitlements["get-task-allow"] as? Bool ?? false
        let kind: SignerIdentity.Kind = allDevices ? .enterprise : (getTaskAllow ? .development : .adHoc)

        let id = UUID().uuidString
        try SignerKeychain.save(p12, account: id + ".p12")
        try SignerKeychain.save(Data(password.utf8), account: id + ".password")
        try profileData.write(to: profileURL(for: id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])

        let identity = SignerIdentity(id: id,
                                      name: leaf.commonName ?? leaf.subjectSummary,
                                      serial: leaf.serialNumberHex,
                                      teamID: profile.teamIdentifier,
                                      teamName: profile.teamName,
                                      profileName: profile.name,
                                      appIDPattern: profile.bundleIdentifier,
                                      certificateExpiry: leaf.notAfter ?? profile.expirationDate,
                                      profileExpiry: profile.expirationDate,
                                      deviceIDs: profile.deviceIDs,
                                      kind: kind,
                                      addedDate: Date())
        var list = identities.filter { $0.serial != identity.serial || $0.profileName != identity.profileName }
        list.insert(identity, at: 0)
        saveIdentities(list)
        return identity
    }

    func remove(_ identity: SignerIdentity) {
        SignerKeychain.delete(account: identity.id + ".p12")
        SignerKeychain.delete(account: identity.id + ".password")
        try? FileManager.default.removeItem(at: profileURL(for: identity.id))
        saveIdentities(identities.filter { $0.id != identity.id })
    }

    func status(of identity: SignerIdentity) async -> SignerStatus {
        if identity.expiry < Date() { return .expired }
        guard let (_, _, store) = try? keyStore(for: identity) else { return .unknown(CertificateSignerError.missingIdentity.localizedDescription) }
        do {
            try await OCSPValidator.validate(store.certificate)
            return .valid
        } catch OCSPValidationError.revoked {
            return .revoked
        } catch OCSPValidationError.expired {
            return .expired
        } catch {
            return .unknown(error.localizedDescription)
        }
    }

    // MARK: Signing

    private func bundleIdentifier(original: String, isMain: Bool, mainOriginal: String, mainFinal: String, pattern: String) -> String {
        if isMain {
            if pattern == "*" { return mainFinal }
            if pattern.hasSuffix(".*") {
                let prefix = String(pattern.dropLast(1))
                return mainFinal.hasPrefix(prefix) ? mainFinal : prefix + (mainFinal.split(separator: ".").last.map(String.init) ?? "app")
            }
            return pattern
        }
        if original.hasPrefix(mainOriginal) {
            return mainFinal + original.dropFirst(mainOriginal.count)
        }
        return mainFinal + "." + (original.split(separator: ".").last.map(String.init) ?? "ext")
    }

    private func readPlist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
    }

    private func writePlist(_ dictionary: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
    }

    private func appEntitlements(_ bundle: ALTApplication) -> [String: Any] {
        bundle.entitlements.reduce(into: [String: Any]()) { $0[$1.key] = $1.value }
    }

    private func entitlementsXML(for bundleID: String, requested: [String: Any], profile: [String: Any], teamID: String) -> String {
        var result: [String: Any] = [:]
        let applicationID = teamID + "." + bundleID
        for (key, value) in profile {
            switch key {
            case "application-identifier":
                result[key] = applicationID
            case "com.apple.developer.team-identifier":
                result[key] = teamID
            case "get-task-allow":
                result[key] = value
            case "keychain-access-groups":
                guard requested[key] != nil else { continue }
                if let groups = value as? [String], groups.contains(where: { $0.hasSuffix("*") }) {
                    result[key] = [applicationID]
                } else {
                    result[key] = value
                }
            default:
                guard let wanted = requested[key] else { continue }
                if let text = value as? String, text.contains("*") {
                    result[key] = wanted
                } else if let list = value as? [String], list.contains(where: { $0.contains("*") }) {
                    result[key] = wanted
                } else {
                    result[key] = value
                }
            }
        }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: result, format: .xml, options: 0) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    struct SignResult {
        let appURL: URL
        let bundleID: String
        let name: String
        let version: String
    }

    func sign(appAt appURL: URL, with identity: SignerIdentity, preferredBundleID: String?, removeExtensions: Bool) throws -> SignResult {
        let (p12, password, _) = try keyStore(for: identity)
        let profile = try self.profile(for: identity)
        let profileEntitlements = (Self.profileDictionary(profile.data)?["Entitlements"] as? [String: Any]) ?? [:]
        let fileManager = FileManager.default

        guard let mainBundle = ALTApplication(fileURL: appURL) else { throw CertificateSignerError.noAppBundle }
        let mainOriginal = mainBundle.bundleIdentifier
        let mainFinal = bundleIdentifier(original: mainOriginal, isMain: true, mainOriginal: mainOriginal,
                                         mainFinal: preferredBundleID ?? mainOriginal, pattern: identity.appIDPattern)
        let keepExtensions = identity.isWildcard && !removeExtensions

        for folder in ["Watch", "com.apple.WatchPlaceholder"] {
            try? fileManager.removeItem(at: appURL.appendingPathComponent(folder))
        }
        if !keepExtensions {
            try? fileManager.removeItem(at: appURL.appendingPathComponent("PlugIns"))
            try? fileManager.removeItem(at: appURL.appendingPathComponent("Extensions"))
        }
        try? fileManager.removeItem(at: appURL.appendingPathComponent("SC_Info"))

        var entitlementsByPath: [String: String] = [:]
        func prepare(_ bundle: ALTApplication, relativePath: String, isMain: Bool) throws {
            let infoURL = bundle.fileURL.appendingPathComponent("Info.plist")
            guard var info = readPlist(infoURL) else { throw CertificateSignerError.noAppBundle }
            let original = info["CFBundleIdentifier"] as? String ?? bundle.bundleIdentifier
            let final = bundleIdentifier(original: original, isMain: isMain, mainOriginal: mainOriginal, mainFinal: mainFinal, pattern: identity.appIDPattern)
            info["CFBundleIdentifier"] = final
            if !isMain, var ext = info["NSExtension"] as? [String: Any], var attributes = ext["NSExtensionAttributes"] as? [String: Any],
               let watchID = attributes["WKAppBundleIdentifier"] as? String, watchID.hasPrefix(mainOriginal) {
                attributes["WKAppBundleIdentifier"] = mainFinal + watchID.dropFirst(mainOriginal.count)
                ext["NSExtensionAttributes"] = attributes
                info["NSExtension"] = ext
            }
            try writePlist(info, to: infoURL)
            try? fileManager.removeItem(at: bundle.fileURL.appendingPathComponent("_CodeSignature"))
            try profile.data.write(to: bundle.fileURL.appendingPathComponent("embedded.mobileprovision"), options: .atomic)
            entitlementsByPath[relativePath] = entitlementsXML(for: final, requested: appEntitlements(bundle), profile: profileEntitlements, teamID: identity.teamID)
        }

        try prepare(mainBundle, relativePath: "", isMain: true)
        if keepExtensions {
            for ext in mainBundle.appExtensions {
                let relative = ext.fileURL.resolvingSymlinksInPath().path.replacingOccurrences(of: appURL.resolvingSymlinksInPath().path + "/", with: "")
                try prepare(ext, relativePath: relative, isMain: false)
            }
        }

        try CodeSigner.sign(appPath: appURL.path, keyData: p12, password: password, teamID: identity.teamID,
                            entitlementProvider: { path in
                                let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                                if let xml = entitlementsByPath[trimmed] { return xml }
                                if let match = entitlementsByPath.first(where: { !$0.key.isEmpty && (trimmed.hasPrefix($0.key + "/") || $0.key.hasSuffix(trimmed)) }) {
                                    return match.value
                                }
                                if trimmed.contains(".framework") || trimmed.hasSuffix(".dylib") { return "" }
                                return trimmed.isEmpty ? (entitlementsByPath[""] ?? "") : ""
                            },
                            progress: {})

        let info = readPlist(appURL.appendingPathComponent("Info.plist")) ?? [:]
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? appURL.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String) ?? ""
        return SignResult(appURL: appURL, bundleID: mainFinal, name: name, version: version)
    }

    // MARK: Install

    func prepareWorkingCopy(of source: URL) throws -> (URL, URL) {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("CertSign-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        if source.pathExtension.lowercased() == "app" {
            let copy = work.appendingPathComponent(source.lastPathComponent)
            try FileManager.default.copyItem(at: source, to: copy)
            return (copy, work)
        }
        let app = try FileManager.default.unzipAppBundle(at: source, to: work)
        return (app, work)
    }

    func signAndInstall(source: URL, identity: SignerIdentity, preferredBundleID: String? = nil, removeExtensions: Bool = false,
                        isSideStoreApp: Bool = false, progress: (@Sendable (String) -> Void)? = nil) async throws -> CertificateSignedApp {
        if identity.kind != .enterprise, let udid = try? await safeFetchUDID(), !identity.deviceIDs.isEmpty,
           !identity.deviceIDs.contains(where: { $0.caseInsensitiveCompare(udid) == .orderedSame }) {
            throw CertificateSignerError.deviceNotInProfile
        }
        progress?(NSLocalizedString("Preparing…", comment: ""))
        let (appURL, work) = try prepareWorkingCopy(of: source)
        defer { try? FileManager.default.removeItem(at: work) }

        progress?(NSLocalizedString("Signing…", comment: ""))
        let result = try sign(appAt: appURL, with: identity, preferredBundleID: preferredBundleID, removeExtensions: removeExtensions)

        progress?(NSLocalizedString("Installing…", comment: ""))
        try await ensureMinimuxerReady()
        try await sendAppBundleAfc(result.bundleID, at: result.appURL)
        try await installAppBundle(result.bundleID, appName: result.appURL.lastPathComponent)

        let archive = archiveURL.appendingPathComponent(result.bundleID + "." + source.pathExtension.lowercased())
        if source.standardizedFileURL != archive.standardizedFileURL {
            try? FileManager.default.removeItem(at: archive)
            try? FileManager.default.copyItem(at: source, to: archive)
        }

        let record = CertificateSignedApp(bundleID: result.bundleID, name: result.name, version: result.version, identityID: identity.id,
                                          signedDate: Date(), expiry: identity.expiry, archivePath: archive.lastPathComponent,
                                          isSideStoreApp: isSideStoreApp)
        var list = signedApps.filter { $0.bundleID != record.bundleID }
        list.insert(record, at: 0)
        saveApps(list)
        SideloadStats.shared.record(.certificateSign)
        return record
    }

    func resign(_ app: CertificateSignedApp, with identity: SignerIdentity) async throws -> CertificateSignedApp {
        guard let name = app.archivePath else { throw CertificateSignerError.noAppBundle }
        let source = archiveURL.appendingPathComponent(name)
        return try await signAndInstall(source: source, identity: identity, preferredBundleID: app.bundleID, isSideStoreApp: app.isSideStoreApp)
    }

    func forget(_ app: CertificateSignedApp) {
        if let name = app.archivePath { try? FileManager.default.removeItem(at: archiveURL.appendingPathComponent(name)) }
        saveApps(signedApps.filter { $0.bundleID != app.bundleID })
    }

    // MARK: SideStore apps

    @MainActor
    func switchToCertificate(_ installedApp: InstalledApp, identity: SignerIdentity, progress: (@Sendable (String) -> Void)? = nil) async throws {
        let source = installedApp.fileURL
        let bundleID = installedApp.resignedBundleIdentifier
        let objectID = installedApp.objectID
        let record = try await signAndInstall(source: source, identity: identity, preferredBundleID: identity.isWildcard ? bundleID : nil,
                                              isSideStoreApp: true, progress: progress)
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        await context.perform {
            guard let app = try? context.existingObject(with: objectID) as? InstalledApp else { return }
            app.refreshedDate = record.signedDate
            app.expirationDate = record.expiry
            try? context.save()
        }
    }

    @MainActor
    func switchToAppleID(_ installedApp: InstalledApp) -> RefreshGroup {
        let bundleID = installedApp.resignedBundleIdentifier
        saveApps(signedApps.filter { $0.bundleID != bundleID })
        return AppManager.shared.refresh([installedApp], presentingViewController: UIGlass.topViewController())
    }
}

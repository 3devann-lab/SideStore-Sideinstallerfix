//
//  CertificateSignerView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CertificateSignerModel: ObservableObject {
    @Published var identities: [SignerIdentity] = []
    @Published var signedApps: [CertificateSignedApp] = []
    @Published var statuses: [String: SignerStatus] = [:]
    @Published var sideStoreApps: [InstalledApp] = []
    @Published var busy: String?
    @Published var message: (title: String, text: String)?
    @Published var selectedIdentityID: String?

    private var observer: NSObjectProtocol?

    init() {
        reload()
        observer = NotificationCenter.default.addObserver(forName: CertificateSigner.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    var selectedIdentity: SignerIdentity? {
        identities.first { $0.id == selectedIdentityID } ?? identities.first
    }

    func reload() {
        identities = CertificateSigner.shared.identities
        signedApps = CertificateSigner.shared.signedApps
        sideStoreApps = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext)
            .filter { $0.bundleIdentifier != StoreApp.altstoreAppID }
            .sorted { $0.name < $1.name }
        if selectedIdentityID == nil || !identities.contains(where: { $0.id == selectedIdentityID }) {
            selectedIdentityID = identities.first?.id
        }
    }

    func checkStatuses() {
        for identity in identities {
            statuses[identity.id] = .checking
            Task {
                let status = await CertificateSigner.shared.status(of: identity)
                statuses[identity.id] = status
            }
        }
    }

    func importFiles(p12: URL, profile: URL, password: String) {
        let accessP12 = p12.startAccessingSecurityScopedResource()
        let accessProfile = profile.startAccessingSecurityScopedResource()
        defer {
            if accessP12 { p12.stopAccessingSecurityScopedResource() }
            if accessProfile { profile.stopAccessingSecurityScopedResource() }
        }
        do {
            let p12Data = try Data(contentsOf: p12)
            let profileData = try Data(contentsOf: profile)
            let identity = try CertificateSigner.shared.importIdentity(p12: p12Data, password: password, profileData: profileData)
            selectedIdentityID = identity.id
            reload()
            checkStatuses()
            message = (NSLocalizedString("Certificate Added", comment: ""),
                       String(format: NSLocalizedString("%@ (%@) is ready to sign apps.", comment: ""), identity.name, identity.kindLabel))
        } catch {
            message = (NSLocalizedString("Couldn't Add Certificate", comment: ""), error.localizedDescription)
        }
    }

    func signAndInstall(_ url: URL, removeExtensions: Bool) {
        guard let identity = selectedIdentity else { return }
        let access = url.startAccessingSecurityScopedResource()
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: staged)
        } catch {
            if access { url.stopAccessingSecurityScopedResource() }
            message = (NSLocalizedString("Couldn't Read File", comment: ""), error.localizedDescription)
            return
        }
        if access { url.stopAccessingSecurityScopedResource() }
        busy = NSLocalizedString("Preparing…", comment: "")
        Task {
            defer { try? FileManager.default.removeItem(at: staged) }
            do {
                let record = try await CertificateSigner.shared.signAndInstall(source: staged, identity: identity, removeExtensions: removeExtensions) { step in
                    Task { @MainActor in self.busy = step }
                }
                busy = nil
                reload()
                Celebration.show(title: NSLocalizedString("Installed", comment: ""),
                                 message: String(format: NSLocalizedString("%@ is signed with %@ and works until %@.", comment: ""),
                                                 record.name, identity.name, record.expiry.formatted(date: .abbreviated, time: .omitted)))
            } catch {
                busy = nil
                message = (NSLocalizedString("Couldn't Install", comment: ""), error.localizedDescription)
            }
        }
    }

    func switchToCertificate(_ app: InstalledApp) {
        guard let identity = selectedIdentity else { return }
        busy = String(format: NSLocalizedString("Switching %@…", comment: ""), app.name)
        Task {
            do {
                try await CertificateSigner.shared.switchToCertificate(app, identity: identity) { step in
                    Task { @MainActor in self.busy = step }
                }
                busy = nil
                reload()
                message = (NSLocalizedString("Switched", comment: ""),
                           String(format: NSLocalizedString("%@ now uses %@. SideStore won't refresh it with your Apple ID until you switch it back.", comment: ""), app.name, identity.name))
            } catch {
                busy = nil
                message = (NSLocalizedString("Couldn't Switch", comment: ""), error.localizedDescription)
            }
        }
    }

    func switchToAppleID(_ app: InstalledApp) {
        busy = String(format: NSLocalizedString("Refreshing %@ with your Apple ID…", comment: ""), app.name)
        let group = CertificateSigner.shared.switchToAppleID(app)
        group.completionHandler = { results in
            Task { @MainActor in
                self.busy = nil
                self.reload()
                if case .failure(let error)? = results.values.first {
                    self.message = (NSLocalizedString("Couldn't Switch Back", comment: ""), error.localizedDescription)
                }
            }
        }
    }

    func resign(_ app: CertificateSignedApp) {
        guard let identity = selectedIdentity else { return }
        busy = String(format: NSLocalizedString("Re-signing %@…", comment: ""), app.name)
        Task {
            do {
                _ = try await CertificateSigner.shared.resign(app, with: identity)
                busy = nil
                reload()
            } catch {
                busy = nil
                message = (NSLocalizedString("Couldn't Re-sign", comment: ""), error.localizedDescription)
            }
        }
    }
}

struct CertificateSignerView: View {
    @StateObject private var model = CertificateSignerModel()
    @State private var showP12Picker = false
    @State private var showProfilePicker = false
    @State private var showIPAPicker = false
    @State private var pendingP12: URL?
    @State private var pendingProfile: URL?
    @State private var removeExtensions = false

    private var ipaTypes: [UTType] {
        var types: [UTType] = [.zip, .applicationBundle]
        if let ipa = UTType(filenameExtension: "ipa") { types.insert(ipa, at: 0) }
        return types
    }

    var body: some View {
        ToolScreen(NSLocalizedString("Certificate Signer", comment: "")) {
            hero
            if let busy = model.busy {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(busy).font(.callout)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .glassCard(cornerRadius: 18)
            }
            identitiesSection
            if model.selectedIdentity != nil {
                installSection
                switchSection
            }
            if !model.signedApps.isEmpty { signedSection }
            ToolSection(NSLocalizedString("Good to know", comment: ""), icon: "info.circle.fill") {
                SetupBullet(icon: "building.2.fill", tint: .blue, title: NSLocalizedString("Enterprise certificates", comment: ""),
                            detail: NSLocalizedString("Work on any iPhone and skip the 3-app limit, but Apple revokes shared ones often. SideStore checks the status for you.", comment: ""))
                SetupBullet(icon: "iphone", tint: .green, title: NSLocalizedString("Ad Hoc and development", comment: ""),
                            detail: NSLocalizedString("Only work if this iPhone's UDID is in the profile.", comment: ""))
                SetupBullet(icon: "puzzlepiece.extension.fill", tint: .purple, title: NSLocalizedString("Extensions", comment: ""),
                            detail: NSLocalizedString("Profiles for a single app ID can't cover extensions, so SideStore removes them. Wildcard profiles keep them.", comment: ""))
            }
        }
        .onAppear { model.reload(); model.checkStatuses() }
        .sheet(isPresented: $showP12Picker) {
            DocumentPicker(types: [UTType(filenameExtension: "p12") ?? .data, .data]) { url in
                pendingP12 = url
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { showProfilePicker = true }
            }
        }
        .sheet(isPresented: $showProfilePicker) {
            DocumentPicker(types: [UTType(filenameExtension: "mobileprovision") ?? .data, .data]) { url in
                pendingProfile = url
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { promptPassword() }
            }
        }
        .sheet(isPresented: $showIPAPicker) {
            DocumentPicker(types: ipaTypes) { url in
                model.signAndInstall(url, removeExtensions: removeExtensions)
            }
        }
        .alert(model.message?.title ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(model.message?.text ?? "")
        }
    }

    private func promptPassword() {
        guard let top = UIGlass.topViewController() else { return }
        let alert = UIAlertController(title: NSLocalizedString("Certificate Password", comment: ""),
                                      message: NSLocalizedString("Enter the password for the .p12 file. Leave it empty if it has none.", comment: ""),
                                      preferredStyle: .alert)
        alert.addTextField { field in
            field.isSecureTextEntry = true
            field.placeholder = NSLocalizedString("Password", comment: "")
        }
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Add", comment: ""), style: .default) { _ in
            let password = alert.textFields?.first?.text ?? ""
            if let pendingP12, let pendingProfile {
                model.importFiles(p12: pendingP12, profile: pendingProfile, password: password)
            }
        })
        top.present(alert, animated: true)
    }

    private var hero: some View {
        HStack(spacing: 16) {
            Image(systemName: "signature")
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 64, height: 64)
                .background(Circle().fill(LinearGradient(colors: [.mint, .teal], startPoint: .top, endPoint: .bottom)))
            VStack(alignment: .leading, spacing: 4) {
                Text(NSLocalizedString("Sign with your own certificate", comment: "")).font(.title3.weight(.bold))
                Text(NSLocalizedString("Use a .p12 and .mobileprovision instead of your Apple ID. Apps last as long as the certificate.", comment: ""))
                    .font(.callout)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassCard(cornerRadius: 24, tint: .mint)
    }

    private var identitiesSection: some View {
        ToolSection(NSLocalizedString("Certificates", comment: ""), icon: "checkmark.seal.fill") {
            if model.identities.isEmpty {
                Text(NSLocalizedString("No certificates yet. Add a .p12 and its .mobileprovision.", comment: ""))
                    .font(.callout)
                    .foregroundColor(.secondary)
            }
            ForEach(model.identities) { identity in
                identityRow(identity)
            }
            SwiftUI.Button {
                showP12Picker = true
            } label: {
                Label(NSLocalizedString("Add Certificate", comment: ""), systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true, tint: .mint)
            .disabled(model.busy != nil)
        }
    }

    private func identityRow(_ identity: SignerIdentity) -> some View {
        let selected = model.selectedIdentity?.id == identity.id
        return SwiftUI.Button {
            model.selectedIdentityID = identity.id
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(selected ? .mint : .secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(identity.name).font(.body.weight(.semibold)).foregroundColor(.primary)
                    Text("\(identity.teamName) · \(identity.kindLabel)").font(.caption).foregroundColor(.secondary)
                    Text(String(format: NSLocalizedString("Works until %@ · %@", comment: ""),
                                identity.expiry.formatted(date: .abbreviated, time: .omitted),
                                identity.isWildcard ? NSLocalizedString("Any app", comment: "") : identity.appIDPattern))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    statusBadge(model.statuses[identity.id])
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            SwiftUI.Button(role: .destructive) {
                CertificateSigner.shared.remove(identity)
                model.reload()
            } label: {
                Label(NSLocalizedString("Remove", comment: ""), systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func statusBadge(_ status: SignerStatus?) -> some View {
        switch status {
        case .valid?:
            Label(NSLocalizedString("Valid", comment: ""), systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundColor(.green)
        case .revoked?:
            Label(NSLocalizedString("Revoked by Apple", comment: ""), systemImage: "xmark.octagon.fill").font(.caption.weight(.semibold)).foregroundColor(.red)
        case .expired?:
            Label(NSLocalizedString("Expired", comment: ""), systemImage: "clock.badge.xmark").font(.caption.weight(.semibold)).foregroundColor(.red)
        case .unknown(let text)?:
            Label(text.isEmpty ? NSLocalizedString("Couldn't check", comment: "") : text, systemImage: "questionmark.circle").font(.caption).foregroundColor(.orange).lineLimit(2)
        case .checking?:
            Label(NSLocalizedString("Checking…", comment: ""), systemImage: "hourglass").font(.caption).foregroundColor(.secondary)
        case nil:
            EmptyView()
        }
    }

    private var installSection: some View {
        ToolSection(NSLocalizedString("Sign & Install", comment: ""), icon: "square.and.arrow.down.fill") {
            Toggle(NSLocalizedString("Remove extensions and widgets", comment: ""), isOn: $removeExtensions)
            SwiftUI.Button {
                showIPAPicker = true
            } label: {
                Label(NSLocalizedString("Choose IPA", comment: ""), systemImage: "doc.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true)
            .disabled(model.busy != nil)
        }
    }

    private var switchSection: some View {
        ToolSection(NSLocalizedString("Your SideStore apps", comment: ""), icon: "arrow.left.arrow.right") {
            Text(NSLocalizedString("Switch an app from your Apple ID to this certificate, like Ksign. Its data stays when the certificate allows any app ID.", comment: ""))
                .font(.caption)
                .foregroundColor(.secondary)
            ForEach(model.sideStoreApps, id: \.objectID) { app in
                let managed = model.signedApps.contains { $0.bundleID == app.resignedBundleIdentifier && $0.isSideStoreApp }
                HStack(spacing: 12) {
                    InstalledAppIcon(app: app, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.body.weight(.semibold))
                        Text(managed ? NSLocalizedString("Certificate", comment: "") : NSLocalizedString("Apple ID", comment: ""))
                            .font(.caption)
                            .foregroundColor(managed ? .mint : .secondary)
                    }
                    Spacer()
                    SwiftUI.Button(managed ? NSLocalizedString("Use Apple ID", comment: "") : NSLocalizedString("Use Certificate", comment: "")) {
                        managed ? model.switchToAppleID(app) : model.switchToCertificate(app)
                    }
                    .glassButton(prominent: !managed, tint: .mint)
                    .disabled(model.busy != nil)
                }
            }
        }
    }

    private var signedSection: some View {
        ToolSection(NSLocalizedString("Signed with a certificate", comment: ""), icon: "signature") {
            ForEach(model.signedApps) { app in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.body.weight(.semibold))
                        Text(String(format: NSLocalizedString("%@ · until %@", comment: ""), app.version, app.expiry.formatted(date: .abbreviated, time: .omitted)))
                            .font(.caption)
                            .foregroundColor(app.expiry < Date() ? .red : .secondary)
                    }
                    Spacer()
                    Menu {
                        SwiftUI.Button {
                            model.resign(app)
                        } label: {
                            Label(NSLocalizedString("Re-sign with selected certificate", comment: ""), systemImage: "arrow.clockwise")
                        }
                        SwiftUI.Button(role: .destructive) {
                            CertificateSigner.shared.forget(app)
                        } label: {
                            Label(NSLocalizedString("Forget", comment: ""), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                }
            }
        }
    }
}

struct DocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        controller.delegate = context.coordinator
        controller.allowsMultipleSelection = false
        return controller
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}
#endif

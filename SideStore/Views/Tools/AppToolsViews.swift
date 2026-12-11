//
//  AppToolsViews.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import CoreData

private struct InstalledAppRow: View {
    let app: InstalledApp
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "app.fill")
                .font(.system(size: 20))
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .background(Color.sideStorePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.body.weight(.semibold))
                Text(detail).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundColor(.secondary)
        }
        .padding(12)
        .glassCard(cornerRadius: 18)
        .contentShape(Rectangle())
    }
}

struct JITToolView: View {
    @State private var apps: [InstalledApp] = []
    @State private var busyID: String?
    @State private var message: String?

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("JIT", comment: "")) {
            Text(NSLocalizedString("Tap an app to launch it with JIT. Keep the WireGuard tunnel on. SideStore mounts the Developer Disk Image if needed.", comment: ""))
                .font(.footnote)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(apps.filter { $0.bundleIdentifier != StoreApp.altstoreAppID }, id: \.objectID) { app in
                SwiftUI.Button { enable(app) } label: {
                    InstalledAppRow(app: app, detail: busyID == app.bundleIdentifier ? NSLocalizedString("Enabling…", comment: "") : app.resignedBundleIdentifier)
                }
                .buttonStyle(.plain)
                .disabled(busyID != nil)
            }
        }
        .onAppear { apps = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext) }
        .alert(NSLocalizedString("JIT", comment: ""),
               isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func enable(_ app: InstalledApp) {
        busyID = app.bundleIdentifier
        let name = app.name
        AppManager.shared.enableJIT(for: app) { result in
            DispatchQueue.main.async {
                busyID = nil
                switch result {
                case .success: message = String(format: NSLocalizedString("JIT is on for %@.", comment: ""), name)
                case .failure(let error): message = error.localizedDescription
                }
            }
        }
    }
}

struct CloneAppView: View {
    @State private var apps: [InstalledApp] = []
    @State private var busyID: String?
    @State private var cloneURL: URL?
    @State private var errorMessage: String?

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("Clone App", comment: "")) {
            Text(NSLocalizedString("Make a second copy of an installed app with its own bundle ID, name and data. Each clone uses its own App ID (one more for each extension unless you remove them).", comment: ""))
                .font(.footnote)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(apps.filter { $0.bundleIdentifier != StoreApp.altstoreAppID }, id: \.objectID) { app in
                SwiftUI.Button { export(app) } label: {
                    InstalledAppRow(app: app, detail: busyID == app.bundleIdentifier ? NSLocalizedString("Copying…", comment: "") : app.bundleIdentifier)
                }
                .buttonStyle(.plain)
                .disabled(busyID != nil)
            }
            NavigationLink(isActive: Binding(get: { cloneURL != nil }, set: { if !$0 { cloneURL = nil } })) {
                if let cloneURL { IPAEditorView(ipaURL: cloneURL, makeClone: true) }
            } label: { EmptyView() }
        }
        .onAppear { apps = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext) }
        .alert(NSLocalizedString("Couldn't Clone", comment: ""),
               isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func export(_ app: InstalledApp) {
        busyID = app.bundleIdentifier
        let source = app.fileURL
        let name = app.name
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                Result { try Self.makeIPA(from: source, name: name) }
            }.value
            busyID = nil
            switch result {
            case .success(let url): cloneURL = url
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    nonisolated static func makeIPA(from source: URL, name: String) throws -> URL {
        let fm = FileManager.default
        var appURL = source
        if source.pathExtension.lowercased() != "app" {
            let contents = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)) ?? []
            let payload = contents.first { $0.lastPathComponent == "Payload" }
            let inner = payload.flatMap { try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? contents
            guard let found = inner.first(where: { $0.pathExtension.lowercased() == "app" }) else { throw IPAEditorError.noAppBundle }
            appURL = found
        }
        let work = fm.temporaryDirectory.appendingPathComponent("Clone-\(UUID().uuidString)", isDirectory: true)
        let payload = work.appendingPathComponent("Payload", isDirectory: true)
        try fm.createDirectory(at: payload, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        try fm.copyItem(at: appURL, to: payload.appendingPathComponent(appURL.lastPathComponent))

        let folder = FileOps.documents.appendingPathComponent("Clones", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let destination = FileOps.uniqueURL(folder.appendingPathComponent("\(safe).ipa"))
        try fm.zipDirectory(at: work, to: destination, compressionLevel: .standard)
        return destination
    }
}

struct AccountsView: View {
    @State private var accounts = SavedAccounts.all
    @State private var remember = UserDefaults.standard.rememberAppleIDs
    @State private var pendingSwitch: SavedAccount?
    @State private var message: String?
    @State private var switching = false

    init() {}

    private var current: String? { AuthManager.shared.currentAppleID?.lowercased() }

    var body: some View {
        ToolScreen(NSLocalizedString("Apple IDs", comment: "")) {
            ToolSection(NSLocalizedString("Saved Apple IDs", comment: ""), icon: "person.2.fill") {
                if accounts.isEmpty {
                    Text(NSLocalizedString("Sign in once and SideStore remembers the Apple ID here.", comment: ""))
                        .font(.footnote).foregroundColor(.secondary)
                }
                ForEach(accounts) { account in
                    HStack(spacing: 12) {
                        Image(systemName: account.id == current ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                            .font(.title2)
                            .foregroundColor(account.id == current ? .green : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.name.isEmpty ? account.appleID : account.name).font(.subheadline.weight(.semibold))
                            Text(account.appleID).font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        if account.id == current {
                            Text(NSLocalizedString("In use", comment: "")).font(.caption.weight(.bold)).foregroundColor(.green)
                        } else {
                            SwiftUI.Button(NSLocalizedString("Switch", comment: "")) { pendingSwitch = account }
                                .glassButton(prominent: true)
                                .disabled(switching)
                        }
                    }
                    .contextMenu {
                        SwiftUI.Button(role: .destructive) {
                            SavedAccounts.forget(account)
                            accounts = SavedAccounts.all
                        } label: { Label(NSLocalizedString("Forget", comment: ""), systemImage: "trash") }
                    }
                }
            }
            ToolSection(NSLocalizedString("Options", comment: ""), icon: "gearshape.fill") {
                Toggle(NSLocalizedString("Remember Apple IDs after sign-in", comment: ""), isOn: $remember)
                    .tint(.sideStorePrimary)
                    .onChange(of: remember) { UserDefaults.standard.rememberAppleIDs = $0 }
                Text(NSLocalizedString("Passwords are stored in this iPhone's Keychain only. Switching signs in again automatically with the saved password; Apple may still ask for a two-factor code. Apps keep the certificate they were signed with, so refresh each app with the Apple ID that installed it, or refreshing re-signs it with the new one and uses that account's App IDs. Long-press an account to forget it.", comment: ""))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .onAppear { accounts = SavedAccounts.all }
        .confirmationDialog(NSLocalizedString("Switch Apple ID?", comment: ""), isPresented: Binding(get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } }),
                            titleVisibility: .visible, presenting: pendingSwitch) { account in
            SwiftUI.Button(String(format: NSLocalizedString("Switch to %@", comment: ""), account.appleID)) { switchTo(account) }
        }
        .alert(NSLocalizedString("Apple IDs", comment: ""),
               isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func switchTo(_ account: SavedAccount) {
        guard let password = SavedAccounts.password(for: account.appleID) else {
            message = NSLocalizedString("The saved password is missing. Sign in to this Apple ID once from Settings.", comment: "")
            return
        }
        switching = true
        Task { @MainActor in
            defer {
                switching = false
                accounts = SavedAccounts.all
            }
            await AuthManager.shared.signOut(keepCertificate: false, keepAnisetteData: true)
            SavedAccounts.pendingSwitch = (account.appleID, password)
            do {
                let result = try await AuthManager.shared.signIn(presentingViewController: UIGlass.topViewController())
                SavedAccounts.updateDetails(appleID: account.appleID, name: account.name, teamName: result.team.name)
                message = String(format: NSLocalizedString("Now using %@.", comment: ""), account.appleID)
            } catch is CancellationError {
                SavedAccounts.pendingSwitch = nil
            } catch {
                SavedAccounts.pendingSwitch = nil
                message = error.localizedDescription
            }
        }
    }
}
#endif

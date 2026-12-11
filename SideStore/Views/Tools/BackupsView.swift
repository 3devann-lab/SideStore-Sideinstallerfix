//
//  BackupsView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import CoreData

struct BackupsView: View {
    private struct AppRow: Identifiable {
        let id: String
        let name: String
        let version: String
        let fileURL: URL
        var entries: [VersionBackups.Entry]
    }

    @State private var rows: [AppRow] = []
    @State private var keepBackups = UserDefaults.standard.keepVersionBackups
    @State private var perApp = UserDefaults.standard.versionBackupsPerApp
    @State private var busy: Set<String> = []
    @State private var restoring: URL?
    @State private var shareURL: URL?
    @State private var message: String?
    @State private var pendingRestore: (row: AppRow, entry: VersionBackups.Entry)?

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("Backups", comment: "")) {
            settingsSection
            ForEach(rows) { row in appSection(row) }
            dataSection
        }
        .onAppear(perform: reload)
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ActivityViewController(items: [shareURL]) }
        }
        .alert(NSLocalizedString("Backups", comment: ""),
               isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .confirmationDialog(NSLocalizedString("Install this version?", comment: ""),
                            isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
                            titleVisibility: .visible) {
            SwiftUI.Button(NSLocalizedString("Install", comment: "")) {
                if let pendingRestore { restore(pendingRestore.entry) }
                pendingRestore = nil
            }
            SwiftUI.Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) { pendingRestore = nil }
        } message: {
            if let pendingRestore {
                Text(String(format: NSLocalizedString("%@ %@ replaces the version you have now. The app's data stays, but an older version may not open data saved by a newer one.", comment: ""),
                            pendingRestore.row.name, pendingRestore.entry.version))
            }
        }
    }

    private var settingsSection: some View {
        ToolSection(NSLocalizedString("Version history", comment: ""), icon: "clock.arrow.circlepath") {
            Toggle(NSLocalizedString("Save a copy before each update", comment: ""), isOn: $keepBackups)
                .onChange(of: keepBackups) { UserDefaults.standard.keepVersionBackups = $0 }
            Stepper(String(format: NSLocalizedString("Keep %d versions per app", comment: ""), perApp), value: $perApp, in: 1...10)
                .onChange(of: perApp) {
                    UserDefaults.standard.versionBackupsPerApp = $0
                    rows.forEach { VersionBackups.prune(bundleID: $0.id) }
                    reload()
                }
            Text(NSLocalizedString("If an update breaks an app, install an older copy from here. Copies are stored in Files › Backups.", comment: ""))
                .font(.footnote)
                .foregroundColor(.secondary)
            SwiftUI.Button {
                backUpAll()
            } label: {
                Label(NSLocalizedString("Back Up All Apps Now", comment: ""), systemImage: "externaldrive.badge.plus")
                    .frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true)
            .disabled(!busy.isEmpty)
        }
    }

    private func appSection(_ row: AppRow) -> some View {
        ToolSection(row.name, icon: "app.fill") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: NSLocalizedString("Installed: %@", comment: ""), row.version)).font(.subheadline)
                    Text(String(format: NSLocalizedString("%d saved", comment: ""), row.entries.count))
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                if busy.contains(row.id) {
                    ProgressView()
                } else {
                    SwiftUI.Button { backUp(row) } label: {
                        Label(NSLocalizedString("Back Up", comment: ""), systemImage: "plus.circle")
                    }
                    .glassButton()
                }
            }
            ForEach(row.entries) { entry in
                entryRow(row, entry)
            }
        }
    }

    private func entryRow(_ row: AppRow, _ entry: VersionBackups.Entry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.version == row.version ? "checkmark.circle.fill" : "shippingbox.fill")
                .foregroundColor(entry.version == row.version ? .green : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.version).font(.subheadline.weight(.semibold))
                Text("\(entry.date.formatted(date: .abbreviated, time: .shortened)) · \(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            if restoring == entry.url {
                ProgressView()
            } else {
                Menu {
                    SwiftUI.Button { pendingRestore = (row, entry) } label: {
                        Label(NSLocalizedString("Install This Version", comment: ""), systemImage: "arrow.uturn.backward")
                    }
                    SwiftUI.Button { shareURL = entry.url } label: {
                        Label(NSLocalizedString("Share", comment: ""), systemImage: "square.and.arrow.up")
                    }
                    SwiftUI.Button(role: .destructive) {
                        VersionBackups.delete(entry)
                        reload()
                    } label: {
                        Label(NSLocalizedString("Delete", comment: ""), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var dataSection: some View {
        ToolSection(NSLocalizedString("App data", comment: ""), icon: "tray.full.fill") {
            Text(NSLocalizedString("These copies hold the app itself, not your saves or logins. iOS keeps each app's data private, so SideStore can only back up data for apps that share an app group with it. For those, long-press the app in My Apps and choose Back Up, then Export Backup to keep a copy.", comment: ""))
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }

    private func reload() {
        let apps = InstalledApp.fetchAppsForRefreshingAll(in: DatabaseManager.shared.viewContext)
        rows = apps.map {
            AppRow(id: $0.bundleIdentifier, name: $0.name, version: $0.version, fileURL: $0.fileURL,
                   entries: VersionBackups.entries(for: $0.bundleIdentifier))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func backUp(_ row: AppRow) {
        busy.insert(row.id)
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try VersionBackups.save(appURL: row.fileURL, bundleID: row.id, version: row.version) }
            }.value
            busy.remove(row.id)
            if case .failure(let error) = result { message = error.localizedDescription }
            reload()
        }
    }

    private func backUpAll() {
        let targets = rows
        busy = Set(targets.map(\.id))
        Task {
            var failures: [String] = []
            for row in targets {
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try VersionBackups.save(appURL: row.fileURL, bundleID: row.id, version: row.version) }
                }.value
                if case .failure = result { failures.append(row.name) }
                busy.remove(row.id)
            }
            reload()
            message = failures.isEmpty
                ? String(format: NSLocalizedString("Backed up %d apps.", comment: ""), targets.count)
                : String(format: NSLocalizedString("Couldn't back up: %@", comment: ""), failures.joined(separator: ", "))
        }
    }

    private func restore(_ entry: VersionBackups.Entry) {
        restoring = entry.url
        _ = AppManager.shared.install(.url(entry.url), presentingViewController: UIGlass.topViewController()) { result in
            DispatchQueue.main.async {
                restoring = nil
                switch result {
                case .success: message = String(format: NSLocalizedString("Installed %@.", comment: ""), entry.version)
                case .failure(let error): message = error.localizedDescription
                }
                reload()
            }
        }
    }
}
#endif

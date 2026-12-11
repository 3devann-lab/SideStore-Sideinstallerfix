//
//  AppIDManagerView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import CoreData

struct AppIDRow: Identifiable {
    let id: String
    let name: String
    let bundleID: String
    let expires: Date?
    let usedBy: String?
}

@MainActor
final class AppIDManagerModel: ObservableObject {
    @Published var rows: [AppIDRow] = []
    @Published var teamName = ""
    @Published var isFree = false
    @Published var isSyncing = false
    @Published var errorMessage: String?
    @Published var fallbackToMainProfile = UserDefaults.standard.appIDLimitFallbackToMainProfile {
        didSet { UserDefaults.standard.appIDLimitFallbackToMainProfile = fallbackToMainProfile }
    }
    @Published var extensionPolicy = UserDefaults.standard.customizeAppExtensions {
        didSet { UserDefaults.standard.customizeAppExtensions = extensionPolicy }
    }
    @Published var smartRefresh = UserDefaults.standard.smartRefreshEnabled {
        didSet { UserDefaults.standard.smartRefreshEnabled = smartRefresh }
    }
    @Published var smartRefreshDays = UserDefaults.standard.smartRefreshDays {
        didSet { UserDefaults.standard.smartRefreshDays = smartRefreshDays }
    }

    var activeRows: [AppIDRow] { rows.filter { ($0.expires ?? .distantFuture) > Date() } }
    var used: Int { activeRows.count }
    var nextFree: Date? { activeRows.compactMap(\.expires).min() }

    func load() {
        guard DatabaseManager.shared.isStarted else { return }
        let context = DatabaseManager.shared.viewContext
        guard let team = DatabaseManager.shared.activeTeam(in: context) else {
            rows = []
            teamName = ""
            return
        }
        teamName = team.name
        isFree = team.type == .free
        let apps = InstalledApp.all(in: context)
        rows = team.appIDs.map { appID in
            let owner = apps.first { app in
                appID.bundleIdentifier == app.resignedBundleIdentifier
                    || appID.bundleIdentifier.hasPrefix(app.resignedBundleIdentifier + ".")
            }
            let isExtension = owner.map { appID.bundleIdentifier != $0.resignedBundleIdentifier } ?? false
            let usedBy = owner.map { isExtension ? String(format: NSLocalizedString("%@ (extension)", comment: ""), $0.name) : $0.name }
            return AppIDRow(id: appID.identifier, name: appID.name, bundleID: appID.bundleIdentifier,
                            expires: appID.expirationDate, usedBy: usedBy)
        }
        .sorted { ($0.expires ?? .distantFuture) < ($1.expires ?? .distantFuture) }
    }

    func sync() {
        isSyncing = true
        AppManager.shared.syncAppIDs { result in
            DispatchQueue.main.async {
                self.isSyncing = false
                if case .failure(let error) = result { self.errorMessage = error.localizedDescription }
                self.load()
            }
        }
    }
}

struct AppIDManagerView: View {
    @StateObject private var model = AppIDManagerModel()

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("App IDs", comment: "")) {
            summary
            listCard
            optionsCard
            explainer
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if model.isSyncing {
                    ProgressView()
                } else {
                    SwiftUI.Button { model.sync() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
        }
        .onAppear {
            model.load()
            model.sync()
        }
        .alert(NSLocalizedString("Couldn't Sync App IDs", comment: ""),
               isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var summary: some View {
        let limit = Team.maximumFreeAppIDs
        let fraction = model.isFree ? min(1, Double(model.used) / Double(limit)) : 0
        let tint: Color = model.used >= limit && model.isFree ? .red : (model.used >= limit - 2 && model.isFree ? .orange : .green)
        return HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 10)
                Circle().trim(from: 0, to: fraction)
                    .stroke(tint, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(model.isFree ? "\(model.used)/\(limit)" : "\(model.used)")
                    .font(.system(.headline, design: .rounded).weight(.bold))
            }
            .frame(width: 84, height: 84)

            VStack(alignment: .leading, spacing: 6) {
                Text(model.teamName.isEmpty ? NSLocalizedString("Not signed in", comment: "") : model.teamName)
                    .font(.headline)
                Text(model.isFree ? NSLocalizedString("Free account: 10 App IDs per 7 days", comment: "") : NSLocalizedString("Paid account: no weekly limit", comment: ""))
                    .font(.caption)
                    .foregroundColor(.secondary)
                if model.isFree, let next = model.nextFree {
                    Text(String(format: NSLocalizedString("Next slot frees %@", comment: ""), next.formatted(.relative(presentation: .named))))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(tint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassCard(cornerRadius: 24, tint: tint)
    }

    private var listCard: some View {
        ToolSection(NSLocalizedString("Registered App IDs", comment: ""), icon: "number.square.fill") {
            if model.rows.isEmpty {
                Text(NSLocalizedString("No App IDs yet. Pull the refresh button to sync.", comment: ""))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            ForEach(model.rows) { row in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name).font(.subheadline.weight(.semibold))
                        Text(row.bundleID).font(.caption.monospaced()).foregroundColor(.secondary).lineLimit(1).truncationMode(.middle)
                        Text(row.usedBy.map { String(format: NSLocalizedString("Used by %@", comment: ""), $0) } ?? NSLocalizedString("Not used by an installed app", comment: ""))
                            .font(.caption2)
                            .foregroundColor(row.usedBy == nil ? .orange : .secondary)
                    }
                    Spacer(minLength: 6)
                    expiryBadge(row.expires)
                }
                .padding(.vertical, 4)
                Divider().opacity(0.4)
            }
        }
    }

    private func expiryBadge(_ date: Date?) -> some View {
        let text: String
        let color: Color
        if let date {
            if date <= Date() {
                text = NSLocalizedString("Expired", comment: "")
                color = .secondary
            } else {
                text = date.formatted(.relative(presentation: .numeric))
                color = date.timeIntervalSinceNow < 86_400 ? .orange : .green
            }
        } else {
            text = NSLocalizedString("No expiry", comment: "")
            color = .secondary
        }
        return Text(text)
            .font(.caption2.weight(.bold))
            .foregroundColor(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.15), in: Capsule())
    }

    private var optionsCard: some View {
        ToolSection(NSLocalizedString("Save App IDs", comment: ""), icon: "leaf.fill") {
            Toggle(isOn: $model.fallbackToMainProfile) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("Fall back to main profile", comment: ""))
                    Text(NSLocalizedString("If the App ID limit is hit while refreshing, sign extensions with the app's own profile instead of failing.", comment: ""))
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            .tint(.sideStorePrimary)

            HStack {
                Text(NSLocalizedString("App extensions", comment: ""))
                Spacer()
                Picker("", selection: $model.extensionPolicy) {
                    ForEach(AppExtensionCustomization.allCases) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.menu)
            }
            Text(NSLocalizedString("Remove All or Use Main Profile means apps with extensions only use one App ID.", comment: ""))
                .font(.caption2).foregroundColor(.secondary)

            Toggle(isOn: $model.smartRefresh) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NSLocalizedString("Smart refresh on open", comment: ""))
                    Text(NSLocalizedString("Refresh apps that are close to expiring whenever you open SideStore.", comment: ""))
                        .font(.caption2).foregroundColor(.secondary)
                }
            }
            .tint(.sideStorePrimary)
            if model.smartRefresh {
                Stepper(String(format: NSLocalizedString("When under %d day(s) left", comment: ""), model.smartRefreshDays),
                        value: $model.smartRefreshDays, in: 1...6)
            }
        }
    }

    private var explainer: some View {
        ToolSection(NSLocalizedString("Why can't I refresh?", comment: ""), icon: "questionmark.circle.fill") {
            Text(NSLocalizedString("Refreshing reuses an app's existing App ID, so it only needs a new one when that App ID has expired or when the app's bundle ID doesn't match it. Free accounts can register 10 App IDs per 7 days, and every extension counts. Apple enforces this on its servers, so no app can skip it.\n\nSideStore now matches apps to App IDs you already have (older versions could pick a different bundle ID than the one the app was installed with and ask for a new App ID). With the fallback above on, extensions use the app's own profile when you're out of App IDs, so a refresh needs at most one App ID. If an app's own App ID has expired and you have none free, wait for the next slot shown above.", comment: ""))
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }
}
#endif

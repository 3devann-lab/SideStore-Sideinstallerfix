//
//  HomeView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import CoreData
import Minimuxer
import MinimuxerCommon
import SideSign

enum StatusLevel {
    case good, warning, bad, unknown

    var color: Color {
        switch self {
        case .good: return .green
        case .warning: return .orange
        case .bad: return .red
        case .unknown: return .secondary
        }
    }

    var symbol: String {
        switch self {
        case .good: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .bad: return "xmark.octagon.fill"
        case .unknown: return "questionmark.circle"
        }
    }
}

struct StatusItem: Identifiable {
    enum Action { case healthCheck, settings, myApps, appIDs, none }

    let id: String
    let icon: String
    let title: String
    let value: String
    let detail: String?
    let level: StatusLevel
    let action: Action
}

@MainActor
final class HomeStatusModel: ObservableObject {
    @Published var items: [StatusItem] = []
    @Published var readyTitle = NSLocalizedString("Checking…", comment: "")
    @Published var readyDetail = ""
    @Published var readyLevel: StatusLevel = .unknown
    @Published var isChecking = false
    @Published var lastChecked: Date?
    @Published var tunnelOff = false
    @Published var onWiFi = true
    @Published var apps: [InstalledApp] = []

    private struct ConnectionSnapshot: Sendable {
        let tunnelUp: Bool
        let reachable: Bool
        let ready: Bool
        let readyError: String?
        let result: Result<Bool, MinimuxerError>
    }

    func refresh() async {
        guard !isChecking else { return }
        isChecking = true
        defer {
            isChecking = false
            lastChecked = Date()
        }

        let localItems = makeLocalItems()
        items = [connectionPlaceholder()] + localItems

        let targetIp = ConnectionConfig.shared.tunnelPeerIp ?? AppConstants.Connection.defaultOverrideIP
        let snapshot = await Task.detached(priority: .userInitiated) { () -> ConnectionSnapshot in
            let tunnelUp = minimuxer.network.activeInterfaces.contains {
                $0.name.lowercased().hasPrefix("utun") && $0.ip.hasPrefix("10.7.")
            }
            let reachable = !targetIp.isEmpty && minimuxer.core.testDeviceConnection(ifaddr: targetIp, timeout: 300)
            let result = await minimuxer.core.isReady(withDDIMountCheck: false)
            switch result {
            case .success:
                return ConnectionSnapshot(tunnelUp: tunnelUp, reachable: reachable, ready: true, readyError: nil, result: result)
            case .failure(let error):
                return ConnectionSnapshot(tunnelUp: tunnelUp, reachable: reachable, ready: false, readyError: error.localizedDescription, result: result)
            }
        }.value
        PairingRepair.shared.record(snapshot.result)
        onWiFi = snapshot.ready || minimuxer.network.isWifiSatisfied

        items = [connectionItem(snapshot)] + makeLocalItems()
        tunnelOff = ConnectionConfig.shared.useLocalVPN && !snapshot.tunnelUp && !snapshot.reachable

        let problems = items.filter { $0.level == .bad }
        if snapshot.ready && problems.isEmpty {
            readyLevel = .good
            readyTitle = NSLocalizedString("Ready to install", comment: "")
            readyDetail = NSLocalizedString("Everything SideStore needs is working.", comment: "")
        } else if let first = problems.first {
            readyLevel = .bad
            readyTitle = NSLocalizedString("Needs attention", comment: "")
            readyDetail = first.detail ?? first.value
        } else {
            readyLevel = .warning
            readyTitle = NSLocalizedString("Almost ready", comment: "")
            readyDetail = snapshot.readyError ?? NSLocalizedString("Check the items below.", comment: "")
        }
    }

    private func connectionPlaceholder() -> StatusItem {
        StatusItem(id: "tunnel", icon: "network.badge.shield.half.filled",
                   title: NSLocalizedString("WireGuard Tunnel", comment: ""),
                   value: NSLocalizedString("Checking…", comment: ""), detail: nil,
                   level: .unknown, action: .healthCheck)
    }

    private func connectionItem(_ snapshot: ConnectionSnapshot) -> StatusItem {
        let value: String
        let detail: String?
        let level: StatusLevel
        if snapshot.reachable {
            value = NSLocalizedString("Connected", comment: "")
            detail = nil
            level = .good
        } else if snapshot.tunnelUp {
            value = NSLocalizedString("No answer", comment: "")
            detail = NSLocalizedString("WireGuard is on but SideStore's server didn't answer. Close other apps using port 51820 and reopen SideStore.", comment: "")
            level = .bad
        } else {
            value = NSLocalizedString("Off", comment: "")
            detail = NSLocalizedString("Turn on the SideStore tunnel in the WireGuard app.", comment: "")
            level = .bad
        }
        return StatusItem(id: "tunnel", icon: "network.badge.shield.half.filled",
                          title: NSLocalizedString("WireGuard Tunnel", comment: ""),
                          value: value, detail: detail, level: level, action: .healthCheck)
    }

    private func makeLocalItems() -> [StatusItem] {
        var result: [StatusItem] = []

        let hasPairing = PairingFileManager.shared.hasPairingFile()
        let protocolName: String
        switch PairingFileManager.shared.persistedActiveProtocol ?? PairingFileManager.shared.preferredProtocol {
        case .some(.rppairing): protocolName = NSLocalizedString("RPPairing", comment: "")
        case .some: protocolName = NSLocalizedString("Lockdown", comment: "")
        case .none: protocolName = NSLocalizedString("Imported", comment: "")
        }
        result.append(StatusItem(id: "pairing", icon: "doc.badge.gearshape",
                                 title: NSLocalizedString("Pairing File", comment: ""),
                                 value: hasPairing ? protocolName : NSLocalizedString("Missing", comment: ""),
                                 detail: hasPairing ? nil : NSLocalizedString("Import a pairing file in Settings.", comment: ""),
                                 level: hasPairing ? .good : .bad, action: .settings))

        let anisetteValue: String
        if UserDefaults.standard.useOnDeviceAnisette {
            anisetteValue = NSLocalizedString("On-device", comment: "")
        } else {
            anisetteValue = URL(string: UserDefaults.standard.menuAnisetteURL)?.host ?? NSLocalizedString("Not set", comment: "")
        }
        result.append(StatusItem(id: "anisette", icon: "server.rack",
                                 title: NSLocalizedString("Anisette Server", comment: ""),
                                 value: anisetteValue, detail: nil, level: .good, action: .settings))

        let context = DatabaseManager.shared.viewContext
        let team = DatabaseManager.shared.activeTeam(in: context)
        if let appleID = AuthManager.shared.currentAppleID, AuthManager.shared.isAuthenticated {
            let teamName = team?.name
            result.append(StatusItem(id: "account", icon: "person.crop.circle.badge.checkmark",
                                     title: NSLocalizedString("Apple ID", comment: ""),
                                     value: appleID, detail: teamName, level: .good, action: .settings))
        } else {
            result.append(StatusItem(id: "account", icon: "person.crop.circle.badge.exclamationmark",
                                     title: NSLocalizedString("Apple ID", comment: ""),
                                     value: NSLocalizedString("Signed out", comment: ""),
                                     detail: NSLocalizedString("Sign in from Settings to install apps.", comment: ""),
                                     level: .bad, action: .settings))
        }

        let activeApps = InstalledApp.fetch(InstalledApp.activeAppsFetchRequest(), in: context)
        apps = activeApps.sorted { $0.expirationDate < $1.expirationDate }
        if let limit = UserDefaults.standard.activeAppsLimit {
            let used = activeApps.count
            let level: StatusLevel = used >= limit ? .warning : .good
            result.append(StatusItem(id: "slots", icon: "square.stack.3d.up",
                                     title: NSLocalizedString("Active App Slots", comment: ""),
                                     value: String(format: NSLocalizedString("%d of %d used", comment: ""), used, limit),
                                     detail: nil, level: level, action: .myApps))
        } else {
            result.append(StatusItem(id: "slots", icon: "square.stack.3d.up",
                                     title: NSLocalizedString("Active Apps", comment: ""),
                                     value: String(format: NSLocalizedString("%d active", comment: ""), activeApps.count),
                                     detail: nil, level: .good, action: .myApps))
        }

        if let team, team.type == .free {
            let now = Date()
            let usedIDs = team.appIDs.filter { ($0.expirationDate ?? .distantPast) > now }.count
            let level: StatusLevel = usedIDs >= 10 ? .bad : (usedIDs >= 8 ? .warning : .good)
            result.append(StatusItem(id: "appids", icon: "number.square",
                                     title: NSLocalizedString("App IDs This Week", comment: ""),
                                     value: String(format: NSLocalizedString("%d of 10 used", comment: ""), usedIDs),
                                     detail: usedIDs >= 10 ? NSLocalizedString("Wait for an App ID to expire before installing a new app.", comment: "") : nil,
                                     level: level, action: .appIDs))
        }

        if let next = activeApps.map({ $0.expirationDate }).min() {
            let remaining = next.timeIntervalSinceNow
            let level: StatusLevel = remaining <= 0 ? .bad : (remaining < 2 * 24 * 60 * 60 ? .warning : .good)
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .full
            let value = remaining <= 0 ? NSLocalizedString("Expired", comment: "") : formatter.localizedString(for: next, relativeTo: Date())
            result.append(StatusItem(id: "expiry", icon: "clock.arrow.circlepath",
                                     title: NSLocalizedString("Next Expiry", comment: ""),
                                     value: value, detail: level == .good ? nil : NSLocalizedString("Refresh your apps in My Apps.", comment: ""),
                                     level: level, action: .myApps))
        }

        return result
    }
}

struct HomeView: View {
    @StateObject private var model = HomeStatusModel()
    @ObservedObject private var repair = PairingRepair.shared
    @ObservedObject private var theme = ThemeStyle.shared
    @State private var pulse = false

    var onOpenSources: () -> Void = {}
    var onOpenNews: () -> Void = {}
    var onOpenHealthCheck: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onOpenMyApps: () -> Void = {}
    var onOpenAppIDs: () -> Void = {}
    var onOpenTools: () -> Void = {}
    var onOpenTroubleshooter: () -> Void = {}

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 14)]

    init(onOpenSources: @escaping () -> Void = {},
         onOpenNews: @escaping () -> Void = {},
         onOpenHealthCheck: @escaping () -> Void = {},
         onOpenSettings: @escaping () -> Void = {},
         onOpenMyApps: @escaping () -> Void = {},
         onOpenAppIDs: @escaping () -> Void = {},
         onOpenTools: @escaping () -> Void = {},
         onOpenTroubleshooter: @escaping () -> Void = {}) {
        self.onOpenSources = onOpenSources
        self.onOpenNews = onOpenNews
        self.onOpenHealthCheck = onOpenHealthCheck
        self.onOpenSettings = onOpenSettings
        self.onOpenMyApps = onOpenMyApps
        self.onOpenAppIDs = onOpenAppIDs
        self.onOpenTools = onOpenTools
        self.onOpenTroubleshooter = onOpenTroubleshooter
    }

    var body: some View {
        ZStack {
            SideStoreBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroCard

                    if model.tunnelOff {
                        wireGuardBanner
                    }

                    if repair.needsRepair {
                        repairBanner
                    }

                    if !model.onWiFi {
                        cellularBanner
                    }

                    quickCards

                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(model.items) { item in
                            SwiftUI.Button { open(item.action) } label: { tile(item) }
                                .buttonStyle(.plain)
                        }
                    }

                    Text(NSLocalizedString("Explore", comment: ""))
                        .font(.title3.weight(.bold))
                        .padding(.top, 4)

                    VStack(spacing: 12) {
                        linkRow(icon: "books.vertical.fill", title: NSLocalizedString("Sources", comment: ""),
                                subtitle: NSLocalizedString("Add and manage app sources", comment: ""), action: onOpenSources)
                        linkRow(icon: "newspaper.fill", title: NSLocalizedString("News", comment: ""),
                                subtitle: NSLocalizedString("Updates from your sources", comment: ""), action: onOpenNews)
                        linkRow(icon: "stethoscope", title: NSLocalizedString("Health Check", comment: ""),
                                subtitle: NSLocalizedString("Test every connection step", comment: ""), action: onOpenHealthCheck)
                    }
                }
                .padding(20)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
            .refreshable { await model.refresh() }
        }
        .task { await model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refresh() }
        }
    }

    private var soonest: InstalledApp? { model.apps.first }

    private var orbColor: Color {
        if model.readyLevel == .bad { return .red }
        guard let app = soonest else { return model.readyLevel == .unknown ? .sideStorePrimary : model.readyLevel.color }
        let days = app.expirationDate.timeIntervalSinceNow / 86_400
        if days <= 1 { return .red }
        if days <= 2 { return .orange }
        return model.readyLevel == .warning ? .orange : .sideStorePrimary
    }

    private var orbFraction: Double {
        guard let app = soonest else { return 1 }
        let total = max(app.expirationDate.timeIntervalSince(app.refreshedDate), 1)
        return min(max(app.expirationDate.timeIntervalSinceNow / total, 0), 1)
    }

    private var heroCard: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [orbColor.opacity(0.55), orbColor.opacity(0)],
                                         center: .center, startRadius: 20, endRadius: 130))
                    .frame(width: 250, height: 250)
                    .scaleEffect(pulse ? 1.05 : 0.92)
                    .opacity(pulse ? 1 : 0.7)
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 14)
                    .frame(width: 176, height: 176)
                Circle()
                    .trim(from: 0, to: orbFraction)
                    .stroke(AngularGradient(colors: [orbColor.opacity(0.5), orbColor], center: .center),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 176, height: 176)
                    .shadow(color: orbColor.opacity(0.6), radius: 10)
                    .animation(.spring(response: 0.8, dampingFraction: 0.8), value: orbFraction)
                VStack(spacing: 0) {
                    if model.isChecking && model.readyLevel == .unknown {
                        ProgressView()
                    } else if let app = soonest {
                        let days = max(0, Int(ceil(app.expirationDate.timeIntervalSinceNow / 86_400)))
                        Text("\(days)")
                            .font(.system(size: 54, weight: .heavy, design: .rounded))
                            .foregroundColor(.primary)
                        Text(days == 1 ? NSLocalizedString("day left", comment: "") : NSLocalizedString("days left", comment: ""))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.secondary)
                        Text(app.name)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .frame(maxWidth: 120)
                    } else {
                        Image(systemName: model.readyLevel.symbol)
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundColor(orbColor)
                    }
                }
            }
            .frame(height: 230)
            .accessibilityElement(children: .combine)

            VStack(spacing: 4) {
                Text(model.readyTitle)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                Text(model.readyDetail)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let date = model.lastChecked {
                    Text(String(format: NSLocalizedString("Checked %@", comment: ""), date.formatted(date: .omitted, time: .shortened)))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            HStack(spacing: 10) {
                SwiftUI.Button {
                    SmartRefresh.forceNext = true
                    Task { @MainActor in await SmartRefresh.runIfNeeded() }
                } label: {
                    Label(NSLocalizedString("Refresh All", comment: ""), systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true, tint: orbColor)
                .disabled(model.apps.isEmpty)

                SwiftUI.Button {
                    Task { await model.refresh() }
                } label: {
                    Label(NSLocalizedString("Recheck", comment: ""), systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .glassButton()
                .disabled(model.isChecking)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 32, tint: model.readyLevel == .unknown ? nil : orbColor)
        .animation(.easeInOut, value: model.readyTitle)
        .onAppear {
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { pulse = true }
        }
    }

    private var quickCards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                if !model.apps.isEmpty {
                    expiringCard
                }
                quickCard(icon: "sparkles", title: String(format: NSLocalizedString("Wrapped %@", comment: ""), String(SideloadStats.currentYear)),
                          subtitle: SideloadWrappedPresenter.isWrappedSeason
                            ? NSLocalizedString("Your year is ready", comment: "")
                            : NSLocalizedString("Your year so far", comment: ""),
                          colors: [Color(red: 0.45, green: 0.2, blue: 0.95), .pink]) {
                    SideloadWrappedPresenter.present(from: UIGlass.topViewController())
                }
                quickCard(icon: "bolt.fill", title: NSLocalizedString("JIT", comment: ""),
                          subtitle: NSLocalizedString("Launch an app with JIT", comment: ""), colors: [.yellow, .orange]) {
                    ToolsPresenter.present(JITToolView(), from: UIGlass.topViewController())
                }
                quickCard(icon: "curlybraces", title: NSLocalizedString("Scripts", comment: ""),
                          subtitle: String(format: NSLocalizedString("%d scripts", comment: ""), ScriptStore.shared.scripts.count),
                          colors: [.indigo, .purple]) {
                    ToolsPresenter.present(ScriptsView(), from: UIGlass.topViewController())
                }
                quickCard(icon: "paintpalette.fill", title: NSLocalizedString("Themes", comment: ""),
                          subtitle: theme.current?.name ?? NSLocalizedString("Custom", comment: ""), colors: [.pink, .orange]) {
                    ToolsPresenter.present(ThemeGalleryView(), from: UIGlass.topViewController())
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 4)
        }
    }

    private var expiringCard: some View {
        SwiftUI.Button(action: onOpenMyApps) {
            VStack(alignment: .leading, spacing: 12) {
                Text(NSLocalizedString("Up next", comment: ""))
                    .font(.headline)
                HStack(spacing: 12) {
                    ForEach(model.apps.prefix(4), id: \.objectID) { app in
                        VStack(spacing: 6) {
                            ZStack {
                                ExpiryRing(refreshed: app.refreshedDate, expires: app.expirationDate, lineWidth: 3)
                                    .frame(width: 54, height: 54)
                                InstalledAppIcon(app: app, size: 42)
                            }
                            Text(shortDays(app.expirationDate))
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .padding(16)
            .frame(height: 140, alignment: .topLeading)
            .glassCard(cornerRadius: 24)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func shortDays(_ date: Date) -> String {
        let days = Int(ceil(date.timeIntervalSinceNow / 86_400))
        if days <= 0 { return NSLocalizedString("Expired", comment: "") }
        return String(format: NSLocalizedString("%dd", comment: ""), days)
    }

    private func quickCard(icon: String, title: String, subtitle: String, colors: [Color], action: @escaping () -> Void) -> some View {
        SwiftUI.Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                Text(title).font(.headline).foregroundColor(.white).lineLimit(1)
                Text(subtitle).font(.caption).foregroundColor(.white.opacity(0.85)).lineLimit(2)
            }
            .padding(16)
            .frame(width: 150, height: 140, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var repairBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(NSLocalizedString("Your pairing file stopped working", comment: ""), systemImage: "link.badge.plus")
                .font(.headline)
                .foregroundColor(.red)
            Text(NSLocalizedString("This usually happens after an iOS update or after resetting settings. Pair again from Settings and SideStore swaps in the new file for you.", comment: ""))
                .font(.subheadline)
                .foregroundColor(.secondary)
            if let reason = repair.reason {
                Text(reason)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: 10) {
                SwiftUI.Button {
                    ToolsPresenter.present(SelfPairView(), from: UIGlass.topViewController())
                } label: {
                    Label(NSLocalizedString("Pair Again", comment: ""), systemImage: "lock.iphone").frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true, tint: .red)
                SwiftUI.Button {
                    ToolsPresenter.present(PairingFileManagementView(), from: UIGlass.topViewController())
                } label: {
                    Label(NSLocalizedString("Import File", comment: ""), systemImage: "doc.badge.plus").frame(maxWidth: .infinity)
                }
                .glassButton()
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22, tint: .red)
    }

    private var cellularBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(NSLocalizedString("You're on mobile data", comment: ""), systemImage: "antenna.radiowaves.left.and.right")
                .font(.headline)
                .foregroundColor(.orange)
            Text(NSLocalizedString("iOS only lets SideStore reach this iPhone over Wi-Fi. Join any Wi-Fi or a friend's Personal Hotspot to install or refresh. If a refresh fails now, SideStore retries it the next time you open it on Wi-Fi.", comment: ""))
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22, tint: .orange)
    }

    private var wireGuardBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(NSLocalizedString("WireGuard tunnel is off", comment: ""), systemImage: "exclamationmark.shield.fill")
                .font(.headline)
                .foregroundColor(.orange)
            Text(NSLocalizedString("SideStore needs the SideStore tunnel on in WireGuard to install and refresh apps.", comment: ""))
                .font(.subheadline)
                .foregroundColor(.secondary)
            HStack(spacing: 10) {
                SwiftUI.Button {
                    Task { @MainActor in
                        if let url = URL(string: "wireguard://"), await UIApplication.shared.open(url) { return }
                        if let url = URL(string: "https://apps.apple.com/app/wireguard/id1441195209") { await UIApplication.shared.open(url) }
                    }
                } label: {
                    Label(NSLocalizedString("Open WireGuard", comment: ""), systemImage: "arrow.up.forward.app").frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true, tint: .orange)
                SwiftUI.Button(action: onOpenTroubleshooter) {
                    Label(NSLocalizedString("Help", comment: ""), systemImage: "stethoscope").frame(maxWidth: .infinity)
                }
                .glassButton()
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22, tint: .orange)
    }

    private func tile(_ item: StatusItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: item.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.sideStorePrimary)
                Spacer()
                Image(systemName: item.level.symbol)
                    .foregroundColor(item.level.color)
            }
            Text(item.title)
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            Text(item.value)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let detail = item.detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundColor(item.level == .good ? .secondary : item.level.color)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .glassCard(cornerRadius: 20)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func linkRow(icon: String, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        SwiftUI.Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(Color.sideStorePrimary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(subtitle).font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(.secondary)
            }
            .padding(14)
            .glassCard(cornerRadius: 18)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func open(_ action: StatusItem.Action) {
        switch action {
        case .healthCheck: onOpenHealthCheck()
        case .settings: onOpenSettings()
        case .myApps: onOpenMyApps()
        case .appIDs: onOpenAppIDs()
        case .none: break
        }
    }
}
#endif

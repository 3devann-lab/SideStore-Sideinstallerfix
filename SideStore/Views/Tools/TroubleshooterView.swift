//
//  TroubleshooterView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import Minimuxer

enum CheckState: Equatable {
    case waiting, running, passed, warning, failed
}

enum CheckFix: Equatable {
    case none, openWireGuard, restartProxy, pairThisPhone, restartConnection, signIn, mountDDI, refreshNow
}

struct TroubleshootCheck: Identifiable, Equatable {
    let id: Int
    let title: String
    var state: CheckState = .waiting
    var detail = ""
    var fix: CheckFix = .none
}

@MainActor
final class TroubleshooterModel: ObservableObject {
    @Published var checks: [TroubleshootCheck] = [
        TroubleshootCheck(id: 0, title: NSLocalizedString("WireGuard tunnel", comment: "")),
        TroubleshootCheck(id: 1, title: NSLocalizedString("Device answers through the tunnel", comment: "")),
        TroubleshootCheck(id: 2, title: NSLocalizedString("Pairing file", comment: "")),
        TroubleshootCheck(id: 3, title: NSLocalizedString("Device connection", comment: "")),
        TroubleshootCheck(id: 4, title: NSLocalizedString("Apple ID", comment: "")),
        TroubleshootCheck(id: 5, title: NSLocalizedString("Signing certificate", comment: "")),
        TroubleshootCheck(id: 6, title: NSLocalizedString("App IDs", comment: "")),
        TroubleshootCheck(id: 7, title: NSLocalizedString("App expiry", comment: "")),
        TroubleshootCheck(id: 8, title: NSLocalizedString("Developer Disk Image (JIT, location)", comment: ""))
    ]
    @Published var isRunning = false
    @Published var isFixing = false
    @Published var fixMessage: String?

    var summary: (String, Color) {
        if isRunning { return (NSLocalizedString("Checking…", comment: ""), .secondary) }
        if let failed = checks.first(where: { $0.state == .failed }) {
            return (String(format: NSLocalizedString("Fix “%@” first.", comment: ""), failed.title), .red)
        }
        if checks.contains(where: { $0.state == .warning }) { return (NSLocalizedString("Working, with a few warnings.", comment: ""), .orange) }
        if checks.allSatisfy({ $0.state == .passed }) { return (NSLocalizedString("Everything looks good.", comment: ""), .green) }
        return (NSLocalizedString("Tap Run Checks to start.", comment: ""), .secondary)
    }

    private func update(_ id: Int, _ state: CheckState, _ detail: String, fix: CheckFix = .none) {
        checks[id].state = state
        checks[id].detail = detail
        checks[id].fix = fix
    }

    private func begin(_ id: Int) async {
        checks[id].state = .running
        try? await Task.sleep(nanoseconds: 150_000_000)
    }

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        for index in checks.indices {
            checks[index].state = .waiting
            checks[index].detail = ""
            checks[index].fix = .none
        }

        await begin(0)
        let config = ConnectionConfig.shared
        let usesVPN = config.useLocalVPN
        let tunnelUp = await Task.detached { minimuxer.network.activeInterfaces.contains { $0.name.lowercased().hasPrefix("utun") } }.value
        if !usesVPN {
            update(0, .passed, NSLocalizedString("Remote server mode, no tunnel needed.", comment: ""))
        } else if tunnelUp {
            update(0, .passed, NSLocalizedString("A VPN tunnel is on.", comment: ""))
        } else {
            update(0, .failed, NSLocalizedString("No tunnel. Open WireGuard and turn on the SideStore tunnel.", comment: ""), fix: .openWireGuard)
        }

        await begin(1)
        let target = config.overrideTunnelPeerIp.isEmpty ? (config.tunnelPeerIp ?? "") : config.overrideTunnelPeerIp
        let peer = usesVPN ? target : config.remoteServerIp
        let reachable = await Task.detached { !peer.isEmpty && minimuxer.core.testDeviceConnection(ifaddr: peer, timeout: 500) }.value
        if reachable {
            update(1, .passed, String(format: NSLocalizedString("%@ answered.", comment: ""), peer))
        } else {
            update(1, .failed, NSLocalizedString("No answer. Restart the loopback server, then turn the WireGuard tunnel off and on.", comment: ""), fix: .restartProxy)
        }

        await begin(2)
        if PairingFileManager.shared.hasPairingFile() {
            update(2, .passed, String(format: NSLocalizedString("Using %@ pairing.", comment: ""), "\(PairingFileManager.shared.activeProtocol)"))
        } else {
            update(2, .failed, NSLocalizedString("No pairing file. Pair this iPhone or import one.", comment: ""), fix: .pairThisPhone)
        }

        await begin(3)
        switch await isMinimuxerReady() {
        case .success:
            update(3, .passed, NSLocalizedString("SideStore can talk to your device.", comment: ""))
        case .failure(let error):
            update(3, .failed, error.asOperationError.localizedDescription, fix: .restartConnection)
        }

        await begin(4)
        if AuthManager.shared.isAuthenticated, let appleID = AuthManager.shared.currentAppleID {
            update(4, .passed, appleID)
        } else {
            update(4, .failed, NSLocalizedString("Not signed in.", comment: ""), fix: .signIn)
        }

        await begin(5)
        if CertificateManager.shared.activeCertificate != nil {
            update(5, .passed, NSLocalizedString("A signing certificate is ready.", comment: ""))
        } else {
            update(5, .warning, NSLocalizedString("No signing certificate yet. One is made when you sign in or install.", comment: ""), fix: .signIn)
        }

        await begin(6)
        let context = DatabaseManager.shared.viewContext
        if DatabaseManager.shared.isStarted, let team = DatabaseManager.shared.activeTeam(in: context), team.type == .free {
            let used = team.appIDs.filter { ($0.expirationDate ?? .distantPast) > Date() }.count
            let limit = Team.maximumFreeAppIDs
            if used >= limit {
                let next = team.appIDs.compactMap(\.expirationDate).filter { $0 > Date() }.min()
                let when = next.map { $0.formatted(.relative(presentation: .named)) } ?? ""
                update(6, .warning, String(format: NSLocalizedString("All %d App IDs used. Refreshing apps still works if their App IDs exist. Next slot frees %@.", comment: ""), limit, when))
            } else {
                update(6, .passed, String(format: NSLocalizedString("%d of %d used.", comment: ""), used, limit))
            }
        } else {
            update(6, .passed, NSLocalizedString("No weekly limit on this account.", comment: ""))
        }

        await begin(7)
        if DatabaseManager.shared.isStarted {
            let soon = SmartRefresh.appsNeedingRefresh(in: context)
            let expired = InstalledApp.fetchActiveApps(in: context).filter { $0.expirationDate < Date() }
            if !expired.isEmpty {
                update(7, .failed, String(format: NSLocalizedString("Expired: %@. Refresh them.", comment: ""), expired.map(\.name).joined(separator: ", ")), fix: .refreshNow)
            } else if !soon.isEmpty {
                update(7, .warning, String(format: NSLocalizedString("Expiring soon: %@.", comment: ""), soon.map(\.name).joined(separator: ", ")), fix: .refreshNow)
            } else {
                update(7, .passed, NSLocalizedString("No app expires soon.", comment: ""))
            }
        } else {
            update(7, .warning, NSLocalizedString("Database not ready.", comment: ""))
        }

        await begin(8)
        let mounted = (try? await minimuxer.core.isDDIMounted()) ?? false
        if mounted {
            update(8, .passed, NSLocalizedString("Mounted.", comment: ""))
        } else {
            update(8, .warning, NSLocalizedString("Not mounted. Only needed for JIT and location spoofing.", comment: ""), fix: .mountDDI)
        }
    }

    func apply(_ fix: CheckFix) async {
        isFixing = true
        defer { isFixing = false }
        switch fix {
        case .none, .pairThisPhone, .signIn:
            return
        case .openWireGuard:
            if let url = URL(string: "wireguard://"), await UIApplication.shared.open(url) { return }
            if let url = URL(string: "https://apps.apple.com/app/wireguard/id1441195209") { await UIApplication.shared.open(url) }
            return
        case .restartProxy:
            do {
                try await startEMProxy()
                fixMessage = NSLocalizedString("Loopback server restarted. Turn the WireGuard tunnel off and on, then run the checks again.", comment: "")
            } catch {
                fixMessage = error.localizedDescription
            }
        case .restartConnection:
            guard let content = PairingFileManager.shared.fetchPairingFile() else {
                fixMessage = NSLocalizedString("No pairing file to restart with.", comment: "")
                return
            }
            do {
                try await AppBootManager.shared.startMinimuxer(pairingFile: content)
                fixMessage = NSLocalizedString("Connection restarted.", comment: "")
            } catch {
                fixMessage = error.localizedDescription
            }
        case .mountDDI:
            do {
                try await ensureMinimuxerReady()
                try await minimuxer.core.mountDDI(docsPath: ddiMountPath)
                fixMessage = NSLocalizedString("Developer Disk Image mounted.", comment: "")
            } catch {
                fixMessage = error.localizedDescription
            }
        case .refreshNow:
            UserDefaults.standard.lastSmartRefreshDate = nil
            let enabled = UserDefaults.standard.smartRefreshEnabled
            UserDefaults.standard.smartRefreshEnabled = true
            await SmartRefresh.runIfNeeded()
            UserDefaults.standard.smartRefreshEnabled = enabled
            fixMessage = NSLocalizedString("Refresh started. Progress shows in My Apps.", comment: "")
            return
        }
        await run()
    }
}

struct TroubleshooterView: View {
    @StateObject private var model = TroubleshooterModel()

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("Troubleshooter", comment: "")) {
            let summary = model.summary
            HStack(spacing: 12) {
                Image(systemName: "stethoscope").font(.title2).foregroundColor(summary.1)
                Text(summary.0).font(.headline)
                Spacer()
            }
            .padding(16)
            .glassCard(cornerRadius: 22, tint: summary.1)

            ForEach(model.checks) { check in row(check) }

            SwiftUI.Button { Task { await model.run() } } label: {
                Label(NSLocalizedString("Run Checks", comment: ""), systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true)
            .disabled(model.isRunning || model.isFixing)
        }
        .task { await model.run() }
        .alert(NSLocalizedString("Troubleshooter", comment: ""),
               isPresented: Binding(get: { model.fixMessage != nil }, set: { if !$0 { model.fixMessage = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(model.fixMessage ?? "")
        }
    }

    private func icon(_ state: CheckState) -> (String, Color) {
        switch state {
        case .waiting: return ("circle.dashed", .secondary)
        case .running: return ("arrow.triangle.2.circlepath", .blue)
        case .passed: return ("checkmark.circle.fill", .green)
        case .warning: return ("exclamationmark.triangle.fill", .orange)
        case .failed: return ("xmark.octagon.fill", .red)
        }
    }

    @ViewBuilder
    private func row(_ check: TroubleshootCheck) -> some View {
        let symbol = icon(check.state)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                if check.state == .running {
                    ProgressView().frame(width: 24)
                } else {
                    Image(systemName: symbol.0).font(.title3).foregroundColor(symbol.1).frame(width: 24)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(check.title).font(.subheadline.weight(.semibold))
                    if !check.detail.isEmpty {
                        Text(check.detail).font(.caption).foregroundColor(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            fixButton(check)
        }
        .padding(14)
        .glassCard(cornerRadius: 18, tint: check.state == .failed ? .red : nil)
    }

    @ViewBuilder
    private func fixButton(_ check: TroubleshootCheck) -> some View {
        switch check.fix {
        case .none:
            EmptyView()
        case .pairThisPhone:
            NavigationLink(destination: SelfPairView()) { fixLabel(NSLocalizedString("Pair This iPhone", comment: "")) }
                .buttonStyle(.plain)
        case .signIn:
            Text(NSLocalizedString("Sign in from the Settings tab.", comment: ""))
                .font(.caption.weight(.semibold))
                .foregroundColor(.sideStorePrimary)
                .padding(.leading, 36)
        default:
            SwiftUI.Button { Task { await model.apply(check.fix) } } label: { fixLabel(title(for: check.fix)) }
                .buttonStyle(.plain)
                .disabled(model.isFixing)
        }
    }

    private func title(for fix: CheckFix) -> String {
        switch fix {
        case .openWireGuard: return NSLocalizedString("Open WireGuard", comment: "")
        case .restartProxy: return NSLocalizedString("Restart Loopback Server", comment: "")
        case .restartConnection: return NSLocalizedString("Restart Connection", comment: "")
        case .mountDDI: return NSLocalizedString("Mount Now", comment: "")
        case .refreshNow: return NSLocalizedString("Refresh Now", comment: "")
        default: return ""
        }
    }

    private func fixLabel(_ title: String) -> some View {
        Label(title, systemImage: "wrench.and.screwdriver.fill")
            .font(.caption.weight(.bold))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.sideStorePrimary, in: Capsule())
            .padding(.leading, 36)
    }
}
#endif

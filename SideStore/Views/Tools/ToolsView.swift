//
//  ToolsView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

struct ToolTile: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let destination: AnyView
}

struct ToolsView: View {
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    init() {}

    private var tiles: [ToolTile] {
        [
            ToolTile(id: "themes", title: NSLocalizedString("Themes", comment: ""),
                     subtitle: NSLocalizedString("Colors & backgrounds", comment: ""), icon: "paintpalette.fill", tint: .pink,
                     destination: AnyView(ThemeGalleryView())),
            ToolTile(id: "scripts", title: NSLocalizedString("Scripts", comment: ""),
                     subtitle: NSLocalizedString("Automate SideStore", comment: ""), icon: "curlybraces", tint: .indigo,
                     destination: AnyView(ScriptsView())),
            ToolTile(id: "signer", title: NSLocalizedString("Certificate Signer", comment: ""),
                     subtitle: NSLocalizedString("Your own .p12", comment: ""), icon: "signature", tint: .purple,
                     destination: AnyView(CertificateSignerView())),
            ToolTile(id: "doctor", title: NSLocalizedString("Install Doctor", comment: ""),
                     subtitle: NSLocalizedString("Fix failed installs", comment: ""), icon: "cross.case.fill", tint: .teal,
                     destination: AnyView(InstallDoctorSettingsView())),
            ToolTile(id: "applock", title: NSLocalizedString("App Lock", comment: ""),
                     subtitle: NSLocalizedString("Face ID only", comment: ""), icon: "faceid", tint: .green,
                     destination: AnyView(AppLockSettingsView())),
            ToolTile(id: "live", title: NSLocalizedString("Live Activities", comment: ""),
                     subtitle: NSLocalizedString("Lock Screen & Island", comment: ""), icon: "platter.filled.top.iphone", tint: .blue,
                     destination: AnyView(LiveActivitySettingsView())),
            ToolTile(id: "location", title: NSLocalizedString("Location", comment: ""),
                     subtitle: NSLocalizedString("Spoof GPS", comment: ""), icon: "location.fill", tint: .blue,
                     destination: AnyView(LocationSpoofView())),
            ToolTile(id: "pair", title: NSLocalizedString("Pair iPhone", comment: ""),
                     subtitle: NSLocalizedString("Code in Settings", comment: ""), icon: "lock.iphone", tint: .green,
                     destination: AnyView(SelfPairView())),
            ToolTile(id: "friend", title: NSLocalizedString("Pair a Friend", comment: ""),
                     subtitle: NSLocalizedString("Their iPhone, your code", comment: ""), icon: "iphone.and.arrow.forward", tint: .green,
                     destination: AnyView(FriendPairView())),
            ToolTile(id: "backups", title: NSLocalizedString("Backups", comment: ""),
                     subtitle: NSLocalizedString("Older versions", comment: ""), icon: "clock.arrow.circlepath", tint: .brown,
                     destination: AnyView(BackupsView())),
            ToolTile(id: "reminders", title: NSLocalizedString("Reminders", comment: ""),
                     subtitle: NSLocalizedString("Before apps expire", comment: ""), icon: "bell.badge.fill", tint: .orange,
                     destination: AnyView(RemindersView())),
            ToolTile(id: "appids", title: NSLocalizedString("App IDs", comment: ""),
                     subtitle: NSLocalizedString("Slots & expiry", comment: ""), icon: "number.square.fill", tint: .orange,
                     destination: AnyView(AppIDManagerView())),
            ToolTile(id: "jit", title: NSLocalizedString("JIT", comment: ""),
                     subtitle: NSLocalizedString("Enable for an app", comment: ""), icon: "bolt.fill", tint: .yellow,
                     destination: AnyView(JITToolView())),
            ToolTile(id: "clone", title: NSLocalizedString("Clone App", comment: ""),
                     subtitle: NSLocalizedString("Second copy", comment: ""), icon: "square.on.square.fill", tint: .purple,
                     destination: AnyView(CloneAppView())),
            ToolTile(id: "accounts", title: NSLocalizedString("Apple IDs", comment: ""),
                     subtitle: NSLocalizedString("Switch accounts", comment: ""), icon: "person.2.fill", tint: .pink,
                     destination: AnyView(AccountsView())),
            ToolTile(id: "fix", title: NSLocalizedString("Troubleshooter", comment: ""),
                     subtitle: NSLocalizedString("Find what's wrong", comment: ""), icon: "stethoscope", tint: .red,
                     destination: AnyView(TroubleshooterView())),
            ToolTile(id: "health", title: NSLocalizedString("Health Check", comment: ""),
                     subtitle: NSLocalizedString("Connection details", comment: ""), icon: "waveform.path.ecg", tint: .teal,
                     destination: AnyView(HealthCheckView())),
            ToolTile(id: "pairing", title: NSLocalizedString("Pairing Files", comment: ""),
                     subtitle: NSLocalizedString("Import & manage", comment: ""), icon: "doc.badge.gearshape", tint: .indigo,
                     destination: AnyView(PairingFileManagementView())),
            ToolTile(id: "certs", title: NSLocalizedString("Certificates", comment: ""),
                     subtitle: NSLocalizedString("Signing certs", comment: ""), icon: "checkmark.seal.fill", tint: .mint,
                     destination: AnyView(CertificatesView())),
            ToolTile(id: "files", title: NSLocalizedString("Hex & Files", comment: ""),
                     subtitle: NSLocalizedString("Edit any file", comment: ""), icon: "folder.fill", tint: .cyan,
                     destination: AnyView(FolderView(url: FileOps.documents, title: NSLocalizedString("Files", comment: "")))),
            ToolTile(id: "setup", title: NSLocalizedString("Setup Guide", comment: ""),
                     subtitle: NSLocalizedString("Run setup again", comment: ""), icon: "sparkles", tint: .purple,
                     destination: AnyView(SetupReplayView())),
            ToolTile(id: "wireless", title: NSLocalizedString("Wireless Pair", comment: ""),
                     subtitle: NSLocalizedString("Other devices", comment: ""), icon: "antenna.radiowaves.left.and.right", tint: .gray,
                     destination: AnyView(WirelessPairView()))
        ]
    }

    var body: some View {
        ZStack {
            SideStoreBackground()
            ScrollView {
                wrappedBanner
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(tiles) { tile in
                        NavigationLink(destination: tile.destination) { tileView(tile) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(NSLocalizedString("Tools", comment: ""))
    }

    private var wrappedBanner: some View {
        SwiftUI.Button {
            SideloadWrappedPresenter.present(from: UIGlass.topViewController())
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "sparkles")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 50, height: 50)
                    .background(Circle().fill(Color.white.opacity(0.2)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: NSLocalizedString("Sideload Wrapped %@", comment: ""), String(SideloadStats.currentYear)))
                        .font(.headline)
                        .foregroundColor(.white)
                    Text(SideloadWrappedPresenter.isWrappedSeason
                         ? NSLocalizedString("Your year is ready. Tap to watch.", comment: "")
                         : NSLocalizedString("Your year so far", comment: ""))
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.85))
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill").font(.title).foregroundColor(.white)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.45, green: 0.2, blue: 0.95), .pink],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            )
        }
        .buttonStyle(.plain)
    }

    private func tileView(_ tile: ToolTile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: tile.icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 46, height: 46)
                .background(tile.tint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            Spacer(minLength: 0)
            Text(tile.title)
                .font(.headline)
                .foregroundColor(.primary)
            Text(tile.subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
        .glassCard(cornerRadius: 24, tint: tile.tint)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct ToolSection<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundColor(.sideStorePrimary)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 22)
    }
}

struct ToolScreen<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ZStack {
            SideStoreBackground()
            ScrollView {
                VStack(spacing: 16) { content }
                    .padding(16)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

#if os(iOS)
struct ToolsRootView<Root: View>: View {
    let root: Root
    let onDone: () -> Void

    init(root: Root, onDone: @escaping () -> Void) {
        self.root = root
        self.onDone = onDone
    }

    var body: some View {
        NavigationView {
            root.toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    SwiftUI.Button(NSLocalizedString("Done", comment: ""), action: onDone)
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

enum ToolsPresenter {
    @MainActor
    static func present<Root: View>(_ root: Root, from presenter: UIViewController?) {
        guard let presenter else { return }
        weak var controller: UIViewController?
        let view = ToolsRootView(root: root) { controller?.dismiss(animated: true) }
        let hosting = UIHostingController(rootView: view)
        hosting.modalPresentationStyle = .fullScreen
        controller = hosting
        presenter.present(hosting, animated: true)
    }
}

struct ToolsTabView: View {
    let onOpenSettings: () -> Void

    var body: some View {
        NavigationView {
            ToolsView()
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        SwiftUI.Button(action: onOpenSettings) {
                            Image(systemName: "person.crop.circle.fill")
                        }
                        .accessibilityLabel(Text(NSLocalizedString("Settings", comment: "")))
                    }
                }
        }
        .navigationViewStyle(.stack)
    }
}

struct LiveActivitySettingsView: View {
    @State private var enabled = UserDefaults.standard.liveActivitiesEnabled

    var body: some View {
        ToolScreen(NSLocalizedString("Live Activities", comment: "")) {
            ToolSection(NSLocalizedString("Live Activities", comment: ""), icon: "platter.filled.top.iphone") {
                Toggle(NSLocalizedString("Show progress on the Lock Screen", comment: ""), isOn: $enabled)
                    .onChange(of: enabled) { on in
                        UserDefaults.standard.liveActivitiesEnabled = on
                        if !on { LiveActivityManager.shared.cancel() }
                    }
                Text(NSLocalizedString("Refreshes, installs, JIT launches and pairing codes show up on the Lock Screen and in the Dynamic Island. Needs iOS 16.1 or newer.", comment: ""))
                    .font(.caption).foregroundColor(.secondary)
            }
            ToolSection(NSLocalizedString("Widgets & Controls", comment: ""), icon: "square.grid.2x2.fill") {
                SetupBullet(icon: "clock.badge.exclamationmark", tint: .orange, title: NSLocalizedString("Next Expiry widget", comment: ""),
                            detail: NSLocalizedString("Long-press your Home or Lock Screen, tap Edit, then add SideStore › Next Expiry.", comment: ""))
                SetupBullet(icon: "switch.2", tint: .blue, title: NSLocalizedString("Control Center buttons", comment: ""),
                            detail: NSLocalizedString("On iOS 18 and newer, open Control Center, tap +, and add Refresh Apps, Launch JIT, Stop Location or Scripts.", comment: ""))
            }
        }
    }
}
#endif

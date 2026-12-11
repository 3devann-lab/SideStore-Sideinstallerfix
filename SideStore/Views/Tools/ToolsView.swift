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
#endif

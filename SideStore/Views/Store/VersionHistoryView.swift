//
//  VersionHistoryView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

struct VersionHistoryView: View {
    let app: StoreApp
    let dismiss: () -> Void

    @State private var expanded: Set<String> = []
    @State private var installing: String?

    private var versions: [AppVersion] {
        app.versions.sorted { $0.date > $1.date }
    }

    private var installedVersion: String? { app.installedApp?.version }

    var body: some View {
        NavigationView {
            ZStack {
                SideStoreBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        let list = versions
                        ForEach(list.indices, id: \.self) { index in
                            row(list[index], isFirst: index == 0, isLast: index == list.count - 1)
                        }
                        if list.isEmpty {
                            Text(NSLocalizedString("This source doesn't list any versions.", comment: ""))
                                .foregroundColor(.secondary)
                                .padding()
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 720)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle(NSLocalizedString("Version History", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SwiftUI.Button(NSLocalizedString("Done", comment: ""), action: dismiss)
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func row(_ version: AppVersion, isFirst: Bool, isLast: Bool) -> some View {
        let tint = app.tintColor.map { Color($0) } ?? .sideStorePrimary
        let isInstalled = installedVersion == version.version
        let isOpen = expanded.contains(version.versionID)
        let isBeta = version.channel == .alpha || version.channel == .nightly
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Rectangle().fill(isFirst ? Color.clear : tint.opacity(0.35)).frame(width: 2, height: 14)
                Circle()
                    .fill(isFirst ? tint : Color(UIColor.systemBackground))
                    .overlay(Circle().stroke(tint, lineWidth: 2))
                    .frame(width: 14, height: 14)
                Rectangle().fill(isLast ? Color.clear : tint.opacity(0.35)).frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 14)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(version.localizedVersion).font(.headline)
                    if isFirst { badge(NSLocalizedString("Latest", comment: ""), tint) }
                    if isInstalled { badge(NSLocalizedString("Installed", comment: ""), .green) }
                    if isBeta { badge(version.channel.rawValue.capitalized, .orange) }
                    Spacer(minLength: 4)
                    Text(version.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack(spacing: 10) {
                    Label(ByteCountFormatter.string(fromByteCount: version.size, countStyle: .file), systemImage: "arrow.down.circle")
                    if let minOS = version.minOSVersion {
                        Label("iOS \(minOS.majorVersion).\(minOS.minorVersion)+", systemImage: "iphone")
                    }
                    if !version.isSupported {
                        Label(NSLocalizedString("Not for this iOS", comment: ""), systemImage: "exclamationmark.triangle")
                            .foregroundColor(.orange)
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)

                if let notes = version.localizedDescription, !notes.isEmpty {
                    Text(notes)
                        .font(.callout)
                        .lineLimit(isOpen ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                    SwiftUI.Button(isOpen ? NSLocalizedString("Less", comment: "") : NSLocalizedString("More", comment: "")) {
                        withAnimation {
                            if isOpen { expanded.remove(version.versionID) } else { expanded.insert(version.versionID) }
                        }
                    }
                    .font(.caption.weight(.semibold))
                }

                if !isInstalled && version.isSupported {
                    SwiftUI.Button {
                        install(version, isOlder: !isFirst)
                    } label: {
                        if installing == version.versionID {
                            ProgressView()
                        } else {
                            Label(isFirst ? NSLocalizedString("Install", comment: "") : NSLocalizedString("Install This Version", comment: ""),
                                  systemImage: "square.and.arrow.down")
                        }
                    }
                    .glassButton(prominent: isFirst, tint: tint)
                    .disabled(installing != nil)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 20, tint: isFirst ? tint : nil)
            .padding(.bottom, 14)
        }
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.2)))
            .foregroundColor(color)
    }

    private func install(_ version: AppVersion, isOlder: Bool) {
        let presenter = UIGlass.topViewController()
        let message = isOlder
            ? NSLocalizedString("SideStore will install this older version over the one you have. Your app data stays, but some apps can't open data saved by a newer version.", comment: "")
            : nil
        let alert = UIAlertController(title: String(format: NSLocalizedString("Install %@?", comment: ""), version.localizedVersion),
                                      message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        alert.addAction(UIAlertAction(title: NSLocalizedString("Install", comment: ""), style: .default) { _ in
            installing = version.versionID
            AppManager.shared.install(.app(version), presentingViewController: presenter) { result in
                DispatchQueue.main.async {
                    installing = nil
                    guard let top = UIGlass.topViewController() else { return }
                    switch result {
                    case .success:
                        ToastView(text: String(format: NSLocalizedString("Installed %@", comment: ""), version.localizedVersion), detailText: nil).show(in: top)
                    case .failure(let error):
                        ToastView(error: error, opensLog: true).show(in: top)
                    }
                }
            }
        })
        presenter?.present(alert, animated: true)
    }
}
#endif

//
//  JITStudioView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

extension UserDefaults {
    var jitRemoveMemoryLimit: Bool {
        get { bool(forKey: "jitRemoveMemoryLimit") }
        set { set(newValue, forKey: "jitRemoveMemoryLimit") }
    }
}

struct JITToolView: View {
    var preselectedBundleID: String?

    @State private var apps: [InstalledApp] = []
    @State private var search = ""
    @State private var removeLimit = UserDefaults.standard.jitRemoveMemoryLimit
    @State private var arguments = ""
    @State private var customBundleID = ""
    @State private var busyID: String?
    @State private var lastResult: (ok: Bool, text: String)?
    @State private var history = JITHistory.entries

    init(preselectedBundleID: String? = nil) {
        self.preselectedBundleID = preselectedBundleID
    }

    private var filtered: [InstalledApp] {
        let list = apps.filter { $0.bundleIdentifier != StoreApp.altstoreAppID }
        guard !search.isEmpty else { return list }
        return list.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.resignedBundleIdentifier.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        ToolScreen(NSLocalizedString("JIT", comment: "")) {
            hero
            if let lastResult {
                HStack(spacing: 10) {
                    Image(systemName: lastResult.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(lastResult.ok ? .green : .orange)
                    Text(lastResult.text).font(.callout)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .glassCard(cornerRadius: 18, tint: lastResult.ok ? .green : .orange)
            }

            ToolSection(NSLocalizedString("Options", comment: ""), icon: "slider.horizontal.3") {
                Toggle(NSLocalizedString("Remove memory limit", comment: ""), isOn: $removeLimit)
                    .onChange(of: removeLimit) { UserDefaults.standard.jitRemoveMemoryLimit = $0 }
                Text(NSLocalizedString("Lets big apps like emulators use more RAM before iOS closes them.", comment: ""))
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField(NSLocalizedString("Launch arguments (optional)", comment: ""), text: $arguments)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .font(.system(.callout, design: .monospaced))
            }

            if !history.isEmpty {
                ToolSection(NSLocalizedString("Recent", comment: ""), icon: "clock.fill") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(history) { entry in
                                SwiftUI.Button { launch(bundleID: entry.bundleID, name: entry.name) } label: {
                                    Label(entry.name, systemImage: "bolt.fill")
                                        .font(.callout.weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .background(Capsule().fill(Color.yellow.opacity(0.2)))
                                }
                                .buttonStyle(.plain)
                                .disabled(busyID != nil)
                            }
                        }
                    }
                }
            }

            ToolSection(NSLocalizedString("Your apps", comment: ""), icon: "square.grid.2x2.fill") {
                TextField(NSLocalizedString("Search", comment: ""), text: $search)
                    .textFieldStyle(.roundedBorder)
                ForEach(filtered, id: \.objectID) { app in
                    row(app)
                }
                if filtered.isEmpty {
                    Text(NSLocalizedString("No apps match.", comment: "")).font(.callout).foregroundColor(.secondary)
                }
            }

            ToolSection(NSLocalizedString("Any app", comment: ""), icon: "keyboard") {
                Text(NSLocalizedString("Enter the bundle ID of any app on this iPhone that was signed for development, including ones SideStore didn't install.", comment: ""))
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack {
                    TextField("com.example.app", text: $customBundleID)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .textFieldStyle(.roundedBorder)
                    SwiftUI.Button(NSLocalizedString("Launch", comment: "")) {
                        let id = customBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                        launch(bundleID: id, name: id)
                    }
                    .glassButton(prominent: true, tint: .yellow)
                    .disabled(customBundleID.isEmpty || busyID != nil)
                }
            }

            ToolSection(NSLocalizedString("Good to know", comment: ""), icon: "info.circle.fill") {
                SetupBullet(icon: "network", tint: .blue, title: NSLocalizedString("Tunnel on", comment: ""),
                            detail: NSLocalizedString("Keep the SideStore tunnel in WireGuard connected. The developer disk image is mounted for you.", comment: ""))
                SetupBullet(icon: "bolt.circle.fill", tint: .yellow, title: NSLocalizedString("No need to open the app first", comment: ""),
                            detail: NSLocalizedString("SideStore starts the app paused, attaches the debugger, then lets it run with JIT.", comment: ""))
                SetupBullet(icon: "cpu", tint: .orange, title: NSLocalizedString("Newer chips on iOS 26", comment: ""),
                            detail: NSLocalizedString("Some apps on A15 and newer chips with iOS 26 need a debugger that stays attached (StikDebug-style scripts). SideStore doesn't include those yet, so those apps may still crash.", comment: ""))
            }
        }
        .onAppear {
            apps = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext).sorted { $0.name < $1.name }
            history = JITHistory.entries
            if let preselectedBundleID, busyID == nil,
               let app = apps.first(where: { $0.resignedBundleIdentifier == preselectedBundleID || $0.bundleIdentifier == preselectedBundleID }) {
                launch(bundleID: app.resignedBundleIdentifier, name: app.name)
            }
        }
    }

    private var hero: some View {
        HStack(spacing: 16) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 30, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 64, height: 64)
                .background(Circle().fill(LinearGradient(colors: [.yellow, .orange], startPoint: .top, endPoint: .bottom)))
            VStack(alignment: .leading, spacing: 4) {
                Text(NSLocalizedString("Launch with JIT", comment: "")).font(.title3.weight(.bold))
                Text(NSLocalizedString("Built in. No computer, no second app.", comment: ""))
                    .font(.callout)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassCard(cornerRadius: 24, tint: .yellow)
    }

    private func row(_ app: InstalledApp) -> some View {
        HStack(spacing: 12) {
            InstalledAppIcon(app: app, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.body.weight(.semibold))
                Text(app.resignedBundleIdentifier).font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            if busyID == app.resignedBundleIdentifier {
                ProgressView()
            } else {
                SwiftUI.Button {
                    launch(bundleID: app.resignedBundleIdentifier, name: app.name)
                } label: {
                    Image(systemName: "bolt.fill").font(.headline)
                }
                .glassButton(prominent: true, tint: .yellow)
                .disabled(busyID != nil)
            }
        }
    }

    private func launch(bundleID: String, name: String) {
        guard !bundleID.isEmpty else { return }
        busyID = bundleID
        lastResult = nil
        var options = JITLaunchOptions()
        options.removeMemoryLimit = removeLimit
        options.arguments = arguments.split(separator: " ").map(String.init)
        LiveActivityManager.shared.start(.jit, title: String(format: NSLocalizedString("JIT for %@", comment: ""), name),
                                         detail: NSLocalizedString("Launching…", comment: ""))
        Task {
            do {
                let result = try await JITLauncher.shared.launch(bundleID: bundleID, name: name, options: options)
                busyID = nil
                history = JITHistory.entries
                let text = result.usedFallback
                    ? String(format: NSLocalizedString("JIT is on for %@. Open it now.", comment: ""), name)
                    : String(format: NSLocalizedString("%@ is running with JIT.", comment: ""), name)
                lastResult = (true, text)
                LiveActivityManager.shared.finish(title: NSLocalizedString("JIT is on", comment: ""), detail: name, failed: false)
            } catch {
                busyID = nil
                lastResult = (false, error.localizedDescription)
                LiveActivityManager.shared.finish(title: NSLocalizedString("JIT failed", comment: ""), detail: error.localizedDescription, failed: true)
            }
        }
    }
}
#endif

//
//  ScriptsView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

struct ScriptTemplate: Identifiable {
    let id: String
    let name: String
    let icon: String
    let tint: Color
    let summary: String
    let triggers: Set<ScriptTrigger>
    let source: String

    static let all: [ScriptTemplate] = [
        ScriptTemplate(id: "expiring", name: "Refresh Expiring Apps", icon: "clock.arrow.circlepath", tint: .orange,
                       summary: "When SideStore opens, refresh only apps with 2 days or less left.",
                       triggers: [.appOpen, .shortcut], source: """
        const soon = await sidestore.expiring(2);
        if (soon.length === 0) {
          console.log("Nothing expires soon.");
          return;
        }
        console.log("Refreshing", soon.map(a => a.name).join(", "));
        const result = await sidestore.refresh(soon.map(a => a.bundleID));
        await sidestore.notify("Refreshed " + result.refreshed.length + " app(s)",
          result.failed.length ? result.failed.length + " failed" : "All good");
        """),
        ScriptTemplate(id: "wifi", name: "Wi-Fi Only Refresh", icon: "wifi", tint: .blue,
                       summary: "Refresh everything, but only when you're on Wi-Fi and the battery is fine.",
                       triggers: [.shortcut], source: """
        if (!(await sidestore.wifi())) {
          console.warn("Not on Wi-Fi, skipping.");
          return;
        }
        const battery = await sidestore.battery();
        if (battery.level >= 0 && battery.level < 20 && !battery.charging) {
          console.warn("Battery is low, skipping.");
          return;
        }
        const result = await sidestore.refreshAll();
        console.log(result);
        """),
        ScriptTemplate(id: "report", name: "Expiry Report", icon: "list.bullet.rectangle", tint: .purple,
                       summary: "Sends a notification listing every app and the days it has left.",
                       triggers: [.shortcut], source: """
        const apps = await sidestore.apps();
        const lines = apps.map(a => a.name + ": " + a.daysLeft + "d");
        console.log(lines.join("\\n"));
        await sidestore.notify(apps.length + " apps", lines.slice(0, 6).join(", "));
        """),
        ScriptTemplate(id: "jit", name: "Launch With JIT", icon: "bolt.fill", tint: .yellow,
                       summary: "Starts an app with JIT. Change the bundle ID to yours.",
                       triggers: [.shortcut, .url], source: """
        const bundleID = "com.example.emulator";
        const result = await sidestore.jit(bundleID);
        console.log("Started with pid", result.pid);
        """),
        ScriptTemplate(id: "location", name: "Set My Location", icon: "location.fill", tint: .green,
                       summary: "Moves your iPhone's location somewhere, then turns it back after 30 minutes.",
                       triggers: [.shortcut], source: """
        await sidestore.setLocation(35.6595, 139.7005);
        await sidestore.notify("Location set", "Back to real GPS in 30 minutes.");
        await wait(30 * 60 * 1000);
        await sidestore.clearLocation();
        """),
        ScriptTemplate(id: "update", name: "Install From URL", icon: "arrow.down.app.fill", tint: .pink,
                       summary: "Asks first, then installs an IPA from a link.",
                       triggers: [.shortcut], source: """
        const url = "https://example.com/App.ipa";
        if (!(await sidestore.confirm("Install this IPA?", url))) return;
        const app = await sidestore.install(url);
        await sidestore.notify("Installed", app.name);
        """),
        ScriptTemplate(id: "webhook", name: "Send Status To Webhook", icon: "paperplane.fill", tint: .teal,
                       summary: "Posts your app list to a webhook, like a Discord channel.",
                       triggers: [.afterRefresh], source: """
        const webhook = sidestore.storage.get("webhook");
        if (!webhook) {
          console.warn('Run sidestore.storage.set("webhook", "https://...") once first.');
          return;
        }
        const apps = await sidestore.apps();
        const text = apps.map(a => a.name + " - " + a.daysLeft + " days").join("\\n");
        const response = await fetch(webhook, { method: "POST", body: { content: text } });
        console.log("Webhook replied", response.status);
        """),
    ]
}

struct ScriptsView: View {
    @ObservedObject private var store = ScriptStore.shared
    @State private var showTemplates = false
    @State private var showImporter = false
    @State private var showReference = false
    @State private var editing: SideStoreScript?

    var body: some View {
        ToolScreen(NSLocalizedString("Scripts", comment: "")) {
            hero

            if store.scripts.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "curlybraces.square").font(.system(size: 40)).foregroundColor(.secondary)
                    Text(NSLocalizedString("No scripts yet", comment: "")).font(.headline)
                    Text(NSLocalizedString("Start from a template. You can change anything after.", comment: ""))
                        .font(.callout).foregroundColor(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .glassCard()
            } else {
                ToolSection(NSLocalizedString("Your scripts", comment: ""), icon: "doc.text.fill") {
                    ForEach(store.scripts) { script in
                        ScriptRow(script: script) { editing = script }
                    }
                }
            }

            ToolSection(NSLocalizedString("Templates", comment: ""), icon: "sparkles") {
                ForEach(ScriptTemplate.all.prefix(showTemplates ? ScriptTemplate.all.count : 3)) { template in
                    SwiftUI.Button { editing = store.create(name: template.name, source: template.source, triggers: template.triggers) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: template.icon)
                                .font(.title3)
                                .foregroundColor(.white)
                                .frame(width: 40, height: 40)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(template.tint))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.name).font(.callout.weight(.semibold)).foregroundColor(.primary)
                                Text(template.summary).font(.caption).foregroundColor(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "plus.circle.fill").foregroundColor(template.tint)
                        }
                    }
                    .buttonStyle(.plain)
                }
                SwiftUI.Button(showTemplates ? NSLocalizedString("Show Less", comment: "") : NSLocalizedString("Show All Templates", comment: "")) {
                    withAnimation { showTemplates.toggle() }
                }
                .font(.callout.weight(.semibold))
            }

            HStack(spacing: 10) {
                SwiftUI.Button {
                    editing = store.create(name: NSLocalizedString("New Script", comment: ""), source: "console.log(await sidestore.apps());\n", triggers: [])
                } label: { Label(NSLocalizedString("Blank", comment: ""), systemImage: "plus").frame(maxWidth: .infinity) }
                    .glassButton(prominent: true)
                SwiftUI.Button { showImporter = true } label: {
                    Label(NSLocalizedString("Import .js", comment: ""), systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }
                .glassButton()
                SwiftUI.Button { showReference = true } label: {
                    Label(NSLocalizedString("API", comment: ""), systemImage: "book.fill").frame(maxWidth: .infinity)
                }
                .glassButton()
            }

            ToolSection(NSLocalizedString("Good to know", comment: ""), icon: "info.circle.fill") {
                SetupBullet(icon: "lock.shield.fill", tint: .green, title: NSLocalizedString("Runs only on this iPhone", comment: ""),
                            detail: NSLocalizedString("Scripts can only use the sidestore API below plus fetch. They can't read other apps or your files.", comment: ""))
                SetupBullet(icon: "link", tint: .blue, title: NSLocalizedString("Links are opt-in", comment: ""),
                            detail: NSLocalizedString("sidestore://script?name=… only works for scripts with the link trigger on, so websites can't run your scripts.", comment: ""))
                SetupBullet(icon: "moon.zzz.fill", tint: .orange, title: NSLocalizedString("iOS limits background time", comment: ""),
                            detail: NSLocalizedString("Scripts from Shortcuts get about 25 seconds. A script stuck in an endless loop keeps its thread busy until SideStore closes.", comment: ""))
            }
        }
        .sheet(item: $editing) { script in
            NavigationView { ScriptEditorView(script: script) }
                .navigationViewStyle(.stack)
        }
        .sheet(isPresented: $showReference) {
            NavigationView { ScriptReferenceView() }
                .navigationViewStyle(.stack)
        }
        .sheet(isPresented: $showImporter) {
            DocumentPicker(types: [UTType(filenameExtension: "js") ?? .plainText, .plainText, .javaScript]) { url in
                showImporter = false
                if let script = try? store.importFile(at: url) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { editing = script }
                }
            }
        }
    }

    private var hero: some View {
        HStack(spacing: 14) {
            Image(systemName: "curlybraces")
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 58, height: 58)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)))
            VStack(alignment: .leading, spacing: 4) {
                Text(NSLocalizedString("SideStore Scripts", comment: "")).font(.title3.weight(.bold))
                Text(NSLocalizedString("Small JavaScript automations: refresh when it makes sense, launch with JIT, ping a webhook and more.", comment: ""))
                    .font(.callout).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassCard(tint: .purple)
    }
}

private struct ScriptRow: View {
    let script: SideStoreScript
    let open: () -> Void
    @ObservedObject private var store = ScriptStore.shared

    var body: some View {
        HStack(spacing: 12) {
            SwiftUI.Button(action: open) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(script.name).font(.callout.weight(.semibold)).foregroundColor(.primary)
                    HStack(spacing: 6) {
                        ForEach(ScriptTrigger.automatic.filter { script.triggers.contains($0) }) { trigger in
                            Image(systemName: trigger.icon).font(.caption2).foregroundColor(.secondary)
                        }
                        Text(status).font(.caption).foregroundColor(statusColor).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            if store.isRunning(script) {
                SwiftUI.Button { store.stop(script) } label: {
                    Image(systemName: "stop.fill").frame(width: 34, height: 34)
                }
                .glassButton(tint: .red)
            } else {
                SwiftUI.Button { store.run(script, trigger: .manual) } label: {
                    Image(systemName: "play.fill").frame(width: 34, height: 34)
                }
                .glassButton(prominent: true)
            }
        }
        .contextMenu {
            SwiftUI.Button { open() } label: { Label(NSLocalizedString("Edit", comment: ""), systemImage: "pencil") }
            SwiftUI.Button {
                var copy = script
                copy.enabled.toggle()
                store.update(copy)
            } label: {
                Label(script.enabled ? NSLocalizedString("Turn Off Triggers", comment: "") : NSLocalizedString("Turn On Triggers", comment: ""),
                      systemImage: script.enabled ? "pause.circle" : "play.circle")
            }
            SwiftUI.Button { UIGlass.share([store.fileURL(for: script)]) } label: {
                Label(NSLocalizedString("Share", comment: ""), systemImage: "square.and.arrow.up")
            }
            SwiftUI.Button(role: .destructive) { store.delete(script) } label: {
                Label(NSLocalizedString("Delete", comment: ""), systemImage: "trash")
            }
        }
    }

    private var status: String {
        if store.isRunning(script) { return NSLocalizedString("Running…", comment: "") }
        if !script.enabled { return NSLocalizedString("Triggers off", comment: "") }
        guard let last = script.lastRun else { return NSLocalizedString("Never run", comment: "") }
        let when = RelativeDateTimeFormatter().localizedString(for: last, relativeTo: Date())
        if script.lastSucceeded == false { return String(format: NSLocalizedString("Failed %@", comment: ""), when) }
        return String(format: NSLocalizedString("Ran %@", comment: ""), when)
    }

    private var statusColor: Color {
        if store.isRunning(script) { return .sideStorePrimary }
        return script.lastSucceeded == false ? .red : .secondary
    }
}

struct ScriptEditorView: View {
    @Environment(\.presentationMode) private var presentationMode
    @ObservedObject private var store = ScriptStore.shared
    @StateObject private var console = ScriptConsole()
    @State private var script: SideStoreScript
    @State private var source: String
    @State private var showReference = false
    @State private var showTriggers = false

    init(script: SideStoreScript) {
        _script = State(initialValue: script)
        _source = State(initialValue: ScriptStore.shared.source(of: script))
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField(NSLocalizedString("Name", comment: ""), text: $script.name)
                .font(.headline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

            TextEditor(text: $source)
                .font(.system(.footnote, design: .monospaced))
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)

            Divider()
            consoleView
                .frame(height: 180)
        }
        .background(SideStoreBackground())
        .navigationTitle(NSLocalizedString("Edit Script", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SwiftUI.Button(NSLocalizedString("Done", comment: "")) {
                    persist()
                    presentationMode.wrappedValue.dismiss()
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                SwiftUI.Button { showTriggers = true } label: { Image(systemName: "bolt.badge.clock") }
                SwiftUI.Button { showReference = true } label: { Image(systemName: "book") }
                if console.isRunning {
                    SwiftUI.Button { store.stop(script) } label: { Image(systemName: "stop.fill").foregroundColor(.red) }
                } else {
                    SwiftUI.Button { run() } label: { Image(systemName: "play.fill") }
                }
            }
        }
        .sheet(isPresented: $showReference) {
            NavigationView { ScriptReferenceView() }.navigationViewStyle(.stack)
        }
        .sheet(isPresented: $showTriggers) {
            NavigationView { ScriptTriggersView(script: $script) }.navigationViewStyle(.stack)
        }
        .onDisappear { persist() }
    }

    private var consoleView: some View {
        VStack(spacing: 0) {
            HStack {
                Label(NSLocalizedString("Console", comment: ""), systemImage: "terminal").font(.caption.weight(.semibold))
                if console.isRunning { ProgressView().scaleEffect(0.7) }
                Spacer()
                SwiftUI.Button(NSLocalizedString("Clear", comment: "")) { console.clear() }.font(.caption)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(console.lines) { line in
                            Text(line.text)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(color(for: line.level))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .id(line.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                }
                .onChange(of: console.lines.count) { _ in
                    if let last = console.lines.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
        }
        .background(Color.black.opacity(0.06))
    }

    private func color(for level: ScriptLogLine.Level) -> Color {
        switch level {
        case .log: return .primary
        case .info: return .green
        case .warn: return .orange
        case .error: return .red
        }
    }

    private func persist() {
        if script.name.trimmingCharacters(in: .whitespaces).isEmpty { script.name = NSLocalizedString("Untitled Script", comment: "") }
        store.update(script, source: source)
    }

    private func run() {
        persist()
        console.clear()
        store.run(script, trigger: .manual, console: console, source: source)
    }
}

private struct ScriptTriggersView: View {
    @Environment(\.presentationMode) private var presentationMode
    @Binding var script: SideStoreScript

    var body: some View {
        Form {
            Section(footer: Text(NSLocalizedString("You can always run a script by hand. Triggers run it on their own.", comment: ""))) {
                Toggle(NSLocalizedString("Triggers On", comment: ""), isOn: $script.enabled)
            }
            Section(header: Text(NSLocalizedString("Run automatically", comment: "")),
                    footer: Text(NSLocalizedString("“When SideStore opens” runs at most once every 10 minutes.", comment: ""))) {
                ForEach(ScriptTrigger.automatic) { trigger in
                    Toggle(isOn: Binding(
                        get: { script.triggers.contains(trigger) },
                        set: { on in
                            if on { script.triggers.insert(trigger) } else { script.triggers.remove(trigger) }
                        })) {
                        Label(trigger.title, systemImage: trigger.icon)
                    }
                }
            }
            if script.triggers.contains(.url) {
                Section(header: Text(NSLocalizedString("Link", comment: ""))) {
                    let link = "sidestore://script?name=" + (script.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? script.name)
                    Text(link).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    SwiftUI.Button(NSLocalizedString("Copy Link", comment: "")) { UIPasteboard.general.string = link }
                }
            }
        }
        .navigationTitle(NSLocalizedString("Triggers", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SwiftUI.Button(NSLocalizedString("Done", comment: "")) { presentationMode.wrappedValue.dismiss() }
            }
        }
    }
}

struct ScriptReferenceView: View {
    @Environment(\.presentationMode) private var presentationMode

    private let entries: [(String, String)] = [
        ("await sidestore.apps()", "Your installed apps: name, bundleID, version, expires, daysLeft, isSideStore."),
        ("await sidestore.expiring(days)", "Apps with that many days or fewer left. Default is 2."),
        ("await sidestore.refreshAll()", "Refreshes every app. Returns { refreshed: [names], failed: [{ name, error }] }."),
        ("await sidestore.refresh(id or [ids])", "Refreshes only those apps."),
        ("await sidestore.install(url)", "Installs an IPA from a link."),
        ("await sidestore.jit(bundleID)", "Launches an app with JIT. Returns { pid }."),
        ("await sidestore.setLocation(lat, lon)", "Moves your iPhone's location."),
        ("await sidestore.clearLocation()", "Goes back to real GPS."),
        ("await sidestore.notify(title, body)", "Shows a notification."),
        ("await sidestore.alert(title, message)", "Shows an alert and waits for OK."),
        ("await sidestore.confirm(title, message)", "Asks yes or no. Returns true or false."),
        ("await sidestore.wifi()", "true when on Wi-Fi."),
        ("await sidestore.tunnel()", "true when the SideStore tunnel is ready."),
        ("await sidestore.battery()", "{ level, charging, lowPower }. Level is -1 when unknown."),
        ("await sidestore.device()", "{ name, model, system, sideStore }."),
        ("await sidestore.openURL(url)", "Opens a link or another app."),
        ("sidestore.storage.get(key) / set(key, value)", "Saves values between runs. Set null to delete."),
        ("sidestore.context", "{ trigger, script }: what started this run."),
        ("await fetch(url, { method, headers, body })", "HTTP request. Response has status, ok, text() and json()."),
        ("await wait(ms)", "Pauses. setTimeout also works."),
        ("console.log / warn / error", "Writes to the console under the editor."),
    ]

    var body: some View {
        List {
            Section(footer: Text(NSLocalizedString("Scripts run inside an async function, so you can use await and return at the top level.", comment: ""))) {
                ForEach(entries, id: \.0) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.0).font(.system(.footnote, design: .monospaced).weight(.semibold)).textSelection(.enabled)
                        Text(entry.1).font(.caption).foregroundColor(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle(NSLocalizedString("Script API", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SwiftUI.Button(NSLocalizedString("Done", comment: "")) { presentationMode.wrappedValue.dismiss() }
            }
        }
    }
}
#endif

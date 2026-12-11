//
//  OnboardingView.swift
//  SideStore
//
//  Created by SternXD on 9/13/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Minimuxer
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

#if os(iOS)
struct OnboardingView: View {
    var onFinish: (() -> Void)? = nil

    private enum Page: Int, CaseIterable {
        case hello, wireGuard, pairing, appleID, reminders, done
    }

    @State private var page: Page = .hello
    @State private var forward = true

    var body: some View {
        ZStack {
            SideStoreBackground()
            VStack(spacing: 0) {
                ZStack {
                    SetupProgressDots(count: Page.allCases.count, current: page.rawValue)
                    if page != .hello && page != .done {
                        HStack {
                            SwiftUI.Button { go(Page(rawValue: page.rawValue - 1) ?? .hello) } label: {
                                Label(NSLocalizedString("Back", comment: ""), systemImage: "chevron.left")
                                    .font(.body.weight(.semibold))
                            }
                            Spacer()
                        }
                    }
                }
                .frame(height: 44)
                .padding(.horizontal, 20)
                .padding(.top, 6)

                Group {
                    switch page {
                    case .hello: HelloPage { go(.wireGuard) }
                    case .wireGuard: WireGuardSetupPage { go(.pairing) }
                    case .pairing: PairingSetupPage { go(.appleID) }
                    case .appleID: AppleIDSetupPage { go(.reminders) }
                    case .reminders: RemindersSetupPage { go(.done) }
                    case .done: DoneSetupPage(onFinish: complete)
                    }
                }
                .id(page)
                .transition(.asymmetric(
                    insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
            }
        }
    }

    private func go(_ next: Page) {
        forward = next.rawValue > page.rawValue
        withAnimation(.easeInOut(duration: 0.35)) { page = next }
    }

    private func complete() {
        UserDefaults.standard.hasCompletedOnboarding = true
        UserDefaults.standard.synchronize()
        onFinish?()
    }
}

private struct HelloPage: View {
    let onNext: () -> Void
    @State private var greetingIndex = 0
    @State private var appeared = false
    private let greetings = ["Hello", "Hola", "Bonjour", "Hallo", "Ciao", "こんにちは", "안녕하세요", "Olá", "Merhaba", "你好"]
    private let timer = Timer.publish(every: 1.6, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(uiImage: UIImage(named: "AppIcon") ?? UIImage(named: "AppIcon60x60") ?? UIImage(systemName: "app.fill")!)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 110, height: 110)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 14, y: 6)
                .scaleEffect(appeared ? 1 : 0.6)
                .opacity(appeared ? 1 : 0)
            Text(greetings[greetingIndex])
                .font(.system(size: 54, weight: .bold, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [.purple, .blue, .teal], startPoint: .leading, endPoint: .trailing))
                .id(greetingIndex)
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .padding(.top, 28)
            Text(NSLocalizedString("Let's get SideStore ready. It takes about two minutes.", comment: ""))
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .padding(.top, 12)
            Spacer()
            SwiftUI.Button(action: onNext) {
                Text(NSLocalizedString("Get Started", comment: ""))
                    .font(.headline)
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.7)) { appeared = true }
        }
        .onReceive(timer) { _ in
            withAnimation(.easeInOut(duration: 0.5)) { greetingIndex = (greetingIndex + 1) % greetings.count }
        }
    }
}

private struct WireGuardSetupPage: View {
    let onNext: () -> Void

    @State private var tunnelUp = false
    @State private var reachable = false
    @State private var checking = false
    @State private var configURL: URL?
    @State private var sharedConfig = UserDefaults.standard.bool(forKey: "setupSharedWireGuardConfig")
    @State private var openedStore = false
    private let timer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()
    private let appStoreURL = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!

    var body: some View {
        SetupPage(icon: "lock.shield.fill", tint: .red,
                  title: NSLocalizedString("Turn On the Tunnel", comment: ""),
                  subtitle: NSLocalizedString("SideStore talks to your iPhone through a WireGuard tunnel that never leaves the device. Follow the steps, they tick off by themselves.", comment: ""),
                  primary: SetupAction(title: reachable ? NSLocalizedString("Continue", comment: "") : NSLocalizedString("Waiting for the Tunnel…", comment: ""),
                                       enabled: reachable, action: onNext),
                  secondary: SetupAction(title: NSLocalizedString("Set Up Later", comment: ""), action: onNext)) {
            VStack(alignment: .leading, spacing: 16) {
                SetupCheckRow(title: NSLocalizedString("1. Get WireGuard", comment: ""),
                              detail: NSLocalizedString("Free on the App Store.", comment: ""),
                              state: tunnelUp || sharedConfig ? .done : .idle)
                if !(tunnelUp || sharedConfig) {
                    SwiftUI.Button {
                        openedStore = true
                        UIApplication.shared.open(appStoreURL)
                    } label: {
                        Label(NSLocalizedString("Open App Store", comment: ""), systemImage: "arrow.down.app").frame(maxWidth: .infinity)
                    }
                    .glassButton(prominent: !openedStore, tint: .blue)
                }
                Divider()
                SetupCheckRow(title: NSLocalizedString("2. Add the SideStore tunnel", comment: ""),
                              detail: NSLocalizedString("Tap Share Tunnel, choose WireGuard, then tap Allow.", comment: ""),
                              state: tunnelUp || sharedConfig ? .done : .idle)
                if !tunnelUp {
                    SwiftUI.Button(action: shareConfig) {
                        Label(NSLocalizedString("Share Tunnel", comment: ""), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .glassButton(prominent: openedStore && !sharedConfig, tint: .red)
                }
                Divider()
                SetupCheckRow(title: NSLocalizedString("3. Turn it on", comment: ""),
                              detail: NSLocalizedString("In WireGuard, flip the SideStore switch on, then come back here.", comment: ""),
                              state: tunnelUp ? .done : (sharedConfig ? .waiting : .idle))
                Divider()
                SetupCheckRow(title: NSLocalizedString("4. SideStore reaches your iPhone", comment: ""),
                              detail: reachable
                                ? NSLocalizedString("Connected.", comment: "")
                                : (tunnelUp ? NSLocalizedString("Tunnel is on, checking the connection…", comment: "")
                                            : NSLocalizedString("Starts once the tunnel is on.", comment: "")),
                              state: reachable ? .done : (tunnelUp ? .waiting : .idle))
            }
            .padding(18)
            .glassCard(cornerRadius: 24)
        }
        .sheet(isPresented: Binding(get: { configURL != nil }, set: { if !$0 { configURL = nil } })) {
            if let configURL { ActivityViewController(activityItems: [configURL]) }
        }
        .onAppear {
            ensureEMProxy()
            check()
        }
        .onReceive(timer) { _ in check() }
    }

    private func ensureEMProxy() {
        UserDefaults.standard.enableEMPforWireguard = true
        Task.detached {
            try? await startEMProxy()
        }
    }

    private func shareConfig() {
        guard let url = Bundle.main.url(forResource: "SideStore", withExtension: "conf") else { return }
        configURL = url
        sharedConfig = true
        UserDefaults.standard.set(true, forKey: "setupSharedWireGuardConfig")
    }

    private func check() {
        guard !checking else { return }
        checking = true
        let target = ConnectionConfig.shared.tunnelPeerIp ?? AppConstants.Connection.defaultOverrideIP
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (Bool, Bool) in
                let up = minimuxer.network.activeInterfaces.contains {
                    $0.name.lowercased().hasPrefix("utun") && $0.ip.hasPrefix("10.7.")
                }
                let reach = !target.isEmpty && minimuxer.core.testDeviceConnection(ifaddr: target, timeout: 300)
                return (up, reach)
            }.value
            withAnimation {
                tunnelUp = result.0 || result.1
                reachable = result.1
            }
            checking = false
        }
    }
}

private struct PairingSetupPage: View {
    let onNext: () -> Void

    private enum Mode { case choose, selfPair }

    @StateObject private var session = PairingSession(target: .thisDevice)
    @State private var mode: Mode = .choose
    @State private var hasPairingFile = PairingFileManager.shared.hasPairingFile()
    @State private var showImporter = false
    @State private var importError: String?

    var body: some View {
        Group {
            if mode == .choose { chooser } else { selfPair }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: PairingFileManager.supportedContentTypes,
                      allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    try PairingFileManager.shared.importPairingFile(from: url)
                    hasPairingFile = true
                    importError = nil
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
        .onChange(of: session.outcome) { outcome in
            if outcome == .activated { hasPairingFile = true }
        }
        .onDisappear { session.stop() }
    }

    private var chooser: some View {
        SetupPage(icon: "link", tint: .green,
                  title: NSLocalizedString("Pair Your iPhone", comment: ""),
                  subtitle: NSLocalizedString("SideStore needs a pairing file to install apps. You can make one right here, no computer needed.", comment: ""),
                  primary: SetupAction(title: hasPairingFile ? NSLocalizedString("Continue", comment: "") : NSLocalizedString("Pair This iPhone", comment: "")) {
                      if hasPairingFile { onNext() } else { withAnimation { mode = .selfPair } }
                  },
                  secondary: SetupAction(title: NSLocalizedString("Set Up Later", comment: ""), action: onNext)) {
            VStack(spacing: 12) {
                if hasPairingFile {
                    Label(NSLocalizedString("Pairing file ready.", comment: ""), systemImage: "checkmark.seal.fill")
                        .font(.headline)
                        .foregroundColor(.green)
                        .frame(maxWidth: .infinity)
                        .padding(14)
                        .glassCard(cornerRadius: 18, tint: .green)
                }
                SwiftUI.Button { withAnimation { mode = .selfPair } } label: {
                    SetupBullet(icon: "lock.iphone", tint: .green,
                                title: NSLocalizedString("Pair with a code", comment: ""),
                                detail: NSLocalizedString("Recommended. SideStore shows a code, you type it in Settings › Developer Mode.", comment: ""))
                        .padding(16)
                        .glassCard(cornerRadius: 20)
                }
                .buttonStyle(.plain)
                SwiftUI.Button { showImporter = true } label: {
                    SetupBullet(icon: "doc.badge.plus", tint: .orange,
                                title: NSLocalizedString("Import a pairing file", comment: ""),
                                detail: NSLocalizedString("Already made one on a computer with idevice_pair or iloader? Pick it here.", comment: ""))
                        .padding(16)
                        .glassCard(cornerRadius: 20)
                }
                .buttonStyle(.plain)
                if let importError {
                    Text(importError).font(.footnote).foregroundColor(.red)
                }
            }
        }
    }

    private var selfPair: some View {
        let done = session.outcome == .activated
        return SetupPage(icon: done ? "checkmark.seal.fill" : "lock.iphone", tint: .green,
                         title: done ? NSLocalizedString("Paired", comment: "") : NSLocalizedString("Pair with a Code", comment: ""),
                         subtitle: done
                            ? NSLocalizedString("SideStore is using your new pairing file.", comment: "")
                            : NSLocalizedString("Tap Start, then Open Settings. The code floats over Settings so you can type it.", comment: ""),
                         primary: done
                            ? SetupAction(title: NSLocalizedString("Continue", comment: ""), action: onNext)
                            : SetupAction(title: session.isRunning ? NSLocalizedString("Open Settings", comment: "") : NSLocalizedString("Start", comment: "")) {
                                if session.isRunning { session.openDeveloperMode() } else { session.start() }
                            },
                         secondary: SetupAction(title: NSLocalizedString("Other Options", comment: "")) {
                             session.stop()
                             withAnimation { mode = .choose }
                         }) {
            if !done {
                VStack(alignment: .leading, spacing: 12) {
                    NumberedStep(number: 1, text: NSLocalizedString("Tap Start. Allow Local Network access if asked.", comment: ""))
                    NumberedStep(number: 2, text: NSLocalizedString("Tap Open Settings, then Privacy & Security › Developer Mode.", comment: ""))
                    NumberedStep(number: 3, text: NSLocalizedString("Tap Pair with SideStore and type the floating code.", comment: ""))
                    NumberedStep(number: 4, text: NSLocalizedString("Come back here. It finishes by itself.", comment: ""))
                }
                .padding(18)
                .glassCard(cornerRadius: 24)
                if session.isRunning || session.pin != nil {
                    PairingCodeCard(session: session, caption: NSLocalizedString("Type this into the prompt in Settings", comment: ""))
                }
                PairingStatusCard(session: session)
                if case .failed(let message) = session.outcome {
                    Text(message).font(.footnote).foregroundColor(.red)
                }
            }
        }
    }
}

private struct AppleIDSetupPage: View {
    let onNext: () -> Void
    @State private var isAuthenticated = AuthManager.shared.isAuthenticated
    @State private var isSigningIn = false
    @State private var errorMessage: String?

    var body: some View {
        SetupPage(icon: "person.crop.circle.fill", tint: .blue,
                  title: NSLocalizedString("Apple ID", comment: ""),
                  subtitle: NSLocalizedString("SideStore signs apps with your own Apple ID. A free one works. Your password only goes to Apple.", comment: ""),
                  primary: isAuthenticated
                    ? SetupAction(title: NSLocalizedString("Continue", comment: ""), action: onNext)
                    : SetupAction(title: NSLocalizedString("Sign In", comment: ""), busy: isSigningIn, action: signIn),
                  secondary: SetupAction(title: NSLocalizedString("Set Up Later", comment: ""), enabled: !isSigningIn, action: onNext)) {
            VStack(alignment: .leading, spacing: 14) {
                if isAuthenticated {
                    Label(AuthManager.shared.currentAppleID ?? NSLocalizedString("Signed in", comment: ""), systemImage: "checkmark.seal.fill")
                        .font(.headline)
                        .foregroundColor(.green)
                } else {
                    SetupBullet(icon: "checkmark.shield.fill", tint: .green,
                                title: NSLocalizedString("Free accounts work", comment: ""),
                                detail: NSLocalizedString("Up to 3 apps at once, refreshed every 7 days.", comment: ""))
                    SetupBullet(icon: "arrow.triangle.2.circlepath", tint: .orange,
                                title: NSLocalizedString("Sign-in can take a few tries", comment: ""),
                                detail: NSLocalizedString("SideStore retries for you and shows each step.", comment: ""))
                }
                if let errorMessage {
                    Text(errorMessage).font(.footnote).foregroundColor(.red)
                }
            }
            .padding(18)
            .glassCard(cornerRadius: 24)
        }
    }

    private func signIn() {
        Task {
            isSigningIn = true
            errorMessage = nil
            defer { isSigningIn = false }
            do {
                _ = try await AuthManager.shared.signIn(presentingViewController: UIApplication.shared.topViewController(),
                                                        skipResign: true, skipHowTos: true)
                withAnimation { isAuthenticated = true }
            } catch {
                if !(error is CancellationError) { errorMessage = error.localizedDescription }
            }
        }
    }
}

private struct RemindersSetupPage: View {
    let onNext: () -> Void
    @State private var asked = false

    var body: some View {
        SetupPage(icon: "bell.badge.fill", tint: .orange,
                  title: NSLocalizedString("Never Miss a Refresh", comment: ""),
                  subtitle: NSLocalizedString("Apps signed with a free Apple ID stop opening after 7 days. SideStore can remind you two days and twelve hours before that.", comment: ""),
                  primary: SetupAction(title: NSLocalizedString("Turn On Reminders", comment: "")) {
                      UserDefaults.standard.refreshRemindersEnabled = true
                      RefreshReminders.registerCategory()
                      RefreshReminders.requestPermission()
                      onNext()
                  },
                  secondary: SetupAction(title: NSLocalizedString("Not Now", comment: "")) {
                      UserDefaults.standard.refreshRemindersEnabled = false
                      onNext()
                  }) {
            VStack(alignment: .leading, spacing: 16) {
                SetupBullet(icon: "clock.badge.exclamationmark.fill", tint: .orange,
                            title: NSLocalizedString("Before apps expire", comment: ""),
                            detail: NSLocalizedString("One notification per batch of apps, not one per app.", comment: ""))
                SetupBullet(icon: "hand.tap.fill", tint: .blue,
                            title: NSLocalizedString("Refresh from the notification", comment: ""),
                            detail: NSLocalizedString("Tap Refresh Now and SideStore opens and refreshes them.", comment: ""))
                SetupBullet(icon: "wifi", tint: .green,
                            title: NSLocalizedString("Needs Wi-Fi", comment: ""),
                            detail: NSLocalizedString("iOS only allows refreshing over Wi-Fi with the tunnel on.", comment: ""))
            }
            .padding(18)
            .glassCard(cornerRadius: 24)
        }
    }
}

private struct DoneSetupPage: View {
    let onFinish: () -> Void
    @State private var showConfetti = false

    private var hasPairingFile: Bool { PairingFileManager.shared.hasPairingFile() }
    private var isAuthenticated: Bool { AuthManager.shared.isAuthenticated }

    var body: some View {
        ZStack {
            if showConfetti && hasPairingFile {
                ConfettiView().ignoresSafeArea().allowsHitTesting(false)
            }
            SetupPage(icon: hasPairingFile ? "checkmark" : "exclamationmark",
                      tint: hasPairingFile ? .green : .orange,
                      title: hasPairingFile ? NSLocalizedString("You're All Set", comment: "") : NSLocalizedString("Almost There", comment: ""),
                      subtitle: hasPairingFile
                        ? NSLocalizedString("SideStore is ready to install and refresh apps.", comment: "")
                        : NSLocalizedString("You can look around now. Pair your iPhone from Tools › Pair iPhone before installing apps.", comment: ""),
                      primary: SetupAction(title: NSLocalizedString("Start Using SideStore", comment: ""), action: onFinish)) {
                VStack(spacing: 12) {
                    summary(NSLocalizedString("Pairing", comment: ""), hasPairingFile)
                    Divider()
                    summary(NSLocalizedString("Apple ID", comment: ""), isAuthenticated)
                    Divider()
                    summary(NSLocalizedString("Refresh reminders", comment: ""), UserDefaults.standard.refreshRemindersEnabled)
                }
                .padding(18)
                .glassCard(cornerRadius: 24)
            }
        }
        .onAppear {
            showConfetti = true
            if hasPairingFile { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        }
    }

    private func summary(_ title: String, _ done: Bool) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold))
            Spacer()
            Label(done ? NSLocalizedString("Done", comment: "") : NSLocalizedString("Later", comment: ""),
                  systemImage: done ? "checkmark.circle.fill" : "clock")
                .font(.subheadline)
                .foregroundColor(done ? .green : .orange)
        }
    }
}
#else
struct OnboardingView: View {
    var onFinish: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 20) {
            Text(NSLocalizedString("Welcome to SideStore", comment: "")).font(.title)
            SwiftUI.Button(NSLocalizedString("Continue", comment: "")) {
                UserDefaults.standard.hasCompletedOnboarding = true
                onFinish?()
            }
        }
    }
}
#endif

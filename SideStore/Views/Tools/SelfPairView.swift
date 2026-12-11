//
//  SelfPairView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import UserNotifications
import Minimuxer

struct SelfPairView: View {
    @StateObject private var pairing = WirelessPairViewModel()
    @State private var activationMessage: String?
    @State private var activationFailed = false
    @State private var activating = false

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("Pair This iPhone", comment: "")) {
            header
            steps
            if let pin = pairing.pinCode { pinCard(pin) }
            statusCard
            if let activationMessage {
                Label(activationMessage, systemImage: activationFailed ? "xmark.octagon.fill" : "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(activationFailed ? .red : .green)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(cornerRadius: 18, tint: activationFailed ? .red : .green)
            }
            ToolSection(NSLocalizedString("Good to know", comment: ""), icon: "info.circle.fill") {
                Text(NSLocalizedString("This makes a remote pairing file without a computer, the same way SideInstaller does. Apple only shows the pairing prompt in Developer Mode on iOS versions that support pairing with an app on the same device. If you don't see it, make the pairing file on a computer (idevice_pair or iloader) and import it in Tools › Pairing Files.", comment: ""))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .onChange(of: pairing.pinCode) { pin in
            if let pin { Self.notify(pin: pin) }
        }
        .onChange(of: pairing.pairedDevice?.pairingFilePath) { path in
            if let path { activate(path: path) }
        }
        .onDisappear {
            if pairing.isAdvertising { pairing.stopPairing() }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock.iphone")
                .font(.system(size: 44, weight: .semibold))
                .foregroundColor(.green)
            Text(NSLocalizedString("Pair without a computer", comment: ""))
                .font(.system(.title3, design: .rounded).weight(.bold))
            Text(NSLocalizedString("SideStore shows up as a device you can pair with in Settings. You type the code SideStore gives you, and SideStore saves the new pairing file.", comment: ""))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCard(cornerRadius: 26, tint: .green)
    }

    private var steps: some View {
        ToolSection(NSLocalizedString("Steps", comment: ""), icon: "list.number") {
            step(1, NSLocalizedString("Connect to Wi-Fi and allow Local Network access if iOS asks.", comment: ""))
            step(2, NSLocalizedString("Tap Start Pairing below.", comment: ""))
            step(3, NSLocalizedString("Open Settings › Privacy & Security › Developer Mode and tap Pair with SideStore.", comment: ""))
            step(4, NSLocalizedString("Type the code SideStore shows (also sent as a notification) into the prompt in Settings.", comment: ""))
            step(5, NSLocalizedString("Come back here. SideStore saves and uses the new pairing file.", comment: ""))

            HStack(spacing: 12) {
                SwiftUI.Button {
                    activationMessage = nil
                    Self.requestNotifications()
                    pairing.togglePairing()
                } label: {
                    Label(pairing.isAdvertising ? NSLocalizedString("Stop", comment: "") : NSLocalizedString("Start Pairing", comment: ""),
                          systemImage: pairing.isAdvertising ? "stop.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: !pairing.isAdvertising, tint: pairing.isAdvertising ? .red : .green)

                SwiftUI.Button {
                    if let url = URL(string: "App-prefs:Privacy&path=DEVELOPER_MODE"), UIApplication.shared.canOpenURL(url) {
                        UIApplication.shared.open(url)
                    } else if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label(NSLocalizedString("Settings", comment: ""), systemImage: "gear").frame(maxWidth: .infinity)
                }
                .glassButton()
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundColor(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.green))
            Text(text).font(.subheadline)
        }
    }

    private func pinCard(_ pin: String) -> some View {
        VStack(spacing: 8) {
            Text(NSLocalizedString("Type this into the prompt in Settings", comment: ""))
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)
            Text(pin)
                .font(.system(size: 46, weight: .heavy, design: .monospaced))
                .kerning(6)
                .textSelection(.enabled)
            SwiftUI.Button { UIPasteboard.general.string = pin } label: {
                Label(NSLocalizedString("Copy Code", comment: ""), systemImage: "doc.on.doc")
            }
            .glassButton()
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCard(cornerRadius: 26, tint: .green)
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            if pairing.isAdvertising || activating { ProgressView() }
            VStack(alignment: .leading, spacing: 4) {
                Text(pairing.statusText).font(.subheadline.weight(.semibold))
                Text(pairing.errorMessage ?? pairing.subStatusText)
                    .font(.caption)
                    .foregroundColor(pairing.errorMessage == nil ? .secondary : .red)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }

    private func activate(path: String) {
        activating = true
        Task { @MainActor in
            defer { activating = false }
            do {
                let url = URL(fileURLWithPath: path)
                PairingFileManager.shared.preferredProtocol = .rppairing
                try PairingFileManager.shared.importPairingFile(from: url, preferred: .rppairing)
                guard let content = PairingFileManager.shared.fetchPairingFile(for: .rppairing) else {
                    throw LocationSimulatorError.noPairingFile
                }
                try await AppBootManager.shared.startMinimuxer(pairingFile: content)
                activationFailed = false
                activationMessage = NSLocalizedString("Paired. SideStore is now using the new pairing file.", comment: "")
            } catch {
                activationFailed = true
                activationMessage = String(format: NSLocalizedString("Saved the pairing file but couldn't start with it: %@", comment: ""), error.localizedDescription)
            }
        }
    }

    private static func requestNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private static func notify(pin: String) {
        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("SideStore pairing code", comment: "")
        content.body = String(format: NSLocalizedString("Type %@ into the prompt in Settings.", comment: ""), pin)
        content.sound = .default
        let request = UNNotificationRequest(identifier: "SideStore.PairingCode", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
#endif

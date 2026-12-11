//
//  SelfPairView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

struct PairingCodeCard: View {
    @ObservedObject var session: PairingSession
    let caption: String

    var body: some View {
        VStack(spacing: 10) {
            Text(caption)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.secondary)
            if session.usePiP && PairingCodePiP.shared.isSupported {
                PairingCodePiPView()
                    .aspectRatio(2, contentMode: .fit)
                    .frame(maxWidth: 360)
            } else {
                Text(session.pin ?? "······")
                    .font(.system(size: 46, weight: .heavy, design: .monospaced))
                    .kerning(6)
                    .textSelection(.enabled)
            }
            if let pin = session.pin {
                SwiftUI.Button { UIPasteboard.general.string = pin } label: {
                    Label(NSLocalizedString("Copy Code", comment: ""), systemImage: "doc.on.doc")
                }
                .glassButton()
            } else {
                Label(NSLocalizedString("Waiting for the code…", comment: ""), systemImage: "hourglass")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCard(cornerRadius: 26, tint: .green)
    }
}

struct PairingStatusCard: View {
    @ObservedObject var session: PairingSession

    var body: some View {
        HStack(spacing: 12) {
            if session.isRunning || session.activating { ProgressView() }
            VStack(alignment: .leading, spacing: 4) {
                Text(session.pairing.statusText).font(.subheadline.weight(.semibold))
                Text(session.pairing.errorMessage ?? session.pairing.subStatusText)
                    .font(.caption)
                    .foregroundColor(session.pairing.errorMessage == nil ? .secondary : .red)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glassCard(cornerRadius: 20)
    }
}

struct NumberedStep: View {
    let number: Int
    let text: String
    var tint: Color = .green

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .foregroundColor(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(tint))
            Text(text).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct DeveloperModeSection: View {
    @State private var status: Bool?
    @State private var checking = false
    @State private var revealing = false
    @State private var message: String?

    var body: some View {
        ToolSection(NSLocalizedString("Developer Mode", comment: ""), icon: "hammer.fill") {
            HStack {
                Text(NSLocalizedString("Status", comment: ""))
                Spacer()
                if checking {
                    ProgressView()
                } else {
                    Text(statusText)
                        .foregroundColor(status == true ? .green : (status == false ? .orange : .secondary))
                }
            }
            .font(.subheadline)
            Text(NSLocalizedString("If Developer Mode is missing from Settings › Privacy & Security, SideStore can ask iOS to show it. This needs a working pairing file and the WireGuard tunnel. Turning it on restarts the iPhone.", comment: ""))
                .font(.footnote)
                .foregroundColor(.secondary)
            HStack(spacing: 10) {
                SwiftUI.Button(action: reveal) {
                    Label(NSLocalizedString("Show in Settings", comment: ""), systemImage: "eye")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
                .disabled(revealing)
                SwiftUI.Button(action: check) {
                    Label(NSLocalizedString("Check", comment: ""), systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .glassButton()
                .disabled(checking)
            }
            if let message {
                Text(message).font(.footnote).foregroundColor(.secondary)
            }
        }
        .onAppear(perform: check)
    }

    private var statusText: String {
        switch status {
        case true?: return NSLocalizedString("On", comment: "")
        case false?: return NSLocalizedString("Off", comment: "")
        case nil: return NSLocalizedString("Unknown", comment: "")
        }
    }

    private func check() {
        checking = true
        Task {
            status = await DeveloperModeService.shared.isEnabled()
            checking = false
        }
    }

    private func reveal() {
        revealing = true
        message = nil
        Task {
            do {
                try await DeveloperModeService.shared.reveal()
                message = NSLocalizedString("Sent. Open Settings › Privacy & Security and scroll to the bottom. Turn on Developer Mode, let the iPhone restart, then tap Turn On when it asks.", comment: "")
            } catch {
                message = error.localizedDescription
            }
            revealing = false
        }
    }
}

struct SelfPairView: View {
    @StateObject private var session = PairingSession(target: .thisDevice)

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("Pair This iPhone", comment: "")) {
            header
            steps
            if session.isRunning || session.pin != nil {
                PairingCodeCard(session: session, caption: NSLocalizedString("Type this into the prompt in Settings", comment: ""))
            }
            PairingStatusCard(session: session)
            outcomeView
            DeveloperModeSection()
            ToolSection(NSLocalizedString("Good to know", comment: ""), icon: "info.circle.fill") {
                Text(NSLocalizedString("This makes a remote pairing file without a computer, the same way SideInstaller does. Apple only shows the pairing prompt in Developer Mode on iOS versions that support pairing with an app on the same device. If you don't see it, make the pairing file on a computer (idevice_pair or iloader) and import it in Tools › Pairing Files.", comment: ""))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .onChange(of: session.outcome) { outcome in
            if outcome == .activated {
                Celebration.show(title: NSLocalizedString("Paired!", comment: ""),
                                 message: NSLocalizedString("SideStore is using the new pairing file. You can install and refresh apps now.", comment: ""))
            }
        }
        .onDisappear { session.stop() }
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
            NumberedStep(number: 1, text: NSLocalizedString("Connect to Wi-Fi and allow Local Network access if iOS asks.", comment: ""))
            NumberedStep(number: 2, text: NSLocalizedString("Tap Start Pairing below.", comment: ""))
            NumberedStep(number: 3, text: NSLocalizedString("Tap Open Settings. The code floats on top of Settings in a small window.", comment: ""))
            NumberedStep(number: 4, text: NSLocalizedString("Go to Privacy & Security › Developer Mode and tap Pair with SideStore.", comment: ""))
            NumberedStep(number: 5, text: NSLocalizedString("Type the code into the prompt, then come back here. SideStore saves and uses the new pairing file.", comment: ""))

            if PairingCodePiP.shared.isSupported {
                Toggle(NSLocalizedString("Float the code over Settings", comment: ""), isOn: $session.usePiP)
                    .font(.subheadline)
                    .disabled(session.isRunning)
            }

            HStack(spacing: 12) {
                SwiftUI.Button {
                    session.isRunning ? session.stop() : session.start()
                } label: {
                    Label(session.isRunning ? NSLocalizedString("Stop", comment: "") : NSLocalizedString("Start Pairing", comment: ""),
                          systemImage: session.isRunning ? "stop.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: !session.isRunning, tint: session.isRunning ? .red : .green)

                SwiftUI.Button { session.openDeveloperMode() } label: {
                    Label(NSLocalizedString("Open Settings", comment: ""), systemImage: "gear").frame(maxWidth: .infinity)
                }
                .glassButton()
            }
        }
    }

    @ViewBuilder
    private var outcomeView: some View {
        switch session.outcome {
        case .activated:
            Label(NSLocalizedString("Paired. SideStore is now using the new pairing file.", comment: ""), systemImage: "checkmark.seal.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.green)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 18, tint: .green)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.red)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(cornerRadius: 18, tint: .red)
        default:
            EmptyView()
        }
    }
}
#endif

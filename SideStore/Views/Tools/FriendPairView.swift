//
//  FriendPairView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI

struct FriendPairView: View {
    private enum Page: Int, CaseIterable {
        case intro, wifi, developerMode, start, code, done
    }

    @StateObject private var session: PairingSession = {
        let session = PairingSession(target: .otherDevice)
        session.usePiP = false
        return session
    }()
    @State private var page: Page = .intro
    @State private var shareURL: URL?

    init() {}

    var body: some View {
        ZStack {
            SideStoreBackground()
            VStack(spacing: 0) {
                HStack {
                    if page != .intro && page != .done {
                        SwiftUI.Button { go(Page(rawValue: page.rawValue - 1) ?? .intro) } label: {
                            Image(systemName: "chevron.left").font(.headline)
                        }
                    }
                    Spacer()
                    SetupProgressDots(count: Page.allCases.count, current: page.rawValue)
                    Spacer()
                    if page != .intro && page != .done {
                        Image(systemName: "chevron.left").font(.headline).hidden()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)

                Group {
                    switch page {
                    case .intro: intro
                    case .wifi: wifi
                    case .developerMode: developerMode
                    case .start: start
                    case .code: code
                    case .done: done
                    }
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
                .id(page)
            }
        }
        .navigationTitle(NSLocalizedString("Pair a Friend's iPhone", comment: ""))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: session.pin) { pin in
            if pin != nil, page.rawValue < Page.code.rawValue { go(.code) }
        }
        .onChange(of: session.outcome) { outcome in
            if case .savedForOther = outcome {
                go(.done)
                Celebration.show(title: NSLocalizedString("Paired!", comment: ""),
                                 message: NSLocalizedString("Their pairing file is saved. Send it to them so they can import it.", comment: ""))
            }
        }
        .onDisappear { session.stop() }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let shareURL { ActivityViewController(items: [shareURL]) }
        }
    }

    private func go(_ next: Page) {
        withAnimation(.easeInOut(duration: 0.3)) { page = next }
    }

    private var intro: some View {
        SetupPage(icon: "iphone.and.arrow.forward", tint: .green,
                  title: NSLocalizedString("Pair a Friend's iPhone", comment: ""),
                  subtitle: NSLocalizedString("Make a pairing file for someone else's iPhone, right from yours. They can then use SideStore or StikDebug without a computer.", comment: ""),
                  primary: SetupAction(title: NSLocalizedString("Get Started", comment: "")) { go(.wifi) }) {
            VStack(alignment: .leading, spacing: 18) {
                SetupBullet(icon: "wifi", tint: .blue,
                            title: NSLocalizedString("Same Wi-Fi", comment: ""),
                            detail: NSLocalizedString("Both iPhones need to be on the same Wi-Fi network.", comment: ""))
                SetupBullet(icon: "hammer.fill", tint: .orange,
                            title: NSLocalizedString("Developer Mode on their iPhone", comment: ""),
                            detail: NSLocalizedString("Their iPhone needs Developer Mode turned on. We'll show you where.", comment: ""))
                SetupBullet(icon: "number.square.fill", tint: .green,
                            title: NSLocalizedString("A 6-digit code", comment: ""),
                            detail: NSLocalizedString("Your iPhone shows a code. They type it on their iPhone, and you're done.", comment: ""))
                SetupBullet(icon: "lock.shield.fill", tint: .purple,
                            title: NSLocalizedString("Only pair people you trust", comment: ""),
                            detail: NSLocalizedString("A pairing file lets whoever has it install apps and read device info on that iPhone. Delete it once they have it.", comment: ""))
            }
            .padding(18)
            .glassCard(cornerRadius: 24)
        }
    }

    private var wifi: some View {
        SetupPage(icon: "wifi", tint: .blue,
                  title: NSLocalizedString("Join the Same Wi-Fi", comment: ""),
                  subtitle: NSLocalizedString("Put both iPhones on the same Wi-Fi network and keep them close together.", comment: ""),
                  primary: SetupAction(title: NSLocalizedString("Both Are on Wi-Fi", comment: "")) { go(.developerMode) }) {
            VStack(alignment: .leading, spacing: 14) {
                NumberedStep(number: 1, text: NSLocalizedString("On both iPhones, open Settings › Wi-Fi and join the same network.", comment: ""), tint: .blue)
                NumberedStep(number: 2, text: NSLocalizedString("Avoid guest or school networks. They often block devices from seeing each other.", comment: ""), tint: .blue)
                NumberedStep(number: 3, text: NSLocalizedString("No shared Wi-Fi? Turn on Personal Hotspot on one iPhone and join it from the other.", comment: ""), tint: .blue)
            }
            .padding(18)
            .glassCard(cornerRadius: 24)
        }
    }

    private var developerMode: some View {
        SetupPage(icon: "hammer.fill", tint: .orange,
                  title: NSLocalizedString("Developer Mode", comment: ""),
                  subtitle: NSLocalizedString("On their iPhone, turn on Developer Mode. It only takes a restart.", comment: ""),
                  primary: SetupAction(title: NSLocalizedString("It's On", comment: "")) { go(.start) }) {
            VStack(alignment: .leading, spacing: 14) {
                NumberedStep(number: 1, text: NSLocalizedString("On their iPhone, open Settings › Privacy & Security.", comment: ""), tint: .orange)
                NumberedStep(number: 2, text: NSLocalizedString("Scroll to the bottom and tap Developer Mode.", comment: ""), tint: .orange)
                NumberedStep(number: 3, text: NSLocalizedString("Turn it on and tap Restart.", comment: ""), tint: .orange)
                NumberedStep(number: 4, text: NSLocalizedString("After it restarts, unlock it and tap Turn On, then enter the passcode.", comment: ""), tint: .orange)
            }
            .padding(18)
            .glassCard(cornerRadius: 24)

            Label(NSLocalizedString("Don't see Developer Mode? iOS hides it until a developer-signed app has been installed once, for example SideStore installed from a computer. Without it, their iPhone can't be paired this way.", comment: ""),
                  systemImage: "info.circle")
                .font(.footnote)
                .foregroundColor(.secondary)
                .padding(.top, 4)
        }
    }

    private var start: some View {
        SetupPage(icon: "antenna.radiowaves.left.and.right", tint: .green,
                  title: NSLocalizedString("Start Pairing", comment: ""),
                  subtitle: NSLocalizedString("Your iPhone will show up on theirs as a device they can pair with.", comment: ""),
                  primary: SetupAction(title: session.isRunning ? NSLocalizedString("Waiting for Their iPhone…", comment: "") : NSLocalizedString("Start", comment: ""),
                                       enabled: !session.isRunning, busy: session.isRunning) { session.start() },
                  secondary: session.isRunning ? SetupAction(title: NSLocalizedString("Stop", comment: "")) { session.stop() } : nil) {
            VStack(alignment: .leading, spacing: 14) {
                NumberedStep(number: 1, text: NSLocalizedString("Tap Start. Allow Local Network access if your iPhone asks.", comment: ""))
                NumberedStep(number: 2, text: NSLocalizedString("On their iPhone, open Settings › Privacy & Security › Developer Mode.", comment: ""))
                NumberedStep(number: 3, text: NSLocalizedString("Under the pairing section, they tap the entry for SideStore.", comment: ""))
                NumberedStep(number: 4, text: NSLocalizedString("A code appears here as soon as they tap it.", comment: ""))
            }
            .padding(18)
            .glassCard(cornerRadius: 24)
            PairingStatusCard(session: session)
        }
    }

    private var code: some View {
        SetupPage(icon: "number.square.fill", tint: .green,
                  title: NSLocalizedString("Enter This Code", comment: ""),
                  subtitle: NSLocalizedString("Have them type this code on their iPhone. Keep SideStore open until it finishes.", comment: ""),
                  secondary: SetupAction(title: NSLocalizedString("Cancel", comment: "")) {
                      session.stop()
                      go(.start)
                  }) {
            PairingCodeCard(session: session, caption: NSLocalizedString("Type this on their iPhone", comment: ""))
            PairingStatusCard(session: session)
        }
    }

    private var done: some View {
        let saved: (URL, String)? = {
            if case .savedForOther(let url, let name) = session.outcome { return (url, name) }
            return nil
        }()
        return SetupPage(icon: "checkmark.seal.fill", tint: .green,
                         title: NSLocalizedString("All Done", comment: ""),
                         subtitle: saved.map { String(format: NSLocalizedString("%@ is paired. Send them the pairing file.", comment: ""), $0.1) }
                            ?? NSLocalizedString("Their iPhone is paired.", comment: ""),
                         primary: SetupAction(title: NSLocalizedString("Send Pairing File", comment: ""), enabled: saved != nil) {
                             shareURL = saved?.0
                         },
                         secondary: SetupAction(title: NSLocalizedString("Pair Another iPhone", comment: "")) { go(.intro) }) {
            VStack(alignment: .leading, spacing: 14) {
                NumberedStep(number: 1, text: NSLocalizedString("Tap Send Pairing File and AirDrop it to them.", comment: ""))
                NumberedStep(number: 2, text: NSLocalizedString("In SideStore on their iPhone: Settings › Pairing File Management › Import. In StikDebug, use its Import Pairing File option.", comment: ""))
                NumberedStep(number: 3, text: NSLocalizedString("A copy stays in Files › Friends' Pairing Files. Delete it once they have it.", comment: ""))
            }
            .padding(18)
            .glassCard(cornerRadius: 24)
        }
    }
}
#endif

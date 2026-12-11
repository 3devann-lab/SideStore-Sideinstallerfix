//
//  AppLock.swift
//  SideStore
//

#if os(iOS)
import UIKit
import SwiftUI
import LocalAuthentication

extension UserDefaults {
    var appLockEnabled: Bool {
        get { bool(forKey: "appLockEnabled") }
        set { set(newValue, forKey: "appLockEnabled") }
    }
}

@MainActor
final class AppLock: ObservableObject {
    static let shared = AppLock()

    enum Problem: Equatable {
        case lockedOut
        case unavailable
        case failed(String)
    }

    @Published private(set) var isUnlocked = false
    @Published private(set) var isAuthenticating = false
    @Published var problem: Problem?

    private var lockWindow: UIWindow?
    private var coverWindow: UIWindow?
    private var pending: [() -> Void] = []

    private init() {}

    var isEnabled: Bool { UserDefaults.standard.appLockEnabled }

    var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .touchID: return "Touch ID"
        case .faceID: return "Face ID"
        default:
            if #available(iOS 17.0, *), context.biometryType == .opticID { return "Optic ID" }
            return "Face ID"
        }
    }

    var biometryIcon: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .touchID: return "touchid"
        default:
            if #available(iOS 17.0, *), context.biometryType == .opticID { return "opticid" }
            return "faceid"
        }
    }

    func canUseBiometrics() -> (Bool, String?) {
        let context = LAContext()
        var error: NSError?
        let ok = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return (ok, error?.localizedDescription)
    }

    func whenUnlocked(_ action: @escaping () -> Void) {
        if !isEnabled || isUnlocked {
            action()
        } else {
            pending.append(action)
        }
    }

    func sceneDidConnect(_ scene: UIWindowScene) {
        guard isEnabled else {
            isUnlocked = true
            return
        }
        isUnlocked = false
        showLock(in: scene)
    }

    func sceneWillResignActive(_ scene: UIWindowScene) {
        guard isEnabled, !isAuthenticating, lockWindow == nil else { return }
        showCover(in: scene)
    }

    func sceneDidEnterBackground(_ scene: UIWindowScene) {
        guard isEnabled else { return }
        isUnlocked = false
        showLock(in: scene)
    }

    func sceneDidBecomeActive(_ scene: UIWindowScene) {
        hideCover()
        guard isEnabled else {
            isUnlocked = true
            return
        }
        if !isUnlocked {
            showLock(in: scene)
            if !isAuthenticating { authenticate() }
        }
    }

    func authenticate() {
        guard !isAuthenticating else { return }
        let context = LAContext()
        context.localizedFallbackTitle = ""
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            problem = (error as? LAError)?.code == .biometryLockout ? .lockedOut : .unavailable
            return
        }
        isAuthenticating = true
        problem = nil
        let reason = NSLocalizedString("Unlock SideStore", comment: "")
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, error in
            Task { @MainActor in
                self.isAuthenticating = false
                if success {
                    self.unlock()
                    return
                }
                switch (error as? LAError)?.code {
                case .biometryLockout: self.problem = .lockedOut
                case .biometryNotAvailable, .biometryNotEnrolled: self.problem = .unavailable
                case .userCancel, .systemCancel, .appCancel: self.problem = nil
                default: self.problem = .failed(error?.localizedDescription ?? "")
                }
            }
        }
    }

    func verifyOnce(reason: String, completion: @escaping (Bool, String?) -> Void) {
        let context = LAContext()
        context.localizedFallbackTitle = ""
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            completion(false, error?.localizedDescription)
            return
        }
        isAuthenticating = true
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, error in
            Task { @MainActor in
                self.isAuthenticating = false
                completion(success, error?.localizedDescription)
            }
        }
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.appLockEnabled = enabled
        if enabled { isUnlocked = true }
    }

    private func unlock() {
        isUnlocked = true
        problem = nil
        guard let window = lockWindow else { return }
        UIView.animate(withDuration: 0.3, animations: {
            window.alpha = 0
            window.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
        }, completion: { _ in
            window.isHidden = true
            if self.lockWindow === window { self.lockWindow = nil }
        })
        let actions = pending
        pending.removeAll()
        actions.forEach { $0() }
    }

    private func showLock(in scene: UIWindowScene) {
        hideCover()
        if let lockWindow, lockWindow.windowScene === scene {
            lockWindow.alpha = 1
            lockWindow.transform = .identity
            lockWindow.isHidden = false
            return
        }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 2
        let host = UIHostingController(rootView: AppLockScreen(lock: self))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.makeKeyAndVisible()
        lockWindow = window
    }

    private func showCover(in scene: UIWindowScene) {
        guard coverWindow == nil else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let controller = UIViewController()
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        blur.frame = controller.view.bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.addSubview(blur)
        window.rootViewController = controller
        window.isHidden = false
        coverWindow = window
    }

    private func hideCover() {
        coverWindow?.isHidden = true
        coverWindow = nil
    }
}

struct AppLockScreen: View {
    @ObservedObject var lock: AppLock

    var body: some View {
        ZStack {
            SideStoreBackground()
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            VStack(spacing: 22) {
                Spacer()
                Image(systemName: "lock.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 96, height: 96)
                    .background(Circle().fill(LinearGradient(colors: [Color.sideStorePrimary, Color.sideStorePrimary.opacity(0.6)], startPoint: .top, endPoint: .bottom)))
                    .shadow(color: Color.sideStorePrimary.opacity(0.5), radius: 24)
                Text(NSLocalizedString("SideStore is Locked", comment: ""))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text(message)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
                SwiftUI.Button {
                    lock.authenticate()
                } label: {
                    Label(String(format: NSLocalizedString("Unlock with %@", comment: ""), lock.biometryName), systemImage: lock.biometryIcon)
                        .font(.headline)
                        .frame(maxWidth: 320)
                        .padding(.vertical, 6)
                }
                .glassButton(prominent: true)
                .disabled(lock.isAuthenticating)
                .padding(.bottom, 40)
            }
        }
    }

    private var message: String {
        switch lock.problem {
        case .lockedOut:
            return String(format: NSLocalizedString("%@ is locked after too many tries. Lock your iPhone, unlock it with your passcode, then come back. SideStore itself never asks for a passcode.", comment: ""), lock.biometryName)
        case .unavailable:
            return String(format: NSLocalizedString("%@ is turned off or not set up on this iPhone. Turn it back on in Settings › Face ID & Passcode to open SideStore.", comment: ""), lock.biometryName)
        case .failed(let text):
            return text.isEmpty ? NSLocalizedString("That didn't work. Try again.", comment: "") : text
        case .none:
            return String(format: NSLocalizedString("Only %@ can open SideStore. There is no passcode option.", comment: ""), lock.biometryName)
        }
    }
}

struct AppLockSettingsView: View {
    @ObservedObject private var lock = AppLock.shared
    @State private var enabled = UserDefaults.standard.appLockEnabled
    @State private var showWarning = false
    @State private var errorText: String?

    var body: some View {
        ToolScreen(NSLocalizedString("App Lock", comment: "")) {
            ToolSection(NSLocalizedString("Lock SideStore", comment: ""), icon: lock.biometryIcon) {
                Toggle(String(format: NSLocalizedString("Require %@", comment: ""), lock.biometryName), isOn: Binding(
                    get: { enabled },
                    set: { newValue in newValue ? (showWarning = true) : turnOff() }
                ))
                Text(String(format: NSLocalizedString("SideStore locks when you leave it and only %@ can unlock it. There's no passcode button inside SideStore.", comment: ""), lock.biometryName))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            ToolSection(NSLocalizedString("Before you turn it on", comment: ""), icon: "exclamationmark.triangle.fill") {
                SetupBullet(icon: "hand.raised.fill", tint: .orange, title: NSLocalizedString("Too many tries", comment: ""), detail: String(format: NSLocalizedString("After 5 failed scans, %@ pauses. Unlock your iPhone with its passcode and it works in SideStore again.", comment: ""), lock.biometryName))
                SetupBullet(icon: "xmark.octagon.fill", tint: .red, title: NSLocalizedString("Turning it off in Settings", comment: ""), detail: String(format: NSLocalizedString("If you turn %@ off or reset it in Settings, SideStore stays locked. The only way back in is deleting and reinstalling it, which erases its data.", comment: ""), lock.biometryName))
                SetupBullet(icon: "eye.slash.fill", tint: .blue, title: NSLocalizedString("Privacy", comment: ""), detail: NSLocalizedString("SideStore is blurred in the app switcher while locked.", comment: ""))
            }
        }
        .alert(NSLocalizedString("Turn On App Lock?", comment: ""), isPresented: $showWarning) {
            SwiftUI.Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) {}
            SwiftUI.Button(NSLocalizedString("Turn On", comment: "")) { turnOn() }
        } message: {
            Text(String(format: NSLocalizedString("Only %@ will open SideStore. If %@ is turned off later, you'll have to reinstall SideStore to get back in.", comment: ""), lock.biometryName, lock.biometryName))
        }
        .alert(NSLocalizedString("App Lock", comment: ""), isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(errorText ?? "")
        }
    }

    private func turnOn() {
        let (ok, reason) = lock.canUseBiometrics()
        guard ok else {
            errorText = reason ?? String(format: NSLocalizedString("Set up %@ in Settings first.", comment: ""), lock.biometryName)
            return
        }
        lock.verifyOnce(reason: NSLocalizedString("Confirm it's you to turn on App Lock", comment: "")) { success, message in
            if success {
                lock.setEnabled(true)
                enabled = true
            } else if let message {
                errorText = message
            }
        }
    }

    private func turnOff() {
        lock.verifyOnce(reason: NSLocalizedString("Confirm it's you to turn off App Lock", comment: "")) { success, message in
            if success {
                lock.setEnabled(false)
                enabled = false
            } else if let message {
                errorText = message
            }
        }
    }
}
#endif

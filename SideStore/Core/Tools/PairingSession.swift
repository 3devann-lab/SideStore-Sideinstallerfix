//
//  PairingSession.swift
//  SideStore
//

#if os(iOS)
import Combine
import SwiftUI
import UserNotifications
import Minimuxer

@MainActor
final class PairingSession: ObservableObject {
    enum Target {
        case thisDevice
        case otherDevice
    }

    enum Outcome: Equatable {
        case activated
        case savedForOther(URL, String)
        case failed(String)
    }

    let target: Target
    let pairing = WirelessPairViewModel()
    @Published private(set) var outcome: Outcome?
    @Published private(set) var activating = false
    @Published var usePiP = true

    private var cancellables = Set<AnyCancellable>()

    init(target: Target) {
        self.target = target
        pairing.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        pairing.$pinCode
            .removeDuplicates()
            .sink { [weak self] pin in
                guard let self, let pin else { return }
                Task { @MainActor in self.received(pin: pin) }
            }
            .store(in: &cancellables)
        pairing.$pairedDevice
            .compactMap { $0 }
            .sink { [weak self] device in
                Task { @MainActor in self?.finished(device) }
            }
            .store(in: &cancellables)
        pairing.$errorMessage
            .compactMap { $0 }
            .sink { message in
                PairingCodePiP.shared.finish()
                Task { @MainActor in
                    LiveActivityManager.shared.finish(title: NSLocalizedString("Pairing failed", comment: ""), detail: message, failed: true)
                }
            }
            .store(in: &cancellables)
    }

    var isRunning: Bool { pairing.isAdvertising }
    var pin: String? { pairing.pinCode }

    var hostName: String {
        UIDevice.current.name
    }

    func start() {
        outcome = nil
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        if usePiP {
            let caption = target == .thisDevice
                ? NSLocalizedString("Type this in Settings", comment: "")
                : NSLocalizedString("Type this on their iPhone", comment: "")
            PairingCodePiP.shared.prepare(caption: caption)
        }
        if !pairing.isAdvertising { pairing.togglePairing() }
    }

    func stop() {
        if pairing.isAdvertising { pairing.stopPairing() }
        PairingCodePiP.shared.finish()
        if outcome == nil { LiveActivityManager.shared.cancel() }
    }

    func openDeveloperMode() {
        if usePiP { PairingCodePiP.shared.start() }
        if let url = URL(string: "App-prefs:Privacy&path=DEVELOPER_MODE"), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func received(pin: String) {
        if usePiP { PairingCodePiP.shared.show(code: pin) }
        LiveActivityManager.shared.start(.pairing,
                                         title: NSLocalizedString("Pairing code", comment: ""),
                                         detail: target == .thisDevice
                                            ? NSLocalizedString("Type this in Settings › Privacy & Security", comment: "")
                                            : NSLocalizedString("Type this on their iPhone", comment: ""),
                                         code: pin)
        guard target == .thisDevice else { return }
        let content = UNMutableNotificationContent()
        content.title = NSLocalizedString("SideStore pairing code", comment: "")
        content.body = String(format: NSLocalizedString("Type %@ into the prompt in Settings.", comment: ""), pin)
        content.sound = .default
        let request = UNNotificationRequest(identifier: "SideStore.PairingCode", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func finished(_ device: MinimuxerPairedDevice) {
        PairingCodePiP.shared.finish(message: NSLocalizedString("Paired ✓", comment: ""))
        LiveActivityManager.shared.finish(title: NSLocalizedString("Paired", comment: ""), detail: device.name, failed: false)
        SideloadStats.shared.record(.pairing)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["SideStore.PairingCode"])
        switch target {
        case .thisDevice:
            activate(path: device.pairingFilePath)
        case .otherDevice:
            let url = Self.saveForFriend(URL(fileURLWithPath: device.pairingFilePath), name: device.name)
            outcome = .savedForOther(url, device.name)
            pairing.isShareSheetPresented = false
        }
    }

    private func activate(path: String) {
        activating = true
        pairing.isShareSheetPresented = false
        Task { @MainActor in
            defer { activating = false }
            do {
                let url = URL(fileURLWithPath: path)
                PairingFileManager.shared.preferredProtocol = .rppairing
                try PairingFileManager.shared.importPairingFile(from: url, preferred: .rppairing)
                guard let content = PairingFileManager.shared.fetchPairingFile(for: .rppairing) else {
                    throw DeveloperModeError.noPairingFile
                }
                try await AppBootManager.shared.startMinimuxer(pairingFile: content)
                PairingRepair.shared.markHealthy()
                outcome = .activated
            } catch {
                outcome = .failed(String(format: NSLocalizedString("Saved the pairing file but couldn't start with it: %@", comment: ""), error.localizedDescription))
            }
        }
    }

    static var friendsFolder: URL {
        FileOps.documents.appendingPathComponent("Friends' Pairing Files", isDirectory: true)
    }

    private static func saveForFriend(_ source: URL, name: String) -> URL {
        let fm = FileManager.default
        try? fm.createDirectory(at: friendsFolder, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let destination = FileOps.uniqueURL(friendsFolder.appendingPathComponent("\(safe).\(source.pathExtension.isEmpty ? "plist" : source.pathExtension)"))
        do {
            try fm.moveItem(at: source, to: destination)
            return destination
        } catch {
            return source
        }
    }
}
#endif

//
//  PairingRepair.swift
//  SideStore
//

import Foundation
import Minimuxer
import MinimuxerCommon

@MainActor
final class PairingRepair: ObservableObject {
    static let shared = PairingRepair()

    @Published private(set) var needsRepair = false
    @Published private(set) var reason: String?

    private init() {}

    func record(_ result: Result<Bool, MinimuxerError>) {
        switch result {
        case .success:
            markHealthy()
        case .failure(let error):
            if case .invalidPairing(_, let message) = error {
                needsRepair = true
                reason = message
            } else if AppBootManager.shared.needsPairingPrompt, PairingFileManager.shared.hasPairingFile() {
                needsRepair = true
                reason = error.localizedDescription
            }
        }
    }

    func markHealthy() {
        needsRepair = false
        reason = nil
        AppBootManager.shared.needsPairingPrompt = false
    }
}

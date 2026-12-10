//
//  SignInProgress.swift
//  SideStore
//

import Foundation
import SideSign

extension Notification.Name {
    static let signInProgressDidChange = Notification.Name("SideStore.signInProgressDidChange")
}

enum SignInProgress {
    static let textKey = "text"
    static let maxAttempts = 5

    enum Step: Int, CaseIterable {
        case anisette = 1
        case apple
        case teams
        case certificate
        case device

        var title: String {
            switch self {
            case .anisette:    return NSLocalizedString("Getting anisette data", comment: "")
            case .apple:       return NSLocalizedString("Signing in to Apple", comment: "")
            case .teams:       return NSLocalizedString("Loading your developer team", comment: "")
            case .certificate: return NSLocalizedString("Checking your signing certificate", comment: "")
            case .device:      return NSLocalizedString("Registering this device", comment: "")
            }
        }
    }

    static func report(_ step: Step, detail: String? = nil, attempt: Int = 1) {
        var text = String(format: NSLocalizedString("Step %d of %d: %@", comment: ""), step.rawValue, Step.allCases.count, step.title)
        if let detail, !detail.isEmpty {
            text += " (\(detail))"
        }
        if attempt > 1 {
            text += "\n" + String(format: NSLocalizedString("Attempt %d of %d", comment: ""), attempt, maxAttempts)
        }
        post(text)
    }

    static func reportRetry(_ step: Step, reason: String, nextAttempt: Int, delay: Int) {
        let text = String(format: NSLocalizedString("Step %d of %d: %@\n%@. Trying again in %ds (attempt %d of %d).", comment: ""),
                          step.rawValue, Step.allCases.count, step.title, reason, delay, nextAttempt, maxAttempts)
        post(text)
    }

    static func clear() {
        post(nil)
    }

    private static func post(_ text: String?) {
        if let text { debugLog("[SignInProgress] \(text.replacingOccurrences(of: "\n", with: " | "))") }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .signInProgressDidChange, object: nil,
                                            userInfo: text.map { [textKey: $0] } ?? [:])
        }
    }
}

enum SignInRetryPolicy {
    static let freshIdentityCodes: Set<Int> = [-22410, -45061, -45054, -80046]
    static let fatalCodes: Set<Int> = [
        GrandSlamAuthErrorCodes.incorrectCredentials,
        GrandSlamAuthErrorCodes.appSpecificPasswordRequired,
        GrandSlamAuthErrorCodes.appSpecificPasswordRequiredFallback,
        GrandSlamAuthErrorCodes.incorrectVerificationCode,
        GrandSlamAuthErrorCodes.tooManyCodesRequested,
        GrandSlamAuthErrorCodes.tooManyAttempts,
        GrandSlamAuthErrorCodes.rateLimited,
        -23782
    ]

    static func retryReason(for error: Error) -> String? {
        if error is CancellationError { return nil }

        if let portalError = error as? DeveloperPortalError {
            switch portalError {
            case .invalidAnisetteData:
                return NSLocalizedString("Apple rejected the anisette data", comment: "")
            case .authenticationHandshakeFailed:
                return NSLocalizedString("Apple's sign-in handshake failed", comment: "")
            case .unknown:
                return NSLocalizedString("Apple returned an unknown error", comment: "")
            default:
                return nil
            }
        }

        if let serverError = error as? ServerError {
            switch serverError {
            case .underlyingError(let code, _):
                if fatalCodes.contains(code) { return nil }
                if freshIdentityCodes.contains(code) {
                    return String(format: NSLocalizedString("Apple refused this anisette identity (%d)", comment: ""), code)
                }
                return String(format: NSLocalizedString("Apple returned error %d", comment: ""), code)
            default:
                return NSLocalizedString("Apple sent an unexpected response", comment: "")
            }
        }

        if let anisetteError = error as? SideSign.AnisetteError {
            switch anisetteError {
            case .modeNotConfigured, .appGroupContainerNotFound, .invalidServerSourceURL, .invalidURL,
                 .missingODAEntry, .missingRequiredLibs, .sha256Mismatch:
                return nil
            default:
                return NSLocalizedString("The anisette server didn't answer properly", comment: "")
            }
        }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch URLError.Code(rawValue: nsError.code) {
            case .timedOut:
                return NSLocalizedString("The server took too long to answer", comment: "")
            case .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost,
                 .dnsLookupFailed, .secureConnectionFailed, .badServerResponse, .cannotLoadFromNetwork,
                 .resourceUnavailable, .internationalRoamingOff, .dataNotAllowed, .callIsActive:
                return NSLocalizedString("The network connection failed", comment: "")
            default:
                return nil
            }
        }

        return nil
    }

    static func needsFreshIdentity(_ error: Error) -> Bool {
        if case .underlyingError(let code, _)? = error as? ServerError {
            return freshIdentityCodes.contains(code)
        }
        return false
    }

    static func delay(forAttempt attempt: Int) -> Int {
        min(2 * attempt, 8)
    }
}

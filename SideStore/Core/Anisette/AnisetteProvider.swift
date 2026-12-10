//
//  AnisetteProvider.swift
//  SideStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

enum AnisetteProvider {
    static func fetch(handler: AnisetteServerHandler? = nil, overrideServers: [URL]? = nil) async throws -> ALTAnisetteData {
        if UserDefaults.standard.useOnDeviceAnisette {
            debugLog("[AnisetteProvider] Fetching anisette via On-Device Anisette (ODA)...")
            return try await OnDeviceAnisetteManager.shared.fetchAnisetteData()
        } else {
            debugLog("[AnisetteProvider] Fetching anisette via remote server...")
            return try await fetchRemote(handler: handler, overrideServers: overrideServers)
        }
    }

    static func macFallbackServers(after failed: String?) -> [URL] {
        let order = AppConstants.Anisette.Servers.macADIOrder
        let failedHost = failed.flatMap { URL(string: $0)?.host?.lowercased() }
        let start = failedHost.flatMap { order.firstIndex(of: $0) }.map { $0 + 1 } ?? 0
        let rotated = Array(order[start...]) + Array(order[..<start])
        return rotated
            .filter { $0 != failedHost }
            .compactMap { URL(string: "https://\($0)") }
    }

    private static func fetchRemote(handler: AnisetteServerHandler? = nil, overrideServers: [URL]? = nil) async throws -> ALTAnisetteData {
        let servers: [URL]
        let startIndex: Int
        if let overrideServers, !overrideServers.isEmpty {
            servers = overrideServers
            startIndex = 0
        } else {
            let serverUrlStrings = await AnisetteServersManager.shared.getActiveServerURLs()
            servers = serverUrlStrings.compactMap { URL(string: $0) }
            let lastServer = UserDefaults.standard.menuAnisetteURL
            startIndex = servers.firstIndex(where: { $0.absoluteString == lastServer }) ?? 0
        }
        guard !servers.isEmpty else {
            throw AnisetteError.noServersConfigured
        }

        let provider = SideSign.AnisetteDataManager.shared
        let existingBlob = AnisetteConfigManager.shared.anisetteAdiBlob.flatMap { Data(base64Encoded: $0) }
        let identifier = await AnisetteConfigManager.shared.resolveDeviceIdentifier()
        let headers = await AnisetteConfigManager.shared.makeRequestHeaders()

        let (anisetteData, newAdiBlob) = try await provider.fetchAnisetteDataWithFailover(
            servers: (UserDefaults.standard.disableAnisetteRotation && overrideServers == nil) ? [servers[startIndex]] : servers,
            startIndex: startIndex,
            identifier: identifier,
            existingAdiBlob: existingBlob,
            headers: headers,
            onError: { error in
                if let anisetteError = error as? SideSign.AnisetteError,
                   case .outdatedV1Server(let serverURL, _) = anisetteError {
                    if UserDefaults.standard.defaultServerURL == serverURL.absoluteString {
                        return true
                    }
                    if let handler = handler {
                        let shouldContinue = try await handler.warnOutdatedAnisetteServer()
                        if shouldContinue {
                            UserDefaults.standard.defaultServerURL = serverURL.absoluteString
                        }
                        return shouldContinue
                    }
                }
                return false
            },
            onSuccess: { successfulServer in
                UserDefaults.standard.menuAnisetteURL = successfulServer.absoluteString
                debugLog("[AnisetteProvider] Successfully fetched Anisette data from \(successfulServer.absoluteString)")
            }
        )

        if let freshBlob = newAdiBlob {
            AnisetteConfigManager.shared.anisetteAdiBlob = freshBlob.base64EncodedString()
        }

        return anisetteData
    }
}

//  
//  URLHandler.swift
//  SideStore
//
//  Created by Magesh K on 2/7/26.
//  Copyright © 2026 SideStore. All rights reserved.

@preconcurrency import UIKit

@MainActor
class URLHandler {
    static let shared = URLHandler()
    
    private init() {}
    
    @discardableResult
    func handle(_ url: URL) -> Bool {
        debugLog("[URLHandler] handle(_:) called with URL: \(url.absoluteString)")
        if url.isFileURL {
            return FileImportHandler.shared.handle(fileURL: url)
        }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            debugLog("[URLHandler] Failed to parse URLComponents for \(url)")
            return false
        }
        guard let host = components.host?.lowercased() else {
            debugLog("[URLHandler] Host is nil for \(url)")
            return false
        }
        debugLog("[URLHandler] Matched host: \(host), path: \(url.path.lowercased())")
        
        switch host {
        case "appbackupresponse":
            let result: Result<Void, Error>
            switch url.path.lowercased() {
            case "/success": 
                result = .success(())
            case "/failure":
                let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name] = $1.value } ?? [:]
                guard
                    let errorDomain = queryItems["errorDomain"],
                    let errorCodeString = queryItems["errorCode"], let errorCode = Int(errorCodeString),
                    let errorDescription = queryItems["errorDescription"]
                else { return false }
                
                let error = NSError(domain: errorDomain, code: errorCode, userInfo: [NSLocalizedDescriptionKey: errorDescription])
                result = .failure(error)
                
            default: 
                return false
            }
            
            Task {
                NotificationCenter.default.post(name: AppDelegate.appBackupDidFinish, object: nil, userInfo: [AppDelegate.appBackupResultKey: result])
            }
            return true
            
        case "install":
            let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            guard let downloadURLString = queryItems["url"], let downloadURL = URL(string: downloadURLString) else { return false }
            
            Task {
                NotificationCenter.default.post(name: AppDelegate.importAppDeepLinkNotification, object: nil, userInfo: [AppDelegate.importAppDeepLinkURLKey: downloadURL])
            }
            return true
            
        case "source":
            let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            guard let sourceURLString = queryItems["url"], let sourceURL = URL(string: sourceURLString) else { return false }
            
            Task {
                NotificationCenter.default.post(name: AppDelegate.addSourceDeepLinkNotification, object: nil, userInfo: [AppDelegate.addSourceDeepLinkURLKey: sourceURL])
            }
            return true
            
        case "pairing":
            let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            guard let callbackTemplate = queryItems["urlname"]?.removingPercentEncoding ?? queryItems["urlName"]?.removingPercentEncoding else { return false }
            
            Task {
                ExportPairingFileHandler.handle(urlname: callbackTemplate)
            }
            return true
            
        case "certificate":
            let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            guard let callbackTemplate = queryItems["callback_template"]?.removingPercentEncoding else { return false }
            
            Task {
                ExportCertificateDialog.present(callbackTemplate: callbackTemplate)
            }
            return true
            
        #if os(iOS)
        case "refresh", "jit", "location", "scripts", "script", "wrapped", "doctor":
            let queryItems = components.queryItems?.reduce(into: [String: String]()) { $0[$1.name.lowercased()] = $1.value } ?? [:]
            AppLock.shared.whenUnlocked {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self.handleToolLink(host, query: queryItems)
                }
            }
            return true
        #endif

        default:
            return false
        }
    }

    #if os(iOS)
    private func handleToolLink(_ host: String, query: [String: String]) {
        let presenter = UIGlass.topViewController()
        switch host {
        case "refresh":
            SmartRefresh.forceNext = true
            Task { @MainActor in await SmartRefresh.runIfNeeded() }
        case "jit":
            ToolsPresenter.present(JITToolView(preselectedBundleID: query["bundleid"] ?? query["id"]), from: presenter)
        case "location":
            if query["action"]?.lowercased() == "stop" {
                Task {
                    do {
                        try await LocationSimulator.shared.clear()
                        await MainActor.run {
                            if let presenter = UIGlass.topViewController() {
                                ToastView(text: NSLocalizedString("Location back to real GPS", comment: ""), detailText: nil).show(in: presenter)
                            }
                        }
                    } catch {
                        await MainActor.run {
                            if let presenter = UIGlass.topViewController() {
                                ToastView(text: NSLocalizedString("Couldn't stop location", comment: ""), detailText: error.localizedDescription).show(in: presenter)
                            }
                        }
                    }
                }
            } else {
                ToolsPresenter.present(LocationSpoofView(), from: presenter)
            }
        case "scripts":
            ToolsPresenter.present(ScriptsView(), from: presenter)
        case "script":
            if let name = query["name"], !name.isEmpty {
                _ = ScriptTriggers.runFromURL(named: name)
            } else {
                ToolsPresenter.present(ScriptsView(), from: presenter)
            }
        case "wrapped":
            SideloadWrappedPresenter.present(from: presenter)
        case "doctor":
            ToolsPresenter.present(InstallDoctorSettingsView(), from: presenter)
        default:
            break
        }
    }
    #endif
}

//
//  ToolsSettings.swift
//  SideStore
//

import Foundation

extension UserDefaults {
    var appIDLimitFallbackToMainProfile: Bool {
        get { object(forKey: "appIDLimitFallbackToMainProfile") as? Bool ?? true }
        set { set(newValue, forKey: "appIDLimitFallbackToMainProfile") }
    }

    var smartRefreshEnabled: Bool {
        get { object(forKey: "smartRefreshEnabled") as? Bool ?? true }
        set { set(newValue, forKey: "smartRefreshEnabled") }
    }

    var smartRefreshDays: Int {
        get { max(1, object(forKey: "smartRefreshDays") as? Int ?? 2) }
        set { set(newValue, forKey: "smartRefreshDays") }
    }

    var lastSmartRefreshDate: Date? {
        get { object(forKey: "lastSmartRefreshDate") as? Date }
        set { set(newValue, forKey: "lastSmartRefreshDate") }
    }

    var rememberAppleIDs: Bool {
        get { object(forKey: "rememberAppleIDs") as? Bool ?? true }
        set { set(newValue, forKey: "rememberAppleIDs") }
    }
}

enum IPAEntitlementsFile {
    static let name = "SideStoreEntitlements.plist"
}

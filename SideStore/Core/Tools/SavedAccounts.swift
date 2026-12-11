//
//  SavedAccounts.swift
//  SideStore
//

import Foundation
import Security

struct SavedAccount: Codable, Identifiable, Equatable {
    var appleID: String
    var name: String
    var teamName: String
    var lastUsed: Date

    var id: String { appleID.lowercased() }
}

enum SavedAccounts {
    private static let service = "SideStore.SavedAppleIDs"
    private static let listKey = "savedAppleIDs"

    static var pendingSwitch: (appleID: String, password: String)?

    static var all: [SavedAccount] {
        guard let data = UserDefaults.standard.data(forKey: listKey),
              let list = try? JSONDecoder().decode([SavedAccount].self, from: data) else { return [] }
        return list.sorted { $0.lastUsed > $1.lastUsed }
    }

    private static func store(_ list: [SavedAccount]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: listKey)
    }

    static func remember(appleID: String, password: String, name: String = "", teamName: String = "") {
        guard UserDefaults.standard.rememberAppleIDs, !appleID.isEmpty, !password.isEmpty else { return }
        setPassword(password, for: appleID)
        var list = all.filter { $0.id != appleID.lowercased() }
        let existing = all.first { $0.id == appleID.lowercased() }
        list.append(SavedAccount(appleID: appleID,
                                 name: name.isEmpty ? (existing?.name ?? "") : name,
                                 teamName: teamName.isEmpty ? (existing?.teamName ?? "") : teamName,
                                 lastUsed: Date()))
        store(list)
    }

    static func updateDetails(appleID: String, name: String, teamName: String) {
        var list = all
        guard let index = list.firstIndex(where: { $0.id == appleID.lowercased() }) else { return }
        list[index].name = name
        list[index].teamName = teamName
        list[index].lastUsed = Date()
        store(list)
    }

    static func forget(_ account: SavedAccount) {
        store(all.filter { $0.id != account.id })
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.id
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func password(for appleID: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: appleID.lowercased(),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func setPassword(_ password: String, for appleID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: appleID.lowercased()
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

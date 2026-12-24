// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import Foundation
import LocalAuthentication
import Security

/// Stores secrets as generic passwords in the Keychain, available after first unlock, kept as each
/// secret's ``SecretProtection`` says. Nothing here ever shows an authentication prompt: a secret
/// that needs the owner is read with the context of a ``SecretAccess`` they agreed through.
public struct KeychainSecretStore: SecretStore {
    public var service: String
    private let items: KeychainItems

    public init(service: String = "world.sree.minibook") {
        self.init(service: service, items: .live)
    }

    init(service: String, items: KeychainItems) {
        self.service = service
        self.items = items
    }

    /// SSH key descriptions are filed under a service of their own, so that listing them reads
    /// nothing else.
    private func service(for kind: SecretKey.Kind) -> String {
        kind == .sshKeyInfo ? "\(service).ssh-keys" : service
    }

    /// Matches the item whether or not it is in iCloud Keychain, and never asks for the owner.
    private func query(_ key: SecretKey, context: LAContext? = nil) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service(for: key.kind),
            kSecAttrAccount: key.account,
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: kSecAttrSynchronizableAny,
            kSecUseAuthenticationContext: context ?? AuthenticationContext.silent(),
        ]
    }

    public func secret(for key: SecretKey, access: SecretAccess?) throws -> String? {
        var query = query(key, context: access?.context?.current)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = items.copyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
        case errSecItemNotFound:
            return nil
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled:
            throw SecretStoreError.authenticationRequired
        default:
            throw SecretStoreError.storeFailure(code: status)
        }
    }

    public func setSecret(_ secret: String, for key: SecretKey, protection: SecretProtection, access: SecretAccess?) throws {
        var attributes: [CFString: Any] = [kSecAttrSynchronizable: protection.synchronizes, kSecValueData: Data(secret.utf8)]
        let accessible = protection.includedInBackups ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if protection.requiresUserPresence {
            guard let control = SecAccessControlCreateWithFlags(nil, accessible, .userPresence, nil) else {
                throw SecretStoreError.storeFailure(code: errSecParam)
            }
            attributes[kSecAttrAccessControl] = control
        } else {
            attributes[kSecAttrAccessible] = accessible
        }
        // In one step, so that a failure leaves the item as it was.
        let status = items.update(query(key, context: access?.context?.current) as CFDictionary, attributes as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            try add(attributes, for: key)
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled, errSecDuplicateItem:
            // One only the owner can change, or one in iCloud Keychain beside one that isn't.
            guard access == nil else {
                throw status == errSecDuplicateItem ? SecretStoreError.storeFailure(code: status) : .authenticationRequired
            }
            // Put back if the new one cannot be added, when it could be read without asking anyone.
            let previous = try storedItem(key)
            try removeSecret(for: key)
            do {
                try add(attributes, for: key)
            } catch {
                if let previous { _ = items.add(previous as CFDictionary, nil) }
                throw error
            }
        default:
            throw SecretStoreError.storeFailure(code: status)
        }
    }

    private func add(_ attributes: [CFString: Any], for key: SecretKey) throws {
        let item: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service(for: key.kind),
            kSecAttrAccount: key.account,
            kSecUseDataProtectionKeychain: true,
        ]
        let status = items.add(item.merging(attributes) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { throw SecretStoreError.storeFailure(code: status) }
    }

    /// The stored item for `key`, as attributes that add it again unchanged; `nil` when there is
    /// none, or its secret cannot be read without the owner.
    private func storedItem(_ key: SecretKey) throws -> [CFString: Any]? {
        var match = query(key)
        match[kSecReturnAttributes] = true
        match[kSecReturnData] = true
        match[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = items.copyMatching(match as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let found = result as? [CFString: Any], let data = found[kSecValueData] else { return nil }
            var item: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service(for: key.kind),
                kSecAttrAccount: key.account,
                kSecUseDataProtectionKeychain: true,
                kSecAttrSynchronizable: found[kSecAttrSynchronizable] ?? false,
                kSecValueData: data,
            ]
            if let control = found[kSecAttrAccessControl] {
                item[kSecAttrAccessControl] = control
            } else if let accessible = found[kSecAttrAccessible] {
                item[kSecAttrAccessible] = accessible
            }
            return item
        case errSecItemNotFound, errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled:
            return nil
        default:
            throw SecretStoreError.storeFailure(code: status)
        }
    }

    public func removeSecret(for key: SecretKey) throws {
        let status = items.delete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.storeFailure(code: status)
        }
    }

    public func revision(of key: SecretKey, access: SecretAccess?) throws -> SecretRevision? {
        // The Keychain unlocks a protected item also for its attributes. (A simulator does not.)
        var query = query(key, context: access?.context?.current)
        query[kSecReturnAttributes] = true
        query[kSecReturnPersistentRef] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = items.copyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            // An item saved again gets another date, and one removed in between another reference too.
            guard let found = result as? [CFString: Any],
                  let reference = found[kSecValuePersistentRef] as? Data, let modified = found[kSecAttrModificationDate] as? Date
            else { throw SecretStoreError.storeFailure(code: errSecInternalError) }
            return SecretRevision(id: "\(reference.base64EncodedString()) \(modified.timeIntervalSinceReferenceDate)")
        case errSecItemNotFound:
            return nil
        case errSecInteractionNotAllowed, errSecAuthFailed, errSecUserCanceled:
            throw SecretStoreError.authenticationRequired
        default:
            throw SecretStoreError.storeFailure(code: status)
        }
    }

    public func names(of kind: SecretKey.Kind) throws -> [String] {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service(for: kind),
            kSecUseDataProtectionKeychain: true,
            kSecAttrSynchronizable: kSecAttrSynchronizableAny,
            kSecUseAuthenticationContext: AuthenticationContext.silent(),
            kSecReturnAttributes: true,
            kSecMatchLimit: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = items.copyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            let prefix = SecretKey(appWide: kind, name: "").account
            let accounts = (result as? [[CFString: Any]] ?? []).compactMap { $0[kSecAttrAccount] as? String }
            return accounts.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
        case errSecItemNotFound:
            return []
        default:
            throw SecretStoreError.storeFailure(code: status)
        }
    }
}

/// The Keychain's own functions, which tests stand in for.
struct KeychainItems: Sendable {
    var copyMatching: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    var add: @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus
    var update: @Sendable (CFDictionary, CFDictionary) -> OSStatus
    var delete: @Sendable (CFDictionary) -> OSStatus

    static let live = KeychainItems(
        copyMatching: { SecItemCopyMatching($0, $1) }, add: { SecItemAdd($0, $1) }, update: { SecItemUpdate($0, $1) }, delete: { SecItemDelete($0) }
    )
}

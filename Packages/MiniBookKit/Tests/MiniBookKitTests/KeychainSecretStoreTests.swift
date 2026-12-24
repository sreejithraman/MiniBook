// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security
import Synchronization
import Testing
@testable import MiniBookKit

/// Items by account, as the Keychain keeps them: only the owner reads one behind an access control
/// that asks for them, and only the owner changes it, but anyone adds and deletes.
final class MadeUpKeychain: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: [CFString: Any]] = [:]
    private var changes = 0
    var ownerAgrees = false
    private(set) var deletions = 0
    /// How many more items can be stored; `nil` for any number.
    var spaceLeft: Int?

    private func isLocked(_ item: [CFString: Any]) -> Bool { item[kSecAttrAccessControl] != nil && !ownerAgrees }

    var calls: KeychainItems {
        @Sendable func account(_ query: CFDictionary) -> String { (query as? [CFString: Any])?[kSecAttrAccount] as? String ?? "" }
        return KeychainItems(
            copyMatching: { [self] query, result in
                lock.withLock {
                    guard let item = stored[account(query)] else { return errSecItemNotFound }
                    if isLocked(item) { return errSecInteractionNotAllowed }
                    let wantsAttributes = (query as? [CFString: Any])?[kSecReturnAttributes] != nil
                    result?.pointee = wantsAttributes ? item as CFDictionary : item[kSecValueData] as? NSData
                    return errSecSuccess
                }
            },
            add: { [self] attributes, _ in
                lock.withLock {
                    guard stored[account(attributes)] == nil else { return errSecDuplicateItem }
                    return store(attributes as? [CFString: Any] ?? [:], in: account(attributes))
                }
            },
            update: { [self] query, attributes in
                lock.withLock {
                    guard var item = stored[account(query)] else { return errSecItemNotFound }
                    if isLocked(item) { return errSecInteractionNotAllowed }
                    let changed = attributes as? [CFString: Any] ?? [:]
                    // Either says how the item is kept, in place of the other.
                    if changed[kSecAttrAccessible] != nil || changed[kSecAttrAccessControl] != nil {
                        item[kSecAttrAccessible] = nil
                        item[kSecAttrAccessControl] = nil
                    }
                    return store(item.merging(changed) { $1 }, in: account(query))
                }
            },
            delete: { [self] query in
                lock.withLock {
                    deletions += 1
                    return stored.removeValue(forKey: account(query)) == nil ? errSecItemNotFound : errSecSuccess
                }
            }
        )
    }

    private func store(_ item: [CFString: Any], in account: String) -> OSStatus {
        if spaceLeft == 0 { return errSecDiskFull }
        spaceLeft? -= 1
        changes += 1
        stored[account] = item.merging([
            kSecAttrModificationDate: Date(timeIntervalSinceReferenceDate: Double(changes)), kSecValuePersistentRef: Data(account.utf8),
        ]) { $1 }
        return errSecSuccess
    }

    func isProtected(_ key: SecretKey) -> Bool { lock.withLock { stored[key.account]?[kSecAttrAccessControl] != nil } }
}

/// Storing a secret over another, with a Keychain made up for the test.
@Suite struct KeychainSecretStoreTests {
    private let items = MadeUpKeychain()
    private let key = SecretKey.remoteDesktopPassword(for: ComputerConfiguration(host: "studio-mac.local"))
    private let owner = SecretAccess { _ in true }
    private var store: KeychainSecretStore { KeychainSecretStore(service: "test", items: items.calls) }

    @Test(arguments: [true, false])
    func aSecretThatCannotBeReplacedStaysAsItWas(isProtected: Bool) throws {
        let before = SecretProtection(requiresUserPresence: isProtected)
        try store.setSecret("saved", for: key, protection: before)
        items.ownerAgrees = true
        items.spaceLeft = 0
        #expect(throws: SecretStoreError.storeFailure(code: errSecDiskFull)) {
            try store.setSecret("saved", for: key, protection: SecretProtection(requiresUserPresence: !isProtected))
        }
        #expect(try store.secret(for: key) == "saved")
        #expect(items.isProtected(key) == isProtected)
    }
    @Test(arguments: [true, false])
    func aSecretIsReplacedInPlace(isProtected: Bool) throws {
        #expect(try store.secret(for: key) == nil)
        try store.setSecret("saved", for: key, protection: SecretProtection(requiresUserPresence: isProtected))
        items.ownerAgrees = true
        let revision = try store.revision(of: key, access: owner)
        try store.setSecret("new", for: key, protection: SecretProtection(requiresUserPresence: !isProtected), access: owner)
        #expect(items.isProtected(key) == !isProtected && items.deletions == 0)
        #expect(try store.secret(for: key, access: owner) == "new")
        #expect(try store.revision(of: key, access: owner) != revision)
    }

    /// The Keychain may not change it in place without them. It is replaced only when that is meant.
    @Test func aSecretOnlyTheOwnerCanReadIsReplacedWithoutThem() throws {
        try store.setSecret("saved", for: key, protection: SecretProtection(requiresUserPresence: true))
        #expect(throws: SecretStoreError.authenticationRequired) { try store.secret(for: key) }
        #expect(throws: SecretStoreError.authenticationRequired) { try store.setSecret("new", for: key, protection: .standard, access: owner) }
        #expect(items.isProtected(key))
        try store.setSecret("new", for: key, protection: SecretProtection(requiresUserPresence: true))
        #expect(items.isProtected(key))
        items.ownerAgrees = true
        #expect(try store.secret(for: key) == "new")
    }
}

// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// Letting this device sign in to a Linux desktop over SSH, offered when the desktop turned it
/// down. The session already controls the desktop, so a terminal there can add the device's key.
public struct WindowSetup: Identifiable, Sendable, Hashable {
    public let id = UUID()
    /// Adds this device's key to the account there. `nil` until the user has agreed to the setup,
    /// which makes the key and opens a terminal to run this in.
    public internal(set) var command: String?
    /// What went wrong the last time.
    public internal(set) var problem: String?

    /// The name of the key MiniBook makes by itself, one for all computers.
    static let keyName = "MiniBook"

    /// One line that reads the same in bash, zsh and fish. `nil` for a key whose public half is
    /// unknown. The key's own name is left out: it can be anything, and this is run by a shell.
    static func command(adding key: SSHKeyInfo) -> String? {
        guard let publicKey = key.publicKey, !key.type.isEmpty,
              key.type.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-.@".contains($0)) })
        else { return nil }
        // The line before it may lack its end, and would otherwise be spoiled.
        return #"sh -c 'umask 077; mkdir -p ~/.ssh; printf "\n%s\n" "\#(key.type) \#(publicKey.base64EncodedString()) MiniBook" >> ~/.ssh/authorized_keys'"#
    }
}

extension SSHKeyStore {
    /// The key to set a computer up with: the one chosen for it, or else MiniBook's own, which is
    /// made the first time and never leaves this device.
    func setupKey(chosen: String?) throws(SSHKeyError) -> (name: String, command: String) {
        for name in [chosen, WindowSetup.keyName].compactMap(\.self) {
            if let command = key(named: name).flatMap(WindowSetup.command) { return (name, command) }
        }
        let made = try generate(named: availableName(basedOn: WindowSetup.keyName), storage: SSHKeyStorage(protection: .thisDeviceOnly))
        guard let command = WindowSetup.command(adding: made) else { throw .storage(code: -1) }
        return (made.name, command)
    }
}

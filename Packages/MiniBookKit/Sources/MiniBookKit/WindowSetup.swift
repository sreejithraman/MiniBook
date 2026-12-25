// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// Letting this device sign in to a Linux desktop over SSH, offered when the desktop turned it
/// down or didn't answer. The session already controls the desktop, so a terminal there can add the
/// device's key, or turn SSH on.
public struct WindowSetup: Identifiable, Sendable, Hashable {
    /// What the desktop lacks.
    public enum Need: Sendable, Hashable {
        /// SSH answers, but doesn't know this device's key.
        case key
        /// SSH doesn't answer. Omarchy's own command turns it on, for keys only.
        case ssh
    }

    public let id = UUID()
    public let need: Need
    /// What to run there. It adds ``key`` to the account, for which there has to be a key: where that
    /// is all it does, not before the user has agreed to the setup.
    public internal(set) var command: String?
    /// The key to sign in with once the command has run.
    var key: String?
    /// It was begun in Files, which come back once it has worked.
    public internal(set) var isForFiles = false
    /// A terminal was asked for, to run ``command`` in.
    public internal(set) var hasTerminal = false
    /// A terminal was asked for a moment ago, and what is typed could still reach another window.
    public internal(set) var isTerminalOpening = false
    /// What went wrong the last time.
    public internal(set) var problem: String?

    func startup(isCopied: Bool) -> SSHStartup {
        SSHStartup(isCopied: isCopied, isForFiles: isForFiles)
    }

    /// The name of the key MiniBook makes by itself, one for all computers.
    static let keyName = "MiniBook"

    /// One line that reads the same in bash, zsh and fish. `nil` for a key whose public half is
    /// unknown. The key's own name is left out: it can be anything, and this is run by a shell.
    static func command(for need: Need, with key: SSHKeyInfo) -> String? {
        guard let publicKey = key.publicKey, !key.type.isEmpty,
              key.type.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-.@".contains($0)) })
        else { return nil }
        let line = "\(key.type) \(publicKey.base64EncodedString()) MiniBook"
        return switch need {
        // The line before it may lack its end, and would otherwise be spoiled.
        case .key: #"sh -c 'umask 077; mkdir -p ~/.ssh; printf "\n%s\n" "\#(line)" >> ~/.ssh/authorized_keys'"#
        case .ssh: #"omarchy-setup-security-sshd --key="\#(line)""#
        }
    }

    static let onlyKeys = "minibook-only-keys"

    /// Answers with ``onlyKeys`` if the key is let in and SSH there takes no passwords. Omarchy 4.0.0 and
    /// 4.0.1 leave those on.
    static func commandAsking(whetherOnly key: SSHKeyInfo) -> String? {
        guard let publicKey = key.publicKey else { return nil }
        return "grep -qF '\(publicKey.base64EncodedString())' ~/.ssh/authorized_keys"
            + " && grep -rqsi '^[[:space:]]*PasswordAuthentication[[:space:]]*no' /etc/ssh/sshd_config /etc/ssh/sshd_config.d"
            + " && echo \(onlyKeys)"
    }
}

extension ComputerConfiguration {
    /// Every address its SSH server is known by.
    var sshHosts: Set<String> {
        Set((tunnelServerIsComputer ? [host, awayHost] : [tunnelServer.host]).filter { !$0.isEmpty }.map { $0.lowercased() })
    }
}

/// Between entering the command that turns SSH on and the first connection: the user runs it, types
/// their password there and says when it is done.
public struct SSHStartup: Sendable, Hashable {
    /// The user runs the command from the clipboard rather than where MiniBook entered it.
    public let isCopied: Bool
    var isForFiles: Bool
    /// Why connecting didn't work the last time.
    public internal(set) var problem: String?
}

extension SSHKeyStore {
    /// The key to set a computer up with: the one chosen for it if its public half is known, or else
    /// MiniBook's own, which is made the first time and never leaves this device.
    func setupKey(chosen: String?, for need: WindowSetup.Need = .key) throws(SSHKeyError) -> (name: String, command: String) {
        let own = try all().first { $0.isForSetup == true }
        for info in [chosen.flatMap { key(named: $0) }, own].compactMap(\.self) {
            if let command = WindowSetup.command(for: need, with: info) { return (info.name, command) }
        }
        let made = try generate(
            named: availableName(basedOn: WindowSetup.keyName), storage: SSHKeyStorage(protection: .thisDeviceOnly), isForSetup: true
        )
        guard let command = WindowSetup.command(for: need, with: made) else { throw .storage(code: -1) }
        return (made.name, command)
    }
}

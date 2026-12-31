// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Whether a Hyprland desktop is at its lock screen, as it says itself over SSH: WayShare doesn't tell a viewer.
struct HyprlandLock: Sendable, Hashable {
    var screen: ScreenLock
    /// The Linux user whose desktop it is, and whose password unlocks it.
    var user: String
    /// Whether it would have said that another password is being checked. Only Omarchy's shell can, and with a
    /// fingerprint reader it can't tell that from waiting for a finger.
    var tellsOfChecks: Bool

    /// A command line for any login shell. The desktop's own answer comes last, since the others take longer.
    /// - Parameter thoroughly: Also asks Omarchy's shell, which draws the lock screen from version 4 on, whether
    ///   a password is being checked. Until that is done Hyprland says that it is locked.
    static func commandLine(thoroughly: Bool) -> String {
        let shell = #"""
        export OMARCHY_PATH="$(value OMARCHY_PATH)"; PATH="$PATH:$OMARCHY_PATH/bin"
        if command -v omarchy-shell >/dev/null; then shell="$(timeout 2 omarchy-shell lock status 2>/dev/null)"; else shell=null; fi

        """#
        return "exec sh -c '" + #"""
        value() { systemctl --user show-environment | sed -n "s/^$1=//p"; }
        export HYPRLAND_INSTANCE_SIGNATURE="$(value HYPRLAND_INSTANCE_SIGNATURE)"
        viewers="$(ss -Htnp state established 2>/dev/null | grep -c "\"wayshare\"")"
        shell=null

        """# + (thoroughly ? shell : "") + #"""
        printf "{\"user\":\"%s\",\"viewers\":%s,\"shell\":%s,\"desktop\":%s}" "$(id -un)" "$viewers" "$shell" "$(hyprctl locked -j)"
        """# + "'"
    }

    private struct Answer: Decodable {
        struct Desktop: Decodable { var locked: Bool }
        struct Shell: Decodable {
            var authenticating: Bool
            /// A fingerprint reader is set up. It waits for a finger all the time, which counts as checking.
            var fingerprint: Bool
        }

        var user: String
        var viewers: Int
        var shell: Shell?
        var desktop: Desktop
    }

    /// `nil` where the answer doesn't say so clearly.
    init?(from output: Data) {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: output), !answer.user.isEmpty else { return nil }
        user = answer.user
        tellsOfChecks = answer.shell.map { !$0.fingerprint } ?? false
        screen = if answer.viewers < 1 {
            .elsewhere
        } else if !answer.desktop.locked {
            .unlocked
        } else if let shell = answer.shell, shell.authenticating, !shell.fingerprint {
            .locked
        } else {
            .asking
        }
    }
}

/// Has a Linux computer check the password of the user signed in to it, with the tool that its lock screen's own
/// sign-in uses for that. A wrong one doesn't count as a failed sign-in, of which Omarchy allows ten.
enum LinuxPassword {
    enum Verdict: Sendable, Hashable { case right, wrong }

    /// The password isn't in it: it would show in the computer's list of processes.
    static let commandLine = #"exec sh -c 'PATH="$PATH:/usr/sbin:/sbin"; unix_chkpwd "$(id -un)" nullok >/dev/null 2>&1; echo "checked $?"'"#

    /// What the command reads: it takes the password for one only up to a zero.
    static func input(_ password: String) -> Data? {
        guard !password.isEmpty, !password.utf8.contains(0) else { return nil }
        return Data(password.utf8) + [0]
    }

    /// `nil` where the computer couldn't tell.
    static func verdict(from output: Data) -> Verdict? {
        switch String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) {
        case "checked 0": .right
        // PAM_AUTH_ERR.
        case "checked 7": .wrong
        default: nil
        }
    }
}

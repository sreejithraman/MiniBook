// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import RemoteDesktopCore

/// Turns on the display of a Hyprland desktop, over SSH.
///
/// While its display is off Hyprland draws nothing, and WayShare, which shares it, says nothing to a
/// viewer before it has a picture: it hangs up after five seconds. Until then a connection has no way
/// to wake the screen itself.
enum DisplayWake: String, Sendable {
    /// It was off.
    case turnedOn
    case wasOn

    /// How long signing in and asking may take, when connecting waits for it.
    static let patience: Duration = .seconds(10)

    /// A command line for any login shell. It turns the display on and does nothing else, and on a
    /// computer without Hyprland it does nothing at all.
    ///
    /// Omarchy's own commands come first, so that it knows its display is on. From version 4.6 its
    /// lock screen can be told, and then also turns the display off again by itself. Hyprland took
    /// plain words before it took Lua.
    static let commandLine = #"""
    exec timeout 8 sh -c '
    exec 2>/dev/null
    session="$(systemctl --user show-environment)"
    value() { printf "%s\n" "$session" | sed -n "s/^$1=//p"; }
    export HYPRLAND_INSTANCE_SIGNATURE="$(value HYPRLAND_INSTANCE_SIGNATURE)" OMARCHY_PATH="$(value OMARCHY_PATH)"
    PATH="$PATH:$OMARCHY_PATH/bin"
    monitors="$(hyprctl monitors -j)"
    case "$monitors" in *dpmsStatus*) ;; *) exit ;; esac
    isOff() { hyprctl monitors -j | grep -q "\"dpmsStatus\": *false"; }
    isOff || { echo wasOn; exit; }
    if [ "$(omarchy-shell lock wake)" = ok ]; then
        for wait in 1 2 3 4 5 6 7 8 9 10; do isOff && sleep 0.1; done
    fi
    isOff && omarchy-brightness-display on >/dev/null
    isOff && hyprctl dispatch "hl.dsp.dpms({ action = \"enable\" })" >/dev/null
    isOff && hyprctl dispatch dpms on >/dev/null
    isOff || echo turnedOn
    '
    """#

    /// `nil` when there is no Hyprland there, or it did not turn its display on.
    static func run(over shell: any SSHSessionHandle) async -> DisplayWake? {
        guard let output = try? await shell.run(commandLine) else { return nil }
        return DisplayWake(rawValue: String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Signs in for this alone, asking no one: from what is saved or was typed before, and only to a
    /// server whose key is trusted already.
    @MainActor
    static func run(at target: SSHTarget, with ssh: SSHServices, answers broker: PromptBroker, clock: any AppClock) async -> DisplayWake? {
        guard !target.username.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let access = broker.secretAccess.isGranted ? broker.secretAccess : .denied
        let (results, result) = AsyncStream<DisplayWake?>.makeStream()
        let asking = Task {
            let shell = try? await ssh.open(
                target, prompts: UnattendedPrompts(broker: broker), access: access, purpose: .fileAccess(host: target.server.host)
            )
            guard let shell else {
                result.yield(nil)
                return
            }
            // A command that hangs ends with its connection.
            let answer = await withTaskCancellationHandler { await run(over: shell) } onCancel: { Task { await shell.close() } }
            result.yield(answer)
            await shell.close()
        }
        let waiting = Task {
            try await clock.sleep(for: patience)
            result.yield(nil)
        }
        defer {
            asking.cancel()
            waiting.cancel()
        }
        for await result in results { return result }
        return nil
    }
}

/// Answers a sign-in that nobody was told of, or declines: see ``PromptBroker/answerUnattended(_:)``.
private struct UnattendedPrompts: PromptHandler {
    let broker: PromptBroker

    func resolve(_ prompt: SessionPrompt) async -> PromptResponse {
        await broker.answerUnattended(prompt)
    }
}

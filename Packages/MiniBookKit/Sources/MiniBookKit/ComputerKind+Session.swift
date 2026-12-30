// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

// What the widgets read is in MiniBookDirectory, which every importer of MiniBookKit sees too.
import Foundation
@_exported public import MiniBookDirectory
import RemoteDesktopCore

extension ComputerKind {
    /// What a session showed the computer to be, if anything. Apple's protocol is spoken by Macs and
    /// by WayShare; plain VNC reaching a Mac says nothing about it.
    static func shown(by info: SessionInfo, over backendID: String) -> ComputerKind? {
        if info.desktopEnvironment == .hyprland { return .omarchy }
        return backendID == BackendID.appleScreenSharing || backendID == BackendID.tailRemote ? .mac : nil
    }

    /// Asks a Mac for its hardware model over SSH: one plain command, so that any login shell runs it.
    static let modelCommand = "/usr/sbin/sysctl -n hw.model"

    /// What the output of ``modelCommand`` says, whatever a login script printed around it.
    init?(modelOutput: String) {
        let kinds = modelOutput.split(whereSeparator: \.isNewline).compactMap {
            ComputerKind(model: $0.trimmingCharacters(in: .whitespaces))
        }
        guard let kind = kinds.last else { return nil }
        self = kind
    }
}

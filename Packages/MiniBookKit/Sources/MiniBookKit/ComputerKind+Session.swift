// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

// What the widgets read is in MiniBookDirectory, which every importer of MiniBookKit sees too.
@_exported public import MiniBookDirectory
import RemoteDesktopCore

extension ComputerKind {
    /// What a session showed the computer to be, if anything. Apple's protocol is spoken by Macs and
    /// by WayShare; plain VNC reaching a Mac says nothing about it.
    static func shown(by info: SessionInfo, over backendID: String) -> ComputerKind? {
        if info.desktopEnvironment == .hyprland { return .omarchy }
        return backendID == BackendID.appleScreenSharing ? .mac : nil
    }
}

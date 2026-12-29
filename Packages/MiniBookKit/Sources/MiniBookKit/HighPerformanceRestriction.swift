// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

/// Why a computer can't have what only High Performance offers, for the settings that then stand still.
public enum HighPerformanceRestriction: Sendable, Hashable {
    /// It was found to be a VNC server that is not a Mac.
    case vncServer
    /// An SSH tunnel can't carry the picture and sound High Performance sends.
    case tunnel
    /// The user chose Standard mode.
    case standardMode
}

extension ComputerConfiguration {
    /// What keeps High Performance from this computer, and with it its sound and a display fitted to this
    /// device. `nil` where both can be had. What can't be changed here comes first.
    public var highPerformanceRestriction: HighPerformanceRestriction? {
        if isKnownVNCServer { return .vncServer }
        if tunnel.isEnabled { return .tunnel }
        return mode == .standard ? .standardMode : nil
    }
}

// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-21 for MiniBook. Lay the toolbar out in zones.

extension SessionModel {
    /// The demo echoes text on screen. Keep the device clipboard and password picker out of it.
    public var offersDevicePaste: Bool { acceptsInput && !computer.isDemo }

    /// The toolbar has the Paste menu. It stays while a dropped connection comes back.
    public var hasPasteMenu: Bool { offersInput && !computer.isDemo }
}

/// A physical edge and a position in the space the toolbar can travel along it. A fraction keeps
/// the same corner or centre when the window changes size.
public struct ControlStripPosition: Sendable, Hashable {
    public let edge: DisplayEdge
    public let fraction: Double

    public init(edge: DisplayEdge, fraction: Double = 0.5) {
        self.edge = edge
        self.fraction = fraction.isFinite ? min(max(fraction, 0), 1) : 0.5
    }
}

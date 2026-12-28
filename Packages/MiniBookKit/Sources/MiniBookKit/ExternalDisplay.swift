// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import Foundation
public import RemoteDesktopInteraction

/// How an attached monitor is used during a session.
public enum ExternalDisplayMode: String, Sendable, Hashable, CaseIterable {
    /// The system mirrors the device. MiniBook draws nothing of its own on the monitor.
    case mirror
    /// The remote display moves to the monitor; the device becomes its trackpad and keyboard.
    case externalOnly
    /// The device shows one remote display and the monitor another.
    case dual

    public var title: String {
        switch self {
        case .mirror: String(localized: "Mirror This Device", bundle: #bundle)
        case .externalOnly: String(localized: "External Display Only", bundle: #bundle)
        case .dual: String(localized: "Both Displays", bundle: #bundle)
        }
    }

    /// The same choices where a second window of the app stands in for the monitor.
    public var windowTitle: String {
        switch self {
        case .mirror: String(localized: "Mirror This Window", bundle: #bundle)
        case .externalOnly: String(localized: "Other Window Only", bundle: #bundle)
        case .dual: title
        }
    }

    public var symbolName: String {
        switch self {
        case .mirror: "rectangle.on.rectangle"
        case .externalOnly: "display"
        case .dual: "display.2"
        }
    }
}

/// The monitor as the app sees it: the size of the scene it got for it.
public struct ExternalScreen: Sendable, Hashable {
    /// In points.
    public var size: ViewSize
    /// Pixels per point.
    public var scale: Double
    /// The monitor can show HDR.
    public var showsHDR: Bool

    public init(size: ViewSize, scale: Double, showsHDR: Bool = false) {
        self.size = size
        self.scale = scale
        self.showsHDR = showsHDR
    }
}

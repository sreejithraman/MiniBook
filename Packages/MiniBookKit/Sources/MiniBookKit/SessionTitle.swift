// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore

/// What the session's title bar offers. More has these instead while the title bar is hidden.
public enum SessionTitleAction: String, Sendable, Hashable, CaseIterable, Identifiable {
    /// The remote displays and what an attached monitor shows. Neither zoom nor quality.
    case displays
    /// How the session is connected.
    case connection
    /// Sending, browsing and the transfers.
    case files

    public var id: Self { self }

    /// Of its control in the title bar.
    public var identifier: String { "title-\(rawValue)" }

    /// The command it stands in for. None for ``displays``: `.view` also has zoom, which stays in More.
    public var command: SessionCommand? {
        switch self {
        case .displays: nil
        case .connection: .connection
        case .files: .files
        }
    }
}

extension SessionModel {
    // MARK: Title bar

    /// Full screen, a window, a Duo folded like a laptop, and typing where there is little height leave the
    /// title bar out. `isCompactHeight`: the vertical size class is compact.
    public func hidesTitleBar(isCompactHeight: Bool) -> Bool {
        let types = isCompactHeight && uiState.inputPanel != .hidden && acceptsInput
        return phase.showsRemoteDisplay && (uiState.showsFullScreen || types)
    }

    /// What the title bar offers now, idle or not. Empty while it is hidden or there is no desktop yet.
    public func titleActions(isCompactHeight: Bool) -> Set<SessionTitleAction> {
        guard phase.showsRemoteDisplay, !hidesTitleBar(isCompactHeight: isCompactHeight) else { return [] }
        return availableTitleActions
    }

    /// The same whether the title bar shows them or More has to.
    public var availableTitleActions: Set<SessionTitleAction> {
        controls.isTitleInColumn ? [.connection] : offersDisplays ? [.displays, .connection, .files] : [.connection, .files]
    }

    /// Whether there is anything to choose: another remote display, or a monitor or window beside this screen.
    public var offersDisplays: Bool {
        phase == .connected && (layout.displays.count > 1 || !availableExternalDisplayModes.isEmpty)
    }

    /// A display's place in the list, from 1.
    public func number(of display: DisplayID?) -> Int? {
        layout.displays.firstIndex { $0.id == display }.map { $0 + 1 }
    }

    // MARK: Connection

    /// Who else could read the session.
    public enum Protection: Sendable, Hashable {
        /// The practice desktop, on this device alone.
        case onDevice
        case tunnelled
        case encrypted
        case notSecure
    }

    /// `nil` until the session is connected.
    public var protection: Protection? {
        if computer.isDemo { return .onDevice }
        guard let info else { return nil }
        return info.isTunnelled ? .tunnelled : info.isEncrypted ? .encrypted : .notSecure
    }

    /// Under the computer's name in the title bar.
    public var titleStatus: String {
        guard phase == .connected, let protection else { return statusLine }
        return switch protection {
        case .onDevice: statusLine
        case .notSecure: String(localized: "Not Secure", bundle: #bundle)
        case .tunnelled, .encrypted: spokenStatus ?? statusLine
        }
    }

    /// What carries the picture.
    public var protocolName: String? {
        info.map(Self.protocolName(of:))
    }

    static func protocolName(of info: SessionInfo) -> String {
        if info.backendID == BackendID.tailRemote { return "TailRemote" }
        if info.desktopEnvironment == .hyprland, !info.isTunnelled { return "WayShare" }
        return info.backendID == BackendID.vnc ? "VNC" : String(localized: "Screen Sharing", bundle: #bundle)
    }

    public enum Sound: Sendable, Hashable {
        case on
        case muted
        case unavailable(UnavailableReason)
    }

    public var sound: Sound {
        switch features.audio {
        case .unavailable(let reason): .unavailable(reason)
        case .available: isAudioMuted ? .muted : .on
        }
    }
}

/// One of the stream's readings in words. Only those that the back end gave.
public struct StreamReading: Sendable, Hashable, Identifiable {
    public enum Kind: Sendable, Hashable { case frameRate, bitrate, packetLoss, videoCodec }

    public let id: Kind
    public let value: String

    public var title: String {
        switch id {
        case .frameRate: String(localized: "Frame Rate", bundle: #bundle)
        case .bitrate: String(localized: "Bitrate", bundle: #bundle)
        case .packetLoss: String(localized: "Packet Loss", bundle: #bundle)
        case .videoCodec: String(localized: "Video Codec", bundle: #bundle)
        }
    }

    public static func readings(of statistics: SessionStatistics, locale: Locale = .current) -> [StreamReading] {
        var readings: [StreamReading] = []
        if let rate = statistics.framesPerSecond {
            let number = rate.formatted(.number.precision(.fractionLength(0)).locale(locale))
            readings.append(.init(id: .frameRate, value: String(localized: "\(number) fps", bundle: #bundle)))
        }
        if let bitrate = statistics.bitrate {
            let number = (bitrate / 1_000_000).formatted(.number.precision(.fractionLength(1)).locale(locale))
            readings.append(.init(id: .bitrate, value: String(localized: "\(number) Mbps", bundle: #bundle)))
        }
        if let loss = statistics.packetLoss {
            readings.append(.init(id: .packetLoss, value: loss.formatted(.percent.precision(.fractionLength(1)).locale(locale))))
        }
        if let codec = statistics.videoCodec { readings.append(.init(id: .videoCodec, value: codec)) }
        return readings
    }
}

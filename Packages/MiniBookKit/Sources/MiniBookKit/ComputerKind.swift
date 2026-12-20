// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopCore

/// What a computer is, as far as MiniBook can tell: which kind of Mac, or the Linux desktop that
/// WayShare shares. Unknown (`nil` where it is optional) for plain VNC servers, which say nothing
/// about the machine behind them.
public enum ComputerKind: String, Sendable, Hashable, CaseIterable {
    case macBook
    case iMac
    case macMini
    case macStudio
    case macPro
    /// A Mac of unknown shape: one that spoke Apple's protocol but was never seen nearby.
    case mac
    /// Omarchy's Hyprland desktop, shared by WayShare.
    case omarchy

    public var isMac: Bool { self != .omarchy }

    /// The kind behind a hardware model identifier, as a Mac advertises it nearby
    /// (`model=MacBookAir10,1` in its `_device-info._tcp` record). ``mac`` for a Mac newer than
    /// this list. `nil` for anything else, including the file servers that advertise a made-up
    /// model to get a Mac's icon in the Finder (Samba's "MacSamba").
    public init?(model: String) {
        let code = model.split(separator: "@").first.map(String.init) ?? model
        if let kind = Self.numberedModels[code] {
            self = kind
            return
        }
        // A family name and its numbers, as every Mac's identifier has: "Macmini9,1", "Mac18,1".
        guard let numbers = code.firstIndex(where: \.isNumber),
              code[numbers...].wholeMatch(of: /\d+,\d+/) != nil else { return nil }
        switch code[..<numbers] {
        case "MacBook", "MacBookAir", "MacBookPro": self = .macBook
        case "iMac", "iMacPro": self = .iMac
        case "Macmini": self = .macMini
        case "MacPro": self = .macPro
        case "Mac": self = .mac
        default: return nil
        }
    }

    /// Since 2022 Macs share one family name, "Mac". Printed by `Scripts/mac-models.py` on
    /// macOS 27.2: run it again when Apple releases a Mac.
    private static let numberedModels: [String: ComputerKind] = {
        let kinds: [ComputerKind: [String]] = [
            .macBook: [
                "Mac14,2", "Mac14,5", "Mac14,6", "Mac14,7", "Mac14,9", "Mac14,10", "Mac14,15",
                "Mac15,3", "Mac15,6", "Mac15,7", "Mac15,8", "Mac15,9", "Mac15,10", "Mac15,11", "Mac15,12", "Mac15,13",
                "Mac16,1", "Mac16,5", "Mac16,6", "Mac16,7", "Mac16,8", "Mac16,12", "Mac16,13",
                "Mac17,2", "Mac17,3", "Mac17,4", "Mac17,5", "Mac17,6", "Mac17,7", "Mac17,8", "Mac17,9",
            ],
            .iMac: ["Mac15,4", "Mac15,5", "Mac16,2", "Mac16,3"],
            .macMini: ["Mac14,3", "Mac14,12", "Mac16,10", "Mac16,11", "Mac17,16", "Mac18,5"],
            .macStudio: ["Mac13,1", "Mac13,2", "Mac14,13", "Mac14,14", "Mac15,14", "Mac16,9", "Mac17,14", "Mac17,15"],
            .macPro: ["Mac14,8"],
        ]
        return Dictionary(uniqueKeysWithValues: kinds.flatMap { kind, codes in codes.map { ($0, kind) } })
    }()

    /// What a session showed the computer to be, if anything. Apple's protocol is spoken by Macs and
    /// by WayShare; plain VNC reaching a Mac says nothing about it.
    static func shown(by info: SessionInfo, over backendID: String) -> ComputerKind? {
        if info.desktopEnvironment == .hyprland { return .omarchy }
        return backendID == BackendID.appleScreenSharing ? .mac : nil
    }

    /// What to remember on learning this about a computer known as `known`: learning only that it
    /// is a Mac keeps which Mac it was.
    func replacing(_ known: ComputerKind?) -> ComputerKind {
        if self == .mac, let known, known.isMac { return known }
        return self
    }
}

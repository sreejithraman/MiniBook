// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore

/// What a computer is called: the name the person typed, or else the one it gave when connected, or else the
/// one it advertises nearby, or else its address. For showing only. Computers, passwords and SSH keys go by
/// identifier and address.
enum ComputerName {
    /// Bonjour allows 63 bytes, and a Mac's name is seldom longer.
    static let maximumLength = 64
    private static let maximumBytes = 256

    /// A name from the network, made fit to show on one line; `nil` when nothing in it names a computer.
    static func cleaned(_ name: String?) -> String? {
        guard let name else { return nil }
        var kept = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            if scalar.properties.isWhitespace {
                kept.append(" ")
            } else if !isHidden(scalar) || joiners.contains(scalar) {
                kept.append(scalar)
            }
        }
        var short = ""
        for character in String(kept).split(separator: " ").joined(separator: " ").prefix(maximumLength) {
            // One character can carry any number of marks.
            guard short.utf8.count + character.utf8.count <= maximumBytes else { break }
            short.append(character)
        }
        short = short.trimmingCharacters(in: .whitespaces)
        let isNamed = short.unicodeScalars.contains {
            CharacterSet.alphanumerics.contains($0) && !$0.properties.generalCategory.isMark || $0.properties.isEmojiPresentation
        }
        guard isNamed, !["localhost", "localhost.localdomain"].contains(short.lowercased()) else { return nil }
        return short
    }

    /// The names of the saved computers, in their order. A typed name stays as it is. One that a computer gave
    /// for itself, and another one shows too, gets its address behind it, and a number if that isn't enough.
    /// Never an account: the names leave the app in ``ComputerDirectory``.
    static func shown(for computers: [(configuration: ComputerConfiguration, learned: String?)]) -> [String] {
        var names = computers.map { $0.configuration.name(learned: $0.learned) }
        let uses = Dictionary(names.map { (key($0), 1) }, uniquingKeysWith: +)
        let shared = Set(names.indices.filter { uses[key(names[$0]), default: 0] > 1 })
        var taken = Set(names.indices.filter { computers[$0].configuration.hasTypedName }.map { key(names[$0]) })
        let unnamed = names.indices.filter { !computers[$0].configuration.hasTypedName }
        // Those shown with their addresses come first, so that no other computer passes for one by calling itself that.
        for index in unnamed.filter(shared.contains) + unnamed.filter({ !shared.contains($0) }) {
            let computer = computers[index].configuration
            let place = address(of: computer)
            let full = names[index] == computer.host ? place : "\(names[index]) (\(place))"
            if shared.contains(index) || taken.contains(key(names[index])) { names[index] = full }
            var number = 2
            while !taken.insert(key(names[index])).inserted {
                names[index] = "\(full) \(number)"
                number += 1
            }
        }
        return names
    }

    private static func address(of computer: ComputerConfiguration) -> String {
        computer.endpoint.port == 5900 ? computer.host : computer.endpoint.description
    }

    /// The same for names that look the same.
    private static func key(_ name: String) -> String {
        let visible = String(String.UnicodeScalarView(name.unicodeScalars.filter { !isHidden($0) }))
        return visible.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// What emoji, and scripts such as Persian, need between or after characters.
    private static let joiners: Set<Unicode.Scalar> = ["\u{200C}", "\u{200D}", "\u{FE0E}", "\u{FE0F}"]

    /// Control characters, those that change the direction of text, and others that can't be seen.
    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format: true
        default: scalar.properties.isDefaultIgnorableCodePoint || scalar == "\u{2800}"
        }
    }
}

private extension Unicode.GeneralCategory {
    var isMark: Bool { self == .nonspacingMark || self == .spacingMark || self == .enclosingMark }
}

extension ComputerConfiguration {
    var hasTypedName: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The name by itself, whatever other computers are called.
    func name(learned: String?) -> String {
        hasTypedName ? displayName : ComputerName.cleaned(learned) ?? host
    }
}

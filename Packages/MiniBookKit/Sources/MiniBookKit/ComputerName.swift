// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import RemoteDesktopCore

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

    /// What a computer calls itself, the first of `names` that can be shown.
    static func learned(_ names: String?...) -> String? { names.lazy.compactMap(cleaned).first }

    /// The names of the saved computers, in their order. A typed name stays as it is. One that a computer gave
    /// for itself gets its address behind it where it could be taken for another computer, and a number if
    /// that isn't enough. Never an account: the names leave the app in ``ComputerDirectory``.
    static func shown(for computers: [(configuration: ComputerConfiguration, learned: String?)]) -> [String] {
        var names = computers.map { $0.configuration.name(learned: $0.learned) }
        let addresses = computers.map { key($0.configuration.host.shownAsAddress) }
        let uses = Dictionary(names.map { (looseKey($0), 1) }, uniquingKeysWith: +)
        var taken = Set(names.indices.filter { computers[$0].configuration.hasTypedName }.map { key(names[$0]) })
        for index in names.indices where !computers[index].configuration.hasTypedName {
            let name = key(names[index])
            let hasAnothersAddress = addresses.indices.contains { $0 != index && !addresses[$0].isEmpty && name.contains(addresses[$0]) }
            if uses[looseKey(names[index]), default: 0] > 1 || hasAnothersAddress || name.contains(/\([^()]*[.:][^()]*\)( \d+)?$/) {
                names[index] = computers[index].configuration.asked(as: names[index], isNameGiven: false).text(nameLength: .max)
            }
            let full = names[index]
            var number = 2
            while !taken.insert(key(names[index])).inserted {
                names[index] = "\(full) \(number)"
                number += 1
            }
        }
        return names
    }

    /// The same for names that look the same.
    private static func key(_ name: String) -> String {
        let visible = String(String.UnicodeScalarView(name.unicodeScalars.filter { !isHidden($0) }))
        return visible.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The same also for names that differ only by spaces, dashes or apostrophes.
    private static func looseKey(_ name: String) -> String {
        String(String.UnicodeScalarView(key(name).unicodeScalars.filter {
            !$0.properties.isWhitespace && $0.properties.generalCategory != .dashPunctuation && !apostrophes.contains($0)
        }))
    }

    private static let apostrophes: Set<Unicode.Scalar> = ["'", "`", "\u{B4}", "\u{2018}", "\u{2019}", "\u{201B}", "\u{2BC}", "\u{2032}"]

    /// Drawn as nothing, though Unicode doesn't say so.
    private static let blanks: Set<Unicode.Scalar> = ["\u{2800}", "\u{FFFC}", "\u{1D159}"]

    /// What emoji, and scripts such as Persian, need between or after characters.
    private static let joiners: Set<Unicode.Scalar> = ["\u{200C}", "\u{200D}", "\u{FE0E}", "\u{FE0F}"]

    /// Control characters, those that change the direction of text, and others that can't be seen.
    fileprivate static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format: true
        default: scalar.properties.isDefaultIgnorableCodePoint || blanks.contains(scalar)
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
        hasTypedName ? displayName : ComputerName.cleaned(learned) ?? host.shownAsAddress
    }

    /// The address to show, with a port that isn't the usual one.
    var shownAddress: String { endpoint.port == 5900 ? host.shownAsAddress : endpoint.forShowing.description }

    /// The computer as a question about a password or a key names it. `shown` is what it is called elsewhere,
    /// with its address where another computer could be meant. `isNameGiven` is whether it gave that name in a
    /// connection to this address: the address comes with any other name too.
    func asked(as shown: String, isNameGiven: Bool) -> AskedComputer {
        guard !hasTypedName else { return AskedComputer(name: shown) }
        // Said apart from the address and the number that tell it from others.
        let unnumbered = shown.replacing(/\ \d+$/, with: "")
        for name in [shown, unnumbered] {
            if name == shownAddress || name == host.shownAsAddress { return AskedComputer(name: shownAddress) }
            if name.hasSuffix(" (\(shownAddress))") {
                return AskedComputer(name: String(name.dropLast(shownAddress.count + 3)), address: shownAddress)
            }
        }
        return AskedComputer(name: shown, address: isNameGiven ? nil : shownAddress)
    }
}

/// A computer in a question about a password or a key.
public struct AskedComputer: Sendable, Hashable {
    public var name: String
    /// To show with the name, on a line of its own where there is room for one. `nil` where the name is enough.
    public var address: String?

    /// Both in a sentence. The name makes room for the address.
    public var text: String { text(nameLength: 32) }

    func text(nameLength: Int) -> String {
        guard let address else { return name }
        return "\(name.count > nameLength ? name.prefix(nameLength - 1) + "…" : name) (\(address))"
    }

    /// What VoiceOver calls a control that shows `words`, which Voice Control finds it by.
    public func label(_ words: String) -> String { address == nil ? words : "\(words), \(text)" }
}

extension String {
    /// An address made fit to show, never to connect to: what can't be seen, or changes the direction of text,
    /// shows as �, so that it doesn't pass for the address without it.
    public var shownAsAddress: String {
        // A host name has 253 characters at most.
        let shown = unicodeScalars.prefix(253).map { ComputerName.isHidden($0) || $0.properties.isWhitespace ? "\u{FFFD}" : $0 }
        return String(String.UnicodeScalarView(shown)) + (unicodeScalars.count > 253 ? "…" : "")
    }
}

extension Endpoint {
    public var forShowing: Endpoint { Endpoint(host: host.shownAsAddress, port: port) }
}

// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

/// Where a Mac's keyboard layout has its letters, for the layouts that have them all where one of three
/// common ones does. `OptionKeyTests` checks the names against the layouts of the macOS it runs on.
enum LatinKeyLayout: CaseIterable {
    /// US letters.
    case qwerty
    /// German letters: Y and Z change places.
    case qwertz
    /// French letters.
    case azerty

    /// `nil` for any other layout and for input methods.
    init?(inputSourceID: String) {
        let prefix = "com.apple.keylayout."
        guard inputSourceID.hasPrefix(prefix) else { return nil }
        let name = inputSourceID.dropFirst(prefix.count)
        guard let layout = Self.allCases.first(where: { Self.names[$0]?.contains(name) == true }) else { return nil }
        self = layout
    }

    /// The virtual key code of a lowercase letter's key.
    func keyCode(for letter: Character) -> UInt16? {
        switch (self, letter) {
        case (.qwertz, "y"), (.azerty, "w"): 6
        case (.qwertz, "z"): 16
        case (.azerty, "a"): 12
        case (.azerty, "q"): 0
        case (.azerty, "z"): 13
        case (.azerty, "m"): 41
        default: Self.qwertyLetters[letter]
        }
    }

    /// The virtual key codes of the keys marked 0 to 9, which are the same on all of these.
    static let digits: [UInt16] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]

    private static let qwertyLetters: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
    ]

    private static let names: [Self: Set<Substring>] = [
        .qwerty: Set("""
            ABC ABC-India Apache Australian Brazilian Brazilian-ABNT2 Brazilian-Pro British British-PC \
            Canadian Canadian-CSA CanadianFrench-PC Chickasaw Chochenyo Choctaw Comanche Croatian \
            Czech-QWERTY Danish Dutch Estonian Faroese Finnish FinnishExtended FinnishSami-PC Guarani Hausa \
            Hawaiian Icelandic Igbo Irish IrishExtended Italian-Pro Kabyle-QWERTY Kaingang Kiowa \
            Kurdish-Kurmanji LatinAmerican Latvian Lithuanian Maltese Maori Mikmaw Navajo NewZealand \
            NezPerce Nheengatu Norwegian NorwegianExtended NorwegianSami-PC PinyinKeyboard PolishPro \
            Portuguese Romanian Romanian-Standard Salish-QWERTY Samoan Serbian-Latin Slovak-QWERTY Slovenian \
            SouthernSami Spanish Spanish-ISO Swedish Swedish-Pro SwedishSami-PC Tongan \
            TraditionalPinyinKeyboard TraditionalWubihuaKeyboard Transliteration-ar Transliteration-bn \
            Transliteration-gu Transliteration-hi Transliteration-kn Transliteration-ml Transliteration-mr \
            Transliteration-pa Transliteration-ta Transliteration-te Transliteration-ur Tsuutina \
            Turkish-QWERTY UnicodeHexInput US USExtended USInternational-PC Vietnamese Welsh Wixarika \
            Wolastoqey WubihuaKeyboard Yoruba
            """.split(separator: " ")),
        .qwertz: Set("""
            ABC-QWERTZ Albanian Austrian Croatian-PC Czech German German-DIN-2137 Polish Slovak \
            Slovenian-QWERTZ SwissFrench SwissGerman
            """.split(separator: " ")),
        .azerty: Set("""
            ABC-AZERTY Belgian French French-numerical French-PC Kabyle-AZERTY
            """.split(separator: " ")),
    ]
}

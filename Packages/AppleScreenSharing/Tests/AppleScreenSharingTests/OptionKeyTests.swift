// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

@testable import AppleScreenSharing
import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing

#if canImport(Carbon)
import Carbon
#endif

/// Looking a letter up by its keysym, a Mac drops ⌥ unless ⌘ is held too, so with ⌥ the key goes by its
/// place on the Mac's own layout.
@Suite struct OptionKeyTests {
    /// What the Mac was sent for one key: its keysym, or its key code.
    enum Sent: Equatable { case keysym(UInt32, Bool), code(UInt16, Bool) }

    final class Mac {
        let session: any RemoteSession
        let mac: ScriptedMac
        var keyboard = KeyboardState()

        init(layout: String?, sealed: Bool = true) async throws {
            var options = ScriptedMac.Options()
            options.takesEncryptedInput = sealed
            let transport = ScriptedMacTransport(options: options)
            var backend = AppleScreenSharingBackend.patient
            backend.sessionTiming.inputSettlingTime = .zero
            session = try await backend.connect(ScriptedMacTests.standardRequest(transport))
            mac = transport.latest
            if let layout { await use(layout) }
        }

        func use(_ layout: String) async {
            let session = session
            mac.sendKeyboardSource("com.apple.keylayout.\(layout)")
            await until("the layout") { (session as? ARDSession)?.core.shared.withLock { $0.inputSourceID } == "com.apple.keylayout.\(layout)" }
        }

        func down(_ key: KeyCode, _ source: KeyboardState.Source = .onScreen, characters: String? = nil, base: String? = nil) {
            keyboard.keyDown(key, characters: characters, charactersIgnoringModifiers: base, source: source).forEach(session.input.send)
        }

        func up(_ key: KeyCode, _ source: KeyboardState.Source = .onScreen) {
            keyboard.keyUp(key, source: source).forEach(session.input.send)
        }

        func press(_ key: KeyCode, with modifiers: KeyCode...) {
            modifiers.forEach { down($0) }
            down(key)
            up(key)
            modifiers.reversed().forEach { up($0) }
        }

        /// The keys that arrived, without the modifiers' own.
        func sent(_ count: Int) async -> [Sent] {
            let mac = mac
            @Sendable func keys() -> [Sent] {
                mac.record.withLock { record in
                    record.sealedInput.compactMap { input in
                        guard case .key(let keysym, let isDown) = input.event, !(0xffe1...0xffee).contains(keysym) else { return nil }
                        return input.keyCode.map { .code($0, isDown) } ?? .keysym(keysym, isDown)
                    }
                }
            }
            await until("the keys") { keys().count >= count }
            return keys()
        }
    }

    @Test(arguments: [
        ("US", [6, 16, 12, 0, 13, 46, 20]), ("ABC", [6, 16, 12, 0, 13, 46, 20]), ("British", [6, 16, 12, 0, 13, 46, 20]),
        ("German", [16, 6, 12, 0, 13, 46, 20]), ("French", [13, 16, 0, 12, 6, 41, 20]),
    ] as [(String, [UInt16])])
    func aLetterWithOptionGoesByItsPlaceOnTheMacsLayout(layout: String, codes: [UInt16]) async throws {
        let mac = try await Mac(layout: layout)
        for key in [KeyCode.z, .y, .q, .a, .w, .m, .digit3] { mac.press(key, with: .leftOption) }
        #expect(await mac.sent(codes.count * 2) == codes.flatMap { [.code($0, true), .code($0, false)] })
        await mac.session.disconnect()
    }

    @Test func shiftAndControlGoWithOption() async throws {
        let mac = try await Mac(layout: "US")
        mac.press(.s, with: .leftOption, .leftShift)
        mac.press(.digit2, with: .leftOption, .leftShift)
        mac.press(.c, with: .leftControl, .leftOption)
        #expect(await mac.sent(6) == [.code(1, true), .code(1, false), .code(19, true), .code(19, false), .code(8, true), .code(8, false)])
        await mac.session.disconnect()
    }

    /// Text inserted while the bar's ⌥ is on.
    @Test func aLetterOfTheSystemKeyboardGoesTheSameWay() async throws {
        let mac = try await Mac(layout: "German")
        KeyTranslator().events(forInsertedText: "l", modifiers: .leftOption).forEach(mac.session.input.send)
        #expect(await mac.sent(2) == [.code(37, true), .code(37, false)])
        await mac.session.disconnect()
    }

    /// A hardware keyboard's device makes "ç" itself, and that is what is typed. Of an accent key or a
    /// shortcut it makes nothing the Mac could use.
    @Test func aHardwareKeyboardsOwnCharacterIsKept() async throws {
        let mac = try await Mac(layout: "US")
        mac.down(.leftOption, .hardware)
        mac.down(.c, .hardware, characters: "ç", base: "c")
        mac.up(.c, .hardware)
        mac.down(.e, .hardware, base: "e")
        mac.up(.e, .hardware)
        mac.up(.leftOption, .hardware)
        mac.down(.e, .hardware, characters: "e", base: "e")
        mac.up(.e, .hardware)
        mac.down(.leftControl, .hardware)
        mac.down(.leftOption, .hardware)
        mac.down(.c, .hardware, characters: "ç", base: "c")
        #expect(await mac.sent(7) == [
            .keysym(0xe7, true), .keysym(0xe7, false), .code(14, true), .code(14, false), .keysym(0x65, true), .keysym(0x65, false), .code(8, true),
        ])
        await mac.session.disconnect()
    }

    @Test(arguments: ["Dvorak", "Greek", "Unheard-Of", nil] as [String?])
    func onALayoutThatIsNotKnownLettersGoByNameAsEver(layout: String?) async throws {
        let mac = try await Mac(layout: layout)
        mac.press(.y, with: .leftOption)
        #expect(await mac.sent(2) == [.keysym(0x79, true), .keysym(0x79, false)])
        await mac.session.disconnect()
    }

    @Test func otherKeysAreUnchanged() async throws {
        let mac = try await Mac(layout: "German")
        mac.press(.y)
        mac.press(.y, with: .leftOption, .leftCommand)
        mac.press(.hyphen, with: .leftOption)
        mac.press(.leftArrow, with: .leftOption)
        #expect(await mac.sent(8) == [0x79, 0x79, 0x2d, 0xff51].flatMap { [.keysym($0, true), .keysym($0, false)] })
        await mac.session.disconnect()
    }

    @Test func withoutSealedInputLettersGoByName() async throws {
        let mac = try await Mac(layout: "US", sealed: false)
        mac.press(.c, with: .leftOption)
        let scripted = mac.mac
        await until("the key") { scripted.record.withLock { $0.messages.contains(.key(keysym: 0x63, isDown: false)) } }
        await mac.session.disconnect()
    }

    /// Held, it repeats and is let go as what it went down as, whatever changes meanwhile.
    @Test func aHeldKeyStaysTheKeyItWas() async throws {
        let mac = try await Mac(layout: "US")
        mac.down(.leftOption)
        mac.down(.z)
        mac.up(.leftOption)
        await mac.use("German")
        mac.keyboard.repeatedKeyDown(.z, source: .onScreen).forEach(mac.session.input.send)
        mac.up(.z)
        #expect(await mac.sent(3) == [.code(6, true), .code(6, true), .code(6, false)])
        await mac.session.disconnect()
    }

    @Test func aKeyStillDownIsLetGoWhenTheSessionEnds() async throws {
        let mac = try await Mac(layout: "US")
        mac.down(.leftOption)
        mac.down(.c)
        _ = await mac.sent(1)
        await mac.session.disconnect()
        #expect(await mac.sent(2) == [.code(8, true), .code(8, false)])
    }

    #if canImport(Carbon)
    /// The table against the layouts of the macOS this runs on. It prints the ones that fit but are not in
    /// the table yet, as a later macOS may bring.
    @MainActor @Test func theTableIsRightAboutThisMacsLayouts() throws {
        for source in TISCreateInputSourceList(nil, true).takeRetainedValue() as? [TISInputSource] ?? [] {
            guard let name = TISGetInputSourceProperty(source, kTISPropertyInputSourceID),
                  let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { continue }
            let id = Unmanaged<CFString>.fromOpaque(name).takeUnretainedValue() as String
            let keys = Self.keys(of: Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data)
            func misplaced(on layout: LatinKeyLayout) -> [Character] {
                "abcdefghijklmnopqrstuvwxyz".filter { keys.plain[$0] != layout.keyCode(for: $0).map { [$0] } }
                    // Some type digits only with Shift, and some not at all.
                    + "0123456789".filter { digit in
                        let places = (keys.plain[digit] ?? []).union(keys.shifted[digit] ?? [])
                        return !places.isSubset(of: digit.wholeNumberValue.map { [LatinKeyLayout.digits[$0]] } ?? [])
                    }
            }
            if let layout = LatinKeyLayout(inputSourceID: id) {
                #expect(misplaced(on: layout).isEmpty, "\(id)")
            } else if let layout = LatinKeyLayout.allCases.first(where: { misplaced(on: $0).isEmpty }) {
                print("\(id) has its keys where \(layout) has them, and isn't in LatinKeyLayout")
            }
        }
    }

    /// The keys that type each character, with and without Shift.
    private static func keys(of layout: Data) -> (plain: [Character: Set<UInt16>], shifted: [Character: Set<UInt16>]) {
        func keys(modifiers: Int) -> [Character: Set<UInt16>] {
            layout.withUnsafeBytes { bytes in
                guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return [:] }
                var keys: [Character: Set<UInt16>] = [:]
                // The keypad's own digits come after these.
                for code in UInt16(0)..<51 {
                    var dead: UInt32 = 0, length = 0, units = [UniChar](repeating: 0, count: 8)
                    UCKeyTranslate(
                        layout, code, UInt16(kUCKeyActionDown), UInt32(modifiers >> 8), 40, OptionBits(1 << kUCKeyTranslateNoDeadKeysBit),
                        &dead, units.count, &length, &units
                    )
                    let text = String(utf16CodeUnits: units, count: length)
                    if text.count == 1, let character = text.first { keys[character, default: []].insert(code) }
                }
                return keys
            }
        }
        return (keys(modifiers: 0), keys(modifiers: shiftKey))
    }
    #endif
}

// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopTransport
import Testing
@testable import MiniBookKit

@Suite struct SettingsResetTests {
    @Test(arguments: [ClipboardMode.explicit, .automatic])
    func anOlderSheetCannotResumeClipboardSharing(mode: ClipboardMode) {
        let suite = "SettingsTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var first = SessionPreferences()
        first.clipboardMode = mode
        first.pointerSpeed = 1.5
        first.save(to: defaults)
        let warned = first.clipboardMode == .off

        var second = SessionPreferences(defaults: defaults)
        second.clipboardMode = .off
        second.naturalScrolling = false
        second.saveSettingsChanges(since: first, to: defaults)

        // The reset alert was open before the other sheet switched sharing off.
        #expect(!SessionPreferences.resetSettings(in: defaults, warnedAboutClipboard: warned))
        #expect(SessionPreferences(defaults: defaults) == second)

        var edited = first
        edited.pointerSpeed = 2
        edited.saveSettingsChanges(since: first, to: defaults)
        let stored = SessionPreferences(defaults: defaults)
        #expect(stored.pointerSpeed == 2 && !stored.naturalScrolling)
        #expect(stored.clipboardMode == .off)
        #expect(SessionPreferences.resetSettings(in: defaults, warnedAboutClipboard: true))
        #expect(SessionPreferences(defaults: defaults).hasDefaultSettings)
    }

    @Test func resettingLeavesHowSessionsWereLeft() {
        var preferences = SessionPreferences()
        #expect(preferences.hasDefaultSettings)
        preferences.isFullScreen = true
        preferences.areControlsCollapsed = true
        preferences.toolbarPlaces[.upright] = ToolbarPlace(position: ControlStripPosition(edge: .left, fraction: 0.25))
        preferences.sidePanelWidth = 320
        preferences.isAudioMuted = true
        preferences.isHDREnabled = false
        preferences.inputMode = .trackpad
        let session = preferences
        #expect(preferences.hasDefaultSettings, "none of these is in Settings")

        preferences.defaultInputPanel = .trackpad
        preferences.naturalScrolling = false
        preferences.pointerSpeed = 1.5
        preferences.pointerMomentum = 0
        preferences.secondaryDisplayEdge = .top
        preferences.clipboardMode = .off
        preferences.startsPictureInPicture = false
        preferences.resetSettings()
        #expect(preferences == session)
    }

    /// A toolbar of the person's own is not in Settings.
    @MainActor @Test func resettingLeavesTheToolbarAsItWasMade() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let pins: [SessionCommand] = [.files, .key(.returnOrEnter)]
        #expect(model.pinnedCommands != pins && model.keptButton != .page(.trackpad))
        model.setPinnedCommands(pins)
        model.setKeptButton(.page(.trackpad))
        model.disconnect()

        var settings = SessionPreferences(defaults: fixture.defaults)
        let before = settings
        settings.naturalScrolling.toggle()
        settings.saveSettingsChanges(since: before, to: fixture.defaults)
        #expect(SessionPreferences.resetSettings(in: fixture.defaults, warnedAboutClipboard: true))
        #expect(SessionPreferences(defaults: fixture.defaults).hasDefaultSettings)

        let next = try await fixture.connectedModel()
        defer { next.disconnect() }
        #expect(next.pinnedCommands == pins && next.keptButton == .page(.trackpad))
    }

    @Test(arguments: [
        { $0.defaultInputPanel = .trackpad }, { $0.naturalScrolling = false }, { $0.pointerSpeed = 0.75 }, { $0.pointerMomentum = 1.1 },
        { $0.secondaryDisplayEdge = .left }, { $0.clipboardMode = .automatic }, { $0.startsPictureInPicture = false },
    ] as [@Sendable (inout SessionPreferences) -> Void])
    func anyOneSettingCanBeReset(change: @Sendable (inout SessionPreferences) -> Void) {
        var preferences = SessionPreferences()
        change(&preferences)
        #expect(!preferences.hasDefaultSettings)
        let suite = "SettingsTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        preferences.saveSettingsChanges(since: SessionPreferences(), to: defaults)
        #expect(SessionPreferences(defaults: defaults) == preferences)
        #expect(SessionPreferences.resetSettings(in: defaults, warnedAboutClipboard: false))
        #expect(SessionPreferences(defaults: defaults).hasDefaultSettings)
        preferences.resetSettings()
        #expect(preferences == SessionPreferences())
    }
}

@MainActor
@Suite struct InstalledChoiceTests {
    private struct Refused: LocalizedError { var errorDescription: String? { "The system said no." } }

    /// The system: what is installed, and changes that wait to be answered.
    @MainActor
    private final class System {
        var installed = "mac"
        var requests: [(choice: String, answer: CheckedContinuation<Void, any Error>)] = []

        func choice() -> InstalledChoice<String> {
            InstalledChoice(installed: { self.installed }, install: { choice in
                try await withCheckedThrowingContinuation { self.requests.append((choice, $0)) }
                self.installed = choice
            })
        }

        func request() async -> (choice: String, answer: CheckedContinuation<Void, any Error>) {
            while requests.isEmpty { await Task.yield() }
            return requests.removeFirst()
        }
    }

    @Test(.timeLimit(.minutes(1))) func aFailedChangeGoesBackToWhatIsInstalledAndCanBeTriedAgain() async {
        let system = System()
        let choice = system.choice()
        choice.choose("both")
        #expect(choice.current == "both", "shown at once")
        await system.request().answer.resume(throwing: Refused())
        while choice.problem == nil { await Task.yield() }
        #expect(choice.current == "mac" && choice.problem == "The system said no.")

        choice.problem = nil
        choice.choose("omarchy")
        let again = await system.request()
        #expect(again.choice == "omarchy")
        again.answer.resume()
        while system.installed != "omarchy" { await Task.yield() }
        #expect(choice.current == "omarchy" && choice.problem == nil)
    }

    @Test(.timeLimit(.minutes(1))) func theLastOfSeveralChoicesStays() async {
        let system = System()
        let choice = system.choice()
        choice.choose("both")
        let first = await system.request()
        choice.choose("omarchy")
        first.answer.resume(throwing: Refused())
        let second = await system.request()
        #expect(second.choice == "omarchy" && choice.problem == nil, "nobody wants the one that failed any more")
        second.answer.resume()
        while system.installed != "omarchy" { await Task.yield() }
        #expect(choice.current == "omarchy")
    }
}

/// A Secure Enclave that makes no keys.
private struct RefusingHardware: HardwareKeys {
    let isAvailable = true

    func makeKey(requiresUserPresence: Bool) throws -> (handle: Data, publicKey: Data) { throw CocoaError(.featureUnsupported) }
    func sign(_ data: Data, handle: Data, access: SecretAccess?) -> Data? { nil }
}

@MainActor
@Suite struct SSHKeyFormTests {
    private let store = SSHKeyStore(secrets: InMemorySecretStore(), hardware: SimulatedHardwareKeys())

    @Test func aStaleConfirmationCannotDeleteAReplacement() throws {
        let secrets = InMemorySecretStore()
        let keys = SSHKeyStore(secrets: secrets, hardware: SimulatedHardwareKeys())
        try keys.generate(named: "Studio")
        let displayed = try #require(keys.all().first)
        try keys.delete(named: displayed.name)
        try keys.generate(named: displayed.name)
        let replacement = try #require(keys.all().first)
        #expect(displayed.publicKey != replacement.publicKey)
        let privateEntry = SecretKey(appWide: .sshPrivateKey, name: displayed.name)
        let phrase = SecretKey(appWide: .keyPassphrase, name: displayed.name)
        try secrets.setSecret("fixture", for: phrase)
        try keys.delete(ifMatching: displayed)
        #expect(try keys.all() == [replacement])
        #expect(secrets.hasSecret(for: privateEntry) && secrets.hasSecret(for: phrase))
        try keys.delete(ifMatching: replacement)
        #expect(try keys.all().isEmpty)
        #expect(!secrets.hasSecret(for: privateEntry) && !secrets.hasSecret(for: phrase))
    }

    @Test func aStaleConfirmationCannotForgetAReplacement() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let endpoint = Endpoint(host: "studio.example", port: 2222)
        let original = KnownHostKey(algorithm: "ssh-ed25519", keyData: Data([1]), fingerprint: "one")
        let replacement = KnownHostKey(algorithm: "ssh-ed25519", keyData: Data([2]), fingerprint: "two")
        for hosts in [InMemoryKnownHostsStore(), FileHostKeyStore(fileURL: file)] as [any KnownHostsStore] {
            await hosts.remember(original, for: endpoint)
            let displayed = try #require(await hosts.all().first)
            await hosts.remember(replacement, for: endpoint)
            await hosts.remove(ifMatching: displayed)
            #expect(await hosts.knownKey(for: endpoint) == replacement)
            let current = try #require(await hosts.all().first)
            await hosts.remove(ifMatching: current)
            #expect(await hosts.all().isEmpty)
        }
    }

    @Test func unnamedKeyChoicesCountAsDraftsUntilRestored() {
        let form = SSHKeyFormModel(kind: .new, store: store, ownerCheck: .faceID)
        form.type = .ecdsa
        #expect(form.hasDraft)
        form.bits = 384
        #expect(form.hasDraft)
        form.type = .ed25519
        #expect(!form.hasDraft)
        form.storage.isInSecureEnclave = true
        #expect(form.hasDraft)
        form.storage = SSHKeyStorage()
        #expect(!form.hasDraft)
        for kind in [SSHKeyFormModel.Kind.new, .importing] {
            let draft = SSHKeyFormModel(kind: kind, store: store, ownerCheck: .faceID)
            draft.storage.protection.requiresUserPresence = true
            #expect(draft.hasDraft)
            draft.storage.protection.requiresUserPresence = false
            #expect(!draft.hasDraft)
            draft.storage.protection.includedInBackups = false
            #expect(draft.hasDraft)
            draft.storage.protection.includedInBackups = true
            #expect(!draft.hasDraft)
            draft.storage.protection.synchronizes = true
            #expect(draft.hasDraft)
            draft.storage.protection.synchronizes = false
            #expect(!draft.hasDraft)
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func theFormStaysBusyUntilCreationFinishes(succeeds: Bool) async throws {
        let hardware = DelayedHardware(succeeds: succeeds)
        let keys = SSHKeyStore(secrets: InMemorySecretStore(), hardware: hardware)
        let form = SSHKeyFormModel(kind: .new, store: keys, ownerCheck: .faceID)
        form.name = "Studio"
        form.storage.isInSecureEnclave = true
        let submitted = form.storage
        let save = Task { await form.save() }
        for await _ in hardware.started.stream { break }
        #expect(form.isSaving && !form.canSave)
        #expect(await form.save() == nil)
        hardware.finish.signal()
        let result = await save.value
        #expect(!form.isSaving && form.canSave)
        if succeeds {
            #expect(result?.name == "Studio" && result?.storage == submitted)
        } else {
            #expect(result == nil && form.problemPlace == .storage && form.problem != nil)
            #expect(form.name == "Studio" && form.storage == submitted)
            form.name = "Edited"
            #expect(form.name == "Edited" && form.hasDraft)
        }
    }

    @Test func aNameInUseIsExplainedAtTheNameAndKeepsTheForm() async throws {
        try store.generate(named: "Studio")
        let form = SSHKeyFormModel(kind: .new, store: store, ownerCheck: .faceID)
        #expect(!form.hasDraft)
        form.name = "Studio"
        form.type = .rsa
        #expect(form.hasDraft)
        #expect(await form.save() == nil)
        #expect(form.problem == SSHKeyError.nameInUse("Studio").message && form.problemPlace == .name)
        #expect(form.name == "Studio" && form.type == .rsa)
        form.name = "Studio 2"
        #expect(form.problem == nil)
        #expect(try store.all().map(\.name) == ["Studio"])
    }

    @Test func textThatIsNoKeyIsExplainedAtTheTextAndKept() async {
        let form = SSHKeyFormModel(kind: .importing, store: store, ownerCheck: .faceID)
        form.text = "ssh-ed25519 AAAA not-a-private-key"
        #expect(await form.save() == nil)
        #expect(form.problemPlace == .privateKey && form.problem != nil && !form.text.isEmpty)
        form.name = "Work"
        #expect(form.problem != nil, "the name has nothing to do with it")
        form.text += "!"
        #expect(form.problem == nil)
    }

    @Test func aStorageProblemGoesOnceTheKeyIsToBeKeptElsewhere() async throws {
        let store = SSHKeyStore(secrets: InMemorySecretStore(), hardware: RefusingHardware())
        let form = SSHKeyFormModel(kind: .new, store: store, ownerCheck: .faceID)
        form.storage.isInSecureEnclave = true
        #expect(await form.save() == nil)
        #expect(form.problemPlace == .storage && form.problem != nil)
        let unchanged = form.storage
        form.storage = unchanged
        form.name = "Work"
        #expect(form.problem != nil, "the key would still be kept there")
        form.storage.isInSecureEnclave = false
        #expect(form.problem == nil)
        #expect(await form.save() != nil)
    }

    @Test func aCheckTheDeviceCantMakeIsNotSaidToBeOn() {
        let form = SSHKeyFormModel(kind: .new, store: store, ownerCheck: .unavailable)
        form.storage.protection.requiresUserPresence = true
        #expect(!form.effectiveStorage.protection.requiresUserPresence)
    }

    @Test func forgettingOneHostLeavesTheOtherAndTheKeys() async throws {
        let hosts = InMemoryKnownHostsStore()
        try store.generate(named: "Studio")
        let key = KnownHostKey(algorithm: "ssh-ed25519", keyData: Data([1, 2, 3]), fingerprint: "SHA256:synthetic")
        await hosts.remember(key, for: Endpoint(host: "studio.example", port: 22))
        await hosts.remember(key, for: Endpoint(host: "studio.example", port: 2222))
        await hosts.remove(host: "studio.example", port: 2222)
        #expect(await hosts.all().map(\.port) == [22])
        #expect(try store.all().map(\.name) == ["Studio"])
    }
}

private struct DelayedHardware: HardwareKeys {
    let isAvailable = true
    let succeeds: Bool
    let started = AsyncStream<Void>.makeStream()
    let finish = DispatchSemaphore(value: 0)

    func makeKey(requiresUserPresence: Bool) throws -> (handle: Data, publicKey: Data) {
        started.continuation.yield()
        guard finish.wait(timeout: .now() + 10) == .success, succeeds else { throw CocoaError(.featureUnsupported) }
        return (Data([1]), Data([2]))
    }

    func sign(_ data: Data, handle: Data, access: SecretAccess?) -> Data? { nil }
}

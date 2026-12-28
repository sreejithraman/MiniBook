// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopTransport
import Testing
@testable import MiniBookKit

@Suite struct SettingsResetTests {
    @Test func resettingLeavesHowSessionsWereLeft() {
        var preferences = SessionPreferences()
        #expect(preferences.hasDefaultSettings)
        preferences.isFullScreen = true
        preferences.areControlsCollapsed = true
        preferences.controlStripPosition = ControlStripPosition(edge: .left, fraction: 0.25)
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

    @Test(arguments: [
        { $0.defaultInputPanel = .trackpad }, { $0.naturalScrolling = false }, { $0.pointerSpeed = 0.75 }, { $0.pointerMomentum = 1.1 },
        { $0.secondaryDisplayEdge = .left }, { $0.clipboardMode = .automatic }, { $0.startsPictureInPicture = false },
    ] as [@Sendable (inout SessionPreferences) -> Void])
    func anyOneSettingCanBeReset(change: @Sendable (inout SessionPreferences) -> Void) {
        var preferences = SessionPreferences()
        change(&preferences)
        #expect(!preferences.hasDefaultSettings)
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

// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Testing
@testable import TailRemoteBackend
@testable import MiniBookKit

@Suite struct TailRemoteTests {
    @MainActor private func newEditor(
        _ address: String, isNew: Bool = true, kind: ComputerKind? = nil,
        available: @escaping @Sendable (String) async -> Bool = { $0 == "desk.example.ts.net" }
    ) throws -> ComputerEditorModel {
        var network = NetworkSurroundings(hasTailscaleAddress: { true }, fullTailscaleName: { _ in "desk.example.ts.net" })
        network.tailRemoteKind = { name, _ in await available(name) ? .omarchy : nil }
        return ComputerEditorModel(
            configuration: ComputerConfiguration(host: address), kind: kind, isNew: isNew,
            repository: ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true)),
            secrets: InMemorySecretStore(), clock: InstantClock(), network: network, onSave: {}
        )
    }

    @MainActor @Test(arguments: ["desk.example.ts.net", "desk", "100.64.0.10"])
    func aNewComputerPrefersReachableTailRemote(address: String) async throws {
        let editor = try newEditor(address)
        await editor.lookUpComputer()
        #expect(editor.canChooseTailRemote && editor.isTailRemote)
        #expect(editor.address == address)
        #expect(editor.resolved().endpoint == Endpoint(host: "desk.example.ts.net", port: 7443))
        editor.useDetectedTailRemote = false
        let saved = try #require(await editor.save())
        #expect(saved.speaksDetectedProtocol && saved.host == address && saved.port == nil)
    }

    @MainActor @Test func detectedMacKeepsItsModelAndOffersScreenSharing() async throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(host: "desk.example.ts.net"), kind: .macMini, isNew: true,
            repository: repository, secrets: InMemorySecretStore(), clock: InstantClock(),
            network: .init(hasTailscaleAddress: { true }, tailRemoteKind: { _, _ in .mac }), onSave: {}
        )
        await editor.lookUpComputer()
        #expect(editor.isTailRemote && editor.automaticKind == .macMini)
        editor.useDetectedTailRemote = false
        #expect(editor.resolved().backendID == BackendID.appleScreenSharing)
        editor.useDetectedTailRemote = true
        let saved = try #require(await editor.save())
        #expect(repository.record(id: saved.id)?.kind == .macMini)
    }

    @MainActor @Test func immediateAddAlsoChecksForTailRemote() async throws {
        let editor = try newEditor("desk")
        let saved = try #require(await editor.save())
        #expect(saved.backendID == BackendID.tailRemote && saved.host == "desk.example.ts.net")
    }

    @MainActor @Test func lateDetectionCannotSwitchAnotherAddress() async throws {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (answers, reply) = AsyncStream<Bool>.makeStream()
        let editor = try newEditor("desk") { _ in
            signal.finish()
            return await answers.first(where: { _ in true }) ?? false
        }
        let lookup = Task { await editor.lookUpComputer() }
        for await _ in started {}
        editor.address = "studio.local"
        reply.yield(true)
        reply.finish()
        await lookup.value
        #expect(!editor.isTailRemote && editor.resolved().host == "studio.local")
    }

    @Test func theChoiceBelongsToTheComputerAtThatAddress() {
        var original = ComputerConfiguration(host: "desk.example.ts.net")
        original.prefersTailRemote = true
        var edited = original
        edited.host = "other.example.ts.net"
        var current = original
        current.takeChanges(from: original, to: edited)
        #expect(current.prefersTailRemote == nil)
        current.prefersTailRemote = false
        var stale = original
        stale.name = "Desk"
        current.takeChanges(from: original, to: stale)
        #expect(current.prefersTailRemote == false)
    }

    @MainActor @Test(arguments: [true, false], [ComputerKind.omarchy, .macStudio])
    func savedComputerAsksOnceAndKeepsItsScreenSharingSettings(accept: Bool, kind: ComputerKind) async throws {
        var fixture = try Fixture()
        fixture.computer.awayHost = "desk.example.ts.net"
        let original = fixture.computer
        fixture.repository.save(original, now: fixture.clock.now)
        fixture.repository.setKind(kind, id: original.id)
        fixture.network.hasTailscaleAddress = { true }
        fixture.network.tailRemoteKind = { name, _ in name == "desk.example.ts.net" ? (kind.isMac ? .mac : .omarchy) : nil }
        var tailRemote = fastScenario()
        tailRemote.account = nil
        tailRemote.desktopEnvironment = kind.isMac ? nil : .hyprland
        fixture.vnc = RecordingBackend([tailRemote], id: BackendID.tailRemote)
        var wayShare = fastScenario()
        wayShare.desktopEnvironment = tailRemote.desktopEnvironment
        fixture.backend = RecordingBackend([wayShare])
        let initial = try await fixture.connectedModel()
        try await waitUntil { fixture.repository.tailRemoteOffers[original.id] != nil }
        #expect(initial.tailRemoteOffer == nil && initial.computer.backendID == original.backendID)
        initial.disconnect()
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.tailRemoteOffer != nil }
        #expect(fixture.backend.attempts == 1)
        model.chooseTailRemote(accept)
        try await waitUntil { model.phase == .connected }
        #expect((model.computer.backendID == BackendID.tailRemote) == accept)
        if accept && kind.isMac {
            #expect(model.mainDisplayAdvice.contains("Computer’s Displays under Display"))
            #expect(!model.mainDisplayAdvice.contains("turn off Fit This Device"))
        }
        model.disconnect()
        var expected = original
        expected.prefersTailRemote = accept
        #expect(fixture.repository.record(id: original.id)?.configuration == expected)
        #expect(fixture.secrets.hasSecret(for: .remoteDesktopPassword(for: original)))
        fixture.computer = expected
        let second = try await fixture.connectedModel()
        #expect(second.tailRemoteOffer == nil)
        #expect((second.computer.backendID == BackendID.tailRemote) == accept)
        second.disconnect()
        fixture.network.tailRemoteKind = { _, _ in nil }
        let offline = try await fixture.connectedModel()
        #expect(offline.computer.backendID == original.backendID)
        offline.disconnect()
    }

    @MainActor @Test func slowDiscoveryDoesNotDelayScreenSharing() async throws {
        var fixture = try Fixture(holdingAttempt: 1)
        fixture.computer.awayHost = "desk.example.ts.net"
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.setKind(.mac, id: fixture.computer.id)
        fixture.network.hasTailscaleAddress = { true }
        let (answers, continuation) = AsyncStream<ComputerKind>.makeStream()
        defer { continuation.finish() }
        fixture.network.tailRemoteKind = { _, _ in await answers.first(where: { _ in true }) }
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.start()
        try await waitUntil { fixture.backend.attempts == 1 }
        #expect(model.tailRemoteOffer == nil)
        continuation.yield(.mac)
        try await waitUntil { fixture.repository.tailRemoteOffers[fixture.computer.id] != nil }
        fixture.backend.answerHeldAttempt()
        try await waitUntil { model.phase == .connected }
        #expect(model.tailRemoteOffer == nil)
    }

    @MainActor @Test func aPositiveCheckSurvivesRelaunchButNotAChangeOfAddress() throws {
        let fixture = try Fixture()
        let defaults = fixture.defaults
        func reopen() -> ComputerRepository {
            ComputerRepository(container: fixture.repository.container, offerDefaults: defaults)
        }
        var computer = fixture.computer
        computer.awayHost = "desk.example.ts.net"
        let library = reopen()
        library.save(computer, now: fixture.clock.now)
        library.tailRemoteOffers[computer.id] = .init(isMac: true, control: false)
        let next = reopen()
        #expect(next.tailRemoteOffers[computer.id]?.control == false)
        computer.awayHost = "other.example.ts.net"
        next.save(computer, now: fixture.clock.now)
        #expect(reopen().tailRemoteOffers[computer.id] == nil)
    }

    @MainActor @Test func dismissingTheOfferDoesNotChooseOrConnect() async throws {
        var fixture = try Fixture()
        fixture.computer.host = "desk.example.ts.net"
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.setKind(.omarchy, id: fixture.computer.id)
        fixture.network.hasTailscaleAddress = { true }
        fixture.network.tailRemoteKind = { _, _ in .omarchy }
        fixture.repository.tailRemoteOffers[fixture.computer.id] = .init(isMac: false, control: true)
        let model = fixture.makeModel()
        model.start()
        try await waitUntil { model.tailRemoteOffer != nil }
        model.disconnect()
        model.chooseTailRemote(true)
        #expect(fixture.backend.attempts == 0)
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.prefersTailRemote == nil)
    }

    @MainActor @Test func detectionPreservesExistingChoices() async throws {
        let skip: @Sendable (String) async -> Bool = { _ in
            Issue.record("An explicit connection was checked for TailRemote")
            return true
        }
        let password = try newEditor("desk", available: skip)
        password.password = "entered"
        let tunnel = try newEditor("desk", available: skip)
        tunnel.configuration.tunnel.isEnabled = true
        for editor in [
            password, tunnel, try newEditor("desk", isNew: false, available: skip),
            try newEditor("desk", kind: .macMini), try newEditor("desk.local", available: skip),
            try newEditor("desk:5901", available: skip), try newEditor("user@desk", available: skip),
            try newEditor("vnc://desk", available: skip)
        ] {
            await editor.lookUpComputer()
            #expect(!editor.canChooseTailRemote && !editor.isTailRemote)
        }
        let unavailable = try newEditor("desk", available: { _ in false })
        await unavailable.lookUpComputer()
        #expect(!unavailable.isTailRemote && unavailable.suggestedFullName == "desk.example.ts.net")
    }

    private func tailRemoteScenario() -> SimulationScenario {
        var scenario = fastScenario()
        scenario.account = nil
        return scenario
    }

    @MainActor @Test func tailRemoteCannotAskForTheSSHOrDesktopLogin() async throws {
        var fixture = try Fixture()
        fixture.backend = RecordingBackend([fastScenario()], id: BackendID.tailRemote)
        let computer = fixture.computer.usingTailRemote(on: "desk.example.ts.net")
        // The simulated peer asks for credentials which would succeed if it got the prompt handler.
        await #expect(throws: ConnectionFailure.cancelled) {
            try await fixture.ladder.connect(to: computer, options: SessionOptions(),
                                             prompts: StaticPromptHandler(username: "demo", password: "demo")) { _ in }
        }
        #expect(fixture.backend.attempts == 1)
    }

    @MainActor @Test func changedCodecRedialsWithH264AndKeepsTheQualitySetting() async throws {
        var fixture = try Fixture()
        fixture.backend = RecordingBackend([tailRemoteScenario()], id: BackendID.tailRemote)
        fixture.computer.backendID = BackendID.tailRemote
        fixture.computer.quality = .dataSaver
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let first = try #require(fixture.backend.sessions.first)
        first.simulateDisconnect(.mediaStalled(.codecChanged))
        try await waitUntil { fixture.backend.sessions.count == 2 && model.phase == .connected }
        #expect(fixture.backend.requestedOptions.map(\.allowsHEVC) == [true, false])
        #expect(fixture.backend.requestedOptions.last?.quality == .dataSaver)
        let next = try #require(fixture.backend.sessions.last)
        next.simulateDisconnect(.hostInterruption(.replaced))
        try await waitUntil { model.phase == .ended(.hostInterruption(.replaced)) }
        #expect(fixture.backend.attempts == 2)
    }

    @Test func lockHasAnActionableMessageAndOnlyManualRetry() {
        let failure = ConnectionFailure.hostInterruption(.locked)
        #expect(failure.title == "Computer Locked")
        #expect(failure.message == "Unlock the remote computer, then try again.")
        #expect(DisconnectReason.hostInterruption(.locked).message == failure.message)
        #expect(DisconnectReason.hostInterruption(.locked).message(naming: "Desk") == "The connection to “Desk” ended. \(failure.message)")
        #expect(!failure.isWorthRetrying)
        #expect(failure.recoveryActions == [.retry])
    }

    @MainActor @Test(arguments: [true, false])
    func primaryDisplayNoticeOnlyWhenFitWasRequested(fit: Bool) async throws {
        var fixture = try Fixture()
        fixture.backend = RecordingBackend([tailRemoteScenario()], id: BackendID.tailRemote)
        fixture.computer.backendID = BackendID.tailRemote
        fixture.computer.display = fit ? .fitToDevice : .remoteDisplays
        fixture.computer.observeOnly = true
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.layout.displays.first?.kind == .physical)
        #expect(model.computer.display == fixture.computer.display)
        #expect(model.computer.observeOnly)
        #expect(!model.offersHDR)
        if fit {
            #expect(model.banner?.title == "Using the Primary Display")
            #expect(model.banner?.kind == .information)
        } else {
            #expect(model.banner == nil)
        }
    }

    @MainActor @Test func onlyARejectedResizeShowsANoticeOnAFittedDesktop() async throws {
        var fixture = try Fixture()
        fixture.backend = RecordingBackend([tailRemoteScenario()], id: BackendID.tailRemote)
        fixture.computer.backendID = BackendID.tailRemote
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: .zero, deviceScale: 3)
        model.start()
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected }
        #expect(model.layout.displays.first?.kind == .virtual)
        #expect(model.banner == nil)

        let server = try #require(fixture.backend.sessions.last)
        server.refuseNextDisplayChange()
        model.stageLayoutChanged(size: CGSize(width: 874, height: 402), safeArea: .zero, deviceScale: 3)
        await model.waitUntilPaneIsSizedFor(answered: true)
        #expect(model.banner?.title == "Couldn’t Resize the Display")
        #expect(model.phase == .connected)
        #expect(model.layout.displays.first?.kind == .virtual)
        #expect(fixture.backend.attempts == 1)
    }

    @MainActor @Test func rotationStillResizesWhenVideoIsDownscaled() async throws {
        var scenario = tailRemoteScenario()
        scenario.desktopEnvironment = .hyprland
        scenario.fixedVirtualPixelSize = PixelSize(width: 456, height: 992)
        var fixture = try Fixture()
        fixture.backend = RecordingBackend([scenario], id: BackendID.tailRemote)
        fixture.computer.backendID = BackendID.tailRemote
        fixture.computer.display = .fitToDevice
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: .zero, deviceScale: 3)
        model.start()
        try await waitUntil { model.phase == .connected && model.selectedDisplay?.kind == .virtual }
        let server = try #require(fixture.backend.sessions.last)
        let initial = server.requestedDisplays.count
        for (index, size) in [CGSize(width: 874, height: 402), CGSize(width: 402, height: 874)].enumerated() {
            model.stageLayoutChanged(size: size, safeArea: .zero, deviceScale: 3)
            await model.waitUntilPaneIsSizedFor(answered: true)
            #expect(server.requestedDisplays.count == initial + index + 1)
        }
        #expect(fixture.backend.attempts == 1)
    }

    @MainActor @Test(arguments: [true, false])
    func pasteUsesHostModifierAfterSendingText(mac: Bool) async throws {
        var fixture = try Fixture()
        let modifier: KeyCode = mac ? .leftCommand : .leftControl
        var scenario = tailRemoteScenario()
        scenario.desktopEnvironment = mac ? nil : .hyprland
        fixture.backend = RecordingBackend([scenario], id: BackendID.tailRemote)
        fixture.computer.backendID = BackendID.tailRemote
        fixture.computer.clipboardEnabled = true
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let server = try #require(fixture.backend.sessions.last)
        model.paste("swift test", changeCount: nil)
        try await waitUntil {
            server.receivedInput.contains { event in
                if case .key(let key) = event { return key.key == modifier && key.phase == .up }
                return false
            }
        }
        #expect(server.remoteClipboard.first?.text == "swift test")
        let keys = server.receivedInput.compactMap { event -> KeyCode? in
            if case .key(let key) = event { return key.key }
            return nil
        }
        #expect(keys == [modifier, .v, .v, modifier])
    }

    /// The copy takes its time, from the Paste button and from ⌘V, whose ⌘ is still held.
    @MainActor @Test(arguments: [true, false], [false, true])
    func aSlowCopyIsPastedWithTheHostsModifier(mac: Bool, hardware: Bool) async throws {
        var fixture = try Fixture()
        var scenario = tailRemoteScenario()
        scenario.desktopEnvironment = mac ? nil : .hyprland
        fixture.backend = RecordingBackend([scenario], id: BackendID.tailRemote)
        fixture.computer.backendID = BackendID.tailRemote
        fixture.computer.clipboardEnabled = true
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let server = try #require(fixture.backend.sessions.last)
        var start = 0
        func received() -> ArraySlice<InputEvent> { server.receivedInput.dropFirst(start) }
        func keys() -> [KeyEvent] { received().compactMap { if case .key(let key) = $0 { key } else { nil } } }
        for outcome in [DeviceClipboardRead.refused, .text("slow", changeCount: nil)] {
            let (answers, answer) = AsyncStream<DeviceClipboardRead>.makeStream()
            let read = DeviceClipboardRead.waiting(Task {
                for await answer in answers { return answer }
                return .failed
            })
            if hardware {
                model.keyDown(.leftCommand, source: .hardware)
                model.pasteFromHardwareKeyboard(read)
            } else {
                model.paste { read }
            }
            model.insertText("after")
            try await Task.sleep(for: .milliseconds(50))
            #expect(!keys().contains { $0.key == .v } && !received().contains(.text("after")))
            answer.yield(outcome)
            try await waitUntil { received().contains(.text("after")) }
            if case .refused = outcome {
                #expect(model.banner?.title == "Pasting Is Off" && !keys().contains { $0.key == .v })
                model.dismissBanner()
                model.releaseAllInput()
                start = server.receivedInput.count
            }
        }
        let sent = keys(), down = try #require(sent.firstIndex { $0.key == .v })
        #expect(sent.filter { $0.key == .v }.map(\.phase) == [.down, .up] && server.remoteClipboard.first?.text == "slow")
        // Super would make it another shortcut on Omarchy.
        let held = sent[..<down].reduce(into: Set<KeyCode>()) { held, event in
            guard let key = event.key else { return }
            if event.phase == .up { held.remove(key) } else { held.insert(key) }
        }
        #expect(held == [mac ? .leftCommand : .leftControl])
    }

    @MainActor @Test func pastedHostSelectsOnlyTailRemote() throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(host: ""), isNew: true, repository: repository,
            secrets: InMemorySecretStore(), clock: InstantClock(), onSave: {}
        )
        let host = "desktop.tail123.ts.net"
        editor.address = "https://\(host):7443/"
        #expect(editor.canSave)
        #expect(editor.resolved().backendID == "tailremote")
        editor.commitAddress()
        #expect(editor.resolved().endpoint == Endpoint(host: host, port: 7443))
        #expect(editor.resolved().backendID == "tailremote")
        let ladder = ConnectionLadder(registry: AppEnvironment.liveRegistry(), transports: SimulatedTransportFactory())
        #expect(ladder.steps(for: editor.resolved()) == [.init(backendID: BackendID.tailRemote, mode: .highPerformance)])
        for invalid in ["http://\(host):7443", "https://other.example:7443", "https://\(host):7443/?token=x",
                        "https://user@\(host):7443", "https://\(host):7443/api", "https://\(host):5900"] {
            editor.address = invalid
            #expect(!editor.canSave)
        }
        editor.address = "\(host):7443"
        #expect(editor.resolved().speaksDetectedProtocol)
    }

    @Test func standardModeKeepsThePhysicalDesktopAndSSHIdentity() throws {
        var computer = ComputerConfiguration(host: "desk.local", mode: .standard, display: .fitToDevice)
        computer.username = "local"
        computer.tunnel.username = "files"
        computer.tunnel.keyName = "desktop-key"
        computer.tunnel.host = computer.host
        computer.tunnel.port = 2222
        computer.audioEnabled = true
        let remote = computer.usingTailRemote(on: "desk.example.ts.net")
        #expect(remote.display == .remoteDisplays && !remote.audioEnabled)
        #expect(!remote.tunnel.isEnabled)
        #expect(remote.fileAccessTarget.username == "files")
        #expect(remote.fileAccessTarget.keyName == "desktop-key")
        #expect(remote.fileAccessTarget.server == Endpoint(host: remote.host, port: 2222))
        let unknown = try JSONDecoder().decode(ComputerConfiguration.Quality.self, from: Data(#""futureQuality""#.utf8))
        #expect(unknown == .adaptive)
    }

    @MainActor @Test func turningOffFitInTheEditorReconnectsToThePhysicalDesktop() async throws {
        let fixture = try Fixture()
        var computer = fixture.computer.usingTailRemote(on: "desk.example.ts.net")
        computer.display = .fitToDevice
        fixture.repository.save(computer, now: fixture.clock.now)
        let editor = ComputerEditorModel(configuration: computer, isNew: false, repository: fixture.repository,
                                         secrets: fixture.secrets, clock: fixture.clock, onSave: {})
        #expect(editor.fitsTailRemoteDisplay)
        editor.fitsTailRemoteDisplay = false
        let saved = try #require(await editor.save())
        #expect(saved.backendID == BackendID.tailRemote && saved.display == .remoteDisplays)
        #expect(fixture.repository.record(id: computer.id)?.configuration.display == .remoteDisplays)
    }

    @MainActor @Test func editingATailRemoteNameKeepsTheFilesPassword() async throws {
        let fixture = try Fixture()
        let computer = fixture.computer.usingTailRemote(on: "desk.example.ts.net")
        fixture.repository.save(computer, now: fixture.clock.now)
        let key = SecretKey.sshPassword(for: computer, server: computer.tunnelServer)
        try fixture.secrets.setSecret("files", for: key)
        let editor = ComputerEditorModel(configuration: computer, isNew: false, repository: fixture.repository,
                                         secrets: fixture.secrets, clock: fixture.clock, onSave: {})
        editor.configuration.name = "Renamed"
        #expect(editor.addressProblem == nil)
        #expect(editor.canSave)
        #expect(await editor.save()?.name == "Renamed")
        #expect(fixture.secrets.hasSecret(for: key))
    }

    private struct FirstViewer: RemoteDesktopBackend {
        let descriptor = TailRemoteBackend().descriptor
        let session: TailRemoteSession
        func connect(_ request: ConnectionRequest) async throws(ConnectionFailure) -> any RemoteSession {
            guard session.state == .connected else { throw .hostInterruption(.locked) }
            return session
        }
    }

    @MainActor @Test func attachingATailRemoteSessionCarriesTheSelectedMacDisplays() async throws {
        let fixture = try Fixture()
        let computer = fixture.computer.usingTailRemote(on: "desk.example.ts.net")
        let host = try TailRemoteHost(endpoint: computer.endpoint) { request in
            if request.url?.path == "/api/status" {
                return (200, Data(#"{"platform":"macos","displays":[{"id":"aaaaaaaa-0000-0000-0000-000000000001","primary":true}]}"#.utf8))
            }
            return (200, Data(#"{"id":"virtual","isVirtual":true,"width":800,"height":600,"pixelWidth":800,"pixelHeight":600}"#.utf8))
        }
        let choice = try await host.select(.virtual([.init(pointSize: .init(width: 800, height: 600), scale: 1)]))
        let viewer = try TailRemoteSession(host: host, platform: choice.platform, audio: false, control: false,
                                           macDisplays: choice.macDisplays)
        var ladder = fixture.ladder
        ladder.registry.register(FirstViewer(session: viewer))
        let dependencies = SessionModel.Dependencies(ladder: ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard,
                                                     clock: fixture.clock, repository: fixture.repository, defaults: fixture.defaults)
        let model = SessionModel(computer: computer, kind: .mac, dependencies: dependencies)
        model.windowScreenChanged(showsHDR: false)
        model.start()
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected }
        let screens = try #require(model.tailRemoteDisplays)
        #expect(screens.primary == UUID(uuidString: "aaaaaaaa-0000-0000-0000-000000000001"))
        #expect(screens.shown == nil && screens.physical.count == 1)
    }

    @MainActor @Test func backgroundExpiryResumesWithoutReplacingAnotherViewerOrHoldingTheMac() async throws {
        let fixture = try Fixture()
        let computer = fixture.computer.usingTailRemote(on: "desk.example.ts.net")
        let host = try TailRemoteHost(endpoint: computer.endpoint) { request in
            #expect(request.url?.path == "/api/status")
            return (200, Data(#"{"platform":"macos","displays":[{"id":"main"}],"sessions":[{"id":"another"}]}"#.utf8))
        }
        let viewer = try TailRemoteSession(host: host, platform: .macos, audio: false, control: false)
        var ladder = fixture.ladder
        ladder.registry.register(FirstViewer(session: viewer))
        var dependencies = SessionModel.Dependencies(ladder: ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard,
                                                     clock: fixture.clock, repository: fixture.repository, defaults: fixture.defaults)
        dependencies.reconnection = fixture.reconnection
        let model = SessionModel(computer: computer, kind: .mac, dependencies: dependencies)
        model.windowScreenChanged(showsHDR: false)
        model.start()
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected }
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        await model.backgroundTimeExpired()
        #expect(dependencies.recentDepartures.timeLeft(for: computer.id, at: fixture.clock.uptime) == .zero)
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await waitUntil {
            if case .failed = model.phase { return true }
            return model.phase == .connected
        }
        #expect(model.phase == .failed(.hostInterruption(.replaced)))
    }

    @MainActor @Test func savedHostReopensWithOneProtocolAndNoTunnel() async throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let secrets = InMemorySecretStore()
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(), isNew: true, repository: repository,
            secrets: secrets, clock: InstantClock(), onSave: {}
        )
        let url = "https://desk.example.ts.net:7443"
        editor.awayAddress = "second.local"
        editor.configuration.tunnel.isEnabled = true
        editor.address = url
        #expect(editor.resolved().display == .remoteDisplays)
        editor.fitsTailRemoteDisplay = true
        editor.usesDataSaver = true
        editor.configuration.clipboardEnabled = true
        let saved = await editor.save()
        let id = try #require(saved?.id)
        let record = try #require(repository.record(id: id))
        #expect(record.kind == nil)
        #expect(record.configuration.awayHost.isEmpty)
        #expect(!record.configuration.tunnel.isEnabled)
        let ladder = ConnectionLadder(registry: AppEnvironment.liveRegistry(), transports: SimulatedTransportFactory())
        #expect(ladder.steps(for: record.configuration) == [.init(backendID: "tailremote", mode: .highPerformance)])
        let edit = ComputerEditorModel(
            configuration: record.configuration, isNew: false, repository: repository,
            secrets: secrets, clock: InstantClock(), onSave: {}
        )
        #expect(edit.fitsTailRemoteDisplay)
        #expect(edit.usesDataSaver)
        #expect(edit.configuration.clipboardEnabled)
        #expect(edit.address == url)
        #expect(!edit.hasChanges)
        edit.address = "desk.example.ts.net"
        #expect(!edit.canSave)
        edit.address = url
        #expect(edit.canChooseTailRemote && edit.useDetectedTailRemote)
        edit.useDetectedTailRemote = false
        #expect(edit.address == "desk.example.ts.net")
        #expect(edit.canSave && !edit.isTailRemote)
        edit.useDetectedTailRemote = true
        #expect(edit.address == url && edit.isTailRemote)
        edit.useDetectedTailRemote = false
        let restored = try #require(await edit.save())
        #expect(restored.backendID == BackendID.appleScreenSharing)
        #expect(restored.prefersTailRemote == false)
        #expect(restored.port == nil && restored.endpoint.port == 5900)
        #expect(restored.quality == .adaptive)
    }
}

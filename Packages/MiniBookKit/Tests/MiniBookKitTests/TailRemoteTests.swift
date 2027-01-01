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

    @MainActor @Test func detectedMacKeepsItsModelAndDefaultsToScreenSharing() async throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(host: "desk.example.ts.net"), kind: .macMini, isNew: true,
            repository: repository, secrets: InMemorySecretStore(), clock: InstantClock(),
            network: .init(hasTailscaleAddress: { true }, tailRemoteKind: { _, _ in .mac }), onSave: {}
        )
        await editor.lookUpComputer()
        #expect(editor.canChooseTailRemote && !editor.isTailRemote && editor.automaticKind == .macMini)
        editor.useDetectedTailRemote = false
        #expect(editor.resolved().backendID == BackendID.appleScreenSharing)
        editor.useDetectedTailRemote = true
        let saved = try #require(await editor.save())
        #expect(repository.record(id: saved.id)?.kind == .macMini)
    }

    @MainActor @Test(arguments: [true, false])
    func addingAMacOnlyAnswersAVisibleChoice(lookUpFirst: Bool) async throws {
        var fixture = try Fixture(savePassword: false)
        fixture.network = .simulated(tailscale: .connected, tailRemoteMac: true)
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(host: "studio-mac"), isNew: true,
            repository: fixture.repository, secrets: fixture.secrets, clock: InstantClock(), network: fixture.network, onSave: {}
        )
        if lookUpFirst {
            await editor.lookUpComputer()
            #expect(editor.canChooseTailRemote && !editor.isTailRemote)
        }
        let saved = try #require(await editor.save())
        #expect(saved.backendID == BackendID.appleScreenSharing && saved.host == "studio-mac")
        #expect(saved.prefersTailRemote == (lookUpFirst ? false : nil))
        #expect(fixture.repository.record(id: saved.id)?.kind == .mac)
        fixture.computer = saved
        fixture.repository.tailRemoteOffers[saved.id] = .init(isMac: true, control: true)
        let model = fixture.makeModel()
        model.start()
        defer { model.disconnect() }
        #expect((model.tailRemoteOffer == nil) == lookUpFirst)
        #expect(model.computer.backendID == BackendID.appleScreenSharing)
    }

    @MainActor @Test func lateMacDetectionKeepsTypingAndOffersBothMethods() async throws {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let (answers, reply) = AsyncStream<ComputerKind>.makeStream()
        let fixture = try Fixture()
        var network = NetworkSurroundings(hasTailscaleAddress: { true }, tailRemoteKind: { _, _ in
            signal.finish()
            return await answers.first(where: { _ in true })
        })
        network.tailRemoteClock = StillClock()
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(host: "desk.example.ts.net"), isNew: true,
            repository: fixture.repository, secrets: fixture.secrets, clock: InstantClock(),
            network: network, onSave: {}
        )
        let lookup = Task { await editor.lookUpComputer() }
        for await _ in started {}
        editor.configuration.username = "alex"
        reply.yield(.mac)
        reply.finish()
        await lookup.value
        #expect(editor.canChooseTailRemote && !editor.isTailRemote)
        #expect(editor.configuration.username == "alex")
        editor.useDetectedTailRemote = true
        #expect(editor.isTailRemote)
        editor.useDetectedTailRemote = false
        #expect(editor.resolved().username == "alex")
    }

    @MainActor @Test func switchingMethodsKeepsBothSetsOfSettingsAfterReopening() async throws {
        let fixture = try Fixture()
        func open(_ saved: ComputerConfiguration? = nil) -> ComputerEditorModel {
            ComputerEditorModel(
                configuration: saved ?? ComputerConfiguration(host: "studio-mac"), kind: .macStudio, isNew: saved == nil,
                repository: fixture.repository, secrets: fixture.secrets, clock: InstantClock(),
                network: .simulated(tailscale: .connected, tailRemoteMac: true), onSave: {}
            )
        }
        let editor = open()
        editor.awayAddress = "studio-mac.tail1234.ts.net"
        await editor.lookUpComputer()
        editor.configuration.username = "alex"
        editor.password = "entered"
        editor.portText = "5902"
        editor.wakeAddressText = "3c:22:fb:5d:9a:10"
        editor.configuration.tunnel.isEnabled = true
        editor.configuration.tunnel.host = "jump.local"
        editor.tunnelPassword = "tunnel"
        editor.tunnelPortText = "2200"
        editor.configuration.quality = .full
        editor.configuration.display = .fitToDevice
        editor.useDetectedTailRemote = true
        editor.usesDataSaver = true
        editor.fitsTailRemoteDisplay = false
        #expect(editor.isTailRemote && editor.canSave)
        let saved = try #require(await editor.save())
        let connection = saved.connection
        #expect(connection.backendID == BackendID.tailRemote && !connection.tunnel.isEnabled && connection.awayHost.isEmpty)
        #expect(connection.display == .remoteDisplays && connection.quality == .dataSaver)
        #expect(connection.wakeAddress == nil && saved.wakeAddress != nil)
        let ladder = ConnectionLadder(registry: AppEnvironment.liveRegistry(), transports: SimulatedTransportFactory())
        #expect(ladder.steps(for: saved.connection) == [.init(backendID: BackendID.tailRemote, mode: .highPerformance)])
        let edit = open(try #require(fixture.repository.record(id: saved.id)?.configuration))
        #expect(edit.isTailRemote && edit.usesDataSaver && !edit.fitsTailRemoteDisplay)
        #expect(!edit.hasChanges)
        edit.useDetectedTailRemote = false
        #expect(!edit.isTailRemote && edit.address == "studio-mac" && edit.portText == "5902")
        #expect(edit.configuration.username == "alex" && edit.password == "entered")
        #expect(edit.awayAddress == "studio-mac.tail1234.ts.net" && edit.tunnelPassword == "tunnel")
        #expect(edit.isTunnelEnabled && edit.configuration.tunnel.host == "jump.local" && edit.tunnelPortText == "2200")
        #expect(edit.configuration.quality == .full && edit.configuration.display == .fitToDevice)
        let sharing = try #require(await edit.save())
        let again = open(sharing)
        #expect(!again.isTailRemote && again.canChooseTailRemote)
        again.useDetectedTailRemote = true
        #expect(again.isTailRemote && again.usesDataSaver && !again.fitsTailRemoteDisplay)
    }

    @MainActor @Test func aNewTailRemoteMacDoesNotTryScreenSharingWhenUnavailable() async throws {
        var fixture = try Fixture(savePassword: false)
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(host: "studio-mac"), isNew: true,
            repository: fixture.repository, secrets: fixture.secrets, clock: InstantClock(),
            network: .simulated(tailscale: .connected, tailRemoteMac: true), onSave: {}
        )
        await editor.lookUpComputer()
        editor.useDetectedTailRemote = true
        fixture.computer = try #require(await editor.save())
        var offline = tailRemoteScenario()
        offline.failure = (.reachingHost, .unreachable(host: "studio-mac.tail1234.ts.net", detail: ""))
        fixture.vnc = RecordingBackend([offline], id: BackendID.tailRemote)
        let model = fixture.makeModel()
        model.start()
        defer { model.disconnect() }
        try await waitUntil {
            if case .failed = model.phase { return true }
            return fixture.backend.attempts > 0
        }
        #expect(fixture.backend.attempts == 0 && fixture.vnc?.hosts == ["studio-mac.tail1234.ts.net"])
        #expect(model.computer.backendID == BackendID.tailRemote)
        guard case .failed(let failure) = model.phase else {
            Issue.record("Expected a TailRemote connection failure")
            return
        }
        #expect(failure.message(connectingTo: model.computer, naming: nil).contains("TailRemote didn’t respond"))
        #expect(failure.recoveryActions(for: model.computer) == [.retry, .editConnection])
        model.perform(.editConnection)
        #expect(model.wantsEditor)
    }

    @MainActor @Test(arguments: [nil, false, true] as [Bool?])
    func editingASavedMacShowsItsMethodWithoutChangingIt(preference: Bool?) async throws {
        var fixture = try Fixture()
        fixture.computer.awayHost = "studio-mac.tail1234.ts.net"
        fixture.computer.prefersTailRemote = preference
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        let editor = ComputerEditorModel(
            configuration: fixture.computer, kind: .mac, isNew: false, repository: fixture.repository,
            secrets: fixture.secrets, clock: InstantClock(), network: .simulated(tailscale: .connected, tailRemoteMac: true), onSave: {}
        )
        await editor.lookUpComputer()
        #expect(editor.canChooseTailRemote && editor.isTailRemote == (preference == true))
        #expect(!editor.hasChanges)
        var unchanged = fixture.computer
        unchanged.prefersTailRemote = preference ?? false
        #expect(await editor.save() == unchanged)
        editor.useDetectedTailRemote = preference != true
        let changed = try #require(await editor.save())
        #expect(changed.prefersTailRemote == (preference != true))
        #expect(changed.awayHost == fixture.computer.awayHost)
        if preference != true {
            #expect(changed.connection.backendID == BackendID.tailRemote)
            #expect(changed.connection.endpoint == Endpoint(host: "studio-mac.tail1234.ts.net", port: 7443))
        }
        #expect(fixture.secrets.hasSecret(for: .remoteDesktopPassword(for: changed)))
    }

    @MainActor @Test func anOutstandingMacOfferCannotOverrideANewerChoice() throws {
        var fixture = try Fixture()
        fixture.computer.host = "studio-mac.tail1234.ts.net"
        fixture.network = .simulated(tailscale: .connected, tailRemoteMac: true)
        let id = fixture.computer.id
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.setKind(.mac, id: id)
        fixture.repository.tailRemoteOffers[id] = .init(isMac: true, control: true)
        let model = fixture.makeModel()
        model.start()
        defer { model.disconnect() }
        #expect(model.tailRemoteOffer != nil)
        fixture.computer.prefersTailRemote = false
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        model.chooseTailRemote(true)
        #expect(fixture.repository.record(id: id)?.configuration.prefersTailRemote == false)
    }

    @MainActor @Test func aBlankNameFollowsTheMacAcrossMethodsButNotToAnotherAddress() async throws {
        var fixture = try savedMac("studio-mac")
        let id = fixture.computer.id
        fixture.computer.name = ""
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.recordConnection(id: id, mode: .standard, remoteName: "Studio Mac", at: fixture.clock.now)
        let library = macLibrary(fixture)
        fixture.computer = try await chooseDirect(library, id)
        #expect(fixture.computer.name.isEmpty && library.items.first?.name == "Studio Mac")
        let session = try await fixture.connectedModel()
        #expect(session.computer.host == "studio-mac.tail1234.ts.net")
        #expect(session.title == "Studio Mac" && session.computer.displayName == "Studio Mac")
        #expect(session.prompts.computerName == "Studio Mac")
        session.disconnect()

        let sharing = try #require(library.editor(for: id))
        #expect(sharing.namePlaceholder == "Studio Mac")
        sharing.useDetectedTailRemote = false
        fixture.computer = try #require(await sharing.save())
        #expect(fixture.computer.name.isEmpty && library.items.first?.name == "Studio Mac")
        #expect(fixture.makeModel().title == "Studio Mac")

        let moved = try #require(library.editor(for: id))
        moved.address = "office-mac"
        #expect(moved.namePlaceholder == "office-mac")
        await moved.lookUpComputer()
        moved.useDetectedTailRemote = true
        fixture.computer = try #require(await moved.save())
        let office = fixture.makeModel()
        #expect(office.computer.host == "office-mac.tail1234.ts.net")
        #expect(office.title == "office-mac" && office.computer.displayName == "office-mac")
        #expect(fixture.computer.name.isEmpty && library.items.first?.name == "office-mac")
    }

    @MainActor @Test(arguments: [false, true])
    func editingTheMacFilesAccountUsesTheCurrentLogin(moveServer: Bool) async throws {
        var fixture = try savedMac("studio-mac")
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        let full = Endpoint(host: "studio-mac.tail1234.ts.net", port: 22)
        let edit = try #require(library.editor(for: id))
        edit.configuration.username = "desktop"
        edit.password = "screen"
        edit.configuration.tunnel.host = full.host
        edit.configuration.tunnel.username = "alex"
        edit.tunnelPassword = "files"
        await edit.lookUpComputer()
        edit.useDetectedTailRemote = true
        _ = try #require(await edit.save())

        let settings = try #require(library.editor(for: id))
        settings.useDetectedTailRemote = false
        if moveServer { settings.configuration.tunnel.host = "jump.local" }
        settings.configuration.tunnel.username = "sam"
        settings.tunnelPassword = "updated"
        settings.useDetectedTailRemote = true
        fixture.computer = try #require(await settings.save())
        let key = SecretKey.sshPassword(for: fixture.computer, server: full)
        #expect(try fixture.secrets.secret(for: key) == (moveServer ? nil : "updated"))

        var server = ScriptedSSHConnector.Server()
        server.password = moveServer ? "new" : "updated"
        let connector = ScriptedSSHConnector(server)
        let hosts = InMemoryKnownHostsStore()
        await hosts.remember(server.hostKey, for: full)
        fixture.ssh = SSHServices(connector: connector, hostKeys: hosts, keys: SSHKeyStore(secrets: fixture.secrets))
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        session.files.setBuiltIn(nil)
        session.files.signIn()
        try await waitUntil { session.prompts.pending != nil || session.files.isSignedIn }
        #expect(connector.logins.map(\.username) == [moveServer ? "desktop" : "sam"])
        if moveServer {
            guard case .credentials(let request) = session.prompts.pending?.prompt else {
                Issue.record("Expected a Files login")
                return
            }
            #expect(request.attempt == 1 && request.previousFailure == nil && request.suggestedUsername == "desktop")
            session.prompts.reply(.credentials(username: "desktop", password: "new"), remember: true)
            await session.files.waitUntilSettled()
        }
        #expect(session.files.isSignedIn)
        let sharing = try #require(library.editor(for: id))
        sharing.useDetectedTailRemote = false
        _ = try #require(await sharing.save())
        let reopened = try #require(library.editor(for: id))
        #expect(!reopened.isTailRemote && reopened.configuration.username == "desktop" && reopened.password == "screen")
        #expect(reopened.configuration.tunnel.username == "sam" && reopened.tunnelPassword == "updated")
        #expect(try fixture.secrets.secret(for: key) == (moveServer ? "new" : "updated"))
    }

    @MainActor @Test func aNewAwayDestinationDoesNotUseTheFormerMacName() async throws {
        var fixture = try savedMac("studio.local", away: "first.tail1234.ts.net")
        let id = fixture.computer.id
        fixture.computer.name = ""
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.recordConnection(id: id, mode: .standard, remoteName: "Studio Mac", at: fixture.clock.now)
        let library = macLibrary(fixture)
        _ = try await chooseDirect(library, id)
        let edit = try #require(library.editor(for: id))
        #expect(edit.namePlaceholder == "Studio Mac")
        edit.useDetectedTailRemote = false
        let second = "second.tail1234.ts.net"
        edit.awayAddress = second
        await edit.lookUpComputer()
        edit.useDetectedTailRemote = true
        #expect(edit.namePlaceholder == "studio.local")
        fixture.computer = try #require(await edit.save())
        #expect(library.items.first?.name == "studio.local")
        let reopened = try #require(library.editor(for: id))
        #expect(reopened.namePlaceholder == "studio.local")
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        #expect(session.title == "studio.local" && session.asked.name == "studio.local")
        #expect(session.prompts.computerName == "studio.local")
        #expect(session.computer.fileAccessTarget.server.host == second)
        #expect(fixture.vnc?.hosts == [second])
    }

    @MainActor @Test func turningOffTailRemoteForKnownOmarchyStaysOff() async throws {
        var fixture = try savedMac("omarchy.tail1234.ts.net")
        let id = fixture.computer.id
        fixture.computer = fixture.computer.usingTailRemote(on: fixture.computer.host)
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.setKind(.omarchy, id: id)
        let library = macLibrary(fixture)
        let edit = try #require(library.editor(for: id))
        edit.useDetectedTailRemote = false
        fixture.computer = try #require(await edit.save())
        #expect(fixture.computer.prefersTailRemote == false)
        fixture.repository.setKind(.omarchy, id: id)
        let reopened = try #require(library.editor(for: id))
        #expect(reopened.showsSavedTailRemoteChoice && reopened.configuration.prefersTailRemote == false)
        fixture.repository.tailRemoteOffers[id] = .init(isMac: false, control: true)
        let session = fixture.makeModel()
        session.start()
        defer { session.disconnect() }
        #expect(session.tailRemoteOffer == nil)
    }

    @MainActor @Test func filesUseTheSSHAccountAtTheFullMacName() async throws {
        var fixture = try savedMac("studio-mac")
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        let full = Endpoint(host: "studio-mac.tail1234.ts.net", port: 22)
        let edit = try #require(library.editor(for: id))
        edit.configuration.username = "desktop"
        edit.password = "screen"
        edit.configuration.tunnel.host = full.host
        edit.configuration.tunnel.username = "alex"
        edit.tunnelPassword = "files"
        await edit.lookUpComputer()
        edit.useDetectedTailRemote = true
        fixture.computer = try #require(await edit.save())
        var server = ScriptedSSHConnector.Server()
        server.password = "files"
        let connector = ScriptedSSHConnector(server)
        let hosts = InMemoryKnownHostsStore()
        await hosts.remember(server.hostKey, for: full)
        fixture.ssh = SSHServices(connector: connector, hostKeys: hosts, keys: SSHKeyStore(secrets: fixture.secrets))
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        session.files.setBuiltIn(nil)
        session.files.signIn()
        try await waitUntil { session.prompts.pending != nil || session.files.isSignedIn }
        #expect(session.files.isSignedIn)
        #expect(connector.logins.map(\.server) == [full])
        #expect(connector.logins.map(\.username) == ["alex"])
        for remote in [true, false] {
            let editor = try #require(library.editor(for: id))
            #expect(editor.isTailRemote == remote)
            #expect(editor.configuration.username == "desktop" && editor.password == "screen")
            #expect(editor.configuration.tunnel.username == "alex" && editor.tunnelPassword == "files")
            if remote {
                editor.useDetectedTailRemote = false
                _ = try #require(await editor.save())
            }
        }
    }

    @MainActor @Test(arguments: [true, false])
    func aWayShareRouteChangeRemovesThePreference(port: Bool) async throws {
        var fixture = try savedMac("desk.example.ts.net")
        let id = fixture.computer.id
        fixture.computer.prefersTailRemote = true
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.setKind(.omarchy, id: id)
        let edit = try #require(macLibrary(fixture).editor(for: id))
        #expect(edit.showsSavedTailRemoteChoice)
        if port { edit.portText = "5901" } else { edit.configuration.tunnel.isEnabled = true }
        #expect(!edit.showsSavedTailRemoteChoice)
        let saved = try #require(await edit.save())
        #expect(saved.prefersTailRemote == nil)
        let restore = try #require(macLibrary(fixture).editor(for: id))
        restore.portText = ""
        restore.configuration.tunnel.isEnabled = false
        #expect(!restore.showsSavedTailRemoteChoice)
        let restored = try #require(await restore.save())
        #expect(restored.prefersTailRemote == nil)
    }

    @MainActor @Test func acceptingPasswordProtectionPreservesTheMacModel() async throws {
        let fixture = try savedMac("studio-mac")
        let id = fixture.computer.id
        var sharing = try await chooseDirect(macLibrary(fixture), id)
        sharing.prefersTailRemote = false
        fixture.repository.save(sharing, now: fixture.clock.now)
        fixture.repository.setKind(.macStudio, id: id)
        let editor = ComputerEditorModel(configuration: sharing, isNew: false, repository: fixture.repository,
                                         secrets: fixture.secrets, clock: fixture.clock, onSave: {})
        editor.configuration.passwordProtection.requiresUserPresence = true
        _ = try #require(await editor.save())
        #expect(fixture.repository.record(id: id)?.kind == .macStudio)
    }

    @MainActor @Test(arguments: [true, false], [true, false])
    func cancellingAndSavingAMacEdit(standalone: Bool, changeAddress: Bool) async throws {
        let host = "studio-mac.tail1234.ts.net"
        let fixture = try savedMac(host)
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        var original: ComputerConfiguration
        if standalone {
            original = fixture.computer.usingTailRemote(on: host)
        } else {
            original = try await chooseDirect(library, id)
        }
        original.tunnel.username = "alex"
        fixture.repository.save(original, now: fixture.clock.now)
        fixture.repository.setKind(.macStudio, id: id)
        let screen = SecretKey.remoteDesktopPassword(for: original)
        let ssh = SecretKey.sshPassword(for: original, server: original.tunnelServer)
        try fixture.secrets.setSecret("screen", for: screen)
        try fixture.secrets.setSecret("files", for: ssh)
        let target = changeAddress ? "second.tail1234.ts.net" : host
        for cancel in [true, false] {
            let editor = try #require(library.editor(for: id))
            #expect(editor.isTailRemote && editor.showsConnectionMethod == !standalone)
            if standalone && changeAddress { editor.address = target }
            editor.useDetectedTailRemote = false
            if !standalone { editor.address = target }
            #expect(!editor.isTailRemote && editor.address == target)
            await editor.lookUpComputer()
            #expect(editor.canChooseTailRemote && editor.showsConnectionMethod == !standalone)
            editor.useDetectedTailRemote = true
            #expect(editor.isTailRemote && editor.resolved().connection.host == target)
            editor.useDetectedTailRemote = false
            editor.configuration.username = "sam"
            editor.password = "changed"
            editor.tunnelPassword = "updated"
            if cancel {
                for key in editor.resolved().passwordKeys.subtracting(original.passwordKeys) {
                    #expect(!fixture.secrets.hasSecret(for: key))
                }
                #expect(fixture.repository.record(id: id)?.configuration == original)
                #expect(try fixture.secrets.secret(for: screen) == "screen")
                #expect(try fixture.secrets.secret(for: ssh) == "files")
                let reopened = try #require(library.editor(for: id))
                #expect(reopened.isTailRemote && reopened.configuration == original)
                #expect(reopened.password == "screen" && reopened.tunnelPassword == "files")
            } else {
                let saved = try #require(await editor.save())
                #expect(saved.host == target && saved.backendID == BackendID.appleScreenSharing)
                #expect(saved.prefersTailRemote == false && (saved.directTailRemoteHost == nil) == standalone)
                let reopened = try #require(library.editor(for: id))
                #expect(!reopened.isTailRemote && reopened.configuration == saved)
                #expect(reopened.configuration.username == "sam" && reopened.password == "changed")
                #expect(reopened.configuration.tunnel.username == "alex" && reopened.tunnelPassword == "updated")
            }
        }
    }

    @MainActor @Test func aFullAddressInEditPointsToTheMacMethod() throws {
        let edit = try newEditor("desk.example.ts.net", isNew: false, kind: .mac)
        edit.address = "https://desk.example.ts.net:7443"
        #expect(!edit.canSave && edit.addressProblem?.contains("Connection Method") == true)
    }

    @MainActor @Test func anInvalidPortStaysVisibleWhenChoosingTailRemote() async throws {
        let fixture = try Fixture()
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(host: "studio-mac"), isNew: true,
            repository: fixture.repository, secrets: fixture.secrets, clock: InstantClock(),
            network: .simulated(tailscale: .connected, tailRemoteMac: true), onSave: {}
        )
        await editor.lookUpComputer()
        editor.portText = "70000"
        editor.useDetectedTailRemote = true
        #expect(!editor.isTailRemote && editor.portProblem != nil && !editor.canSave)
        editor.portText = "5901"
        editor.useDetectedTailRemote = true
        #expect(editor.isTailRemote && editor.canSave)
    }

    @MainActor private func macLibrary(_ fixture: Fixture) -> LibraryModel {
        LibraryModel(repository: fixture.repository, secrets: fixture.secrets,
                     discovery: SimulatedDiscoveryProvider(computers: []), clock: InstantClock(), network: fixture.network)
    }

    @MainActor private func savedMac(_ host: String, away: String = "") throws -> Fixture {
        var fixture = try Fixture(savePassword: false)
        fixture.computer.host = host
        fixture.computer.awayHost = away
        fixture.network = .simulated(tailscale: .connected)
        fixture.network.tailRemoteKind = { _, _ in .mac }
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.setKind(.mac, id: fixture.computer.id)
        fixture.vnc = RecordingBackend([tailRemoteScenario()], id: BackendID.tailRemote)
        return fixture
    }

    @MainActor @Test(arguments: [true, false])
    func changingTheMacAddressUsesOnlyTheNewHostForRetryFilesAndWake(away: Bool) async throws {
        let a = "first.tail1234.ts.net", b = "second.tail1234.ts.net"
        var fixture = try savedMac(away ? "studio.local" : a, away: away ? a : "")
        let id = fixture.computer.id
        let hosts = away ? ["studio.local", b] : [b]
        fixture.network.wake = { _, targets in #expect(targets == hosts) }
        let library = macLibrary(fixture)
        let first = try #require(library.editor(for: id))
        await first.lookUpComputer()
        first.wakeAddressText = "3c:22:fb:5d:9a:10"
        first.useDetectedTailRemote = true
        #expect(await first.save()?.connection.host == a)
        let oldKey = SecretKey.sshPassword(for: fixture.computer, server: Endpoint(host: a, port: 22))
        try fixture.secrets.setSecret("previous", for: oldKey)
        let edit = try #require(library.editor(for: id))
        if away {
            edit.address = b
            #expect(!edit.isTailRemote && edit.resolved().connection.host == b)
            edit.address = "studio.local"
            #expect(edit.isTailRemote && edit.resolved().connection.host == a)
        }
        edit.useDetectedTailRemote = false
        if away { edit.awayAddress = b } else { edit.address = b }
        await edit.lookUpComputer()
        edit.useDetectedTailRemote = true
        _ = try #require(await edit.save())
        let reopened = try #require(library.editor(for: id))
        #expect(reopened.isTailRemote)
        fixture.computer = try #require(fixture.repository.record(id: id)?.configuration)
        let newKey = SecretKey.sshPassword(for: fixture.computer, server: Endpoint(host: b, port: 22))
        #expect(!fixture.secrets.hasSecret(for: oldKey) && !fixture.secrets.hasSecret(for: newKey))
        #expect(try await library.wake(id))
        var offline = tailRemoteScenario()
        offline.failure = (.reachingHost, .unreachable(host: b, detail: ""))
        fixture.vnc = RecordingBackend([offline, tailRemoteScenario()], id: BackendID.tailRemote)
        let connector = ScriptedSSHConnector()
        fixture.ssh = SSHServices(connector: connector, hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        let model = fixture.makeModel()
        defer { model.disconnect() }
        model.start()
        try await waitUntil { if case .failed = model.phase { return true }; return fixture.backend.attempts > 0 }
        try #require(fixture.backend.attempts == 0)
        model.perform(.retry)
        try await waitUntil { model.phase == .connected }
        #expect(fixture.vnc?.hosts == [b, b])
        model.files.setBuiltIn(nil)
        model.files.signIn()
        try await waitUntil {
            if model.prompts.pending != nil { model.prompts.reply(.trustHostKey(remember: true)) }
            return model.files.isSignedIn
        }
        #expect(connector.logins.map { ($0.address ?? $0.server).host } == [b])
    }

    @MainActor private func chooseDirect(_ library: LibraryModel, _ id: UUID) async throws -> ComputerConfiguration {
        let editor = try #require(library.editor(for: id))
        await editor.lookUpComputer()
        editor.useDetectedTailRemote = true
        return try #require(await editor.save())
    }

    @MainActor @Test(arguments: ["kitchen.local", "second.tail1234.ts.net"])
    func changingThePrimaryInvalidatesAnAwayChoice(_ replacement: String) async throws {
        let a = "first.tail1234.ts.net"
        var fixture = try savedMac("studio.local", away: a)
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        #expect(try await chooseDirect(library, id).connection.host == a)
        let edit = try #require(library.editor(for: id))
        let stale = try #require(library.editor(for: id))
        edit.address = replacement
        #expect(!edit.isTailRemote && edit.changedTailRemoteAddress)
        #expect(edit.resolved().connection.host == replacement)
        _ = try #require(await edit.save())
        stale.configuration.username = "other"
        _ = try #require(await stale.save())
        fixture.computer = try #require(fixture.repository.record(id: id)?.configuration)
        #expect(fixture.computer.directTailRemoteHost == nil && fixture.computer.prefersTailRemote == nil)
        #expect(fixture.computer.connection.host == replacement)
        fixture.backend = RecordingBackend([tailRemoteScenario()])
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        #expect(fixture.backend.hosts == [replacement] && fixture.vnc?.hosts.isEmpty == true)
    }

    @MainActor @Test func thePickerNamesTheRetainedAwayDestinationBeforeAndAfterSelection() async throws {
        let away = "first.tail1234.ts.net"
        var fixture = try savedMac("studio.local", away: away)
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        _ = try await chooseDirect(library, id)
        let edit = try #require(library.editor(for: id))
        edit.address = "second"
        await edit.lookUpComputer()
        #expect(!edit.isTailRemote && edit.tailRemoteDestination == away)
        edit.useDetectedTailRemote = true
        #expect(edit.isTailRemote && edit.tailRemoteDestination == away)
        fixture.computer = try #require(await edit.save())
        let saved = try #require(library.editor(for: id))
        #expect(saved.tailRemoteDestination == away && fixture.computer.host == "second")
        #expect(fixture.computer.connection.fileAccessTarget.server.host == away)
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        #expect(fixture.vnc?.hosts == [away])
    }

    @MainActor @Test func aNewPrimaryCanReplaceTheAwayDestination() async throws {
        var fixture = try savedMac("studio.local", away: "first.tail1234.ts.net")
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        _ = try await chooseDirect(library, id)
        let edit = try #require(library.editor(for: id))
        let b = "second.tail1234.ts.net"
        edit.address = b
        await edit.lookUpComputer()
        #expect(edit.showsConnectionMethod && !edit.isTailRemote)
        edit.useDetectedTailRemote = true
        fixture.computer = try #require(await edit.save())
        #expect(fixture.computer.connection.host == b)
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        #expect(fixture.vnc?.hosts == [b])
    }

    @MainActor @Test(arguments: ["direct", "fallback", "omarchy"], [true, false])
    func undoingAddressTypingRestoresThePendingChoice(method: String, change: Bool) async throws {
        var fixture = try savedMac("studio-mac")
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        if method == "direct" {
            _ = try await chooseDirect(library, id)
        } else {
            fixture.computer.prefersTailRemote = true
            fixture.repository.save(fixture.computer, now: fixture.clock.now)
            if method == "omarchy" { fixture.repository.setKind(.omarchy, id: id) }
        }
        let edit = try #require(library.editor(for: id))
        if change {
            if method == "omarchy" { edit.configuration.prefersTailRemote = false }
            else { edit.useDetectedTailRemote = false }
        }
        edit.address += "x"
        #expect(!edit.isTailRemote)
        edit.address.removeLast()
        if method != "omarchy" { #expect(edit.isTailRemote == !change) }
        #expect(edit.resolved().prefersTailRemote == !change)
        #expect(await edit.save()?.prefersTailRemote == !change)
    }

    @MainActor @Test(arguments: [true, false], [true, false])
    func choosingTailRemoteAndEditingThePortOrTunnelMergeInEitherOrder(port: Bool, methodFirst: Bool) async throws {
        var fixture = try savedMac("studio-mac")
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        let choice = try #require(library.editor(for: id))
        let settings = try #require(library.editor(for: id))
        await choice.lookUpComputer()
        await settings.lookUpComputer()
        choice.useDetectedTailRemote = true
        if port { settings.portText = "5901" } else { settings.configuration.tunnel.isEnabled = true }
        for form in methodFirst ? [choice, settings] : [settings, choice] { _ = try #require(await form.save()) }
        fixture.computer = try #require(fixture.repository.record(id: id)?.configuration)
        #expect(port ? fixture.computer.port == 5901 : fixture.computer.tunnel.isEnabled)
        try #require(fixture.computer.connection.backendID == BackendID.tailRemote)
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        #expect(fixture.vnc?.hosts == ["studio-mac.tail1234.ts.net"])
    }

    @MainActor @Test(arguments: ["port", "tunnel", "away"])
    func aFallbackMacKeepsItsMethodUntilAnAddressChanges(_ setting: String) async throws {
        let newPair = setting == "away"
        var fixture = try savedMac("studio-mac.tail1234.ts.net")
        fixture.computer.prefersTailRemote = true
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        let library = macLibrary(fixture)
        let edit = try #require(library.editor(for: fixture.computer.id))
        await edit.lookUpComputer()
        if newPair {
            edit.useDetectedTailRemote = false
            edit.awayAddress = "office.local"
            await edit.lookUpComputer()
            edit.useDetectedTailRemote = true
        } else if setting == "port" {
            edit.address += ":5901"
        } else {
            edit.configuration.tunnel.isEnabled = true
            edit.configuration.tunnel.host = "jump.local"
        }
        #expect(edit.isTailRemote && edit.usesScreenSharingFallback == !newPair)
        let shown = edit.resolved()
        fixture.computer = try #require(await edit.save())
        #expect(fixture.computer == shown && fixture.computer.prefersTailRemote == true)
        let reopened = try #require(library.editor(for: fixture.computer.id))
        #expect(reopened.isTailRemote && reopened.usesScreenSharingFallback == !newPair)
        if newPair { fixture.network = .quiet }
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        #expect(fixture.vnc?.hosts == ["studio-mac.tail1234.ts.net"])
    }

    @MainActor @Test func leavingScreenSharingSelectedForANewPairAnswersForThatPair() async throws {
        var fixture = try savedMac("studio-mac")
        fixture.computer.prefersTailRemote = false
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        let editor = try #require(macLibrary(fixture).editor(for: fixture.computer.id))
        editor.address = "second.tail1234.ts.net"
        await editor.lookUpComputer()
        #expect(editor.showsConnectionMethod && !editor.isTailRemote)
        let shown = editor.resolved()
        #expect(shown.prefersTailRemote == false)
        #expect(await editor.save() == shown)
    }

    @MainActor @Test func aPastedTailRemoteAddressStartsWithNoLogin() async throws {
        let fixture = try savedMac("studio.local")
        let add = macLibrary(fixture).editorForNewComputer()
        add.address = "studio.local"
        add.awayAddress = "first.tail1234.ts.net"
        await add.lookUpComputer()
        add.useDetectedTailRemote = true
        add.useDetectedTailRemote = false
        add.configuration.username = "demo"
        add.configuration.tunnel.host = "jump.local"
        add.configuration.tunnel.username = "alex"
        add.password = "desktop"
        add.tunnelPassword = "entered"
        add.address = "https://second.tail1234.ts.net:7443"
        #expect(add.isTailRemote && !add.showsConnectionMethod && add.showsTailRemoteAddressWarning)
        #expect(!add.canSave && add.addressProblem != nil)
        #expect(await add.save() == nil)
        add.password = ""
        #expect(!add.canSave && add.addressProblem != nil)
        add.tunnelPassword = ""
        let url = try #require(await add.save())
        #expect(url.backendID == BackendID.tailRemote && url.host == "second.tail1234.ts.net")
        #expect(url.username.isEmpty && url.tunnel == .init() && url.awayHost.isEmpty)
        #expect(url.prefersTailRemote == nil && url.directTailRemoteHost == nil)
        #expect(url.passwordKeys.allSatisfy { !fixture.secrets.hasSecret(for: $0) })
    }

    @MainActor @Test(arguments: [true, false]) func anOmarchyPortStaysExplicit(commit: Bool) async throws {
        let edit = try newEditor("desk:5900")
        if commit { edit.commitAddress() }
        await edit.lookUpComputer()
        #expect(!edit.canChooseTailRemote)
        let saved = try #require(await edit.save())
        #expect(saved.backendID == BackendID.appleScreenSharing && saved.port == 5900)
    }

    @MainActor @Test func observingOmarchyKeepsTheFoundMethod() async throws {
        let edit = try newEditor("desk")
        await edit.lookUpComputer()
        edit.configuration.observeOnly = true
        #expect(edit.isTailRemote)
        #expect(await edit.save()?.backendID == BackendID.tailRemote)
    }

    @MainActor @Test func aVNCRecordCannotOfferAnInactiveMacMethod() async throws {
        let fixture = try savedMac("studio-mac")
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        var saved = try await chooseDirect(library, id)
        saved.prefersTailRemote = false
        saved.backendID = BackendID.vnc
        fixture.repository.save(saved, now: fixture.clock.now)
        let edit = try #require(library.editor(for: id))
        #expect(!edit.showsConnectionMethod && !edit.canChooseTailRemote)
        edit.useDetectedTailRemote = true
        #expect(!edit.isTailRemote && edit.resolved().connection.backendID == BackendID.vnc)
    }

    @MainActor @Test(arguments: [5900, 5901]) func anAwayPortIsNeverChecked(_ port: Int) async throws {
        let edit = try newEditor("studio.local") { _ in
            Issue.record("Checked an away address with an explicit port")
            return true
        }
        edit.awayAddress = "desk.example.ts.net:\(port)"
        await edit.lookUpComputer()
        #expect(!edit.canChooseTailRemote)
    }

    @MainActor @Test func anotherWindowCannotRestoreThePreviousMac() async throws {
        var fixture = try savedMac("first")
        let id = fixture.computer.id
        let library = macLibrary(fixture)
        let first = try #require(library.editor(for: id))
        await first.lookUpComputer()
        first.useDetectedTailRemote = true
        _ = try #require(await first.save())
        let moving = try #require(library.editor(for: id))
        let stale = try #require(library.editor(for: id))
        moving.address = "second"
        _ = try #require(await moving.save())
        stale.useDetectedTailRemote = false
        stale.awayAddress = "office.local"
        stale.useDetectedTailRemote = true
        fixture.computer = try #require(await stale.save())
        #expect(fixture.computer.connection.host == "second")
        fixture.backend = RecordingBackend([tailRemoteScenario()])
        let session = try await fixture.connectedModel()
        defer { session.disconnect() }
        #expect(fixture.backend.hosts == ["second"] && fixture.vnc?.hosts.isEmpty == true)
    }

    @MainActor @Test func removingTheAwayAddressRemovesItsMethod() async throws {
        let fixture = try savedMac("studio.local", away: "first.tail1234.ts.net")
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        let first = try #require(library.editor(for: id))
        await first.lookUpComputer()
        first.useDetectedTailRemote = true
        _ = try #require(await first.save())
        let edit = try #require(library.editor(for: id))
        edit.useDetectedTailRemote = false
        edit.awayAddress = ""
        _ = try #require(await edit.save())
        let reopened = try #require(library.editor(for: id))
        #expect(!reopened.showsConnectionMethod && reopened.resolved().directTailRemoteHost == nil)
    }

    @MainActor @Test func filesRememberTheFullNameSeparatelyAcrossMethodChanges() async throws {
        var fixture = try savedMac("studio-mac")
        let library = macLibrary(fixture)
        let id = fixture.computer.id
        let edit = try #require(library.editor(for: id))
        await edit.lookUpComputer()
        edit.useDetectedTailRemote = true
        fixture.computer = try #require(await edit.save())
        var server = ScriptedSSHConnector.Server()
        server.password = "files"
        let connector = ScriptedSSHConnector(server)
        let hosts = InMemoryKnownHostsStore()
        let full = Endpoint(host: "studio-mac.tail1234.ts.net", port: 22)
        await hosts.remember(server.hostKey, for: full)
        fixture.ssh = SSHServices(connector: connector, hostKeys: hosts, keys: SSHKeyStore(secrets: fixture.secrets))
        let key = SecretKey.sshPassword(for: fixture.computer, server: full)
        let short = SecretKey.sshPassword(for: fixture.computer, server: fixture.computer.tunnelServer)
        try fixture.secrets.setSecret("other", for: short)
        for first in [true, false] {
            let session = try await fixture.connectedModel()
            defer { session.disconnect() }
            session.files.setBuiltIn(nil)
            session.files.signIn()
            try await waitUntil { session.prompts.pending != nil || session.files.isSignedIn }
            if first {
                try #require(session.prompts.pending != nil)
                session.prompts.reply(.credentials(username: "demo", password: "files"), remember: true)
                await session.files.waitUntilSettled()
            }
            #expect(session.files.isSignedIn)
            #expect(try fixture.secrets.secret(for: short) == "other")
            try #require(try fixture.secrets.secret(for: key) == "files")
        }
        #expect(connector.logins.map(\.server) == [full, full])
        let sharing = try #require(library.editor(for: id))
        sharing.useDetectedTailRemote = false
        sharing.configuration.passwordProtection = .thisDeviceOnly
        _ = try #require(await sharing.save())
        #expect(fixture.secrets.protection(for: key) == .thisDeviceOnly)
        #expect(try fixture.secrets.secret(for: short) == "other")
        library.delete(id)
        #expect(!fixture.secrets.hasSecret(for: key) && !fixture.secrets.hasSecret(for: short))
    }

    @MainActor @Test(arguments: [false, true])
    func savingAVisibleMacChoiceAnswersOnlyAnOpenQuestion(answeredElsewhere: Bool) async throws {
        var fixture = try savedMac("studio-mac.tail1234.ts.net")
        let id = fixture.computer.id
        fixture.repository.tailRemoteOffers[id] = .init(isMac: true, control: true)
        let library = macLibrary(fixture)
        let editor = try #require(library.editor(for: id))
        await editor.lookUpComputer()
        #expect(editor.showsConnectionMethod && !editor.isTailRemote)
        if answeredElsewhere {
            let other = try #require(library.editor(for: id))
            await other.lookUpComputer()
            other.useDetectedTailRemote = true
            _ = try #require(await other.save())
        }
        fixture.computer = try #require(await editor.save())
        #expect(fixture.computer.prefersTailRemote == answeredElsewhere)
        let model = fixture.makeModel()
        model.start()
        defer { model.disconnect() }
        #expect(model.tailRemoteOffer == nil)
    }

    @MainActor @Test(arguments: [true, false])
    func standardModeOnlyOffersSoundOnADirectMac(fallback: Bool) async throws {
        var fixture = try savedMac("studio-mac")
        fixture.computer.mode = .standard
        fixture.computer.prefersTailRemote = fallback
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        let edit = try #require(macLibrary(fixture).editor(for: fixture.computer.id))
        await edit.lookUpComputer()
        edit.useDetectedTailRemote = true
        #expect(edit.isTailRemote && edit.showsTailRemoteSound == !fallback)
        #expect(edit.resolved().usingTailRemote(on: "studio-mac.tail1234.ts.net").audioEnabled == !fallback)
    }

    @MainActor @Test func aDeclinedMacWithoutTailRemoteShowsNoErrorOrSwitch() async throws {
        var fixture = try savedMac("studio-mac")
        fixture.computer.prefersTailRemote = false
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.network = .quiet
        let edit = try #require(macLibrary(fixture).editor(for: fixture.computer.id))
        await edit.lookUpComputer()
        #expect(!edit.canChooseTailRemote && !edit.showsSavedTailRemoteChoice && edit.screenSharingProblem == nil)
    }

    @MainActor @Test func aMacLookupUsesOnlyTheHostAndTheCurrentControlMode() async throws {
        let fixture = try Fixture()
        let editor = ComputerEditorModel(
            configuration: ComputerConfiguration(), isNew: true, repository: fixture.repository, secrets: fixture.secrets,
            clock: InstantClock(), network: .init(hasTailscaleAddress: { true }, fullTailscaleName: { host in
                #expect(host == "studio")
                return "studio.example.ts.net"
            }, tailRemoteKind: { host, control in
                #expect(host == "studio.example.ts.net")
                return control ? .mac : nil
            }), onSave: {}
        )
        editor.password = "entered"
        editor.address = "alex@studio"
        await editor.lookUpComputer()
        #expect(editor.showsConnectionMethod && !editor.isTailRemote)
        editor.commitAddress()
        await editor.lookUpComputer()
        #expect(editor.showsConnectionMethod && editor.configuration.username == "alex")
        editor.configuration.observeOnly = true
        await editor.lookUpComputer()
        #expect(!editor.showsConnectionMethod)
        editor.configuration.observeOnly = false
        await editor.lookUpComputer()
        #expect(editor.showsConnectionMethod && editor.password == "entered")
    }

    @Test func aMacFromBeforeConnectionMethodOpensUnchanged() throws {
        let data = Data(#"""
        {"id":"ABB5CC8E-54E3-4F7F-97E3-B8E9809B5D59","name":"Desk","host":"desk.example.ts.net",
         "backendID":"apple-screen-sharing","username":"alex","mode":"automatic","quality":"full",
         "display":"fitToDevice","tunnel":{"host":"","isEnabled":false,"port":22,"username":""},
         "audioEnabled":true,"clipboardEnabled":true,"observeOnly":false,"isDemo":false}
        """#.utf8)
        let restored = try JSONDecoder().decode(ComputerConfiguration.self, from: data)
        #expect(restored.prefersTailRemote == nil && restored.connection == restored)
        #expect(restored.host == "desk.example.ts.net" && restored.username == "alex" && restored.quality == .full)
    }

    @MainActor @Test func theOlderRequiredFieldsDescribeTheSameScreenSharingLogin() async throws {
        struct OlderMac: Decodable {
            struct Tunnel: Decodable {
                let isEnabled: Bool
                let host: String
                let port: UInt16
                let username: String
            }
            let id: UUID
            let name: String
            let mode, quality, display: String
            let audioEnabled, clipboardEnabled, observeOnly, isDemo: Bool
            let host: String
            let port: UInt16?
            let username: String
            let backendID: String
            let tunnel: Tunnel
        }
        let fixture = try savedMac("studio-mac")
        let editor = try #require(macLibrary(fixture).editor(for: fixture.computer.id))
        await editor.lookUpComputer()
        editor.password = "desktop"
        editor.useDetectedTailRemote = true
        editor.fitsTailRemoteDisplay = true
        editor.usesDataSaver = true
        let saved = try #require(await editor.save())
        let data = try JSONEncoder().encode(saved)
        let older = try JSONDecoder().decode(OlderMac.self, from: data)
        #expect(older.backendID == BackendID.appleScreenSharing && older.host == "studio-mac" && older.username == "demo")
        var sharing = ComputerConfiguration(host: older.host, username: older.username)
        sharing.id = older.id
        sharing.port = older.port
        #expect(!older.tunnel.isEnabled && older.tunnel.host.isEmpty && older.port == nil)
        #expect(older.id == fixture.computer.id)
        #expect(try fixture.secrets.secret(for: .remoteDesktopPassword(for: sharing)) == "desktop")
        let reopened = try JSONDecoder().decode(ComputerConfiguration.self, from: data)
        #expect(reopened == saved && reopened.connection.host == "studio-mac.tail1234.ts.net")
        #expect(reopened.connection.display == .fitToDevice && reopened.connection.quality == .dataSaver)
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

    @MainActor @Test(arguments: [false, true])
    func screenSharingAsksBeforePastingTheLoginPasswordAfterTailRemote(fallback: Bool) async throws {
        var fixture = try savedMac("studio-mac.tail1234.ts.net")
        try fixture.secrets.setSecret("demo", for: .remoteDesktopPassword(for: fixture.computer))
        if fallback {
            fixture.computer.prefersTailRemote = true
            fixture.repository.save(fixture.computer, now: fixture.clock.now)
        } else {
            let library = macLibrary(fixture)
            let saved = try await chooseDirect(library, fixture.computer.id)
            let edit = try #require(library.editor(for: saved.id))
            try #require(edit.isTailRemote)
            edit.useDetectedTailRemote = false
            fixture.computer = try #require(await edit.save())
        }
        try await confirmation("Checked TailRemote", expectedCount: fallback ? 1 : 0) { checked in
            fixture.network.tailRemoteKind = { _, _ in checked(); return nil }
            let session = try await fixture.connectedModel()
            defer { session.disconnect() }
            try #require(session.computer.backendID == BackendID.appleScreenSharing && session.hasLoginPassword)
            session.pasteLoginPassword()
            try await settle()
            #expect(session.uiState.asksBeforeLoginPassword && session.loginPasswordsTyped == 0)
        }
    }

    @MainActor @Test func discoveryStopsAfterTwoSecondsWithoutAnAnswer() async throws {
        let clock = StillClock()
        let (answers, continuation) = AsyncStream<ComputerKind>.makeStream()
        defer { continuation.finish() }
        var network = NetworkSurroundings(hasTailscaleAddress: { true }, tailRemoteKind: { _, _ in
            await answers.first(where: { _ in true })
        })
        network.tailRemoteClock = clock
        let check = Task { await network.checkTailRemote("desk.example.ts.net", control: true) }
        try await clock.runOut(.seconds(2))
        #expect(await check.value == nil)
    }

    @MainActor @Test func slowDiscoveryDoesNotDelayScreenSharing() async throws {
        var fixture = try Fixture(holdingAttempt: 1)
        fixture.computer.awayHost = "desk.example.ts.net"
        fixture.repository.save(fixture.computer, now: fixture.clock.now)
        fixture.repository.setKind(.mac, id: fixture.computer.id)
        fixture.network.hasTailscaleAddress = { true }
        let (answers, continuation) = AsyncStream<ComputerKind>.makeStream()
        defer { continuation.finish() }
        fixture.network.tailRemoteClock = StillClock()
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
        let password = try newEditor("desk")
        password.password = "entered"
        let tunnel = try newEditor("desk", available: skip)
        tunnel.configuration.tunnel.isEnabled = true
        for editor in [
            password, tunnel, try newEditor("desk", isNew: false),
            try newEditor("desk", kind: .macMini), try newEditor("desk.local", available: skip),
            try newEditor("desk:5901", available: skip), try newEditor("user@desk"),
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

    enum SavedMac: CaseIterable { case standalone, direct, fallback }

    @MainActor @Test(arguments: SavedMac.allCases)
    func turningOffFitInTheEditorReconnectsToThePhysicalDesktop(_ route: SavedMac) async throws {
        let host = "desk.example.ts.net"
        let fixture = try savedMac(host)
        let library = macLibrary(fixture)
        var computer = fixture.computer
        switch route {
        case .standalone: computer = computer.usingTailRemote(on: host)
        case .direct: computer = try await chooseDirect(library, computer.id)
        case .fallback: computer.prefersTailRemote = true
        }
        computer.display = .fitToDevice
        fixture.repository.save(computer, now: fixture.clock.now)
        let editor = try #require(library.editor(for: computer.id))
        try #require(editor.isTailRemote && editor.fitsTailRemoteDisplay)
        editor.fitsTailRemoteDisplay = false
        _ = try #require(await editor.save())
        let saved = try #require(fixture.repository.record(id: computer.id)?.configuration)
        let next = route == .fallback ? saved.usingTailRemote(on: host) : saved.connection
        #expect(next.backendID == BackendID.tailRemote && next.display == .remoteDisplays)
        #expect(library.editor(for: computer.id)?.fitsTailRemoteDisplay == false)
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

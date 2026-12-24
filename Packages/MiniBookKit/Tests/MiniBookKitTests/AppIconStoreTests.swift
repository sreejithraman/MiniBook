// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import RemoteDesktopTransport
import Testing
@testable import MiniBookKit

/// A folder of its own for each test, gone with it.
private final class Shelves {
    let folder = FileManager.default.temporaryDirectory.appending(path: "icons-\(UUID().uuidString)", directoryHint: .isDirectory)
    deinit { try? FileManager.default.removeItem(at: folder) }

    func store(limit: Int = AppIconStore.defaultLimit) -> AppIconStore { AppIconStore(folder: folder, limit: limit) }

    var files: [URL] {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return all.filter { $0.pathExtension == "png" }
    }

    func setAge(_ age: TimeInterval, of file: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: file.path)
    }
}

private func app(_ id: String, version: String? = "1.0") -> MacState.App {
    var app = MacState.App(id: id, name: "App")
    app.version = version
    return app
}

@Suite struct AppIconStoreTests {
    private let shelves = Shelves()
    private let computer = UUID()

    @Test func anIconIsKeptForItsAppAndVersion() async throws {
        let shelf = AppIconStore.Shelf(store: shelves.store(), computer: computer)
        shelf.keep(["com.apple.mail": Data("mail".utf8), "com.example.unasked": Data()], of: [app("com.apple.mail"), app("com.apple.Notes")])
        #expect(await shelf.icons(of: [app("com.apple.mail")], now: Date()).count == 1)
        // As after a relaunch.
        let next = AppIconStore.Shelf(store: shelves.store(), computer: computer)
        #expect(await next.icons(of: [app("com.apple.mail"), app("com.apple.Notes")], now: Date()) == ["com.apple.mail": .init(png: Data("mail".utf8), isOutdated: false)])
        #expect(await next.icons(of: [app("com.apple.mail", version: "2.0")], now: Date()).isEmpty)
        #expect(await AppIconStore.Shelf(store: shelves.store(), computer: UUID()).icons(of: [app("com.apple.mail")], now: Date()).isEmpty)

        next.keep(["com.apple.mail": Data("new".utf8)], of: [app("com.apple.mail", version: "2.0")])
        #expect(await next.icons(of: [app("com.apple.mail", version: "2.0")], now: Date()).values.map(\.png) == [Data("new".utf8)])
        #expect(shelves.files.count == 1, "the earlier version's is gone")
    }

    @Test func anOldIconOrOneOfNoKnownVersionIsShownButOutdated() async throws {
        let shelf = AppIconStore.Shelf(store: shelves.store(), computer: computer)
        let apps = [app("com.apple.mail"), app("com.apple.Notes", version: nil)]
        shelf.keep(["com.apple.mail": Data("mail".utf8), "com.apple.Notes": Data("notes".utf8)], of: apps)
        #expect(await shelf.icons(of: apps, now: Date()).mapValues(\.isOutdated) == ["com.apple.mail": false, "com.apple.Notes": true])
        for now in [Date(timeIntervalSinceNow: AppIconStore.lifetime + 60), Date(timeIntervalSinceNow: -AppIconStore.lifetime - 60)] {
            #expect(await shelf.icons(of: apps, now: now).mapValues(\.isOutdated) == ["com.apple.mail": true, "com.apple.Notes": true])
        }
    }

    @Test func theIconsFetchedLongestAgoMakeRoom() async throws {
        let icon = Data(repeating: 1, count: 100), other = UUID()
        let store = shelves.store(limit: 250)
        AppIconStore.Shelf(store: store, computer: other).keep(["com.apple.mail": icon], of: [app("com.apple.mail")])
        #expect(await AppIconStore.Shelf(store: store, computer: other).icons(of: [app("com.apple.mail")], now: Date()).count == 1)
        try shelves.setAge(60, of: try #require(shelves.files.first))
        let shelf = AppIconStore.Shelf(store: store, computer: computer)
        shelf.keep(["com.apple.Notes": icon, "com.apple.Music": icon], of: [app("com.apple.Notes"), app("com.apple.Music")])
        #expect(await shelf.icons(of: [app("com.apple.Notes"), app("com.apple.Music")], now: Date()).count == 2)
        #expect(await AppIconStore.Shelf(store: store, computer: other).icons(of: [app("com.apple.mail")], now: Date()).isEmpty)
    }

    /// Also those still on their way to the disk, and nobody else's.
    @Test func aComputersIconsAreRemovedTogether() async throws {
        let store = shelves.store(), other = AppIconStore.Shelf(store: store, computer: UUID())
        other.keep(["com.apple.mail": Data("mail".utf8)], of: [app("com.apple.mail")])
        AppIconStore.Shelf(store: store, computer: computer).keep(["com.apple.mail": Data("mail".utf8)], of: [app("com.apple.mail")])
        store.removeAll(of: computer)
        #expect(shelves.files.count == 1)
        #expect(await other.icons(of: [app("com.apple.mail")], now: Date()).count == 1)
    }

    /// The Mac chooses both.
    @Test func neitherAnIdentifierNorAVersionIsAFileName() async throws {
        let shelf = AppIconStore.Shelf(store: shelves.store(), computer: computer)
        let apps = [app("..", version: "../../escaped"), app("com.secret.app", version: "/etc/passwd")]
        shelf.keep(["..": Data("a".utf8), "com.secret.app": Data("b".utf8)], of: apps)
        #expect(await shelf.icons(of: apps, now: Date()).count == 2)
        #expect(shelves.files.count == 2)
        for file in shelves.files {
            #expect(file.lastPathComponent.wholeMatch(of: /[0-9a-f]{32}-[0-9a-f]{32}\.png/) != nil)
            #expect(file.deletingLastPathComponent().lastPathComponent == computer.uuidString)
        }
    }

    /// Caches is in no backup.
    @Test func theyAreInCaches() {
        #expect(AppIconStore.defaultFolder.path.hasPrefix(URL.cachesDirectory.path + "/"))
    }
}

@MainActor
@Suite(.timeLimit(.minutes(10))) struct SavedMacAppIconTests {
    private struct Shell: SSHSessionHandle {
        var server = Endpoint(host: "mac", port: 22)
        var scripted: ScriptedMac
        func makeTunnel(to peer: Endpoint, hostFromServer: String) -> any TransportProvider { fatalError("not used") }
        func makeFileTransfer() -> any FileTransfer { fatalError("not used") }
        func run(_ command: String) async throws -> Data { scripted.run(command) }
        func close() async {}
    }

    private let shelves = Shelves()

    private func iconRequests(_ scripted: ScriptedMac) -> [String] {
        scripted.current.asked.filter { $0.contains("URLForApplicationWithBundleIdentifier") }
    }

    private func desk(_ scripted: ScriptedMac, _ shelf: AppIconStore.Shelf) -> MacDesk {
        let desk = MacDesk(clock: SystemClock())
        desk.savedIcons = { shelf }
        desk.connect(Shell(scripted: scripted))
        return desk
    }

    @Test func theNextLaunchHasTheIconsWithoutAskingForThem() async throws {
        let shelf = AppIconStore.Shelf(store: shelves.store(), computer: UUID())
        let first = desk(ScriptedMac(), shelf)
        #expect(await first.look())
        try await waitUntil { shelves.files.count == 7 }

        var mac = ScriptedMac.Mac()
        mac.apps.append(.init(id: "com.apple.Terminal", name: "Terminal"))
        mac.apps[1].version = "2.0"
        let scripted = ScriptedMac(mac)
        let next = desk(scripted, shelf)
        #expect(await next.look())
        try await waitUntil { next.icons.count == 8 }
        #expect(next.icons["com.apple.finder"] == first.icons["com.apple.finder"])
        #expect(iconRequests(scripted) == [MacCommand.icons(["com.apple.Safari", "com.apple.Terminal"]).commandLine], "only the updated app's and the new one's")
    }

    /// Shown at once all the same, and asked for once on each connection.
    @Test func theIconOfAnAppWithoutAVersionIsFetchedOnEveryConnection() async throws {
        let shelf = AppIconStore.Shelf(store: shelves.store(), computer: UUID())
        var mac = ScriptedMac.Mac()
        mac.apps[0].version = nil
        let scripted = ScriptedMac(mac)
        let first = desk(scripted, shelf)
        #expect(await first.look())
        try await waitUntil { shelves.files.count == 7 }
        for count in 2...3 {
            let before = first.icons[MacCommand.finder]
            scripted.change { $0.apps[0].color.0 = Double(count) / 4 }
            if count == 2 { first.connect(Shell(scripted: scripted)) }
            let desk = count == 2 ? first : desk(scripted, shelf)
            #expect(await desk.look())
            try await waitUntil { desk.icons.count == 7 && desk.icons[MacCommand.finder] != before }
            for _ in 0..<2 { #expect(await desk.look()) }
            #expect(iconRequests(scripted).count == count)
            #expect(iconRequests(scripted).last == MacCommand.icons([MacCommand.finder]).commandLine)
        }
    }

    @Test func withoutAPlaceToKeepThemTheyAreFetchedAsBefore() async throws {
        // A file where the folder should be.
        try Data().write(to: shelves.folder)
        let shelf = AppIconStore.Shelf(store: shelves.store(), computer: UUID())
        for _ in 0..<2 {
            let scripted = ScriptedMac(), desk = desk(scripted, shelf)
            #expect(await desk.look())
            try await waitUntil { desk.icons.count == 7 }
            #expect(iconRequests(scripted).count == 1)
        }
    }

    private func fixture() throws -> (Fixture, ScriptedMac) {
        let scripted = ScriptedMac()
        var scenario = fastScenario()
        scenario.fileTransferCanBrowse = false
        var fixture = try Fixture([scenario])
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        var server = ScriptedSSHConnector.Server()
        server.shell = { scripted.run($0) }
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: InMemoryKnownHostsStore(), keys: SSHKeyStore(secrets: fixture.secrets))
        fixture.appIcons = shelves.store()
        return (fixture, scripted)
    }

    private func showApps(in model: SessionModel) async throws {
        model.setDeckPage(.apps)
        model.setShowsWindows(true)
        try await waitUntil { model.prompts.pending != nil || model.macDesk.state != nil }
        if model.prompts.pending != nil { model.prompts.reply(.trustHostKey(remember: true)) }
        try await waitUntil { model.macDesk.icons.count == 7 && !model.isOpeningWindows }
    }

    @Test func turningTheAppsOffForgetsTheirIcons() async throws {
        let (fixture, _) = try fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        try await showApps(in: model)
        try await waitUntil { shelves.files.count == 7 }
        model.setShowsWindows(false)
        #expect(shelves.files.isEmpty && model.macDesk.icons.isEmpty)
        // Turned on again, they are kept again.
        try await showApps(in: model)
        try await waitUntil { shelves.files.count == 7 }
    }

    /// Icons that come to a session with it after that are not kept either. A tunnel can lead to another machine.
    @Test(arguments: ["deleted", "moved", "tunnelled"]) func aComputerNoLongerSavedAsItWasKeepsNoIcons(change: String) async throws {
        let (fixture, _) = try fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        var computer = fixture.computer
        switch change {
        case "deleted": fixture.repository.delete(id: computer.id)
        case "moved": computer.host = "elsewhere.local"
        default: (computer.tunnel.isEnabled, computer.tunnel.host) = (true, "gateway.local")
        }
        if change != "deleted" { fixture.repository.save(computer, now: Date()) }
        try await showApps(in: model)
        fixture.appIcons?.removeAll(of: UUID())
        #expect(shelves.files.isEmpty)
    }

    /// Nobody turned them on, and there is no turning them off.
    @Test func appsShownOverTheMacsOwnTunnelKeepNoIconsOrColor() async throws {
        var (fixture, scripted) = try fixture()
        fixture.computer.tunnel.isEnabled = true
        fixture.computer.tunnel.username = "demo"
        fixture.repository.save(fixture.computer, now: Date())
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        var registry = BackendRegistry()
        registry.register(fixture.backend)
        registry.fallbackBackendID = SimulatedBackend.backendID
        var dependencies = SessionModel.Dependencies(
            ladder: ConnectionLadder(registry: registry, transports: LiveTransportFactory(ssh: try #require(fixture.ssh))), secrets: fixture.secrets,
            pasteboard: fixture.pasteboard, clock: SystemClock(), repository: fixture.repository, defaults: fixture.defaults
        )
        dependencies.mutesAudio = true
        dependencies.appIcons = fixture.appIcons
        let model = SessionModel(computer: fixture.computer, dependencies: dependencies)
        model.start()
        defer { model.disconnect() }
        try await waitUntil {
            if case .hostKey = model.prompts.pending?.prompt {
                model.prompts.reply(.trustHostKey(remember: true))
            } else if model.prompts.pending != nil {
                model.prompts.reply(.credentials(username: "demo", password: "demo"), remember: true)
            }
            return model.phase == .connected
        }
        model.setDeckPage(.apps)
        model.macDesk.beginWatching()
        defer { model.macDesk.endWatching() }
        try await waitUntil { model.macDesk.icons.count == 7 }
        scripted.change { $0.accent = 5 }
        try await waitUntil { model.desktopAccent != nil }
        fixture.appIcons?.removeAll(of: UUID())
        #expect(shelves.files.isEmpty && fixture.defaults.string(forKey: SessionModel.desktopAccentKey(of: fixture.computer.id)) == nil)
    }

    /// Through the app's own wiring.
    @Test(arguments: [true, false]) func aComputerDeletedOrMovedInTheLibraryLosesItsIconsAndColor(isDeleted: Bool) throws {
        let store = shelves.store(), fixture = try Fixture()
        let environment = AppEnvironment(
            options: LaunchOptions(), registry: BackendRegistry(), transports: SimulatedTransportFactory(), secrets: fixture.secrets,
            discovery: SimulatedDiscoveryProvider(), pasteboard: InMemoryPasteboard(), clock: SystemClock(), defaults: fixture.defaults,
            repository: fixture.repository, appIcons: store
        )
        AppIconStore.Shelf(store: store, computer: fixture.computer.id).keep(["com.apple.mail": Data("mail".utf8)], of: [app("com.apple.mail")])
        store.removeAll(of: UUID())
        #expect(shelves.files.count == 1)
        let key = SessionModel.desktopAccentKey(of: fixture.computer.id)
        fixture.defaults.set("#7aa2f7", forKey: key)
        if isDeleted {
            environment.library.delete(fixture.computer.id)
        } else {
            var computer = fixture.computer
            computer.host = "elsewhere.local"
            fixture.repository.save(computer, now: Date())
        }
        #expect(shelves.files.isEmpty && fixture.defaults.string(forKey: key) == nil)
    }

    @Test func aComputerIsForgottenWhenItIsDeletedOrMovesOnly() throws {
        let fixture = try Fixture()
        var forgotten: [UUID] = []
        fixture.repository.onForgotten = { forgotten.append($0) }
        var computer = fixture.computer
        computer.name = "Renamed"
        fixture.repository.save(computer, now: Date())
        fixture.repository.save(ComputerConfiguration(name: "Another", host: "another.local"), now: Date())
        #expect(forgotten.isEmpty)
        computer.host = "elsewhere.local"
        fixture.repository.save(computer, now: Date())
        #expect(forgotten == [computer.id])
        computer.host = "third.local"
        try fixture.repository.saveOrUndo(computer, in: fixture.repository.saved(id: computer.id)?.computer, now: Date())
        #expect(forgotten.count == 2)
        fixture.repository.commit = { _ in throw CocoaError(.fileWriteOutOfSpace) }
        computer.host = "fourth.local"
        #expect(throws: (any Error).self) { try fixture.repository.saveOrUndo(computer, in: fixture.repository.saved(id: computer.id)?.computer, now: Date()) }
        #expect(forgotten.count == 2)
        fixture.repository.commit = { try $0.save() }
        fixture.repository.delete(id: computer.id)
        #expect(forgotten.count == 3)
    }
}

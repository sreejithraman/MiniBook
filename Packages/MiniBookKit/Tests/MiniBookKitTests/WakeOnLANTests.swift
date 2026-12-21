// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

private let mac = HardwareAddress("3c:22:fb:5d:9a:10")!

/// Every wait a moment of real time, so that an answer from the network, which comes at once, is
/// always in before it ends.
private struct BriefClock: AppClock {
    var now: Date { Date() }
    var uptime: Double { ProcessInfo.processInfo.systemUptime }
    func sleep(for duration: Duration) async throws { try await Task.sleep(for: .milliseconds(20)) }
}

private let ifconfigOutput = """
       route to: default
    destination: default
           mask: default
        gateway: 192.168.1.1
      interface: en1
          flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>
    lo0: flags=8049<UP,LOOPBACK,RUNNING,MULTICAST> mtu 16384
    \tinet 127.0.0.1 netmask 0xff000000
    en0: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
    \tether a8:20:66:01:02:03
    \tmedia: autoselect (none)
    en1: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1500
    \toptions=6460<TSO4,TSO6,CHANNEL_IO,PARTIAL_CSUM,ZEROINVERT_CSUM>
    \tether 3c:22:fb:5d:9a:10
    \tinet 192.168.1.23 netmask 0xffffff00 broadcast 192.168.1.255
    """

@Suite struct HardwareAddressTests {
    @Test(arguments: ["3c:22:fb:5d:9a:10", "3C-22-FB-5D-9A-10", "3c22.fb5d.9a10", "3C22FB5D9A10", " 3c:22:fb:5d:9a:10\n", "3c:22:fb:5d:9a:1"])
    func readsTheWaysAddressesAreWritten(text: String) throws {
        let address = try #require(HardwareAddress(text))
        #expect(address.description == (text.hasSuffix(":1") ? "3c:22:fb:5d:9a:01" : "3c:22:fb:5d:9a:10"))
    }

    /// Nothing an interface could have: wrong lengths, mixed separators, zeros and group addresses.
    @Test(arguments: ["", "3c:22:fb:5d:9a", "3c:22:fb:5d:9a:10:11", "3c:22-fb:5d:9a:10", "3c:22:fb:5d:9a:zz", "3c22fb5d9a1",
                      "00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff", "01:00:5e:00:00:01", "3c:22:fb:5d:9a:100", "3c22.fb5d9a10"])
    func refuses(text: String) {
        #expect(HardwareAddress(text) == nil)
    }
}

@Suite struct MagicPacketTests {
    @Test func isSixFFsAndTheAddressSixteenTimes() {
        let packet = WakeOnLAN.magicPacket(for: mac)
        #expect(packet.count == 102)
        #expect(packet.prefix(6).allSatisfy { $0 == 0xFF })
        for copy in 0..<16 {
            #expect(Array(packet[(6 + copy * 6)..<(12 + copy * 6)]) == [0x3C, 0x22, 0xFB, 0x5D, 0x9A, 0x10])
        }
    }

    @Test(arguments: [
        ("studio-mac.local", true), ("Studio-Mac.local.", true), ("nas.lan", true), ("mac.home.arpa", true),
        ("192.168.1.40", true), ("10.0.0.2", true), ("172.20.1.1", true), ("169.254.3.4", true),
        ("fe80::1c2b:3a4d", true), ("fd7a:115c:a1e0::1", true),
        ("100.101.102.103", false), ("studio.tail1234.ts.net", false), ("mini.example.com", false),
        ("172.32.0.1", false), ("8.8.8.8", false), ("studio", false), ("2001:db8::1", false), ("192.168.1", false),
        ("+10.0.0.1", false),
    ])
    func knowsWhatIsOnThisNetwork(host: String, isLocal: Bool) {
        #expect(WakeOnLAN.isOnLocalNetwork(host) == isLocal)
    }

    /// Everyone on each Wi-Fi or Ethernet network, never the mobile network or a VPN, and the
    /// computer itself when its IP address is known.
    @Test func goesToEveryoneOnEachLocalNetworkAndToTheComputer() {
        let interfaces = [
            WakeOnLAN.Interface(name: "lo0", index: 1, address: "127.0.0.1", broadcast: nil, isUp: true, isLoopback: true),
            WakeOnLAN.Interface(name: "pdp_ip0", index: 2, address: "10.64.1.2", broadcast: nil, isUp: true, isLoopback: false),
            WakeOnLAN.Interface(name: "en0", index: 6, address: "192.168.1.23", broadcast: "192.168.1.255", isUp: true, isLoopback: false),
            WakeOnLAN.Interface(name: "en1", index: 7, address: "192.168.2.5", broadcast: "192.168.2.255", isUp: false, isLoopback: false),
            WakeOnLAN.Interface(name: "utun4", index: 9, address: "100.80.1.2", broadcast: nil, isUp: true, isLoopback: false),
        ]
        #expect(WakeOnLAN.destinations(interfaces: interfaces, host: "192.168.1.40") == [
            .init(address: "192.168.1.255", interface: 6),
            .init(address: "255.255.255.255", interface: 6),
            .init(address: "192.168.1.40", interface: nil),
        ])
        #expect(WakeOnLAN.destinations(interfaces: interfaces, host: "100.101.102.103").count == 2, "not across Tailscale")
        #expect(WakeOnLAN.destinations(interfaces: Array(interfaces.prefix(2)), host: "studio-mac.local").isEmpty, "on mobile data alone")
        #expect(WakeOnLAN.destinations(interfaces: [], host: "10.0.0.2").isEmpty, "off Wi-Fi, no computer here can hear it")
    }

    /// Through a real socket, to one bound on this machine.
    @Test func leavesThisDeviceAsAUDPDatagram() throws {
        let listener = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        try #require(listener >= 0)
        defer { close(listener) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) == 0 && getsockname(listener, $0, &length) == 0 }
        }
        try #require(bound)
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(listener, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        try WakeOnLANSender.send(WakeOnLAN.magicPacket(for: mac), to: [.init(address: "127.0.0.1", interface: nil)], port: UInt16(bigEndian: address.sin_port))

        var received: [[UInt8]] = []
        var buffer = [UInt8](repeating: 0, count: 512)
        while received.count < WakeOnLANSender.copies {
            let count = recv(listener, &buffer, buffer.count, 0)
            guard count > 0 else { break }
            received.append(Array(buffer.prefix(count)))
        }
        #expect(received == [[UInt8]](repeating: WakeOnLAN.magicPacket(for: mac), count: WakeOnLANSender.copies))
    }

    @Test func saysWhenNothingCouldBeSent() {
        #expect(throws: WakeError.failed(String(cString: strerror(EINVAL)))) {
            try WakeOnLANSender.send([0], to: [.init(address: "not an address", interface: nil)], port: 9)
        }
    }
}

@Suite struct MacHardwareAddressQueryTests {

    /// The interface the Mac's default route uses, not the first one listed.
    @Test func readsTheAddressOfTheInterfaceOnTheMacsNetwork() {
        #expect(MacHardwareAddressQuery.address(in: ifconfigOutput) == mac)
    }

    @Test(arguments: [
        "", "route: writing to routing socket: not in table\n" + ifconfigOutput.split(separator: "\n").dropFirst(6).joined(separator: "\n"),
        ifconfigOutput.replacingOccurrences(of: "\tether 3c:22:fb:5d:9a:10\n", with: ""),
    ])
    func findsNothingWithoutADefaultRouteOrAnAddress(output: String) {
        #expect(MacHardwareAddressQuery.address(in: output) == nil)
    }
}

@Suite struct WakeAddressStorageTests {
    /// Saved before computers had one: they still load, and can't be woken.
    @Test func aComputerSavedWithoutOneStillDecodes() throws {
        let before = try JSONEncoder().encode(ComputerConfiguration(host: "studio-mac.local"))
        #expect(!String(decoding: before, as: UTF8.self).contains("wake"), "none is stored as none")
        let decoded = try JSONDecoder().decode(ComputerConfiguration.self, from: before)
        #expect(decoded.wakeAddress == nil)
        var computer = decoded
        computer.wakeAddress = mac
        #expect(try JSONDecoder().decode(ComputerConfiguration.self, from: JSONEncoder().encode(computer)).wakeAddress == mac)
    }

    /// A value this version can't read costs only the address, not the computer.
    @Test func anUnreadableAddressLeavesTheComputer() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(ComputerConfiguration(name: "Studio", host: "studio-mac.local"))) as? [String: Any])
        json["wakeOnLAN"] = "not an address"
        let decoded = try JSONDecoder().decode(ComputerConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.name == "Studio")
        #expect(decoded.wakeAddress == nil)
    }

    @MainActor
    @Test func savedComputersFromBeforeLoadFromTheStore() throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local")
        repository.save(computer, now: Date())
        #expect(repository.record(id: computer.id)?.configuration.wakeAddress == nil)
        #expect(repository.learnWakeAddress(mac, id: computer.id))
        #expect(repository.record(id: computer.id)?.configuration.wakeAddress == mac)
        #expect(!repository.learnWakeAddress(HardwareAddress("a8:20:66:01:02:03")!, id: computer.id), "one already saved stays")
        #expect(repository.record(id: computer.id)?.configuration.wakeAddress == mac)
    }
}

@MainActor
@Suite struct WakeAddressEditorTests {
    private func library() throws -> (LibraryModel, ComputerRepository) {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        let library = LibraryModel(repository: repository, secrets: InMemorySecretStore(), discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock())
        return (library, repository)
    }

    @Test func isSavedAsMacOSWritesIt() async throws {
        let (library, repository) = try library()
        let editor = library.editorForNewComputer()
        editor.address = "studio-mac.local"
        #expect(editor.wakeAddressText.isEmpty && editor.canSave, "optional")
        editor.wakeAddressText = "3C-22-FB-5D-9A-10"
        let saved = try #require(await editor.save())
        #expect(saved.wakeAddress == mac)
        let again = try #require(library.editor(for: saved.id))
        #expect(again.wakeAddressText == "3c:22:fb:5d:9a:10")
        again.wakeAddressText = ""
        _ = await again.save()
        #expect(repository.record(id: saved.id)?.configuration.wakeAddress == nil, "cleared")
    }

    /// An address a Mac gave over SSH while the form was open, or one this version can't read,
    /// stays when the form is saved without touching it.
    @Test func anAddressTheFormDidNotTouchIsKept() async throws {
        let (library, repository) = try library()
        let computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local")
        repository.save(computer, now: Date())
        let editor = try #require(library.editor(for: computer.id))
        repository.learnWakeAddress(mac, id: computer.id)
        editor.configuration.name = "Studio Mac"
        _ = await editor.save()
        #expect(repository.record(id: computer.id)?.configuration.wakeAddress == mac)

        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(computer)) as? [String: Any])
        json["wakeOnLAN"] = "from a later version"
        let unreadable = try JSONDecoder().decode(ComputerConfiguration.self, from: JSONSerialization.data(withJSONObject: json))
        repository.save(unreadable, now: Date())
        let second = try #require(library.editor(for: computer.id))
        #expect(!second.hasChanges)
        second.configuration.name = "Studio"
        _ = await second.save()
        let stored = try JSONSerialization.jsonObject(with: JSONEncoder().encode(try #require(repository.record(id: computer.id)).configuration)) as? [String: Any]
        #expect(stored?["wakeOnLAN"] as? String == "from a later version")
    }

    @Test func somethingElseIsNotSaved() async throws {
        let (library, _) = try library()
        let editor = library.editorForNewComputer()
        editor.address = "studio-mac.local"
        editor.wakeAddressText = "3c:22:fb:5d"
        #expect(!editor.canSave)
        #expect(editor.wakeAddressProblem == "Enter a MAC address, such as 3c:22:fb:5d:9a:10.")
        #expect(await editor.save() == nil)
    }
}

// MARK: When to wake

/// A network on which the computer answers only once woken, after `wakeAfter` more looks.
private final class SleepingNetwork: Sendable {
    private struct State {
        var isAwake: Bool
        var wakeAfter: Int
        var wakes: [(address: HardwareAddress, host: String?)] = []
        var looks = 0
        var deniesLocalNetwork = false
        /// Awake, and turning connections away (Screen Sharing off, say).
        var refuses = false
    }

    private let state: Mutex<State>

    init(isAwake: Bool = false, wakeAfter: Int = 1, deniesLocalNetwork: Bool = false, refuses: Bool = false) {
        state = Mutex(State(isAwake: isAwake, wakeAfter: wakeAfter, deniesLocalNetwork: deniesLocalNetwork, refuses: refuses))
    }

    /// Refuses from the next look on.
    func startRefusing() { state.withLock { $0.refuses = true } }

    var wakes: [(address: HardwareAddress, host: String?)] { state.withLock { $0.wakes } }
    var looks: Int { state.withLock { $0.looks } }

    var surroundings: NetworkSurroundings {
        NetworkSurroundings(
            reach: { _ in
                let (isAwake, denies, refuses) = self.state.withLock { state in
                    state.looks += 1
                    if !state.wakes.isEmpty, !state.isAwake {
                        state.wakeAfter -= 1
                        state.isAwake = state.wakeAfter <= 0
                    }
                    return (state.isAwake, state.deniesLocalNetwork, state.refuses)
                }
                if denies { throw TransportError.localNetworkDenied }
                if refuses { throw TransportError.unreachable(detail: RouteConnector.refusalDetail) }
                if !isAwake { throw TransportError.unreachable(detail: "host is down") }
            },
            wake: { address, host in self.state.withLock { $0.wakes.append((address, host)) } }
        )
    }
}

@Suite struct WakeOnConnectTests {
    private func connector(_ network: SleepingNetwork) -> RouteConnector {
        RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: network.surroundings, clock: BriefClock()
        )
    }

    private func makeComputer(host: String = "studio-mac.local", wakeAddress: HardwareAddress? = mac) -> ComputerConfiguration {
        var computer = ComputerConfiguration(host: host)
        computer.wakeAddress = wakeAddress
        return computer
    }

    @Test func anAsleepMacOnThisNetworkIsWokenAndWaitedFor() async {
        let network = SleepingNetwork(wakeAfter: 2)
        await connector(network).wakeIfAsleep(makeComputer().routes(nearby: nil)) { _ in }
        #expect(network.wakes.map(\.address) == [mac])
        #expect(network.wakes.map(\.host) == [nil], "a name is not sent to directly")
        #expect(network.looks == 3, "one look, the wake, then looks until it answers")
    }

    @Test func anAwakeMacIsNotWoken() async {
        let network = SleepingNetwork(isAwake: true)
        await connector(network).wakeIfAsleep(makeComputer().routes(nearby: nil)) { _ in }
        #expect(network.wakes.isEmpty)
        #expect(network.looks == 1)
    }

    /// Saved by its IP address at home, it is sent to directly too.
    @Test func anIPAddressOnThisNetworkIsSentToDirectly() async {
        let network = SleepingNetwork()
        await connector(network).wakeIfAsleep(makeComputer(host: "192.168.1.40").routes(nearby: nil)) { _ in }
        #expect(network.wakes.map(\.host) == ["192.168.1.40"])
    }

    /// A Mac saved under its Tailscale name, found at home by its own.
    @Test func aMacNearbyCountsAsOnThisNetwork() async {
        let network = SleepingNetwork()
        let routes = makeComputer(host: "studio.tail1234.ts.net").routes(nearby: Endpoint(host: "studio-mac.local", port: 5900))
        await connector(network).wakeIfAsleep(routes) { _ in }
        #expect(network.wakes.count == 1)
    }

    @Test(arguments: ["no address", "Tailscale", "internet", "tunnel", "demo"])
    func nothingIsSentWhereAWakeCannotArrive(case name: String) async {
        let network = SleepingNetwork()
        var computer = switch name {
        case "no address": makeComputer(wakeAddress: nil)
        case "Tailscale": makeComputer(host: "studio.tail1234.ts.net")
        case "internet": makeComputer(host: "mini.example.com")
        default: makeComputer()
        }
        if name == "tunnel" { computer.tunnel.isEnabled = true }
        if name == "demo" { computer.isDemo = true }
        await connector(network).wakeIfAsleep(computer.routes(nearby: nil)) { _ in }
        #expect(network.wakes.isEmpty)
        #expect(network.looks == 0, "nor is it looked for first")
    }

    @Test func withoutLocalNetworkAccessNothingIsSent() async {
        let network = SleepingNetwork(deniesLocalNetwork: true)
        await connector(network).wakeIfAsleep(makeComputer().routes(nearby: nil)) { _ in }
        #expect(network.wakes.isEmpty)
    }

    /// Something that turns the connection away is awake: there is nothing to wake, nor to wait for.
    @Test func aMacThatRefusesIsNotWoken() async {
        let network = SleepingNetwork(refuses: true)
        await connector(network).wakeIfAsleep(makeComputer().routes(nearby: nil)) { _ in }
        #expect(network.wakes.isEmpty)
        #expect(network.looks == 1)
    }

    @Test func aRefusalAfterTheWakeEndsTheWait() async {
        let network = SleepingNetwork(wakeAfter: .max)
        let connector = connector(network)
        var computer = makeComputer()
        computer.awayHost = ""
        let routes = computer.routes(nearby: nil)
        // Woken, it is up at once but serves nothing.
        let wait = Task { await connector.wakeIfAsleep(routes) { _ in } }
        while network.wakes.isEmpty { try? await Task.sleep(for: .milliseconds(1)) }
        network.startRefusing()
        await wait.value
        #expect(network.looks < 1 + RouteConnector.wakeChecks)
    }

    @Test func cancellingStopsTheWait() async throws {
        let network = SleepingNetwork(wakeAfter: .max)
        let connector = RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: network.surroundings, clock: SystemClock()
        )
        let routes = makeComputer().routes(nearby: nil)
        let started = ContinuousClock.now
        let wait = Task { await connector.wakeIfAsleep(routes) { _ in } }
        while network.wakes.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        wait.cancel()
        await wait.value
        #expect(ContinuousClock.now - started < .seconds(3), "not the whole wait")
        #expect(network.looks <= 2)
    }

    /// One that stays asleep is looked for a while, then connected to as before.
    @Test func aMacThatStaysAsleepIsGivenUpOn() async {
        let network = SleepingNetwork(wakeAfter: .max)
        await connector(network).wakeIfAsleep(makeComputer().routes(nearby: nil)) { _ in }
        #expect(network.wakes.count == 1)
        #expect(network.looks == 1 + RouteConnector.wakeChecks)
    }
}

@MainActor
@Suite struct WakeSessionTests {
    /// Connecting wakes the Mac before the ladder's first attempt.
    @Test func connectingToAnAsleepMacWakesItFirst() async throws {
        // Real time: the Mac is given a second to answer before it is woken.
        let network = SleepingNetwork(wakeAfter: 1)
        var fixture = try Fixture()
        fixture.computer.wakeAddress = mac
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.network = network.surroundings
        let model = try await fixture.connectedModel()
        #expect(network.wakes.map(\.address) == [mac])
        #expect(fixture.backend.attempts >= 1)
        model.disconnect()
    }

    private func signedInModel(_ fixture: inout Fixture, shell: String) async throws -> SessionModel {
        var server = ScriptedSSHConnector.Server()
        server.password = "demo"
        server.shell = { command in
            #expect(command == MacHardwareAddressQuery.command)
            return Data(shell.utf8)
        }
        let hostKeys = InMemoryKnownHostsStore()
        await hostKeys.remember(server.hostKey, for: Endpoint(host: fixture.computer.host, port: 22))
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(server), hostKeys: hostKeys, keys: SSHKeyStore(secrets: InMemorySecretStore()))
        let model = try await fixture.connectedModel()
        model.files.setBuiltIn(nil)
        model.files.signIn()
        await model.files.waitUntilSettled()
        #expect(model.files.isSignedIn)
        return model
    }

    private static let macOutput = "  interface: en0\nen0: flags=8863<UP> mtu 1500\n\tether 3c:22:fb:5d:9a:10\n"

    /// Files over SSH lets MiniBook ask the Mac for the address, so it can be woken later.
    @Test func signingInOverSSHFillsInTheAddress() async throws {
        var fixture = try Fixture()
        let model = try await signedInModel(&fixture, shell: Self.macOutput)
        try await waitUntil { model.computer.wakeAddress == mac }
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.wakeAddress == mac)
        model.disconnect()
    }

    @Test func anAddressTheUserSavedIsKept() async throws {
        var fixture = try Fixture()
        let own = HardwareAddress("a8:20:66:01:02:03")!
        fixture.computer.wakeAddress = own
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        let model = try await signedInModel(&fixture, shell: Self.macOutput)
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.repository.record(id: fixture.computer.id)?.configuration.wakeAddress == own)
        model.disconnect()
    }
}

@MainActor
@Suite struct WakeFromLibraryTests {
    @Test func wakesTheComputerByItsSavedAddress() async throws {
        let network = SleepingNetwork()
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        var computer = ComputerConfiguration(name: "Build Server", host: "192.168.1.40")
        computer.wakeAddress = mac
        let other = ComputerConfiguration(name: "Mac mini", host: "mini.local")
        repository.save(computer, now: Date())
        repository.save(other, now: Date())
        let library = LibraryModel(
            repository: repository, secrets: InMemorySecretStore(), discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock(),
            network: network.surroundings
        )
        #expect(try await library.wake(computer.id))
        #expect(try await !library.wake(other.id))
        #expect(network.wakes.map(\.address) == [mac], "nothing for one without an address")
        #expect(network.wakes.map(\.host) == ["192.168.1.40"])
    }

    @Test func saysWhyAWakeWasNotSent() async throws {
        let repository = ComputerRepository(container: try ComputerRepository.makeContainer(inMemory: true))
        var computer = ComputerConfiguration(host: "studio-mac.local")
        computer.wakeAddress = mac
        repository.save(computer, now: Date())
        var network = NetworkSurroundings.quiet
        network.wake = { _, _ throws(WakeError) in throw .notPermitted }
        let library = LibraryModel(
            repository: repository, secrets: InMemorySecretStore(), discovery: SimulatedDiscoveryProvider(computers: []), clock: FixedClock(), network: network
        )
        await #expect(throws: WakeError.notPermitted) { try await library.wake(computer.id) }
    }
}

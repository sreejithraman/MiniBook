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

private func ip(_ dotted: String) -> UInt32 { WakeOnLAN.ipv4(dotted)! }

@Suite(.timeLimit(.minutes(1))) struct MagicPacketTests {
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
        ("fe80::1c2b:3a4d", true), ("fe80::1%en0", true), ("fd00::1", true),
        ("100.101.102.103", false), ("fd7a:115c:a1e0::1", false), ("fd7a:115c:a1e0::1%utun4", false), ("studio.tail1234.ts.net", false), ("mini.example.com", false),
        ("172.32.0.1", false), ("8.8.8.8", false), ("studio", false), ("2001:db8::1", false), ("192.168.1", false),
        ("+10.0.0.1", false), ("fe80:not-ipv6", false),
    ])
    func knowsWhatIsOnThisNetwork(host: String, isLocal: Bool) {
        #expect(WakeOnLAN.isOnLocalNetwork(host) == isLocal)
    }

    private static let interfaces = [
        WakeOnLAN.Interface(name: "lo0", index: 1, address: ip("127.0.0.1"), mask: ip("255.0.0.0"), isUp: true),
        WakeOnLAN.Interface(name: "pdp_ip0", index: 2, address: ip("10.64.1.2"), mask: ip("255.255.255.255"), isUp: true),
        WakeOnLAN.Interface(name: "en0", index: 6, address: ip("192.168.1.23"), mask: ip("255.255.255.0"), isUp: true),
        WakeOnLAN.Interface(name: "en1", index: 7, address: ip("192.168.2.5"), mask: ip("255.255.255.0"), isUp: false),
        WakeOnLAN.Interface(name: "en0", index: 6, address: ip("10.0.0.7"), mask: ip("255.255.0.0"), isUp: true),
        WakeOnLAN.Interface(name: "utun4", index: 9, address: ip("100.80.1.2"), mask: ip("255.192.0.0"), isUp: true),
    ]

    /// Everyone on the Wi-Fi or Ethernet network the computer is on, never the mobile network or a
    /// VPN, and the computer itself at its IP address there.
    @Test func goesToEveryoneOnTheComputersNetworkAndToTheComputer() {
        #expect(WakeOnLAN.destinations(interfaces: Self.interfaces, hosts: ["192.168.1.40", "100.101.102.103"]) == [
            .init(address: ip("192.168.1.255"), interface: 6, isBroadcast: true),
            .init(address: ip("255.255.255.255"), interface: 6, isBroadcast: true),
            .init(address: ip("192.168.1.40"), interface: 6, isBroadcast: false),
        ], "not across Tailscale, nor on the interface's other network")
        #expect(WakeOnLAN.destinations(interfaces: Self.interfaces, hosts: ["10.0.3.4"]) == [
            .init(address: ip("10.0.255.255"), interface: 6, isBroadcast: true),
            .init(address: ip("255.255.255.255"), interface: 6, isBroadcast: true),
            .init(address: ip("10.0.3.4"), interface: 6, isBroadcast: false),
        ], "an interface's second address")
    }

    /// Saved by name, it may be on any of this device's networks.
    @Test func aComputerSavedByNameMayBeOnAnyNetwork() {
        #expect(WakeOnLAN.destinations(interfaces: Self.interfaces, hosts: ["studio-mac.local"]) == [
            .init(address: ip("192.168.1.255"), interface: 6, isBroadcast: true),
            .init(address: ip("255.255.255.255"), interface: 6, isBroadcast: true),
            .init(address: ip("10.0.255.255"), interface: 6, isBroadcast: true),
        ])
    }

    /// One known by name too may be anywhere, whatever network its private address is on.
    @Test func aComputerWithANameAndAnAddressElsewhereMayBeOnAnyNetwork() {
        #expect(WakeOnLAN.destinations(interfaces: Self.interfaces, hosts: ["studio-mac.local", "172.20.1.1"])
            == WakeOnLAN.destinations(interfaces: Self.interfaces, hosts: ["studio-mac.local"]))
    }

    @Test func goesNowhereTheComputerCannotBe() {
        #expect(WakeOnLAN.destinations(interfaces: Self.interfaces, hosts: ["172.20.1.1"]).isEmpty, "another network: a café's, say")
        #expect(WakeOnLAN.destinations(interfaces: Array(Self.interfaces.prefix(2)), hosts: ["studio-mac.local"]).isEmpty, "on mobile data alone")
        #expect(WakeOnLAN.destinations(interfaces: [], hosts: ["10.0.0.2"]).isEmpty, "off Wi-Fi, no computer here can hear it")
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

        try WakeOnLANSender.send(
            WakeOnLAN.magicPacket(for: mac), to: [.init(address: ip("127.0.0.1"), interface: nil, isBroadcast: false)],
            port: UInt16(bigEndian: address.sin_port)
        )

        var received: [[UInt8]] = []
        var buffer = [UInt8](repeating: 0, count: 512)
        while received.count < WakeOnLANSender.copies {
            let count = recv(listener, &buffer, buffer.count, 0)
            guard count > 0 else { break }
            received.append(Array(buffer.prefix(count)))
        }
        #expect(received == [[UInt8]](repeating: WakeOnLAN.magicPacket(for: mac), count: WakeOnLANSender.copies))
    }

    private static let atHome: [WakeOnLAN.Destination] = [
        .init(address: ip("192.168.1.255"), interface: 6, isBroadcast: true),
        .init(address: ip("255.255.255.255"), interface: 6, isBroadcast: true),
        .init(address: ip("192.168.1.40"), interface: 6, isBroadcast: false),
    ]

    private func send(failing errors: @escaping (WakeOnLAN.Destination) -> Int32) throws(WakeError) {
        try WakeOnLANSender.send([0], to: Self.atHome) { _, destination, _ in errors(destination) }
    }

    /// Without Apple's multicast entitlement a device may not broadcast, but the computer itself
    /// still gets it.
    @Test func oneDatagramThatLeftIsEnough() throws {
        try send { $0.isBroadcast ? EHOSTUNREACH : 0 }
    }

    /// Without Local Network access a device may call even the computer's own address unroutable.
    @Test(arguments: [(EHOSTUNREACH, EHOSTUNREACH), (EHOSTUNREACH, EACCES), (EACCES, EACCES), (EPERM, EPERM)])
    func saysWhenTheSystemRefusedEverything(broadcast: Int32, direct: Int32) {
        #expect(throws: WakeError.notPermitted) {
            try send { $0.isBroadcast ? broadcast : direct }
        }
    }

    @Test func saysWhenNothingCouldBeSent() {
        #expect(throws: WakeError.failed(String(cString: strerror(ENETDOWN)))) {
            try send { $0.isBroadcast ? EHOSTUNREACH : ENETDOWN }
        }
        #expect(throws: WakeError.failed(String(cString: strerror(ENETDOWN)))) {
            try send { _ in ENETDOWN }
        }
    }
}

@Suite struct MacHardwareAddressQueryTests {

    /// The interface the Mac's default route uses, not the first one listed.
    @Test func readsTheAddressOfTheInterfaceOnTheMacsNetwork() {
        #expect(MacHardwareAddressQuery.address(in: ifconfigOutput) == mac)
    }

    /// Saved by the IP address of an interface that isn't the default route's, it is that
    /// interface a direct wake has to reach.
    @Test func readsTheAddressOfTheInterfaceTheMacIsSavedAt() {
        let ethernet = HardwareAddress("a8:20:66:01:02:03")!
        let output = ifconfigOutput.replacingOccurrences(
            of: "\tether a8:20:66:01:02:03\n", with: "\tether a8:20:66:01:02:03\n\tinet 10.0.0.9 netmask 0xffffff00 broadcast 10.0.0.255\n"
        )
        #expect(MacHardwareAddressQuery.address(in: output, savedAt: "10.0.0.9") == ethernet)
        #expect(MacHardwareAddressQuery.address(in: output, savedAt: "192.168.1.23") == mac)
        #expect(MacHardwareAddressQuery.address(in: output, savedAt: "studio-mac.local") == mac, "by name: the default route's")
        #expect(MacHardwareAddressQuery.address(in: output, savedAt: "10.0.0.50") == mac, "not one of its own")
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

    /// One the user took away isn't filled in again over SSH.
    @Test func anAddressTakenAwayStaysAway() async throws {
        let (library, repository) = try library()
        var computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local")
        computer.wakeAddress = mac
        repository.save(computer, now: Date())
        let editor = try #require(library.editor(for: computer.id))
        editor.wakeAddressText = ""
        _ = try #require(await editor.save())
        #expect(repository.record(id: computer.id)?.configuration.wakeAddress == nil)
        #expect(!repository.learnWakeAddress(mac, id: computer.id))
        #expect(repository.record(id: computer.id)?.configuration.wakeAddress == nil)
        let again = try #require(library.editor(for: computer.id))
        #expect(again.wakeAddressText.isEmpty && !again.hasChanges)
    }

    /// Two windows editing one computer: a change to the address in one isn't undone by a save in
    /// the other that left the address alone.
    @Test func anotherWindowsChangeToTheAddressStays() async throws {
        let (library, repository) = try library()
        var computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local")
        computer.wakeAddress = mac
        repository.save(computer, now: Date())

        let removing = try #require(library.editor(for: computer.id))
        let renaming = try #require(library.editor(for: computer.id))
        removing.wakeAddressText = ""
        _ = try #require(await removing.save())
        renaming.configuration.name = "Studio Mac"
        _ = try #require(await renaming.save())
        #expect(repository.record(id: computer.id)?.configuration.wakeAddress == nil, "removed")
        #expect(!repository.learnWakeAddress(mac, id: computer.id), "and still removed")

        let typing = try #require(library.editor(for: computer.id))
        let renamingAgain = try #require(library.editor(for: computer.id))
        typing.wakeAddressText = "a8:20:66:01:02:03"
        _ = try #require(await typing.save())
        renamingAgain.configuration.name = "Studio"
        _ = try #require(await renamingAgain.save())
        #expect(repository.record(id: computer.id)?.configuration.wakeAddress == HardwareAddress("a8:20:66:01:02:03"), "typed")
    }

    /// Leaving with part of an address typed asks first, as any other change does.
    @Test func aPartAddressIsAChange() throws {
        let (library, repository) = try library()
        let computer = ComputerConfiguration(name: "Studio", host: "studio-mac.local")
        repository.save(computer, now: Date())
        let editor = try #require(library.editor(for: computer.id))
        editor.wakeAddressText = "3c:22:fb"
        #expect(editor.hasChanges)
        editor.wakeAddressText = ""
        #expect(!editor.hasChanges)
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
        var wakes: [(address: HardwareAddress, hosts: [String])] = []
        var looks = 0
        var deniesLocalNetwork = false
        /// Awake, and turning connections away (Screen Sharing off, say).
        var refuses = false
        /// Woken, it turns connections away until it answers.
        var refusesOnceWoken = false
    }

    private let state: Mutex<State>
    /// Where nothing answers at all until the look is given up: Tailscale while it is off, say.
    private let hangsAt: Set<String>

    init(
        isAwake: Bool = false, wakeAfter: Int = 1, deniesLocalNetwork: Bool = false, refuses: Bool = false,
        refusesOnceWoken: Bool = false, hangsAt: Set<String> = []
    ) {
        state = Mutex(State(
            isAwake: isAwake, wakeAfter: wakeAfter, deniesLocalNetwork: deniesLocalNetwork, refuses: refuses, refusesOnceWoken: refusesOnceWoken
        ))
        self.hangsAt = hangsAt
    }

    /// Asleep from now on, as when it is put to sleep in the middle of a session.
    func fallAsleep() { state.withLock { $0.isAwake = false } }

    var wakes: [(address: HardwareAddress, hosts: [String])] { state.withLock { $0.wakes } }
    var looks: Int { state.withLock { $0.looks } }

    var surroundings: NetworkSurroundings {
        NetworkSurroundings(
            reach: { endpoint in
                if self.hangsAt.contains(endpoint.host) {
                    self.state.withLock { $0.looks += 1 }
                    try await Task.sleep(for: .seconds(60))
                }
                let (isAwake, denies, refuses, refusesOnceWoken) = self.state.withLock { state in
                    state.looks += 1
                    if !state.wakes.isEmpty, !state.isAwake {
                        state.wakeAfter -= 1
                        state.isAwake = state.wakeAfter <= 0
                    }
                    return (state.isAwake, state.deniesLocalNetwork, state.refuses, state.refusesOnceWoken && !state.wakes.isEmpty)
                }
                if denies { throw TransportError.localNetworkDenied }
                if refuses || (refusesOnceWoken && !isAwake) { throw TransportError.refused }
                if !isAwake { throw TransportError.unreachable(detail: "host is down") }
            },
            wake: { address, hosts in
                self.state.withLock { $0.wakes.append((address, hosts)) }
            }
        )
    }
}

@Suite struct WakeOnConnectTests {
    private func connector(_ network: SleepingNetwork, clock: any AppClock = BriefClock()) -> RouteConnector {
        RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: network.surroundings, clock: clock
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
        #expect(network.wakes.map(\.hosts) == [["studio-mac.local"]])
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
        #expect(network.wakes.map(\.hosts) == [["192.168.1.40"]])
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

    /// At home, an address that turns the connection away answers for the Mac, whatever its
    /// other addresses do.
    @Test func aRefusalIsAnAnswerWhileAnotherAddressIsSilent() async {
        let network = SleepingNetwork(refuses: true, hangsAt: ["100.101.102.103"])
        var computer = makeComputer(host: "192.168.1.40")
        computer.awayHost = "100.101.102.103"
        await connector(network).wakeIfAsleep(computer.routes(nearby: nil)) { _ in }
        #expect(network.wakes.isEmpty)
    }

    /// What refuses at an address elsewhere (the home's router, say) isn't the Mac asleep here.
    @Test func aRefusalFromElsewhereDoesNotStopTheWake() async {
        let network = SleepingNetwork()
        var surroundings = network.surroundings
        surroundings.look = { endpoint in
            guard endpoint.host == "192.168.1.40" else { throw TransportError.refused }
            throw TransportError.unreachable(detail: "host is down")
        }
        let connector = RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: surroundings, clock: BriefClock()
        )
        var computer = makeComputer(host: "192.168.1.40")
        computer.awayHost = "home.example.com"
        await connector.wakeIfAsleep(computer.routes(nearby: nil)) { _ in }
        #expect(network.wakes.count == 1)
    }

    /// Over Tailscale only the computer itself can refuse, so it is awake, wherever this device is.
    /// Off Tailscale, an address like its own may be anyone's.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func onlyARefusalOverTailscaleStopsTheWake(isOnTailscale: Bool) async {
        let network = SleepingNetwork()
        var surroundings = network.surroundings
        surroundings.hasTailscaleAddress = { isOnTailscale }
        surroundings.look = { endpoint in
            guard endpoint.host == "192.168.1.40" else { throw TransportError.refused }
            try await Task.sleep(for: .seconds(600))
        }
        let connector = RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: surroundings, clock: isOnTailscale ? StuckClock() : BriefClock()
        )
        var computer = makeComputer(host: "192.168.1.40")
        computer.awayHost = "100.101.102.103"
        await connector.wakeIfAsleep(computer.routes(nearby: nil)) { _ in }
        #expect(network.wakes.count == (isOnTailscale ? 0 : 1))
    }

    /// A Mac told to sleep a moment ago answers until it does. One that stays up is connected to.
    @Test(arguments: [3, Int.max])
    func aMacStillFallingAsleepIsWokenOnceItIs(looksAnswered: Int) async {
        let network = SleepingNetwork(), looks = Mutex(0)
        var surroundings = network.surroundings
        surroundings.look = { _ in
            if looks.withLock({ $0 += 1; return $0 }) > looksAnswered { throw TransportError.unreachable(detail: "host is down") }
        }
        let connector = RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: surroundings, clock: BriefClock()
        )
        await connector.wakeIfAsleep(makeComputer().routes(nearby: nil), timeToSleep: .seconds(9.5)) { _ in }
        #expect(network.wakes.count == (looksAnswered == 3 ? 1 : 0))
        #expect(looks.withLock { $0 } == (looksAnswered == 3 ? 4 : 11))
    }

    /// The wait is explained once there is one: not before the Mac has had its moment to answer, nor
    /// when nothing was sent.
    @Test func theWaitForAWokenMacIsShownAsWaking() async {
        func phases(_ network: SleepingNetwork, failing: Bool = false) async -> [ConnectionPhase] {
            var surroundings = network.surroundings
            if failing { surroundings.wake = { _, _ throws(WakeError) in throw .notPermitted } }
            let connector = RouteConnector(
                ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
                network: surroundings, clock: BriefClock()
            )
            let phases = Mutex<[ConnectionPhase]>([])
            await connector.wakeIfAsleep(makeComputer().routes(nearby: nil)) { phase in phases.withLock { $0.append(phase) } }
            return phases.withLock { $0 }
        }
        #expect(await phases(SleepingNetwork()) == [.reachingHost, .waking])
        #expect(await phases(SleepingNetwork(isAwake: true)) == [.reachingHost])
        #expect(await phases(SleepingNetwork(), failing: true) == [.reachingHost])
    }

    /// The dial's redials take longer than the first look, so that look has to hear of a refusal
    /// before them.
    @Test func aRefusalIsHeardWithinTheFirstLook() async throws {
        let network = SleepingNetwork()
        var surroundings = network.surroundings
        surroundings.reach = { _ in
            Issue.record("a refusal comes back too late this way")
            throw TransportError.refused
        }
        surroundings.look = { _ in throw TransportError.refused }
        let connector = RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()),
            network: surroundings, clock: StuckClock()
        )
        await connector.wakeIfAsleep(makeComputer().routes(nearby: nil)) { _ in }
        #expect(network.wakes.isEmpty)
    }

    /// A Mac on its way up may turn connections away before its services are back.
    @Test func aRefusalWhileItWakesDoesNotEndTheWait() async {
        let network = SleepingNetwork(wakeAfter: 3, refusesOnceWoken: true)
        await connector(network).wakeIfAsleep(makeComputer().routes(nearby: nil)) { _ in }
        #expect(network.wakes.count == 1)
        #expect(network.looks == 4, "one look, the wake, then looks until it answers")
    }

    /// Spends no time on the first look, and all the rest on the wait after the wake.
    private struct WokenClock: AppClock {
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime }
        func sleep(for duration: Duration) async throws {
            if duration != RouteConnector.wakeGrace { try await StuckClock().sleep(for: duration) }
        }
    }

    /// Given up on before it could answer, it isn't woken either.
    @Test func cancellingFirstSendsNothing() async throws {
        let network = SleepingNetwork(hangsAt: ["studio-mac.local"])
        let routes = makeComputer().routes(nearby: nil)
        let isOver = Mutex(false)
        let wait = Task {
            await connector(network, clock: StuckClock()).wakeIfAsleep(routes) { _ in }
            isOver.withLock { $0 = true }
        }
        defer { wait.cancel() }
        try await waitUntil { network.looks == 1 }
        wait.cancel()
        try await waitUntil { isOver.withLock { $0 } }
        #expect(network.wakes.isEmpty)
        #expect(network.looks == 1)
    }

    @Test func cancellingStopsTheWait() async throws {
        let network = SleepingNetwork(wakeAfter: .max)
        let routes = makeComputer().routes(nearby: nil)
        let isOver = Mutex(false)
        let wait = Task {
            await connector(network, clock: WokenClock()).wakeIfAsleep(routes) { _ in }
            isOver.withLock { $0 = true }
        }
        defer { wait.cancel() }
        // The first look after the wake, which would last as long as the clock does.
        try await waitUntil { network.looks == 2 }
        wait.cancel()
        try await waitUntil { isOver.withLock { $0 } }
        #expect(network.wakes.count == 1 && network.looks == 2, "not the whole wait")
    }

    /// Briefly, however long it is asked to wait, and says how long that was.
    private final class RecordingClock: AppClock {
        private let waits = Mutex<[Duration]>([])
        var now: Date { Date() }
        var uptime: Double { ProcessInfo.processInfo.systemUptime }
        var requested: [Duration] { waits.withLock { $0 } }
        func sleep(for duration: Duration) async throws {
            waits.withLock { $0.append(duration) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The most connecting can be held up by: a second's look, then three of five seconds.
    @Test func aMacThatStaysAsleepHoldsConnectingUpSixteenSecondsAtMost() async {
        let network = SleepingNetwork(wakeAfter: .max)
        let clock = RecordingClock()
        let connector = RouteConnector(
            ladder: ConnectionLadder(registry: BackendRegistry(), transports: SimulatedTransportFactory()), network: network.surroundings, clock: clock
        )
        await connector.wakeIfAsleep(makeComputer().routes(nearby: nil)) { _ in }
        #expect(clock.requested == [.seconds(1), .seconds(5), .seconds(5), .seconds(5)])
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

    @Test func aSessionSaysThatItsMacIsWaking() async throws {
        let network = SleepingNetwork(wakeAfter: .max)
        var fixture = try Fixture()
        fixture.computer.wakeAddress = mac
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.network = network.surroundings
        let model = fixture.makeModel()
        model.start()
        defer { model.disconnect() }
        try await waitUntil(timeout: .seconds(10)) { model.phase == .connecting(.waking) }
        #expect(model.statusLine == "Waking…")
        #expect(network.wakes.count == 1 && fixture.backend.attempts == 0)
    }

    /// A Mac that stops answering in a session may have been put to sleep from it: reconnecting
    /// by itself doesn't wake it again.
    @Test func reconnectingByItselfDoesNotWake() async throws {
        let network = SleepingNetwork(isAwake: true)
        var fixture = try Fixture()
        fixture.computer.wakeAddress = mac
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.network = network.surroundings
        let model = try await fixture.connectedModel()
        let backend = fixture.backend
        network.fallAsleep()
        backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { backend.attempts == 2 }
        #expect(network.wakes.isEmpty)
        model.disconnect()
    }

    /// Ended while the app was away, and dialled again on its return: the Mac may have been put to
    /// sleep meanwhile, and isn't woken.
    @Test func comingBackToTheAppDoesNotWake() async throws {
        let network = SleepingNetwork(isAwake: true)
        var fixture = try Fixture()
        fixture.computer.wakeAddress = mac
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.network = network.surroundings
        let model = try await fixture.connectedModel()
        let backend = fixture.backend
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        await model.backgroundTimeExpired()
        network.fallAsleep()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await waitUntil { backend.attempts == 2 }
        #expect(network.wakes.isEmpty)
        model.disconnect()
    }

    /// Parked while the app was away, the session fails to come back because the Mac was put to
    /// sleep meanwhile. Returning to the app again dials once more without waking it; only the user
    /// asking again does.
    @Test func aSessionThatFailedToComeBackIsNotWokenByItself() async throws {
        var unreachable = fastScenario()
        unreachable.failure = (.reachingHost, .unreachable(host: "test.local", detail: ""))
        let network = SleepingNetwork(isAwake: true)
        var fixture = try Fixture([fastScenario(), unreachable])
        fixture.computer.wakeAddress = mac
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.network = network.surroundings
        let model = try await fixture.connectedModel()
        let backend = fixture.backend
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        await model.backgroundTimeExpired()
        network.fallAsleep()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        let attempts = backend.attempts
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await waitUntil { backend.attempts > attempts }
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        #expect(network.wakes.isEmpty)
        model.reconnect()
        try await waitUntil(timeout: .seconds(10)) { !network.wakes.isEmpty }
        model.disconnect()
    }

    /// Reconnecting by itself gives up, and the app comes back from the background to dial once
    /// more: still not a wake. The user asking again is.
    @Test func onlyAskingAgainWakesAfterALostSession() async throws {
        var dropping = fastScenario()
        dropping.disconnect = (.milliseconds(50), .connectionLost(detail: ""))
        var unreachable = fastScenario()
        unreachable.failure = (.reachingHost, .unreachable(host: "test.local", detail: ""))
        let network = SleepingNetwork(isAwake: true)
        var fixture = try Fixture([dropping, unreachable])
        fixture.computer.wakeAddress = mac
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        fixture.network = network.surroundings
        let model = try await fixture.startedModel { if case .failed = $0.phase { true } else { false } }
        network.fallAsleep()
        let backend = fixture.backend
        let attempts = backend.attempts
        model.sceneDidResignActive()
        model.sceneDidEnterBackground()
        model.sceneWillEnterForeground()
        model.sceneDidBecomeActive()
        try await waitUntil { backend.attempts > attempts }
        try await waitUntil { if case .failed = model.phase { true } else { false } }
        #expect(network.wakes.isEmpty)
        model.reconnect()
        try await waitUntil(timeout: .seconds(10)) { !network.wakes.isEmpty }
        model.disconnect()
    }

    private final class Commands: Sendable {
        private let run = Mutex<[String]>([])
        var all: [String] { run.withLock { $0 } }
        func append(_ command: String) { run.withLock { $0.append(command) } }
    }

    private func signedInModel(
        _ fixture: inout Fixture, shell: String, commands: Commands = Commands(), whileAsked: @escaping @MainActor () -> Void = {}
    ) async throws -> SessionModel {
        var server = ScriptedSSHConnector.Server()
        server.password = "demo"
        server.shell = { command in
            commands.append(command)
            #expect(command == MacHardwareAddressQuery.command)
            await whileAsked()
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

    /// It is the address of the Mac at the address the session is with.
    @Test func aComputerMovedWhileItsMacIsAskedDoesNotGetTheAddress() async throws {
        var fixture = try Fixture()
        var moved = fixture.computer
        moved.host = "moved.local"
        let (repository, elsewhere) = (fixture.repository, moved)
        let model = try await signedInModel(&fixture, shell: Self.macOutput) { repository.save(elsewhere, now: Date()) }
        await model.wakeAddressLookup?.value
        #expect(repository.record(id: moved.id)?.configuration == moved)
        model.disconnect()
    }

    @Test func anAddressTheUserSavedIsKept() async throws {
        var fixture = try Fixture()
        let own = HardwareAddress("a8:20:66:01:02:03")!
        fixture.computer.wakeAddress = own
        fixture.repository.save(fixture.computer, now: Date(timeIntervalSince1970: 0))
        let commands = Commands()
        let model = try await signedInModel(&fixture, shell: Self.macOutput, commands: commands)
        // Wherever it decides not to, before or after it is scheduled.
        await model.wakeAddressLookup?.value
        // Not even asked: the address is looked up only for a computer that never had one.
        #expect(commands.all.isEmpty)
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
        #expect(network.wakes.map(\.hosts) == [["192.168.1.40"]])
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

// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

public import Foundation
import Observation
import RemoteDesktopCore
import AppleScreenSharing
import VNCBackend
import TailRemoteBackend
import RemoteDesktopSimulated

/// How the two panes of a session are laid out when a test stands in for the hinge.
public enum FoldOverride: String, Sendable, Hashable {
    /// Laptop pose: remote display above the fold, input deck below.
    case docked
    /// Book pose, partly open: the fold runs vertically and the deck stays overlaid.
    case book
    /// Open and flat on its side, with the column for the camera and the clock at the trailing edge.
    case open
}

/// What the launch arguments ask for.
public struct LaunchOptions: Sendable, Hashable {
    /// `-MiniBookScenario <name>`: run against the simulated back end in the named scenario.
    public var scenarioName: String?
    /// `-MiniBookUITestMode`: no animations, fixed clock, seeded in-memory store, silent audio.
    public var isUITestMode = false
    /// `-MiniBookFoldOverride docked|book|open`.
    public var foldOverride: FoldOverride?
    /// `-MiniBookAutoConnect`: open a session with the first computer at launch (screenshots).
    public var autoConnect = false
    /// `-MiniBookAppearance light|dark`: force the appearance (screenshots; UI tests do not reliably
    /// inherit the simulator's setting).
    public var appearance: Appearance?
    /// `-MiniBookClipboardMode explicit|automatic|off`: the clipboard setting of the simulated environment.
    public var clipboardMode: ClipboardMode?
    /// `-MiniBookExternalMode mirror|externalOnly|dual`: how a monitor attached during a session is used
    /// at first (screenshots of the monitor).
    public var externalDisplayMode: ExternalDisplayMode?
    /// `-MiniBookWindowed`: behave as in a window smaller than the screen (UI tests; nothing can
    /// resize the simulator's window from the command line).
    public var isWindowedOverride = false
    /// `-MiniBookThumbnails <folder>`: a JPEG there named after a seeded computer
    /// ("Studio Mac.jpg") is that computer's thumbnail in the library, in place of the simulated
    /// desktop (pictures of the library for the App Store).
    public var thumbnailFolder: URL?
    /// `-MiniBookHDRScreen`: the session's window is on a screen that shows HDR (UI tests; a
    /// simulator's screen may say it does not).
    public var isHDRScreenOverride = false
    /// `-MiniBookLongDictation`: the scripted sentence takes 20.7 s, so that a test can stop it in time.
    /// Only in UI-test mode.
    public var wantsLongDictation = false
    /// `-MiniBookSharedName`: the first seeded computer has no typed name, and once it is connected another one
    /// calls itself the same, so that questions tell them apart by address (UI tests).
    public var sharesName = false
    /// `-MiniBookPanelsCloseLate`: a keyboard or trackpad that is closed stays on the screen for 12 s, so that a
    /// test can touch it meanwhile. Only with simulated computers.
    public var closesPanelsLate = false
    var panelClosingTime: Duration? { isSimulated && closesPanelsLate ? .seconds(12) : nil }
    /// `-MiniBookDiagnostics`: the remote display's accessibility value carries what tests read
    /// (zoom, display size, input received), also against a real computer, and the Apple back end
    /// prints its trace to the console. Implied by UI-test mode.
    public var reportsDiagnostics: Bool { isUITestMode || wantsDiagnostics }
    private var wantsDiagnostics = false
    /// Whether the computers and their sessions are simulated.
    public var isSimulated: Bool { scenarioName != nil || isUITestMode }

    public enum Appearance: String, Sendable, Hashable {
        case light
        case dark
    }

    public init() {}

    public init(arguments: [String]) {
        var iterator = arguments.makeIterator()
        while let argument = iterator.next() {
            switch argument {
            case "-MiniBookScenario": scenarioName = iterator.next()
            case "-MiniBookUITestMode": isUITestMode = true
            case "-MiniBookFoldOverride": foldOverride = iterator.next().flatMap(FoldOverride.init(rawValue:))
            case "-MiniBookAutoConnect": autoConnect = true
            case "-MiniBookAppearance": appearance = iterator.next().flatMap(Appearance.init(rawValue:))
            case "-MiniBookClipboardMode": clipboardMode = iterator.next().flatMap(ClipboardMode.init(rawValue:))
            case "-MiniBookExternalMode": externalDisplayMode = iterator.next().flatMap(ExternalDisplayMode.init(rawValue:))
            case "-MiniBookWindowed": isWindowedOverride = true
            case "-MiniBookThumbnails": thumbnailFolder = iterator.next().map { URL(fileURLWithPath: $0, isDirectory: true) }
            case "-MiniBookHDRScreen": isHDRScreenOverride = true
            case "-MiniBookLongDictation": wantsLongDictation = true
            case "-MiniBookSharedName": sharesName = true
            case "-MiniBookPanelsCloseLate": closesPanelsLate = true
            case "-MiniBookDiagnostics": wantsDiagnostics = true
            default: break
            }
        }
    }
}

/// Everything the app is wired to. Built once at launch.
@MainActor
public final class AppEnvironment {
    public let options: LaunchOptions
    public let registry: BackendRegistry
    public let transports: any TransportFactory
    public let secrets: any SecretStore
    /// The SSH servers whose host keys the user accepted, for a "Known Hosts" screen.
    public let hostKeys: any KnownHostsStore
    /// The user's SSH keys, for an "SSH Keys" screen and the key picker of a computer's tunnel.
    public let sshKeys: SSHKeyStore
    /// Confirms the device owner before protected passwords and keys are used.
    public let owner: OwnerAuthentication
    public let discovery: any DiscoveryProvider
    public let pasteboard: any LocalPasteboard
    public let clock: any AppClock
    public let defaults: UserDefaults
    public let repository: ComputerRepository
    public let sessions: SessionStore
    public let library: LibraryModel

    /// `hostKeys` and `sshKeys` default to the ones `transports` connects with, and where it has no
    /// SSH, to stores that last as long as the process.
    public init(
        options: LaunchOptions,
        registry: BackendRegistry,
        transports: any TransportFactory,
        secrets: any SecretStore,
        hostKeys: (any KnownHostsStore)? = nil,
        sshKeys: SSHKeyStore? = nil,
        owner: OwnerAuthentication = .simulated,
        discovery: any DiscoveryProvider,
        pasteboard: any LocalPasteboard,
        clock: any AppClock,
        defaults: UserDefaults,
        repository: ComputerRepository,
        network: NetworkSurroundings = .quiet,
        dictation: (any DictationEngine)? = nil,
        appIcons: AppIconStore? = nil
    ) {
        self.options = options
        self.registry = registry
        self.transports = transports
        self.secrets = secrets
        self.hostKeys = hostKeys ?? transports.ssh?.hostKeys ?? InMemoryKnownHostsStore()
        self.sshKeys = sshKeys ?? transports.ssh?.keys ?? SSHKeyStore(secrets: secrets)
        self.owner = owner
        self.discovery = discovery
        self.pasteboard = pasteboard
        self.clock = clock
        self.defaults = defaults
        self.repository = repository
        let library = LibraryModel(repository: repository, secrets: secrets, discovery: discovery, clock: clock, owner: owner, network: network)
        self.library = library
        let ladder = ConnectionLadder(registry: registry, transports: transports)
        repository.accent = { defaults.string(forKey: SessionModel.desktopAccentKey(of: $0)).flatMap { DesktopColor(hex: $0) } }
        repository.onForgotten = { [weak repository] in
            appIcons?.removeAll(of: $0)
            defaults.removeObject(forKey: SessionModel.desktopAccentKey(of: $0))
            defaults.removeObject(forKey: SessionModel.keyOnItsWayKey(of: $0))
            repository?.accentDidChange()
        }
        let isUITestMode = options.isUITestMode
        let recentStreams = RecentStreams()
        let recentSleeps = RecentSleeps()
        let recentDepartures = RecentDepartures()
        let microphone = DictationMicrophone()
        sessions = SessionStore {
            var dependencies = SessionModel.Dependencies(
                ladder: ladder, secrets: secrets, pasteboard: pasteboard, clock: clock, repository: repository, defaults: defaults
            )
            dependencies.owner = owner
            dependencies.network = network
            dependencies.panelClosingTime = options.panelClosingTime
            dependencies.recentStreams = recentStreams
            dependencies.recentSleeps = recentSleeps
            dependencies.recentDepartures = recentDepartures
            dependencies.appIcons = appIcons
            dependencies.nearbyEndpoint = library.nearbyEndpoint(of:)
            dependencies.dictation = dictation
            dependencies.dictationMicrophone = microphone
            dependencies.talliesText = isUITestMode
            if isUITestMode {
                dependencies.mutesAudio = true
                dependencies.bannerDuration = nil
            } else {
                dependencies.downloadsDirectory = { URL.documentsDirectory }
            }
            return dependencies
        }
        library.onEdited = { [weak sessions] in sessions?.showChosenKinds() }
        sessions.onSessionOpened = { [weak library, weak sessions] in
            library?.activeComputerIDs = sessions?.activeComputerIDs ?? []
            if options.scenarioName == "password-field-notice" {
                Task { [weak sessions] in
                    let notice = SessionBanner(kind: .information, title: "Connected", message: "")
                    for await awaits in Observations({ [weak sessions] in sessions?.presented?.isReturnAwaited }) {
                        guard let session = sessions?.presented, let awaits else { return }
                        if awaits { session.show(notice) }
                        else if session.banner?.id == notice.id { session.dismissBanner(); return }
                    }
                }
            }
        }
        sessions.onSessionClosed = { [weak library, weak sessions] in
            library?.activeComputerIDs = sessions?.activeComputerIDs ?? []
            library?.reload()
        }
    }

    /// The environment for a launch: simulated when the arguments name a scenario or ask for UI-test
    /// mode, live otherwise.
    public static func make(arguments: [String], pasteboard: any LocalPasteboard, store: ComputerStore = ComputerStore()) async -> AppEnvironment {
        let options = LaunchOptions(arguments: arguments)
        if options.isSimulated {
            let setup = ScenarioCatalog.setup(named: options.scenarioName ?? ScenarioCatalog.defaultName)
                ?? ScenarioCatalog.setup(named: ScenarioCatalog.defaultName)!
            // The simulated computer shares the real clipboard, so the paste paths can be exercised
            // end to end on a simulator.
            return await simulated(setup, options: options, pasteboard: pasteboard)
        }
        return live(options: options, pasteboard: pasteboard, store: store)
    }

    /// The real thing: saved computers on disk, secrets and SSH keys in the Keychain, known hosts in
    /// Application Support, and the real back ends over a direct network path or an SSH tunnel.
    /// Computers nearby are found with Bonjour. The demo has its own local session.
    public static func live(options: LaunchOptions = LaunchOptions(), pasteboard: any LocalPasteboard, store: ComputerStore) -> AppEnvironment {
        let registry = liveRegistry(printsTrace: options.reportsDiagnostics)
        // A store that cannot be opened must not stop the app from launching; saved computers are
        // unavailable for this run.
        let repository = (try? store.repository()) ?? ComputerRepository(container: try! ComputerRepository.makeContainer(inMemory: true))
        let secrets = KeychainSecretStore()
        let ssh = SSHServices(
            connector: LiveSSHConnector(),
            hostKeys: FileHostKeyStore(fileURL: FileHostKeyStore.defaultFileURL),
            keys: SSHKeyStore(secrets: secrets)
        )
        return AppEnvironment(
            options: options,
            registry: registry,
            transports: LiveTransportFactory(ssh: ssh),
            secrets: secrets,
            owner: .live,
            discovery: BonjourDiscoveryProvider(),
            pasteboard: pasteboard,
            clock: SystemClock(),
            defaults: .standard,
            repository: repository,
            network: .live,
            dictation: SpeechDictation(),
            // They would outlast computers that are gone with this run.
            appIcons: repository.isPersistent ? AppIconStore() : nil
        )
    }

    /// Screen Sharing and VNC are detected. TailRemote and the demo are selected explicitly.
    /// `printsTrace`: the Apple back end prints what it does and what the Mac says, as
    /// `minibookctl --trace` does, for reading from a device's console.
    public static func liveRegistry(printsTrace: Bool = false) -> BackendRegistry {
        var registry = BackendRegistry()
        registry.register(SimulatedBackend(scenario: .demo))
        var apple = AppleScreenSharingBackend()
        if printsTrace { apple.diagnostics = { print("minibook: " + $0) } }
        registry.register(apple)
        registry.register(VNCBackend())
        registry.register(TailRemoteBackend())
        return registry
    }

    /// A self-contained environment on the simulated back end: nothing is read from or written to
    /// disk, the Keychain or the network.
    /// `pasteboard` defaults to an in-memory one.
    public static func simulated(
        _ setup: ScenarioSetup,
        options: LaunchOptions = LaunchOptions(),
        pasteboard: (any LocalPasteboard)? = nil
    ) async -> AppEnvironment {
        var registry = BackendRegistry()
        registry.register(setup.makeBackend())
        registry.fallbackBackendID = SimulatedBackend.backendID
        let suite = "world.sree.minibook.simulated"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        if setup.tailscale != .unknown { defaults.set(true, forKey: NetworkSurroundings.seenKey) }
        if let mode = options.clipboardMode {
            var preferences = SessionPreferences(defaults: defaults)
            preferences.clipboardMode = mode
            preferences.save(to: defaults)
        }
        let secrets = InMemorySecretStore()
        let keys = SSHKeyStore(secrets: secrets, hardware: SimulatedHardwareKeys())
        let clock: any AppClock = options.isUITestMode ? FixedClock() : SystemClock()
        let repository = ComputerRepository(container: try! ComputerRepository.makeContainer(inMemory: true))
        await SeedData.seed(setup, into: repository, secrets: secrets, clock: clock, thumbnails: options.thumbnailFolder, sharesName: options.sharesName)
        var sshServer = ScriptedSSHConnector.Server()
        sshServer.acceptsOnlyKeys = setup.sshNeedsKey
        sshServer.refusals = setup.sshRefusals
        if let desk = setup.hyprland {
            sshServer.shell = { desk.run($0) }
            sshServer.shellWithInput = { desk.run($0, input: $1) }
        }
        if let mac = setup.mac { sshServer.shell = { mac.run($0) } }
        return AppEnvironment(
            options: options,
            registry: registry,
            transports: SimulatedTransportFactory(
                ssh: setup.providesSSH
                    ? SSHServices(connector: ScriptedSSHConnector(sshServer), hostKeys: InMemoryKnownHostsStore(), keys: keys)
                    : nil
            ),
            secrets: secrets,
            sshKeys: keys,
            discovery: SimulatedDiscoveryProvider(computers: setup.discovered, delay: .milliseconds(options.isUITestMode ? 50 : 600), deniesPermission: setup.discoveryDenied),
            pasteboard: pasteboard ?? InMemoryPasteboard(),
            clock: clock,
            defaults: defaults,
            repository: repository,
            network: .simulated(tailscale: setup.tailscale, isAsleep: setup.isAsleep, tailRemoteMac: setup.tailRemoteMac),
            // Simulated sessions hear a scripted sentence, so dictation can be shown and tested
            // without a microphone.
            dictation: scriptedDictation(for: options)
        )
    }

    static func scriptedDictation(for options: LaunchOptions) -> ScriptedDictation {
        options.isUITestMode && options.wantsLongDictation ? .longDemo : .demo
    }

    /// The computer `-MiniBookAutoConnect` opens: the first saved one, else the demo.
    public var autoConnectComputer: ComputerConfiguration {
        library.records.first?.configuration ?? .demo
    }
}

private extension SimulationScenario {
    static var demo: Self {
        var scenario = Self.highPerformance
        scenario.account = nil
        scenario.showsPracticeDesktop = true
        scenario.fileDrags = nil
        scenario.playsTone = false
        scenario.phaseDelay = .milliseconds(40)
        scenario.frameRate = 15
        scenario.recordsInput = false
        scenario.displays[0].pixelSize = PixelSize(width: 1600, height: 1040)
        return scenario
    }
}

extension SessionModel.Dependencies {
    /// A local practice session must never open a connection, request a password, sync a clipboard
    /// or write to the real library. Only the clock, the source of input settings, dictation and what tests
    /// read carry over.
    @MainActor func forPractice() -> Self {
        var registry = BackendRegistry()
        registry.register(SimulatedBackend(scenario: .demo))
        var practice = Self(
            ladder: ConnectionLadder(registry: registry, transports: SimulatedTransportFactory()),
            secrets: InMemorySecretStore(), pasteboard: InMemoryPasteboard(), clock: clock,
            repository: nil, defaults: defaults
        )
        // Dictating into the demo is a way to try it out; what is heard stays on the device.
        practice.dictation = dictation
        practice.dictationMicrophone = dictationMicrophone
        practice.talliesText = talliesText
        return practice
    }
}

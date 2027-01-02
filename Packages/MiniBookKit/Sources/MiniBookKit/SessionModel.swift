// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.
// Modified 2026-12-12. Adapt session controls to the fold and full-screen desktop.

public import CoreGraphics
public import Foundation
import AppleScreenSharing
import Observation
import TailRemoteBackend
public import RemoteDesktopCore
public import RemoteDesktopInteraction
public import RemoteDesktopRender

/// One session with one computer, from the first connection attempt until its screen closes.
///
/// The model keeps a low-frequency, observable picture of the session (phase, layout, features) and
/// turns user intents into calls on it. Frames and the cursor never pass through here: they flow from
/// the session straight into ``renderer`` on background tasks. The model owns the renderer, so a view
/// that is re-created — after a fold, in a new window — only has to attach to it again.
@MainActor
@Observable
public final class SessionModel: Identifiable {
    /// Which surface a touch landed on.
    public enum TouchSurface: Sendable, Hashable {
        /// The remote display itself. Touch or trackpad mode applies.
        case stage
        /// The input deck's trackpad. Always relative.
        case deck
    }

    /// What a session needs from its surroundings.
    public struct Dependencies {
        public var ladder: ConnectionLadder
        public var secrets: any SecretStore
        public var pasteboard: any LocalPasteboard
        public var clock: any AppClock
        public var repository: ComputerRepository?
        public var defaults: UserDefaults
        /// Keeps remote audio silent (tests, screenshots).
        public var mutesAudio = false
        var makeAudioPlayer = { AudioPlayer() }
        /// How long a banner stays up; `nil` keeps it until dismissed.
        public var bannerDuration: Duration? = .seconds(6)
        /// How automatic reconnection paces its attempts, and how many it makes.
        public var reconnection = ReconnectionPolicy()
        /// Where received files are put. The app points this at its Documents folder, which the
        /// Files app shows.
        public var downloadsDirectory: () -> URL = { FileManager.default.temporaryDirectory }
        /// How often the local clipboard's change count is looked at while connected.
        public var clipboardPollInterval: Duration = .seconds(1)
        /// Asks the device owner before protected secrets are used.
        public var owner: OwnerAuthentication = .simulated
        /// What the session asks of the network besides its connection.
        public var network: NetworkSurroundings = .quiet
        /// Shared by the sessions, since a closed one is followed by a new one.
        public var recentStreams = RecentStreams()
        /// Shared likewise.
        public var recentSleeps = RecentSleeps()
        /// Shared likewise.
        public var recentDepartures = RecentDepartures()
        /// Where the icons of a saved Mac's apps are kept; `nil` keeps them only for the session.
        var appIcons: AppIconStore?
        /// Where the computer seems to be on this network, by the name it advertises.
        public var nearbyEndpoint: @MainActor (ComputerConfiguration) -> Endpoint? = { _ in nil }
        /// Recognises speech for live dictation; `nil` where the device cannot.
        public var dictation: (any DictationEngine)?
        /// Shared by the sessions, so that only one listens at a time.
        public var dictationMicrophone = DictationMicrophone()
        /// Whether ``SessionModel/inputTally`` has the text too, as tests want it.
        public var talliesText = false
        /// How long the last words may take to settle after dictation is stopped.
        public var dictationFinishTimeout: Duration = .seconds(3)
        /// How long a secure text field must keep focus on the remote machine before the session
        /// offers to fill it. A Mac reports one for a moment as a field gets focus (some 20 ms), as it
        /// locks (up to 0.85 s) and, on some, right after a viewer connects.
        public var secureInputSettleDelay: Duration = .milliseconds(500)
        /// How much longer a closed panel stays on the screen. Only for UI tests.
        var panelClosingTime: Duration?

        public init(
            ladder: ConnectionLadder,
            secrets: any SecretStore,
            pasteboard: any LocalPasteboard,
            clock: any AppClock,
            repository: ComputerRepository?,
            defaults: UserDefaults
        ) {
            self.ladder = ladder
            self.secrets = secrets
            self.pasteboard = pasteboard
            self.clock = clock
            self.repository = repository
            self.defaults = defaults
        }
    }

    // MARK: Observable snapshot

    public nonisolated let id: UUID
    public private(set) var computer: ComputerConfiguration
    /// The marks a saved computer has earned in this session, and whether it has connected. They hold for
    /// its reconnects even if what is saved goes, as when another window moves or deletes the computer.
    @ObservationIgnored private var heldMarks: Set<SecretKey> = []
    @ObservationIgnored private var hasConnected = false
    /// Asks a Mac for its hardware address.
    @ObservationIgnored private(set) var wakeAddressLookup: Task<Void, Never>?
    @ObservationIgnored private(set) var modelLookup: Task<Void, Never>?
    public private(set) var phase: SessionPhase = .connecting(nil) {
        didSet {
            switch phase {
            case .failed, .ended, .closed: endResuming()
            case .connecting, .connected, .reconnecting: break
            }
            endStalePictureInPicture()
            // It is not to be there again over the next connection.
            if !phase.showsRemoteDisplay { controls.dropMore() }
        }
    }
    public private(set) var info: SessionInfo?
    /// What the computer is, as saved and as the session shows it.
    public private(set) var kind: ComputerKind?
    public private(set) var tailRemoteOffer: String?
    @ObservationIgnored var tailRemoteDisplays: TailRemoteBackend.MacDisplays?
    @ObservationIgnored private var screenSharingComputer: ComputerConfiguration?
    public private(set) var layout: DesktopLayout = .empty
    public private(set) var features = SessionFeatures()
    public private(set) var banner: SessionBanner?
    /// The spoken equivalent of the local practice desktop's checklist.
    public private(set) var demoProgress: String?
    /// The remote machine shows its lock screen or login window.
    public private(set) var isRemoteScreenLocked = false {
        didSet {
            noteLock(isRemoteScreenLocked, isAnswer: false)
            if isRemoteScreenLocked {
                cancelDictation()
                closeEntryIfItsFieldIsGone()
                callOffLoginPasswordQuestion()
            } else if !isLockedAtItsScreen {
                isReturnAwaited = false
            }
        }
    }
    /// A secure text field, such as a password field or the lock screen's, has had focus on the
    /// remote machine for ``Dependencies/secureInputSettleDelay``.
    public private(set) var isRemoteSecureInputActive = false {
        didSet {
            if isRemoteSecureInputActive {
                cancelDictation()
            } else if passwordRequest == nil {
                isReturnAwaited = false
            }
        }
    }
    /// The Mac's screen was locked with this user's session on it, or the Hyprland desktop was, when last asked
    /// over the connection that shows its apps or windows. Unlike ``isRemoteScreenLocked`` it can be out of
    /// date: see ``answerUnlockOffer(_:)``.
    private(set) var isLockedAtItsScreen = false {
        didSet {
            if isLockedAtItsScreen {
                cancelDictation()
                closeEntryIfItsFieldIsGone()
                callOffLoginPasswordQuestion()
            } else if oldValue, !isRemoteScreenLocked {
                isReturnAwaited = false
            }
        }
    }
    @ObservationIgnored private var lockWatch: Task<Void, Never>?
    /// The user whose Hyprland desktop is at its lock screen, when last asked.
    @ObservationIgnored private var lockedUser: String?
    /// Its password was typed there, and it hasn't been unlocked since.
    @ObservationIgnored private var isLockScreenPasswordTyped = false
    /// Where the password is saved that ``unlockOffer`` typed at a lock screen, until it is known what came of it.
    @ObservationIgnored private var unlockPasswordKey: SecretKey?
    @ObservationIgnored private var unlockWatch: Task<Void, Never>?
    /// A Mac's password field may hold something that a password typed now would be added to. Kept across a
    /// reconnection, which doesn't empty it.
    @ObservationIgnored private var mayFieldHoldText = false
    /// When the person last typed or pasted something that no Return has followed, wherever it went.
    @ObservationIgnored private var lastTyped: Double?
    /// Whether the Mac has answered since connecting if it is locked. Until then anything may have gone to its lock screen.
    @ObservationIgnored private var knowsLock = false
    @ObservationIgnored private var stillLockedNotice: UUID?
    /// Unlock worked with a saved password that anyone holding this device can use: the check that could be
    /// required for it. Offered once for each computer. See ``answerOwnerCheckOffer(isAccepted:)``.
    public private(set) var ownerCheckOffer: OwnerCheck?
    @ObservationIgnored private var secureInputSettling: Task<Void, Never>?
    /// When a password field that had kept focus just lost it, unanswered.
    @ObservationIgnored private var secureInputLost: Double?
    /// A password was typed for what the remote machine is asking for now, or the login password is
    /// on its way: ``unlockOffer`` waits for the next time it asks.
    private var isPasswordRequestAnswered = false
    /// It only counts as answered because the Mac gave no clear answer. The offer returns with the next one.
    @ObservationIgnored private var isRequestInDoubt = false
    /// The last that the remote machine said of whether a password field has focus.
    @ObservationIgnored private var lastSecureInput: Bool?
    /// Screen Sharing and SSH can report the same transition at different times.
    @ObservationIgnored private var lastLock = false
    @ObservationIgnored private(set) var secureInputNotices = 0
    /// How often the Mac said something that may mean that somebody unlocked it.
    @ObservationIgnored private var lockedScreenChanges = 0
    /// How many times a computer that is asked all the time gave another answer than that its lock screen asks for
    /// a password.
    @ObservationIgnored private var otherLockAnswers = 0
    /// The one attempt to type the computer's own password that may be under way.
    private var loginPasswordTurn: PasswordTurn?
    private struct PasswordTurn: Equatable {
        let id = UUID()
        enum Source { case unlockOffer, loginPassword, entry }
        let source: Source
    }
    /// What answers the offer, which may be asking the person for the password.
    @ObservationIgnored private var unlockAnswer: Task<Void, Never>?
    var isAnsweringUnlockOffer: Bool { loginPasswordTurn != nil }
    /// The computer's own password is typed as soon as the remote machine takes it, which can be ten seconds if
    /// its displays sleep. Whatever the person does there meanwhile calls it off.
    public private(set) var isWaitingToTypePassword = false
    /// Completed login and lock-screen entries, including a password chosen in the local field.
    public private(set) var loginPasswordsTyped = 0
    /// What the local password field was opened for. `nil` without a request: the person chose where it goes.
    @ObservationIgnored private var entryTarget: PasswordTarget?
    /// When keys go to the desktop again after the person has put the password field away.
    @ObservationIgnored private var keysReturn = 0.0
    /// When the desktop takes clicks again after ``SessionUIState/asksBeforeLoginPassword`` ended by itself.
    @ObservationIgnored private var clicksReturn = 0.0
    /// The mouse buttons that went down before that, and still are.
    @ObservationIgnored private var ignoredButtons: PointerButtons = []
    /// Where the keyboard was when ``SessionUIState/asksBeforeLoginPassword`` began, and when that was.
    @ObservationIgnored private var question: (place: FieldPlace?, start: TimeInterval)?
    /// What a password is meant for, as far as it is known when the person asks for it.
    private struct PasswordTarget {
        /// `nil` where the remote machine tells of no password field: that is for the person to know.
        var reason: UnlockOffer.Reason?
        /// ``lockedScreenChanges`` then: another field may have focus after a change.
        var changes: Int
        /// ``secureInputNotices`` then.
        var notices: Int
        /// The same before the person was asked, if they were.
        var before: FieldPlace?
        /// Where the keyboard was, as far as the Mac can be asked.
        var place: Task<FieldPlace, Never>?
    }
    private struct FieldPlace: Equatable, Sendable {
        /// Either is `nil` without a clear answer.
        var lock: ScreenLock?, app: MacState.App.ID?
        /// The process whose password field was open.
        var field: Int?

        init(_ console: MacConsole.Answer? = nil, app: MacState.App.ID? = nil) {
            (lock, field) = (console?.lock, console?.field)
            // Nor is there one to compare behind another desktop or a lock screen.
            self.app = lock == nil || lock == .unlocked || lock == .field ? app : nil
        }

        func fits(_ lock: ScreenLock?) -> Bool { self.lock == nil || lock == nil || self.lock == lock }

        /// Whether nothing known both times has changed.
        func fits(_ other: FieldPlace?) -> Bool {
            guard let other, fits(other.lock) else { return other == nil }
            return (lock == nil || other.lock == nil || field == other.field) && (app == nil || other.app == nil || app == other.app)
        }

        /// Takes over the lock only.
        func completed(by other: FieldPlace?) -> FieldPlace {
            var place = self
            place.lock = lock ?? other?.lock
            return place
        }

        /// Compares what was known at first with the last answer.
        func isConfirmed(by last: FieldPlace) -> Bool {
            guard last.lock?.isLocked != true else { return false }
            if lock != nil {
                guard last.lock == lock, last.field == field else { return false }
            } else if last.field != nil, app == nil {
                return false
            }
            // The process with the password field identifies the app too.
            return app == last.app || app == nil && field != nil
        }
    }
    /// Only a password delivered for what the remote machine is asking for needs Return.
    public private(set) var isReturnAwaited = false {
        didSet { if !isReturnAwaited { uiState.endPasswordReturn() } }
    }
    /// The check the device owner passes for protected secrets on this device; nil without one.
    private var ownerCheck: OwnerCheck?
    /// The remote screen has been black for a while, most likely asleep. ``wakeRemoteScreen()`` wakes it.
    public private(set) var isRemoteScreenAsleep = false
    @ObservationIgnored private var sleepingScreen = SleepingScreen()
    public private(set) var isAudioMuted: Bool
    /// High Dynamic Range: High Performance displays are HDR where the screen showing them can
    /// show it. On unless the user turned it off; kept across sessions.
    public private(set) var isHDREnabled: Bool
    /// The screen the session's window is on can show HDR.
    public private(set) var windowScreenShowsHDR = false
    /// The window's screen has said whether it can show HDR at all.
    @ObservationIgnored private var isWindowScreenKnown = false
    @ObservationIgnored private var screenFPS = 60
    @ObservationIgnored private var tailRemoteRetry: TailRemoteBackend?
    @ObservationIgnored private var allowsHEVC = true
    @ObservationIgnored private var streamUpdate: Task<Void, Never>?
    @ObservationIgnored private var appliedQuality: QualityPreset = .adaptive
    public private(set) var quality: QualityPreset
    /// The furthest step (``ConnectionPhase/order``) the current attempt has reached; -1 before any.
    public private(set) var connectionProgress = -1
    /// The attached monitor, while there is one and the app has a scene for it.
    public private(set) var externalScreen: ExternalScreen?
    /// How the attached monitor is used. Always `.mirror` without one.
    public private(set) var externalDisplayMode: ExternalDisplayMode = .mirror
    /// True once the shown display has produced a frame in the current connection.
    public private(set) var hasFirstFrame = false
    /// A picture retained across reconnect or manual display selection cannot take input.
    public var isShowingEarlierPicture: Bool {
        isDevicePictureEarlier || externalDisplayMode == .externalOnly && isMonitorPictureEarlier
    }
    private var isDevicePictureEarlier = false
    /// The same of an attached monitor, whose picture arrives on its own.
    private var isMonitorPictureEarlier = false
    @ObservationIgnored private var devicePicture: Task<Void, Never>?
    @ObservationIgnored private var monitorPicture: Task<Void, Never>?
    /// A dropped connection is coming back, until there is a new picture to use.
    public var isRecovering: Bool {
        guard !isResuming else { return false }
        if case .reconnecting = phase { return true }
        return phase == .connected && isAwaitingPicture && isShowingEarlierPicture
    }
    /// A monitor selected after the first usable picture still blocks input until it catches up,
    /// but does not start recovery all over again.
    private var isAwaitingPicture = false
    /// How the connection the person last asked for turned out, until it has been played. Reconnecting by
    /// itself sets nothing.
    public private(set) var connectionFeedback: ConnectionFeedback?
    @ObservationIgnored private var owesConnectionFeedback = false
    /// The connection was given up while the app was away and is being picked up again, with nothing
    /// wrong so far: the last picture stays clear, with no notice of a lost connection over it.
    public private(set) var isResuming = false
    /// Picture in Picture can show this session, as the system last said.
    public private(set) var isPictureInPictureAvailable = false
    /// The session's picture is in a Picture in Picture window.
    public private(set) var isPictureInPictureActive = false
    /// The person paused the Picture in Picture window.
    public private(set) var isPictureInPicturePaused = false
    /// Set when the user picks "Edit Computer" from a failure; the library opens the editor.
    public private(set) var wantsEditor = false
    /// Tailscale on this device, as of the last connection attempt or return to the app.
    public private(set) var tailscaleStatus = TailscaleStatus.unknown

    public let uiState: SessionUIState
    public let prompts: PromptBroker
    public let transfers = TransferQueue()
    public let clipboard: ClipboardBridge
    /// Access to the remote machine's files: built into the session, or over SSH.
    public let files: FileAccessModel
    public let fileDrags: FileDragModel
    /// The windows of a Hyprland desktop, while there is SSH to see them with.
    public let desk: HyprlandDesk
    /// The apps running on a Mac, while there is SSH to see them with.
    public let macDesk: MacDesk
    private var desks: [any Desk] { [desk, macDesk] }
    /// The one that gets the connection, if there is one to see this computer's desktop with.
    private var shownDesk: any Desk { showsAppsPage ? macDesk : desk }
    /// The remote folder being looked at, while file access is ready. Kept here so that closing and
    /// reopening the Files sheet returns to the same place.
    public private(set) var fileBrowser: RemoteFileBrowserModel?

    // MARK: Not observed

    /// Draws the shown display. Views host its layer; nothing else talks to it.
    @ObservationIgnored public let renderer = DisplayRenderer()
    /// The shown display again, for Picture in Picture.
    @ObservationIgnored public let pictureInPictureFeed = PictureInPictureFeed()
    /// Pastes bringing this device's clipboard over, oldest first. They go one at a time.
    @ObservationIgnored private var pastesOnTheirWay: [PasteOnItsWay] = []
    @ObservationIgnored private var pasteSender: Task<Void, Never>?
    /// The last meaningful action during synchronous delivery, independent of the local text cursor.
    private enum PasteDelivery {
        case input
        case password
    }
    @ObservationIgnored private var pasteDelivery: PasteDelivery?
    private var deliveringPaste: Bool { pasteDelivery != nil }
    private var isPasteOnItsWay: Bool { !deliveringPaste && !pastesOnTheirWay.isEmpty }
    /// The session runs on a rung that does not speak the computer's own protocol
    /// (``ConnectionLadder/Outcome/usesOwnProtocol``).
    @ObservationIgnored private var isOnFallbackRung = false
    /// Draws the display shown on an attached monitor (External Only, Both Displays). Like
    /// ``renderer`` it belongs to the model, so the monitor's scene only attaches its layer.
    @ObservationIgnored public let externalRenderer = DisplayRenderer()
    /// The display ``externalRenderer`` is consuming frames of.
    @ObservationIgnored private var externalShownDisplay: DisplayID?
    /// System mirroring stops the subscription but leaves its last picture in the renderer.
    @ObservationIgnored private var stoppedMonitorDisplay: DisplayID?
    /// The monitor shows the device's picture while mirroring (where the system cannot mirror).
    @ObservationIgnored private var externalMirrorsPicture = false
    /// The user's input mode, kept while External Only forces trackpad mode.
    @ObservationIgnored private var inputModeBeforeExternal: InputMode?
    /// The mode a newly attached monitor should get as soon as the session allows it (Both
    /// Displays needs the layout, which a connecting session does not have yet).
    @ObservationIgnored private var pendingExternalMode: ExternalDisplayMode?
    /// Where ``externalRenderer`` puts the display, in the monitor's points. For tests.
    @ObservationIgnored public private(set) var externalContentFrame: ViewRect?
    @ObservationIgnored private let audio: AudioPlayer
    @ObservationIgnored private let dependencies: Dependencies
    @ObservationIgnored private let translator = KeyTranslator()
    @ObservationIgnored private var session: (any RemoteSession)?
    /// The last suspend or resume on its way to a session. Each waits for the one before: they run
    /// off the main actor, and two started back to back could otherwise reach the session in either
    /// order, leaving it suspended in the foreground.
    @ObservationIgnored private var suspension: Task<Void, Never>?
    /// The SSH connection carrying a tunnelled session; closed after the session it carries.
    @ObservationIgnored private var tunnel: (any SSHSessionHandle)?
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    @ObservationIgnored private var sessionTasks: [Task<Void, Never>] = []
    /// Events collected from ``session`` and not handled yet.
    @ObservationIgnored private(set) var arrivedEvents: ArrivedEvents?
    /// For tests: collected events wait until something handles them.
    @ObservationIgnored var leavesEventsWaiting = false
    @ObservationIgnored private var bannerTask: Task<Void, Never>?
    /// A notice that only informs, while one that comes first is up, and until when it is still news.
    @ObservationIgnored private var waitingBanner: (banner: SessionBanner, until: Double)?
    @ObservationIgnored private var isBannerHeld = false
    @ObservationIgnored private var announcedBanner: UUID?
    @ObservationIgnored private var waitingForTextNotice: UUID?
    @ObservationIgnored private var timerTask: Task<Void, Never>?
    @ObservationIgnored private var sizerTask: Task<Void, Never>?
    /// The latest pending request. It passes the displays actually applied to the next queued request.
    @ObservationIgnored private var displayRequestTask: Task<[VirtualDisplayRequest]?, Never>?
    /// The first display of the newest request, until the back end has answered that request.
    @ObservationIgnored private var displayOnItsWay: VirtualDisplayRequest?
    /// The first display of the last request the computer answered, whatever size it made of it.
    @ObservationIgnored private var answeredDisplay: VirtualDisplayRequest?
    @ObservationIgnored public private(set) var displayRequestSerial = 0
    /// What the connection's options asked of displays the back end makes by itself.
    @ObservationIgnored private var wantsHDRAtConnect = false
    /// Bumped for every connection attempt so late callbacks from an old one are ignored.
    @ObservationIgnored private var attempt = 0 {
        didSet {
            discardPastes()
            leaveTextField()
        }
    }
    @ObservationIgnored private var touchInterpreter = TouchInterpreter()
    /// Touch mode, when the remote machine takes fingers as they are: it stands in for
    /// `touchInterpreter`.
    @ObservationIgnored private var directTouch: DirectTouchInterpreter?
    @ObservationIgnored private var stagedControls: (
        toolbar: [ToolbarPose: ToolbarPlace],
        panel: StagePanel
    )?
    /// The desktop on its way to make room: where it ends, and what was last shown of the way.
    @ObservationIgnored private var stageMove: (end: ViewportModel, shown: ViewportModel, pointer: PixelPoint)?
    @ObservationIgnored var stageTrackpad = TrackpadInterpreter(zoomAnchor: .touchCentroid)
    @ObservationIgnored var deckTrackpad = TrackpadInterpreter(zoomAnchor: .pointer)
    /// Which of the deck's touches type and which are the trackpad's while the Mac keyboard is up.
    @ObservationIgnored private var deckTouches = DeckTouchRecognizer()
    @ObservationIgnored private var panelClosing: Task<Void, Never>?
    @ObservationIgnored private var heldButtons: PointerButtons = [] {
        didSet { if heldButtons.isEmpty { uiState.pointerDragEnded() } }
    }
    /// The input settings read when the session opened (scroll direction, pointer speed).
    @ObservationIgnored private var inputPreferences: SessionPreferences
    /// Demo controls stay in this session. Only a real session can read or change the remembered layout.
    var savedDefaults: UserDefaults? { computer.isDemo ? nil : dependencies.defaults }
    /// Mouse, trackpad and Pencil: an absolute pointer with its own set of held buttons.
    @ObservationIgnored private var pointerInterpreter = PointerInterpreter()
    /// Every key currently held, on screen or on a hardware keyboard.
    private var keyboard = KeyboardState()
    /// Repeats the held key; ends by itself once that key is up.
    @ObservationIgnored private var keyRepeat: Task<Void, Never>?
    @ObservationIgnored private var activeShortcut: ActiveShortcut?
    @ObservationIgnored private var sizer: VirtualDisplaySizer?
    /// Captured once for both pages. The keyboard can come and go, and a Mac can finish loading its apps in the meantime.
    private struct TrackpadFit {
        let reaches: KeyboardReaches
        let keyboards: [LargeScreen: KeyboardChoice]
        let hasAppRow: Bool
        let content: SessionLayout.Screen.PadContent
        let fullScreen: Bool
    }
    private var trackpadFit: TrackpadFit?
    private var fittedPanelWidth: Double?
    @ObservationIgnored private var fittedPane: ViewSize?
    @ObservationIgnored private var alternatePanes: [ViewSize] = []
    /// The pane that the current display was sized for, until the computer answers a resize.
    @ObservationIgnored private var displayedPane: ViewSize?
    /// A toolbar can temporarily clamp a panned edge while the old display is still showing.
    @ObservationIgnored private var resizeAnchor: (point: PixelPoint, shown: ViewportModel)?
    /// The opening display, replaced only after a successful resize.
    @ObservationIgnored private var requestedDisplay: VirtualDisplaySizer.Proposal?
    /// Which virtual displays were last asked for in HDR, in order.
    @ObservationIgnored private var requestedHDR: [Bool] = []
    /// The mode the user chose from a failure ("Connect in Standard Mode"), for that attempt and the
    /// session it opens. What is saved stays, and trying again goes back to it.
    @ObservationIgnored private var modeOverride: ComputerConfiguration.Mode?
    /// The user agreed to one attempt without the SSH tunnel. It lasts for that attempt and the session it
    /// opens; the next attempt, whoever begins it, goes through the tunnel.
    @ObservationIgnored private var skipsTunnel = false
    /// The mode the automatic reconnects use after High Performance lost too much data. It lasts
    /// until a connection is up again (or the user retries): the next network may be fine.
    @ObservationIgnored private var demotion: ComputerConfiguration.Mode?
    /// The user agreed, for this session, to connect although the computer cannot prove its
    /// identity as it did before (``RecoveryAction/connectWithoutVerifying``).
    @ObservationIgnored private var allowsUnverifiedIdentity = false
    /// The address this session was reached at; `nil` before the first connection.
    @ObservationIgnored private(set) var route: ConnectionRoute?
    /// Waits, on the failure screen, for a change of network to try again after.
    @ObservationIgnored private var networkWatch: Task<Void, Never>?
    /// Changes of network since the current attempt began: one that came too late for the attempt
    /// is still news once it has failed.
    @ObservationIgnored private var networkChanges: AsyncStream<Void>?
    /// Attempts begun by changes of network since the user last did something about the failure.
    @ObservationIgnored private var networkRetries = 0
    /// Whether connecting may wake the computer first. Not once its session was lost or put away
    /// while the app was in the background, until the user asks to connect again: a Mac that
    /// stopped answering meanwhile may have been put to sleep on purpose.
    @ObservationIgnored private var mayWake = true
    /// How often the user has asked to connect again.
    @ObservationIgnored private var timesAsked = 0
    /// ``sleepMac()`` has not come to an end yet.
    @ObservationIgnored private var isSleepOnItsWay = false
    /// The user has asked for the Mac since ``sleepMac()``, with the session still there.
    @ObservationIgnored private var isWantedAfterSleep = false
    /// The app is in the background: nothing is drawn.
    @ObservationIgnored public private(set) var isInBackground = false
    /// Nobody can see the session: the app is in the background without Picture in Picture (or it is
    /// paused, or the device locked). The session is suspended, and nothing dials.
    @ObservationIgnored public private(set) var isDormant = false
    @ObservationIgnored private var isDeviceLocked = false
    /// Ends ``isResuming`` when picking the connection up again takes long.
    @ObservationIgnored private var resumingTask: Task<Void, Never>?
    /// The app is active (not behind Control Center, the app switcher or the lock screen).
    @ObservationIgnored private var isActive = true
    /// The pane changed while the app was not active; it is looked at again on return.
    @ObservationIgnored private var paneChangedWhileInactive = false
    /// The screen the session's window was last reported on.
    @ObservationIgnored private var windowScreen: ObjectIdentifier?
    /// When the session's window last moved to another screen, by the injected clock.
    @ObservationIgnored private var windowMovedAt: Double?
    /// A reconnect waiting for the app to return to the foreground: the attempts used so far.
    @ObservationIgnored private var heldReconnect: Int? {
        didSet { endStalePictureInPicture() }
    }
    /// Until this uptime, just back from the background, a dropped connection is dialled again at
    /// once, without counting the attempt (once).
    @ObservationIgnored private var foregroundRedialUntil: Double?
    /// Shown once the next connection is up: why an automatic reconnect chose a lesser mode.
    @ObservationIgnored private var bannerAfterReconnect: SessionBanner?
    /// A running tally of what has been sent, for accessibility and tests.
    @ObservationIgnored public private(set) var inputTally = InputTally()
    /// Goes up with everything the person does on the remote machine, also what still waits for a paste.
    @ObservationIgnored public private(set) var inputRevision = 0
    /// Before each of those, for text that still waits on this device and has to go first.
    @ObservationIgnored public var takeMarkedText: (() -> String?)?
    /// The panel shown before folding like a laptop; it comes back on unfolding, whatever the lower
    /// pane held meanwhile.
    @ObservationIgnored private var inputPanelBeforeDocking: InputPanel?
    /// What the keyboard control brings back when pressed with nothing showing: the last panel shown
    /// in this session, or the one chosen in Settings.
    @ObservationIgnored private var lastShownPanel: InputPanel

    /// The visible panel, or the one the hardware keyboard shortcut would restore.
    public var panelForKeyboardControl: InputPanel {
        uiState.inputPanel == .hidden ? lastShownPanel : uiState.inputPanel
    }

    /// The display the person last chose for this computer, kept between sessions. `nil` until they
    /// choose one: the first display (the main one) is shown.
    private var chosenDisplay: DisplayID? {
        get {
            let raw = savedDefaults?.object(forKey: chosenDisplayKey) as? NSNumber
            return raw.map { DisplayID($0.uint32Value) }
        }
        set {
            if let newValue {
                savedDefaults?.set(NSNumber(value: newValue.rawValue), forKey: chosenDisplayKey)
            } else {
                savedDefaults?.removeObject(forKey: chosenDisplayKey)
            }
        }
    }

    private var chosenDisplayKey: String { "session.display.\(computer.id.uuidString)" }
    /// Once per accepted laptop key, never for trackpad gestures or synthetic repeats.
    @ObservationIgnored public var onDeckKey: ((KeyCode) -> Void)?
    /// Plays haptics for gesture milestones; set by the platform layer.
    @ObservationIgnored public var onFeedback: ((InteractionEffect.Feedback) -> Void)?
    /// Starts (`true`) or ends (`false`) Picture in Picture; set by the platform layer.
    @ObservationIgnored public var onPictureInPictureRequest: ((Bool) -> Void)?
    /// Called when ``isDormant`` changes: what keeps the app running ends soon, or does not.
    @ObservationIgnored var onDormancyChanged: (() -> Void)?
    /// Called once when the session reaches ``SessionPhase/closed``.
    @ObservationIgnored var onClose: ((SessionModel) -> Void)?

    /// `kind` is what the computer was seen to be, for one that is not saved. The demo is a Mac.
    public init(computer saved: ComputerConfiguration, kind: ComputerKind? = nil, advertisedName: String? = nil, dependencies: Dependencies) {
        id = UUID()
        self.dependencies = dependencies
        self.advertisedName = advertisedName
        let learned = dependencies.repository?.learnedName(of: saved) ?? advertisedName
        let name = dependencies.repository?.shownName(of: saved, learned: learned) ?? saved.name(learned: learned)
        title = name
        ownName = learned
        isNameGiven = dependencies.repository?.isNameGiven(by: saved) ?? false
        var computer = saved.connection
        if computer.backendID != saved.backendID {
            screenSharingComputer = saved
            computer.name = name
        }
        self.computer = computer
        self.kind = dependencies.repository?.record(id: computer.id)?.kind ?? kind ?? (computer.isDemo ? .mac : nil)
        audio = dependencies.makeAudioPlayer()
        switch computer.quality {
        case .dataSaver: quality = .dataSaver
        case .full: quality = .full
        case .adaptive: quality = .adaptive
        }
        let settings = SessionPreferences(defaults: dependencies.defaults)
        let preferences = computer.isDemo ? settings.practice : settings
        isAudioMuted = dependencies.mutesAudio || preferences.isAudioMuted
        isHDREnabled = preferences.isHDREnabled
        uiState = SessionUIState(preferences: preferences)
        if computer.observeOnly { uiState.inputPanel = .hidden }
        lastShownPanel = preferences.inputPanel == .hidden ? preferences.defaultInputPanel : preferences.inputPanel
        inputPreferences = preferences
        fittedPanelWidth = preferences.sidePanelWidth
        let gestures = preferences.gestureConfiguration
        touchInterpreter = TouchInterpreter(configuration: gestures)
        stageTrackpad = TrackpadInterpreter(configuration: gestures, zoomAnchor: .touchCentroid)
        // A trackpad of its own works like a Mac's: pinch, rotate and the other gestures go to the
        // remote app instead of zooming this device's view.
        var padGestures = gestures
        padGestures.forwardsGestures = true
        deckTrackpad = TrackpadInterpreter(configuration: padGestures, zoomAnchor: .pointer)
        pointerInterpreter = PointerInterpreter(configuration: gestures)
        prompts = PromptBroker(computer: saved, secrets: dependencies.secrets, access: dependencies.owner.makeAccess())
        prompts.computer = computer
        ownerCheck = dependencies.owner.availableCheck
        clipboard = ClipboardBridge(
            mode: preferences.clipboardMode,
            pasteboard: dependencies.pasteboard,
            clock: dependencies.clock,
            pollInterval: dependencies.clipboardPollInterval
        )
        files = FileAccessModel(ssh: dependencies.ladder.ssh, broker: prompts)
        fileDrags = FileDragModel(transfers: transfers)
        desk = HyprlandDesk(clock: dependencies.clock)
        macDesk = MacDesk(clock: dependencies.clock)
        fileDrags.host = self
        foldsToWorkspaceMap = savedDefaults?.bool(forKey: workspaceMapKey) ?? false
        if let chosen = savedDefaults?.object(forKey: usesWorkspaceMapKey) as? Bool {
            uiState.isWorkspaceMapChosen = chosen
        } else if foldsToWorkspaceMap {
            // Keep the old map choice when a later fold switches to the keyboard.
            uiState.isWorkspaceMapChosen = true
            savedDefaults?.set(true, forKey: usesWorkspaceMapKey)
        }
        audio.isMuted = isAudioMuted
        renderer.setFrameTap { [pictureInPictureFeed] in pictureInPictureFeed.submit($0) }
        files.onTransferChanged = { [weak self] transfer in
            guard let self else { return }
            self.transfers.setTransfer(transfer)
            self.fileBrowser = transfer.flatMap { $0.canBrowse ? RemoteFileBrowserModel(transfer: $0) : nil }
        }
        files.onShellChanged = { [weak self] shell in
            self?.connectDesk()
            self?.keyCheck?.cancel()
            self?.keyCheck = nil
            guard let self, let shell else { return }
            self.sshAnswered(over: shell)
            self.learnWakeAddress(over: shell)
            self.learnModel(over: shell)
        }
        for desk in desks {
            desk.onConnectionLost = { [weak self] loss, worked in self?.windowConnectionLost(loss, worked: worked) }
            desk.onAccent = { [weak self] in self?.desktopAccent = $0 }
        }
        desktopAccent = savedDefaults?.string(forKey: Self.desktopAccentKey(of: computer.id)).flatMap { DesktopColor(hex: $0) }
        macDesk.savedIcons = { [weak self] in self?.savedIcons }
        macDesk.pressArrow = { [weak self] in _ = self?.send($0.shortcut) }
        desk.beforeWindowChange = { [weak self] in self?.canChangeWindows() == true }
        macDesk.beforeWindowChange = desk.beforeWindowChange
        macDesk.onQuitTargetChange = { [weak self] in self?.cancelQuit() }
        macDesk.onFocusChange = { [weak self] in
            self?.uiState.endPasswordReturn()
            self?.cancelQuit()
        }
        fileDrags.onDrag = { [weak uiState] in uiState?.endPasswordReturn() }
        macDesk.areKeysHeldUp = { [weak self] in self?.isPasteOnItsWay ?? false }
        macDesk.onNoWay = { [weak self] in self?.explainSteps() }
        macDesk.onNotReached = { [weak self] in
            self?.show(SessionBanner(
                kind: .information, title: String(localized: "Couldn’t Go to That Space", bundle: #bundle),
                message: String(localized: "The Mac was busy or didn’t answer in time. Try again.", bundle: #bundle), needsAttention: true
            ))
        }
        wantsWindows = savedDefaults?.bool(forKey: wantsWindowsKey) ?? false
        updateTrackpadFit(for: uiState.inputPanel)
        for desktop in DesktopKind.allCases {
            uiState.pinned[desktop] = savedDefaults.flatMap { PinnedCommands(savedFor: desktop, in: $0) }
            uiState.keptButtonIDs[desktop] = savedDefaults?.string(forKey: ToolbarButton.preferenceKey(desktop))
        }
        transfers.destinationDirectory = dependencies.downloadsDirectory
        prompts.session = self
        prompts.isComputerSaved = computer.isDemo || dependencies.repository?.record(id: computer.id) != nil
        prompts.onPending = { [weak self] in
            self?.uiState.endPasswordReturn()
            // A question takes the screen; words must not go on reaching the computer behind it.
            self?.cancelDictation()
            // Once the broker has finished putting the question.
            Task { @MainActor in
                guard let self, self.isInBackground, self.prompts.pending != nil else { return }
                self.holdReconnect()
            }
        }
        prompts.onRememberUsername = { [weak self] username in
            guard let self, !self.computer.isDemo, let repository = self.dependencies.repository else { return }
            if !username.isEmpty { self.computer.username = username }
            if var saved = repository.record(id: self.computer.id)?.configuration {
                guard !username.isEmpty else { return }
                saved.username = username
                repository.save(saved, now: self.dependencies.clock.now)
            } else {
                repository.save(self.computer, now: self.dependencies.clock.now)
                repository.setKind(self.kind, id: self.computer.id)
                if let name = self.advertisedName { repository.learnName(name, id: self.computer.id) }
                self.prompts.isComputerSaved = true
            }
        }
        prompts.protectionForRemembering = { [weak self] key in
            guard let self else { return nil }
            if let saved = self.dependencies.repository?.record(id: self.computer.id)?.configuration {
                // Another window may have changed the address the password is for.
                return saved.passwordKeys.contains(key) ? saved.passwordProtection : nil
            }
            // One that was saved and isn't now was deleted in another window.
            return self.prompts.isComputerSaved ? nil : self.computer.passwordProtection
        }
        prompts.usernameNow = { [weak self] key in
            guard let self else { return nil }
            return self.dependencies.repository?.record(id: self.computer.id)?.configuration.username(for: key)
        }
        prompts.ownerIsRequiredNow = { [weak self] in
            guard let self else { return true }
            guard !self.computer.isDemo else { return false }
            if let saved = self.dependencies.repository?.record(id: self.computer.id)?.configuration {
                return saved.passwordProtection.requiresUserPresence
            }
            // One that was saved and can't be found now. Without a passcode, which can be set at any
            // time, there is nobody to ask.
            return self.prompts.isComputerSaved && self.dependencies.owner.availableCheck != nil
        }
    }

    // MARK: Derived

    /// What to call the computer. It changes only as a session learns the computer's own name.
    public private(set) var title: String
    /// What questions about its passwords and keys call it, next to the computers saved now: another one may have
    /// started or stopped using the name since ``title`` was set.
    public var asked: AskedComputer {
        let computer = screenSharingComputer ?? self.computer
        // An empty name is none. Without one the repository would look for a newer name than the title's.
        let shown = dependencies.repository?.shownName(of: computer, learned: ownName ?? "") ?? computer.name(learned: ownName)
        return computer.asked(as: shown, isNameGiven: isNameGiven)
    }
    /// The name learned for it, which ``title`` was made from.
    private var ownName: String?
    /// The computer gave its name in a connection, now or before, rather than being seen under it nearby.
    private var isNameGiven: Bool

    /// What a computer that isn't saved was seen under nearby.
    private let advertisedName: String?

    private func learnName(from outcome: ConnectionLadder.Outcome) -> String? {
        // A VNC server's desktop name is not the name the computer advertises nearby. TailRemote gives
        // only its address.
        guard ![BackendID.vnc, BackendID.tailRemote].contains(outcome.step.backendID),
              let name = ComputerName.cleaned(outcome.session.info.remoteName) else { return nil }
        title = dependencies.repository?.shownName(of: computer, learned: name) ?? computer.name(learned: name)
        (ownName, isNameGiven) = (name, true)
        return name
    }

    /// What to show the computer as. What the session offers goes by ``kind`` instead.
    public var shownKind: ComputerKind? { computer.chosenKind ?? kind }
    /// What it is, or until that is known, what the person says. For words about the computer itself.
    public var likelyKind: ComputerKind? { kind ?? computer.chosenKind }

    /// Takes up how the person wants the computer shown, its color too, as another window has saved it.
    func showChosenKind() {
        guard let saved = dependencies.repository?.record(id: computer.id)?.configuration,
              saved.chosenKind != computer.chosenKind || saved.chosenColor != computer.chosenColor
        else { return }
        computer.chosenKind = saved.chosenKind
        computer.chosenColor = saved.chosenColor
    }

    /// The computer as it is saved now, for what the session has learned about it: another window may
    /// have edited it since the session took ``computer``. `nil` when it isn't saved, or no longer has
    /// the address the session uses, as another may be another machine.
    private var savedComputer: ComputerConfiguration? {
        guard let saved = dependencies.repository?.record(id: computer.id)?.configuration,
              saved.passwordKeys.contains(.remoteDesktopPassword(for: computer))
        else { return nil }
        return saved
    }

    /// The display being shown, if the layout has it.
    public var selectedDisplay: RemoteDisplay? {
        uiState.selectedDisplay.flatMap { layout[$0] } ?? layout.primaryDisplay
    }

    /// The display the pointer is on: the shown one, or the one on the monitor once a trackpad has
    /// taken the pointer across to it.
    public var pointerDisplay: RemoteDisplay? {
        if let id = uiState.pointerDisplay, isOnMonitor(id), let display = layout[id] { return display }
        return selectedDisplay
    }

    /// Whether the display is on the monitor beside the device's own (Both Displays), for the pointer to be
    /// on: not until the monitor has a picture of this connection.
    private func isOnMonitor(_ id: DisplayID) -> Bool {
        externalDisplayMode == .dual && externalShownDisplay == id && id != selectedDisplay?.id && !isMonitorPictureEarlier
    }

    /// One line for the title menu: "High Performance", "Standard · SSH tunnel".
    public var statusLine: String {
        switch phase {
        case .connecting(let step): return step?.title ?? String(localized: "Connecting…", bundle: #bundle)
        case .reconnecting:
            return isResuming ? String(localized: "Resuming…", bundle: #bundle) : String(localized: "Reconnecting…", bundle: #bundle)
        case .failed: return String(localized: "Not Connected", bundle: #bundle)
        case .ended, .closed: return String(localized: "Disconnected", bundle: #bundle)
        case .connected:
            if computer.isDemo { return String(localized: "On this device", bundle: #bundle) }
            guard let info else { return String(localized: "Connected", bundle: #bundle) }
            var parts = [info.backendID == BackendID.tailRemote ? "TailRemote" : info.mode.title]
            // Apple's Standard mode and plain VNC look alike; say which one this is.
            if info.backendID == BackendID.vnc { parts.append("VNC") }
            if info.isTunnelled { parts.append(String(localized: "SSH Tunnel", bundle: #bundle)) }
            if !isSessionEncrypted { parts.append(String(localized: "Not Secure", bundle: #bundle)) }
            return parts.joined(separator: " · ")
        }
    }

    /// What to say aloud when it changes. The steps of connecting stay quiet, but for one that waits for
    /// somebody.
    public var spokenStatus: String? {
        switch phase {
        case .connecting(.waitingForRemoteUser?): ConnectionPhase.waitingForRemoteUser.title
        case .connecting: String(localized: "Connecting…", bundle: #bundle)
        case .reconnecting: statusLine
        // Not connected as far as anyone can tell until the picture is new.
        case .connected where isResuming: String(localized: "Resuming…", bundle: #bundle)
        case .connected where isRecovering: String(localized: "Reconnecting…", bundle: #bundle)
        case .connected: demoProgress ?? String(localized: "Connected", bundle: #bundle)
        case .failed(let failure): failure.title
        case .ended(let reason): reason.title
        case .closed: nil
        }
    }

    /// Readings about the stream while connected, where the back end gives them.
    public var statisticsSource: (any SessionStatisticsSource)? {
        phase == .connected ? session?.capabilities.statistics.value : nil
    }

    /// True while the shown display is being resized or re-arranged; its last frame stays valid.
    public var isDisplayReconfiguring: Bool {
        phase == .connected && selectedDisplay?.state == .reconfiguring
    }

    /// Input waits for the current connection and selected display.
    public var acceptsInput: Bool { phase == .connected && offersInput && !isShowingEarlierPicture }

    /// Not only watching. The toolbar's input controls stay in place, dimmed, while a dropped
    /// connection comes back.
    public var offersInput: Bool { !computer.observeOnly }

    /// What the input deck draws over the stage now: ``SessionUIState/deckSurface`` while the
    /// session is live. Once it has ended, or until a dropped one has a new picture, the card that says
    /// so and its buttons sit in the middle of the stage, where the deck would cover them. (Folded like
    /// a laptop the deck has a pane of its own and draws ``SessionUIState/deckSurface`` throughout.)
    public var shownDeckSurface: DeckSurface? {
        (phase == .connected && !isRecovering) || isResuming ? uiState.deckSurface : nil
    }

    // MARK: Connection life cycle

    /// Starts connecting. Called once by the session store when the session is opened.
    public func start() {
        guard connectTask == nil, session == nil, tailRemoteOffer == nil else { return }
        owesConnectionFeedback = true
        let network = dependencies.network
        guard let kind, let candidate = computer.tailRemoteCandidate(for: kind),
              let saved = savedComputer, saved.addresses == computer.addresses, saved.tailRemoteCandidate(for: kind) == candidate,
              saved.prefersTailRemote != false, network.hasTailscaleAddress() else {
            return beginConnecting(reconnectAttempt: nil)
        }
        let control = !computer.observeOnly
        if saved.prefersTailRemote == nil, let repository = dependencies.repository {
            let id = saved.id
            if let offer = repository.tailRemoteOffers[id],
               offer.isMac == kind.isMac, offer.control == control {
                tailRemoteOffer = candidate
                return
            }
            // Discovery is optional. Even an unreachable host must not delay waking or connecting.
            Task { [weak repository] in
                guard let result = await network.checkTailRemote(candidate, control: control),
                      result.kind?.isMac == kind.isMac, let repository,
                      let current = repository.record(id: id)?.configuration,
                      current.addresses == saved.addresses, current.tailRemoteCandidate == candidate, current.prefersTailRemote == nil,
                      current.observeOnly == !control else { return }
                repository.tailRemoteOffers[id] = .init(isMac: kind.isMac, control: control)
            }
            return beginConnecting(reconnectAttempt: nil)
        }
        connectTask = Task { [weak self] in
            let result = await network.checkTailRemote(candidate, control: control)
            guard let self, !Task.isCancelled else { return }
            connectTask = nil
            guard let result, result.kind?.isMac == kind.isMac, let current = savedComputer,
                  current.addresses == saved.addresses, current.tailRemoteCandidate(for: kind) == candidate, current.prefersTailRemote != false else {
                return beginConnecting(reconnectAttempt: nil)
            }
            if current.prefersTailRemote == true {
                connectWithTailRemote(on: result.name)
            } else {
                tailRemoteOffer = result.name
            }
        }
    }

    public func chooseTailRemote(_ useTailRemote: Bool) {
        guard tailRemoteOffer != nil else { return }
        tailRemoteOffer = nil
        guard var saved = savedComputer, saved.addresses == computer.addresses, saved.tailRemoteCandidate == computer.tailRemoteCandidate, saved.prefersTailRemote == nil else {
            return disconnect()
        }
        dependencies.repository?.tailRemoteOffers[saved.id] = nil
        saved.prefersTailRemote = useTailRemote
        dependencies.repository?.save(saved, now: dependencies.clock.now)
        if useTailRemote { return start() }
        beginConnecting(reconnectAttempt: nil)
    }

    private func connectWithTailRemote(on host: String) {
        screenSharingComputer = computer
        computer = computer.usingTailRemote(on: host)
        computer.name = title
        quality = computer.quality == .dataSaver ? .dataSaver : .adaptive
        prompts.computer = computer
        beginConnecting(reconnectAttempt: nil)
    }

    /// `withoutTunnel`: the user has just agreed to that, for this attempt alone.
    private func beginConnecting(reconnectAttempt: Int?, withoutTunnel: Bool = false) {
        setSkipsTunnel(withoutTunnel)
        if reconnectAttempt == nil {
            tailRemoteRetry = tailRemoteRetry?.reopening()
            allowsHEVC = true
        } else {
            // An automatic attempt stays quiet, also after one asked for that never came to anything.
            owesConnectionFeedback = false
        }
        attempt += 1
        let token = attempt
        wantsEditor = false
        connectionFeedback = nil
        connectionProgress = -1
        networkWatch?.cancel()
        networkWatch = nil
        networkChanges = dependencies.network.changes()
        updateTailscaleStatus()
        if reconnectAttempt == nil { setPasswordEntryPresented(false) }
        phase = reconnectAttempt.map { .reconnecting(attempt: max(1, $0)) } ?? .connecting(nil)
        var configuration = computer
        // For what is said about the attempt.
        configuration.name = title
        if let mode = modeOverride ?? demotion { configuration.mode = mode }
        let (broker, clock) = (prompts, dependencies.clock)
        let (streams, computerID) = (dependencies.recentStreams, computer.id)
        var ladder = dependencies.ladder
        if let tailRemoteRetry { ladder.registry.register(tailRemoteRetry) }
        ladder.ownStream = OwnStreamWait(mayBeOwn: { streams.mayLinger(with: computerID, at: clock.uptime) }, clock: clock)
        // Only for someone who has just asked to see the desktop: a poor connection must not keep a locked
        // computer's display on.
        let wakesDisplay = mayWake && reconnectAttempt == nil && kind?.isMac != true
        ladder.wakesDisplay = wakesDisplay
        var connector = RouteConnector(
            ladder: ladder, network: dependencies.network, clock: clock, allowsUnverifiedIdentity: allowsUnverifiedIdentity
        )
        if wakesDisplay, wantsWindows, !computer.tunnel.isEnabled, let ssh = ladder.ssh {
            // The sign-in that brings the windows once connected, a little sooner.
            connector.wakeDisplay = { [computer] route in
                var target = (route.kind == .away ? route.configuration : computer).fileAccessTarget
                target.address = Endpoint(host: route.configuration.host, port: target.server.port)
                return await DisplayWake.run(at: target, with: ssh, answers: broker, clock: clock)
            }
        }
        // Back ends report progress from any thread. A stream keeps the steps in the order they
        // were reported, which separate hops to the main actor would not guarantee.
        let (steps, progress) = AsyncStream<ConnectionPhase>.makeStream(bufferingPolicy: .bufferingNewest(16))
        let progressTask = Task { [weak self] in
            for await step in steps { self?.noteProgress(step, token: token) }
        }
        // Never on a redial of a session that ended, however it ended: see ``mayWake``.
        let wakesFirst = mayWake && reconnectAttempt == nil
        let timeToSleep = dependencies.recentSleeps.timeLeft(for: computerID, at: clock.uptime)
        // A Mac on its way to sleep is waited for by the connector instead.
        let departures = dependencies.recentDepartures
        let followsLastSession = timeToSleep == .zero && !computer.isDemo && computer.backendID != BackendID.tailRemote
        // Not for a redial, which is followed by others.
        if followsLastSession, reconnectAttempt == nil {
            let mayBeMac = kind?.isMac != false
            connector.ladder.lastSession = LastSessionWait(
                isStillClosing: { departures.turnedAway(from: computerID, at: clock.uptime) },
                hasLeft: { if mayBeMac { departures.left(computerID, mode: $0, at: clock.uptime) } }, clock: clock
            )
        }
        let needsPane = configuration.display == .fitToDevice
        let needsScreen = configuration.backendID == BackendID.tailRemote || (isHDREnabled && configuration.mode != .standard)
        connectTask = Task { [weak self] in
            defer {
                progress.finish()
                progressTask.cancel()
            }
            // Before anything looks for the Mac: it takes each look for another viewer.
            if followsLastSession, case let left = departures.timeLeft(for: computerID, at: clock.uptime), left > .zero {
                progress.yield(.closingLastSession)
                try? await clock.sleep(for: left)
                guard let self, self.attempt == token, !Task.isCancelled else { return }
            }
            // A fitted display is asked for at connect time, which needs the pane's shape, and High
            // Performance's displays are asked for in HDR then, which needs the window's screen. The
            // session starts before its screen has been laid out, so give layout a moment to report
            // them; a late answer only costs one more request after connecting.
            if needsPane || needsScreen {
                for _ in 0..<12 {
                    guard let self, self.attempt == token,
                          (needsPane && self.stagePane.isEmpty) || (needsScreen && !self.isWindowScreenKnown)
                    else { break }
                    try? await clock.sleep(for: .milliseconds(50))
                }
            }
            guard let options = self?.sessionOptions(for: configuration) else { return }
            let isFirstContact = self?.isFirstContact ?? false
            // Looked up again for every attempt: the device may have left home since the last one.
            let routes = configuration.routes(nearby: self?.nearbyEndpoint)
            do throws(ConnectionFailure) {
                let connection = try await connector.connect(
                    over: routes, options: options, isFirstContact: isFirstContact, wakesFirst: wakesFirst, timeToSleep: timeToSleep, prompts: broker
                ) { progress.yield($0) }
                guard let self, self.attempt == token, !Task.isCancelled else {
                    let info = connection.outcome.session.info
                    if info.mode == .highPerformance { streams.ended(with: computerID, at: clock.uptime) }
                    if DesktopKind(info) == .mac { departures.left(computerID, mode: info.mode, at: clock.uptime) }
                    await connection.outcome.close()
                    return
                }
                self.connectTask = nil
                self.route = connection.route
                departures.forget(computerID)
                self.attach(connection.outcome)
            } catch {
                guard let self, self.attempt == token else { return }
                self.connectTask = nil
                self.connectionFailed(error, reconnectAttempt: reconnectAttempt)
            }
        }
    }

    private func sessionOptions(for configuration: ComputerConfiguration) -> SessionOptions {
        var displays = SessionOptions.DisplayPreference.physical(.all)
        requestedDisplay = nil
        requestedHDR = []
        wantsHDRAtConnect = wantsHDR(display: 0)
        if configuration.display == .fitToDevice, let proposal = virtualDisplayProposal() {
            // A Mac keeps the number of displays a session starts with, so a second one is asked
            // for now or not at all.
            var requests = [proposal.request]
            if configuration.hasSecondaryDisplay { requests.append(secondaryDisplayRequest(matching: proposal.request)) }
            requests = withHDR(requests)
            displays = .virtual(requests)
            requestedDisplay = proposal
            requestedHDR = requests.map(\.wantsHDR)
        }
        var options = SessionOptions(
            displays: displays,
            quality: quality,
            maximumFramesPerSecond: screenFPS,
            controlMode: configuration.observeOnly ? .observe : .control,
            wantsAudio: configuration.audioEnabled && configuration.allowsAudio,
            wantsClipboard: configuration.clipboardEnabled && clipboard.mode != .off,
            requiresServerAuthentication: requiresProvenIdentity,
            requiresEncryption: requiresEncryption,
            wantsHDR: wantsHDRAtConnect
        )
        options.allowsHEVC = allowsHEVC
        return options
    }

    /// A saved computer whose sessions at this address were encrypted before is never connected to
    /// without encryption again: something on the network could otherwise talk it down to a session
    /// in clear. There is no way around this but adding the computer again, or a new address.
    private var requiresEncryption: Bool {
        holdsMark(.encryptedBefore(for: computer))
    }

    private func holdsMark(_ mark: SecretKey) -> Bool {
        heldMarks.contains(mark) || ((try? dependencies.secrets.secret(for: mark)) ?? nil) != nil
    }

    /// Where this computer seems to be on this network. Used for one saved under its Tailscale
    /// address, or under two, which works at home with Tailscale off. Only a Mac that proved its
    /// identity before can be told from another machine using its name.
    private var nearbyEndpoint: Endpoint? {
        guard requiresProvenIdentity,
              !computer.awayHost.isEmpty || TailscaleAddress.matches(computer.host)
        else { return nil }
        return dependencies.nearbyEndpoint(computer)
    }

    /// Never connected to before: nothing has shown this computer to be a Mac yet.
    private var isFirstContact: Bool {
        !hasConnected && dependencies.repository?.record(id: computer.id)?.lastConnected == nil
    }

    /// Remembers what the computer turned out to speak, so that the editor shows only what applies
    /// and a VNC server's own password is used for it. It becomes a VNC server only when that was
    /// found on first contact at its saved address (it said it is not a Mac); a computer known as a Mac that stops
    /// answering as one stays a Mac, and its fallback keeps asking for credentials.
    private func noteDetectedProtocol(_ outcome: ConnectionLadder.Outcome) {
        guard computer.speaksDetectedProtocol, outcome.step.backendID != computer.backendID else { return }
        let foundOtherProtocol = outcome.fallbacks.contains { if case .otherProtocol = $0.failure { true } else { false } }
        switch outcome.step.backendID {
        case BackendID.vnc where foundOtherProtocol && isFirstContact && route?.kind != .away,
             BackendID.appleScreenSharing:
            if var saved = savedComputer, saved.backendID == computer.backendID {
                saved.backendID = outcome.step.backendID
                dependencies.repository?.save(saved, now: dependencies.clock.now)
            }
            computer.backendID = outcome.step.backendID
        default:
            break
        }
    }

    /// A Mac that proved its identity at this address before must prove it again, unless the user
    /// agreed otherwise for this session: anything else answering there is presumed an impostor.
    private var requiresProvenIdentity: Bool {
        guard computer.backendID == BackendID.appleScreenSharing, !allowsUnverifiedIdentity else { return false }
        return holdsMark(.provenIdentity(for: computer))
    }

    /// Whether nothing on the network can read the session: the protocol encrypts, or a tunnel does.
    public var isSessionEncrypted: Bool {
        info.map { $0.isEncrypted || $0.isTunnelled } ?? false
    }

    private func noteProgress(_ step: ConnectionPhase, token: Int) {
        guard token == attempt, case .connecting = phase else { return }
        phase = .connecting(step)
        // Back ends may revisit a step (a second sign-in attempt reconnects); the bar never retreats.
        connectionProgress = max(connectionProgress, step.order)
    }

    private func connectionFailed(_ failure: ConnectionFailure, reconnectAttempt: Int?) {
        var failure = failure
        if case .closedUnanswered(let host) = failure, kind?.isMac == true {
            // A Mac answers with its display off.
            failure = .closed(host: host)
        }
        if failure == .cancelled {
            // Only a user's cancel gets here; a superseded attempt is filtered by its token.
            reconnectAttempt == nil ? close() : (phase = .ended(.connectionLost(detail: "")))
            return
        }
        if let reconnectAttempt, failure.isWorthRetrying {
            scheduleReconnect(after: reconnectAttempt, lastFailure: failure)
        } else {
            showFailure(failure)
        }
    }

    private func showFailure(_ failure: ConnectionFailure) {
        updateTailscaleStatus()
        phase = .failed(failure)
        settleConnectionFeedback(.failed)
        let changes = networkChanges
        networkChanges = nil
        guard failure.isFailureToReachHost, networkRetries < Self.maximumNetworkRetries, let changes else { return }
        let clock = dependencies.clock
        networkWatch = Task { [weak self] in
            for await _ in changes {
                // A network comes up in several steps; try once they are over.
                try? await clock.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                // In the background the return to the app does it.
                guard !self.isInBackground else { continue }
                self.networkRetries += 1
                self.beginConnecting(reconnectAttempt: nil)
                return
            }
        }
    }

    /// A network that keeps changing must not keep the failure, and its buttons, off the screen.
    static let maximumNetworkRetries = 3

    /// The session shows that nothing answered, which may be different now.
    private var hasFailedToReachHost: Bool {
        if case .failed(let failure) = phase, connectTask == nil { failure.isFailureToReachHost } else { false }
    }

    private func updateTailscaleStatus() {
        tailscaleStatus = computer.isDemo ? .unknown : dependencies.network.tailscaleStatus(remembering: dependencies.defaults)
    }

    private func attach(_ outcome: ConnectionLadder.Outcome) {
        let session = outcome.session
        self.session = session
        tailRemoteDisplays = TailRemoteBackend.macDisplays(of: session)
        appliedQuality = quality
        isOnFallbackRung = !outcome.usesOwnProtocol
        tunnel = outcome.ssh
        // Subscribe before reading the current values so that nothing can slip between the two.
        let events = session.events()
        info = session.info
        setFeatures(SessionFeatures(session.capabilities))
        owesDisplayTouch = false
        // The renderer goes on showing the last connection's picture until this one brings its own.
        isDevicePictureEarlier = renderer.hasFrame
        isMonitorPictureEarlier = externalRenderer.hasFrame
        isAwaitingPicture = true
        hasFirstFrame = false
        forgetPasswordRequest()
        isRemoteScreenLocked = session.isRemoteScreenLocked
        if case .reconnecting = phase, !isResuming {
            // Nobody arrived: a poor connection must not keep waking a locked computer.
            sleepingScreen.pictureLost()
        } else {
            sleepingScreen.userArrived(at: dependencies.clock.uptime)
        }
        heldButtons = []
        prompts.connectionSucceeded()
        networkRetries = 0
        networkChanges = nil
        demotion = nil
        heldReconnect = nil
        noteDetectedProtocol(outcome)
        let ownName = learnName(from: outcome)
        // Plain VNC reaching a Mac says nothing about which Mac it is.
        let shownKind = ComputerKind.shown(by: session.info, over: outcome.step.backendID)
        if let shownKind { kind = shownKind.replacing(kind) }
        var marks: [SecretKey] = []
        if session.info.isServerAuthenticated, computer.backendID == BackendID.appleScreenSharing { marks.append(.provenIdentity(for: computer)) }
        if session.info.isEncrypted { marks.append(.encryptedBefore(for: computer)) }
        if prompts.isComputerSaved {
            hasConnected = true
            heldMarks.formUnion(marks)
        }
        if let screenSharingComputer, dependencies.repository?.record(id: computer.id)?.configuration.remoteDesktopRoute == screenSharingComputer.remoteDesktopRoute {
            dependencies.repository?.recordConnection(id: computer.id, mode: session.info.mode, at: dependencies.clock.now)
        } else if let saved = savedComputer {
            dependencies.repository?.recordConnection(
                id: computer.id, mode: session.info.mode,
                remoteName: ownName,
                kind: shownKind, at: dependencies.clock.now
            )
            for mark in marks {
                try? dependencies.secrets.setSecret("1", for: mark, protection: saved.passwordProtection.withoutUserPresence)
            }
        }
        if isDormant {
            // Reconnected while the app is away: nothing may draw or play until it is back.
            setSuspended(true, session)
        }
        phase = .connected
        apply(layout: session.layout, restartRenderer: true)
        let recoveredBanner = session.info.mode == .standard ? bannerAfterReconnect : nil
        bannerAfterReconnect = nil
        if let recoveredBanner {
            show(recoveredBanner)
        } else {
            showFallbackBanner(for: outcome)
        }

        let token = attempt
        let arrived = ArrivedEvents(attempt: token)
        arrivedEvents = arrived
        sessionTasks.append(Task.detached(priority: .userInitiated) { [weak self, weak arrived] in
            for await event in events {
                guard let arrived else { return }
                arrived.append(event)
                Task { @MainActor [weak self] in
                    guard let self, !self.leavesEventsWaiting else { return }
                    self.handleArrivedEvents()
                }
            }
        })
        if let displayWake = outcome.displayWake {
            sessionTasks.append(Task { [weak self] in
                guard await displayWake.value == .turnedOn, let self, self.attempt == token else { return }
                self.owesDisplayTouch = true
            })
        }
        let cursor = session.cursor()
        sessionTasks.append(Task { [weak self] in
            var seen: UInt64 = 0
            for await state in cursor {
                guard let self, self.attempt == token else { return }
                guard state.remoteMoves != seen else { continue }
                seen = state.remoteMoves
                if let position = state.position { self.remotePointerMoved(to: position) }
            }
        })
        startCapabilityConsumers(for: session)
        watchForSleepingScreen()
        watchForLockedScreen()
        if case .disconnected(let reason) = session.state { sessionEnded(reason) } else { showPendingFileNotices() }
    }

    /// The remote machine's pointer moved without this client (someone at its own mouse, or the
    /// position it starts at): this client's pointer, which a trackpad-style touch moves from
    /// where it is, goes on from there. Not while a button is held here.
    private func remotePointerMoved(to desktopPosition: PixelPoint) {
        guard let display = pointerDisplay, heldButtons.isEmpty, pointerInterpreter.heldButtons.isEmpty,
              display.frameInDesktop.contains(desktopPosition)
        else { return }
        uiState.pointer = PixelPoint(x: desktopPosition.x - Double(display.frameInDesktop.x), y: desktopPosition.y - Double(display.frameInDesktop.y))
        showLocalPointer()
    }

    /// Draws the locally tracked pointer on whichever screen shows the display it is on, and on no other.
    private func showLocalPointer() {
        let display = pointerDisplay?.id
        renderer.setLocalPointer(display != nil && display == selectedDisplay?.id ? uiState.pointer : nil)
        if let shown = externalShownDisplay {
            externalRenderer.setLocalPointer(shown == display ? uiState.pointer : nil)
        }
    }

    private func startCapabilityConsumers(for session: any RemoteSession) {
        let capabilities = session.capabilities
        if !isDormant, let output = capabilities.audio.value {
            audio.start(output.chunks())
        }
        // Files come from where the session is. The away address is an SSH server of its own, which
        // the user entered; a nearby one is only where the saved server is for now.
        let fileComputer = route?.kind == .away ? route?.configuration : nil
        let nearbyHost = route?.kind == .nearby ? route?.configuration.host : nil
        files.sessionConnected(computer: fileComputer ?? computer, kind: likelyKind, nearbyHost: nearbyHost, tunnel: tunnel, builtIn: capabilities.fileTransfer.value)
        if files.isSignedIn {
            for desk in desks { desk.suspectConnection() }
        }
        mayReopenWindows = true
        windowSignIn = nil
        reopenWindows()
        clipboard.connected(capabilities.clipboard.value, isEncrypted: isSessionEncrypted)
        fileDrags.connected(capabilities.fileDrag.value)
        if computer.display == .fitToDevice, let limits = capabilities.displayConfiguration.value?.limits, limits.maximumVirtualDisplays > 0 {
            sizer = VirtualDisplaySizer(limits: limits)
            sizer?.prefersRetina = computer.prefersRetina
            // Only what was really asked for counts as applied; if the pane was not known in time,
            // or has changed since, this asks now.
            sizer?.markApplied(requestedDisplay)
            answeredDisplay = capabilities.displayConfiguration.value?.openedAsAsked == true ? requestedDisplay?.request : nil
            paneChanged()
        } else {
            sizer = nil
            // The back end made displays like the Mac's own, all as the options asked; a screen
            // reported while connecting may want otherwise.
            let virtualDisplays = layout.displays.filter { $0.kind == .virtual }.count
            requestedHDR = Array(repeating: session.info.mode == .highPerformance && wantsHDRAtConnect, count: virtualDisplays)
            displaysChangedScreens()
        }
    }

    /// Handles the events collected so far, in order.
    func handleArrivedEvents() {
        while let arrivedEvents, arrivedEvents.attempt == attempt, let event = arrivedEvents.next() { handle(event) }
    }

    private func handle(_ event: SessionEvent) {
        switch event {
        case .stateChanged(.disconnected(let reason)):
            sessionEnded(reason)
        case .stateChanged:
            break
        case .layoutChanged(let layout):
            apply(layout: layout, restartRenderer: false)
        case .capabilitiesChanged(let capabilities):
            setFeatures(SessionFeatures(capabilities))
            files.setBuiltIn(capabilities.fileTransfer.value)
            if (capabilities.clipboard.value != nil) != clipboard.isAvailable {
                clipboard.connected(capabilities.clipboard.value, isEncrypted: isSessionEncrypted)
            }
            if capabilities.fileDrag.isAvailable != fileDrags.isAvailable {
                fileDrags.connected(capabilities.fileDrag.value)
            }
        case .notice(.inputInterrupted):
            if uiState.passwordReturn?.inputInterruptions != session?.inputInterruptions { uiState.endPasswordReturn() }
        case .notice(.remoteScreenLocked(let locked)):
            // Locking is a new request, even with secure input on throughout: a password field
            // left filled when the Mac locked by itself.
            if locked, !isRemoteScreenLocked { isPasswordRequestAnswered = false }
            // One that can be asked says so itself, and whose desktop it is.
            if !locked, isRemoteScreenLocked, !canAskWhetherLocked { desktopWasUnlocked() }
            isRemoteScreenLocked = locked
            if !locked { lockedScreenChanged() }
            passwordRequestChanged()
            if locked, canAskWhetherLocked { watchForLockedScreen() }
        case .notice(.remoteSecureInput(let isActive)):
            remoteSecureInputChanged(isActive)
        case .notice(.message(let text)):
            if computer.isDemo {
                demoProgress = text
            } else {
                show(SessionBanner(kind: .information, title: text, message: ""))
            }
        case .notice:
            break
        }
    }

    private func setFeatures(_ newFeatures: SessionFeatures) {
        if newFeatures.touch != features.touch {
            // Fingers down when the remote machine starts or stops taking touches are let go; the
            // next ones go to the interpreter that fits.
            if !(directTouch?.isIdle ?? true) || !touchInterpreter.isIdle { cancelGestures() }
            directTouch = newFeatures.touch.map { DirectTouchInterpreter(maximumContacts: $0.maximumContacts) }
        }
        features = newFeatures
    }

    private func apply(layout newLayout: DesktopLayout, restartRenderer: Bool) {
        let previous = selectedDisplay
        // Restore the chosen display when it returns, even after an empty or partial layout.
        let next = chosenDisplay.flatMap { newLayout[$0] }
            ?? uiState.selectedDisplay.flatMap { newLayout[$0] } ?? newLayout.primaryDisplay
        let restart = restartRenderer || next?.id != uiState.selectedDisplay
        if !restartRenderer, let previous, previous.id != next?.id {
            prepareToReplacePicture()
        }
        layout = newLayout
        if uiState.selectedDisplay != next?.id { uiState.selectedDisplay = next?.id }
        guard let display = next else {
            devicePicture?.cancel()
            renderer.stop()
            updateExternalRenderer(restart: false)
            return
        }
        if previous?.pixelSize != display.pixelSize || restart {
            let pane = computer.display == .fitToDevice && stageScreen != nil && display.kind == .virtual ? fittedPane : nil
            if let displayedPane, let pane, previous?.id == display.id {
                let point = resizeAnchor.flatMap { $0.shown == uiState.viewport ? $0.point : nil }
                uiState.viewport.resizeDisplay(to: display.pixelSize, from: displayedPane, in: pane, centredOn: point)
            } else {
                uiState.viewport.contentSize = display.pixelSize
            }
            resizeAnchor = nil
            displayedPane = pane
            if restart || pointerDisplay?.id == display.id {
                uiState.pointer = display.clamping(uiState.pointer)
                if !restart { showLocalPointer() }
            }
        }
        if restart, let session {
            if previous?.id != display.id {
                uiState.pointer = PixelPoint(x: Double(display.pixelSize.width) / 2, y: Double(display.pixelSize.height) / 2)
            }
            devicePicture?.cancel()
            // Retire the old source before sampling its final frame count.
            renderer.stop()
            let shown = renderer.frameCount
            renderer.start(frames: session.frames(for: display.id), cursor: session.cursor())
            renderer.setLocalPointer(uiState.pointer)
            let token = attempt
            devicePicture = Task { [weak self, renderer] in
                // After a reconnect the renderer still has the last connection's picture.
                await renderer.frame(after: shown)
                guard let self, self.attempt == token, !Task.isCancelled else { return }
                self.hasFirstFrame = true
                self.isDevicePictureEarlier = false
                self.pictureArrived()
            }
        }
        pushGeometry()
        updateExternalRenderer(restart: restart)
    }

    /// Also when the picture is no longer the monitor's, which was still waiting for its own.
    private func pictureArrived() {
        guard isAwaitingPicture, phase == .connected, hasFirstFrame, !isShowingEarlierPicture else { return }
        isAwaitingPicture = false
        settleConnectionFeedback(.ready)
        endResuming()
        showPendingFileNotices()
    }

    private func sessionEnded(_ reason: DisconnectReason) {
        guard let session else { return }
        tailRemoteRetry = TailRemoteBackend.resuming(session)
        if reason == .mediaStalled(.codecChanged) { allowsHEVC = false }
        releaseAllInput(notifyingRemote: false)
        captureThumbnail()
        tearDownSession()
        if let ssh = takeTunnel() { Task { await ssh.close() } }
        if reason == .mediaStalled(.lossy), info?.mode == .highPerformance, modeOverride == nil {
            // The video path was too lossy to repair. Going straight back into High Performance
            // would usually stall again, so the reconnect takes the next rung, which travels over
            // the control connection. A silent path (a network change) redials in the same mode.
            demotion = .standard
            bannerAfterReconnect = SessionBanner(
                kind: .fallback,
                title: String(localized: "Reconnected in Standard Mode", bundle: #bundle),
                message: String(localized: "The network was losing too much data for High Performance.", bundle: #bundle)
            )
        }
        switch reason {
        case .userInitiated:
            close()
        case _ where reason.isRecoverable && dependencies.reconnection.attempts > 0:
            mayWake = false
            scheduleReconnect(after: 0, lastFailure: nil, reason: reason)
        default:
            phase = .ended(reason)
        }
    }

    private func tearDownSession() {
        tailRemoteDisplays = nil
        if session?.info.mode == .highPerformance {
            dependencies.recentStreams.ended(with: computer.id, at: dependencies.clock.uptime)
        }
        for task in sessionTasks { task.cancel() }
        sessionTasks.removeAll()
        arrivedEvents = nil
        sizerTask?.cancel()
        sizerTask = nil
        // A request still waiting must not hold up the next session's.
        streamUpdate?.cancel()
        streamUpdate = nil
        displayRequestTask?.cancel()
        displayRequestTask = nil
        displayOnItsWay = nil
        resizeAnchor = nil
        answeredDisplay = nil
        timerTask?.cancel()
        timerTask = nil
        audio.stop()
        files.sessionInterrupted()
        windowSetup = nil
        sshStartup = nil
        filesReturn?.cancel()
        filesReturn = nil
        discardPastes()
        clipboard.disconnected()
        fileDrags.disconnected()
        // The renderer keeps the last frame on screen for the "reconnecting" state.
        devicePicture?.cancel()
        monitorPicture?.cancel()
        renderer.stop()
        externalRenderer.stop()
        externalShownDisplay = nil
        stoppedMonitorDisplay = nil
        session = nil
        // The SSH connection may outlast this session, and the next one would press the rest of the keys.
        macDesk.endTrip()
        commandsDown = []
        isSwitchingApps = false
        isRemoteScreenAsleep = false
        forgetPasswordRequest()
        demoProgress = nil
        // The next connection may be there before the person has looked up.
        stopPasswordEntry(.disconnected)
        closeLoginPasswordQuestion()
        uiState.presentedTool = nil
        // What is said about a connection goes with it.
        waitingBanner = nil
        dismissBanner()
        // Nothing heard for this connection may be typed into another.
        cancelDictation()
    }

    /// Hands back the tunnel's SSH connection, if any, so it can be closed after the session.
    private func takeTunnel() -> (any SSHSessionHandle)? {
        defer { tunnel = nil }
        return tunnel
    }

    /// Dials again after `attemptsUsed` automatic attempts, after a pause, unless they are used up.
    private func scheduleReconnect(after attemptsUsed: Int, lastFailure: ConnectionFailure?, reason: DisconnectReason? = nil) {
        let policy = dependencies.reconnection
        // Whatever happens next, the connection did not simply come back.
        if lastFailure != nil { endResuming() }
        guard attemptsUsed < policy.attempts else {
            // The real failure, with its own ways forward, rather than a generic "connection lost".
            if let lastFailure {
                showFailure(lastFailure)
            } else {
                phase = .ended(reason ?? .connectionLost(detail: ""))
            }
            return
        }
        let next = attemptsUsed + 1
        phase = .reconnecting(attempt: next)
        attempt += 1
        let token = attempt
        if mustNotDial {
            // Attempts made while the app is suspended fail for that reason alone, and would use
            // up the attempts before the user is back.
            heldReconnect = attemptsUsed
            return
        }
        if let until = foregroundRedialUntil, dependencies.clock.uptime < until {
            // The connection did not survive the time in the background. That says nothing about
            // the network now, so the first dial after returning is immediate and not counted.
            foregroundRedialUntil = nil
            beginResuming()
            beginConnecting(reconnectAttempt: attemptsUsed)
            return
        }
        let (clock, delay) = (dependencies.clock, policy.delay(beforeAttempt: next, random: .random(in: 0...1)))
        connectTask = Task { [weak self] in
            try? await clock.sleep(for: delay)
            guard let self, self.attempt == token, !Task.isCancelled else { return }
            self.connectTask = nil
            if self.mustNotDial {
                self.heldReconnect = attemptsUsed
            } else {
                self.beginConnecting(reconnectAttempt: next)
            }
        }
    }

    // MARK: Sleeping screen

    /// Wakes a Hyprland desktop's screen, if that is what a black picture means; see ``SleepingScreen``.
    private func watchForSleepingScreen() {
        guard info?.desktopEnvironment == .hyprland, phase == .connected, offersInput else { return }
        let token = attempt
        let clock = dependencies.clock
        sessionTasks.append(Task { [weak self, renderer] in
            var looked: (frame: UInt64, isBlack: Bool)?
            while !Task.isCancelled {
                let frame = renderer.frameCount
                if looked?.frame != frame { looked = (frame, await renderer.showsOnlyBlack()) }
                guard let self, self.attempt == token, !Task.isCancelled else { return }
                // Until this connection's first frame the picture is the last one's.
                if !self.isInBackground, self.hasFirstFrame, let looked { self.noteScreen(isDark: looked.isBlack) }
                try? await clock.sleep(for: .milliseconds(250))
            }
        })
    }

    /// The display was turned on without a key, and the desktop may turn it off again only some time
    /// after the last one.
    @ObservationIgnored private var owesDisplayTouch = false

    private func noteScreen(isDark: Bool) {
        if sleepingScreen.note(isDark: isDark, at: dependencies.clock.uptime) || owesDisplayTouch {
            owesDisplayTouch = false
            tapShift()
        }
        if isRemoteScreenAsleep != sleepingScreen.isReported { isRemoteScreenAsleep = sleepingScreen.isReported }
    }

    public func wakeRemoteScreen() {
        sleepingScreen.userAnswered(at: dependencies.clock.uptime)
        isRemoteScreenAsleep = false
        tapShift()
    }

    /// The key that does the least: it types nothing, also into a lock screen's password. One that is
    /// held or latched is left alone, since the tap would let go of it on the remote machine.
    private func tapShift() {
        guard acceptsInput, let key = [KeyCode.leftShift, .rightShift, .leftControl].first(where: { key in
            key.modifier.map { keyboard.modifiers.isDisjoint(with: $0) } ?? false
        }) else { return }
        for event in translator.stroke(key) { deliver(event, isByPerson: false) }
    }

    // MARK: Workspaces

    /// The laptop deck has a strip of workspaces and window actions in place of the function keys.
    public var showsWorkspaceStrip: Bool { info?.desktopEnvironment == .hyprland && !computer.observeOnly }

    /// The desktop's own name for Command is Super, and most of its shortcuts start with it.
    public var callsCommandSuper: Bool { info?.desktopEnvironment == .hyprland }

    /// Through a Mac's own Screen Sharing, the laptop keyboard's top row is a MacBook's: the keys
    /// the Mac acts on itself, with their F-keys behind fn. Other servers, even in front of a Mac,
    /// take no Mission Control key, so their row stays F-keys; Omarchy has its workspaces there.
    /// Brightness, Dictation and Do Not Disturb need sealed input, which carries the Mac's own key
    /// codes.
    public var systemKeys: Set<MacSystemKey> {
        guard let info, info.takesMacKeys else { return [] }
        return MacSystemKey.available(takingMacKeyCodes: info.takesMacKeyCodes)
    }

    /// Those of them that are on no other keyboard, page or menu. None where the Mac takes no key codes of its own.
    public var macKeys: [SessionCommand] {
        let keys = systemKeys
        return MacSystemKey.allCases.filter { keys.contains($0) && $0.shortcut.key.macKeyCode != nil }.map { .shortcut($0.shortcut) }
    }

    /// The Omarchy laptop layout has a dedicated menu key to the right of Space.
    public func isOmarchyMenuKey(_ key: MacKeyboardLayout.Key) -> Bool {
        callsCommandSuper && key.key == .rightCommand
    }

    /// What the lower pane shows folded like a laptop, and the panel otherwise (`nil` while it is
    /// hidden). The map is the trackpad's page with the workspaces above it.
    public var deckPage: DeckPage? {
        if uiState.isDeckDocked { return uiState.inputPanel.docked == .trackpad ? trackpadPage : .keyboard }
        return switch uiState.inputPanel {
        case .trackpad: trackpadPage
        case .systemKeyboard, .deckKeyboard: .keyboard
        case .hidden: nil
        }
    }

    /// The trackpad or the page above it: whichever was used last with this computer.
    public var trackpadPage: DeckPage { uiState.isWorkspaceMapChosen ? pageAboveTrackpad ?? .trackpad : .trackpad }

    /// What one button for all the panels shows and opens: the open one, or else the one used last.
    public var panelsButtonPage: DeckPage { deckPage ?? (lastShownPanel == .trackpad ? trackpadPage : .keyboard) }

    public var deckPages: [DeckPage] { [.keyboard, .trackpad] + (pageAboveTrackpad.map { [$0] } ?? []) }

    /// The page that shares the deck with a trackpad: an Omarchy desktop's workspaces, or a Mac's apps.
    private var pageAboveTrackpad: DeckPage? { showsWorkspaceStrip ? .workspaces : showsAppsPage ? .apps : nil }

    /// The page above the trackpad is the one shown.
    private var showsPageAboveTrackpad: Bool { deckPage?.isAboveTrackpad == true }

    public func setDeckPage(_ page: DeckPage) {
        guard deckPages.contains(page), page != shownPage else { return }
        let isFromMore = uiState.isMoreOpen
        controls.dropMore()
        defer { if isFromMore { uiState.letMoreGiveWay() } }
        guard page != deckPage else { return }
        // The trackpad moves down to make room for the map, and back.
        cancelGestures()
        // Leaving for the keyboard, the trackpad's page stays as it was for the way back.
        if page != .keyboard, uiState.isWorkspaceMapChosen != page.isAboveTrackpad {
            uiState.isWorkspaceMapChosen.toggle()
            savedDefaults?.set(uiState.isWorkspaceMapChosen, forKey: usesWorkspaceMapKey)
        }
        if uiState.isDeckDocked {
            uiState.inputPanel = page == .keyboard ? .deckKeyboard : .trackpad
            saveDeckPage()
            // A Mac's apps, unlike Omarchy's windows, have only their page to be shown on.
            reopenWindows()
        } else {
            let panel: InputPanel = page == .keyboard ? .systemKeyboard : .trackpad
            if panel != uiState.inputPanel { setInputPanel(panel) } else { reopenWindows() }
        }
    }

    /// The keyboard or the trackpad is kept for every computer, and the map, which few have, for
    /// this one.
    private func saveDeckPage() {
        if foldsToWorkspaceMap != showsPageAboveTrackpad {
            foldsToWorkspaceMap.toggle()
            savedDefaults?.set(foldsToWorkspaceMap, forKey: workspaceMapKey)
        }
        savePreferences(dockedInputPanel: showsPageAboveTrackpad ? nil : uiState.inputPanel)
    }

    /// The colour of the computer's theme, as far as it told over SSH. Kept for this computer, so that the
    /// next session has it from the start, until the windows or apps are turned off or the computer is forgotten.
    /// `nil` where it has none, or was never asked.
    public private(set) var desktopAccent: DesktopColor? {
        get { knownAccent }
        set {
            if knownAccent != newValue { knownAccent = newValue }
            let key = Self.desktopAccentKey(of: computer.id), kept = savedDefaults?.string(forKey: key)
            if let newValue {
                guard keepsWhatItSees, kept != newValue.hex else { return }
                savedDefaults?.set(newValue.hex, forKey: key)
            } else {
                guard kept != nil else { return }
                savedDefaults?.removeObject(forKey: key)
            }
            dependencies.repository?.accentDidChange()
        }
    }

    private var knownAccent: DesktopColor?

    static func desktopAccentKey(of computer: UUID) -> String { "session.desktopAccent.\(computer.uuidString)" }

    /// The map or the apps were the last page chosen for this computer folded like a laptop.
    @ObservationIgnored private var foldsToWorkspaceMap = false

    private var workspaceMapKey: String { "session.workspaceMap.\(computer.id.uuidString)" }

    /// The map was used after the trackpad alone, folded or not.
    private var usesWorkspaceMapKey: String { "session.usesWorkspaceMap.\(computer.id.uuidString)" }

    /// Whether seeing the windows, or a Mac's apps, is the user's to turn on and off, with a strip or a
    /// page to show them. Through a tunnel to the computer itself they are always there.
    public var offersWindows: Bool {
        // Every panel has the row of them at its top.
        let shown = (showsWorkspaceStrip || showsAppsPage) && deckPage != nil
        return shown && phase == .connected && (files.canSignIn || files.isSigningIn || files.isSignedIn)
    }

    /// Whether there is a connection to see the windows or apps with, or one on its way. The tunnel's
    /// is always used. The one Files uses is only borrowed, once the user has asked for them.
    public var showsWindows: Bool { windowSignIn != nil || desktopShell != nil }

    private var desktopShell: (any SSHSessionHandle)? {
        (info?.desktopEnvironment == .hyprland || showsAppsPage) && (wantsWindows || !files.isSignedIn) ? files.shell : nil
    }

    private func connectDesk() {
        let shell = desktopShell, shown = shownDesk
        for desk in desks { desk.connect(desk === shown ? shell : nil) }
        watchForLockedScreen()
    }

    /// Asks a saved Mac without a hardware address for its own, once SSH is signed in to it, so
    /// that it can be woken later. A Linux desktop or a VNC server is left to the user.
    private func learnWakeAddress(over shell: any SSHSessionHandle) {
        guard computer.mayLearnWakeAddress, !computer.isDemo, computer.backendID == BackendID.appleScreenSharing,
              info?.desktopEnvironment != .hyprland, let repository = dependencies.repository, savedComputer != nil
        else { return }
        // Not tied to the connection attempt: the shell belongs to Files, and the computer is the same.
        let host = computer.host
        wakeAddressLookup = Task { [weak self] in
            guard let output = try? await shell.run(MacHardwareAddressQuery.command),
                  let address = MacHardwareAddressQuery.address(in: String(decoding: output, as: UTF8.self), savedAt: host),
                  let self, self.savedComputer != nil, repository.learnWakeAddress(address, id: self.computer.id)
            else { return }
            self.computer.wakeAddress = address
        }
    }

    /// Asks a saved Mac, once in a session, which Mac it is, if only that it is one is known. On another
    /// port than Screen Sharing's own it may be a different machine than the one SSH reaches at that address.
    private func learnModel(over shell: any SSHSessionHandle) {
        guard kind == .mac, computer.endpoint.port == 5900, modelLookup == nil, let repository = dependencies.repository, savedComputer != nil else { return }
        modelLookup = Task { [weak self] in
            guard let output = try? await shell.run(ComputerKind.modelCommand),
                  let seen = ComputerKind(modelOutput: String(decoding: output, as: UTF8.self)),
                  let self, self.kind?.isMac == true, self.savedComputer != nil,
                  let learned = repository.learnKind(seen, id: self.computer.id, atItsAddress: true), learned.isMac
            else { return }
            self.kind = learned
        }
    }

    /// Shows the windows or apps, now and in later sessions with this computer, or stops. Signs in over SSH
    /// if nobody has. Stopping leaves the connection to Files, which may be using it.
    public func setShowsWindows(_ shows: Bool) {
        if shows {
            openWindows(isRequested: true)
        } else {
            cancelWindowSignIn()
            wantsWindows = false
            savedDefaults?.set(false, forKey: wantsWindowsKey)
            desktopAccent = nil
            connectDesk()
            macDesk.forgetIcons()
            dependencies.appIcons?.removeAll(of: computer.id)
        }
    }

    /// Only for a computer still saved where this session found it, and only while the user has its apps
    /// showing and so can turn them off. A tunnel's connection shows them unasked.
    private var keepsWhatItSees: Bool {
        wantsWindows && files.isSignedIn
            && dependencies.repository?.record(id: computer.id)?.configuration.remoteDesktopRoute == computer.remoteDesktopRoute
    }

    private var savedIcons: AppIconStore.Shelf? {
        guard keepsWhatItSees, let store = dependencies.appIcons else { return nil }
        return AppIconStore.Shelf(store: store, computer: computer.id)
    }

    /// The user has the windows showing. Kept for later sessions once it has worked.
    private var wantsWindows = false

    private var wantsWindowsKey: String { "session.windows.\(computer.id.uuidString)" }

    /// Windows the user wants may be signed in for again: not tried since the session connected or a
    /// connection that had worked was lost, or left half done when the app went to the background.
    @ObservationIgnored private var mayReopenWindows = false

    /// Windows on their way.
    private struct WindowSignIn {
        /// Whether the sign-in was begun for the windows, rather than by Files.
        var isOwn: Bool
        var task: Task<Void, Never>?
    }

    private var windowSignIn: WindowSignIn?

    /// The SSH sign-in under way was begun to show the computer's windows or apps, not for Files.
    public var isSigningInForWindows: Bool { windowSignIn?.isOwn == true }

    /// Windows were asked for and are on their way.
    public var isOpeningWindows: Bool { windowSignIn != nil || files.isSigningIn }

    /// - Parameters:
    ///   - isRequested: The user asked just now, and is told if it fails.
    ///   - delay: Signs in only after this long.
    private func openWindows(isRequested: Bool, after delay: Duration? = nil) {
        mayReopenWindows = false
        windowSignIn?.task?.cancel()
        let wantedBefore = wantsWindows
        wantsWindows = true
        windowSignIn = WindowSignIn(isOwn: files.canSignIn)
        if delay == nil { files.signIn() }
        // Files may have been signed in already.
        if desktopShell != nil { connectDesk() }
        let token = attempt
        let clock = dependencies.clock
        windowSignIn?.task = Task { [weak self] in
            if let delay {
                try? await clock.sleep(for: delay)
                guard let self, self.attempt == token, !Task.isCancelled else { return }
                guard !self.isInBackground else {
                    self.windowSignIn = nil
                    self.mayReopenWindows = true
                    return
                }
                self.files.signIn()
            }
            await self?.files.waitUntilSettled()
            guard let self, self.attempt == token, !Task.isCancelled else { return }
            let works = await self.shownDesk.look()
            guard self.attempt == token, !Task.isCancelled else { return }
            self.windowSignIn = nil
            defer { self.showPendingFileNotices() }
            if works {
                self.savedDefaults?.set(true, forKey: self.wantsWindowsKey)
                return
            }
            // Turned down, not again until they are asked for, or the next session.
            self.wantsWindows = wantedBefore && !self.files.wasTurnedDown
            // A server that could not be reached may be back by the time the app is, or the strip.
            self.mayReopenWindows = self.wantsWindows && self.files.shell == nil
            let isMac = self.showsAppsPage
            let message = self.files.signInFailure ?? (self.files.shell == nil ? nil : isMac
                ? String(localized: "MiniBook signed in, but couldn’t ask the Mac for its apps.", bundle: #bundle)
                : String(localized: "MiniBook signed in, but couldn’t ask Hyprland for its windows.", bundle: #bundle))
            if !self.wantsWindows { self.connectDesk() }
            // Behind another sheet it would wait unseen.
            // Only Omarchy has a terminal a shortcut opens, to add the key in.
            if isRequested, !isMac, self.files.wasRefused, self.files.usesChosenKey, self.canPresent(.composeText) {
                let isAgain = delay != nil || self.sshStartup != nil
                self.sshStartup = nil
                self.offerKey(forFiles: false, isAgain: isAgain)
            } else if isRequested, self.sshStartup != nil {
                self.sshStartup?.isForFiles = false
                self.sshStartupFailed()
            } else if isRequested, self.canTurnOnSSH, self.canPresent(.composeText) {
                self.offerToTurnOnSSH(forFiles: false)
            } else if isRequested, let message {
                let title = isMac ? String(localized: "Apps Aren’t Available", bundle: #bundle) : String(localized: "Windows Aren’t Available", bundle: #bundle)
                self.show(SessionBanner(kind: .information, title: title, message: message, needsAttention: true))
            }
        }
    }

    private func offerKey(forFiles: Bool, isAgain: Bool) {
        windowSetup = WindowSetup(need: .key, isForFiles: forFiles, problem: isAgain
            ? String(localized: "“\(title)” still didn’t accept this iPhone. If its screen was locked, unlock it and try again. Otherwise check in the terminal that the command ran without an error, and as the user you sign in as.", bundle: #bundle)
            : nil)
    }

    /// Set while the computer does not know this device's SSH key, or has SSH turned off, and the user
    /// can have MiniBook change that.
    public private(set) var windowSetup: WindowSetup? {
        didSet { if windowSetup != nil { cancelDictation() } }
    }

    /// How long a terminal takes to open, and a second tap on the button that opened it to come.
    static let terminalDelay: Duration = .seconds(1)

    @ObservationIgnored private var terminalWait: Task<Void, Never>?

    /// How long a command typed in a terminal takes to have its effect.
    static let setupDelay: Duration = .milliseconds(1500)

    /// Sees to it that there is a key for the computer, and opens a terminal there to add it in.
    public func beginWindowSetup() {
        guard let setup = windowSetup, !setup.hasTerminal, acceptsInput else { return }
        if setup.command == nil { windowSetup = withCommand(setup) }
        if windowSetup?.command != nil { openTerminal() }
    }

    private func withCommand(_ setup: WindowSetup) -> WindowSetup {
        guard let keys = dependencies.ladder.ssh?.keys else { return setup }
        var setup = setup
        do throws(SSHKeyError) {
            let key = try keys.setupKey(chosen: computer.tunnel.keyName, for: setup.need)
            setup.key = key.name
            setup.command = key.command
            setup.problem = nil
        } catch {
            setup.problem = error.message
        }
        return setup
    }

    public func openTerminal() {
        guard windowSetup?.command != nil else { return }
        // A modifier held on the deck would make another shortcut of this one.
        releaseAllInput()
        guard perform(OmarchyShortcut.terminal) else { return }
        windowSetup?.hasTerminal = true
        windowSetup?.isTerminalOpening = true
        terminalWait?.cancel()
        let clock = dependencies.clock
        terminalWait = Task { [weak self] in
            try? await clock.sleep(for: Self.terminalDelay)
            guard !Task.isCancelled else { return }
            self?.windowSetup?.isTerminalOpening = false
        }
    }

    /// Runs the command in the terminal the user sees, then signs in with the key it added. One that
    /// turns SSH on is only entered: it changes more there, asks for the user's password and takes its time.
    public func finishWindowSetup() {
        guard acceptsInput, let setup = windowSetup, setup.hasTerminal, !setup.isTerminalOpening,
              let command = takeWindowSetupCommand()
        else { return }
        // A modifier still down there would make shortcuts of the characters.
        releaseAllInput()
        switch setup.need {
        case .key:
            send(translator.events(forInsertedText: command + "\n", modifiers: []))
            if setup.isForFiles {
                openFiles(after: Self.setupDelay)
            } else {
                openWindows(isRequested: true, after: Self.setupDelay)
            }
        case .ssh:
            send(translator.events(forInsertedText: command, modifiers: []))
            sshStartup = setup.startup(isCopied: false)
        }
    }

    /// The user runs the command themselves, and asks for the windows again afterwards.
    public func copyWindowSetupCommand() {
        guard let setup = windowSetup, let command = takeWindowSetupCommand() else { return }
        let pasteboard = dependencies.pasteboard
        Task { await pasteboard.write([ClipboardItem(text: command)], localOnly: true) }
        if setup.need == .ssh {
            sshStartup = setup.startup(isCopied: true)
            return
        }
        show(SessionBanner(
            kind: .information, title: String(localized: "Command Copied", bundle: #bundle),
            message: setup.isForFiles
                ? String(localized: "Run it in a terminal on “\(asked.text)”, then open Files again.", bundle: #bundle)
                : String(localized: "Run it in a terminal on “\(asked.text)”, then tap Show Windows.", bundle: #bundle)
        ))
    }

    public func cancelWindowSetup() {
        windowSetup = nil
        showPendingFileNotices()
    }

    // MARK: Turning SSH on

    /// The command that turns SSH on was handed over, and the user is running it.
    public private(set) var sshStartup: SSHStartup?

    /// Nothing answers for SSH at an Omarchy desktop that this session could turn it on at.
    public var canTurnOnSSH: Bool {
        phase == .connected && info?.desktopEnvironment == .hyprland && acceptsInput && !computer.isDemo && windowSetup == nil
            && files.isUnanswered && files.usesChosenKey && computer.fileAccessTarget.server.port == 22
    }

    /// Files make way for the offer, which needs the desktop in view, and come back once it has worked.
    public func turnOnSSHForFiles() {
        guard canTurnOnSSH, prompts.pending == nil else { return }
        sshStartup = nil
        offerToTurnOnSSH(forFiles: true)
        setFilesPresented(false)
    }

    /// The command is in the offer already, for the user to read before anything happens there.
    private func offerToTurnOnSSH(forFiles: Bool) {
        windowSetup = withCommand(WindowSetup(need: .ssh, isForFiles: forFiles))
    }

    /// The user says that SSH is on.
    public func connectAfterSSHStartup() {
        guard let startup = sshStartup, !isOpeningWindows else { return }
        sshStartup?.problem = nil
        if startup.isForFiles { openFiles() } else { openWindows(isRequested: true) }
    }

    @ObservationIgnored private var filesReturn: Task<Void, Never>?

    /// Signs in for Files, which made way for a setup, and shows them again.
    private func openFiles(after delay: Duration? = nil) {
        if delay == nil { files.signIn() }
        let token = attempt
        let clock = dependencies.clock
        filesReturn?.cancel()
        filesReturn = Task { [weak self] in
            if let delay {
                try? await clock.sleep(for: delay)
                guard let self, self.attempt == token, !Task.isCancelled else { return }
                self.files.signIn()
            }
            await self?.files.waitUntilSettled()
            guard let self, self.attempt == token, !Task.isCancelled else { return }
            self.filesReturn = nil
            if self.files.shell == nil, self.files.wasRefused, self.canPresent(.composeText) {
                self.sshStartup = nil
                self.offerKey(forFiles: true, isAgain: true)
            } else if self.sshStartup != nil {
                self.sshStartupFailed()
            } else {
                self.setFilesPresented(true)
            }
        }
    }

    public func cancelSSHStartup() {
        guard sshStartup != nil else { return }
        sshStartup = nil
        filesReturn?.cancel()
        filesReturn = nil
        if windowSignIn != nil {
            cancelWindowSignIn()
            wantsWindows = false
        }
        if files.isSigningIn { files.signOut() }
        showPendingFileNotices()
    }

    private func sshStartupFailed() {
        sshStartup?.problem = files.isUnanswered
            ? String(localized: "“\(title)” still doesn’t answer over SSH. Check that the command in the terminal has finished without an error.", bundle: #bundle)
            : files.signInFailure
    }

    /// The key of the command that turns SSH on for keys only, from when it was handed over until it is
    /// known to have run. That can be in a later session.
    private var keyOnItsWay: String? {
        get { savedDefaults?.string(forKey: Self.keyOnItsWayKey(of: computer.id)) }
        set { savedDefaults?.set(newValue, forKey: Self.keyOnItsWayKey(of: computer.id)) }
    }

    static func keyOnItsWayKey(of computer: UUID) -> String { "session.sshKeyOnItsWay.\(computer.uuidString)" }

    @ObservationIgnored private var keyCheck: Task<Void, Never>? {
        didSet {
            keyWait?.cancel()
            keyWait = nil
            keyHasPriority = keyCheck != nil
        }
    }
    @ObservationIgnored private var keyWait: Task<Void, Never>?
    private var keyHasPriority = false

    /// Once Omarchy's command has run, only keys can sign in. What else this device has saved for the
    /// same account gets the key too, and the user is told of the rest.
    private func sshAnswered(over shell: any SSHSessionHandle) {
        // Show Windows can finish the sign-in without bringing Files back.
        let wasStarting = sshStartup != nil
        sshStartup = nil
        defer { if wasStarting { showPendingFileNotices() } }
        guard !computer.isDemo, let name = keyOnItsWay, let key = dependencies.ladder.ssh?.keys.key(named: name),
              let check = WindowSetup.commandAsking(whetherOnly: key)
        else { return }
        keyCheck = Task { [weak self] in
            let output = try? await shell.run(check)
            guard let self, !Task.isCancelled else { return }
            self.keyCheck = nil
            guard let output, String(decoding: output, as: UTF8.self).contains(WindowSetup.onlyKeys),
                  self.keyOnItsWay == name
            else { return }
            self.keyOnItsWay = nil
            self.passOn(keyNamed: name)
        }
    }

    private func passOn(keyNamed name: String) {
        guard let repository = dependencies.repository else { return }
        let keys = dependencies.ladder.ssh?.keys
        let account = computer.tunnelUsername.isEmpty
            ? prompts.knownCredentials(for: .remoteDesktop(host: ""))?.username ?? "" : computer.tunnelUsername
        var left: [String] = []
        for var other in repository.records().map(\.configuration) where other.id != computer.id {
            let hasPassword = { [secrets = dependencies.secrets] in
                secrets.hasSecret(for: .sshPassword(for: other, server: $0))
            }
            if other.tunnelServer.port == computer.tunnelServer.port, !other.sshHosts.isDisjoint(with: computer.sshHosts) {
                if let own = other.tunnel.keyName, keys?.key(named: own) != nil { continue }
                if other.tunnelUsername.isEmpty || other.tunnelUsername == account {
                    other.tunnel.keyName = name
                    repository.save(other, now: dependencies.clock.now)
                } else if other.tunnel.isEnabled || hasPassword(other.tunnelServer) {
                    left.append(repository.shownName(of: other))
                }
            } else if !other.tunnelServerIsComputer, computer.sshHosts.contains(other.host.lowercased()),
                      hasPassword(other.fileAccessTarget.server) {
                left.append(repository.shownName(of: other))
            }
        }
        guard !left.isEmpty else { return }
        keyNotice = SessionBanner(
            kind: .information, title: String(localized: "Password Sign-In over SSH Is Off", bundle: #bundle),
            message: String(localized: "In MiniBook, this affects \(left.map { "“\($0)”" }.formatted(.list(type: .and))). Add an SSH key for that account to keep using SSH there.", bundle: #bundle), needsAttention: true
        )
        showPendingFileNotices()
    }

    @ObservationIgnored private var keyNotice: SessionBanner?

    @ObservationIgnored private var waitingForFileNotice = false

    /// Show Windows can still report a failure after sign-in. A picker or question can outlast Files.
    private var fileNoticeMustWait: Bool {
        (keyNotice == nil && keyHasPriority) || isOpeningWindows || prompts.pending != nil
            || controls.hasTitlePanel || uiState.asksBeforeLoginPassword || fileDrags.remoteDrag != nil
    }

    /// Files can give way to setup or a tool and never reopen. Retry when any of them finishes.
    func showPendingFileNotices() {
        guard keyNotice != nil || fileDrags.hasLostDrops,
              session?.state.isDisconnected == false, phase == .connected, !isInBackground, banner?.comesFirst != true,
              !uiState.isFilesPresented, uiState.presentedTool == nil, filesReturn == nil,
              windowSetup == nil, sshStartup == nil
        else { return }
        // Only the drop's wait expires. A later answer can still warn about other accounts.
        if keyHasPriority, keyWait == nil, fileDrags.hasLostDrops {
            keyWait = Task { [weak self, clock = dependencies.clock] in
                try? await clock.sleep(for: HyprlandDesk.patience)
                if !Task.isCancelled { self?.keyHasPriority = false }
            }
        }
        if fileNoticeMustWait {
            guard !waitingForFileNotice else { return }
            waitingForFileNotice = true
            _ = withObservationTracking { fileNoticeMustWait } onChange: { [weak self] in
                Task { @MainActor in
                    self?.waitingForFileNotice = false
                    self?.showPendingFileNotices()
                }
            }
            return
        }
        if let keyNotice {
            self.keyNotice = nil
            show(keyNotice)
        } else {
            fileDrags.mentionLostDrops()
        }
    }

    /// Ends the setup with its key chosen for the computer, which serves Files and later sessions too.
    private func takeWindowSetupCommand() -> String? {
        guard let setup = windowSetup, let command = setup.command, let name = setup.key else { return nil }
        windowSetup = nil
        // Another window may have chosen another key, or another server that this one isn't for.
        if !computer.isDemo, let repository = dependencies.repository, var saved = savedComputer,
           saved.tunnelServer == computer.tunnelServer, saved.tunnel.keyName == computer.tunnel.keyName {
            saved.tunnel.keyName = name
            repository.save(saved, now: dependencies.clock.now)
        }
        if setup.need == .ssh { keyOnItsWay = name }
        computer.tunnel.keyName = name
        prompts.computer = computer
        files.chooseKey(named: name)
        return command
    }

    private func cancelWindowSignIn() {
        windowSignIn?.task?.cancel()
        if windowSignIn?.isOwn == true, files.isSigningIn { files.signOut() }
        windowSignIn = nil
        showPendingFileNotices()
    }

    /// Brings back windows the user left showing, when there is a strip to show them. It may have to
    /// ask them something, which waits for the app to be on screen.
    private func reopenWindows() {
        guard !isInBackground, mayReopenWindows, wantsWindows, offersWindows, !showsWindows else { return }
        // The user is setting SSH up, and says when to connect.
        guard windowSetup == nil, sshStartup == nil else { return }
        openWindows(isRequested: false)
    }

    /// A sign-in under way could go on to ask for something with nobody there. One that has asked
    /// already waits with its question, as someone may be fetching the password from another app.
    private func holdWindowSignIn() {
        guard windowSignIn?.isOwn == true, files.isSigningIn, prompts.pending == nil else { return }
        cancelWindowSignIn()
        mayReopenWindows = true
    }

    /// The connection borrowed for windows is gone, most often since the app was away. Windows that
    /// had worked on it are opened again, and so are those kept from before a reconnect, which may
    /// have been lost along with the session. One just opened that never worked would only fail again.
    private func windowConnectionLost(_ loss: DeskLoss, worked: Bool) {
        // The tunnel's carries the session, which notices for itself.
        guard files.isSignedIn else { return }
        // A file on its way is better evidence than one command without an answer.
        if loss == .silent, transfers.hasActivity { return }
        if worked { mayReopenWindows = true }
        files.signOut()
        reopenWindows()
    }

    /// Shows a workspace: over SSH where there is a connection, which reaches every workspace and
    /// answers with its windows, and otherwise with its shortcut.
    public func goToWorkspace(_ number: Int) {
        guard takesKeys else { return }
        if desk.state != nil {
            desk.focus(workspace: number)
        } else if let shortcut = OmarchyShortcut.workspace(number) {
            perform(shortcut)
        }
    }

    public func focusWindow(_ window: HyprlandState.Window) {
        guard takesKeys else { return }
        desk.focus(window)
    }

    /// Moves a window to another workspace of the desktop as it was shown, without following it.
    public func moveWindow(_ window: HyprlandState.Window.ID, toWorkspace number: Int, on shown: HyprlandState) {
        guard acceptsInput else { return }
        desk.move(window, to: number, on: shown)
    }

    /// Brings a window no monitor shows to the workspace on screen.
    public func bringWindow(_ window: HyprlandState.Window.ID) {
        guard acceptsInput else { return }
        desk.bring(window)
    }

    /// Brings a window that was put away to the workspace on screen.
    public func unhideWindow(_ window: HyprlandState.Window.ID) {
        guard acceptsInput else { return }
        desk.unhide(window)
    }

    public func closeOffScreenWindows(_ windows: [HyprlandState.Window]) {
        guard acceptsInput else { return }
        desk.closeOffScreen(windows)
    }

    /// Presses an Omarchy shortcut. One for a window is asked for over SSH where windows are shown, and
    /// false where none is known to have the focus.
    @discardableResult
    public func perform(_ shortcut: OmarchyShortcut) -> Bool {
        guard takesKeys else { return false }
        if desk.state != nil, let action = shortcut.windowAction {
            guard desk.perform(action) else { return false }
            consumeOneShotModifiers()
            return true
        }
        perform(shortcut.shortcut)
        desk.shortcutSent()
        return true
    }

    // MARK: Apps

    /// A Mac's running apps have a page of the deck. They are asked for over SSH, and without it the
    /// page has the keys that do the same to the app in front. Not for the practice desktop.
    public var showsAppsPage: Bool {
        info != nil && info?.desktopEnvironment != .hyprland && kind?.isMac == true && !computer.observeOnly && !computer.isDemo
    }

    public var hasMacState: Bool { showsAppsPage && macDesk.state != nil }

    /// The app in front on a Mac, while it is known: seen over SSH with the Apps page on screen, and
    /// since the last ⌘Tab.
    public var frontApp: MacState.App? { macDesk.state?.front }

    /// Brings an app of the Mac to the front, showing it again if it was hidden.
    public func switchToApp(_ app: MacState.App.ID) {
        guard acceptsInput else { return }
        cancelQuit()
        macDesk.activate(app)
    }

    public func hideApp(_ app: MacState.App.ID) {
        guard acceptsInput else { return }
        cancelQuit()
        macDesk.hide(app)
    }

    /// Asks an app to quit, as its Quit command would: one with unsaved work asks about it on the Mac.
    public func quitApp(_ app: MacState.App.ID) {
        guard acceptsInput else { return }
        cancelQuit()
        macDesk.quit(app)
    }

    /// Goes to one of the Mac's Spaces, and brings an app to the front there.
    public func goToSpace(_ space: MacMap.Space.ID, bringing app: MacState.App.ID? = nil) {
        guard takesKeys else { return }
        if computer.display == .fitToDevice, let screens = tailRemoteDisplays,
           let map = macDesk.map, map.showsEverySpace, let target = map.display(of: space),
           let id = UUID(uuidString: target.id), screens.physical.contains(id), id != screens.shown {
            let mapped = Set(map.displays.compactMap { UUID(uuidString: $0.id) })
            if mapped.count == map.displays.count, screens.physical.isSubset(of: mapped),
               screens.shown != nil || mapped.count == screens.physical.count + 1 {
                let main = id == screens.primary && target.frame.minX == 0 && target.frame.minY == 0
                show(SessionBanner(
                    kind: .information, title: String(localized: "Space on Another Display", bundle: #bundle),
                    message: main
                        ? String(localized: "To see the Mac’s main display, disconnect, edit this computer, turn off Fit This Device and reconnect.", bundle: #bundle)
                        : String(localized: "This Space is on another display, so MiniBook didn’t switch to it.", bundle: #bundle),
                    needsAttention: true
                ))
                return
            }
        }
        cancelQuit()
        macDesk.go(to: space, bringing: app)
    }

    /// The display whose Space the map of them turns to: the one with the pointer, which is the one shown
    /// here, or the one on the monitor once the pointer has gone across. The Mac's own keys for Spaces act on
    /// that one too. Where it cannot be told which of the Mac's that is, as in one picture of all of them, it is
    /// the first: always the same one, so that nothing done on the others turns the page.
    public func followedDisplay(on map: MacMap) -> MacMap.Display {
        pointerDisplay.flatMap { map.display(shownAs: $0.id, in: layout) } ?? map.displays[0]
    }

    /// Goes to the Space beside the one on screen, on the display with the pointer.
    public func step(_ step: MacSpaceStep) {
        guard acceptsInput else { return }
        if macDesk.map?.canStep == false { return explainSteps() }
        perform(step.shortcut)
    }

    /// The Mac's own shortcuts are the only way to a Space without an app to lead there.
    private func explainSteps() {
        macDesk.stepsExplained()
        show(SessionBanner(
            kind: .information, title: String(localized: "Space Shortcuts Are Off", bundle: #bundle),
            message: String(localized: "To go between Spaces from here, turn on “Move left a space” and “Move right a space” on the Mac, with their usual keys. They’re in System Settings › Keyboard › Keyboard Shortcuts › Mission Control.", bundle: #bundle), needsAttention: true
        ))
    }

    /// After a button away from the page was pressed, which waits for nothing. The Mac is asked only over the
    /// connection the person turned on to see its apps with, and never one made for this.
    private func explainStepsIfOff() {
        guard showsAppsPage else { return }
        let mayAsk = wantsWindows
        Task { [weak self] in
            guard await self?.macDesk.shouldExplainSteps(mayAsk: mayAsk) == true, let self, acceptsInput else { return }
            explainSteps()
        }
    }

    /// Whether the Mac can be put to sleep from here: only over SSH.
    public var canSleepMac: Bool { acceptsInput && macDesk.state != nil && !macDesk.isGoingToSleep }

    /// Puts the Mac to sleep and ends the session. Any connection wakes a sleeping Mac, so nothing is
    /// left open or dialled again until the user connects.
    public func sleepMac() {
        guard canSleepMac, let session else { return }
        let asked = timesAsked
        isWantedAfterSleep = false
        isSleepOnItsWay = true
        // Known from the start: the session can be closed, and another opened, before the Mac has answered.
        let (sleeps, id, clock) = (dependencies.recentSleeps, computer.id, dependencies.clock)
        sleeps.told(id, at: clock.uptime)
        Task { [weak self] in
            var isAsleep = false
            await self?.macDesk.sleep {
                isAsleep = true
                sleeps.told(id, at: clock.uptime)
                // The user has asked for the Mac again since, which wakes it.
                guard let self, self.timesAsked == asked else { return }
                self.endAsleep(session)
                self.connectIfWantedAfterSleep()
            } orElse: {
                guard let self, self.session === session else { return }
                self.show(SessionBanner(
                    kind: .information, title: String(localized: "Couldn’t Put the Mac to Sleep", bundle: #bundle),
                    message: String(localized: "Try again, or choose Sleep from the Mac’s Apple menu.", bundle: #bundle), needsAttention: true
                ))
            }
            if !isAsleep { sleeps.forget(id) }
            guard let self else { return }
            isSleepOnItsWay = false
            // Still up, or back: there is nothing to connect again.
            if isAsleep, case .ended = phase {} else { isWantedAfterSleep = false }
        }
    }

    /// The session goes with the Mac's sleep, and only connecting as the user asks wakes it. In the
    /// background that waits for the return to the app.
    private func connectIfWantedAfterSleep() {
        guard isWantedAfterSleep, !mustNotDial, case .ended = phase else { return }
        reconnect()
    }

    /// The Mac that `asleep` was a session with has been put to sleep. The session may have been lost
    /// meanwhile, and be on its way back, or over with the connection for Files still open.
    private func endAsleep(_ asleep: any RemoteSession) {
        switch phase {
        case .connected where session === asleep: break
        case .connecting, .reconnecting, .ended, .failed: break
        case .connected, .closed: return
        }
        connectTask?.cancel()
        connectTask = nil
        networkWatch?.cancel()
        networkWatch = nil
        attempt += 1
        heldReconnect = nil
        endResuming()
        prompts.cancelPending()
        // First, so that Files does not go on to list what is on a connection of its own.
        files.signOut()
        let ending = session
        if ending != nil {
            releaseAllInput(notifyingRemote: true)
            captureThumbnail()
            tearDownSession()
        }
        fileDrags.cancelPendingDrops()
        let ssh = takeTunnel()
        phase = .ended(.userInitiated)
        Task {
            await ending?.disconnect()
            await ssh?.close()
        }
    }

    /// Whether ``perform(_:)`` would do anything. While the apps are shown, Hide and
    /// Quit act on the app in front over SSH, so they need one that can be hidden or quit.
    public func canPerform(_ shortcut: MacShortcut) -> Bool {
        guard acceptsInput else { return false }
        switch shortcut {
        case .hide, .quit:
            // On the way to another Space, which has another app in front.
            guard macDesk.destination == nil else { return false }
            guard let state = macDesk.state else { return true }
            guard let front = state.apps.first(where: { $0.id == state.frontApp }) else { return false }
            return shortcut == .hide ? !front.isHidden : front.canQuit
        case .appSwitcher, .spotlight, .missionControl:
            return true
        }
    }

    /// Presses a Mac shortcut. Hide and Quit go over SSH to the app shown in front, where apps are shown.
    public func perform(_ shortcut: MacShortcut) {
        guard takesKeys, canPerform(shortcut) else { return }
        switch shortcut {
        case .hide, .quit:
            cancelQuit()
            // The keys would act on whichever app the Mac has brought forward since, unseen here.
            guard let front = macDesk.state?.frontApp else { break }
            shortcut == .hide ? macDesk.hide(front) : macDesk.quit(front)
            return
        case .appSwitcher, .spotlight, .missionControl:
            break
        }
        perform(shortcut.shortcut)
        macDesk.changeSent()
    }

    /// Whether to quit the app in front, asked on the Apps page. Over as soon as another app may be in front.
    public struct QuitQuestion: Sendable, Hashable {
        private let id = UUID()
        public let askedAt = ContinuousClock.now
        /// `nil` where the Mac cannot be asked which it is.
        public let app: MacState.App?

        public func timed(voiceOver: Bool, switchControl: Bool) -> Self? {
            voiceOver || switchControl ? nil : self
        }
    }

    public var quitQuestion: QuitQuestion? {
        guard let question = uiState.askedToQuit, shownPage == .apps, canPerform(.quit),
              question.app == nil ? macDesk.state == nil : question.app?.id == frontApp?.id else { return nil }
        return question
    }

    public func askToQuit() {
        guard shownPage == .apps, canPerform(.quit) else { return }
        uiState.askedToQuit = QuitQuestion(app: frontApp)
    }

    private func cancelQuit() {
        if uiState.askedToQuit != nil { uiState.askedToQuit = nil }
    }

    public func cancelQuit(_ question: QuitQuestion) {
        if uiState.askedToQuit == question { cancelQuit() }
    }

    /// Quits the app that the question named, or none where that is no longer in front.
    public func quit(_ question: QuitQuestion) {
        guard quitQuestion == question else { return }
        if let app = question.app { return quitApp(app.id) }
        settleTouches()
        guard quitQuestion == question else { return }
        cancelQuit()
        guard canSendQuitNow() else { return }
        perform(MacShortcut.quit)
    }

    /// Only an immediate ⌘Q can stand for the answer. Shift or Control would log out or lock the Mac.
    private func canSendQuitNow() -> Bool {
        guard !isPasteOnItsWay else {
            showWaitingForText()
            return false
        }
        guard !isSwitchingApps, keyboard.modifiers.subtracting(.command).isEmpty else {
            show(SessionBanner(kind: .information, title: String(localized: "Quit App", bundle: #bundle),
                               message: String(localized: "Release the modifier keys and finish switching apps. Turn off Caps Lock if it’s on, then tap Quit again.", bundle: #bundle)))
            return false
        }
        return true
    }

    // MARK: User intents — session

    /// Stops a connection attempt, or disconnects, and closes the session.
    public func disconnect() {
        tailRemoteOffer = nil
        prompts.cancelPending()
        connectTask?.cancel()
        connectTask = nil
        attempt += 1
        heldReconnect = nil
        guard let session else {
            close()
            return
        }
        releaseAllInput(notifyingRemote: true)
        captureThumbnail()
        noteDeparture(from: session)
        tearDownSession()
        let ssh = takeTunnel()
        close()
        Task {
            await session.disconnect()
            await ssh?.close()
        }
    }

    /// This device is ending the session, and nothing at the computer.
    private func noteDeparture(from session: any RemoteSession) {
        guard desktopKind == .mac, session.info.backendID != BackendID.tailRemote else { return }
        dependencies.recentDepartures.left(computer.id, mode: session.info.mode, at: dependencies.clock.uptime)
    }

    /// Starts over after a failure or an ended session, as the user asked.
    public func reconnect() {
        startOver(asked: true, withSavedSettings: true)
    }

    /// The user asked for the computer while its session was up or on its way back, from the library, Siri,
    /// a widget or a control. Nothing to do, unless the Mac is on its way to sleep.
    func askedForAgain() {
        if isSleepOnItsWay { isWantedAfterSleep = true }
    }

    /// Starts over. Only when the user asks may a computer that lost its session be woken: a Mac
    /// that stopped answering in a session may have been put to sleep from it.
    ///
    /// `withSavedSettings`: the mode chosen for the last attempt is over.
    private func startOver(asked: Bool, withSavedSettings: Bool = false, withoutTunnel: Bool = false) {
        guard session == nil, connectTask == nil else { return }
        if withSavedSettings {
            modeOverride = nil
            demotion = nil
            bannerAfterReconnect = nil
        }
        if asked {
            owesConnectionFeedback = true
            mayWake = true
            timesAsked += 1
            isWantedAfterSleep = false
        }
        heldReconnect = nil
        endResuming()
        networkRetries = 0
        beginConnecting(reconnectAttempt: nil, withoutTunnel: withoutTunnel)
    }

    private func setSkipsTunnel(_ skips: Bool) {
        guard skips != skipsTunnel, skipsTunnel || computer.tunnel.isEnabled else { return }
        skipsTunnel = skips
        computer.tunnel.isEnabled = !skips
        prompts.computer = computer
    }

    private func settleConnectionFeedback(_ feedback: ConnectionFeedback) {
        guard owesConnectionFeedback else { return }
        owesConnectionFeedback = false
        connectionFeedback = feedback
    }

    /// The ``connectionFeedback`` to play now. Each is given out once.
    public func takeConnectionFeedback() -> ConnectionFeedback? {
        defer { connectionFeedback = nil }
        return connectionFeedback
    }

    /// Carries out a recovery action. Trying again starts from the saved settings; the other actions keep the
    /// mode of the attempt that failed. All go through the saved SSH tunnel but the one that asks not to.
    /// Actions that need the interface (help, Settings) are the caller's to handle; this returns `false` for
    /// those.
    @discardableResult
    public func perform(_ action: RecoveryAction) -> Bool {
        switch action {
        case .retry:
            reconnect()
        case .editCredentials:
            prompts.forgetCredentials()
            startOver(asked: true)
        case .connectWithStandardMode:
            modeOverride = .standard
            startOver(asked: true)
        case .connectWithoutTunnel:
            startOver(asked: true, withoutTunnel: true)
        case .connectWithoutVerifying:
            allowsUnverifiedIdentity = true
            startOver(asked: true)
        case .editConnection:
            wantsEditor = true
            close()
        case .openSystemSettings, .showHelp:
            return false
        }
        return true
    }

    private func close() {
        guard phase != .closed else { return }
        phase = .closed
        fileDrags.cancelPendingDrops()
        setPasswordEntryPresented(false)
        onPictureInPictureRequest?(false)
        waitingBanner = nil
        dismissBanner()
        connectionFeedback = nil
        networkWatch?.cancel()
        networkChanges = nil
        files.sessionEnded()
        savePreferences()
        onClose?(self)
    }

    // MARK: App life cycle

    /// The app is about to stop being active (Control Center, the app switcher, locking, leaving
    /// for another app). Called synchronously from the system's notification: drawing stops before
    /// anything is suspended, because iOS ends an app that draws in the background or while the
    /// device is locked. Nothing may stay pressed on the remote machine either.
    public func sceneDidResignActive() {
        renderer.suspendDrawing()
        externalRenderer.suspendDrawing()
        // Picture in Picture may start from what its layer holds now.
        pictureInPictureFeed.refresh()
        isActive = false
        if sizerTask != nil {
            // A resize asked for just now waits too; the pane is looked at again on return.
            sizerTask?.cancel()
            sizerTask = nil
            paneChangedWhileInactive = true
        }
        // Its next step would press Control again.
        macDesk.endTrip()
        releaseAllInput(notifyingRemote: true)
        captureThumbnail()
    }

    /// The app is active again: drawing resumes, and a pane that changed meanwhile is sized for.
    public func sceneDidBecomeActive() {
        isActive = true
        showPasswordReturn()
        renderer.resumeDrawing()
        externalRenderer.resumeDrawing()
        if !isPictureInPictureActive { pictureInPictureFeed.rest() }
        if paneChangedWhileInactive {
            paneChangedWhileInactive = false
            paneChanged()
        }
        if hasFailedToReachHost {
            // Tailscale can be turned on from Control Center, without leaving the app.
            let before = tailscaleStatus
            updateTailscaleStatus()
            if tailscaleStatus == .connected, before != .connected { startOver(asked: false) }
        }
    }

    public func sceneDidEnterBackground() {
        uiState.endPasswordReturn()
        isInBackground = true
        // By the time the copy is there, something else may be in front.
        if isReadingClipboard { leaveTextField() }
        // The microphone is not left listening for a screen nobody sees, nor a password typed there.
        cancelDictation()
        // The person may be fetching the password from another app.
        if !prompts.isAskingForLockScreenPassword { cancelLoginPassword() }
        // Not even Picture in Picture shows the windows' names.
        for desk in desks { desk.setPaused(true) }
        holdWindowSignIn()
        updateDormancy()
        settlePictureInPicture()
        // Whoever has the device next must pass Face ID again before protected secrets are used.
        prompts.lockProtectedSecrets()
        // Already stopped when the app resigned active; this covers a path that skipped that.
        renderer.suspendDrawing()
        externalRenderer.suspendDrawing()
        clipboard.setActive(false)
    }

    /// Suspends the session when nobody can see it any more, and resumes it when somebody can.
    private func updateDormancy() {
        let isWatched = isPictureInPictureActive && !isPictureInPicturePaused && !isDeviceLocked
        let dormant = isInBackground && !isWatched
        guard dormant != isDormant else { return }
        isDormant = dormant
        guard dormant else {
            onDormancyChanged?()
            wake()
            return
        }
        // The remote pause is asynchronous. Invalidate queued audio and stop the local
        // engine now, even if the connection keeps delivering chunks in the meantime.
        audio.stop()
        if let session { setSuspended(true, session) }
        onDormancyChanged?()
    }

    private func setSuspended(_ suspended: Bool, _ session: any RemoteSession) {
        let previous = suspension
        suspension = Task {
            await previous?.value
            if suspended { await session.suspend() } else { await session.resume() }
        }
    }

    public func sceneWillEnterForeground() {
        let wasInBackground = isInBackground
        isInBackground = false
        // A passcode may have been set or removed in Settings.
        ownerCheck = dependencies.owner.availableCheck
        isDeviceLocked = false
        if wasInBackground {
            sleepingScreen.userArrived(at: dependencies.clock.uptime)
            isRemoteScreenAsleep = false
        }
        clipboard.setActive(true)
        showPendingFileNotices()
        updateDormancy()
        dialHeldReconnect()
        connectIfWantedAfterSleep()
        for desk in desks {
            desk.suspectConnection()
            desk.setPaused(false)
        }
        reopenWindows()
        // The user may have been away to turn on Tailscale, or Wi-Fi.
        if wasInBackground, hasFailedToReachHost { startOver(asked: false) }
    }

    /// Somebody can see the session again. A connection that ended meanwhile is dialled again at
    /// once, and so is one that turns out not to have survived (within ``foregroundRedialWindow``).
    private func wake() {
        if let session { setSuspended(false, session) }
        if let output = session?.capabilities.audio.value {
            audio.start(output.chunks())
        }
        foregroundRedialUntil = dependencies.clock.uptime + Self.foregroundRedialWindow
        dialHeldReconnect()
    }

    private func dialHeldReconnect() {
        guard let attemptsUsed = heldReconnect, !mustNotDial else { return }
        heldReconnect = nil
        foregroundRedialUntil = nil
        beginResuming()
        beginConnecting(reconnectAttempt: attemptsUsed)
    }

    /// Nothing dials while the app is about to be suspended, nor, even with Picture in Picture up,
    /// when the owner may have to be asked for a password or key: iOS asks only in the foreground.
    private var mustNotDial: Bool { isDormant || mayNeedOwnerInForeground }

    private var mayNeedOwnerInForeground: Bool {
        // A session without its tunnel is dialled again through it.
        isInBackground && (prompts.requiresOwner || computer.tunnel.isEnabled || skipsTunnel)
    }

    /// Stops an automatic reconnect under way and leaves it for the return to the app.
    private func holdReconnect() {
        guard let connectTask, case .reconnecting(let shown) = phase else { return }
        connectTask.cancel()
        self.connectTask = nil
        attempt += 1
        prompts.cancelPending()
        heldReconnect = max(0, shown - 1)
    }

    // MARK: Picking up again

    /// How long picking a connection up again may take before the screen says that it is reconnecting.
    static let quietResumeTime: Duration = .seconds(4)

    private func beginResuming() {
        isResuming = true
        resumingTask?.cancel()
        let clock = dependencies.clock
        resumingTask = Task { [weak self] in
            try? await clock.sleep(for: Self.quietResumeTime)
            guard !Task.isCancelled else { return }
            self?.endResuming()
        }
    }

    private func endResuming() {
        resumingTask?.cancel()
        resumingTask = nil
        if isResuming { isResuming = false }
    }

    // MARK: Picture in Picture

    /// Whether leaving the app should put the session in a Picture in Picture window.
    public var startsPictureInPictureAutomatically: Bool {
        hasLivePicture && !computer.isDemo && SessionPreferences(defaults: dependencies.defaults).startsPictureInPicture
    }

    public func setPictureInPictureAvailable(_ available: Bool) {
        if available != isPictureInPictureAvailable { isPictureInPictureAvailable = available }
    }

    /// Whether ``togglePictureInPicture()`` is offered: there has to be a live picture to show.
    public var canTogglePictureInPicture: Bool {
        isPictureInPictureActive || isPictureInPictureAvailable && hasLivePicture
    }

    private var hasLivePicture: Bool { phase == .connected && hasFirstFrame }

    /// Starts Picture in Picture, or ends it.
    public func togglePictureInPicture() {
        onPictureInPictureRequest?(!isPictureInPictureActive)
    }

    /// The Picture in Picture window is about to appear, or has gone. While it is up the session
    /// goes on in the background: pictures, sound, and reconnecting if the connection drops.
    public func pictureInPictureChanged(isActive: Bool) {
        guard isActive != isPictureInPictureActive else { return }
        isPictureInPictureActive = isActive
        isPictureInPicturePaused = false
        pictureInPictureFeed.setLive(isActive)
        if !isActive, self.isActive { pictureInPictureFeed.rest() }
        updateDormancy()
        settlePictureInPicture()
    }

    /// The window's own play and pause button. Paused in the background, the session is treated as
    /// if the window were not there.
    public func setPictureInPicturePaused(_ paused: Bool) {
        guard isPictureInPictureActive, paused != isPictureInPicturePaused else { return }
        isPictureInPicturePaused = paused
        pictureInPictureFeed.setLive(!paused)
        updateDormancy()
        settlePictureInPicture()
    }

    /// After the window appears or plays again, or the app leaves the screen under it: nothing that
    /// happened before may leave it showing a session that cannot go on.
    private func settlePictureInPicture() {
        endStalePictureInPicture()
        if isPictureInPictureActive, mayNeedOwnerInForeground || isInBackground && prompts.pending != nil { holdReconnect() }
    }

    /// The device is locked, or unlocked again. Picture in Picture does not show on a locked device.
    public func deviceLockChanged(isLocked: Bool) {
        isDeviceLocked = isLocked
        updateDormancy()
        settlePictureInPicture()
    }

    /// A window that can only show an old picture goes away, rather than pass for a live one.
    private func endStalePictureInPicture() {
        guard isPictureInPictureActive, !isPictureInPicturePaused else { return }
        switch phase {
        case .failed, .ended, .closed: onPictureInPictureRequest?(false)
        case .reconnecting where heldReconnect != nil: onPictureInPictureRequest?(false)
        case .connecting, .connected, .reconnecting: break
        }
    }

    /// How long after returning to the foreground a dropped connection is dialled again at once.
    static let foregroundRedialWindow = 3.0

    /// The background grace period the app asked iOS for is over: ends the session cleanly, to be
    /// dialled again when the app returns. A suspended app answers nothing, so the Mac would
    /// otherwise hold the virtual display and the High Performance seat, or wait on a connection
    /// iOS soon reclaims anyway (rootshell: 38 of 40 unexpected disconnects were that).
    public func backgroundTimeExpired() async {
        guard isDormant else { return }
        if let session {
            // Nothing is wrong: the screen must not say so when the app comes back.
            isResuming = true
            releaseAllInput(notifyingRemote: false)
            noteDeparture(from: session)
            tailRemoteRetry = TailRemoteBackend.resuming(session)
            tearDownSession()
            let ssh = takeTunnel()
            attempt += 1
            heldReconnect = 0
            // The Mac may be put to sleep before the app returns: see ``mayWake``.
            mayWake = false
            phase = .reconnecting(attempt: 1)
            await session.disconnect()
            await ssh?.close()
        } else {
            holdReconnect()
        }
    }

    public func dismissBanner() {
        bannerTask?.cancel()
        banner = nil
        showPendingFileNotices()
        if banner == nil, let (waiting, until) = waitingBanner {
            waitingBanner = nil
            if dependencies.clock.uptime < until { show(waiting) }
        }
        if banner == nil { isBannerHeld = false }
    }

    /// Keeps the notice up while the person reads or touches it, and one that takes its place under their
    /// finger or focus. Let go of, it stays as long as a new one. `id`: the notice meant, when its view may
    /// be the last to know that it has gone.
    public func setBannerHeld(_ held: Bool, for id: SessionBanner.ID? = nil) {
        guard let banner, id == nil || id == banner.id, held != isBannerHeld else { return }
        isBannerHeld = held
        if held { bannerTask?.cancel() } else { startBannerTimer() }
    }

    /// What to say aloud about ``banner``, once for each: its view can come and go meanwhile.
    public func takeBannerAnnouncement() -> String? {
        guard let banner, banner.id != announcedBanner else { return nil }
        announcedBanner = banner.id
        return banner.spoken
    }

    public func setAudioMuted(_ muted: Bool) {
        isAudioMuted = muted
        audio.isMuted = muted
        savePreferences()
    }

    /// TailRemote uses the High Performance session mode with an SDR stream.
    public var offersHDR: Bool {
        phase == .connected && info?.mode == .highPerformance && computer.backendID != BackendID.tailRemote
    }

    /// Whether a screen that shows the session can show HDR: the window's, or an attached
    /// monitor's. Without one, High Dynamic Range does nothing and is shown off and disabled.
    public var canShowHDR: Bool {
        (0..<max(1, layout.displays.count)).contains { screenShowsHDR(display: $0) }
    }

    /// Whether High Dynamic Range can do anything now: a screen can show HDR and the session can
    /// give HDR pictures (not in the constrained media profile, not on a device that cannot decode
    /// them). The menus show it off and disabled otherwise; the choice itself is kept.
    public var isHDRAvailable: Bool {
        canShowHDR && features.highDynamicRange.isAvailable
    }

    /// Turns High Dynamic Range on or off, for this session and the ones after it. The displays
    /// are asked for again at once.
    public func setHDREnabled(_ enabled: Bool) {
        guard enabled != isHDREnabled else { return }
        isHDREnabled = enabled
        savePreferences()
        displaysChangedScreens()
    }

    public func setQuality(_ preset: QualityPreset) {
        guard let control = session?.capabilities.quality.value, control.supportedPresets.contains(preset) else { return }
        quality = preset
        guard let stream = control as? any TailRemoteStreamControl else {
            Task { try? await control.setPreset(preset) }
            return
        }
        // Finish any request already sent before applying the newest screen or menu selection.
        let previous = streamUpdate
        let token = attempt
        streamUpdate = Task { [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled, attempt == token, quality == preset else { return }
            do {
                try await stream.setPreset(preset, viewerFPS: screenFPS)
                if attempt == token { appliedQuality = preset }
            } catch {
                guard !Task.isCancelled, attempt == token, quality == preset else { return }
                quality = appliedQuality
                show(SessionBanner(kind: .information,
                                   title: String(localized: "Couldn’t Change Video Quality", bundle: #bundle), message: ""))
            }
        }
    }

    @discardableResult
    public func perform(_ action: RemoteAction) -> Bool {
        guard takesKeys, let actions = session?.capabilities.remoteActions.value,
              actions.supportedActions.contains(action), canChangeWindows() else { return false }
        finishShortcut()
        Task { try? await actions.perform(action) }
        return true
    }

    /// Raises or lowers the curtain on the remote machine's own screen. `features.isCurtained`
    /// changes only when the machine reports that it did.
    public func setCurtained(_ curtained: Bool) {
        guard let curtain = session?.capabilities.curtain.value else { return }
        Task { try? await curtain.setCurtained(curtained, note: Self.curtainNote) }
    }

    /// What the curtain says to anyone at the remote machine.
    static let curtainNote = String(localized: "This computer is being used remotely.", bundle: #bundle)

    /// Sends the device's clipboard to the remote machine. Reading it this way may make iOS ask
    /// first; the paste control and ⌘V do not.
    public func sendLocalClipboard() {
        Task { await clipboard.sendCurrentContents() }
    }

    // MARK: User intents — view

    public func selectDisplay(_ id: DisplayID) {
        guard layout[id] != nil, id != selectedDisplay?.id else { return }
        prepareToReplacePicture()
        show(display: id, zoom: .fit)
    }

    /// Manual selection and layout fallback retarget the next touch. Edge crossing continues a drag.
    private func prepareToReplacePicture() {
        prepareToChangeDisplay()
        isDevicePictureEarlier = true
        hasFirstFrame = false
        isMonitorPictureEarlier = externalDisplay != nil || externalRenderer.hasFrame
    }

    private func prepareToChangeDisplay() {
        cancelLoginPassword()
        let interrupted = isPasteOnItsWay
        leaveTextField()
        if !interrupted { releaseAllInput() }
    }

    private func show(display id: DisplayID, zoom: ViewportModel.ZoomMode) {
        chosenDisplay = id
        uiState.selectedDisplay = id
        uiState.pointerDisplay = nil
        uiState.viewport.setMode(zoom)
        apply(layout: layout, restartRenderer: true)
    }

    public func setZoomMode(_ mode: ViewportModel.ZoomMode) {
        let viewport = uiState.viewport
        if mode == .fit, viewport.mode != .fit, canRestoreZoom(viewport.scale) {
            zoomBeforeFit = (uiState.selectedDisplay, viewport.mode == .actualSize ? nil : viewport.scale / viewport.fitScale)
        }
        uiState.viewport.setMode(mode)
        pushGeometry()
        savePreferences()
    }

    /// Screen Sharing's "Scale to Fit": on, the picture is fitted to the screen and stays fitted
    /// through every change of size; off, it goes to Actual Size.
    public func setScaleToFit(_ isOn: Bool) {
        setZoomMode(isOn ? .fit : .actualSize)
    }

    /// The zoom strip beside the trackpad runs from the fitted desktop to the pinch limit.
    /// Keep the pixel under the pointer still as the picture grows. On a second display the
    /// pointer's coordinates belong to that display, so zoom around the middle here.
    public func zoomFromTrackpad(to scale: Double) {
        guard scale.isFinite, externalDisplayMode != .externalOnly else { return }
        if scale <= uiState.viewport.fitScale {
            setScaleToFit(true)
        } else {
            zoomAroundPointer(to: scale)
        }
    }

    /// A step on the adjustable Zoom button stops at the ends of the slider, even when
    /// moving the toolbar left the picture smaller than Fit.
    public func stepZoom(increasing: Bool) {
        let viewport = uiState.viewport
        guard increasing ? viewport.scale < viewport.maximumScale : viewport.scale > viewport.fitScale else { return }
        zoomFromTrackpad(to: viewport.scale * (increasing ? 1.25 : 0.8))
    }

    private func zoomAroundPointer(to scale: Double) {
        var viewport = uiState.viewport
        if monitorPointerDisplay == nil {
            viewport.reveal(uiState.pointer)
            viewport.setScale(scale, around: viewport.viewPoint(for: uiState.pointer))
            viewport.reveal(uiState.pointer)
        } else {
            viewport.setScale(scale, around: viewport.availableRect.center)
        }
        guard viewport != uiState.viewport else { return }
        uiState.viewport = viewport
        pushGeometry()
    }

    /// Where the zoom control is, from 0 (the whole desktop) to 1 (the pinch limit). Equal steps
    /// are equal factors, so each doubling takes the same travel even on a very large desktop.
    public var zoomFraction: Double { uiState.viewport.zoomFraction }

    /// Slides the zoom control. Fit and Actual Size hold on to a finger that comes close.
    /// Returns whether it came to rest on one of them with this step.
    @discardableResult
    public func slideZoom(to fraction: Double) -> Bool {
        guard fraction.isFinite, externalDisplayMode != .externalOnly else { return false }
        let before = uiState.zoomMode
        let viewport = uiState.viewport
        let detent = 0.025
        if fraction <= detent {
            guard before != .fit else { return false }
            uiState.viewport.setMode(.fit)
            pushGeometry()
        } else if let actual = viewport.actualSizeFraction, abs(fraction - actual) <= detent {
            guard before != .actualSize else { return false }
            // Zoom around the pointer, and only then name it.
            zoomAroundPointer(to: viewport.actualSizeScale)
            uiState.viewport.setMode(.actualSize)
        } else {
            zoomAroundPointer(to: viewport.scale(atZoomFraction: fraction))
        }
        return uiState.zoomMode != before && uiState.zoomMode != .free
    }

    /// Only the detent where the finger lifted is a preference.
    public func finishSlidingZoom() {
        if uiState.zoomMode != .free { savePreferences() }
    }

    /// The zoom control was tapped: from the whole desktop to the last zoom, and back.
    public func toggleZoom() {
        guard externalDisplayMode != .externalOnly else { return }
        let viewport = uiState.viewport
        let previous = zoomBeforeFit.flatMap { $0.display == uiState.selectedDisplay ? $0 : nil }
        let restoreActualSize = previous != nil && previous?.factor == nil && canRestoreZoom(viewport.actualSizeScale)
        if viewport.mode != .fit, isDistinctFromFit(viewport.scale) {
            setScaleToFit(true)
        } else if let factor = previous?.factor, canRestoreZoom(viewport.fitScale * factor) {
            zoomAroundPointer(to: viewport.fitScale * factor)
        } else if restoreActualSize || viewport.actualSizeFraction != nil {
            zoomAroundPointer(to: viewport.actualSizeScale)
            setZoomMode(.actualSize)
        } else {
            // A desktop made to this screen's size is at Actual Size already.
            zoomFromTrackpad(to: viewport.fitScale * 2)
        }
    }

    private func isDistinctFromFit(_ scale: Double) -> Bool {
        abs(scale / uiState.viewport.fitScale - 1) > 0.02
    }

    /// A resize can put a saved zoom below the new minimum, leaving it indistinguishable from Fit.
    private func canRestoreZoom(_ scale: Double) -> Bool {
        let viewport = uiState.viewport
        let reachable = min(max(scale, viewport.minimumScale), viewport.maximumScale)
        return isDistinctFromFit(reachable)
    }

    /// The last free zoom, as a multiple of the fitted desktop's scale. `nil`: Actual Size.
    @ObservationIgnored private var zoomBeforeFit: (display: DisplayID?, factor: Double?)?

    public func setInputMode(_ mode: InputMode) {
        // With the picture on the monitor, a finger on the device cannot point at anything.
        guard mode != uiState.inputMode, externalDisplayMode != .externalOnly else { return }
        cancelGestures()
        uiState.inputMode = mode
        savePreferences()
    }

    public func toggleInputMode() {
        setInputMode(uiState.inputMode == .touch ? .trackpad : .touch)
    }

    /// What the keyboard control shows at the bottom of the screen. Kept for the next session.
    public func setInputPanel(_ panel: InputPanel) {
        let isFromMore = uiState.isMoreOpen && !uiState.isApplyingPanel
        if isFromMore { controls.dropMore() }
        defer { if isFromMore { uiState.letMoreGiveWay() } }
        guard !computer.observeOnly, panel != uiState.inputPanel else { return }
        // Folded like a laptop the lower pane holds the trackpad or the Mac keyboard, nothing else.
        // Switching between those two is about that pane only: unfolded, what was there before
        // comes back, and what the keyboard control brings up is as it was. The next fold brings
        // the choice back.
        guard InputPanel.choices(docked: uiState.isDeckDocked).contains(panel) else { return }
        cancelGestures()
        if panel != .systemKeyboard {
            commitMarkedText()
            keyboardClosed()
        }
        let closed = panel == .hidden ? uiState.openPanel : nil
        updateTrackpadFit(for: panel)
        uiState.inputPanel = panel
        keepOnScreen(closed)
        if panel != .hidden, !uiState.isDeckDocked { lastShownPanel = panel }
        if uiState.isDeckDocked { saveDeckPage() } else { savePreferences() }
        reopenWindows()
    }

    private func keepOnScreen(_ panel: DeckSurface?) {
        guard let time = dependencies.panelClosingTime, !uiState.isDeckDocked else { return }
        panelClosing?.cancel()
        uiState.closingPanel = panel
        guard panel != nil else { return }
        panelClosing = Task { [weak self] in
            try? await Task.sleep(for: time)
            if !Task.isCancelled { self?.uiState.closingPanel = nil }
        }
    }

    /// The keyboard control was pressed: it shows the last panel shown (or the one chosen in
    /// Settings) and hides it again. Folded like a laptop, where the lower pane is always in use, it
    /// switches between the trackpad and the Mac keyboard. Its menu chooses any of them.
    public func toggleInputPanel() {
        setInputPanel(inputPanelAfterToggle)
    }

    /// What ``toggleInputPanel()`` would show: the menu bar puts the keyboard control's shortcut
    /// beside that choice.
    public var inputPanelAfterToggle: InputPanel {
        if uiState.isDeckDocked {
            uiState.inputPanel.docked == .trackpad ? .deckKeyboard : .trackpad
        } else {
            uiState.inputPanel == .hidden ? lastShownPanel : .hidden
        }
    }

    /// The layout docked the deck beside the remote display (a device folded like a laptop), or
    /// stopped doing so. The deck has its own controls. Leave the flat layout preferences alone.
    public func setDeckDocked(_ docked: Bool) {
        guard docked != uiState.isDeckDocked else { return }
        cancelGestures()
        uiState.isDeckDocked = docked
        if docked {
            inputPanelBeforeDocking = chosenPanel
            // Read at each fold: the choice may have been made in another window since this one opened.
            let chosen = (savedDefaults.map(SessionPreferences.init(defaults:)) ?? inputPreferences).dockedInputPanel
            uiState.inputPanel = foldsToWorkspaceMap ? .trackpad : chosen ?? uiState.inputPanel.docked
            reopenWindows()
        } else {
            if let before = inputPanelBeforeDocking {
                inputPanelBeforeDocking = nil
                updateTrackpadFit(for: before)
                uiState.applyPanel { uiState.inputPanel = before }
                putKeyboardAwayIfUnasked()
            }
        }
    }

    /// One step from a keyboard or a zoomed view to just the fitted Mac.
    public func showDesktopOnly() {
        guard uiState.canShowDesktopOnly else { return }
        setInputPanel(.hidden)
        setZoomMode(.fit)
        setFullScreen(true)
        setControlsCollapsed(true)
    }

    /// Full screen hides system bars. A folded device already dedicates its upper pane to the Mac.
    public func setFullScreen(_ fullScreen: Bool) {
        // In a window the session is always full screen; there is nothing to enter or leave, and
        // the choice kept for sessions that have the whole screen stays as it is.
        guard !uiState.isWindowed, !uiState.isDeckDocked, fullScreen != uiState.isFullScreen else { return }
        uiState.isFullScreen = fullScreen
        savePreferences()
    }

    /// The app's window stopped filling the screen, or fills it again (iPad). Reported by the view
    /// layer. Windowed, the session shows full screen at the window's size and follows its resizes.
    public func setWindowed(_ windowed: Bool) {
        guard windowed != uiState.isWindowed else { return }
        uiState.isWindowed = windowed
    }

    /// The toolbar's keys have gone, and with them the fingers on them.
    public func cancelToolbarKeys() { apply(deckTouches.cancelBar(at: dependencies.clock.uptime)) }

    /// Folds the control strip into its handle, or opens it again. Kept for the next session.
    public func setControlsCollapsed(_ collapsed: Bool) {
        guard uiState.canShowDesktopOnly else { return }
        uiState.areControlsCollapsed = collapsed
        savePreferences()
    }

    /// Only a deliberate move changes the saved position, including when other sessions are open.
    /// `columnEdge`: the edge with a free column, if there is one now.
    public func moveControls(to position: ControlStripPosition, columnEdge: DisplayEdge? = nil, pose: ToolbarPose = .upright) {
        guard !uiState.isDeckDocked else { return }
        uiState.toolbarPlaces[pose, default: ToolbarPlace()].move(to: position, columnEdge: columnEdge)
        guard let savedDefaults else { return }
        var preferences = SessionPreferences(defaults: savedDefaults)
        preferences.toolbarPlaces[pose, default: ToolbarPlace()].move(to: position, columnEdge: columnEdge)
        preferences.save(to: savedDefaults)
    }

    /// The edge of the trackpad beside the desktop was dragged. `nil` is the usual width again. Saved once
    /// the finger lifts.
    public func setSidePanelWidth(_ width: Double?, isFinal: Bool = true) {
        if uiState.isSidePanelDragged == isFinal { uiState.isSidePanelDragged = !isFinal }
        if uiState.sidePanelWidth != width { uiState.sidePanelWidth = width }
        if isFinal { fittedPanelWidth = width }
        guard isFinal, let savedDefaults else { return }
        var preferences = SessionPreferences(defaults: savedDefaults)
        preferences.sidePanelWidth = width
        preferences.save(to: savedDefaults)
    }

    /// Keep the moving edge local. Only the release changes the saved height and the display request.
    public func setBottomPanelHeight(_ height: Double?, isFinal: Bool = true) {
        let before = uiState.draggedPanelHeight ?? uiState.bottomPanelHeight
        // The trackpad moves under any finger that is on it.
        defer { if (uiState.draggedPanelHeight ?? uiState.bottomPanelHeight) != before { cancelGestures() } }
        guard isFinal else {
            uiState.draggedPanelHeight = height
            return
        }
        uiState.draggedPanelHeight = nil
        uiState.bottomPanelHeight = height
        // A deliberate resize can use capabilities learned after the panel opened.
        if trackpadFit != nil { updateTrackpadFit(for: .trackpad, refresh: true) }
        guard let savedDefaults else { return }
        var preferences = SessionPreferences(defaults: savedDefaults)
        preferences.bottomPanelHeight = height
        preferences.save(to: savedDefaults)
    }

    public func finishBottomPanelDrag() {
        if let height = uiState.draggedPanelHeight { setBottomPanelHeight(height) }
    }

    public func setBottomPanelResizable(_ resizable: Bool) {
        uiState.isBottomPanelResizable = resizable
        if !resizable { uiState.draggedPanelHeight = nil }
    }

    /// The pointer goes on by itself after a flick on a trackpad.
    public var glidesPointer: Bool { deckTrackpad.configuration.pointerMomentum > 0 }

    /// Settings can change while a session is open behind the library.
    public func reloadPointerSettings() {
        guard let savedDefaults else { return }
        let stored = SessionPreferences(defaults: savedDefaults)
        stageTrackpad.configuration.pointerSpeed = stored.pointerSpeed
        stageTrackpad.configuration.pointerMomentum = stored.pointerMomentum
        deckTrackpad.configuration.pointerSpeed = stored.pointerSpeed
        deckTrackpad.configuration.pointerMomentum = stored.pointerMomentum
    }

    public func setFilesPresented(_ presented: Bool) {
        guard !presented || uiState.presentedTool == nil && windowSetup == nil else { return }
        if presented {
            uiState.endPasswordReturn()
            cancelDictation()
        }
        uiState.isFilesPresented = presented
        showPendingFileNotices()
    }

    /// A session tool needs the keyboard and an unobstructed sheet presentation.
    public func canPresent(_ tool: SessionTool) -> Bool {
        phase == .connected && (tool == .gestureGuide || acceptsInput) && uiState.presentedTool == nil
            && !uiState.isFilesPresented && !uiState.keepsKeysHere && prompts.pending == nil
            && windowSetup == nil
    }

    /// Let go of any remote modifiers and gestures before the sheet gets keyboard focus.
    public func setPresentedTool(_ tool: SessionTool?) {
        guard tool != uiState.presentedTool else { return }
        if let tool {
            guard canPresent(tool) else { return }
            cancelDictation()
            releaseAllInput()
        }
        uiState.presentedTool = tool
        if tool == nil { showPendingFileNotices() }
    }

    /// Send only on explicit confirmation and never after this connection has ended.
    public func submitComposedText(_ text: String) {
        guard uiState.isComposingText, acceptsInput, !text.isEmpty else { return }
        setPresentedTool(nil)
        enter(text)
    }

    /// Shows or hides the field for a password to type at the remote machine. The field takes the
    /// keyboard from the remote display, so whatever is held there is let go of first.
    public func setPasswordEntryPresented(_ presented: Bool) {
        guard presented != uiState.isPasswordEntryPresented, !presented || !uiState.asksBeforeLoginPassword, (acceptsInput && uiState.presentedTool == nil) || !presented else { return }
        if presented {
            // The field has the keyboard, and the room it is in.
            controls.dropMore()
            cancelDictation()
            cancelLoginPassword()
            releaseAllInput()
        } else {
            keysReturn = dependencies.clock.uptime + Self.keysOnTheirWay
        }
        entryTarget?.place?.cancel()
        entryTarget = presented ? passwordTarget() : nil
        uiState.passwordEntryStop = nil
        uiState.isPasswordEntryPresented = presented
        keepsKeysHereChanged()
    }

    /// The other choice of ``unlockOffer``.
    /// - Parameter offer: What the button was shown for. If the offer has changed under the finger, nothing happens.
    public func enterPassword(for offer: UnlockOffer) {
        guard isStillOffered(offer) else { return }
        setPasswordEntryPresented(true)
    }

    private func isStillOffered(_ offer: UnlockOffer) -> Bool {
        unlockOffer.map { $0.reason == offer.reason && $0.request == offer.request } ?? false
    }

    /// How long keys may still be on their way that were meant for the password field, in seconds.
    nonisolated static let keysOnTheirWay = 0.5

    /// Keys are the password field's or a question's, or may still be meant for it.
    public var holdsKeysBack: Bool { uiState.keepsKeysHere || dependencies.clock.uptime < keysReturn }

    /// Whether a key or shortcut pressed here goes to the remote machine now, whichever keyboard or button it is on.
    /// Letting go of one always does.
    private var takesKeys: Bool { acceptsInput && !holdsKeysBack }

    /// Whether the finger that lands on `command` now can press it. A key goes by when that was, as those of the deck do, and
    /// anything else by when the finger lifts.
    public func mayPress(_ command: SessionCommand) -> Bool {
        switch command {
        case .key, .modifier: !holdsKeysBack
        default: true
        }
    }

    private func updateKeysReturn() { deckTouches.keysReturn = uiState.keepsKeysHere ? .infinity : keysReturn }

    /// Something here took the keys or gave them back. The fingers that are on some go by that.
    private func keepsKeysHereChanged() {
        updateKeysReturn()
        scheduleTimer()
    }

    /// The password field can't go on, whatever the person is typing: it is emptied and takes nothing more, but
    /// keeps the keyboard until they put it away. The rest would otherwise go to the desktop.
    public func stopPasswordEntry(_ stop: PasswordEntryStop) {
        guard uiState.isPasswordEntryPresented, uiState.passwordEntryStop == nil else { return }
        entryTarget?.place?.cancel()
        entryTarget = nil
        uiState.passwordEntryStop = stop
    }

    private func passwordTarget() -> PasswordTarget {
        PasswordTarget(reason: passwordRequest, changes: lockedScreenChanges, notices: secureInputNotices, place: fieldPlace())
    }

    private func fieldPlace() -> Task<FieldPlace, Never>? {
        guard canAskWhetherLocked else { return nil }
        // The app shown when the person chose comes first. The Mac's answer may be later.
        return Task { [macDesk, user = prompts.loginUsername, shown = macDesk.shownFront] in
            let now = await macDesk.consoleAndFront(for: user, within: Self.lockPatience, while: { !Task.isCancelled })
            return FieldPlace(now.console, app: shown ?? now.app)
        }
    }

    /// What the password field holds is sent: typed at the remote machine, and the field goes. One entered for a
    /// request of the remote machine is typed only if that is still there, and Return is never pressed.
    public func submitPasswordEntry(_ password: String) {
        handleArrivedEvents()
        guard uiState.isPasswordEntryPresented, uiState.passwordEntryStop == nil else { return }
        let target = entryTarget
        entryTarget = nil
        keysReturn = dependencies.clock.uptime + Self.keysOnTheirWay
        uiState.isPasswordEntryPresented = false
        keepsKeysHereChanged()
        guard let target else { return showNotTyped() }
        guard isStillAsked(target) else { return showNotTyped(for: target.reason) }
        guard !isPasteOnItsWay else { return showWaitingForText() }
        guard target.reason != .lockScreen, canAskWhetherLocked else { return typePassword(password) }
        fill(password, for: target)
    }

    /// Whether what the remote machine says by itself is still what it was.
    private func isStillAsked(_ target: PasswordTarget) -> Bool {
        guard passwordRequest == target.reason else {
            // A field said to have focus before then is only now sure to keep it.
            return target.reason == nil && passwordRequest == .passwordField && secureInputNotices == target.notices
        }
        return switch target.reason {
        // A lock screen's own field may close and open again meanwhile.
        case .lockScreen: true
        case .passwordField: lockedScreenChanges == target.changes
        case nil: secureInputNotices == target.notices
        }
    }

    /// The Mac is asked right before typing: the same app must be in front, and its field still there if it told of one.
    private func fill(_ password: String, for target: PasswordTarget) {
        guard let turn = beginLoginPassword(from: .entry) else { return }
        let user = prompts.loginUsername
        isWaitingToTypePassword = true
        Task { [weak self] in
            defer { self?.endLoginPassword(turn) }
            guard let self else { return }
            var isReady = await self.wakeRemote(for: turn)
            if isReady, target.reason == nil {
                let place = await target.place?.value
                isReady = await self.isTheSame(place, nil, console: self.readyLockScreen(as: user, for: turn), turn: turn)
            } else if isReady {
                isReady = await self.appsField(for: user, asAt: target.place?.value, turn: turn).isTheSame
            }
            self.handleArrivedEvents()
            // Whoever did something else there meanwhile has moved on.
            guard self.loginPasswordTurn == turn, self.acceptsInput, !self.isInBackground else { return }
            self.endLoginPassword(turn)
            guard isReady, self.isStillAsked(target) else { return self.showNotTyped(for: target.reason) }
            guard !self.isPasteOnItsWay else { return self.showWaitingForText() }
            self.typePassword(password)
        }
    }

    private func appsField(for user: String, asAt place: FieldPlace?, turn: PasswordTurn) async -> (isTheSame: Bool, lock: ScreenLock?) {
        let console = await macDesk.console(for: user, within: Self.lockPatience), lock = console?.lock
        // This user's session may be behind the one on the screen, of which this says nothing.
        guard loginPasswordTurn == turn, lock == .field || lock == .elsewhere, place?.lock == nil || place?.lock == lock else { return (false, lock) }
        return (await isInFront(place, console: console, turn: turn), lock)
    }

    /// Whether the Mac's answer now fits what it said when the person chose Login Password.
    private func isTheSame(_ place: FieldPlace?, _ reason: UnlockOffer.Reason?, console: MacConsole.Answer?, turn: PasswordTurn) async -> Bool {
        let lock = console?.lock
        guard let before = place?.lock else {
            guard reason != .lockScreen else { return lock != .unlocked && lock != .field }
            guard reason != .passwordField || lock != .unlocked else { return false }
            return await isInFront(place, console: console, turn: turn)
        }
        guard let lock else { return before.isLocked }
        guard before.isLocked == lock.isLocked, (before == .elsewhere) == (lock == .elsewhere) else { return false }
        guard before != .field || lock == .field else { return false }
        return await isInFront(place, console: console, turn: turn)
    }

    /// Whether the password field and the app in front are still the same. The Mac is asked for both at once, and once
    /// more if it doesn't tell.
    private func isInFront(_ place: FieldPlace?, console: MacConsole.Answer?, turn: PasswordTurn) async -> Bool {
        guard console?.lock.isLocked != true else { return true }
        let place = place ?? FieldPlace(), user = prompts.loginUsername
        for isAgain in [false, true] {
            let answer = await macDesk.consoleAndFront(for: user, within: Self.lockPatience, while: { self.loginPasswordTurn == turn })
            if !isAgain, answer.console == nil, answer.app == nil { continue }
            if place.isConfirmed(by: FieldPlace(answer.console, app: answer.app)) { return true }
            if answer.console != nil, answer.app != nil { return false }
        }
        return false
    }

    /// Nothing chosen for one field is typed into another.
    private func closeEntryIfItsFieldIsGone() {
        guard uiState.isPasswordEntryPresented, let entryTarget, entryTarget.reason == .passwordField, !isStillAsked(entryTarget) else { return }
        stopPasswordEntry(passwordRequest == .lockScreen ? .locked : .fieldClosed)
    }

    private func showNotTyped(for reason: UnlockOffer.Reason? = .passwordField) {
        show(SessionBanner(
            kind: .information, title: String(localized: "Password Not Typed", bundle: #bundle),
            message: reason == .passwordField
                ? String(localized: "The password field on “\(title)” may have changed or closed. Select it again, then enter the password.", bundle: #bundle)
                : String(localized: "“\(title)” may have changed in the meantime. Check where you want the password, then try again.", bundle: #bundle),
            needsAttention: true
        ))
    }

    /// Pins these, in this order, to the toolbar of every computer with this kind of desktop.
    public func setPinnedCommands(_ commands: [SessionCommand]) {
        var pinned = uiState.pinned[desktopKind] ?? PinnedCommands()
        pinned.replaceCommands(with: commands)
        choosePins(pinned)
    }

    /// Goes back to the default ones.
    public func resetPinnedCommands() {
        choosePins(nil)
    }

    public func setKeptButton(_ button: ToolbarButton) {
        let id = button == .panels ? nil : button.id
        uiState.keptButtonIDs[desktopKind] = id
        savedDefaults?.set(id, forKey: ToolbarButton.preferenceKey(desktopKind))
    }

    public func resetToolbar() {
        setKeptButton(.panels)
        resetPinnedCommands()
    }

    private func choosePins(_ pinned: PinnedCommands?) {
        if let id = uiState.keptButtonIDs[desktopKind],
           pinnedCommands.contains(where: { ToolbarButton.pinned($0).id == id }),
           pinned?.commands.contains(where: { ToolbarButton.pinned($0).id == id }) != true {
            setKeptButton(.panels)
        }
        uiState.pinned[desktopKind] = pinned
        if let savedDefaults { PinnedCommands.save(pinned, for: desktopKind, in: savedDefaults) }
    }

    /// A different panel can occupy exactly the same space.
    public struct StagePanel: Equatable, Sendable {
        let page: DeckPage?
        let keyboard: KeyboardChoice?
        let more: Bool
        let password: Bool
        let width: Double?
        let height: Double?
    }

    public var stagePanel: StagePanel {
        let page = deckPage
        return StagePanel(page: page, keyboard: page == .keyboard ? uiState.keyboardChoice : nil,
                          more: uiState.isMoreOpen, password: uiState.isPasswordEntryPresented, width: uiState.sidePanelWidth, height: uiState.bottomPanelHeight)
    }

    /// Reserve a place for Spaces even before the first list of apps arrives.
    private var padContent: SessionLayout.Screen.PadContent {
        if info == nil {
            if kind == .omarchy { return .workspaces }
            guard kind?.isMac == true, !computer.isDemo else { return .trackpad }
            return dependencies.ladder.ssh == nil ? .appNotice : .spaces
        }
        if showsWorkspaceStrip { return .workspaces }
        guard showsAppsPage else { return .trackpad }
        return showsWindows || files.canSignIn || files.isSigningIn || files.isSignedIn ? .spaces : .appNotice
    }

    /// A keyboard can cover the panel without closing it. Docking has its own panel.
    private func updateTrackpadFit(for panel: InputPanel, refresh: Bool = false) {
        guard !uiState.isDeckDocked, computer.display == .fitToDevice else { return }
        if panel == .hidden { trackpadFit = nil }
        guard panel == .trackpad, refresh || trackpadFit == nil else { return }
        let content = padContent
        let row = content == .workspaces || (info == nil ? content != .trackpad && wantsWindows : hasAppRow)
        trackpadFit = TrackpadFit(reaches: uiState.keyboardReaches, keyboards: uiState.keyboardChoices, hasAppRow: row,
                                  content: content, fullScreen: uiState.isFullScreen)
    }

    /// A newly identified Mac needs room for its controls without changing the display already requested.
    public var bottomPanel: SessionLayout.Screen.BottomPanel {
        let content = padContent
        return .init(content: content, height: uiState.draggedPanelHeight ?? uiState.bottomPanelHeight,
                     inlineNotice: trackpadFit != nil && content == .appNotice && !keepsItsOwnSize)
    }

    /// The saved toolbar and the panel the person opened, even while More or the keyboard covers it.
    public func displayPanes(on screen: SessionLayout.Screen, position: ControlStripPosition?, contents: ToolbarContents)
        -> (size: CGSize, alternatives: [CGSize]) {
        guard computer.display == .fitToDevice, let fit = trackpadFit, !uiState.isDeckDocked else {
            return SessionLayout.displayPanes(on: screen, position: position, contents: contents)
        }
        var usual = screen
        let window = ViewSize(width: screen.size.width, height: screen.size.height)
        if let large = uiState.largeScreen {
            // The panel can't always take up the hidden title's share of the screen. Fit at opening or
            // release and keep that target when the title comes and goes.
            if large == .duo, !screen.isWide, !screen.isWindowed, fit.fullScreen {
                usual.safe.top = 0
            }
            let choice = fit.keyboards[large] ?? .keyboard
            usual.hasOwnKeyboard = choice != .system
            usual.keyboardHasRow = usual.hasOwnKeyboard && fit.content == .workspaces
            usual.keyboard = DeckLayout.keyboardReach(in: window, bottomInset: screen.safe.bottom, choice: choice)
        }
        if !usual.hasOwnKeyboard { usual.keyboard = fit.reaches.reach(in: window, bottomInset: screen.safe.bottom) }
        // The clock is visible during connection and can return over a prompt in full screen.
        // Size for the camera end of the column. Drawing still uses the actual occupied span.
        if screen.pose == .shutUpright, let column = screen.column {
            usual.column?.free = min(column.width, column.free.upperBound)..<column.free.upperBound
        }
        usual.padContent = fit.content
        usual.bottomPanel = .init(content: fit.content, height: uiState.bottomPanelHeight)
        let reservesRow = fit.hasAppRow || screen.pose == .shutUpright && fit.content == .spaces
        return SessionLayout.displayPanes(on: usual, position: position, contents: contents, trackpad: true,
                                          hasAppRow: reservesRow, panelWidth: fittedPanelWidth.map { CGFloat($0) })
    }

    /// The stage view's geometry, in its own coordinate space. `safeArea`: what the desktop keeps free of, the toolbar and
    /// the open panel too. `displayPane` and `alternatePanes` include the expanded toolbar at its saved edge
    /// and at other available edges, plus the space reserved for Trackpad or Apps, before any animation.
    ///
    /// `goal` is where an animation of the insets ends. The desktop's own place there is decided once, so it doesn't depend on
    /// the steps between, and each of them shows it nearer.
    public func stageLayoutChanged(size: CGSize, safeArea: ViewInsets, goal: ViewInsets? = nil, deviceScale: Double,
                                   displayPane: CGSize? = nil, alternatePanes: [CGSize] = [], panel: StagePanel? = nil) {
        let shown = uiState.viewport, goal = goal ?? safeArea
        // Moved or zoomed on the way, it goes on from there.
        let last = stageMove.flatMap { $0.shown == shown ? $0 : nil }
        var end = last?.end ?? shown
        let oldPane = stagePane, oldAlternate = self.alternatePanes
        fittedPane = displayPane.map { ViewSize(width: $0.width, height: $0.height) }
        self.alternatePanes = alternatePanes.map { ViewSize(width: $0.width, height: $0.height) }
        let viewSize = ViewSize(width: size.width, height: size.height)
        // During a turn the new window can arrive before the camera column and title have changed sides.
        let previous = shown.viewSize
        if fittedPane != nil, !uiState.isWindowed, !previous.isEmpty, !viewSize.isEmpty,
           (previous.width > previous.height) != (viewSize.width > viewSize.height) {
            windowMovedAt = dependencies.clock.uptime
        }
        let panel = panel ?? stagePanel
        let keepsPlace = end.mode == .free && sizer != nil && stageScreen != nil
        let panelChanged = keepsPlace && (stagedControls.map { $0.panel != panel } ?? false)
        let samePane = !panelChanged && end.viewSize == viewSize
        let movesToolbar = keepsPlace && samePane && uiState.toolbarPlaces != stagedControls?.toolbar
        stagedControls = (uiState.toolbarPlaces, panel)
        var anchor = resizeAnchor.flatMap { samePane && $0.shown == shown ? $0.point : nil }
        if movesToolbar, anchor == nil { anchor = end.resizeAnchor }
        let isCovered = goal != end.safeAreaInsets
        end.viewSize = viewSize
        end.safeAreaInsets = goal
        end.deviceScale = deviceScale
        if movesToolbar, let anchor {
            end.pan(by: end.availableRect.center - end.viewPoint(for: anchor))
        }
        // Moving just the toolbar leaves a deliberate pan away from the pointer alone.
        let pointerMoved = last.map { $0.pointer != uiState.pointer } ?? false
        let followsPointer = uiState.inputMode == .trackpad || panel.page != nil
        let needsReveal = pointerMoved || (isCovered && !movesToolbar)
        if acceptsInput, (panelChanged && isCovered) || (followsPointer && needsReveal) {
            end.reveal(uiState.pointer)
            anchor = nil
        }
        let left = safeArea.distance(to: goal), before = shown.safeAreaInsets.distance(to: goal)
        let viewport = left > 0 && before > 0 && shown.viewSize == end.viewSize ? end.approached(from: shown, left: min(left / before, 1)) : end
        stageMove = left > 0 ? (end, viewport, uiState.pointer) : nil
        resizeAnchor = fittedPane == displayedPane ? nil : anchor.map { ($0, viewport) }
        if viewport != shown {
            uiState.viewport = viewport
            pushGeometry()
        }
        if stagePane != oldPane || oldAlternate != self.alternatePanes || viewport.viewSize != shown.viewSize || viewport.deviceScale != shown.deviceScale {
            paneChanged()
        }
    }

    /// See ``SessionUIState/isSidePanelResizable``.
    public func setSidePanelResizable(_ resizable: Bool) {
        if uiState.isSidePanelResizable != resizable { uiState.isSidePanelResizable = resizable }
    }

    private func pushGeometry() {
        let viewport = uiState.viewport
        let frame = viewport.contentFrame
        let display = selectedDisplay
        renderer.setGeometry(
            RenderGeometry(
                viewSize: CGSize(width: viewport.viewSize.width, height: viewport.viewSize.height),
                deviceScale: viewport.deviceScale,
                contentFrame: CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height),
                remoteScale: display?.scale ?? 1,
                desktopOrigin: PixelPoint(x: Double(display?.frameInDesktop.x ?? 0), y: Double(display?.frameInDesktop.y ?? 0))
            )
        )
    }

    // MARK: Virtual display sizing

    /// The pane a fitted virtual display is sized for: the device's, or the monitor's while the
    /// picture is only there.
    private var stagePane: ViewSize {
        if externalDisplayMode == .externalOnly, let externalScreen { return externalScreen.size }
        return fittedPane ?? uiState.viewport.bounds.size
    }

    private var stagePaneScale: Double {
        if externalDisplayMode == .externalOnly, let externalScreen { return externalScreen.scale }
        return uiState.viewport.deviceScale
    }

    private var stageScreen: ViewSize? {
        externalDisplayMode == .externalOnly || fittedPane == nil ? nil : uiState.viewport.bounds.size
    }

    private func virtualDisplayProposal() -> VirtualDisplaySizer.Proposal? {
        VirtualDisplaySizer.proposal(forPane: stagePane, deviceScale: stagePaneScale, limits: displayLimits, prefersRetina: computer.prefersRetina,
                                     screen: stageScreen, alternatePanes: stageScreen == nil ? [] : alternatePanes)
    }

    private var displayLimits: DisplayConfigurationLimits {
        if computer.backendID == BackendID.tailRemote { return TailRemoteBackend.displayLimits }
        if let limits = session?.capabilities.displayConfiguration.value?.limits { return limits }
        if stageScreen != nil, computer.backendID == BackendID.appleScreenSharing, let kind {
            return AppleScreenSharingBackend.displayLimits(count: 1, usesStrips: kind == .omarchy)
        }
        return DisplayConfigurationLimits(
            maximumVirtualDisplays: 1,
            minimumPointSize: PixelSize(width: 800, height: 600),
            maximumPixelSize: PixelSize(width: 3840, height: 2160),
            canSelectPhysicalDisplays: false
        )
    }

    /// Fit This Device with a secondary display, in a session that has two virtual displays.
    private var hasSecondaryVirtualDisplay: Bool {
        computer.display == .fitToDevice && computer.hasSecondaryDisplay
            && layout.displays.filter { $0.kind == .virtual }.count >= 2
    }

    /// The secondary display: sized for the external display when one is connected, where it is
    /// shown; otherwise like the first, one display switch away on this device.
    private func secondaryDisplayRequest(matching first: VirtualDisplayRequest) -> VirtualDisplayRequest {
        if let screen = externalScreen,
           let proposal = VirtualDisplaySizer.proposal(forPane: screen.size, deviceScale: screen.scale, limits: displayLimits, prefersRetina: computer.prefersRetina) {
            return proposal.request
        }
        return first
    }

    /// Every virtual display the session has, for a first display of `first`.
    private func displayRequests(first: VirtualDisplayRequest) -> [VirtualDisplayRequest] {
        withHDR(hasSecondaryVirtualDisplay ? [first, secondaryDisplayRequest(matching: first)] : [first])
    }

    /// The requests, each asking for HDR when High Dynamic Range is on and the screen that shows its
    /// display can show HDR: the first display is on the session's window, or the monitor in
    /// External Only; the others are on the monitor when there is one, else one display switch away
    /// on the window. (Mirroring shows the first display on the monitor too, which tone-maps it if
    /// it must.) The back end grants HDR only where this device and the Mac take it as well.
    private func withHDR(_ requests: [VirtualDisplayRequest]) -> [VirtualDisplayRequest] {
        requests.enumerated().map { index, request in
            var request = request
            request.wantsHDR = wantsHDR(display: index)
            return request
        }
    }

    /// Whether the display at this position should be HDR; see ``withHDR(_:)``.
    private func wantsHDR(display index: Int) -> Bool {
        computer.backendID != BackendID.tailRemote && isHDREnabled && screenShowsHDR(display: index)
    }

    /// Whether the screen that shows the display at this position can show HDR; see ``withHDR(_:)``.
    private func screenShowsHDR(display index: Int) -> Bool {
        if index == 0 {
            return externalDisplayMode == .externalOnly ? externalScreen?.showsHDR ?? false : windowScreenShowsHDR
        }
        return externalScreen?.showsHDR ?? windowScreenShowsHDR
    }

    /// Asks for these displays, and remembers which of them were asked for in HDR. Requests go out
    /// one at a time, in the order they are made: two at once (a monitor unplugged and the window's
    /// screen changing) must not reach the back end the other way round.
    private func requestDisplays(_ requests: [VirtualDisplayRequest], from configuration: any DisplayConfiguration) {
        requestedHDR = requests.map(\.wantsHDR)
        displayRequestSerial += 1
        let serial = displayRequestSerial
        displayOnItsWay = requests.first
        let proposal = sizer?.lastProposal
        let previous = displayRequestTask
        displayRequestTask = Task {
            // Once the queue drains, the layout is authoritative again.
            defer {
                if serial == displayRequestSerial {
                    displayOnItsWay = nil
                    displayRequestTask = nil
                }
            }
            let applied = await previous?.value
            // Skip superseded requests and pass the last successful one along. A turn away and
            // back while the Mac is resizing should not ask it to make the same displays twice.
            guard !Task.isCancelled, serial == displayRequestSerial, requests != applied else { return applied }
            do {
                try await configuration.setVirtualDisplays(requests)
                if !Task.isCancelled {
                    answeredDisplay = requests.first
                    requestedDisplay = proposal
                }
                return requests
            } catch {
                if serial == displayRequestSerial, !Task.isCancelled {
                    sizer?.markApplied(requestedDisplay)
                    resizeAnchor = nil
                }
                if computer.backendID == BackendID.tailRemote, phase == .connected,
                   serial == displayRequestSerial, !Task.isCancelled {
                    show(SessionBanner(
                        kind: .information,
                        title: String(localized: "Couldn’t Resize the Display", bundle: #bundle),
                        message: String(localized: "TailRemote is still showing the same desktop.", bundle: #bundle)
                    ))
                }
                return nil
            }
        }
    }

    /// The external display came or went: the secondary display takes its size, or the first's again.
    private func resizeSecondaryDisplay() {
        guard hasSecondaryVirtualDisplay, phase == .connected,
              let configuration = session?.capabilities.displayConfiguration.value,
              let first = sizer?.lastProposal?.request ?? requestedDisplay?.request
        else { return }
        requestDisplays(displayRequests(first: first), from: configuration)
    }

    /// A screen that shows a display started or stopped being able to show HDR, or High Dynamic
    /// Range was turned on or off: the displays are asked for again, at the sizes they have. A
    /// resize on its way carries the change instead.
    private func displaysChangedScreens() {
        // Asking again does nothing where the session gives no HDR pictures at all.
        guard phase == .connected, sizer?.nextDeadline == nil, features.highDynamicRange.isAvailable,
              let configuration = session?.capabilities.displayConfiguration.value
        else { return }
        let requests: [VirtualDisplayRequest]
        if computer.display == .fitToDevice {
            guard let first = sizer?.lastProposal?.request ?? requestedDisplay?.request else { return }
            requests = displayRequests(first: first)
        } else {
            // High Performance showing the Mac's own screens: virtual displays like them, made by
            // the back end, which are asked for again as they are.
            let displays = layout.displays
            guard !displays.isEmpty, displays.allSatisfy({ $0.kind == .virtual }) else { return }
            requests = withHDR(displays.map { display in
                let scale = max(1, Int(display.scale.rounded()))
                return VirtualDisplayRequest(pointSize: PixelSize(width: display.pixelSize.width / scale, height: display.pixelSize.height / scale), scale: scale)
            })
        }
        guard requests.map(\.wantsHDR) != requestedHDR else { return }
        requestDisplays(requests, from: configuration)
    }

    /// The session's window is on a screen that can show HDR, or not: reported when the window
    /// appears and whenever it may have moved to another screen (Stage Manager on an extended
    /// display, an iPhone Duo opened or closed). `screen` identifies the screen for as long as the
    /// window is on it, when the caller can tell.
    public func windowScreenChanged(showsHDR: Bool, screen: ObjectIdentifier? = nil, maximumFPS: Int = 60) {
        if screenFPS != maximumFPS {
            screenFPS = maximumFPS
            if computer.backendID == BackendID.tailRemote, phase == .connected { setQuality(quality) }
        }
        if let screen {
            if let windowScreen, windowScreen != screen { windowMovedToAnotherScreen() }
            windowScreen = screen
        }
        isWindowScreenKnown = true
        guard showsHDR != windowScreenShowsHDR else { return }
        windowScreenShowsHDR = showsHDR
        displaysChangedScreens()
    }

    /// Whether a display of the session is showing HDR pictures now.
    public var isShowingHDR: Bool {
        layout.displays.contains(where: \.isHDR)
    }

    /// The pane is sized for no sooner than ``screenChangeSettleTime`` after a move to another screen.
    private func windowMovedToAnotherScreen() {
        windowMovedAt = dependencies.clock.uptime
        paneChanged()
    }

    /// How long after a turn or a move to another screen the pane is first sized for. Opened from
    /// closed into the laptop pose, an iPhone Duo shows the whole inner screen first and reports
    /// the fold 0.3 to 0.45 s later (iOS 27.2 simulator), longer than ``VirtualDisplaySizer``'s
    /// debounce: without the wait the Mac makes a display for the whole screen, then one for the
    /// pane above the fold.
    static let screenChangeSettleTime = 1.0

    /// Suspends until the pane's newest size has been asked for, or found to need no asking; with
    /// `answered`, also until every display request made has been answered or dropped. For tests.
    public func waitUntilPaneIsSizedFor(answered: Bool = false) async {
        await sizerTask?.value
        if answered { _ = await displayRequestTask?.value }
    }

    private func paneChanged() {
        guard sizer != nil, phase == .connected else { return }
        guard isActive else {
            // iPadOS resizes a scene that is not active for its snapshots and the keyboard; the
            // Mac must not follow. The pane is looked at again on return.
            paneChangedWhileInactive = true
            return
        }
        let clock = dependencies.clock
        sizer?.paneChanged(to: stagePane, deviceScale: stagePaneScale, at: clock.uptime, screen: stageScreen,
                           alternatePanes: stageScreen == nil ? [] : alternatePanes)
        sizerTask?.cancel()
        guard var deadline = sizer?.nextDeadline else { return }
        if let windowMovedAt { deadline = max(deadline, windowMovedAt + Self.screenChangeSettleTime) }
        sizerTask = Task { [weak self] in
            try? await clock.sleep(for: .seconds(max(0, deadline - clock.uptime)))
            guard let self, !Task.isCancelled, let configuration = self.session?.capabilities.displayConfiguration.value else { return }
            // A new size, or the one there is: a pane that moved to another screen may need HDR, or
            // no longer have it, at any size.
            let keepsItsSize = self.keepsItsOwnSize
            let proposal = self.sizer?.poll(at: clock.uptime) { !keepsItsSize && !self.isCloseEnough($0) }
            if proposal == nil, self.displayOnItsWay == nil { self.resizeAnchor = nil }
            guard let first = self.sizer?.lastProposal?.request ?? self.requestedDisplay?.request else { return }
            let requests = self.displayRequests(first: first)
            guard proposal != nil || requests.map(\.wantsHDR) != self.requestedHDR else { return }
            self.requestDisplays(requests, from: configuration)
        }
    }

    // MARK: External display

    /// The modes the View menu offers: none without a monitor; Both Displays only when the session
    /// has a second display to put there.
    public var availableExternalDisplayModes: [ExternalDisplayMode] {
        guard externalScreen != nil else { return [] }
        return layout.displays.count > 1 ? [.mirror, .externalOnly, .dual] : [.mirror, .externalOnly]
    }

    /// The remote display on the monitor, if MiniBook draws one there.
    public var externalDisplay: RemoteDisplay? {
        guard externalScreen != nil else { return nil }
        switch externalDisplayMode {
        case .mirror: return externalMirrorsPicture ? selectedDisplay : nil
        case .externalOnly: return selectedDisplay
        case .dual: return layout.displays.first { $0.id != selectedDisplay?.id }
        }
    }

    /// A monitor was attached (or its scene resized). `preferredMode` applies when it was not
    /// attached before. `mirrorsPicture`: the system will not mirror this device (no accessory
    /// support), so in `.mirror` MiniBook shows the device's remote display there itself.
    public func externalScreenChanged(_ screen: ExternalScreen, preferredMode: ExternalDisplayMode = .mirror, mirrorsPicture: Bool = false) {
        let isNew = externalScreen == nil
        let resized = externalScreen != screen
        externalScreen = screen
        externalMirrorsPicture = mirrorsPicture
        if isNew {
            let preferredMode = hasSecondaryVirtualDisplay ? .dual : preferredMode
            let available = availableExternalDisplayModes.contains(preferredMode)
            pendingExternalMode = available ? nil : preferredMode
            changeExternalDisplayMode(available ? preferredMode : .mirror)
        } else {
            updateExternalRenderer(restart: false)
            if externalDisplayMode == .externalOnly { paneChanged() }
        }
        if resized { resizeSecondaryDisplay() }
        displaysChangedScreens()
    }

    /// The monitor went away: back to the device alone, with the input mode the user had.
    public func externalScreenDisconnected() {
        guard externalScreen != nil else { return }
        pendingExternalMode = nil
        changeExternalDisplayMode(.mirror)
        externalScreen = nil
        updateExternalRenderer(restart: false)
        resizeSecondaryDisplay()
        displaysChangedScreens()
    }

    /// The user's choice; it replaces whatever was waiting to apply.
    public func setExternalDisplayMode(_ mode: ExternalDisplayMode) {
        pendingExternalMode = nil
        changeExternalDisplayMode(mode)
    }

    private func changeExternalDisplayMode(_ mode: ExternalDisplayMode) {
        let mode = externalScreen == nil || !availableExternalDisplayModes.contains(mode) ? .mirror : mode
        guard mode != externalDisplayMode else {
            updateExternalRenderer(restart: false)
            return
        }
        let wasExternalOnly = externalDisplayMode == .externalOnly
        // Before anything changes: what the fingers down were doing is for the picture that was here, or was not.
        if mode == .externalOnly, acceptsInput, needsMonitorPicture(for: selectedDisplay?.id) {
            prepareToChangeDisplay()
        } else if wasExternalOnly != (mode == .externalOnly) {
            cancelGestures()
        }
        externalDisplayMode = mode
        if mode == .externalOnly, inputModeBeforeExternal == nil {
            inputModeBeforeExternal = uiState.inputMode
            if uiState.inputMode != .trackpad { uiState.inputMode = .trackpad }
        } else if mode != .externalOnly, let previous = inputModeBeforeExternal {
            inputModeBeforeExternal = nil
            if previous != uiState.inputMode { uiState.inputMode = previous }
        }
        updateExternalRenderer(restart: false)
        if wasExternalOnly != (mode == .externalOnly) { paneChanged() }
    }

    private func needsMonitorPicture(for id: DisplayID?) -> Bool {
        let source = externalShownDisplay ?? stoppedMonitorDisplay
        return isMonitorPictureEarlier || source != nil && source != id
    }

    /// Points ``externalRenderer`` at the display the monitor should show.
    private func updateExternalRenderer(restart: Bool) {
        if let pending = pendingExternalMode, phase == .connected, availableExternalDisplayModes.contains(pending) {
            pendingExternalMode = nil
            changeExternalDisplayMode(pending)
            return
        }
        if externalDisplayMode == .dual, layout.displays.count < 2, phase == .connected {
            changeExternalDisplayMode(.externalOnly)
            return
        }
        let target = phase == .connected ? externalDisplay : nil
        if let session, let target, restart || target.id != externalShownDisplay {
            monitorPicture?.cancel()
            externalRenderer.stop()
            if !restart { isMonitorPictureEarlier = needsMonitorPicture(for: target.id) }
            let shown = externalRenderer.frameCount
            externalRenderer.start(frames: session.frames(for: target.id), cursor: session.cursor())
            externalShownDisplay = target.id
            if isMonitorPictureEarlier {
                let token = attempt
                monitorPicture = Task { [weak self, externalRenderer] in
                    await externalRenderer.frame(after: shown)
                    guard let self, self.attempt == token, !Task.isCancelled else { return }
                    self.isMonitorPictureEarlier = false
                    self.pictureArrived()
                }
            }
        } else if target == nil, externalShownDisplay != nil {
            monitorPicture?.cancel()
            externalRenderer.stop()
            stoppedMonitorDisplay = externalRenderer.hasFrame ? externalShownDisplay : nil
            externalShownDisplay = nil
        }
        if let id = uiState.pointerDisplay, !isOnMonitor(id) || layout[id] == nil {
            uiState.pointerDisplay = nil
            if let display = selectedDisplay { uiState.pointer = display.clamping(uiState.pointer) }
            showLocalPointer()
        }
        pushExternalGeometry()
        pictureArrived()
    }

    /// The whole display, fitted to the monitor and centred.
    private func pushExternalGeometry() {
        guard let screen = externalScreen, let display = externalDisplay, !screen.size.isEmpty else {
            externalContentFrame = nil
            return
        }
        let pixels = display.pixelSize
        guard pixels.width > 0, pixels.height > 0 else { return }
        let scale = min(screen.size.width / Double(pixels.width), screen.size.height / Double(pixels.height))
        let width = Double(pixels.width) * scale
        let height = Double(pixels.height) * scale
        let frame = ViewRect(x: (screen.size.width - width) / 2, y: (screen.size.height - height) / 2, width: width, height: height)
        externalContentFrame = frame
        externalRenderer.setGeometry(
            RenderGeometry(
                viewSize: CGSize(width: screen.size.width, height: screen.size.height),
                deviceScale: screen.scale,
                contentFrame: CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height),
                remoteScale: display.scale,
                desktopOrigin: PixelPoint(x: Double(display.frameInDesktop.x), y: Double(display.frameInDesktop.y))
            )
        )
        externalRenderer.setLocalPointer(display.id == pointerDisplay?.id ? uiState.pointer : nil)
    }

    /// A small change in pixel count can still leave wide strips on an iPad. A resize takes a
    /// second or two, so keep the display if it already fits within three points on each side.
    private func isCloseEnough(_ request: VirtualDisplayRequest) -> Bool {
        guard let display = selectedDisplay, display.kind == .virtual else { return false }
        // Against the display on its way, when one is: the layout still shows the one it replaces,
        // and a device turned back to that shape would be left with the other.
        // TailRemote can report the video dimensions without the desktop's backing scale.
        let acceptedScale = computer.backendID == BackendID.tailRemote ? requestedDisplay?.request.scale : nil
        let scale = (displayOnItsWay?.scale ?? acceptedScale).map { Double($0) } ?? display.scale
        if stageScreen != nil, Double(request.scale) != scale { return false }
        let current = displayOnItsWay.map { PixelSize(width: $0.pointSize.width * $0.scale, height: $0.pointSize.height * $0.scale) } ?? display.pixelSize
        let close = Self.isClose(request, to: current)
        guard stageScreen != nil, !current.isEmpty else { return close }
        let pane = stagePane
        func gap(_ size: PixelSize) -> Double {
            let width = Double(size.width), height = Double(size.height)
            let fit = min(pane.width / width, pane.height / height)
            return max(pane.width - width * fit, pane.height - height * fit) / 2
        }
        let strip = gap(current)
        if close { return strip <= 3 || strip <= gap(request.pointSize) }
        // A lower minimum learned at connection time can make a smaller display possible in a
        // narrow window. Keep the sharper one we just asked for if it already fits.
        return strip <= 3
            && current.width >= request.pointSize.width * request.scale && current.height >= request.pointSize.height * request.scale
    }

    private static func isClose(_ request: VirtualDisplayRequest, to current: PixelSize) -> Bool {
        let wanted = PixelSize(width: request.pointSize.width * request.scale, height: request.pointSize.height * request.scale)
        func close(_ a: Int, _ b: Int) -> Bool { abs(a - b) * 100 <= max(a, b) * 8 }
        return close(wanted.width, current.width) && close(wanted.height, current.height)
    }

    /// Whether a computer that is not a Mac answered the last request with another size: it shares a
    /// monitor that stays as it is. Asking again, as when the device turns, would only stop the picture
    /// and start it anew. A request that failed says nothing about the monitor. A Mac makes the display,
    /// and may only have bounded its size.
    private var keepsItsOwnSize: Bool {
        // TailRemote's video can be downscaled or still showing frames from the previous mode.
        guard computer.backendID != BackendID.tailRemote, desktopKind != .mac, displayOnItsWay == nil, !isDisplayReconfiguring,
              let answeredDisplay, let display = layout.displays.first
        else { return false }
        return !Self.isClose(answeredDisplay, to: display.pixelSize)
    }

    // MARK: Touch input

    /// Feeds one platform touch event (all of its touches together) to the right interpreter.
    ///
    /// Touches on the deck are in the coordinates of its surface, as ``DeckLayout`` gives them, and
    /// are judged by what was last given to ``setDeckLayout(_:showsKeys:)``. `hitTested`: the deck's
    /// view was given these touches because ``deckTrackpadClaims(_:)`` claimed each where it landed,
    /// so a new finger is the trackpad's even if that claim has lapsed since. `panel`: what that view shows.
    public func handleTouches(_ samples: [TouchSample], on surface: TouchSurface, hitTested: Bool = false, panel: DeckSurface? = nil) {
        if surface == .deck {
            // A panel that has been closed is on the screen for a moment longer, and takes no new finger.
            let isOpen = panel == nil || uiState.isDeckDocked || uiState.openPanel == panel
            let samples = isOpen ? samples : samples.filter { $0.phase != .began }
            guard !samples.isEmpty else { return }
            updateKeysReturn()
            let effects = deckTouches.admit(samples, tapSlop: inputPreferences.gestureConfiguration.tapSlop, hitTested: hitTested)
            apply(effects)
            return
        }
        // The stage may be using the deck's trackpad, whose own second tap the click waits for.
        if externalDisplayMode != .externalOnly { sendWaitingClick() }
        runTouches(samples, on: surface)
    }

    /// A view of the deck has gone, and these fingers were still down on it. Keys under fingers on the next one
    /// stay down. A trackpad gesture that both share ends, without a click.
    public func deckWentAway(with fingers: some Sequence<Int>) {
        apply(deckTouches.cancel(fingers, at: dependencies.clock.uptime))
    }

    /// Carries out what the deck's touches came to: keys for the remote machine, touches for the
    /// deck's trackpad.
    private func apply(_ effects: [DeckTouchRecognizer.Effect]) {
        for effect in effects {
            switch effect {
            case .trackpad(let samples):
                runTouches(samples, on: .deck)
                if !uiState.hasUsedDeckTrackpad, samples.contains(where: { $0.phase == .ended }) { uiState.hasUsedDeckTrackpad = true }
            case .keyDown(let key): holdDeckKey(key)
            case .modifierTapped(let key): pressDeckKey(key)
            case .keyUp(let key):
                // A key still held would go on repeating without the modifier: ⌘C, then "ccc".
                if case .modifier = key.role { keyRepeat?.cancel() }
                keyUp(key.key)
            }
        }
        if uiState.deckTrackpadGrowth != deckTouches.growth { uiState.deckTrackpadGrowth = deckTouches.growth }
        if uiState.deckPressedKeys != deckTouches.pressedKeys { uiState.deckPressedKeys = deckTouches.pressedKeys }
        if uiState.isAccessoryModifierHeld != deckTouches.holdsBarModifier { uiState.isAccessoryModifierHeld = deckTouches.holdsBarModifier }
        scheduleTimer()
    }

    /// A tap: a modifier latches. Touch and accessibility activation share the same feedback boundary.
    public func pressDeckKey(_ key: MacKeyboardLayout.Key) {
        guard takesKeys else { return }
        if isOmarchyMenuKey(key) {
            // Not through `run`, which settles the deck's touches: this may be one of them.
            press(OmarchyShortcut.menu.shortcut)
            desk.shortcutSent()
        } else if case .modifier(let modifier) = key.role {
            tapModifier(modifier, side: key.modifierSide)
        } else if case .system(let system) = key.role, !keyboard.modifiers.contains(.function) {
            // Once, however long it is held: it does not repeat.
            press(system.shortcut)
        } else {
            guard beginKeyPress(key.key, source: .onScreen) else { return }
        }
        onDeckKey?(key.key)
    }

    /// A finger holds a modifier as a hardware keyboard would, and takes over from its latch: lifting
    /// leaves it off. Every other key is pressed as by a tap, until its key-up.
    private func holdDeckKey(_ key: MacKeyboardLayout.Key) {
        guard case .modifier(let modifier) = key.role, !isOmarchyMenuKey(key) else { return pressDeckKey(key) }
        if takesKeys { hold(modifier, on: key) }
    }

    private func hold(_ modifier: ModifierLatch.Modifier, on key: MacKeyboardLayout.Key) {
        guard acceptsInput else { return }
        if isPasteOnItsWay { return afterPaste { $0.hold(modifier, on: key) } }
        _ = startKeyPress(key.key, source: .onScreen)
        send(updateLatch { $0.setState(.off, for: modifier, side: key.modifierSide) })
        onDeckKey?(key.key)
    }

    /// A finger on a key of the bar above the system keyboard: down, lifted, or taken by the bar's scrolling.
    /// The deck's rules decide what it comes to, so a modifier held there does what it does on the Mac
    /// keyboard. How the finger moves is the scroll's business, so there is no movement to tell.
    public func touchAccessoryKey(_ key: KeyCode, _ phase: TouchSample.Phase) {
        let finger = DeckTouchRecognizer.barFinger(on: key), now = dependencies.clock.uptime
        switch phase {
        case .began:
            guard acceptsInput else { return }
            updateKeysReturn()
            let modifier = ModifierLatch.Modifier.allCases.first { ($0.key ?? .function) == key }
            deckTouches.press(
                MacKeyboardLayout.Key(id: "\(Self.toolbarKeyPrefix)\(key.rawValue)", key: key, role: modifier.map { .modifier($0) } ?? .editing, label: "", accessibilityName: ""),
                finger: finger, at: now
            )
            apply([])
        case .moved: break
        case .ended, .cancelled: apply(deckTouches.lift(finger: finger, cancelled: phase == .cancelled, at: now))
        }
    }

    /// Before anything that did not come from the deck's own touches or the bar's is sent: a modifier under
    /// a finger there goes with it, and nothing done before it is left waiting.
    @discardableResult
    private func settleTouches() -> Bool {
        sendWhatWaits()
        let effects = deckTouches.makeWayForOtherInput(at: dependencies.clock.uptime)
        if !effects.isEmpty { apply(effects) }
        return !effects.isEmpty
    }

    /// Before a key or modifier changes what goes out next: text still being composed and a waiting click were
    /// first, and go without it.
    private func sendWhatWaits() {
        guard !deliveringPaste else { return }
        commitMarkedText()
        sendWaitingClick()
    }

    /// The click of a two-finger tap waits for a possible second tap. A modifier that goes down or up
    /// meanwhile would be missing from it, or be added to it, and anything else sent would overtake it.
    /// Pointing elsewhere calls this first: within its own step the click would let go of its button.
    private func sendWaitingClick() {
        guard !deckTrackpad.isIdle else { return }
        interact(relative: true, fromDeck: true) { deckTrackpad.sendWaitingClick(context: &$0) }
    }

    /// A step of the mouse or the Pencil.
    private func point(_ body: (inout InteractionContext) -> [InteractionEffect]) {
        sendWaitingClick()
        interact(relative: false, body)
    }

    private func runTouches(_ touches: [TouchSample], on surface: TouchSurface) {
        // The rest of a finger that never came down does nothing.
        let samples = touches.filter { $0.phase != .began || !ignoresClicks }
        guard !samples.isEmpty else { return }
        // Touches the system took away let go of a held button, but not by the person's choice.
        if samples.contains(where: { $0.phase == .cancelled }) { fileDrags.inputWillBeReleased(everything: false) }
        // A finger on one trackpad stops the pointer that a flick on the other has sent gliding. The two
        // surfaces share one trackpad when the monitor has the picture.
        if samples.contains(where: { $0.phase == .began }) {
            if surface == .deck {
                if stageTrackpad.stopGlide() { deckTrackpad.catchNextTouch() }
            } else if uiState.inputMode == .touch {
                deckTrackpad.stopGlide()
            } else if externalDisplayMode != .externalOnly, deckTrackpad.stopGlide() {
                stageTrackpad.catchNextTouch()
            }
        }
        run(on: surface) { interpreter, context in interpreter.handle(samples, context: &context) }
    }

    private var ignoresClicks: Bool { dependencies.clock.uptime < clicksReturn }

    /// What the deck under the finger shows: where its keys or its map of workspaces are and which
    /// parts of its surface beside them are trackpad, or, without either, the trackpad alone.
    ///
    /// The deck says so with every touch it asks about or hands over, not when it is laid out.
    /// Folding the device replaces one deck with another, the one going away may be the last to be
    /// laid out, and for a moment the deck can show keys before ``SessionUIState/deckSurface`` does.
    public func setDeckLayout(_ layout: DeckLayout, showsKeys: Bool) {
        deckTouches.regions = layout.trackpadRegions
        deckTouches.keys = layout.keys
        deckTouches.keyFrames = layout.keyFrames
        deckTouches.keyUnit = layout.keyUnit
        deckTouches.menuKey = layout.keyFrames.first { isOmarchyMenuKey($0.key) }?.key.key
        deckTouches.showsKeys = showsKeys
        // Touches on the map are its own.
        deckTouches.acceptsKeys = acceptsInput && !layout.keyFrames.isEmpty
    }

    /// What the page of the docked deck has a key or a button for, so that the toolbar right above it need
    /// not have them too.
    public func setDockedCommands(_ commands: Set<SessionCommand>) {
        if uiState.dockedCommands != commands { uiState.dockedCommands = commands }
    }

    /// Whether a finger landing at `point` of the deck's surface is the trackpad's: anywhere while
    /// the deck shows the trackpad alone or it has grown over the keys, otherwise only beside the keys.
    public func deckTrackpadClaims(_ point: ViewPoint) -> Bool {
        deckTouches.claims(point)
    }

    /// Abandons gestures in progress, releasing any button they hold.
    public func cancelGestures() {
        fileDrags.inputWillBeReleased(everything: false)
        let keyUps = deckTouches.reset()
        for case .keyUp(let key) in keyUps { endKeyPress(key.key, source: .onScreen) }
        if uiState.deckTrackpadGrowth != 0 { uiState.deckTrackpadGrowth = 0 }
        if !uiState.deckPressedKeys.isEmpty { uiState.deckPressedKeys = [] }
        if uiState.isAccessoryModifierHeld { uiState.isAccessoryModifierHeld = false }
        for surface in [TouchSurface.stage, .deck] {
            run(on: surface) { interpreter, context in interpreter.cancel(context: &context) }
        }
    }

    /// A pinch on a trackpad of its own zooms the desktop here. Only a Mac's Screen Sharing takes it for the
    /// app, and until the computer has answered it may be one. A monitor always shows the whole desktop.
    public var zoomsWithTrackpad: Bool { info != nil && desktopKind != .mac && externalDisplayMode != .externalOnly }

    private func run(
        on surface: TouchSurface,
        _ body: (inout any GestureInterpreter, inout InteractionContext) -> [InteractionEffect]
    ) {
        switch (surface, uiState.inputMode) {
        case (.deck, _),
             (.stage, .trackpad) where externalDisplayMode == .externalOnly:
            // The deck always has a trackpad. The stage shares it when the monitor has the picture.
            deckTrackpad.configuration.pinchZoomsView = zoomsWithTrackpad
            interact(relative: true, fromDeck: surface == .deck) { context in
                var interpreter: any GestureInterpreter = deckTrackpad
                defer { deckTrackpad = interpreter as? TrackpadInterpreter ?? deckTrackpad }
                return body(&interpreter, &context)
            }
        case (.stage, .touch):
            if let directTouch {
                interact(relative: false) { context in
                    var interpreter: any GestureInterpreter = directTouch
                    defer { self.directTouch = interpreter as? DirectTouchInterpreter ?? directTouch }
                    return body(&interpreter, &context)
                }
            } else {
                interact(relative: false) { context in
                    var interpreter: any GestureInterpreter = touchInterpreter
                    defer { touchInterpreter = interpreter as? TouchInterpreter ?? touchInterpreter }
                    return body(&interpreter, &context)
                }
            }
        case (.stage, .trackpad):
            interact(relative: true) { context in
                var interpreter: any GestureInterpreter = stageTrackpad
                defer { stageTrackpad = interpreter as? TrackpadInterpreter ?? stageTrackpad }
                return body(&interpreter, &context)
            }
        }
        scheduleTimer()
    }

    /// Runs one interpreter step against the current viewport, pointer and target, then carries out
    /// what it asked for. Shared by touches, the mouse and the Pencil.
    ///
    /// `relative`: the input moves the pointer from where it is (a trackpad), so it goes on with the
    /// display the pointer is on, which may be the one on the monitor. Otherwise the input points at
    /// the device's display, and the pointer comes back to it if the input moved it.
    ///
    /// `fromDeck`: ``deckTouches`` has already settled which modifiers go with it.
    private func interact(relative: Bool, fromDeck: Bool = false, _ body: (inout InteractionContext) -> [InteractionEffect]) {
        let onMonitor = relative ? monitorPointerDisplay : nil
        var context = InteractionContext(
            viewport: onMonitor.map(monitorViewport(for:)) ?? uiState.viewport,
            target: acceptsInput ? PointerTarget(display: onMonitor ?? selectedDisplay, layout: layout) : nil,
            pointer: uiState.pointer,
            buttons: heldButtons,
            modifiers: uiState.modifiers.activeModifiers.union(keyboard.hardwareModifiers)
        )
        if !relative, uiState.pointerDisplay != nil, let display = selectedDisplay {
            context.pointer = display.clamping(context.pointer)
        }
        let startPointer = context.pointer
        let hadButtons = !heldButtons.isEmpty || !pointerInterpreter.heldButtons.isEmpty
        let effects = body(&context)
        heldButtons = context.buttons
        // The monitor's picture is always fitted: what a gesture did to its stand-in is dropped.
        if onMonitor == nil, context.viewport != uiState.viewport { uiState.viewport = context.viewport }
        let broughtBack = !relative && uiState.pointerDisplay != nil
            && effects.contains { if case .input(.pointer) = $0 { true } else { $0 == .pointerMoved } }
        if broughtBack { uiState.pointerDisplay = nil }
        if broughtBack || context.pointer != startPointer, context.pointer != uiState.pointer {
            uiState.pointer = context.pointer
        }
        var pressed = hadButtons
        for effect in effects {
            switch effect {
            case .input(.scroll(var scroll)) where !fromDeck
                && scroll.momentumPhase == .none && (scroll.phase == .began || scroll.phase == .none):
                if settleTouches() { scroll.modifiers = keyboard.modifiers }
                deliver(.scroll(scroll))
            case .input(let event):
                // Mouse, Pencil and finger clicks share this path. Hover and cancelled touches do not press.
                if case .pointer(let pointer) = event, !pointer.buttons.isEmpty {
                    if fileDrags.holdsRemotePointer { continue }
                    if !pressed, !fromDeck { settleTouches() }
                    pressed = true
                }
                deliver(event)
            case .viewportChanged:
                if onMonitor == nil { pushGeometry() }
            case .pointerMoved: showLocalPointer()
            case .feedback(let feedback):
                uiState.noted(feedback, isHolding: !heldButtons.isEmpty)
                onFeedback?(feedback)
            case .pointerPushedPastEdge(let position): pointerPushedPastEdge(to: position)
            case .threeFingerSwipe(let direction): swiped(direction)
            }
        }
        if hadButtons || !effects.isEmpty { showLocalPointer() }
        if pressed, heldButtons.isEmpty, pointerInterpreter.heldButtons.isEmpty { consumeOneShotModifiers() }
    }

    /// Three fingers swiped on a trackpad: what the desktop's own trackpad does, with its
    /// default settings. Omarchy's has these since version 4.6.
    private func swiped(_ direction: SwipeDirection) {
        guard takesKeys else { return }
        guard desktopKind == .omarchy else {
            // Fingers going left bring in the space on the right.
            let id = switch direction {
            case .up: "system.missionControl"
            case .down: "system.appWindows"
            case .left: "system.spaceRight"
            case .right: "system.spaceLeft"
            }
            ShortcutCatalog.shortcut(withID: id)?.events.forEach { deliver($0) }
            return
        }
        switch direction {
        // The other way round from a Mac: right is the next workspace.
        case .left, .right:
            let step = direction == .left ? -1 : 1
            if desk.state != nil { return desk.step(by: step) }
            press(direction == .left ? OmarchyShortcut.previousWorkspace : OmarchyShortcut.nextWorkspace)
        case .up: press(OmarchyShortcut.console)
        case .down: press(OmarchyShortcut.menu.shortcut)
        }
        // Not through `run`, which settles the touches this comes from.
        desk.shortcutSent()
    }

    /// The display on the monitor, while the pointer is on it.
    private var monitorPointerDisplay: RemoteDisplay? {
        uiState.pointerDisplay.flatMap { isOnMonitor($0) ? layout[$0] : nil }
    }

    /// The monitor's view of a display, fitted, as gestures need one to move the pointer by.
    private func monitorViewport(for display: RemoteDisplay) -> ViewportModel {
        guard let screen = externalScreen else { return uiState.viewport }
        return ViewportModel(viewSize: screen.size, contentSize: display.pixelSize, deviceScale: screen.scale, mode: .fit)
    }

    /// A trackpad pushed the pointer past an edge of its display. Across the edge Settings names
    /// (``SessionPreferences/secondaryDisplayEdge``) it goes on to the next display, across the
    /// opposite edge back to the one before, coming in at the same fraction of the way along the
    /// facing edge, with any held button still held. The next display is shown on this device, or,
    /// with Both Displays, stays on the monitor and the pointer moves there.
    private func pointerPushedPastEdge(to position: PixelPoint) {
        guard acceptsInput, let from = pointerDisplay,
              let index = layout.displays.firstIndex(where: { $0.id == from.id })
        else { return }
        let forward = inputPreferences.secondaryDisplayEdge
        let (exit, next): (DisplayEdge, Int)
        if forward.isPassed(by: position, in: from.pixelSize), index + 1 < layout.displays.count {
            (exit, next) = (forward, index + 1)
        } else if forward.opposite.isPassed(by: position, in: from.pixelSize), index > 0 {
            (exit, next) = (forward.opposite, index - 1)
        } else {
            return
        }
        let destination = layout.displays[next]
        // Nothing to point at there until the monitor has its new picture.
        if externalDisplayMode == .dual, destination.id == externalShownDisplay, isMonitorPictureEarlier { return }
        let arrival = exit.opposite.point(at: exit.fraction(of: position, in: from.pixelSize), in: destination.pixelSize)

        if isOnMonitor(destination.id) {
            uiState.pointerDisplay = destination.id
        } else if destination.id == selectedDisplay?.id {
            uiState.pointerDisplay = nil
        } else {
            // A free zoom belongs to the display it was made on.
            show(display: destination.id, zoom: uiState.viewport.mode == .actualSize ? .actualSize : .fit)
        }
        uiState.pointer = arrival
        deliver(.pointer(PointerEvent(display: destination.id, position: arrival, buttons: heldButtons, layoutGeneration: layout.generation)))
        if destination.id == selectedDisplay?.id, uiState.viewport.reveal(arrival) != .zero {
            pushGeometry()
        }
        showLocalPointer()
    }

    // MARK: Mouse, trackpad and Pencil

    /// The system pointer moved over the remote display (hover, or a drag with buttons held).
    public func pointerMoved(to location: ViewPoint) {
        point { pointerInterpreter.move(to: location, context: &$0) }
    }

    /// The complete set of mouse buttons now held.
    public func pointerButtons(_ buttons: PointerButtons, at location: ViewPoint) {
        ignoredButtons.formIntersection(buttons)
        if ignoresClicks { ignoredButtons.formUnion(buttons.subtracting(pointerInterpreter.heldButtons)) }
        point { pointerInterpreter.setButtons(buttons.subtracting(ignoredButtons), at: location, context: &$0) }
    }

    /// A step of a wheel or trackpad scroll. `delta` is in view points.
    public func pointerScrolled(by delta: ViewVector, at location: ViewPoint, phase: ScrollEvent.Phase, isPrecise: Bool = true) {
        point { pointerInterpreter.scroll(by: delta, at: location, phase: phase, isPrecise: isPrecise, context: &$0) }
    }

    /// A trackpad pinch: zooms the view, sends nothing.
    public func pointerMagnified(by factor: Double, at location: ViewPoint) {
        interact(relative: false) { pointerInterpreter.magnify(by: factor, at: location, context: &$0) }
    }

    /// One Apple Pencil sample: the tip is the pointer, touching is the primary button.
    public func pencil(_ sample: TouchSample) {
        guard sample.phase != .began || !ignoresClicks else { return }
        point { pointerInterpreter.pencil(sample, context: &$0) }
    }

    private var nextGestureDeadline: Double? {
        [touchInterpreter.nextDeadline, stageTrackpad.nextDeadline, deckTrackpad.nextDeadline, deckTouches.nextDeadline].compactMap(\.self).min()
    }

    private func scheduleTimer() {
        timerTask?.cancel()
        timerTask = nil
        guard let deadline = nextGestureDeadline else { return }
        let clock = dependencies.clock
        timerTask = Task { [weak self] in
            let wait = deadline - clock.uptime
            if wait > 0 { try? await clock.sleep(for: .seconds(wait)) }
            guard let self, !Task.isCancelled else { return }
            self.timerTask = nil
            let now = clock.uptime
            for surface in [TouchSurface.stage, .deck] {
                self.run(on: surface) { interpreter, context in
                    guard let due = interpreter.nextDeadline, due <= now else { return [] }
                    return interpreter.advance(to: now, context: &context)
                }
            }
            if let due = self.deckTouches.nextDeadline, due <= now {
                self.apply(self.deckTouches.advance(to: now))
            }
        }
    }

    // MARK: Dictation

    /// Live dictation while it runs, or after it has failed until the failure is dismissed.
    public private(set) var dictation: DictationState? {
        didSet {
            if dictationPhase != dictation?.phase {
                dictationPhase = dictation?.phase
                if !isDictating || dictationPhase == .finishing { dismissWaitingForText() }
            }
        }
    }
    /// ``dictation``'s phase, kept apart so that the session's controls are not drawn again at every
    /// word heard.
    public private(set) var dictationPhase: DictationState.Phase?
    @ObservationIgnored private var dictationRun: DictationRun?
    @ObservationIgnored private var dictationTask: Task<Void, Never>?
    @ObservationIgnored private var dictationTimeout: Task<Void, Never>?
    /// Counts runs, so that a late event from an ended run is ignored.
    @ObservationIgnored private var dictationGeneration = 0

    /// Dictation is possible on this device and this session takes input.
    public var offersDictation: Bool { hearsSpeech && acceptsInput }

    /// This device can take dictation, whatever the connection does.
    var hearsSpeech: Bool { dependencies.dictation != nil }

    /// Dictation runs, from starting until its last words settle.
    public var isDictating: Bool {
        switch dictationPhase {
        case .starting, .listening, .finishing: true
        case .failed, nil: false
        }
    }

    /// Nothing else has the keyboard or the screen's attention.
    public var canStartDictation: Bool { !controls.isShortcutsOpen && canStartDictationAfterShortcuts }

    var canStartDictationAfterShortcuts: Bool {
        offersDictation && !isDictating && !remoteAsksForPassword && !controls.hasTitlePanel
            && uiState.presentedTool == nil
            && !uiState.keepsKeysHere && !uiState.isFilesPresented && prompts.pending == nil
            && windowSetup == nil
    }

    /// Spoken words are not typed into a password field or the lock screen, where they would be
    /// hidden as they went in, and a spoken password would be shown in the dictation bar.
    private var remoteAsksForPassword: Bool {
        isRemoteScreenLocked || isLockedAtItsScreen || isRemoteSecureInputActive || secureInputSettling != nil
    }

    /// Starts listening. Each phrase is typed at the remote cursor once the recogniser settles it.
    public func startDictation() {
        guard canStartDictation, let engine = dependencies.dictation, let session else { return }
        cancelDictation()
        // Another window's session gives the microphone up, or the same words would go to both.
        if let other = dependencies.dictationMicrophone.listener, other !== self { other.cancelDictation() }
        dependencies.dictationMicrophone.listener = self
        releaseAllInput()
        dictationGeneration += 1
        let generation = dictationGeneration
        let run = engine.start()
        dictation = DictationState()
        dictationRun = run
        dictationTask = Task { [weak self, weak session] in
            do {
                for try await event in run.events {
                    guard let self, self.dictationGeneration == generation else { return }
                    self.dictationReceived(event, from: session)
                }
                self?.dictationEnded(generation, failure: nil)
            } catch {
                self?.dictationEnded(generation, failure: error as? DictationFailure ?? .interrupted)
            }
        }
    }

    /// Closes the microphone. Words already heard are typed once they settle, briefly; a failure is
    /// dismissed.
    public func stopDictation() {
        guard let state = dictation else { return }
        switch state.phase {
        case .listening:
            dictationRun?.finish()
            settleDictation()
        case .starting, .failed:
            cancelDictation()
        case .finishing:
            break
        }
    }

    /// The microphone is closed: the last words are waited for, but not for long.
    private func settleDictation() {
        dictation?.phase = .finishing
        let generation = dictationGeneration
        let clock = dependencies.clock
        let timeout = dependencies.dictationFinishTimeout
        dictationTimeout = Task { [weak self] in
            try? await clock.sleep(for: timeout)
            guard !Task.isCancelled, let self, self.dictationGeneration == generation else { return }
            let saysWhy = self.dictation?.endsUnexpectedly == true
            self.cancelDictation()
            if saysWhy {
                var state = DictationState()
                state.phase = .failed(.interrupted)
                self.dictation = state
                // As after any failure: another window's Dictate dismisses it.
                self.dependencies.dictationMicrophone.listener = self
            }
        }
    }

    /// Ends dictation at once, typing nothing more.
    private func cancelDictation() {
        guard dictation != nil || dictationTask != nil else { return }
        dictationGeneration += 1
        dictationTask?.cancel()
        dictationTask = nil
        dictationTimeout?.cancel()
        dictationTimeout = nil
        dictationRun = nil
        dictation = nil
        if dependencies.dictationMicrophone.listener === self { dependencies.dictationMicrophone.listener = nil }
    }

    /// `connection` is the session dictation began on, while it lasts.
    private func dictationReceived(_ event: DictationEvent, from connection: (any RemoteSession)?) {
        guard acceptsInput, let session, let connection, session === connection else {
            cancelDictation()
            return
        }
        switch event {
        case .listening:
            if dictation?.phase == .starting { dictation?.phase = .listening }
        case .finishing:
            guard dictation?.phase == .listening else { return }
            dictation?.endsUnexpectedly = true
            settleDictation()
        case .segment(let segment):
            // A password field that has only just taken focus: the words go nowhere, rather than
            // into it. Once it keeps focus, dictation ends.
            guard !remoteAsksForPassword else { return }
            guard let text = dictation?.transcript.receive(segment) else { return }
            // Dictated words are words: a modifier latched, held on a hardware keyboard or still down
            // from a shortcut would turn them into shortcuts (⌘Q). They are for the app in front.
            finishShortcut()
            deckTouches.forgetModifiers()
            if !uiState.modifiers.isEmpty { send(updateLatch { $0.releaseAll() }) }
            if !keyboard.hardwareModifiers.subtracting(.capsLock).isEmpty { sendKeyPresses(keyboard.releaseAll()) }
            enter(text)
        }
    }

    private func dictationEnded(_ generation: Int, failure: DictationFailure?) {
        guard generation == dictationGeneration else { return }
        dictationTask = nil
        dictationRun = nil
        dictationTimeout?.cancel()
        dictationTimeout = nil
        if let failure {
            dictation?.phase = .failed(failure)
        } else if dictation?.endsUnexpectedly == true {
            // Typed what it heard, but did not stop because it was asked to.
            dictation?.phase = .failed(.interrupted)
        } else {
            dictation = nil
            if dependencies.dictationMicrophone.listener === self { dependencies.dictationMicrophone.listener = nil }
        }
    }

    // MARK: Keyboard input

    /// A new field cannot receive an unfinished word or an edit meant for the previous one.
    private func leaveTextField() {
        uiState.endPasswordReturn()
        inputRevision += 1
        _ = takeMarkedText?()
        guard isPasteOnItsWay else { return }
        // Cancel local gestures while their final events still belong to the abandoned queue.
        // The backend knows which presses actually reached this session.
        releaseAllInput(notifyingRemote: false)
        discardPastes()
        deliver(.releaseAll)
        dismissWaitingForText()
        show(SessionBanner(
            kind: .information, title: String(localized: "Input Interrupted", bundle: #bundle),
            message: String(localized: "Check the field and try again. Some input wasn’t sent.", bundle: #bundle), needsAttention: true
        ))
    }

    private func discardPastes() {
        for paste in pastesOnTheirWay { paste.reading?.cancel() }
        pasteSender?.cancel()
        pasteSender = nil
        pastesOnTheirWay.removeAll()
    }

    /// A flick from before typing must not move the focus out from under the keyboard.
    public func beginComposingText() {
        guard desktopKind == .omarchy else { return }
        stopPointerGlide()
    }

    private func stopPointerGlide() {
        let stageWasGliding = stageTrackpad.stopGlide()
        if deckTrackpad.stopGlide() || stageWasGliding { scheduleTimer() }
    }

    /// Text from the software keyboard, an input method or dictation.
    public func insertText(_ text: String, completingComposition: Bool = false) {
        guard completingComposition || takesKeys else { return }
        enter(text, completingComposition: completingComposition)
    }

    private func enter(_ text: String, completingComposition: Bool = false) {
        guard acceptsInput, !text.isEmpty, completingComposition || !uiState.keepsKeysHere else { return }
        beginComposingText()
        if !completingComposition { settleTouches() }
        type(text)
    }

    /// A modifier still under a finger belongs to the next key, after this text.
    @discardableResult
    func commitMarkedText() -> Bool {
        guard !deliveringPaste, acceptsInput, let text = takeMarkedText?(), !text.isEmpty else { return false }
        type(text)
        return true
    }

    private func type(_ text: String) {
        stroke { $0.events(forInsertedText: text, modifiers: $1) }
    }

    private func stroke(_ events: @escaping (KeyTranslator, KeyModifiers) -> [InputEvent]) {
        if isPasteOnItsWay { return afterPaste { $0.stroke(events) } }
        send(events(translator, keyboard.onScreenModifiers))
        consumeOneShotModifiers()
    }

    public func deleteBackward() {
        guard takesKeys else { return }
        beginComposingText()
        settleTouches()
        stroke { $0.eventsForDeleteBackward(modifiers: $1) }
    }

    /// One press of a non-character key (Escape, Tab, arrows), with the modifiers latched or held on screen.
    public func pressKey(_ key: KeyCode) {
        guard takesKeys else { return }
        settleTouches()
        stroke { $0.stroke(key, modifiers: $1) }
    }

    /// Sends a shortcut, holding its modifiers for ``Shortcut/holdDuration``: apps that read the
    /// live modifier state miss a chord sent in one burst.
    ///
    /// False for one that hides or quits an app while a Mac is still bringing another to the front.
    @discardableResult
    public func perform(_ shortcut: Shortcut) -> Bool {
        takesKeys && send(shortcut)
    }

    /// Also for one that is a step of something begun before.
    private func send(_ shortcut: Shortcut) -> Bool {
        guard acceptsInput, !uiState.asksBeforeLoginPassword else { return false }
        if macDesk.isChangingApps, [MacShortcut.hide, .quit].map(\.shortcut).contains(where: { $0.key == shortcut.key && $0.modifiers == shortcut.modifiers }) {
            return false
        }
        settleTouches()
        press(shortcut)
        return true
    }

    private func press(_ shortcut: Shortcut) {
        sendWhatWaits()
        // The next pointer event would release the chord before the app could read its modifiers.
        stopPointerGlide()
        if isPasteOnItsWay { return afterPaste { $0.pressChord(shortcut) } }
        pressChord(shortcut)
    }

    private func pressChord(_ shortcut: Shortcut) {
        let chord: (press: [InputEvent], release: [InputEvent]), modifiersUp: [InputEvent]
        if let active = activeShortcut, active.keepsControl, shortcut.modifiers == .leftControl {
            active.timer?.cancel()
            activeShortcut = nil
            send(active.keyUp)
            chord = shortcut.chord(holding: keyboard.modifiers.union(.leftControl))
            modifiersUp = active.modifiersUp + updateLatch { $0.consumeOneShots() }
        } else {
            finishShortcut()
            chord = shortcut.chord(holding: keyboard.modifiers)
            // Reserve one-shot modifiers for this chord before another press can see them.
            modifiersUp = chord.release.dropFirst() + updateLatch { $0.consumeOneShots() }
        }
        send(chord.press)
        hold(ActiveShortcut(
            keyUp: Array(chord.release.prefix(1)), modifiersUp: modifiersUp,
            // Not with a latched Shift, which would stay down too, or a Control held on a keyboard.
            keepsControl: desktopKind == .mac && shortcut.modifiers == .leftControl && !keyboard.modifiers.hasControl && modifiersUp.count == 1
        ))
        if ["system.spaceLeft", "system.spaceRight"].contains(shortcut.id) { explainStepsIfOff() }
    }

    /// Pressed twice within about 0.35 seconds, Control starts Dictation on a Mac, also with an arrow
    /// each time. After a shortcut with Control alone it stays down for this long, for the next one to
    /// use. Anything else sent lets go of it first.
    static let controlHold: Duration = .milliseconds(600)

    private func hold(_ shortcut: ActiveShortcut) {
        activeShortcut = shortcut
        activeShortcut?.timer = Task { [weak self, clock = dependencies.clock] in
            try? await clock.sleep(for: Shortcut.holdDuration)
            guard !Task.isCancelled, let self else { return }
            if shortcut.keepsControl, var active = activeShortcut {
                // Without letting go of Control, as anything else sent does.
                activeShortcut = nil
                send(active.keyUp)
                active.keyUp = []
                activeShortcut = active
                try? await clock.sleep(for: Self.controlHold - Shortcut.holdDuration)
                guard !Task.isCancelled else { return }
            }
            finishShortcut()
        }
    }

    /// One whose keys are down.
    private struct ActiveShortcut {
        var keyUp: [InputEvent]
        var modifiersUp: [InputEvent]
        var keepsControl: Bool
        var timer: Task<Void, Never>?
    }

    /// Of the toolbar's own keys in ``SessionUIState/deckPressedKeys``.
    static let toolbarKeyPrefix = "bar-"

    /// Of all keys in ``SessionUIState/deckPressedKeys``, whether one is the toolbar's own.
    public static func isToolbarKey(_ id: String) -> Bool { id.hasPrefix(toolbarKeyPrefix) }

    /// A finger on this key of the toolbar presses it.
    public func isToolbarKeyPressed(_ key: KeyCode) -> Bool { uiState.deckPressedKeys.contains(Self.toolbarKeyPrefix + "\(key.rawValue)") }

    // MARK: Switching apps

    /// Which ⌘ keys are down on the remote computer, whatever pressed them.
    @ObservationIgnored private var commandsDown: KeyModifiers = []
    /// ⌘Tab was pressed there, and a ⌘ is still down.
    @ObservationIgnored private var isSwitchingApps = false

    /// The page about the desktop itself, which a tap on the Desktop zone shows and hides.
    public var desktopPage: DeckPage? { deckPages.first(where: \.isAboveTrackpad) }

    /// End a chord before another input can inherit its modifiers or reuse
    /// one of its keys.
    private func finishShortcut(notifyingRemote: Bool = true) {
        guard let shortcut = activeShortcut else { return }
        activeShortcut = nil
        shortcut.timer?.cancel()
        if notifyingRemote { send(shortcut.keyUp + shortcut.modifiersUp) }
    }

    /// The key that `key` sends in place of itself while fn is on.
    private func functionLayerKey(for key: MacKeyboardLayout.Key) -> KeyCode? {
        showsFunctionLayer ? KeyTranslator.functionLayerKey(for: key.key) : nil
    }

    /// The keys show what they send with fn. Also while a finger on fn may still be a tap: a key tapped under it goes with fn, and
    /// after a tap fn is on.
    public var showsFunctionLayer: Bool {
        isFunctionOn || uiState.deckPressedKeys.contains("function") || isToolbarKeyPressed(.function)
    }

    /// fn is on and turns the key into another, which its legend and name then are.
    public func isInFunctionLayer(_ key: MacKeyboardLayout.Key) -> Bool {
        if case .system = key.role { showsFunctionLayer } else { functionLayerKey(for: key) != nil }
    }

    /// Match the modifiers used for an on-screen key event, including fn and hardware Shift and Caps Lock.
    public func deckLegend(for key: MacKeyboardLayout.Key) -> String {
        if let sent = functionLayerKey(for: key) { return SessionCommand.legend(for: sent) }
        guard let shifted = key.shiftedLabel else { return key.label }
        let held = keyboard.modifiers
        let capitalized = held.contains(.capsLock) && key.label.first?.isLetter == true
        return held.hasShift || capitalized ? shifted : key.label
    }

    /// fn is latched or held, on screen or on a hardware keyboard, so the top row sends its F-keys.
    public var isFunctionOn: Bool { keyboard.modifiers.contains(.function) }

    /// What assistive technologies call a deck key: what it sends while fn is in effect, such as a top-row key's F-key.
    public func deckAccessibilityName(for key: MacKeyboardLayout.Key) -> String {
        if let sent = functionLayerKey(for: key) { return SessionCommand.name(of: sent) }
        if case .system = key.role, showsFunctionLayer { return key.label }
        return key.accessibilityName
    }

    /// A key went down, on the on-screen keyboard or a hardware one. Auto-repeats from the system
    /// are swallowed; instead a held key repeats on a timer of its own, the way a Mac's keyboard
    /// does, because the remote machine does not repeat a key a viewer holds. Latched on-screen
    /// modifiers apply to hardware keys too.
    public func keyDown(
        _ key: KeyCode,
        characters: String? = nil,
        charactersIgnoringModifiers: String? = nil,
        source: KeyboardState.Source = .onScreen
    ) {
        if key.modifier == nil { settleTouches() }
        _ = beginKeyPress(key, characters: characters, charactersIgnoringModifiers: charactersIgnoringModifiers, source: source)
    }

    private func beginKeyPress(_ key: KeyCode, characters: String? = nil,
                               charactersIgnoringModifiers: String? = nil, source: KeyboardState.Source) -> Bool {
        takesKeys && startKeyPress(key, characters: characters, charactersIgnoringModifiers: charactersIgnoringModifiers, source: source)
    }

    /// Also for one that has waited for a paste.
    private func startKeyPress(_ key: KeyCode, characters: String? = nil,
                               charactersIgnoringModifiers: String? = nil, source: KeyboardState.Source) -> Bool {
        guard acceptsInput, !uiState.keepsKeysHere else { return false }
        sendWhatWaits()
        if isPasteOnItsWay {
            afterPaste { _ = $0.startKeyPress(key, characters: characters, charactersIgnoringModifiers: charactersIgnoringModifiers, source: source) }
            return true
        }
        let events = keyboard.keyDown(key, characters: characters, charactersIgnoringModifiers: charactersIgnoringModifiers, source: source)
        guard !events.isEmpty else { return false }
        sendKeyPresses(events)
        if key.modifier == nil, uiState.modifiers.hasOneShots { uiState.modifiers.useOneShots() }
        if KeyboardState.repeats(key) { startRepeating(key, source: source) }
        return true
    }

    /// Repeats the key most recently pressed while it stays down, as macOS does.
    private func startRepeating(_ key: KeyCode, source: KeyboardState.Source) {
        keyRepeat?.cancel()
        keyRepeat = Task { [weak self] in
            try? await Task.sleep(for: KeyboardState.repeatDelay)
            while !Task.isCancelled {
                guard let self, self.takesKeys else { return }
                let events = self.keyboard.repeatedKeyDown(key, source: source)
                guard !events.isEmpty else { return }
                if self.isPasteOnItsWay {
                    // Paste can release this press, and the same key can already have a new owner.
                    self.afterPaste { [press = self.keyRepeat] model in
                        guard model.keyRepeat == press else { return }
                        model.send(model.keyboard.repeatedKeyDown(key, source: source))
                    }
                } else {
                    self.send(events)
                }
                try? await Task.sleep(for: KeyboardState.repeatInterval)
            }
        }
    }

    /// The matching key-up. Releasing a non-modifier key uses up the one-shot modifiers it went down with.
    public func keyUp(_ key: KeyCode, source: KeyboardState.Source = .onScreen) {
        if key.modifier != nil { sendWhatWaits() }
        endKeyPress(key, source: source)
    }

    private func endKeyPress(_ key: KeyCode, source: KeyboardState.Source) {
        if isPasteOnItsWay {
            if KeyboardState.repeats(key) { keyRepeat?.cancel() }
            return afterPaste(registeringAction: false) { $0.endKeyPress(key, source: source) }
        }
        sendKeyReleases(keyboard.keyUp(key, source: source))
    }

    private func sendKeyReleases(_ events: [InputEvent]) {
        sendKeyPresses(events)
        guard uiState.modifiers.hasOneShots else { return }
        for case .key(let event) in events where event.key?.modifier == nil {
            send(updateLatch { $0.consumeUsedOneShots() })
            break
        }
    }

    /// The hardware keyboard's caps-lock state, as last seen on a key event.
    public func setCapsLock(_ on: Bool) {
        keyboard.setCapsLock(on)
    }

    /// The modifiers the system says are held, as last seen on a key event: a modifier whose key-up
    /// went elsewhere (Stage Manager, a ⌘ chord iPadOS kept) is let go of here and on the remote
    /// machine. See ``KeyboardState/synchronize(flags:)``.
    public func synchronizeHardwareModifiers(_ flags: KeyModifiers) {
        if isPasteOnItsWay { return afterPaste(registeringAction: false) { $0.synchronizeHardwareModifiers(flags) } }
        sendKeyPresses(keyboard.synchronize(flags: flags))
    }

    func takeLocalPanelFocus() {
        cancelDictation()
        letGoOfHardwareKeys()
    }

    /// Something of this app takes the keyboard next, and with it the key-ups. What an input method was
    /// composing goes first, as when the keyboard leaves. Unused modifiers chosen on screen stay for the next key.
    func letGoOfHardwareKeys() {
        uiState.endPasswordReturn()
        commitMarkedText()
        if isPasteOnItsWay {
            return afterPaste(registeringAction: false) { $0.sendKeyReleases($0.keyboard.releaseAll(from: .hardware)) }
        }
        sendKeyReleases(keyboard.releaseAll(from: .hardware))
    }

    /// Whether any key is held right now (on screen or hardware).
    public var hasHeldKeys: Bool { !keyboard.isEmpty }

    /// Pastes text from this device: puts it on the remote clipboard and presses ⌘V there. Without
    /// clipboard sharing the text is typed instead. `changeCount` is this device's clipboard change
    /// count read together with `text` (nil if it was not read from the clipboard, or the count moved
    /// while it was): that copy, and no later one, has then gone over.
    public func paste(_ text: String, changeCount: Int?) {
        guard acceptsInput, !text.isEmpty else { return }
        guard clipboard.isAvailable else {
            letGoOfModifiers()
            enter(text)
            return
        }
        bringClipboardOver(text, changeCount: changeCount)
    }

    /// Pastes what `read` finds on this device's clipboard, and says so where there is nothing to paste. It is asked
    /// only when the session can take it, since reading can make iOS ask "Allow Paste?".
    @discardableResult
    public func paste(_ read: () -> DeviceClipboardRead) -> CommandResult {
        guard offersDevicePaste else { return .disabled }
        // Pressed again while the copy is on its way, it would arrive twice.
        guard !isReadingClipboard else { return .done }
        switch read() {
        case .text(let text, let changeCount) where !text.isEmpty: paste(text, changeCount: changeCount)
        case .waiting(let reading): enqueuePaste(PasteOnItsWay(id: UUID(), text: nil, changeCount: nil, reading: reading))
        case let other: reportNoPaste(other)
        }
        return .done
    }

    private func reportNoPaste(_ read: DeviceClipboardRead) {
        let (title, message, offersSettings) = switch read {
        case .text, .nothing:
            (String(localized: "Nothing to Paste", bundle: #bundle), String(localized: "Copy some text first.", bundle: #bundle), false)
        case .refused:
            (String(localized: "Pasting Is Off", bundle: #bundle), String(localized: "In Settings, set Paste from Other Apps to Ask or Allow.", bundle: #bundle), true)
        case .failed, .waiting:
            (String(localized: "Couldn’t Paste", bundle: #bundle),
             String(localized: "Copy it again, then paste once more. If that doesn’t help, check Paste from Other Apps in Settings.", bundle: #bundle), true)
        }
        show(SessionBanner(kind: .information, title: title, message: message, needsAttention: true, offersSettings: offersSettings))
    }

    /// Before text that is not typed key by key: a modifier still down on the remote machine would make
    /// shortcuts or capitals of the characters.
    private func letGoOfModifiers() {
        guard !uiState.modifiers.isEmpty || hasHeldKeys else { return }
        // The keyboard is in delivery order. A finger the recognizer is tracking can be newer.
        if deliveringPaste {
            releaseKeyboard(notifyingRemote: true, includingPointer: false)
        } else {
            releaseAllInput()
        }
    }

    /// Types a password at the remote machine as key presses. It goes on neither clipboard and is
    /// left out of ``inputTally``'s text.
    public func typePassword(_ password: String) {
        typePassword(password, login: false)
    }

    /// - Parameter holdsReturn: ``pressReturn(as:onHyprland:after:for:)`` follows, and says whether Return is left to the person.
    private func typePassword(_ password: String, login: Bool, holdsReturn: Bool = false) {
        guard acceptsInput, !password.isEmpty else { return }
        if remoteAsksForPassword { isPasswordRequestAnswered = true }
        isRequestInDoubt = false
        if isPasteOnItsWay {
            return afterPaste {
                $0.sendPassword(password, login: false)
                $0.pasteDelivery = .password
            }
        }
        sendPassword(password, login: login && !holdsReturn)
        if !holdsReturn { offerReturn(afterLogin: login) }
    }

    private func sendPassword(_ password: String, login: Bool) {
        letGoOfModifiers()
        let interruptions = session?.inputInterruptions
        let canOffer = canOfferReturn && passwordRequest != nil
        for event in translator.events(forInsertedText: password, modifiers: []) { deliver(event, isSecret: true) }
        if canOffer, let interruptions { uiState.passwordReturn = PasswordReturn(inputInterruptions: interruptions) }
        inputTally.notePassword()
        if login { loginPasswordsTyped += 1 }
    }

    private func offerReturn(afterLogin login: Bool) {
        isReturnAwaited = passwordRequest != nil
        if isReturnAwaited && !login { loginPasswordsTyped += 1 }
        showPasswordReturn()
    }

    private func showPasswordReturn() {
        guard isReturnAwaited, var button = uiState.passwordReturn, !button.expires.isFinite else { return }
        guard canOfferReturn, button.inputInterruptions == session?.inputInterruptions else { return uiState.endPasswordReturn() }
        guard isActive else { return }
        let clock = dependencies.clock
        button.show(at: clock.uptime, keysReturn: keysReturn)
        uiState.passwordReturn = button
        Task { [weak self, button] in
            try? await clock.sleep(for: .seconds(max(0, button.expires - clock.uptime)))
            guard let self, uiState.passwordReturn == button, !keepsReturnAvailable else { return }
            uiState.endPasswordReturn()
        }
    }

    private var keepsReturnAvailable = false

    public func setReturnAccessibility(voiceOver: Bool, switchControl: Bool) {
        let keep = voiceOver || switchControl
        guard keep != keepsReturnAvailable else { return }
        if let button = uiState.passwordReturn, dependencies.clock.uptime >= button.expires { uiState.endPasswordReturn() }
        keepsReturnAvailable = keep
    }

    private var canOfferReturn: Bool {
        acceptsInput && session?.isTakingInput == true && session?.capabilities.control.unavailableReason != .notPermitted
            && !isInBackground && !uiState.showsKeyboard
            && !fileDrags.holdsRemotePointer && fileDrags.remoteDrag == nil
            && !uiState.keepsKeysHere && !controls.hasFocus && !uiState.isFilesPresented && uiState.presentedTool == nil && prompts.pending == nil
    }

    public var passwordReturn: PasswordReturn? {
        guard let button = uiState.passwordReturn, button.expires.isFinite, isReturnAwaited, isActive, canOfferReturn,
              button.inputInterruptions == session?.inputInterruptions, keepsReturnAvailable || dependencies.clock.uptime < button.expires else { return nil }
        return button
    }

    public func pressPasswordReturn(_ button: PasswordReturn, beganAt: Double? = nil) {
        handleArrivedEvents()
        guard uiState.passwordReturn == button else { return }
        guard passwordReturn == button else { return uiState.endPasswordReturn() }
        guard takesKeys, (beganAt ?? dependencies.clock.uptime) >= button.ready else { return }
        settleTouches()
        guard passwordReturn == button else { return }
        run(.key(.returnOrEnter))
    }

    /// The remote machine is asking for a password and the session has the computer's own to type:
    /// ``answerUnlockOffer(_:)`` answers it. Withdrawn once a password has been typed for it, while
    /// the password field is up, and when the remote machine stops asking or the session drops.
    public var unlockOffer: UnlockOffer? {
        guard acceptsInput, let reason = passwordRequest else { return nil }
        // What can read the Keychain comes last.
        guard !isPasswordRequestAnswered, loginPasswordTurn == nil, !uiState.isPasswordEntryPresented else { return nil }
        // Read even if it isn't needed yet: a passcode set later can make it so.
        let ownerCheck = ownerCheck
        // One not known yet is asked for.
        if lockedUser != nil { return UnlockOffer(reason: reason, ownerCheck: prompts.lockScreenRequiresOwner ? ownerCheck : nil) }
        guard hasLoginPassword else {
            // Nobody is asked to enter one over plain VNC in a Mac's place, or over TailRemote.
            guard reason == .passwordField, !isOnFallbackRung, computer.backendID != BackendID.tailRemote else { return nil }
            return UnlockOffer(reason: reason, ownerCheck: nil, hasLoginPassword: false, desktop: desktopKind, request: lockedScreenChanges)
        }
        // A lock screen's own field may close and open again under the finger.
        return UnlockOffer(reason: reason, ownerCheck: prompts.requiresOwner ? ownerCheck : nil, desktop: desktopKind, request: reason == .passwordField ? lockedScreenChanges : 0)
    }

    /// What the remote machine asks a password for, as far as is known.
    private var passwordRequest: UnlockOffer.Reason? {
        isRemoteScreenLocked || isLockedAtItsScreen ? .lockScreen : isRemoteSecureInputActive ? .passwordField : nil
    }

    /// - Parameter isAnswer: The computer was asked. What it says by itself leaves out an ordinary lock.
    private func noteLock(_ locked: Bool, isAnswer: Bool = true) {
        if locked { noteFieldMayHoldText() }
        if isAnswer { knowsLock = true }
        guard locked != lastLock else { return }
        lastLock = locked
        leaveTextField()
    }

    /// The computer says some tenths of a second late that it is locked.
    static let typingPatience = 1.0

    private var hasJustTyped: Bool { lastTyped.map { dependencies.clock.uptime - $0 <= Self.typingPatience } ?? false }

    /// A password field has turned up. What was typed before may have gone there.
    private func noteFieldMayHoldText() {
        if lastTyped != nil, !knowsLock || hasJustTyped { mayFieldHoldText = true }
    }

    private func remoteSecureInputChanged(_ isActive: Bool) {
        secureInputNotices += 1
        if isActive { callOffLoginPasswordQuestion() }
        if isActive { noteFieldMayHoldText() } else { mayFieldHoldText = false }
        if (lastSecureInput ?? false) != isActive { leaveTextField() }
        lastSecureInput = isActive
        secureInputSettling?.cancel()
        secureInputSettling = nil
        guard isActive else {
            secureInputLost = isRemoteSecureInputActive && !isPasswordRequestAnswered ? dependencies.clock.uptime : nil
            isRemoteSecureInputActive = false
            lockedScreenChanged()
            passwordRequestChanged()
            return
        }
        guard !isRemoteSecureInputActive else { return }
        // As a Mac locks, its field loses focus for a millisecond or so. The offer would blink.
        if let secureInputLost, dependencies.clock.uptime - secureInputLost < 0.1 {
            isRemoteSecureInputActive = true
            return
        }
        let token = attempt
        secureInputSettling = Task { [weak self, clock = dependencies.clock, delay = dependencies.secureInputSettleDelay] in
            try? await clock.sleep(for: delay)
            guard !Task.isCancelled, let self, self.attempt == token else { return }
            self.secureInputSettling = nil
            self.isRemoteSecureInputActive = true
            // An ordinary lock is reported only as this.
            if self.canAskWhetherLocked, !self.isLockedAtItsScreen, self.loginPasswordTurn == nil { self.watchForLockedScreen() }
        }
    }

    /// Once the remote machine has stopped asking, the next time it asks is a new request.
    private func passwordRequestChanged() {
        guard passwordRequest == nil else { return }
        isPasswordRequestAnswered = false
        isRequestInDoubt = false
    }

    /// A new connection reports the remote machine's state afresh.
    private func forgetPasswordRequest() {
        // Known to have gone elsewhere.
        if knowsLock, !hasJustTyped { lastTyped = nil }
        cancelLoginPassword()
        isReturnAwaited = false
        secureInputSettling?.cancel()
        secureInputSettling = nil
        secureInputLost = nil
        lastSecureInput = nil
        lockWatch?.cancel()
        lockWatch = nil
        unlockAnswer?.cancel()
        unlockAnswer = nil
        unlockWatch?.cancel()
        unlockWatch = nil
        unlockPasswordKey = nil
        ownerCheckOffer = nil
        lockedUser = nil
        isLockScreenPasswordTyped = false
        isRemoteScreenLocked = false
        isLockedAtItsScreen = false
        isRemoteSecureInputActive = false
        isPasswordRequestAnswered = false
        isRequestInDoubt = false
        knowsLock = false
    }

    /// The Mac can be asked over the connection that shows its apps.
    private var canAskWhetherLocked: Bool {
        // Another port may lead to another machine than SSH reaches at that address, and what a VNC server asks
        // for need not be the Mac's own password.
        phase == .connected && desktopShell != nil && showsAppsPage && computer.endpoint.port == 5900
            && info?.backendID != BackendID.vnc && knowsLoginPassword
    }

    /// Asks a Mac whether its screen is already locked, which with only Screen Sharing turned on it doesn't tell
    /// a viewer that connects. Only over the connection that shows its apps, if that is there, and again only
    /// while the answer is yes. A Mac that locks later says so by itself.
    private func watchForLockedScreen(after delay: Duration = .zero) {
        lockWatch?.cancel()
        lockWatch = nil
        guard !canAskHyprland else { return watchHyprlandsLock(after: delay) }
        lockedUser = nil
        guard canAskWhetherLocked else {
            // What the Mac says by itself counts again.
            settleDoubt()
            withdrawLockedScreen(withRequest: false)
            return
        }
        let token = attempt, user = prompts.loginUsername
        lockWatch = Task { [weak self, clock = dependencies.clock] in
            if delay > .zero { try? await clock.sleep(for: delay) }
            var unclear = 0, wasLocked = false
            while !Task.isCancelled {
                guard let self, self.attempt == token else { return }
                if self.isRequestInDoubt { wasLocked = true }
                if !self.isInBackground {
                    let lock = await self.macDesk.screenLock(for: user)
                    guard !Task.isCancelled, self.attempt == token else { return }
                    if lock != .asking { self.otherLockAnswers += 1 }
                    if let lock { self.noteLock(lock.isLocked) }
                    let isLocked = lock?.isLocked == true
                    if isLocked {
                        unclear = 0
                        wasLocked = true
                        self.settleDoubt()
                        if !self.isLockedAtItsScreen { self.isLockedAtItsScreen = true }
                    } else {
                        unclear += 1
                        if lock == .unlocked || lock == .field { self.desktopWasUnlocked() }
                        // With Remote Management the Mac says that it is locked, but not for whom.
                        let isForAnother = lock == .elsewhere && self.passwordRequest == .lockScreen
                        self.withdrawLockedScreen(withRequest: lock == .unlocked && self.isLockedAtItsScreen || isForAnother)
                    }
                    // One answer may be lost.
                    guard isLocked || lock == nil && wasLocked && unclear < 3 else { return }
                }
                try? await clock.sleep(for: MacDesk.interval)
            }
        }
    }

    private func settleDoubt() {
        guard isRequestInDoubt else { return }
        isRequestInDoubt = false
        isPasswordRequestAnswered = false
    }

    /// The Mac said something that may mean that somebody unlocked it. An answer on its way may be older,
    /// so it is asked afresh once that is done if it was locked until now.
    private func lockedScreenChanged() {
        lockedScreenChanges += 1
        closeEntryIfItsFieldIsGone()
        guard isLockedAtItsScreen else { return }
        isLockedAtItsScreen = false
        watchForLockedScreen(after: Self.unlockingTime)
    }

    /// The Mac's screen isn't known to be locked any more.
    /// - Parameter withRequest: Nor does it ask for a password, though it may not have said so: that comes only
    ///   some tenths of a second after somebody has unlocked it.
    private func withdrawLockedScreen(withRequest: Bool) {
        if withRequest { isPasswordRequestAnswered = true }
        isLockedAtItsScreen = false
        passwordRequestChanged()
    }

    /// How long a Mac may take to say that it is still locked.
    static let lockPatience: Duration = .seconds(2)
    /// More than a Mac takes from closing its password field to being unlocked.
    static let unlockingTime: Duration = .milliseconds(500)
    /// Between looks at a lock screen's password field, and how many in a row must find it open: when the Mac can
    /// be asked, and by what it says by itself, which comes later.
    nonisolated static let fieldInterval: Duration = .milliseconds(150)
    nonisolated static let looksAtOpenField = 3, looksWithoutAWord = 11
    nonisolated static let mostLooksAtField = 40, mostLooksAtWaking = 100

    /// Waits until the remote machine takes what is typed, waking its displays if they sleep, which they do half
    /// a minute after a lock screen was last touched.
    private func wakeRemote(for turn: PasswordTurn) async -> Bool {
        guard session?.isTakingInput == false else { return true }
        tapShift()
        for _ in 0..<Self.mostLooksAtWaking {
            try? await dependencies.clock.sleep(for: Self.fieldInterval)
            guard loginPasswordTurn == turn else { return false }
            if session?.isTakingInput == true { return true }
        }
        return false
    }

    /// Asks the Mac about its lock screen, and gets that ready for a password if it is up. `nil` without a clear
    /// answer.
    private func readyLockScreen(as user: String, for turn: PasswordTurn) async -> MacConsole.Answer? {
        var changes = lockedScreenChanges
        var console = await macDesk.console(for: user, within: Self.lockPatience)
        handleArrivedEvents()
        guard loginPasswordTurn == turn else { return nil }
        // What the Mac said meanwhile is newer than its answer.
        if let console, lockedScreenChanges == changes { noteLock(console.lock.isLocked) }
        guard console?.lock.isLocked == true else { return lockedScreenChanges == changes ? console : nil }
        tapShift()
        var open = 0
        for _ in 0..<Self.mostLooksAtField {
            try? await dependencies.clock.sleep(for: Self.fieldInterval)
            guard loginPasswordTurn == turn else { return nil }
            console = await macDesk.console(for: user, within: Self.lockPatience)
            handleArrivedEvents()
            guard loginPasswordTurn == turn else { return nil }
            if let console, lockedScreenChanges == changes { noteLock(console.lock.isLocked) }
            guard console?.lock.isLocked == true else { return console }
            open = console?.lock == .asking && session?.isTakingInput == true && lockedScreenChanges == changes ? open + 1 : 0
            changes = lockedScreenChanges
            if open == Self.looksAtOpenField {
                isLockedAtItsScreen = true
                return console
            }
        }
        return nil
    }

    /// The same for a Mac that can't be asked. It says when its field goes and comes back, but not that it was
    /// there already when this session connected. Returns whether the field seems ready.
    private func readyLockScreenUnasked(for turn: PasswordTurn) async -> Bool {
        guard isRemoteScreenLocked else { return true }
        tapShift()
        var notices = secureInputNotices, quiet = 0
        for _ in 0..<Self.mostLooksAtField {
            try? await dependencies.clock.sleep(for: Self.fieldInterval)
            handleArrivedEvents()
            guard loginPasswordTurn == turn else { return false }
            quiet = secureInputNotices == notices && session?.isTakingInput == true ? quiet + 1 : 0
            notices = secureInputNotices
            if quiet == Self.looksWithoutAWord { return lastSecureInput != false }
        }
        return false
    }

    /// A saved password never waits behind a paste, by the end of which something else may have the keyboard. Nor is an
    /// unfinished word or a paste still on its way meant for the lock screen. Elsewhere both may be wanted, one after
    /// the other.
    private func makeWayForPassword() -> Bool {
        if passwordRequest == .lockScreen {
            leaveTextField()
        } else if isPasteOnItsWay {
            showWaitingForText()
            return false
        }
        return true
    }

    /// Starts typing the computer's own password, unless that is under way. Tapping twice types it once.
    private func beginLoginPassword(from source: PasswordTurn.Source) -> PasswordTurn? {
        guard loginPasswordTurn == nil else { return nil }
        let turn = PasswordTurn(source: source)
        loginPasswordTurn = turn
        return turn
    }

    private func endLoginPassword(_ turn: PasswordTurn) {
        if loginPasswordTurn == turn { cancelLoginPassword() }
    }

    /// Nothing is typed, and what was offered is offered again.
    private func cancelLoginPassword() {
        guard loginPasswordTurn != nil else { return }
        loginPasswordTurn = nil
        isWaitingToTypePassword = false
        dismissWaitingForText()
    }

    /// The ``unlockOffer`` was taken. Types the password as ``pasteLoginPassword()`` does, but only if the Mac
    /// still says that it is locked or asks for a password. Where it can be asked, that decides, since what it
    /// says by itself comes some tenths of a second late. Without a clear answer the offer goes. If the Mac just
    /// doesn't wake up, the offer stays.
    ///
    /// At this user's own lock screen Return follows, once, if that is what was offered and the computer says over
    /// SSH that it still asks. In any other password field, and wherever that isn't certain, Return is left to the
    /// person.
    ///
    /// The user of a Hyprland desktop is asked for the password the first time.
    /// - Parameter offer: What the button was shown for. If the offer has changed under the finger, nothing happens.
    public func answerUnlockOffer(_ offer: UnlockOffer) {
        guard isStillOffered(offer) else { return }
        fillPassword(from: .unlockOffer)
    }

    private func fillPassword(from source: PasswordTurn.Source) {
        // What it says when it is tapped is what the person agreed to.
        guard let unlockOffer, unlockOffer.hasLoginPassword else { return }
        let offered = unlockOffer.reason
        guard makeWayForPassword(), let turn = beginLoginPassword(from: source) else { return }
        // Of a Hyprland desktop, whose password isn't the remote desktop's.
        let desktopUser = lockedUser, user = desktopUser ?? prompts.loginUsername
        let target = passwordTarget()
        unlockAnswer = Task { [weak self] in
            defer { target.place?.cancel() }
            let password = desktopUser == nil ? await self?.prompts.loginPassword() : await self?.hyprlandPassword(of: user, for: turn)
            defer { self?.endLoginPassword(turn) }
            guard let self, let password, self.loginPasswordTurn == turn else { return }
            // A lock screen that can be asked says so itself below.
            guard desktopUser != nil || offered == .lockScreen && self.canAskWhetherLocked || self.isStillAsked(target) else {
                self.endLoginPassword(turn)
                return self.showNotTyped(for: offered)
            }
            self.isWaitingToTypePassword = true
            guard await self.wakeRemote(for: turn) else { return }
            let asks: Bool?
            var fieldLock: ScreenLock?
            // This user's lock screen has the keyboard, as the computer itself has just said.
            var isAtLockScreen = false
            // By then it may be out of reach.
            var hasSaidSo = desktopUser != nil
            // The offer may be gone already for that, but the person hasn't been told.
            var isForAnother = false
            if desktopUser != nil {
                asks = await self.hyprlandStillAsks(as: user, for: turn)
                isAtLockScreen = asks == true
            } else if self.canAskWhetherLocked, offered == .lockScreen {
                let lock = await self.readyLockScreen(as: user, for: turn)?.lock
                asks = lock == .locked || lock == nil ? nil : lock == .asking
                hasSaidSo = lock != nil
                isForAnother = lock == .elsewhere
                // Something typed there before would make it another password.
                isAtLockScreen = lock == .asking && !self.mayFieldHoldText
            } else if self.canAskWhetherLocked {
                let field = await self.appsField(for: user, asAt: target.place?.value, turn: turn)
                (asks, fieldLock) = (field.isTheSame, field.lock)
            } else {
                asks = await self.readyLockScreenUnasked(for: turn)
            }
            let before = self.lockedScreenChanges
            self.handleArrivedEvents()
            // Newer than the computer's answer.
            if self.lockedScreenChanges != before { hasSaidSo = false }
            // Meanwhile the person may have left MiniBook or typed it in another way.
            guard self.loginPasswordTurn == turn, self.acceptsInput, !self.isInBackground, !self.isPasswordRequestAnswered || isForAnother else { return }
            if offered == .passwordField, asks != true || !self.isStillAsked(target) {
                self.endLoginPassword(turn)
                self.showNotTyped(for: offered)
                guard self.canAskWhetherLocked, asks != true, fieldLock != .field, fieldLock != .elsewhere else { return }
                // It was the lock screen's, or none.
                if fieldLock?.isLocked == true { self.watchForLockedScreen() } else { self.withdrawLockedScreen(withRequest: self.passwordRequest != nil) }
                return
            }
            let isStillAsked = hasSaidSo || self.isStillAsked(target)
            if asks == false || !isStillAsked { self.showNotTyped(for: offered) }
            // Behind a paste the password would wait.
            guard asks == true, isStillAsked, !self.isPasteOnItsWay else {
                // It is asked again all the time, and has withdrawn the offer by itself.
                guard desktopUser == nil else { return }
                self.withdrawLockedScreen(withRequest: self.passwordRequest != nil)
                if asks != false, offered == .lockScreen {
                    self.isRequestInDoubt = self.isPasswordRequestAnswered
                    self.watchForLockedScreen(after: MacDesk.interval)
                }
                return
            }
            // One begun since the tap is something typed in between.
            if self.passwordRequest == .lockScreen, self.discardMarkedText() { isAtLockScreen = false }
            self.endLoginPassword(turn)
            let changes = self.changesSinceAsking
            let pressesReturn = source == .unlockOffer && offered == .lockScreen && isAtLockScreen && !password.isEmpty && !password.contains(where: \.isNewline)
            if desktopUser != nil { self.clearHyprlandsField() }
            self.typePassword(password, login: true, holdsReturn: pressesReturn)
            if source == .unlockOffer, self.passwordRequest == .lockScreen {
                self.unlockPasswordKey = desktopUser == nil ? .remoteDesktopPassword(for: self.computer) : .lockScreenPassword(for: self.computer)
            }
            if desktopUser != nil {
                self.isLockScreenPasswordTyped = true
                // An answer still on its way may be older.
                self.watchForLockedScreen(after: HyprlandDesk.interval)
            }
            if pressesReturn { await self.pressReturn(as: user, onHyprland: desktopUser != nil, after: changes, for: turn) }
        }
    }

    /// Sends the password just typed at the lock screen, if the computer says that this is still up and still
    /// asks `user` for one. Pressed at most once. Whatever the person does meanwhile ends the turn, and Return is
    /// theirs then, as it is without a clear answer.
    /// - Parameter changes: ``changesSinceAsking`` as the password was typed.
    private func pressReturn(as user: String, onHyprland: Bool, after changes: Int, for turn: PasswordTurn) async {
        // Typing ended it, as any input does.
        loginPasswordTurn = turn
        isWaitingToTypePassword = true
        let asked = dependencies.clock.uptime
        let pending = uiState.passwordReturn
        let lock = await lockNow(as: user, onHyprland: onHyprland, pending: pending)
        handleArrivedEvents()
        // It says how things were when it was given. One that comes late still tells whether to ask for Return.
        let isRecent = dependencies.clock.uptime - asked <= Self.returnPatience
        let isCalledOff = loginPasswordTurn != turn
        endLoginPassword(turn)
        guard !isCalledOff, lock == .asking, isRecent, changesSinceAsking == changes, acceptsInput, !isInBackground, !isPasteOnItsWay,
              session?.isTakingInput != false, uiState.modifiers.isEmpty, !hasHeldKeys
        else {
            loginPasswordsTyped += 1
            // Nor is it asked for where the password would now be sent to something else.
            let isGone = lock == .unlocked || lock == .field || lock == .elsewhere
            if (isGone || isCalledOff || lock == .locked), pending == uiState.passwordReturn { uiState.endPasswordReturn() }
            if !isGone, !isCalledOff || isInBackground { offerReturn(afterLogin: true) }
            return
        }
        uiState.endPasswordReturn()
        for event in translator.stroke(.returnOrEnter, modifiers: []) { deliver(event, isByPerson: false) }
        (mayFieldHoldText, lastTyped) = (false, nil)
        loginPasswordsTyped += 1
        watchUnlock(as: user, onHyprland: onHyprland)
    }

    /// Whatever may mean that the lock screen doesn't ask for this password any more, from any side.
    private var changesSinceAsking: Int { lockedScreenChanges + otherLockAnswers }

    /// How old, in seconds, the word may be that Return is pressed on.
    static let returnPatience = 0.5

    /// A lock screen has no use for an unfinished word. Returns whether there was one.
    @discardableResult
    private func discardMarkedText() -> Bool { takeMarkedText?()?.isEmpty == false }

    /// What the computer says now of `user`'s lock screen, where nothing else could be meant. `nil` without a clear
    /// answer.
    private func lockNow(as user: String, onHyprland: Bool, pending: PasswordReturn? = nil) async -> ScreenLock? {
        guard onHyprland else {
            return canAskWhetherLocked ? await macDesk.screenLock(for: user, byAccountName: true, within: Self.lockPatience) : nil
        }
        guard canAskHyprland else { return nil }
        let lock = await desk.lock(thoroughly: true, within: HyprlandDesk.lockPatience)
        if let lock, lock.user != user, let pending, pending == uiState.passwordReturn { uiState.endPasswordReturn() }
        guard let lock, lock.user == user, lock.screen != .asking || lock.tellsOfChecks else { return nil }
        return lock.screen
    }

    /// Looks what became of the password that was sent, and says so if the computer is still locked. Nothing is
    /// typed again.
    private func watchUnlock(as user: String, onHyprland: Bool) {
        unlockWatch?.cancel()
        let token = attempt
        unlockWatch = Task { [weak self, clock = dependencies.clock] in
            var isLocked = false
            for _ in 0..<Self.mostLooksAtUnlock {
                try? await clock.sleep(for: Self.unlockInterval)
                guard let self, self.isUnlockAwaited(in: token) else { return }
                let lock = await self.lockNow(as: user, onHyprland: onHyprland)
                guard self.isUnlockAwaited(in: token) else { return }
                switch lock {
                case .unlocked, .field: return self.desktopWasUnlocked()
                case .elsewhere: return self.unlockPasswordKey = nil
                case .locked, .asking: isLocked = true
                case nil: isLocked = false
                }
            }
            guard isLocked, let self else { return }
            self.unlockPasswordKey = nil
            let notice = SessionBanner(
                kind: .information, title: String(localized: "Still Locked", bundle: #bundle),
                message: String(localized: "“\(self.title)” didn’t unlock. The saved password may be wrong. MiniBook won’t try it again by itself.", bundle: #bundle),
                needsAttention: true
            )
            self.stillLockedNotice = notice.id
            self.show(notice)
        }
    }

    private func isUnlockAwaited(in token: Int) -> Bool {
        !Task.isCancelled && attempt == token && unlockPasswordKey != nil && !isInBackground
    }

    /// A wrong password takes two seconds to be turned down.
    nonisolated static let mostLooksAtUnlock = 6, unlockInterval: Duration = .seconds(1)

    /// This user's desktop is on the screen and unlocked.
    private func desktopWasUnlocked() {
        mayFieldHoldText = false
        if let stillLockedNotice, banner?.id == stillLockedNotice { dismissBanner() }
        stillLockedNotice = nil
        guard let key = unlockPasswordKey else { return }
        unlockPasswordKey = nil
        // Not for one that isn't saved: it goes with the session.
        guard !computer.isDemo, let check = dependencies.owner.availableCheck, !prompts.requiresOwner, let repository = dependencies.repository,
              var saved = repository.record(id: computer.id)?.configuration, saved.passwordKeys.contains(key), dependencies.secrets.hasSecret(for: key),
              !saved.wasOfferedOwnerCheck
        else { return }
        saved.wasOfferedOwnerCheck = true
        repository.save(saved, now: dependencies.clock.now)
        ownerCheckOffer = check
    }

    /// Answers ``ownerCheckOffer``. Accepted, it is the computer's Password Security as the editor changes it.
    public func answerOwnerCheckOffer(isAccepted: Bool) {
        guard let check = ownerCheckOffer else { return }
        ownerCheckOffer = nil
        guard isAccepted, let repository = dependencies.repository, let saved = repository.record(id: computer.id)?.configuration else { return }
        let editor = ComputerEditorModel(
            configuration: saved, isNew: false, repository: repository, secrets: dependencies.secrets, clock: dependencies.clock, owner: dependencies.owner
        ) {}
        editor.configuration.passwordProtection.requiresUserPresence = true
        Task { [weak self] in
            let isOn = await editor.save() != nil
            guard let self else { return }
            self.show(isOn
                ? SessionBanner(
                    kind: .information, title: String(localized: "\(check.requirementTitle) Is On", bundle: #bundle),
                    message: String(localized: "To change it, edit “\(self.title)” and open Password Security.", bundle: #bundle)
                )
                : SessionBanner(
                    kind: .information, title: String(localized: "Password Security Didn’t Change", bundle: #bundle),
                    message: editor.problem ?? "", needsAttention: true
                ))
        }
    }

    /// A Hyprland desktop can be asked over the connection that shows its windows. What it says of its lock screen
    /// is for a viewer over WayShare.
    private var canAskHyprland: Bool {
        phase == .connected && computer.backendID != BackendID.tailRemote && info?.desktopEnvironment == .hyprland && desktopShell != nil && !computer.observeOnly && !computer.isDemo
    }

    /// Asks a Hyprland desktop whether it is locked for as long as it can be asked: it never says so by itself.
    private func watchHyprlandsLock(after delay: Duration) {
        let token = attempt
        lockWatch = Task { [weak self, clock = dependencies.clock] in
            if delay > .zero { try? await clock.sleep(for: delay) }
            while !Task.isCancelled {
                guard let self, self.attempt == token else { return }
                if !self.isInBackground {
                    let lock = await self.desk.lock()
                    guard !Task.isCancelled, self.attempt == token else { return }
                    self.hyprlandAnswered(lock)
                }
                try? await clock.sleep(for: HyprlandDesk.interval)
            }
        }
    }

    private func hyprlandAnswered(_ lock: HyprlandLock?) {
        if lock?.screen != .asking || lock?.user != lockedUser { otherLockAnswers += 1 }
        if let lock { noteLock(lock.screen.isLocked) }
        let user = lock?.screen.isLocked == true ? lock?.user : nil
        if user != lockedUser || lock?.screen == .locked { uiState.endPasswordReturn() }
        lockedUser = user
        if isLockedAtItsScreen != (user != nil) { isLockedAtItsScreen = user != nil }
        // Without a clear answer the offer goes, but a password already typed isn't asked for again.
        guard lock?.screen == .unlocked else { return }
        passwordRequestChanged()
        if isLockScreenPasswordTyped { prompts.lockScreenPasswordWorked() }
        isLockScreenPasswordTyped = false
        desktopWasUnlocked()
    }

    private func hyprlandPassword(of user: String, for turn: PasswordTurn) async -> String? {
        await prompts.lockScreenPassword(of: user) { [weak self] password in
            guard let self, self.loginPasswordTurn == turn else { return nil }
            self.isWaitingToTypePassword = true
            let verdict = await self.desk.check(password: password)
            // The person is asked again.
            guard self.loginPasswordTurn == turn else { return nil }
            if verdict == .wrong { self.isWaitingToTypePassword = false }
            return verdict
        }
    }

    /// Whether the lock screen of `user`'s desktop is up and takes a password, asked right before typing it. Not
    /// while one entered there is being checked: it may be about to unlock. `nil` without a clear answer.
    private func hyprlandStillAsks(as user: String, for turn: PasswordTurn) async -> Bool? {
        for _ in 0..<Self.mostLooksAtCheck {
            let lock = await desk.lock(thoroughly: true, within: HyprlandDesk.lockPatience)
            guard loginPasswordTurn == turn else { return nil }
            hyprlandAnswered(lock)
            guard let lock, lock.user == user else { return nil }
            guard lock.screen == .locked else { return lock.screen == .asking }
            try? await dependencies.clock.sleep(for: Self.checkInterval)
            guard loginPasswordTurn == turn else { return nil }
        }
        return nil
    }

    /// A check at a lock screen takes some tenths of a second, or two seconds for a wrong password.
    private static let mostLooksAtCheck = 10, checkInterval: Duration = .milliseconds(300)

    /// Something may be left in the lock screen's field, which keeps it.
    private func clearHyprlandsField() {
        if !uiState.modifiers.isEmpty || hasHeldKeys { releaseAllInput() }
        send(translator.stroke(.escape, modifiers: []))
    }

    /// Whether there is a password for the computer itself to type. See ``pasteLoginPassword()``.
    /// Never on a rung that speaks another protocol than the computer's own: like the sign-in
    /// there, what is typed over it gets nothing from the computer's saved or cached credentials.
    /// Nor over TailRemote, which has no sign-in.
    public var hasLoginPassword: Bool { acceptsInput && knowsLoginPassword }

    /// The same before there is a picture to type it at.
    private var knowsLoginPassword: Bool { offersInput && !isOnFallbackRung && computer.backendID != BackendID.tailRemote && prompts.hasLoginPassword }

    /// Types the computer's own password at the remote machine: the one sent when signing in, else
    /// the saved one. The device owner is asked first if the password requires them. Return is not
    /// pressed: the person sends it.
    ///
    /// Except on Omarchy the person is asked first, unless the computer says that it has a password field open or is
    /// locked.
    public func pasteLoginPassword() {
        guard acceptsInput, !uiState.asksBeforeLoginPassword else { return }
        if lockedUser != nil {
            // The person may want it typed once more.
            isPasswordRequestAnswered = false
            return fillPassword(from: .loginPassword)
        }
        guard hasLoginPassword, loginPasswordTurn == nil, makeWayForPassword() else { return }
        let target = passwordTarget()
        guard target.reason != .lockScreen, desktopKind != .omarchy else { return typeLoginPassword(for: target) }
        guard let place = target.place else {
            return target.reason == nil ? askBeforeLoginPassword(at: nil) : typeLoginPassword(for: target)
        }
        guard let turn = beginLoginPassword(from: .loginPassword) else { return }
        isWaitingToTypePassword = true
        Task { [weak self] in
            let found = await place.value
            defer { self?.endLoginPassword(turn) }
            guard let self, self.loginPasswordTurn == turn, self.acceptsInput, !self.isInBackground else { return }
            self.endLoginPassword(turn)
            guard self.isStillAsked(target) else { return self.showNotTyped(for: target.reason) }
            let isKnown = switch found.lock {
            case .field, .locked, .asking: true
            case .unlocked: false
            // What the computer reports by itself counts then.
            case .elsewhere, nil: self.passwordRequest != nil
            }
            if isKnown { self.typeLoginPassword(for: target) } else { self.askBeforeLoginPassword(at: found) }
        }
    }

    private func askBeforeLoginPassword(at place: FieldPlace?) {
        guard !isPasteOnItsWay else { return showWaitingForText() }
        guard uiState.presentedTool == nil, !uiState.isFilesPresented, !uiState.isPasswordEntryPresented, prompts.pending == nil else { return }
        controls.dropMore()
        cancelDictation()
        releaseAllInput()
        question = (place, dependencies.clock.uptime)
        uiState.asksBeforeLoginPassword = true
        keepsKeysHereChanged()
    }

    private func closeLoginPasswordQuestion(byItself: Bool = true) {
        guard uiState.asksBeforeLoginPassword else { return }
        uiState.asksBeforeLoginPassword = false
        question = nil
        keysReturn = dependencies.clock.uptime + Self.keysOnTheirWay
        clicksReturn = byItself ? keysReturn : 0
        keepsKeysHereChanged()
    }

    /// The question isn't about what is there now.
    private func callOffLoginPasswordQuestion() {
        guard uiState.asksBeforeLoginPassword else { return }
        closeLoginPasswordQuestion()
        showNotTyped(for: nil)
    }

    /// How long the question is up before it takes a yes, in seconds.
    static let questionPatience = 0.5

    /// The answer to ``SessionUIState/asksBeforeLoginPassword``. What is known now is compared again before typing.
    public func answerLoginPasswordQuestion(types: Bool) {
        guard uiState.asksBeforeLoginPassword, let question else { return }
        if types, dependencies.clock.uptime - question.start < Self.questionPatience { return }
        closeLoginPasswordQuestion(byItself: false)
        guard types, hasLoginPassword, loginPasswordTurn == nil, makeWayForPassword() else { return }
        var target = passwordTarget()
        target.before = question.place ?? FieldPlace()
        typeLoginPassword(for: target)
    }

    private func typeLoginPassword(for target: PasswordTarget) {
        guard let turn = beginLoginPassword(from: .loginPassword) else { return }
        let user = prompts.loginUsername, wasLocked = target.reason == .lockScreen
        Task { [weak self] in
            defer { target.place?.cancel() }
            let password = await self?.prompts.loginPassword()
            defer { self?.endLoginPassword(turn) }
            guard let self, let password, self.loginPasswordTurn == turn else { return }
            guard wasLocked && self.canAskWhetherLocked || self.isStillAsked(target) else {
                self.endLoginPassword(turn)
                return self.showNotTyped(for: target.reason)
            }
            self.isWaitingToTypePassword = true
            var isTheSame = true, hasSaidSo = false
            guard await self.wakeRemote(for: turn) else {
                guard self.loginPasswordTurn == turn, self.acceptsInput, !self.isInBackground else { return }
                self.show(SessionBanner(
                    kind: .information,
                    title: String(localized: "Password Not Typed", bundle: #bundle),
                    message: String(localized: "The Mac didn’t wake up in time. Try again.", bundle: #bundle), needsAttention: true
                ))
                return
            }
            if self.canAskWhetherLocked {
                let now = await target.place?.value, place = target.before?.completed(by: now) ?? now
                let console = await self.readyLockScreen(as: user, for: turn)
                isTheSame = await self.isTheSame(place, target.reason, console: console, turn: turn)
                if let before = target.before { isTheSame = isTheSame && before.fits(now) && before.fits(console?.lock) }
                // SSH may have told of the lock.
                hasSaidSo = console != nil && (wasLocked || place?.lock?.isLocked == true)
            } else {
                _ = await self.readyLockScreenUnasked(for: turn)
            }
            let before = self.lockedScreenChanges
            self.handleArrivedEvents()
            // Newer than the Mac's answer.
            if self.lockedScreenChanges != before { hasSaidSo = false }
            guard self.loginPasswordTurn == turn, self.acceptsInput, !self.isInBackground, !self.isPasteOnItsWay else { return }
            self.endLoginPassword(turn)
            // Typed whatever the answer, since the person chose where, unless something known has changed since then.
            guard isTheSame, hasSaidSo || self.isStillAsked(target) else { return self.showNotTyped(for: target.reason) }
            self.typePassword(password, login: true)
        }
    }

    /// Whether ⌘V on a hardware keyboard should come to ``pasteFromHardwareKeyboard(_:changeCount:)`` (through
    /// the responder's `paste(_:)`, which gets the clipboard without a prompt) rather than travel as
    /// plain keys.
    public var routesHardwarePaste: Bool { acceptsInput && clipboard.isAvailable }

    /// ⌘V on a hardware keyboard: this device's clipboard goes to the remote one first, then the
    /// remote machine gets ⌘V. ⌘ is normally still held at that point and is already down there, so
    /// only V is pressed. `changeCount` is as for ``paste(_:changeCount:)``.
    public func pasteFromHardwareKeyboard(_ text: String?, changeCount: Int?) {
        guard acceptsInput else { return }
        guard let text, !text.isEmpty, clipboard.isAvailable else {
            // Nothing to bring over: the remote machine pastes what it has.
            finishShortcut()
            settleTouches()
            if isPasteOnItsWay { return afterPaste { $0.pressPaste() } }
            pressPaste()
            return
        }
        bringClipboardOver(text, changeCount: changeCount)
    }

    /// ⌘V on a hardware keyboard, with what was found on this device's clipboard. Without text there the remote machine
    /// pastes what it has. Text that can't be read is no reason to paste something else.
    public func pasteFromHardwareKeyboard(_ read: DeviceClipboardRead) {
        guard acceptsInput, !isReadingClipboard else { return }
        switch read {
        case .text(let text, let changeCount): pasteFromHardwareKeyboard(text, changeCount: changeCount)
        case .nothing: pasteFromHardwareKeyboard(nil, changeCount: nil)
        case .waiting(let reading):
            enqueuePaste(PasteOnItsWay(id: UUID(), text: nil, changeCount: nil, reading: reading, pastesRemoteCopyInstead: true))
        case .refused, .failed: reportNoPaste(read)
        }
    }

    private var isReadingClipboard: Bool { pastesOnTheirWay.contains { $0.reading != nil } }

    /// How long a copy from another device may take. What is typed meanwhile waits for it.
    nonisolated static let clipboardPatience: Duration = .seconds(3)

    /// `reading` ends early when it is cancelled.
    private static func finish(_ reading: Task<DeviceClipboardRead, Never>, clock: any AppClock) async -> DeviceClipboardRead {
        let timeout = Task {
            try? await clock.sleep(for: clipboardPatience)
            if !Task.isCancelled { reading.cancel() }
        }
        defer { timeout.cancel() }
        return await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
    }

    private func clipboardWasRead(_ read: DeviceClipboardRead, for id: UUID) {
        guard pastesOnTheirWay.first?.id == id else { return }
        pastesOnTheirWay[0].reading = nil
        if case .text(let text, let changeCount) = read, !text.isEmpty {
            (pastesOnTheirWay[0].text, pastesOnTheirWay[0].changeCount) = (text, changeCount)
        } else {
            pastesOnTheirWay[0].missing = read
        }
    }

    private func bringClipboardOver(_ text: String, changeCount: Int?) {
        enqueuePaste(PasteOnItsWay(id: UUID(), text: text, changeCount: changeCount))
    }

    private func enqueuePaste(_ paste: PasteOnItsWay) {
        noteAction()
        cancelLoginPassword()
        finishShortcut()
        settleTouches()
        var paste = paste
        paste.sharesClipboard = clipboard.isAvailable
        paste.moment = macDesk.moment
        if !paste.sharesClipboard { beginComposingText() }
        if !isPasteOnItsWay {
            paste.keys = pasteKeys()
        }
        pastesOnTheirWay.append(paste)
        sendReadyPastes()
    }

    /// Keep subsequent strokes in their original form until it is known which modifiers they use.
    private func afterPaste(registeringAction: Bool = true, _ action: @escaping (SessionModel) -> Void) {
        if registeringAction { noteAction() }
        let moment = macDesk.moment
        pastesOnTheirWay[pastesOnTheirWay.count - 1].inputAfter.append { model in model.macDesk.sending(from: moment) { action(model) } }
    }

    private func sendReadyPastes() {
        guard pasteSender == nil, let first = pastesOnTheirWay.first else { return }
        // Don't retain the following input (which can include a password) across a suspended send.
        let id = first.id
        pasteSender = Task { [weak self, clipboard, reading = first.reading, clock = dependencies.clock] in
            if let reading {
                let read = await Self.finish(reading, clock: clock)
                guard !Task.isCancelled else { return }
                self?.clipboardWasRead(read, for: id)
            }
            guard !Task.isCancelled else { return }
            var arrived = false
            if let (text, count) = self?.clipboardText(for: id) {
                arrived = (try? await clipboard.sendPasted([ClipboardItem(text: text)], changeCount: count)) != nil
            }
            self?.finishPaste(id, arrived: arrived)
        }
    }

    private func clipboardText(for id: UUID) -> (text: String, changeCount: Int?)? {
        guard let paste = pastesOnTheirWay.first, paste.id == id, acceptsInput, paste.sharesClipboard else { return nil }
        return paste.text.map { ($0, paste.changeCount) }
    }

    private func finishPaste(_ id: UUID, arrived: Bool) {
        // Another field or connection can already have a sender of its own.
        guard pastesOnTheirWay.first?.id == id else { return }
        let paste = pastesOnTheirWay.removeFirst()
        pasteSender = nil
        if pastesOnTheirWay.isEmpty { dismissWaitingForText() }
        guard acceptsInput else { return discardPastes() }
        pasteDelivery = .input
        func sendNow(_ action: (SessionModel) -> Void) {
            guard let moment = paste.moment else { return action(self) }
            macDesk.sending(from: moment) { action(self) }
        }
        if let text = paste.text {
            if !paste.sharesClipboard {
                if let keys = paste.keys { send(keys.modifiersUp) }
                sendNow { $0.letGoOfModifiers(); $0.type(text) }
            } else if arrived {
                sendNow { $0.pressPaste(paste.keys) }
            } else {
                if let keys = paste.keys { send(keys.modifiersUp) }
                show(SessionBanner(
                    kind: .information, title: String(localized: "Couldn’t Paste", bundle: #bundle),
                    message: String(localized: "MiniBook couldn’t send the clipboard to the computer.", bundle: #bundle), needsAttention: true
                ))
            }
        } else if let missing = paste.missing {
            if case .nothing = missing, paste.pastesRemoteCopyInstead {
                sendNow { $0.pressPaste(paste.keys) }
            } else {
                if let keys = paste.keys { send(keys.modifiersUp) }
                reportNoPaste(missing)
            }
        }
        for action in paste.inputAfter { action(self) }
        if pasteDelivery == .password, pastesOnTheirWay.isEmpty {
            offerReturn(afterLogin: false)
        }
        if !pastesOnTheirWay.isEmpty { finishShortcut() }
        pasteDelivery = nil
        sendReadyPastes()
    }

    private func pressPaste(_ reserved: (press: [InputEvent], modifiersUp: [InputEvent])? = nil) {
        finishShortcut()
        let keys = reserved ?? pasteKeys()
        send(keys.press + keys.modifiersUp)
    }

    /// ⌘V for the remote machine. If ⌘ is already down there (held, or latched on screen) only V is
    /// pressed, so ⌘ is not let go of under the user's finger. The one-shot modifiers are this paste's from
    /// now on, and come up after it.
    private func pasteKeys() -> (press: [InputEvent], modifiersUp: [InputEvent]) {
        if computer.backendID == BackendID.tailRemote, callsCommandSuper {
            // On Omarchy the Command key is Super. Release it before sending Linux paste.
            letGoOfModifiers()
            let chord = Shortcut(id: "paste", title: String(localized: "Paste", bundle: #bundle),
                                 category: .editing, modifiers: .leftControl, key: .v).chord(holding: [])
            return (chord.press + chord.release, [])
        }
        let held = keyboard.modifiers
        let press: [InputEvent] = if held.hasCommand {
            [.down, .up].map { .key(KeyEvent(key: .v, charactersIgnoringModifiers: "v", modifiers: held, phase: $0)) }
        } else {
            { $0.press + $0.release }(Shortcut(id: "paste", title: String(localized: "Paste", bundle: #bundle), category: .editing, modifiers: .leftCommand, key: .v).chord(holding: held))
        }
        return (press, updateLatch { $0.consumeOneShots() })
    }

    /// A tap on a modifier key: off → next key only → locked → off. A full keyboard's right-hand
    /// keys pass `.right`, so the remote machine sees the right-hand key.
    public func tapModifier(_ modifier: ModifierLatch.Modifier, side: ModifierLatch.Side = .left) {
        if takesKeys { latch(modifier, side: side) }
    }

    private func latch(_ modifier: ModifierLatch.Modifier, side: ModifierLatch.Side) {
        guard acceptsInput else { return }
        sendWhatWaits()
        if isPasteOnItsWay { return afterPaste { $0.latch(modifier, side: side) } }
        send(updateLatch { $0.tap(modifier, side: side) })
    }

    private func consumeOneShotModifiers() {
        if isPasteOnItsWay { return afterPaste(registeringAction: false) { $0.consumeOneShotModifiers() } }
        guard uiState.modifiers.hasOneShots else { return }
        send(updateLatch { $0.consumeOneShots() })
    }

    /// A modifier held both physically and by the latch has only one down and one up on the
    /// remote machine. A change from either source leaves the other source's exact side alone.
    private func updateLatch(_ change: (inout ModifierLatch) -> [KeyEvent]) -> [InputEvent] {
        let changes = change(&uiState.modifiers)
        keyboard.latchedModifiers = uiState.modifiers.activeModifiers
        let held = keyboard.hardwareModifiers.subtracting(.function)
        return changes.compactMap { key in
            guard let flag = key.key?.modifier, held.isDisjoint(with: flag) else { return nil }
            var key = key
            key.modifiers.formUnion(held)
            return .key(key)
        }
    }

    private func sendKeyPresses(_ events: [InputEvent]) {
        for event in events {
            // A modifier down in several places, latched or on another keyboard, is one press there.
            if case .key(let event) = event, let key = event.key, let flag = key.modifier {
                let elsewhere = keyboard.pressCount(of: key) - (event.phase == .down ? 1 : 0)
                if elsewhere > 0 || keyboard.latchedModifiers.contains(flag) { continue }
            }
            deliver(event)
        }
    }

    private func send(_ events: [InputEvent]) {
        for event in events { deliver(event) }
    }

    private func deliver(_ event: InputEvent, isSecret: Bool = false, isByPerson: Bool = true) {
        if uiState.asksBeforeLoginPassword, event.actsOnRemote(on: desktopKind) { return }
        // While a file drag holds a remote button, even a move from here would release it.
        if case .pointer = event, fileDrags.holdsRemotePointer { return }
        if isByPerson, case .scroll = event { uiState.endPasswordReturn() }
        // On Hyprland even pointing at another window can give it the focus.
        let acts = isByPerson && event.actsOnRemote(on: desktopKind)
        if acts {
            noteAction()
            cancelLoginPassword()
            noteTyping(event)
        }
        finishShortcut()
        switch event {
        case .pointer(let pointer): fileDrags.pointerEventWillBeSent(pointer)
        case .releaseAll: fileDrags.allInputReleased()
        default: break
        }
        noteForSpaces(event)
        if isPasteOnItsWay {
            dismissQuit(for: event)
            return afterPaste(registeringAction: false) {
                $0.finishShortcut()
                if acts { $0.noteAction() }
                $0.transmit(event, isSecret: isSecret)
            }
        }
        transmit(event, isSecret: isSecret)
    }

    /// What was typed may be left in a password field, and whoever typed it unlocks the computer in their own way.
    private func noteTyping(_ event: InputEvent) {
        let isSent: Bool
        switch event {
        case .text(let text):
            guard let last = text.last else { return }
            isSent = last.isNewline
        case .key(let key):
            switch key.key {
            case .returnOrEnter?, .keypadEnter?: isSent = true
            case .escape?, .leftArrow?, .rightArrow?, .upArrow?, .downArrow?: return
            case let pressed? where pressed.modifier != nil: return
            default: isSent = false
            }
        default: return
        }
        lastTyped = isSent ? nil : dependencies.clock.uptime
        guard remoteAsksForPassword else { return }
        mayFieldHoldText = !isSent
        if !isSent { unlockPasswordKey = nil }
    }

    /// SSH and keystrokes travel separately. Never replay a command after waiting for text:
    /// it could act on a different window.
    private func canChangeWindows() -> Bool {
        guard !uiState.asksBeforeLoginPassword else { return false }
        let message: String?
        switch dictationPhase {
        case .starting, .listening:
            message = String(localized: "Stop dictation, then try again.", bundle: #bundle)
        case .finishing:
            message = String(localized: "Wait for dictation to finish, then try again.", bundle: #bundle)
        case nil, .failed:
            // An action calls off Unlock. An explicit Login Password waits for the chosen field.
            if loginPasswordTurn?.source != .loginPassword, !isPasteOnItsWay, session?.input.hasHeldInput == false, !commitMarkedText() {
                cancelLoginPassword()
                dismissWaitingForText()
                uiState.endPasswordReturn()
                inputRevision += 1
                return true
            }
            message = nil
        }
        showWaitingForText(message)
        return false
    }

    private func showWaitingForText(_ reason: String? = nil) {
        let message = reason ?? String(localized: "Wait for typing or pasting to finish, then try again.", bundle: #bundle)
        let notice = SessionBanner(kind: .information, title: String(localized: "Waiting for Text", bundle: #bundle), message: message, needsAttention: true)
        waitingForTextNotice = notice.id
        show(notice)
    }

    private func dismissWaitingForText() {
        guard let waitingForTextNotice else { return }
        self.waitingForTextNotice = nil
        if banner?.id == waitingForTextNotice { dismissBanner() }
    }

    private func noteAction() {
        uiState.endPasswordReturn()
        // The document already moved when the action was reserved. A newer word can be marked now.
        if deliveringPaste {
            pasteDelivery = .input
            return
        }
        if isReturnAwaited { isReturnAwaited = false }
        commitMarkedText()
        inputRevision += 1
    }

    private struct PasteOnItsWay {
        let id: UUID
        var text: String?
        var changeCount: Int?
        /// Until this device's clipboard has answered.
        var reading: Task<DeviceClipboardRead, Never>?
        /// What it answered in place of text.
        var missing: DeviceClipboardRead?
        /// Where there is nothing on this device's clipboard.
        var pastesRemoteCopyInstead = false
        var sharesClipboard = false
        var keys: (press: [InputEvent], modifiersUp: [InputEvent])?
        var moment: MacDesk.Moment?
        var inputAfter: [(SessionModel) -> Void] = []
    }

    /// `isSecret` keeps a password out of ``inputTally``.
    private func transmit(_ event: InputEvent, isSecret: Bool) {
        guard let input = session?.input else { return }
        // The question may have opened after a paste held this event back.
        dismissQuit(for: event)
        if !isSecret { inputTally.note(event, withText: dependencies.talliesText) }
        input.send(event)
        noteAppSwitch(event)
        // Whichever keyboard, button or gesture it came from.
        if event.stepsBetweenSpaces { macDesk.stepped() }
    }

    private func dismissQuit(for event: InputEvent) {
        guard let question = uiState.askedToQuit else { return }
        switch event {
        case .key(let key) where key.phase == .down:
            let command = key.modifiers.hasCommand || !commandsDown.isEmpty
            if event.stepsBetweenSpaces || command && (key.key == .tab || key.key == .h || key.key == .q) { cancelQuit() }
        case .pointer(let pointer) where !pointer.buttons.isEmpty && question.app == nil:
            cancelQuit()
        default: break
        }
    }

    /// What the person does on the Mac on the way to a Space they tapped. Noted at once, though a paste may
    /// hold it up: later nothing tells it from the keys pressed on the way.
    private func noteForSpaces(_ event: InputEvent) {
        switch event {
        case .key(let key):
            guard key.phase == .down else { break }
            let switchesApps = key.key == .tab && (key.modifiers.hasCommand || !commandsDown.isEmpty)
            macDesk.personActed(goesElsewhere: event.stepsBetweenSpaces || switchesApps)
        case .pointer(let pointer):
            macDesk.pointerMoved(on: macDesk.map?.display(shownAs: pointer.display, in: layout)?.id)
            if !pointer.buttons.isEmpty { macDesk.personActed() }
        case .scroll(let scroll):
            // One from before the tap may still be running out.
            if scroll.momentumPhase == .none { macDesk.personActed() }
        case .text, .gesture, .touch:
            macDesk.personActed()
        case .releaseAll:
            break
        }
    }

    /// ⌘Tab, whichever keyboards its keys are on: from the Tab until every ⌘ is up again, when the app
    /// comes forward, only the Mac knows which is in front.
    private func noteAppSwitch(_ event: InputEvent) {
        switch event {
        case .key(let key):
            if key.key == .tab, key.phase == .down, !commandsDown.isEmpty {
                isSwitchingApps = true
                return macDesk.switchedApps()
            }
            guard let flag = key.key?.modifier, flag.hasCommand else { return }
            if key.phase == .down { commandsDown.formUnion(flag) } else { commandsDown.subtract(flag) }
        case .releaseAll:
            commandsDown = []
        default:
            return
        }
        guard isSwitchingApps, commandsDown.isEmpty else { return }
        isSwitchingApps = false
        cancelQuit()
        macDesk.switchedApps()
    }

    /// Lets go of every button and modifier, locally and on the remote machine.
    public func releaseAllInput() {
        releaseAllInput(notifyingRemote: true)
    }

    private func releaseAllInput(notifyingRemote: Bool) {
        uiState.endPasswordReturn()
        finishShortcut(notifyingRemote: notifyingRemote)
        // A drag of this device's files over the picture holds the remote button too.
        fileDrags.dragExited()
        fileDrags.inputWillBeReleased(everything: notifyingRemote)
        cancelGestures()
        interact(relative: false) { pointerInterpreter.cancel(context: &$0) }
        if notifyingRemote, isPasteOnItsWay {
            keyRepeat?.cancel()
            return afterPaste(registeringAction: false) { $0.releaseKeyboard(notifyingRemote: true) }
        }
        releaseKeyboard(notifyingRemote: notifyingRemote)
    }

    private func releaseKeyboard(notifyingRemote: Bool, includingPointer: Bool = true) {
        keyRepeat?.cancel()
        let keyUps = keyboard.releaseAll()
        if notifyingRemote { sendKeyPresses(keyUps) }
        if !uiState.modifiers.isEmpty {
            let events = updateLatch { $0.releaseAll() }
            if notifyingRemote { send(events) }
        }
        if notifyingRemote && includingPointer { deliver(.releaseAll) }
    }

    // MARK: Banners and thumbnails

    private func showFallbackBanner(for outcome: ConnectionLadder.Outcome) {
        guard let fallback = outcome.fallbacks.last else {
            if !isSessionEncrypted {
                show(SessionBanner(
                    kind: .fallback,
                    title: String(localized: "Not Secure", bundle: #bundle),
                    message: SessionBanner.notEncryptedMessage
                ))
            } else if computer.backendID == BackendID.tailRemote, computer.display == .fitToDevice,
                      layout.displays.first?.kind == .physical {
                show(SessionBanner(
                    kind: .information,
                    title: String(localized: "Using the Primary Display", bundle: #bundle),
                    message: String(localized: "TailRemote couldn’t fit a virtual display to this device.", bundle: #bundle)
                ))
            }
            return
        }
        let why: String = switch fallback.failure {
        case .modeUnavailable(_, let reason): reason.explanation
        case .busy(let detail): detail
        default: fallback.failure.message
        }
        let info = outcome.session.info
        if !info.isEncrypted, !info.isTunnelled {
            show(SessionBanner(
                kind: .fallback,
                title: String(localized: "Screen Sharing Isn’t Encrypted", bundle: #bundle),
                message: String(localized: "\(fallback.step.mode.title) isn’t available. \(why) \(SessionBanner.notEncryptedMessage)", bundle: #bundle)
            ))
            return
        }
        show(SessionBanner(kind: .fallback, title: String(localized: "Connected in \(outcome.step.mode.title) Mode", bundle: #bundle), message: String(localized: "\(fallback.step.mode.title) isn’t available. \(why)", bundle: #bundle)))
    }

    /// One notice at a time. The latest wins, but one that only informs waits for one that comes first.
    func show(_ banner: SessionBanner) {
        guard phase == .connected else { return }
        if let shown = self.banner, shown.comesFirst, !banner.comesFirst {
            let wait = banner.duration(ofShort: dependencies.bannerDuration ?? .seconds(6))
            waitingBanner = (banner, dependencies.clock.uptime + wait / .seconds(1))
            return
        }
        self.banner = banner
        startBannerTimer()
    }

    private func startBannerTimer() {
        bannerTask?.cancel()
        guard !isBannerHeld, let banner, let duration = dependencies.bannerDuration.map(banner.duration(ofShort:)) else { return }
        let clock = dependencies.clock
        bannerTask = Task { [weak self] in
            try? await clock.sleep(for: duration)
            guard let self, !Task.isCancelled, self.banner?.id == banner.id else { return }
            self.dismissBanner()
        }
    }

    /// Saves the last frame as the computer's library thumbnail.
    public func captureThumbnail() {
        guard !computer.isDemo, renderer.hasFrame, let repository = dependencies.repository else { return }
        let (renderer, id) = (renderer, computer.id)
        Task.detached(priority: .utility) {
            guard let image = renderer.snapshot(maximumPixelDimension: 960), let data = ThumbnailEncoder.jpegData(from: image) else { return }
            await MainActor.run { repository.setThumbnail(data, id: id) }
        }
    }

    /// - Parameter dockedInputPanel: A choice for the lower pane folded like a laptop made just now.
    ///   Without one the stored choice is left as it is.
    private func savePreferences(dockedInputPanel: InputPanel? = nil) {
        guard let savedDefaults else {
            if let dockedInputPanel { inputPreferences.dockedInputPanel = dockedInputPanel }
            return
        }
        // Start from what is stored, so settings changed elsewhere while this session was open are kept.
        var preferences = SessionPreferences(defaults: savedDefaults)
        preferences.inputMode = inputModeBeforeExternal ?? uiState.inputMode
        if !computer.observeOnly { preferences.inputPanel = inputPanelBeforeDocking ?? uiState.inputPanel }
        if let dockedInputPanel { preferences.dockedInputPanel = dockedInputPanel }
        preferences.isFullScreen = uiState.isFullScreen
        preferences.areControlsCollapsed = uiState.areControlsCollapsed
        if uiState.zoomMode != .free { preferences.zoomMode = uiState.zoomMode }
        preferences.isAudioMuted = isAudioMuted
        preferences.isHDREnabled = isHDREnabled
        preferences.save(to: savedDefaults)
    }
}

// MARK: - Drags of files

/// Where a session's remote picture can be: on this device, or on an attached monitor.
public enum PictureSurface: Sendable, Hashable {
    case device
    case externalDisplay
}

extension SessionModel {
    /// The surface the drop well for a drag on the remote machine belongs on: the one where the
    /// remote pointer can be seen reaching it. With the picture only on the monitor, that is the
    /// monitor; the device is a trackpad then.
    public var dropWellSurface: PictureSurface {
        externalDisplayMode == .externalOnly && externalScreen != nil ? .externalDisplay : .device
    }

    /// The part of the shown display's picture that can be seen on a surface, in the surface's
    /// points. The remote pointer cannot leave the picture, so a drop well has to lie in this.
    public func visiblePicture(on surface: PictureSurface) -> ViewRect? {
        switch surface {
        case .externalDisplay:
            return externalDisplay?.id == selectedDisplay?.id ? externalContentFrame : nil
        case .device:
            let (picture, available) = (uiState.viewport.contentFrame, uiState.viewport.availableRect)
            let (minX, minY) = (max(picture.minX, available.minX), max(picture.minY, available.minY))
            let (maxX, maxY) = (min(picture.maxX, available.maxX), min(picture.maxY, available.maxY))
            return maxX > minX && maxY > minY ? ViewRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY) : nil
        }
    }
}

extension SessionModel: FileDragHost {
    var fileDragSessionState: SessionState? { session?.state }

    var pictureTakesFileDrags: Bool { acceptsInput && dropWellSurface == .device }

    func remotePlace(under point: ViewPoint) -> (display: DisplayID, position: PixelPoint)? {
        guard let display = selectedDisplay, uiState.viewport.contentFrame.contains(point) else { return nil }
        return (display.id, display.clamping(uiState.viewport.remotePoint(for: point)))
    }

    func fileDragMovedPointer(to position: PixelPoint) {
        uiState.pointerDisplay = nil
        uiState.pointer = position
        showLocalPointer()
    }

    var canTakeRemoteDrags: Bool { acceptsInput }

    func dropWellSurfacePoint(for position: PixelPoint, on display: DisplayID) -> ViewPoint? {
        guard let shown = selectedDisplay, shown.id == display else { return nil }
        switch dropWellSurface {
        case .device:
            return uiState.viewport.viewPoint(for: position)
        case .externalDisplay:
            guard let frame = visiblePicture(on: .externalDisplay), shown.pixelSize.width > 0, shown.pixelSize.height > 0 else { return nil }
            return ViewPoint(
                x: frame.x + position.x * frame.width / Double(shown.pixelSize.width),
                y: frame.y + position.y * frame.height / Double(shown.pixelSize.height)
            )
        }
    }

    var pointerOnDropWellSurface: ViewPoint? {
        pointerDisplay.flatMap { dropWellSurfacePoint(for: uiState.pointer, on: $0.id) }
    }

    /// Only what went wrong with a drag is told this way.
    func showFileDragNotice(_ banner: SessionBanner) {
        var banner = banner
        banner.needsAttention = true
        show(banner)
    }
}

extension ConnectionFailure {
    /// Whether an automatic reconnect should try again after this: the network or the computer
    /// may come back, or the viewer holding it may leave. Anything else would fail the same way,
    /// or ask the user the same question again.
    var isWorthRetrying: Bool {
        switch self {
        case .unreachable, .closed, .refused, .timedOut, .tunnelServerUnreachable, .busy: true
        default: false
        }
    }
}

private extension InputEvent {
    var stepsBetweenSpaces: Bool {
        guard case .key(let key) = self, key.phase == .down, key.modifiers.hasControl else { return false }
        return key.key == .leftArrow || key.key == .rightArrow
    }

    /// A person who does this has something else in mind than waiting for a password to be typed. The pointer may
    /// just pass over, and keys are let go of for many reasons.
    func actsOnRemote(on desktop: DesktopKind) -> Bool {
        switch self {
        case .key(let key): key.phase == .down
        case .pointer(let pointer): desktop == .omarchy || !pointer.buttons.isEmpty
        case .text, .gesture, .touch: true
        case .scroll, .releaseAll: false
        }
    }
}

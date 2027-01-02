// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12. Adapt session controls to the fold and full-screen desktop.

public import Foundation
import Observation
public import RemoteDesktopCore
public import RemoteDesktopInteraction

/// How touches on the remote display are interpreted.
public enum InputMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// The finger is the pointer.
    case touch
    /// The screen is a trackpad that moves a cursor.
    case trackpad
}

/// What the input controls have put at the bottom of the screen.
public enum InputPanel: String, Sendable, Hashable, Codable, CaseIterable {
    /// A trackpad surface that works like a Mac's.
    case trackpad
    /// A Mac-layout keyboard drawn by the app, which sends key codes.
    case deckKeyboard
    /// The keyboard of a screen that is not folded like a laptop: the system's, or MiniBook's own where
    /// ``SessionUIState/hasOwnKeyboard``.
    case systemKeyboard
    /// Nothing: the whole screen is the remote display.
    case hidden

    /// Whether the panel can be had folded like a laptop, where the lower pane always holds the
    /// trackpad or the Mac keyboard.
    public var isAvailableDocked: Bool { Self.choices(docked: true).contains(self) }

    /// What the panel becomes folded like a laptop: the trackpad stays the trackpad, and anything
    /// else becomes the Mac keyboard, which has a trackpad of its own in the room the pane leaves.
    public var docked: InputPanel {
        switch self {
        case .trackpad: .trackpad
        case .deckKeyboard, .systemKeyboard, .hidden: .deckKeyboard
        }
    }

    /// Input choices when the keyboard shares the screen with the desktop.
    public static let shown: [InputPanel] = [.trackpad, .systemKeyboard]

    public static func choices(docked: Bool) -> [InputPanel] {
        docked ? [.trackpad, .deckKeyboard] : shown + [.hidden]
    }

    /// Earlier versions could save the laptop keyboard as the default or last open panel.
    var undocked: InputPanel { self == .deckKeyboard ? .systemKeyboard : self }

    public var title: String {
        switch self {
        case .trackpad: String(localized: "Trackpad", bundle: #bundle)
        case .deckKeyboard: String(localized: "Mac Keyboard", bundle: #bundle)
        case .systemKeyboard: String(localized: "System Keyboard", bundle: #bundle)
        case .hidden: String(localized: "Hidden", bundle: #bundle)
        }
    }
}

/// What the input deck draws.
public enum DeckSurface: Sendable, Hashable {
    /// The trackpad alone.
    case trackpad
    /// The Mac keyboard, with a trackpad in whatever room the keys leave beside them.
    case keyboard
}

/// What the keyboard, trackpad and workspaces or apps switch chooses between, in the order it shows them.
public enum DeckPage: Sendable, Hashable {
    case keyboard
    case trackpad
    /// An Omarchy desktop's workspaces and the windows on them, with a trackpad below.
    case workspaces
    /// A Mac's running apps, its battery and a way to put it to sleep, with a trackpad below.
    case apps

    /// The page shares the deck with a trackpad below it, as the trackpad's page.
    public var isAboveTrackpad: Bool { self == .workspaces || self == .apps }
}

/// Local tasks that temporarily take the keyboard away from the remote desktop.
public enum SessionTool: Sendable, Identifiable {
    case composeText
    case gestureGuide
    case toolbarEditor

    public var id: Self { self }
}

/// A side of a display, as in a Mac's display arrangement.
public enum DisplayEdge: String, Sendable, Hashable, Codable, CaseIterable {
    case left
    case right
    case top
    case bottom

    /// The side across from this one: where the pointer comes into the next display.
    public var opposite: DisplayEdge {
        switch self {
        case .left: .right
        case .right: .left
        case .top: .bottom
        case .bottom: .top
        }
    }

    public var title: String {
        switch self {
        case .left: String(localized: "Left", bundle: #bundle)
        case .right: String(localized: "Right", bundle: #bundle)
        case .top: String(localized: "Above", bundle: #bundle)
        case .bottom: String(localized: "Below", bundle: #bundle)
        }
    }

    /// Whether `point` lies past this side of a display of `size` pixels.
    func isPassed(by point: PixelPoint, in size: PixelSize) -> Bool {
        switch self {
        case .left: point.x < 0
        case .right: point.x > Double(size.width - 1)
        case .top: point.y < 0
        case .bottom: point.y > Double(size.height - 1)
        }
    }

    /// How far along this side `point` is, from 0 (its top or left end) to 1.
    func fraction(of point: PixelPoint, in size: PixelSize) -> Double {
        let (position, length) = switch self {
        case .left, .right: (point.y, size.height)
        case .top, .bottom: (point.x, size.width)
        }
        guard length > 1 else { return 0.5 }
        return min(max(position / Double(length - 1), 0), 1)
    }

    /// The pixel on this side of a display of `size` pixels that is `fraction` of the way along it.
    func point(at fraction: Double, in size: PixelSize) -> PixelPoint {
        let (width, height) = (Double(max(size.width - 1, 0)), Double(max(size.height - 1, 0)))
        return switch self {
        case .left: PixelPoint(x: 0, y: fraction * height)
        case .right: PixelPoint(x: width, y: fraction * height)
        case .top: PixelPoint(x: fraction * width, y: 0)
        case .bottom: PixelPoint(x: fraction * width, y: height)
        }
    }
}

/// A way of holding the device that remembers a place of its own for the toolbar.
public enum ToolbarPose: String, Sendable, Hashable, CaseIterable {
    case upright, sideways
    /// The outer screen of an iPhone Duo.
    case shutUpright, shutSideways

    public init(isShut: Bool, isUpright: Bool) {
        self = isShut ? (isUpright ? .shutUpright : .shutSideways) : isUpright ? .upright : .sideways
    }

    var isShut: Bool { self == .shutUpright || self == .shutSideways }
}

/// Where the person put the toolbar.
public struct ToolbarPlace: Sendable, Hashable {
    /// `nil` until they move it.
    public var position: ControlStripPosition?
    /// It is in the column beside the camera, where the screen has one.
    public var isInColumn = true

    public init(position: ControlStripPosition? = nil, isInColumn: Bool = true) {
        self.position = position
        self.isInColumn = isInColumn
    }

    /// `nil`: where it starts on this screen.
    public func position(on screen: SessionLayout.Screen) -> ControlStripPosition? {
        if let column = screen.column, isInColumn { return ControlStripPosition(edge: column.edge) }
        return position
    }

    /// `columnEdge`: the edge with a free column, if there is one. A move there is into the column and leaves the
    /// place the toolbar has without it; any other is out of it.
    mutating func move(to new: ControlStripPosition, columnEdge: DisplayEdge?) {
        if columnEdge != nil { isInColumn = new.edge == columnEdge }
        if new.edge != columnEdge { position = new }
    }
}

/// The parts of the session interface that survive between sessions: each is left the way the user
/// last had it, in whichever session that was.
public struct SessionPreferences: Sendable, Hashable {
    public var inputMode: InputMode = .touch
    public var inputPanel: InputPanel = .hidden
    /// What the keyboard control shows when pressed with nothing showing, until another is chosen
    /// from its menu (Settings). Never ``InputPanel/hidden``.
    public var defaultInputPanel: InputPanel = .systemKeyboard
    /// What the user last chose for the lower pane folded like a laptop: the trackpad or the Mac
    /// keyboard. `nil` until they switch it there; folding then picks from the panel shown unfolded.
    public var dockedInputPanel: InputPanel?
    /// The remote display fills the screen: no bars, no clock, no home indicator.
    public var isFullScreen = false
    /// The control strip is folded away into its handle.
    public var areControlsCollapsed = false
    /// Those the person has moved the toolbar in.
    public var toolbarPlaces: [ToolbarPose: ToolbarPlace] = [:]
    /// What the keyboard button brings up, where the person has chosen.
    public var keyboardChoices: [LargeScreen: KeyboardChoice] = [:]
    /// Scale to Fit or Actual Size; a free zoom is not kept (it belongs to one desktop's size).
    public var zoomMode: ViewportModel.ZoomMode = .fit
    public var isAudioMuted = false
    /// High Performance displays are HDR where the screen showing them can show it.
    public var isHDREnabled = true
    /// Leaving the app puts the session in a Picture in Picture window.
    public var startsPictureInPicture = true
    /// Content follows the fingers (the default on Apple devices) rather than the scroll bar.
    public var naturalScrolling = true
    /// Multiplier for relative pointer movement in trackpad mode, 0.5 (slow) to 2 (fast).
    public var pointerSpeed = 1.0
    /// How far the pointer glides on after a flick in trackpad mode, from 0 (not at all) to 2 (twice as far).
    public var pointerMomentum = Self.defaultPointerMomentum
    public var clipboardMode: ClipboardMode = .explicit
    /// The side of Display 1 where a trackpad's pointer goes on to Display 2 (and of Display 2 to
    /// Display 3); it comes back across the opposite side.
    public var secondaryDisplayEdge: DisplayEdge = .right

    /// The width the person gave the trackpad beside the desktop. `nil` until they drag its edge.
    public var sidePanelWidth: Double?
    public var bottomPanelHeight: Double?

    public static let pointerSpeedRange: ClosedRange<Double> = 0.5...2.0
    public static let pointerMomentumRange: ClosedRange<Double> = 0...2
    /// What everyone has who never moved the slider: it is only saved once it differs. 0 ships it off.
    public static let defaultPointerMomentum = 1.0

    /// Where the panels for a fold or an attached mouse are kept, apart from ``inputPanel``.
    var panelStore = InputPanelStore()
    /// The panel to save in place of ``inputPanel`` while one of those shows.
    private var heldInputPanel: InputPanel?

    public init() {}

    /// Practice with the same pointer and scrolling as a real connection, starting from a clean desk.
    var practice: Self {
        var settings = Self()
        settings.naturalScrolling = naturalScrolling
        settings.pointerSpeed = pointerSpeed
        settings.pointerMomentum = pointerMomentum
        settings.inputPanel = .trackpad
        settings.dockedInputPanel = .deckKeyboard
        settings.clipboardMode = .off
        return settings
    }

    private static let inputModeKey = "session.inputMode"
    private static let inputPanelKey = "session.inputPanel"
    static let defaultInputPanelKey = "input.defaultPanel"
    private static let dockedInputPanelKey = "session.dockedInputPanel"
    private static let fullScreenKey = "session.fullScreen"
    private static let controlsCollapsedKey = "session.controlsCollapsed"
    static let naturalScrollingKey = "input.naturalScrolling"
    static let pointerSpeedKey = "input.pointerSpeed"
    private static let sidePanelWidthKey = "session.sidePanelWidth"
    private static let bottomPanelHeightKey = "session.bottomPanelHeight"
    static let pointerMomentumKey = "input.pointerMomentum"
    static let clipboardModeKey = "clipboard.mode"
    private static let zoomModeKey = "session.zoomMode"
    private static let audioMutedKey = "session.audioMuted"
    private static let hdrKey = "session.hdr"
    static let pictureInPictureKey = "session.pictureInPicture"
    static let secondaryDisplayEdgeKey = "input.secondaryDisplayEdge"

    public init(defaults: UserDefaults) {
        panelStore = InputPanelStore(defaults)
        heldInputPanel = defaults.string(forKey: InputPanelStore.heldPanelKey).flatMap(InputPanel.init(rawValue:))
        if let raw = defaults.string(forKey: Self.inputModeKey), let mode = InputMode(rawValue: raw) { inputMode = mode }
        if let raw = defaults.string(forKey: Self.inputPanelKey), let panel = InputPanel(rawValue: raw) { inputPanel = panel.undocked }
        if let raw = defaults.string(forKey: Self.defaultInputPanelKey), let panel = InputPanel(rawValue: raw), panel != .hidden {
            defaultInputPanel = panel.undocked
        }
        if let raw = defaults.string(forKey: Self.dockedInputPanelKey), let panel = InputPanel(rawValue: raw), panel.isAvailableDocked {
            dockedInputPanel = panel
        }
        isFullScreen = defaults.bool(forKey: Self.fullScreenKey)
        for pose in ToolbarPose.allCases { toolbarPlaces[pose] = ToolbarPlace(of: pose, in: defaults) }
        for screen in LargeScreen.allCases { keyboardChoices[screen] = defaults.string(forKey: screen.preferenceKey).flatMap(KeyboardChoice.init(rawValue:)) }
        areControlsCollapsed = defaults.bool(forKey: Self.controlsCollapsedKey)
        if defaults.object(forKey: Self.naturalScrollingKey) != nil { naturalScrolling = defaults.bool(forKey: Self.naturalScrollingKey) }
        if defaults.object(forKey: Self.pointerSpeedKey) != nil {
            let stored = defaults.double(forKey: Self.pointerSpeedKey)
            if stored.isFinite { pointerSpeed = min(max(stored, Self.pointerSpeedRange.lowerBound), Self.pointerSpeedRange.upperBound) }
        }
        let storedWidth = defaults.double(forKey: Self.sidePanelWidthKey)
        let storedHeight = defaults.double(forKey: Self.bottomPanelHeightKey)
        if storedWidth.isFinite, storedWidth > 0 { sidePanelWidth = storedWidth }
        if storedHeight.isFinite, storedHeight > 0 { bottomPanelHeight = storedHeight }
        if defaults.object(forKey: Self.pointerMomentumKey) != nil {
            let stored = defaults.double(forKey: Self.pointerMomentumKey)
            if stored.isFinite { pointerMomentum = min(max(stored, Self.pointerMomentumRange.lowerBound), Self.pointerMomentumRange.upperBound) }
        }
        if let raw = defaults.string(forKey: Self.clipboardModeKey), let mode = ClipboardMode(rawValue: raw) { clipboardMode = mode }
        switch defaults.string(forKey: Self.zoomModeKey) {
        case "actualSize": zoomMode = .actualSize
        default: zoomMode = .fit
        }
        isAudioMuted = defaults.bool(forKey: Self.audioMutedKey)
        if defaults.object(forKey: Self.hdrKey) != nil { isHDREnabled = defaults.bool(forKey: Self.hdrKey) }
        if defaults.object(forKey: Self.pictureInPictureKey) != nil { startsPictureInPicture = defaults.bool(forKey: Self.pictureInPictureKey) }
        if let raw = defaults.string(forKey: Self.secondaryDisplayEdgeKey), let edge = DisplayEdge(rawValue: raw) { secondaryDisplayEdge = edge }
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(inputMode.rawValue, forKey: Self.inputModeKey)
        defaults.set((heldInputPanel ?? inputPanel).rawValue, forKey: Self.inputPanelKey)
        defaults.set(defaultInputPanel.rawValue, forKey: Self.defaultInputPanelKey)
        defaults.set(dockedInputPanel?.rawValue, forKey: Self.dockedInputPanelKey)
        defaults.set(isFullScreen, forKey: Self.fullScreenKey)
        for (pose, place) in toolbarPlaces { place.save(as: pose, in: defaults) }
        for (screen, choice) in keyboardChoices { defaults.set(choice.rawValue, forKey: screen.preferenceKey) }
        defaults.set(areControlsCollapsed, forKey: Self.controlsCollapsedKey)
        defaults.set(naturalScrolling, forKey: Self.naturalScrollingKey)
        defaults.set(pointerSpeed, forKey: Self.pointerSpeedKey)
        defaults.set(sidePanelWidth, forKey: Self.sidePanelWidthKey)
        defaults.set(bottomPanelHeight, forKey: Self.bottomPanelHeightKey)
        defaults.set(pointerMomentum == Self.defaultPointerMomentum ? nil : pointerMomentum, forKey: Self.pointerMomentumKey)
        defaults.set(clipboardMode.rawValue, forKey: Self.clipboardModeKey)
        let zoom: String = switch zoomMode {
        case .actualSize: "actualSize"
        default: "fit"
        }
        defaults.set(zoom, forKey: Self.zoomModeKey)
        defaults.set(isAudioMuted, forKey: Self.audioMutedKey)
        defaults.set(isHDREnabled, forKey: Self.hdrKey)
        defaults.set(startsPictureInPicture, forKey: Self.pictureInPictureKey)
        defaults.set(secondaryDisplayEdge.rawValue, forKey: Self.secondaryDisplayEdgeKey)
    }

    public var gestureConfiguration: GestureConfiguration {
        var configuration = GestureConfiguration()
        configuration.naturalScrolling = naturalScrolling
        configuration.pointerSpeed = pointerSpeed
        configuration.pointerMomentum = pointerMomentum
        return configuration
    }
}

extension ToolbarPlace {
    private enum Key {
        static let edge = "controlsEdge", fraction = "controlsFraction", isInColumn = "toolbarInColumn"
        static func prefix(_ pose: ToolbarPose) -> String { "session.\(pose.rawValue)." }
    }

    /// `nil` where the person has not moved it.
    fileprivate init?(of pose: ToolbarPose, in defaults: UserDefaults) {
        if let own = Self(prefix: Key.prefix(pose), in: defaults) {
            self = own
            return
        }
        // Until 1.3.0 Beta 2 upright and sideways shared a place, and before that so did open and shut.
        let open = Self(prefix: "session.", in: defaults)
        guard var place = pose.isShut ? Self(prefix: "session.shut.", in: defaults) ?? open.map({ Self(position: $0.position, isInColumn: $0.position == nil) }) : open
        else { return nil }
        // Put at a side while the device was held sideways, it came along to the side of an upright one.
        if pose == .upright, place.position?.edge.isVertical == true { place.position = nil }
        guard place != Self() else { return nil }
        self = place
    }

    private init?(prefix: String, in defaults: UserDefaults) {
        let edge = defaults.string(forKey: prefix + Key.edge).flatMap(DisplayEdge.init(rawValue:))
        let isInColumn = defaults.object(forKey: prefix + Key.isInColumn) == nil ? nil : defaults.bool(forKey: prefix + Key.isInColumn)
        guard edge != nil || isInColumn != nil else { return nil }
        self.init(position: edge.map { ControlStripPosition(edge: $0, fraction: defaults.object(forKey: prefix + Key.fraction) as? Double ?? 0.5) },
                  isInColumn: isInColumn ?? true)
    }

    fileprivate func save(as pose: ToolbarPose, in defaults: UserDefaults) {
        let prefix = Key.prefix(pose)
        defaults.set(position?.edge.rawValue, forKey: prefix + Key.edge)
        defaults.set(position?.fraction, forKey: prefix + Key.fraction)
        defaults.set(isInColumn, forKey: prefix + Key.isInColumn)
    }
}

/// Everything about how a session is being looked at and controlled, as opposed to what the session
/// is. It lives in the model, not in view state, so folding the device, moving to another window or
/// re-creating a view loses nothing. Each property is observed on its own: a pinch updates
/// ``viewport`` many times a second without invalidating views that only read, say, ``inputMode``.
@MainActor
@Observable
public final class SessionUIState {
    /// Zoom and pan of the shown display.
    public internal(set) var viewport = ViewportModel() {
        didSet { if zoomMode != viewport.mode { zoomMode = viewport.mode } }
    }
    /// The viewport's zoom mode, kept apart so that the menus showing it are not drawn again at
    /// every step of a pan or a pinch.
    public private(set) var zoomMode: ViewportModel.ZoomMode = .fit
    /// The locally tracked pointer, in the shown display's pixels.
    public internal(set) var pointer: PixelPoint = .zero
    /// The pointer carries something in this session. Shown as well as felt, for a device or a person without haptics.
    public private(set) var isDragging = false

    /// The feedback of a drag can come after its button has already gone up again.
    func noted(_ feedback: InteractionEffect.Feedback, isHolding: Bool) {
        if feedback == .dragBegan, isHolding, !isDragging { isDragging = true }
    }

    func pointerDragEnded() {
        if isDragging { isDragging = false }
    }

    public internal(set) var selectedDisplay: DisplayID?
    /// The display on the monitor, while a trackpad has taken the pointer across to it (Both
    /// Displays); ``pointer`` is then in its pixels. `nil` while the pointer is on the shown display.
    public internal(set) var pointerDisplay: DisplayID?
    public internal(set) var inputMode: InputMode
    var askedToQuit: SessionModel.QuitQuestion?
    /// What the keyboard control last chose for the bottom of the screen.
    public internal(set) var inputPanel: InputPanel {
        didSet {
            guard inputPanel != oldValue else { return }
            askedToQuit = nil
            if showsKeyboard { endPasswordReturn() }
            if !isApplyingPanel {
                isOpeningUndecided = false
                if !isDeckDocked { panelStore.remember(inputPanel, in: panelContext) }
                // The choice that iOS had interrupted is no longer the one to keep.
                if panelContext == .standard, !isDeckDocked { panelStore.hold(nil) }
                if inputPanel == .systemKeyboard, !isDeckDocked { hasAskedForKeyboard = true }
            }
            isKeyboardPutAway = false
            // What the last one covered says nothing of the next.
            keyboardHeight = nil
            isMoreGivingWay = false
        }
    }
    @ObservationIgnored var panelStore: InputPanelStore
    @ObservationIgnored var panelContext = InputPanelContext.standard
    /// The panel outside the present ``panelContext``.
    @ObservationIgnored var standardPanel: InputPanel
    /// What was attached when the session first showed.
    @ObservationIgnored var openingAccessories: InputAccessories?
    /// It is not yet certain what was attached then, and the person has neither pointed nor chosen a panel.
    @ObservationIgnored var isOpeningUndecided = true
    /// More is in the panels' place. ``inputPanel`` is what comes back once it closes.
    public internal(set) var isMoreOpen = false {
        didSet {
            guard isMoreOpen != oldValue else { return }
            if isMoreOpen { askedToQuit = nil }
            keyboardHeight = nil
            isMoreGivingWay = false
            if oldValue { letMoreGiveWay() }
        }
    }
    /// More is closed and still shown, for the system keyboard to come up over.
    public internal(set) var isMoreGivingWay = false
    func letMoreGiveWay() { isMoreGivingWay = isKeyboardRequested }
    @ObservationIgnored private(set) var isApplyingPanel = false

    /// Shows a panel that the person did not choose just now.
    func applyPanel(_ change: () -> Void) {
        isApplyingPanel = true
        change()
        isApplyingPanel = false
    }

    /// True while the layout has given the deck a pane of its own (a device folded like a laptop).
    /// Reported by the view layer; it is a fact about the device's pose, not a user choice.
    public internal(set) var isDeckDocked = false {
        didSet {
            if showsKeyboard { endPasswordReturn() }
            // Turned from a book straight into a laptop, the panel to come back to is not the book's.
            guard isDeckDocked, !oldValue, panelContext == .book else { return }
            applyPanel { inputPanel = standardPanel }
            panelContext = .standard
            panelStore.hold(nil)
        }
    }
    /// How far the trackpad beside the Mac keyboard has grown over the keys, from 0 to 1: it rises
    /// as a finger on it nears the keys, is 1 from when the finger reaches them, and falls back to 0
    /// when the last finger lifts.
    public internal(set) var deckTrackpadGrowth = 0.0
    /// The ids of the Mac keyboard's keys under a finger, held or waiting to see what the finger
    /// does: drawn pressed.
    public internal(set) var deckPressedKeys: Set<String> = []
    /// What the page of the docked deck, with the row of workspaces above it, has a key or a button for as it is
    /// laid out. Reported by the view layer, which knows the room there is.
    var dockedCommands: Set<SessionCommand> = []
    /// A finger has used the deck's trackpad in this session.
    public internal(set) var hasUsedDeckTrackpad = false
    /// A finger holds a modifier on the toolbar, whose keys then do not scroll: a thumb
    /// that drifts would let go of it.
    public internal(set) var isAccessoryModifierHeld = false
    /// The user chose full screen: no bars and no system overlays. Kept across sessions.
    public internal(set) var isFullScreen: Bool
    /// The app's window is smaller than the screen (iPad). A session in a window is always shown
    /// full screen, at the window's size; that is not the user's choice and is not kept.
    public internal(set) var isWindowed = false
    /// Whether the remote display fills its window now, with no title bar.
    public var showsFullScreen: Bool { isDeckDocked || isWindowed || isFullScreen }
    /// The control strip is folded into its handle.
    public internal(set) var areControlsCollapsed: Bool
    /// See ``SessionPreferences/toolbarPlaces``.
    public internal(set) var toolbarPlaces: [ToolbarPose: ToolbarPlace]
    /// The screen has room for MiniBook's own keyboard. Reported by the view layer.
    public internal(set) var largeScreen: LargeScreen?
    /// Which rows MiniBook's own keyboard had last.
    public internal(set) var topRow: SessionLayout.TopRow?
    /// See ``SessionLayout/yieldsToKeyboard``.
    public internal(set) var yieldedToKeyboard: SessionLayout.Yielded?
    /// See ``SessionPreferences/keyboardChoices``.
    public internal(set) var keyboardChoices: [LargeScreen: KeyboardChoice]
    /// How often the person closed a keyboard that had the switch beside the toolbar.
    var keyboardSwitchTimes: [LargeScreen: Int] = [:]
    public internal(set) var hasHardwareKeyboard = false
    /// Since the hardware keyboard was attached.
    @ObservationIgnored var hasAskedForKeyboard = false
    /// The hardware keyboard took the place of the one on the screen, which comes back after it.
    @ObservationIgnored var isKeyboardPutAway = false
    /// See ``SessionPreferences/sidePanelWidth``.
    public internal(set) var sidePanelWidth: Double?
    public internal(set) var bottomPanelHeight: Double?
    /// A finger has the edge of the trackpad beside the desktop, which follows it at once.
    public internal(set) var isSidePanelDragged = false
    /// The trackpad is beside the desktop with an edge to drag: not where a fold sets its width.
    public internal(set) var isSidePanelResizable = false
    public internal(set) var isBottomPanelResizable = false
    var draggedPanelHeight: Double?
    public var isPanelDragged: Bool { isSidePanelDragged || draggedPanelHeight != nil }
    /// What the person pinned to each kind of desktop's toolbar, for those they have chosen it for.
    var pinned: [DesktopKind: PinnedCommands] = [:]
    var keptButtonIDs: [DesktopKind: String] = [:]
    /// How far up from the bottom of the screen the system keyboard goes, whoever has it. `nil` until the system
    /// has said so since the panel changed.
    public internal(set) var keyboardHeight: Double?
    public internal(set) var keyboardCover = KeyboardCover()
    /// The window it was reported for.
    var keyboardWindow = ViewSize(width: 0, height: 0)
    public internal(set) var modifiers = ModifierLatch() {
        didSet { if areSuggestionsDismissed, modifiers.activeModifiers != oldValue.activeModifiers { areSuggestionsDismissed = false } }
    }
    /// The person has pointed since the modifiers that are on were pressed. See ``SessionModel/modifierSuggestions``.
    public internal(set) var areSuggestionsDismissed = false
    /// How far up the system keyboard goes, on this device.
    public internal(set) var keyboardReaches: KeyboardReaches
    /// The last look for the front window to zoom to.
    var windowZoomCheck: WindowZoomCheck?
    /// How often a zoom to it was asked for. A later one takes the place of one still looking.
    @ObservationIgnored var windowZooms = 0
    public internal(set) var isFilesPresented = false
    public internal(set) var presentedTool: SessionTool?
    public var isComposingText: Bool { presentedTool == .composeText }
    /// The field for a password to type at the remote machine is showing. It has the keyboard while
    /// it does.
    public internal(set) var isPasswordEntryPresented = false
    /// It takes no password any more, but still has the keyboard, until the person puts it away.
    public internal(set) var passwordEntryStop: PasswordEntryStop?
    /// Whether to type the computer's own password is asked first. Keys go nowhere meanwhile.
    public internal(set) var asksBeforeLoginPassword = false
    /// Something on this device has the keys.
    var keepsKeysHere: Bool { isPasswordEntryPresented || asksBeforeLoginPassword }

    init(preferences: SessionPreferences) {
        inputMode = preferences.inputMode
        inputPanel = preferences.inputPanel
        standardPanel = preferences.inputPanel
        panelStore = preferences.panelStore
        keyboardReaches = preferences.panelStore.reaches
        isFullScreen = preferences.isFullScreen
        areControlsCollapsed = preferences.areControlsCollapsed
        toolbarPlaces = preferences.toolbarPlaces
        keyboardChoices = preferences.keyboardChoices
        sidePanelWidth = preferences.sidePanelWidth
        bottomPanelHeight = preferences.bottomPanelHeight
        viewport.setMode(preferences.zoomMode)
        zoomMode = viewport.mode
        AccessoryDiscovery.shared.start()
    }

    /// What the deck draws, if anything. Folded like a laptop the lower pane is always in use, by
    /// the trackpad unless the keyboard control chose a keyboard.
    public var deckSurface: DeckSurface? { closingPanel ?? openPanel }

    /// Closed and still on the screen. Only for UI tests, which are too slow for the moment that takes.
    var closingPanel: DeckSurface?

    /// What the deck has been told to show, whatever is still on the screen.
    var openPanel: DeckSurface? {
        if isDeckDocked { return inputPanel.docked == .trackpad ? .trackpad : .keyboard }
        // The password field brings the system keyboard up; the deck makes way and comes back.
        if isPasswordEntryPresented { return nil }
        if inputPanel == .systemKeyboard, hasOwnKeyboard { return .keyboard }
        return inputPanel == .trackpad ? .trackpad : nil
    }

    /// The trackpad has the workspace map or a Mac's apps above it, where there are any: whichever of
    /// the two was used last, folded like a laptop or not.
    public internal(set) var isWorkspaceMapChosen = false {
        didSet { if !isWorkspaceMapChosen { askedToQuit = nil } }
    }

    /// Only the overlay needs space in the viewport. A docked deck has a separate pane.
    public var hasOverlayDeck: Bool { !isDeckDocked && deckSurface != nil }

    /// Fit & Hide Controls can dismiss a keyboard, but leaves a docked pane or a password in progress alone.
    public var canShowDesktopOnly: Bool { !isDeckDocked && !isPasswordEntryPresented }

    var showsKeyboard: Bool { isKeyboardRequested || deckSurface == .keyboard }
    var passwordReturn: PasswordReturn?
    func endPasswordReturn() {
        if passwordReturn != nil { passwordReturn = nil }
    }

    /// Whether the system keyboard should be up. Never while the deck has a pane of its own.
    public var isKeyboardRequested: Bool { !isDeckDocked && !hasOwnKeyboard && inputPanel == .systemKeyboard && !isMoreOpen }
}

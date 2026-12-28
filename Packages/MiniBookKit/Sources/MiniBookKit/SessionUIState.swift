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
    /// The system keyboard, with the bar of Mac keys above it.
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

/// Which keys the bar above the system keyboard is showing.
public enum AccessoryPage: String, Sendable, Hashable, Codable {
    /// Modifiers, escape, tab, forward delete and the arrows.
    case keys
    /// F1 to F12.
    case functionKeys
    /// Every other key a remote keyboard has that the system keyboard lacks: navigation, F13 to F20,
    /// the PC system keys and the numeric keypad.
    case moreKeys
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
    public var controlStripPosition: ControlStripPosition?
    public var accessoryPage: AccessoryPage = .keys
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

    /// The toolbar is in the free column at the screen's edge, where the screen has one.
    public var isToolbarInColumn = true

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
    private static let defaultInputPanelKey = "input.defaultPanel"
    private static let dockedInputPanelKey = "session.dockedInputPanel"
    private static let fullScreenKey = "session.fullScreen"
    private static let controlsEdgeKey = "session.controlsEdge"
    private static let controlsFractionKey = "session.controlsFraction"
    private static let controlsCollapsedKey = "session.controlsCollapsed"
    private static let naturalScrollingKey = "input.naturalScrolling"
    private static let pointerSpeedKey = "input.pointerSpeed"
    private static let sidePanelWidthKey = "session.sidePanelWidth"
    private static let pointerMomentumKey = "input.pointerMomentum"
    private static let toolbarInColumnKey = "session.toolbarInColumn"
    private static let clipboardModeKey = "clipboard.mode"
    private static let accessoryPageKey = "session.accessoryPage"
    private static let zoomModeKey = "session.zoomMode"
    private static let audioMutedKey = "session.audioMuted"
    private static let hdrKey = "session.hdr"
    private static let pictureInPictureKey = "session.pictureInPicture"
    private static let secondaryDisplayEdgeKey = "input.secondaryDisplayEdge"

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
        if let raw = defaults.string(forKey: Self.controlsEdgeKey), let edge = DisplayEdge(rawValue: raw) {
            let fraction = defaults.object(forKey: Self.controlsFractionKey) as? Double
            controlStripPosition = ControlStripPosition(edge: edge, fraction: fraction ?? 0.5)
        }
        areControlsCollapsed = defaults.bool(forKey: Self.controlsCollapsedKey)
        if defaults.object(forKey: Self.naturalScrollingKey) != nil { naturalScrolling = defaults.bool(forKey: Self.naturalScrollingKey) }
        if defaults.object(forKey: Self.pointerSpeedKey) != nil {
            let stored = defaults.double(forKey: Self.pointerSpeedKey)
            if stored.isFinite { pointerSpeed = min(max(stored, Self.pointerSpeedRange.lowerBound), Self.pointerSpeedRange.upperBound) }
        }
        let storedWidth = defaults.double(forKey: Self.sidePanelWidthKey)
        if storedWidth.isFinite, storedWidth > 0 { sidePanelWidth = storedWidth }
        if defaults.object(forKey: Self.pointerMomentumKey) != nil {
            let stored = defaults.double(forKey: Self.pointerMomentumKey)
            if stored.isFinite { pointerMomentum = min(max(stored, Self.pointerMomentumRange.lowerBound), Self.pointerMomentumRange.upperBound) }
        }
        if defaults.object(forKey: Self.toolbarInColumnKey) != nil { isToolbarInColumn = defaults.bool(forKey: Self.toolbarInColumnKey) }
        if let raw = defaults.string(forKey: Self.clipboardModeKey), let mode = ClipboardMode(rawValue: raw) { clipboardMode = mode }
        if let raw = defaults.string(forKey: Self.accessoryPageKey), let page = AccessoryPage(rawValue: raw) { accessoryPage = page }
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
        defaults.set(controlStripPosition?.edge.rawValue, forKey: Self.controlsEdgeKey)
        defaults.set(controlStripPosition?.fraction, forKey: Self.controlsFractionKey)
        defaults.set(areControlsCollapsed, forKey: Self.controlsCollapsedKey)
        defaults.set(naturalScrolling, forKey: Self.naturalScrollingKey)
        defaults.set(pointerSpeed, forKey: Self.pointerSpeedKey)
        defaults.set(sidePanelWidth, forKey: Self.sidePanelWidthKey)
        defaults.set(pointerMomentum == Self.defaultPointerMomentum ? nil : pointerMomentum, forKey: Self.pointerMomentumKey)
        defaults.set(isToolbarInColumn, forKey: Self.toolbarInColumnKey)
        defaults.set(clipboardMode.rawValue, forKey: Self.clipboardModeKey)
        defaults.set(accessoryPage.rawValue, forKey: Self.accessoryPageKey)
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
    /// What the keyboard control last chose for the bottom of the screen.
    public internal(set) var inputPanel: InputPanel {
        didSet {
            guard inputPanel != oldValue else { return }
            if !isApplyingPanel {
                isOpeningUndecided = false
                if !isDeckDocked { panelStore.remember(inputPanel, in: panelContext) }
                // The choice that iOS had interrupted is no longer the one to keep.
                if panelContext == .standard { panelStore.hold(nil) }
            }
            panelChanged?(inputPanel)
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
    @ObservationIgnored private var isApplyingPanel = false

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
    /// A finger holds a modifier in the bar above the system keyboard, which then does not scroll: a thumb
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
    /// Until the first drag, the toolbar follows the system's bar placement.
    public internal(set) var controlStripPosition: ControlStripPosition?
    /// See ``SessionPreferences/sidePanelWidth``.
    public internal(set) var sidePanelWidth: Double?
    /// See ``SessionPreferences/isToolbarInColumn``.
    public internal(set) var isToolbarInColumn: Bool
    /// The trackpad is beside the desktop with an edge to drag: not where a fold sets its width.
    public internal(set) var isSidePanelResizable = false
    /// What the person pinned to each kind of desktop's toolbar, for those they have chosen it for.
    var pinned: [DesktopKind: PinnedCommands] = [:]
    var keptButtonIDs: [DesktopKind: String] = [:]
    /// Insets left for the keyboard and deck. Separate so toolbar layout need not observe every pan.
    public internal(set) var inputInsets = ViewInsets.zero
    public var bottomObstruction: Double { inputInsets.bottom }
    public internal(set) var modifiers = ModifierLatch() {
        didSet { if areSuggestionsDismissed, modifiers.activeModifiers != oldValue.activeModifiers { areSuggestionsDismissed = false } }
    }
    /// The person has pointed since the modifiers that are on were pressed. See ``SessionModel/modifierSuggestions``.
    public internal(set) var areSuggestionsDismissed = false
    /// The four arrows that a tap on the direction key opens are over the desktop.
    public internal(set) var isArrowPadShown = false
    /// The keyboard has Escape, Tab, the direction key, Shift and Paste in a row of their own below its bar, or the
    /// trackpad in its place has the last two. The bar need not have them too.
    public internal(set) var hasSharedKeys = false
    /// What the desktop is kept clear of once the keyboard is gone. See ``SessionModel/reservePanel(_:isForKeyboard:)``.
    @ObservationIgnored public internal(set) var panelReserve = 0.0
    /// Makes that room as the panel changes. See ``SessionModel/setUprightPanel(height:)``.
    @ObservationIgnored var panelChanged: ((InputPanel) -> Void)?
    /// How far up a phone's keyboard goes, on this device.
    public internal(set) var keyboardReaches: KeyboardReaches
    /// The last look for the front window to zoom to.
    var windowZoomCheck: WindowZoomCheck?
    /// How often a zoom to it was asked for. A later one takes the place of one still looking.
    @ObservationIgnored var windowZooms = 0
    public internal(set) var accessoryPage: AccessoryPage = .keys
    public internal(set) var isFilesPresented = false
    public internal(set) var presentedTool: SessionTool?
    public var isComposingText: Bool { presentedTool == .composeText }
    /// The field for a password to type at the remote machine is showing. It has the keyboard while
    /// it does.
    public internal(set) var isPasswordEntryPresented = false

    init(preferences: SessionPreferences) {
        inputMode = preferences.inputMode
        inputPanel = preferences.inputPanel
        standardPanel = preferences.inputPanel
        panelStore = preferences.panelStore
        keyboardReaches = preferences.panelStore.reaches
        isFullScreen = preferences.isFullScreen
        areControlsCollapsed = preferences.areControlsCollapsed
        controlStripPosition = preferences.controlStripPosition
        sidePanelWidth = preferences.sidePanelWidth
        isToolbarInColumn = preferences.isToolbarInColumn
        accessoryPage = preferences.accessoryPage
        viewport.setMode(preferences.zoomMode)
        zoomMode = viewport.mode
        AccessoryDiscovery.shared.start()
    }

    /// What the deck draws, if anything. Folded like a laptop the lower pane is always in use, by
    /// the trackpad unless the keyboard control chose a keyboard.
    public var deckSurface: DeckSurface? {
        if isDeckDocked { return inputPanel.docked == .trackpad ? .trackpad : .keyboard }
        // The password field brings the system keyboard up; the deck makes way and comes back.
        if isPasswordEntryPresented { return nil }
        return inputPanel == .trackpad ? .trackpad : nil
    }

    /// The trackpad has the workspace map or a Mac's apps above it, where there are any: whichever of
    /// the two was used last, folded like a laptop or not.
    public internal(set) var isWorkspaceMapChosen = false

    /// Only the overlay needs space in the viewport. A docked deck has a separate pane.
    public var hasOverlayDeck: Bool { !isDeckDocked && deckSurface != nil }

    /// A trackpad stands in the system keyboard's place, under its row of keys.
    var wantsTrackpadInKeyboard = false
    public var isTrackpadInKeyboard: Bool { wantsTrackpadInKeyboard && isKeyboardRequested }

    /// How much of the free column at the screen's edge the desktop has, while neither the toolbar nor the
    /// trackpad is there. The row above the system keyboard is as wide.
    public internal(set) var openColumn = 0.0

    /// The stage actually has the toolbar in the column, independent of its saved placement.
    public internal(set) var toolbarOccupiesColumn = false

    /// The toolbar follows a finger where there is a free column, and can pass under the trackpad before it.
    public internal(set) var isToolbarDraggedPastTrackpad = false

    var keyboardAccessoryVisible = false

    /// The accessory can take over without covering the bottom, including with a floating keyboard.
    public var usesKeyboardToolbar: Bool { isKeyboardRequested && keyboardAccessoryVisible }

    /// Fit & Hide Controls can dismiss a keyboard, but leaves a docked pane or a password in progress alone.
    public var canShowDesktopOnly: Bool { !isDeckDocked && !isPasswordEntryPresented }

    /// Changing the saved collapse state requires the floating strip or its handle.
    public var canCollapseControls: Bool { canShowDesktopOnly && !usesKeyboardToolbar && !toolbarOccupiesColumn }

    /// Whether the system keyboard should be up. Never while the deck has a pane of its own.
    public var isKeyboardRequested: Bool { !isDeckDocked && inputPanel == .systemKeyboard }
}

// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13 for MiniBook.

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MiniBookKit

/// The UIKit view that takes raw touches, pointer events and key input for a session.
///
/// Touches are not run through gesture recognisers: every event is handed, whole, to the session
/// model, whose interpreters decide what it means. On the remote display the view is also the first
/// responder, so text from the software keyboard, input methods and dictation arrives here, and so do
/// the presses of a hardware keyboard.
struct InputCapture: View {
    let session: SessionModel
    let surface: SessionModel.TouchSurface
    /// Whether the view should hold first responder (remote display only).
    var takesKeyboard = false
    var showsKeyboard = false
    var accessibilityLabel = ""
    var accessibilityHint = ""
    /// UI tests read what was sent from the view's accessibility value. Nobody else may: it holds
    /// what was last typed.
    var reportsDiagnostics = false
    /// The deck only: where its keys and trackpad are, in the view's coordinates.
    var deckLayout: DeckLayout?
    /// The deck only: it shows the Mac keyboard or the map of workspaces, not the trackpad alone.
    var deckShowsKeys = false
    /// The deck only: the panel it belongs to.
    var deckPanel: DeckSurface?
    var followsDesktop = false
    /// The deck only: the parts of the view that are trackpad while no finger is down, in the view's
    /// coordinates. Each is an element of its own for VoiceOver and UI tests.
    var trackpadFrames: [CGRect] = []

    var body: some View {
        InputCaptureHost(capture: self)
            .overlay { if surface == .stage { StageInputOverlay(session: session) } }
    }
}

private struct InputCaptureHost: UIViewRepresentable {
    let capture: InputCapture

    func makeUIView(context: Context) -> InputCaptureView {
        InputCaptureView(surface: capture.surface)
    }

    func updateUIView(_ view: InputCaptureView, context: Context) {
        view.session = capture.session
        view.accessibilityLabel = capture.accessibilityLabel
        view.accessibilityHint = capture.accessibilityHint.isEmpty ? nil : capture.accessibilityHint
        view.reportsDiagnostics = capture.reportsDiagnostics
        view.deckLayout = capture.deckLayout
        view.deckShowsKeys = capture.deckShowsKeys
        view.deckPanel = capture.deckPanel
        view.followsDesktop = capture.followsDesktop
        view.trackpadFrames = capture.trackpadFrames
        // Read so that this view is refreshed when the status changes; the value itself is computed
        // on demand in the view.
        _ = capture.session.statusLine
        view.keepsKeysHere = capture.session.controls.hasFocus
        // After this update, not inside it: showing or hiding the keyboard makes UIKit move its
        // keyboard-tracking layout at once, which re-renders SwiftUI from within this update. On
        // iOS 27.1 (iPhone Duo) that re-entry traps the view graph in a cycle and the app freezes
        // when the keyboard is hidden.
        let wanted = capture.takesKeyboard, visible = capture.showsKeyboard
        // For a UI test: before the view has its size, as can happen by itself on a busy device.
        if capture.reportsDiagnostics, ProcessInfo.processInfo.arguments.contains("-MiniBookEarlyKeyboard") {
            view.setKeyboard(wanted: wanted, visible: visible)
            return
        }
        let follow: @MainActor @Sendable () -> Void = { [weak view] in view?.setKeyboard(wanted: wanted, visible: visible) ?? () }
        if capture.reportsDiagnostics, visible, !view.showsSoftwareKeyboard, ProcessInfo.processInfo.arguments.contains("-MiniBookLateKeyboardReport") {
            // For a UI test: iOS's word from before, that there is no keyboard, while the view is slow to follow.
            DispatchQueue.main.async { [weak view] in view?.reportNoKeyboard() }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150), execute: follow)
        } else if visible, !view.showsSoftwareKeyboard, TouchGate.isKeyboardSlow {
            let session = capture.session
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { if session.uiState.isKeyboardRequested { follow() } }
        } else {
            DispatchQueue.main.async(execute: follow)
        }
    }

    static func dismantleUIView(_ view: InputCaptureView, coordinator: ()) {
        // The deck goes when it is hidden or the device folds, and what was down on it was let go of
        // when that was decided. Its view goes only after the animation that takes it away: to let go of
        // everything here would cut short whatever has been started since, and drop what its keys latched.
        // No more is heard of the fingers still on this view.
        switch view.surface {
        case .stage: view.session?.releaseAllInput()
        case .deck: view.session?.deckWentAway(with: view.touchIDs.values)
        }
        view.session = nil
    }
}

/// Tells fingers apart on whatever view or window they are: two can show the deck for a moment.
@MainActor enum FingerNumber {
    private static var last = 0

    static func next() -> Int {
        last += 1
        return last
    }
}

final class InputCaptureView: UIView, UIKeyInput, UIPointerInteractionDelegate {
    weak var session: SessionModel? {
        didSet {
            guard session !== oldValue else { return }
            placeholder = PlaceholderText()
            lastHardwareText = nil
            if surface == .stage {
                session?.takeMarkedText = { [weak self, weak session] in
                    guard let self, self.session === session else { return nil }
                    return takeMarkedText()
                }
            }
        }
    }

    fileprivate let surface: SessionModel.TouchSurface
    var reportsDiagnostics = false {
        didSet {
            guard reportsDiagnostics, desktopPath == nil, surface == .stage,
                  ProcessInfo.processInfo.arguments.contains("-MiniBookDesktopPath") else { return }
            desktopPath = DesktopPath { [weak self] in self?.session?.uiState.viewport }
        }
    }
    private var desktopPath: DesktopPath?
    /// For UI tests.
    private var keyboardReloads = 0
    /// Stands in for iOS taking the first keyboard of a UI test away by itself.
    private static var takesKeyboard = ProcessInfo.processInfo.arguments.contains("-MiniBookKeyboardIsTaken")
    /// For a UI test: this refuses at first to give the keyboard to a sheet.
    private static let isSlowToLetGo = ProcessInfo.processInfo.arguments.contains("-MiniBookKeyboardIsHeld")
    private var heldUntil: Date?
    var deckLayout: DeckLayout?
    var deckShowsKeys = false
    var deckPanel: DeckSurface?
    var trackpadFrames: [CGRect] = [] {
        didSet {
            guard surface == .deck, trackpadFrames != oldValue else { return }
            trackpadElements = nil
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }
    private var trackpadElements: [UIAccessibilityElement]?
    /// A control of this app is open over the session. The iOS keyboard can still be up.
    var keepsKeysHere = false
    /// New keys, text and pastes must not reach the computer. The key-up of what was down before still does.
    var refusesKeys: Bool { surface == .stage && (session?.controls.hasFocus == true || session?.holdsKeysBack == true || isCovered) }
    private var closedPanelWithEscape = false
    fileprivate var touchIDs: [UITouch: Int] = [:]
    fileprivate var followsDesktop = false
    /// Where this view was as the first of these fingers came down.
    private var gestureOrigin = CGPoint.zero
    private var wantsKeyboardFocus = false
    fileprivate var showsSoftwareKeyboard = false
    /// Stands in for the keyboard while it should be hidden: the view stays first responder, so a
    /// hardware keyboard keeps working, but nothing appears on screen.
    private let emptyInputView = UIView(frame: .zero)
    /// Takes back that there is no keyboard, which iOS also says while one is on its way.
    private var absence: Task<Void, Never>?
    /// A fingerprint of the last hardware key and when it went down, to recognise the same text
    /// arriving a second time through the text-input path.
    private var lastHardwareText: (hash: Int, time: TimeInterval)?
    /// What the software keyboard is told is before the cursor; see `PlaceholderTextInput.swift`.
    private var document = PlaceholderText()
    var placeholder: PlaceholderText {
        get {
            document.synchronize(at: session?.inputRevision)
            return document
        }
        set { document = newValue }
    }
    weak var inputDelegate: (any UITextInputDelegate)?
    private(set) lazy var tokenizer: any UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    /// Files dragged in from other apps, on the remote display.
    private var fileDrops: FileDropHandler?

    init(surface: SessionModel.TouchSurface) {
        self.surface = surface
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        addInteraction(UIScribbleInteraction(delegate: self))
        // VoiceOver users operate the remote machine by touching through, as with any canvas.
        accessibilityTraits = .allowsDirectInteraction
        // The whole screen is the picture: feeling for the controls must not click on the Mac. The
        // trackpad below is a surface of its own and is touched at once, like the real thing.
        if surface == .stage { accessibilityDirectTouchOptions = .requiresActivation }
        if surface == .deck {
            let dismissal = PopoverDismissalView(frame: bounds)
            dismissal.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            dismissal.isMultipleTouchEnabled = true
            addSubview(dismissal)
        }
        if surface == .stage {
            accessibilityIdentifier = "remote-display"
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(keyboardFrameChanged(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
            center.addObserver(self, selector: #selector(keyboardFrameChanged(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
            center.addObserver(self, selector: #selector(keyboardFrameChanged(_:)), name: UIResponder.keyboardDidChangeFrameNotification, object: nil)
            // UIKit keeps the guide up to date, and lays this view out for it, only where something is attached to it.
            let follower = UIView()
            follower.isHidden = true
            follower.translatesAutoresizingMaskIntoConstraints = false
            addSubview(follower)
            keyboardLayoutGuide.usesBottomSafeArea = false
            NSLayoutConstraint.activate([
                follower.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor), follower.leadingAnchor.constraint(equalTo: leadingAnchor),
                follower.widthAnchor.constraint(equalToConstant: 1), follower.heightAnchor.constraint(equalToConstant: 1),
            ])
            installPointerSupport()
            // The toolbar has its own paste, and undo is the computer's.
            inputAssistantItem.leadingBarButtonGroups = []
            inputAssistantItem.trailingBarButtonGroups = []
            let fileDrops = FileDropHandler(view: self)
            addInteraction(UIDropInteraction(delegate: fileDrops))
            self.fileDrops = fileDrops
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: The deck's trackpad

    /// The overlay deck sits above the toolbar's popover shield. UIKit can deliver a dismissal
    /// touch after the popover has closed. Give it its own target at hit testing so it neither
    /// falls through to the desktop nor interrupts fingers already on the trackpad.
    private final class PopoverDismissalView: UIView {
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            guard event?.type == .touches, let deck = superview as? InputCaptureView,
                  let session = deck.session, !session.uiState.isDeckDocked else { return false }
            return session.controls.isShortcutsOpen
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
    }

    // The deck's view lies over the whole deck, keys included, and stays where it is: a finger that
    // is down keeps its view and its coordinates when the trackpad grows over the keys, and fingers
    // that land where the keys were join it. Which points are trackpad at any moment is the model's
    // to say; the rest fall through to the keys underneath.
    //
    // The model is told what this deck shows with each touch, here and in `forward`. Folding the
    // device swaps one deck for another, and whichever was laid out last is not always the one
    // under the finger.

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event), !isClosingMenu(with: event) else { return false }
        guard surface == .deck else {
            // By the event's own time.
            return session?.uiState.keyboardCover.refuses(bounds.maxY - point.y, in: ViewSize(width: bounds.width, height: bounds.height),
                                                          at: event?.timestamp ?? ProcessInfo.processInfo.systemUptime) != true
        }
        guard let session, let deckLayout else { return false }
        session.setDeckLayout(deckLayout, showsKeys: deckShowsKeys)
        return session.deckTrackpadClaims(ViewPoint(point))
    }

    /// Whether the event is on its way past an open menu. A touch beside a menu closes it, and UIKit
    /// also hands that touch to whatever is under it (iOS 27), where it would click or press a key.
    /// The menu has to be looked for here, as it has gone by the time the touch begins.
    private func isClosingMenu(with event: UIEvent?) -> Bool {
        guard let window, let type = event?.type, [.touches, .hover, .scroll, .transform].contains(type) else { return false }
        var ancestor: UIView = self
        while let next = ancestor.superview, next !== window { ancestor = next }
        guard let index = window.subviews.firstIndex(of: ancestor) else { return false }
        let inFront = window.subviews[(index + 1)...].filter { !$0.isHidden }
        guard !inFront.isEmpty else { return false }
        // Sheets and popovers say for themselves what reaches the session behind them.
        var presentations: [UIView] = []
        var presented = window.rootViewController?.presentedViewController
        while let controller = presented {
            if let container = controller.presentationController?.containerView { presentations.append(container) }
            presented = controller.presentedViewController
        }
        return inFront.contains { !presentations.contains($0) }
    }

    // The deck's view covers the keys too, so it is not an element itself: each part of it that is
    // trackpad is one, with the view's label and hint.

    override var isAccessibilityElement: Bool {
        get { surface == .stage }
        set {}
    }

    override var accessibilityElements: [Any]? {
        get {
            guard surface == .deck else { return super.accessibilityElements }
            if let trackpadElements { return trackpadElements }
            let elements = trackpadFrames.map { frame in
                let element = UIAccessibilityElement(accessibilityContainer: self)
                element.accessibilityFrameInContainerSpace = frame
                element.accessibilityLabel = accessibilityLabel
                element.accessibilityHint = accessibilityHint
                element.accessibilityTraits = .allowsDirectInteraction
                element.accessibilityIdentifier = "deck-trackpad"
                return element
            }
            trackpadElements = elements
            return elements
        }
        set {}
    }

    /// The connection status and, for UI tests only, the zoom and a tally of what has been sent.
    /// Computed when asked for, so it is always the current state.
    override var accessibilityValue: String? {
        get {
            guard let session else { return nil }
            guard surface == .stage else { return nil }
            let status = session.demoProgress ?? session.statusLine
            guard reportsDiagnostics else { return status }
            let zoom = Int((session.uiState.viewport.magnification * 100).rounded())
            let mode = session.uiState.inputMode == .touch ? "touch mode" : "trackpad mode"
            let display = session.selectedDisplay.map { "display \($0.pixelSize.width)×\($0.pixelSize.height)" } ?? "no display"
            let path = desktopPath.map { ", \(keyboardReloads) reloads\($0.summary(in: window))" } ?? ""
            return "\(status), \(mode), zoom \(zoom) %, \(display), \(session.inputTally.summary), \(session.inputTally.deletes) deletes, \(session.clipboard.sendCount) clipboard sends, \(isFirstResponder ? "has keyboard focus" : "no keyboard focus"), display requests \(session.displayRequestSerial)\(path)"
        }
        set {}
    }

    // MARK: Touches, Pencil and mouse buttons

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .began, event: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .moved, event: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .ended, event: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        forward(touches, phase: .cancelled, event: event)
    }

    /// One call per UIKit event, with all of its finger touches: two-finger gestures depend on seeing
    /// both fingers move together. The Pencil and the mouse are each a pointer of their own.
    private func forward(_ touches: Set<UITouch>, phase: TouchSample.Phase, event: UIEvent?) {
        var samples: [TouchSample] = []
        let origin = followsDesktop ? convert(CGPoint.zero, to: nil) : .zero
        if touchIDs.isEmpty { gestureOrigin = origin }
        for touch in touches {
            var location = ViewPoint(touch.preciseLocation(in: self))
            if followsDesktop {
                // A pinch on the trackpad can move its top, which is no movement of the fingers.
                location.x += origin.x - gestureOrigin.x
                location.y += origin.y - gestureOrigin.y
            }
            switch touch.type {
            case .indirectPointer where surface == .stage:
                // A mouse or trackpad click: the touch lasts as long as a button is held.
                let ended = phase == .ended || phase == .cancelled
                session?.pointing { session?.pointerButtons(ended ? [] : Self.buttons(event?.buttonMask ?? .primary), at: location) }
            case .pencil where surface == .stage:
                session?.pointing { session?.pencil(TouchSample(id: 0, phase: phase, location: location, timestamp: touch.timestamp)) }
            case .direct, .pencil:
                let id: Int
                if let known = touchIDs[touch] {
                    id = known
                } else {
                    id = FingerNumber.next()
                    touchIDs[touch] = id
                }
                samples.append(TouchSample(id: id, phase: phase, location: location, timestamp: touch.timestamp))
                if phase == .ended || phase == .cancelled { touchIDs[touch] = nil }
            default:
                break
            }
        }
        guard !samples.isEmpty else { return }
        if surface == .deck, let deckLayout { session?.setDeckLayout(deckLayout, showsKeys: deckShowsKeys) }
        session?.pointing { session?.handleTouches(samples.sorted { $0.id < $1.id }, on: surface, hitTested: surface == .deck, panel: deckPanel) }
    }

    private static func buttons(_ mask: UIEvent.ButtonMask) -> PointerButtons {
        var buttons: PointerButtons = []
        if mask.contains(.primary) { buttons.insert(.primary) }
        if mask.contains(.secondary) { buttons.insert(.secondary) }
        if mask.contains(.button(3)) { buttons.insert(.middle) }
        return buttons.isEmpty ? .primary : buttons
    }

    // MARK: Mouse and trackpad

    private func installPointerSupport() {
        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
        // The remote machine draws the pointer; ours would only sit on top of it.
        addInteraction(UIPointerInteraction(delegate: self))
        // Wheel and two-finger trackpad scrolling arrive as a pan that no finger on the screen can start.
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(scrolled(_:)))
        scroll.allowedScrollTypesMask = .all
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.allowedTouchTypes = []
        addGestureRecognizer(pinch)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        session?.phase == .connected ? .hidden() : nil
    }

    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        session?.pointing { session?.pointerMoved(to: ViewPoint(recognizer.location(in: self))) }
    }

    @objc private func scrolled(_ recognizer: UIPanGestureRecognizer) {
        let phase: ScrollEvent.Phase
        switch recognizer.state {
        case .began: phase = .began
        case .changed: phase = .changed
        case .ended: phase = .ended
        case .cancelled, .failed: phase = .cancelled
        default: return
        }
        let translation = recognizer.translation(in: self)
        recognizer.setTranslation(.zero, in: self)
        session?.pointerScrolled(
            by: ViewVector(dx: translation.x, dy: translation.y),
            at: ViewPoint(recognizer.location(in: self)),
            phase: phase
        )
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        guard recognizer.state == .changed else { return }
        session?.pointerMagnified(by: recognizer.scale, at: ViewPoint(recognizer.location(in: self)))
        recognizer.scale = 1
    }

    // MARK: Hardware keyboard

    // Every key goes to the remote machine as a key code with its modifiers, so combinations the
    // text system would otherwise interpret (⌘C, ⌥←, ⌃A …) arrive there intact. Not passing a press
    // on to `super` is what stops the system from also treating it as text input.

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.filter { !handle($0, isDown: true) }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.filter { !handle($0, isDown: false) }
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.filter { !handle($0, isDown: false) }
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    private func handle(_ press: UIPress, isDown: Bool) -> Bool {
        guard surface == .stage, let session, session.acceptsInput, let key = press.key else { return false }
        if key.keyCode == .keyboardEscape, isDown ? session.controls.hasFocus : closedPanelWithEscape {
            // Its key-up is not for the computer either, nor for UIKit, which would end the typing.
            closedPanelWithEscape = isDown
            if isDown { session.controls.escapeLocalPanel() }
            return true
        }
        if refusesKeys {
            if !isDown { session.keyUp(KeyCode(rawValue: UInt16(truncatingIfNeeded: key.keyCode.rawValue)), source: .hardware) }
            // UIKit makes text of what it is passed, a moment later: the panel could have gone by then. It only needs
            // the keys that move between controls.
            return ![.keyboardTab, .keyboardUpArrow, .keyboardDownArrow, .keyboardLeftArrow, .keyboardRightArrow].contains(key.keyCode)
        }
        // ⌃⌥⌘ with one of the app's letters is this app's menu command, not for the remote machine.
        if AppShortcut.isAppShortcut(key) {
            if isDown { AppShortcut.perform(key, in: session) }
            return true
        }
        // ⌘V is left to UIKit, which turns it into the Paste key command (see `keyCommands`).
        if key.keyCode == .keyboardV, key.modifierFlags.intersection([.command, .control, .alternate, .shift]) == .command {
            return false
        }
        let code = KeyCode(rawValue: UInt16(truncatingIfNeeded: key.keyCode.rawValue))
        session.setCapsLock(key.modifierFlags.contains(.alphaShift))
        session.synchronizeHardwareModifiers(Self.modifiers(key.modifierFlags))
        if isDown {
            let characters = Self.printable(key.characters)
            session.keyDown(code, characters: characters, charactersIgnoringModifiers: Self.printable(key.charactersIgnoringModifiers), source: .hardware)
            if let characters {
                let time = press.timestamp
                lastHardwareText = (characters.hashValue, time)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in if self?.lastHardwareText?.time == time { self?.lastHardwareText = nil } }
            }
        } else {
            session.keyUp(code, source: .hardware)
        }
        return true
    }

    /// UIKit's modifier flags, which do not tell left from right, as both sides of each kind.
    static func modifiers(_ flags: UIKeyModifierFlags) -> KeyModifiers {
        var modifiers: KeyModifiers = []
        if flags.contains(.shift) { modifiers.formUnion(.shift) }
        if flags.contains(.control) { modifiers.formUnion(.control) }
        if flags.contains(.alternate) { modifiers.formUnion(.option) }
        if flags.contains(.command) { modifiers.formUnion(.command) }
        return modifiers
    }

    /// UIKit names keys that type nothing with strings such as "UIKeyInputUpArrow"; those are not text.
    private static func printable(_ text: String) -> String? {
        guard !text.isEmpty, !text.hasPrefix("UIKeyInput"), text.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else { return nil }
        return text
    }

    // MARK: Paste

    // ⌘V on a hardware keyboard is taken as the Paste command rather than as two key presses: a paste
    // the user asked for lets iOS hand over the clipboard without a prompt. The contents go to the
    // remote clipboard and ⌘V follows. ⌘ itself went down through `pressesBegan` like any modifier
    // and is already held on the remote machine.
    //
    // The V press reaches `pressesBegan` first even with this key command declared; UIKit performs
    // the command only when the press is passed on to `super` (iOS 26.1).

    override var keyCommands: [UIKeyCommand]? {
        guard surface == .stage else { return nil }
        let paste = UIKeyCommand(title: String(localized: "Paste"), action: #selector(paste(_:)), input: "v", modifierFlags: .command)
        paste.wantsPriorityOverSystemBehavior = true
        return [paste]
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(paste(_:)) {
            return surface == .stage && session?.acceptsInput == true && !refusesKeys
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func paste(_ sender: Any?) {
        guard surface == .stage, let session, !refusesKeys else { return }
        guard session.routesHardwarePaste else {
            // Clipboard sharing is off: ⌘V reaches the remote machine as keys and pastes what it has.
            session.pasteFromHardwareKeyboard(nil, changeCount: nil)
            return
        }
        // Read inside the action: that is when the system allows it without a prompt.
        session.pasteFromHardwareKeyboard(DeviceClipboard.read())
    }

    // MARK: Software keyboard

    func setKeyboard(wanted: Bool, visible: Bool) {
        wantsKeyboardFocus = wanted
        if showsSoftwareKeyboard != visible {
            showsSoftwareKeyboard = visible
            if !visible { leaveKeyboard() }
            if Self.takesKeyboard, visible, traitCollection.userInterfaceIdiom == .pad {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.takeKeyboardForTest() }
            }
            // With a hardware keyboard there may be nothing on screen, which iOS does not say.
            if visible { expectAbsence(after: AccessoryDiscovery.shared.attached.contains(.keyboard) ? .milliseconds(700) : .seconds(3), unlessReported: true) }
            if isFirstResponder { reloadKeyboard() }
        }
        updateFirstResponder()
    }

    private func updateFirstResponder() {
        guard window != nil else { return }
        if wantsKeyboardFocus, !isFirstResponder {
            becomeFirstResponder()
        } else if !wantsKeyboardFocus, isFirstResponder {
            _ = resignFirstResponder()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateFirstResponder()
    }

    override var canBecomeFirstResponder: Bool { surface == .stage && wantsKeyboardFocus }

    override var canResignFirstResponder: Bool {
        guard Self.isSlowToLetGo, reportsDiagnostics else { return super.canResignFirstResponder }
        guard session?.uiState.presentedTool != nil else {
            heldUntil = nil
            return true
        }
        let end = heldUntil ?? Date(timeIntervalSinceNow: 1.5)
        heldUntil = end
        return end < .now
    }

    override func resignFirstResponder() -> Bool {
        let done = super.resignFirstResponder()
        if done {
            leaveKeyboard()
            DispatchQueue.main.async { [weak self] in
                guard let self, !isFirstResponder else { return }
                session?.noteKeyboardLeft(at: ProcessInfo.processInfo.systemUptime)
            }
        }
        if done, wantsKeyboardFocus, showsSoftwareKeyboard { keyboardWasTaken() }
        return done
    }

    private func leaveKeyboard() {
        if let text = takeMarkedText() { session?.insertText(text, completingComposition: true) }
        placeholder = PlaceholderText()
    }

    /// As in a text field, what is being composed stays when the keyboard goes or something else is done.
    private func takeMarkedText() -> String? {
        guard document.markedRange != nil else { return nil }
        // The input method starts afresh.
        inputDelegate?.textWillChange(self)
        let edit = placeholder.unmark()
        inputDelegate?.textDidChange(self)
        return edit.text.isEmpty ? nil : edit.text
    }

    /// iOS took the keyboard away: the person tapped the iPad keyboard's own Hide key, or iOS did it by
    /// itself. They look the same here, so it is not a choice to keep, and nor is the keyboard brought back over a Hide.
    /// System Keyboard goes off to match, which also gives this view the hardware keyboard back.
    /// Only once whatever caused it has shown: a sheet over the session borrows the focus and returns it.
    private func keyboardWasTaken() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let session, !isFirstResponder, wantsKeyboardFocus, showsSoftwareKeyboard, !isCovered,
                  window?.windowScene?.activationState == .foregroundActive,
                  session.phase == .connected, session.uiState.isKeyboardRequested else { return }
            session.keyboardWentAway()
        }
    }

    private func takeKeyboardForTest() {
        guard Self.takesKeyboard, reportsDiagnostics, surface == .stage, isFirstResponder, showsSoftwareKeyboard else { return }
        Self.takesKeyboard = false
        DispatchQueue.main.async { [weak self] in _ = self?.resignFirstResponder() }
    }

    /// Something is presented over the session.
    private var isCovered: Bool {
        guard var top = window?.rootViewController else { return true }
        while let next = top.presentedViewController { top = next }
        return !isDescendant(of: top.view)
    }

    override var inputView: UIView? { showsSoftwareKeyboard ? nil : emptyInputView }

    fileprivate func reportNoKeyboard() {
        guard let screen = window?.screen else { return }
        let none = CGRect(x: 0, y: screen.bounds.maxY, width: screen.bounds.width, height: 0)
        NotificationCenter.default.post(name: UIResponder.keyboardDidChangeFrameNotification, object: screen, userInfo: [UIResponder.keyboardFrameEndUserInfoKey: none])
    }

    private func reloadKeyboard() {
        keyboardReloads += 1
        reloadInputViews()
    }

    /// The system's three-finger undo, copy and paste gestures would swallow touches meant for the
    /// remote machine.
    override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }

    var hasText: Bool { true }

    func insertText(_ text: String) {
        guard !refusesKeys else { return }
        // A hardware key already went out as a key event; if the system delivers its text as well,
        // typing it again would double every character.
        if let last = lastHardwareText, last.hash == text.hashValue, ProcessInfo.processInfo.systemUptime - last.time < 0.05 {
            lastHardwareText = nil
            return
        }
        let completes = placeholder.markedRange != nil
        send(placeholder.insert(text), completingComposition: completes)
    }

    func deleteBackward() {
        guard !refusesKeys else { return }
        send(placeholder.delete())
    }

    func send(_ edit: PlaceholderText.Edit, completingComposition: Bool = false) {
        for _ in 0..<edit.deletions { session?.deleteBackward() }
        if !edit.text.isEmpty { session?.insertText(edit.text, completingComposition: completingComposition) }
        document.revision = session?.inputRevision
    }

    // What is typed goes to another computer verbatim: nothing may be corrected, capitalised,
    // substituted or suggested on the way.
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .asciiCapable
    /// The session is dark in either appearance, also before its window knows.
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var returnKeyType: UIReturnKeyType = .default

    /// The toolbar stands on the keyboard, so it has to know how far up that goes. It is there before the keyboard is, where the
    /// last one was, and what iOS reports only puts it right.
    @objc private func keyboardFrameChanged(_ notification: Notification) {
        guard let window, let end = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let isHide = notification.name == UIResponder.keyboardWillHideNotification
        guard let report = measureKeyboard(end, isHide: isHide) else { return }
        session?.noteKeyboard(report, in: ViewSize(width: bounds.width, height: bounds.height),
                              isAtRest: notification.name == UIResponder.keyboardDidChangeFrameNotification, at: ProcessInfo.processInfo.systemUptime)
        guard case .up(let reach) = report, showsSoftwareKeyboard, isFirstResponder else { return }
        takeKeyboardForTest()
        // Not one still turning with the device.
        if notification.name == UIResponder.keyboardDidChangeFrameNotification, abs(end.width - bounds.width) <= 1 {
            session?.noteKeyboardReach(reach, in: ViewSize(width: bounds.width, height: bounds.height), bottomInset: window.safeAreaInsets.bottom)
        }
    }

    /// `end` is on the screen.
    @discardableResult
    private func measureKeyboard(_ end: CGRect, isHide: Bool = false) -> KeyboardReport? {
        guard let screen = window?.screen else { return nil }
        let size = ViewSize(width: bounds.width, height: bounds.height), place = convert(bounds, to: screen.coordinateSpace)
        let report = KeyboardReport(
            frame: ViewRect(x: end.minX, y: end.minY, width: end.width, height: end.height), isHide: isHide,
            view: ViewRect(x: place.minX, y: place.minY, width: bounds.width, height: bounds.height),
            screen: ViewSize(width: screen.bounds.width, height: screen.bounds.height), canFloat: traitCollection.userInterfaceIdiom == .pad
        )
        switch report {
        case .up(let reach):
            absence?.cancel()
            session?.setKeyboardHeight(reach, in: size)
        case .floating: expectAbsence(after: .zero)
        case .gone: expectAbsence(after: .milliseconds(400))
        // Only the guide can tell, once the turn is over.
        case .outdated: expectAbsence(after: .seconds(1))
        }
        return report
    }

    /// How far up a docked keyboard goes by UIKit's own guide, which is right in the end whatever was reported on the way.
    /// While turning it can still have the old keyboard, of another width.
    private var guidedReach: Double? {
        guard let screen = window?.screen, bounds.width <= screen.bounds.width + 1, bounds.height <= screen.bounds.height + 1 else { return nil }
        let guide = keyboardLayoutGuide.layoutFrame, reach = bounds.maxY - guide.minY
        return reach >= KeyboardReport.least && abs(guide.width - bounds.width) <= 1 ? reach : nil
    }

    /// Also when the guide changes.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard surface == .stage, guidedReach != nil else { return }
        // After this update, not inside it, as in `updateUIView`.
        DispatchQueue.main.async { [weak self] in
            guard let self, let reach = guidedReach else { return }
            absence?.cancel()
            session?.setKeyboardHeight(reach, in: ViewSize(width: bounds.width, height: bounds.height))
        }
    }

    /// Unless a keyboard is reported before then. One that a question or a sheet took away for now keeps its place.
    private func expectAbsence(after delay: Duration, unlessReported: Bool = false) {
        absence?.cancel()
        absence = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self, let session else { return }
            let size = ViewSize(width: bounds.width, height: bounds.height)
            if let guidedReach { return session.setKeyboardHeight(guidedReach, in: size) }
            if session.uiState.isKeyboardRequested, !session.uiState.isPasswordEntryPresented, !session.uiState.asksBeforeLoginPassword, !isFirstResponder { return }
            if unlessReported, session.uiState.keyboardHeight != nil { return }
            session.setKeyboardHeight(0, in: size)
        }
    }
}

/// For UI tests, which look at the app only once it is at rest: where the desktop was at each refresh of the screen.
@MainActor private final class DesktopPath: NSObject {
    private var places: [String] = []
    private let viewport: () -> ViewportModel?
    private var link: CADisplayLink?

    init(_ viewport: @escaping () -> ViewportModel?) {
        self.viewport = viewport
        super.init()
        let link = CADisplayLink(target: Target(self), selector: #selector(Target.tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    isolated deinit { link?.invalidate() }

    func summary(in window: UIWindow?) -> String {
        guard let window else { return "" }
        let safe = window.bounds.inset(by: window.safeAreaInsets)
        return ", safe window \(safe.minX)x\(safe.width)x\(window.safeAreaInsets.bottom), desktop path \(places.joined(separator: " "))"
    }

    private func note() {
        guard let view = viewport(), view.contentFrame.width > 0 else { return }
        let frame = view.contentFrame
        let room = view.viewSize.height - view.safeAreaInsets.top - view.safeAreaInsets.bottom
        let text = "\(Int(frame.y.rounded()))x\(Int(frame.width.rounded()))x\(room)"
        if places.last != text { places.append(text) }
    }

    /// The link keeps its target.
    @MainActor private final class Target: NSObject {
        weak var path: DesktopPath?
        init(_ path: DesktopPath) { self.path = path }
        @objc func tick() { path?.note() }
    }
}

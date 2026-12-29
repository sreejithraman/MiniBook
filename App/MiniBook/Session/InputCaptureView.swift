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
    /// In place of the keyboard, while that is shown.
    var showsTrackpad = false
    var accessibilityLabel = ""
    var accessibilityHint = ""
    /// UI tests read what was sent from the view's accessibility value. Nobody else may: it holds
    /// what was last typed.
    var reportsDiagnostics = false
    /// The deck only: where its keys and trackpad are, in the view's coordinates.
    var deckLayout: DeckLayout?
    /// The deck only: it shows the Mac keyboard or the map of workspaces, not the trackpad alone.
    var deckShowsKeys = false
    /// The deck only: the parts of the view that are trackpad while no finger is down, in the view's
    /// coordinates. Each is an element of its own for VoiceOver and UI tests.
    var trackpadFrames: [CGRect] = []
    /// The deck only: it is in the keyboard's window, where what lies in front is the system's own.
    var isInKeyboard = false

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
        view.trackpadFrames = capture.trackpadFrames
        view.isInKeyboard = capture.isInKeyboard
        // Read so that this view is refreshed when the status changes; the value itself is computed
        // on demand in the view.
        _ = capture.session.statusLine
        view.keepsKeysHere = capture.session.controls.hasFocus
        // After this update, not inside it: showing or hiding the keyboard makes UIKit move its
        // keyboard-tracking layout at once, which re-renders SwiftUI from within this update. On
        // iOS 27.1 (iPhone Duo) that re-entry traps the view graph in a cycle and the app freezes
        // when the keyboard is hidden.
        let wanted = capture.takesKeyboard, visible = capture.showsKeyboard, trackpad = capture.showsTrackpad
        // For a UI test: before the view has its size, as can happen by itself on a busy device.
        if capture.reportsDiagnostics, ProcessInfo.processInfo.arguments.contains("-MiniBookEarlyKeyboard") {
            view.setKeyboard(wanted: wanted, visible: visible, trackpad: trackpad)
            return
        }
        let follow: @MainActor @Sendable () -> Void = { [weak view] in view?.setKeyboard(wanted: wanted, visible: visible, trackpad: trackpad) ?? () }
        if capture.reportsDiagnostics, visible, !view.showsSoftwareKeyboard, ProcessInfo.processInfo.arguments.contains("-MiniBookLateKeyboardReport") {
            // For a UI test: iOS's word from before, that there is no keyboard, while the view is slow to follow.
            DispatchQueue.main.async { [weak view] in view?.reportNoKeyboard() }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150), execute: follow)
        } else {
            DispatchQueue.main.async(execute: follow)
        }
    }

    static func dismantleUIView(_ view: InputCaptureView, coordinator: ()) {
        // The deck goes when it is hidden or the device folds, and what was down on it was let go of
        // when that was decided. Its view goes only after the animation that takes it away: a cancel
        // here would cut short whatever has been started since, and drop what its keys latched.
        if view.surface == .stage { view.session?.releaseAllInput() }
        view.session = nil
    }
}

final class InputCaptureView: UIView, UIKeyInput, UIPointerInteractionDelegate {
    weak var session: SessionModel? {
        didSet {
            guard session !== oldValue else { return }
            (accessory, trackpadInput) = (nil, nil)
            if surface == .stage { oldValue?.setSharedKeys(false) }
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
    private var hasHadWidth = false
    /// Stands in for iOS taking the first keyboard of a UI test away by itself.
    private static var takesKeyboard = ProcessInfo.processInfo.arguments.contains("-MiniBookKeyboardIsTaken")
    var deckLayout: DeckLayout?
    var deckShowsKeys = false
    var isInKeyboard = false
    var trackpadFrames: [CGRect] = [] {
        didSet {
            guard surface == .deck, trackpadFrames != oldValue else { return }
            trackpadElements = nil
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
    }
    private var trackpadElements: [UIAccessibilityElement]?
    /// A control of this app is open over the session. The iOS keyboard can still be up, with its bar and the
    /// trackpad in its place, which nothing over the session covers.
    var keepsKeysHere = false {
        didSet {
            accessory?.isUserInteractionEnabled = !keepsKeysHere
            trackpadInput?.isUserInteractionEnabled = !keepsKeysHere
        }
    }
    /// New keys, text and pastes must not reach the computer. The key-up of what was down before still does.
    var refusesKeys: Bool { surface == .stage && (session?.controls.hasFocus == true || isCovered) }
    private var closedPanelWithEscape = false
    private var touchIDs: [UITouch: Int] = [:]
    private var nextTouchID = 0
    private var wantsKeyboardFocus = false
    fileprivate var showsSoftwareKeyboard = false
    /// Stands in for the keyboard while it should be hidden: the view stays first responder, so a
    /// hardware keyboard keeps working, but nothing appears on screen.
    private let emptyInputView = UIView(frame: .zero)
    private var accessory: KeyboardAccessoryStack?
    /// The trackpad that stands in for the keyboard, and whether it does now.
    private var trackpadInput: KeyboardTrackpadView?
    private var showsTrackpad = false
    /// How far the keyboard and its row last reached up, for each size of this view. The trackpad does the same.
    private var keyboardReach: [ViewSize: CGFloat] = [:]
    /// What the trackpad's height lacks for its row to be where the keyboard's was, as measured.
    private var trackpadCorrection: CGFloat = 0
    private var lastSwap: TimeInterval = -.infinity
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
            installPointerSupport()
            // The row of keys has its own paste, and undo is the computer's.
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
                  !deck.isInKeyboard, let session = deck.session, !session.uiState.isDeckDocked else { return false }
            return session.controls.isMoreOpen || session.controls.isShortcutsOpen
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
        guard super.point(inside: point, with: event), isInKeyboard || !isClosingMenu(with: event) else { return false }
        guard surface == .deck else { return true }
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
            return "\(status), \(mode), zoom \(zoom) %, \(display), \(session.inputTally.summary), \(session.inputTally.deletes) deletes, \(session.clipboard.sendCount) clipboard sends, \(isFirstResponder ? "has keyboard focus" : "no keyboard focus")\(path)"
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
        for touch in touches {
            // An unhandled touch can travel from the keyboard accessory to its first responder.
            // The key already handled it. It must not also click on the desktop.
            if surface == .stage, let accessory, touch.view?.isDescendant(of: accessory) == true { continue }
            let location = ViewPoint(touch.preciseLocation(in: self))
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
                    nextTouchID += 1
                    id = nextTouchID
                    touchIDs[touch] = id
                }
                samples.append(TouchSample(id: id, phase: phase, location: location, timestamp: touch.timestamp))
                if phase == .ended || phase == .cancelled { touchIDs[touch] = nil }
            default:
                break
            }
        }
        guard !samples.isEmpty else { return }
        if surface == .stage, phase == .began { session?.setArrowPadShown(false) }
        if surface == .deck, let deckLayout { session?.setDeckLayout(deckLayout, showsKeys: deckShowsKeys) }
        session?.pointing { session?.handleTouches(samples.sorted { $0.id < $1.id }, on: surface, hitTested: surface == .deck) }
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
        if key.keyCode == .keyboardEscape, isDown ? session.controls.isLocalPanelOpen : closedPanelWithEscape {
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
        let count = UIPasteboard.general.changeCount
        let text = UIPasteboard.general.hasStrings ? UIPasteboard.general.string : nil
        session.pasteFromHardwareKeyboard(text, changeCount: UIPasteboard.general.changeCount == count ? count : nil)
    }

    // MARK: Software keyboard

    func setKeyboard(wanted: Bool, visible: Bool, trackpad: Bool) {
        wantsKeyboardFocus = wanted
        let isSwap = showsSoftwareKeyboard && visible && showsTrackpad != trackpad
        // Made before it is wanted: UIKit asks for `inputView` while it makes an input view on an iPad.
        if trackpad, trackpadInput == nil, let session {
            trackpadInput = KeyboardTrackpadView(session: session, height: trackpadReach - KeyboardAccessoryView.height + trackpadCorrection)
            trackpadInput?.sharedRow = accessory?.sharedRow
        }
        defer { updateKeyRow() }
        // While something else has the focus, such as a question, none comes for the room that the panel left.
        if visible, !showsSoftwareKeyboard, !wanted, isCompact { session?.setKeyboardOverlap(0) }
        if showsSoftwareKeyboard != visible || showsTrackpad != trackpad {
            (showsSoftwareKeyboard, showsTrackpad) = (visible, trackpad)
            updateKeyRow()
            if trackpad { session?.setArrowPadShown(false) }
            if !visible || trackpad { leaveKeyboard() }
            // With a hardware keyboard an iPad can show only the row of keys, and iOS may then report no keyboard.
            if Self.takesKeyboard, visible, traitCollection.userInterfaceIdiom == .pad {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.takeKeyboardForTest() }
            }
            if isSwap {
                lastSwap = ProcessInfo.processInfo.systemUptime
                if trackpad, isFirstResponder { placeTrackpad() }
                // In place, not one sliding out and the other in.
                UIView.performWithoutAnimation { if isFirstResponder { reloadKeyboard() } }
            } else if isFirstResponder {
                reloadKeyboard()
            }
        }
        updateFirstResponder()
    }

    private func updateFirstResponder() {
        guard window != nil else { return }
        if wantsKeyboardFocus, !isFirstResponder {
            // What rides on the keyboard goes by the width, which a new session's view does not have yet. Put right
            // afterwards, it would make iOS begin again with a keyboard that is on its way, and that can lose it.
            guard bounds.width > 0 else { return }
            updateKeyRow()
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

    override func resignFirstResponder() -> Bool {
        let done = super.resignFirstResponder()
        if done { leaveKeyboard() }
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
        guard Self.takesKeyboard, reportsDiagnostics, surface == .stage, isFirstResponder, showsSoftwareKeyboard, !showsTrackpad else { return }
        Self.takesKeyboard = false
        DispatchQueue.main.async { [weak self] in _ = self?.resignFirstResponder() }
    }

    /// Something is presented over the session.
    private var isCovered: Bool {
        guard var top = window?.rootViewController else { return true }
        while let next = top.presentedViewController { top = next }
        return !isDescendant(of: top.view)
    }

    override var inputView: UIView? {
        guard showsSoftwareKeyboard else { return emptyInputView }
        return showsTrackpad ? trackpadInput : nil
    }

    /// As far up as the keyboard was. With a hardware keyboard there may have been only its row.
    private var trackpadReach: CGFloat {
        let window = ViewSize(width: bounds.width, height: bounds.height)
        if isCompact, let session { return session.uiState.keyboardReaches.reach(in: window, bottomInset: bottomInset) }
        return keyboardReach[window] ?? KeyboardAccessoryView.height + min(max(bounds.height * 0.42, 180), 380)
    }

    /// Where the bar of Mac keys is on screen, in this view.
    private var accessoryFrame: CGRect? {
        guard let accessory, let window, let accessoryWindow = accessory.window else { return nil }
        return convert(accessory.convert(accessory.bounds, to: accessoryWindow.screen.coordinateSpace), from: window.screen.coordinateSpace)
    }

    /// With the focus here and no keyboard wanted, what iOS still reports is about the one that goes.
    private var isLeaving: Bool { isCompact && isFirstResponder && session?.uiState.isKeyboardRequested == false }

    /// Keeps the desktop above where it was with the keyboard, whatever is reported on the way there.
    private func placeTrackpad(measuring: Bool = false) {
        guard !isLeaving else { return }
        let reach = trackpadReach
        if measuring, let row = accessoryFrame {
            let missing = row.minY - (bounds.maxY - reach)
            // The system may add the home indicator's margin, or a gap under the row.
            if abs(missing) > 1, abs(trackpadCorrection + missing) <= 80 { trackpadCorrection += missing }
        }
        trackpadInput?.height = reach - KeyboardAccessoryView.height + trackpadCorrection
        session?.setKeyboardOverlap(overlap(reaching: reach))
    }

    /// The bar is on the screen a moment before iOS says how far up it goes, and the toolbar is gone from then on. An
    /// upright phone's goes where the last one did.
    private func expectKeyboard() {
        guard isCompact, showsSoftwareKeyboard, !showsTrackpad, isFirstResponder, measuredTops.isEmpty else { return }
        session?.setKeyboardOverlap(overlap(reaching: trackpadReach))
        lookWhereTheBarIs()
    }

    /// Beside a hardware keyboard there may be the bar alone, of which iOS says nothing. Whether one is attached does
    /// not tell: the software keyboard can be up all the same. The bar comes in below the screen, and iOS has reported
    /// a keyboard before it is put in its place.
    private func lookWhereTheBarIs() {
        DispatchQueue.main.async { [weak self] in
            guard let self, isCompact, showsSoftwareKeyboard, !showsTrackpad, isFirstResponder, !isLeaving, let bar = accessoryFrame else { return }
            let reach = bounds.maxY - bar.minY
            guard reach > 1 else {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in self?.lookWhereTheBarIs() }
                return
            }
            if reach < accessoryHeight + 160 { session?.setKeyboardOverlap(reach) }
        }
    }

    /// Where the row of keys is, the desktop stays where the toolbar over the trackpad has it.
    private func overlap(reaching reach: CGFloat) -> CGFloat {
        reach + (reach > accessoryHeight && isCompact && surface == .stage && accessory?.window != nil ? SharedKeyLayout.toolbarClearance : 0)
    }

    /// A phone upright: too narrow for every key on one bar.
    private var isCompact: Bool { traitCollection.userInterfaceIdiom == .phone && SharedKeyLayout.isCompact(width: bounds.width) }
    private var bottomInset: CGFloat { window?.safeAreaInsets.bottom ?? 0 }
    /// The keyboard has a row for them. The trackpad has two of them on it, and the rest of the row.
    private var hasKeyRow: Bool { isCompact && !showsTrackpad }
    private var accessoryHeight: CGFloat { KeyboardAccessoryView.height + (hasKeyRow ? SharedKeyRow.height : 0) }

    private func updateKeyRow() {
        accessory?.hasRow = hasKeyRow
        guard surface == .stage, let session else { return }
        session.setSharedKeys(showsSoftwareKeyboard && isCompact)
        // On its way out the bar stays as it is.
        if showsSoftwareKeyboard { accessory?.hasSharedKeys = session.uiState.hasSharedKeys }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard surface == .stage else { return }
        let isWaiting = wantsKeyboardFocus && !isFirstResponder && !hasHadWidth
        hasHadWidth = hasHadWidth || bounds.width > 0
        let isTurned = showsSoftwareKeyboard && (session?.uiState.hasSharedKeys != isCompact || (accessory.map { $0.hasRow != hasKeyRow } ?? false))
        guard isWaiting || isTurned else { return }
        // Not from inside this layout, which it would start again.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            // Turned on its side or back.
            let hadRow = accessory?.hasRow
            updateKeyRow()
            if isFirstResponder, let hadRow, hadRow != accessory?.hasRow { reloadKeyboard() }
            if isWaiting { updateFirstResponder() }
        }
    }

    fileprivate func reportNoKeyboard() {
        guard let screen = window?.screen else { return }
        let none = CGRect(x: 0, y: screen.bounds.maxY, width: screen.bounds.width, height: 0)
        NotificationCenter.default.post(name: UIResponder.keyboardDidChangeFrameNotification, object: screen, userInfo: [UIResponder.keyboardFrameEndUserInfoKey: none])
    }

    /// Has iOS ask again for what stands in for the keyboard and rides on it.
    private func reloadKeyboard() {
        keyboardReloads += 1
        reloadInputViews()
    }

    /// The bar of Mac keys rides on top of the system keyboard and goes away with it.
    override var inputAccessoryView: UIView? {
        guard showsSoftwareKeyboard, surface == .stage, let session else { return nil }
        if accessory == nil {
            let stack = KeyboardAccessoryStack(session: session, hasRow: hasKeyRow, hasSharedKeys: isCompact)
            stack.onAppear = { [weak self] in self?.expectKeyboard() }
            stack.onRowLayout = { [weak self] in self?.trackpadInput?.setNeedsLayout() }
            trackpadInput?.sharedRow = stack.sharedRow
            accessory = stack
        }
        accessory?.isUserInteractionEnabled = !keepsKeysHere
        return accessory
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
    var returnKeyType: UIReturnKeyType = .default

    /// Whether the system's keyboard frame excludes the bar of Mac keys (iOS 27 floats the bar above
    /// the keyboard; iOS 26 includes it). Learned from where the bar really is.
    private var keyboardFrameOmitsAccessory = false
    /// Where the bar's top stood for each keyboard frame reported since the keyboard came up, as
    /// measured once the frame had been taken up.
    private var measuredTops: [(keyboard: CGRect, top: CGFloat)] = []

    @objc private func keyboardFrameChanged(_ notification: Notification) {
        guard let window, let end = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let hidden = notification.name == UIResponder.keyboardWillHideNotification
        // What is on its way out needs no room again.
        if !hidden, isLeaving { return }
        if showsTrackpad, showsSoftwareKeyboard, isFirstResponder {
            if !hidden { placeTrackpad(measuring: notification.name == UIResponder.keyboardDidChangeFrameNotification) }
            return
        }
        // The keyboard is on its way back from a swap, not gone.
        if hidden || end.height <= 0, showsSoftwareKeyboard, isFirstResponder, ProcessInfo.processInfo.systemUptime - lastSwap < 0.6 { return }
        let keyboard = convert(end, from: window.screen.coordinateSpace)
        guard !hidden, keyboard.height > 0 else {
            measuredTops = []
            // That there is none can still be about before the keyboard was asked for, which is told late when the
            // session opens. Whether one comes shows in where the bar goes.
            if isCompact, isFirstResponder, session?.uiState.isKeyboardRequested == true { return lookWhereTheBarIs() }
            // With a hardware keyboard there can be no keyboard to report and still the keys above it.
            let isBarAlone = !hidden && showsSoftwareKeyboard && isFirstResponder && accessory?.window != nil
            session?.setKeyboardOverlap(isBarAlone ? window.safeAreaInsets.bottom + accessoryHeight : session?.uiState.panelReserve ?? 0)
            return
        }
        takeKeyboardForTest()
        var top = max(keyboard.minY, bounds.minY)
        // The bar comes with this view's keyboard only, not with one another field brought up.
        if accessory != nil, showsSoftwareKeyboard, isFirstResponder {
            func isSame(_ frame: CGRect) -> Bool {
                abs(frame.minY - keyboard.minY) <= 1 && abs(frame.height - keyboard.height) <= 1 && abs(frame.width - keyboard.width) <= 1
            }
            if notification.name == UIResponder.keyboardDidChangeFrameNotification, let frame = accessoryFrame {
                keyboardFrameOmitsAccessory = frame.minY < keyboard.minY - 1
                top = min(top, max(frame.minY, bounds.minY))
                measuredTops.removeAll { isSame($0.keyboard) }
                measuredTops.append((keyboard, top))
                // A floating keyboard dragged about reports a frame wherever it is let go.
                if measuredTops.count > 8 { measuredTops.removeFirst() }
            } else if let measured = measuredTops.first(where: { isSame($0.keyboard) }) {
                // A frame seen before has the top it had then, whatever the last frame said about
                // the bar. An open menu makes the system report the keyboard by turns without and
                // with its bar (iPhone Duo's outer display, iOS 27.1); a guess that differs between
                // them would move the control strip at every report, and a strip that moves
                // rebuilds its menu, which then cannot be scrolled.
                top = measured.top
            } else if keyboardFrameOmitsAccessory, !(isCompact && abs(bounds.maxY - trackpadReach - top) <= 1) {
                // On its way up, a frame can have the bar in it all the same: it goes as far up as the last keyboard
                // and its bar did.
                top -= accessoryHeight
            }
        }
        let reach = max(0, bounds.maxY - top)
        if notification.name == UIResponder.keyboardDidChangeFrameNotification, showsSoftwareKeyboard, isFirstResponder,
           keyboard.maxY >= bounds.maxY - 1, reach >= accessoryHeight + 160 {
            let size = ViewSize(width: bounds.width, height: bounds.height)
            if !isCompact {
                keyboardReach[size] = reach
            } else if accessory?.hasRow == true, abs(keyboard.width - bounds.width) <= 1 {
                // Not one still turning with the phone.
                session?.noteKeyboardReach(reach, in: size, bottomInset: bottomInset)
            }
        }
        session?.setKeyboardOverlap(overlap(reaching: reach))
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

/// The bar above the keyboard and, on a phone, the row of keys that both panels share below it.
final class KeyboardAccessoryStack: UIView {
    private let session: SessionModel
    private let bar: KeyboardAccessoryView
    private let row: UIHostingController<SharedKeyRow>
    var onAppear: () -> Void = {}
    var onRowLayout: () -> Void = {}
    var sharedRow: UIView { row.view }

    var hasRow: Bool {
        didSet {
            guard hasRow != oldValue else { return }
            row.view.isHidden = !hasRow
            frame.size.height = intrinsicContentSize.height
            invalidateIntrinsicContentSize()
            setNeedsLayout()
        }
    }

    /// In that row or, two of them, on the trackpad in the keyboard's place.
    var hasSharedKeys: Bool {
        get { bar.hasSharedKeys }
        set {
            guard bar.hasSharedKeys != newValue else { return }
            bar.hasSharedKeys = newValue
            setNeedsLayout()
        }
    }

    init(session: SessionModel, hasRow: Bool, hasSharedKeys: Bool) {
        self.session = session
        self.hasRow = hasRow
        bar = KeyboardAccessoryView(session: session)
        row = UIHostingController(rootView: SharedKeyRow(session: session))
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: KeyboardAccessoryView.height + (hasRow ? SharedKeyRow.height : 0)))
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .clear
        row.view.backgroundColor = .clear
        row.safeAreaRegions = []
        row.view.isHidden = !hasRow
        bar.autoresizingMask = []
        addSubview(bar)
        addSubview(row.view)
        self.hasSharedKeys = hasSharedKeys
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onAppear() }
        onRowLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Over the row, exactly as high as the toolbar over the trackpad.
        bar.frame = CGRect(x: 0, y: hasRow ? -1 : 0, width: bounds.width, height: KeyboardAccessoryView.height)
        let insets = KeyboardAccessoryView.insets(of: self, session: session)
        row.view.frame = CGRect(x: insets.left, y: KeyboardAccessoryView.height, width: max(0, bounds.width - insets.left - insets.right), height: SharedKeyRow.height)
        onRowLayout()
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: KeyboardAccessoryView.height + (hasRow ? SharedKeyRow.height : 0))
    }
}

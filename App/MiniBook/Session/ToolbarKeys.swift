// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit

/// The toolbar's keys, the one section that scrolls. Beside a keyboard they can have a row of their own.
struct ToolbarKeys: View {
    let session: SessionModel
    let vertical: Bool
    let length: CGFloat
    /// The toolbar is on its way to another place.
    var isMoving = false
    /// Outlasts the toolbar's changes of shape.
    @Binding var firstKey: SessionCommand?
    @State private var hasMore = false
    @State private var nudge = KeyNudge()
    /// From the store that the app was started with, which the demo has too.
    @AppStorage(ToolbarNudge.preferenceKey) private var nudgesGiven = 0
    @Environment(\.launchOptions) private var launchOptions
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.foldContext.pose) private var pose
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlOn

    /// Each change of it ends one wait for a quiet moment and may begin another.
    private struct Wait: Equatable {
        var mayNudge: Bool
        var length: CGFloat
        var pose: FoldContext.Pose
    }

    private var mayNudge: Bool { hasMore && !isMoving && !reduceMotion && !isVoiceOverOn && !isSwitchControlOn && scenePhase == .active }

    var body: some View {
        let keys = SessionCommandCatalog.toolbarKeys(in: session.commandContext)
        let row = ToolbarKeyRow(length: length, count: keys.count), key = ToolbarKeyShape.Key(step: row.step, vertical: vertical)
        let wait = Wait(mayNudge: mayNudge, length: length, pose: pose)
        ScrollView(vertical ? .vertical : .horizontal) {
            ToolbarStack(vertical: vertical) {
                ForEach(keys, id: \.self) { command in
                    ToolbarKey(session: session, command: command).background { ToolbarKeyShape(key: key) }
                }
            }
            .scrollTargetLayout()
            .environment(\.toolbarKey, key)
            .modifier(Nudged(nudge: nudge, vertical: vertical))
        }
        .scrollPosition(id: $firstKey, anchor: vertical ? .top : .leading)
        .scrollTargetBehavior(KeyRests(row: row, vertical: vertical))
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: vertical ? .vertical : .horizontal)
        // A thumb that drifts would let go of the modifier it holds.
        .scrollDisabled(session.uiState.isAccessoryModifierHeld)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            vertical ? geometry.visibleRect.maxY < geometry.contentSize.height - 2 : geometry.visibleRect.maxX < geometry.contentSize.width - 2
        } action: { hasMore = $1 }
        .onScrollPhaseChange { _, phase in
            // A quick swipe can be over before it counts as interacting, and only glides. A nudge is no scroll and has neither.
            if phase == .interacting || phase == .decelerating, row.scrolls, nudgesGiven < ToolbarNudge.times { nudgesGiven = ToolbarNudge.times }
        }
        .frame(width: vertical ? ToolbarPlan.button : length, height: vertical ? length : ToolbarPlan.button)
        .clipped()
        .overlay { KeysCover(nudge: nudge).accessibilityHidden(true) }
        .task(id: wait) { await nudgeWhenQuiet(row) }
        .onChange(of: wait) { nudge.end() }
        // The arrows are where a keyboard has them in every language.
        .environment(\.layoutDirection, .leftToRight)
        .disabled(!session.acceptsInput)
        .onDisappear {
            nudge.end()
            session.cancelToolbarKeys()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Keys")
        .accessibilityValue(Text(verbatim: launchOptions.reportsDiagnostics ? "\(nudge.count) nudges" : ""))
        .accessibilityIdentifier("toolbar-key-strip")
    }

    private var moment: ToolbarNudge.Moment {
        let ui = session.uiState, controls = session.controls
        let isCovered = controls.isMoreOpen || controls.isLocalPanelOpen || session.showsKeyboardSwitch || ui.isPasswordEntryPresented || ui.asksBeforeLoginPassword
        return ToolbarNudge.Moment(isBusy: isCovered || !session.acceptsInput || nudge.cover?.isBusy != false,
                                   touches: nudge.cover?.touches ?? 0, inputs: session.inputRevision, panel: ui.inputPanel)
    }

    private func nudgeWhenQuiet(_ row: ToolbarKeyRow) async {
        guard mayNudge else { return }
        var wait = ToolbarNudge()
        while !Task.isCancelled, session.awaitsToolbarNudge(given: nudgesGiven) {
            let moment = moment
            if session.isToolbarNudgeDue(after: &wait, in: moment, at: ProcessInfo.processInfo.systemUptime, given: nudgesGiven), !nudge.isRunning {
                nudge.begin(by: row.nudge) { self.moment == moment } onSeen: {
                    session.noteToolbarNudge()
                    nudgesGiven += 1
                }
            }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }
}

/// Moves the keys for a nudge. Not an animation, which could not be stopped at once.
@MainActor @Observable private final class KeyNudge: NSObject {
    private(set) var offset: CGFloat = 0
    /// How many could be seen. For UI tests.
    private(set) var count = 0
    @ObservationIgnored fileprivate weak var cover: KeysCover.Cover?
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var frame: () -> Void = {}

    var isRunning: Bool { link != nil }
    var isMoving: Bool { offset != 0 }

    /// Goes on for as long as `isCalm`. `onSeen`: with the first frame that the keys can be seen to move in.
    func begin(by distance: CGFloat, while isCalm: @escaping () -> Bool, onSeen: @escaping () -> Void) {
        let start = ProcessInfo.processInfo.systemUptime
        var isSeen = false
        frame = { [unowned self] in
            guard isCalm(), let offset = ToolbarNudge.offset(of: distance, after: ProcessInfo.processInfo.systemUptime - start) else { return end() }
            // Too little to be seen is not drawn either.
            self.offset = offset < 0.5 ? 0 : offset
            guard isMoving, !isSeen else { return }
            isSeen = true
            count += 1
            onSeen()
        }
        link = CADisplayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
    }

    func end() {
        link?.invalidate()
        link = nil
        frame = {}
        if offset != 0 { offset = 0 }
    }

    @objc private func tick() { frame() }
}

/// Over the keys. While a nudge moves them it takes the touches that land there, which then do nothing: the key that was
/// meant may have gone from under the finger. It also knows of every touch in the window, each of which ends a nudge.
private struct KeysCover: UIViewRepresentable {
    let nudge: KeyNudge

    func makeUIView(context: Context) -> Cover { Cover(nudge: nudge) }
    func updateUIView(_ view: Cover, context: Context) {}

    final class Cover: UIView {
        private let nudge: KeyNudge
        private let watcher = Watcher(target: nil, action: nil)
        private weak var typist: UIView?

        init(nudge: KeyNudge) {
            self.nudge = nudge
            super.init(frame: .zero)
            nudge.cover = self
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        var touches: Int { watcher.count }

        /// A finger is down, something is presented over the session, or what has the keyboard has text that is being composed.
        var isBusy: Bool {
            guard watcher.numberOfTouches == 0, let window, var top = window.rootViewController else { return true }
            while let next = top.presentedViewController { top = next }
            guard isDescendant(of: top.view) else { return true }
            if typist?.isFirstResponder != true { typist = window.firstView(where: \.isFirstResponder) }
            return (typist as? any UITextInput)?.markedTextRange != nil
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            watcher.view?.removeGestureRecognizer(watcher)
            window?.addGestureRecognizer(watcher)
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { nudge.isMoving && super.point(inside: point, with: event) }
    }

    /// It never recognizes anything, so it takes the finger from nobody.
    final class Watcher: UIGestureRecognizer {
        private(set) var count = 0

        override init(target: Any?, action: Selector?) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesEnded = false
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { count += touches.count }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(event) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(event) }

        override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

        private func lift(_ event: UIEvent) {
            if event.touches(for: self)?.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) != false { state = .failed }
        }
    }
}

private struct Nudged: ViewModifier {
    let nudge: KeyNudge
    let vertical: Bool

    func body(content: Content) -> some View {
        // Not a scroll, which VoiceOver would hear of and which would change what the toolbar keeps in view.
        content.offset(x: vertical ? 0 : -nudge.offset, y: vertical ? -nudge.offset : 0)
    }
}

/// Where the keys come to rest with the last one cut.
private struct KeyRests: ScrollTargetBehavior {
    let row: ToolbarKeyRow
    let vertical: Bool

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        if vertical { target.rect.origin.y = row.rest(near: target.rect.minY) } else { target.rect.origin.x = row.rest(near: target.rect.minX) }
    }
}

extension EnvironmentValues {
    /// Set for the toolbar's keys, which have a shape. Its other buttons have none.
    @Entry var toolbarKey: ToolbarKeyShape.Key?
}

/// The faint shape of a key on the toolbar, so that one that is cut looks cut.
struct ToolbarKeyShape: View {
    struct Key: Hashable {
        var step: CGFloat
        var vertical: Bool

        /// All of it takes the finger.
        var target: CGSize { vertical ? CGSize(width: ToolbarPlan.button, height: step) : CGSize(width: step, height: ToolbarPlan.button) }
        var shape: CGSize { vertical ? CGSize(width: 40, height: step - 4) : CGSize(width: step - 4, height: 36) }
    }

    let key: Key
    var fill: Color?

    var body: some View {
        RoundedRectangle(cornerRadius: KeyTone.cornerRadius)
            .fill(fill ?? .white.opacity(0.12))
            .flatOutline()
            .frame(width: key.shape.width, height: key.shape.height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct ToolbarKey: View {
    let session: SessionModel
    let command: SessionCommand
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        switch command {
        case .modifier(let modifier): ToolbarModifierButton(session: session, modifier: modifier)
        case .pinnedKeys: PinnedKeysButton(session: session, commands: [])
        // At the largest text sizes a hold shows the key's name.
        case .key(let key) where key != .capsLock && !textSize.isAccessibilitySize: held(key)
        default: PinnedKeyButton(session: session, command: command)
        }
    }

    /// Down for as long as the finger is, so that it repeats.
    private func held(_ key: KeyCode) -> some View {
        let title = session.title(of: command), isEnabled = SessionCommandCatalog.isEnabled(command, in: session.commandContext)
        return Button {} label: { PinnedKeyFace(command: command).foregroundStyle(.primary).controlStripTarget() }
            .buttonStyle(StripButtonStyle())
            .modifier(HeldKey(session: session, key: key, isEnabled: isEnabled) { session.press(command, shownOn: false) })
            .disabled(!isEnabled)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isKeyboardKey)
            .accessibilityShowsLargeContentViewer { VStack { PinnedKeyFace(command: command); Text(title) } }
            .accessibilityIdentifier(command.pinnedIdentifier)
    }
}

// MARK: Pinned

/// A pinned command's face: its symbol, or the words on its cap.
struct PinnedKeyFace: View {
    let command: SessionCommand
    /// Whether the command's state is on, for a symbol that shows it.
    var isOn: Bool?
    var size: CGFloat = 18

    var body: some View {
        if case .omarchy(.menu) = command {
            Image(.omarchy).font(.system(size: size, weight: .medium))
        } else if let symbol = command.pinnedImage(isOn: isOn) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
        } else if let keys = command.combination, keys.symbols.count > 3 {
            // Too long for one line of a toolbar button.
            VStack(spacing: 0) {
                Text(verbatim: keys.modifiers.shortcutSymbols).font(.system(size: size - 7, weight: .semibold, design: .rounded))
                Text(verbatim: keys.keySymbol).font(.system(size: size - 5, weight: .semibold, design: .rounded))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        } else {
            Text(command.toolbarCap)
                .font(.system(size: size - 3, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}

/// A pinned command's button. Held, it opens the editor in place of what a tap does, also while a tap
/// would do nothing. A finger that moves scrolls the keys.
private struct PinnedZoneButton<Label: View>: View {
    let session: SessionModel
    let isEnabled: Bool
    /// Asked as the finger lands.
    var mayPress: () -> Bool = { true }
    let action: () -> Void
    @ViewBuilder let label: Label

    @State private var isPressed = false
    @State private var isRefused = false
    @State private var holds = 0
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        label
            .opacity(isEnabled ? (isPressed ? 0.6 : 1) : 0.35)
            // The largest text sizes show a control's name large while it is held. More has the editor.
            .pressAndSlide(PressAndSlide(space: ControlStrip.stage, opensOnHold: !textSize.isAccessibilitySize, opensOnSlide: false,
                                         isPressed: Binding { isPressed } set: { isDown in
                                             isPressed = isDown
                                             if isDown { isRefused = !mayPress() }
                                         }) { phase, _ in
                switch phase {
                case .tapped: if isEnabled, !isRefused { action() }
                case .opened: if session.run(.editToolbar) == .done { holds += 1 }
                case .moved, .lifted, .cancelled: break
                }
            })
            .sensoryFeedback(.impact, trigger: holds)
            // VoiceOver's activation is never a hold, and it says when a tap would do nothing.
            .accessibilityRepresentation { Button(action: action) { label }.disabled(!isEnabled) }
            .accessibilityAction(named: "Edit Toolbar") { session.run(.editToolbar) }
    }
}

extension SessionModel {
    /// A tap on a pinned command that showed its state as `isOn`. One that could not act by the time it
    /// was tapped says so.
    func press(_ command: SessionCommand, shownOn isOn: Bool) {
        let result = switch command {
        case .paste: pasteDeviceClipboard()
        case .fullScreen: withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .smooth) { run(command, shownOn: isOn) }
        default: run(command, shownOn: isOn)
        }
        guard result != .done else { return }
        AccessibilityNotification.Announcement(String(localized: "\(title(of: command)) isn’t available right now.")).post()
    }
}

struct PinnedKeyButton: View {
    let session: SessionModel
    let command: SessionCommand

    var body: some View {
        let isOn = session.isOn(command), isEnabled = SessionCommandCatalog.isEnabled(command, in: session.commandContext)
        let title = session.title(of: command)
        PinnedZoneButton(session: session, isEnabled: isEnabled, mayPress: { session.mayPress(command) }) { session.press(command, shownOn: isOn) } label: {
            PinnedKeyFace(command: command, isOn: isOn)
                .foregroundStyle(.primary)
                .controlStripTarget()
                .overlay(alignment: .bottom) {
                    // Where the symbol does not say so.
                    if isOn, command.pinnedImage(isOn: true) == command.pinnedImage(isOn: false) {
                        ToolbarDot()
                    }
                }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { VStack { PinnedKeyFace(command: command, isOn: isOn); Text(title) } }
        .accessibilityIdentifier(command.pinnedIdentifier)
    }
}

/// The toolbar's keys in a grid, where it has no room for them, and the keys that no on-screen keyboard here has.
struct PinnedKeysButton: View {
    let session: SessionModel
    /// Of the first page. None while the toolbar has them itself.
    let commands: [SessionCommand]
    @State private var page = Page.keys
    @State private var isOpen = false
    /// Waits for the grid to go, since a sheet cannot open over it, with the state it showed.
    @State private var chosen: (command: SessionCommand, isOn: Bool)?
    /// After the grid has gone, in place of a command.
    @State private var wantsEditor = false
    @ScaledMetric(relativeTo: .caption) private var scaledCell: CGFloat = 88
    @Environment(\.dynamicTypeSize) private var textSize

    private static let spacing: CGFloat = 8

    private enum Page: Hashable { case keys, functionKeys, moreKeys }

    private var shown: [SessionCommand] {
        switch page {
        case .keys: commands
        case .functionKeys: SessionCommandCatalog.keyPages[0].keys
        case .moreKeys: SessionCommandCatalog.keyPages.dropFirst().flatMap(\.keys)
        }
    }

    /// Three across and the toolbar fit between a folded iPhone Duo's edge and its clock.
    private var cell: CGFloat { min(scaledCell, 96) }

    var body: some View {
        let keys = SessionCommand.pinnedKeys
        let symbol = keys.systemImage(on: session.commandContext.desktop) ?? ""
        PinnedZoneButton(session: session, isEnabled: SessionCommandCatalog.isEnabled(keys, in: session.commandContext)) {
            page = commands.isEmpty ? .functionKeys : .keys
            isOpen = true
        } label: { ControlStripGlyph(systemImage: symbol) }
            .accessibilityLabel(keys.title)
            .accessibilityHint("Shows more keys")
            .accessibilityShowsLargeContentViewer { Label(keys.title, systemImage: symbol) }
            .accessibilityIdentifier(keys.identifier() ?? "")
            .onChange(of: isOpen) { _, new in session.setShortcutsOpen(new) { isOpen = false } }
            .onDisappear { session.setShortcutsOpen(false) }
            .popover(isPresented: $isOpen) {
                panel.onDisappear {
                    if wantsEditor {
                        wantsEditor = false
                        session.run(.editToolbar)
                    }
                    guard let (command, isOn) = chosen else { return }
                    chosen = nil
                    session.setShortcutsOpen(false)
                    session.press(command, shownOn: isOn)
                }
            }
    }

    private var panel: some View {
        let isLarge = textSize.isAccessibilitySize
        // Names this large need a line each.
        let columns = isLarge ? 1 : 3
        let width = isLarge ? 280 : CGFloat(columns) * (cell + Self.spacing) - Self.spacing
        return VStack(spacing: 12) {
            let header = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
            header {
                Text(SessionCommand.pinnedKeys.title).font(.headline).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Edit Toolbar") {
                    wantsEditor = true
                    isOpen = false
                }
                .font(.subheadline)
                .foregroundStyle(.primary)
                .frame(minHeight: 44)
                .disabled(!SessionCommandCatalog.isEnabled(.editToolbar, in: session.commandContext))
                .accessibilityIdentifier("edit-from-shortcuts")
            }
            .padding(.horizontal, 4)
            ScrollIfNeeded {
                VStack(alignment: .leading, spacing: 12) {
                    // First, as nothing else has them.
                    let macKeys = page == .functionKeys ? session.macKeys : []
                    if !macKeys.isEmpty {
                        Text("Mac Keys").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader).padding(.horizontal, 4)
                        grid(macKeys, columns: columns)
                    }
                    grid(shown, columns: columns)
                }
            }
            Picker("Keys", selection: $page) {
                if !commands.isEmpty { Text("Keys").tag(Page.keys) }
                Text("F1–F12").tag(Page.functionKeys)
                Text("More Keys").tag(Page.moreKeys)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("shortcut-pages")
        }
        // With its arrow at a side the popover has a little less.
        .frame(idealWidth: width, maxWidth: width)
        .padding(12)
        // The iOS keyboard would go if this took it from the session.
        .background { if !session.uiState.isKeyboardRequested { LocalFocus { isOpen = false } } }
        .presentationCompactAdaptation(.popover)
        .sessionPanelBackground()
        .environment(\.colorScheme, .dark)
        .environment(\.toolbarKey, nil)
    }

    private func grid(_ commands: [SessionCommand], columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columns), spacing: Self.spacing) {
            ForEach(commands, id: \.self, content: key)
        }
    }

    private func key(_ command: SessionCommand) -> some View {
        let isLarge = textSize.isAccessibilitySize
        let isOn = session.isOn(command)
        let title = session.title(of: command)
        let layout = isLarge ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 4))
        let isEnabled = SessionCommandCatalog.isEnabled(command, in: session.shortcutsContext)
        // A key may be wanted again, or held to repeat, so it is read from when the finger lands.
        var held: KeyCode?
        if case .key(let key) = command, key.modifier == nil, key != .capsLock { held = key }
        var state: ModifierLatch.State?
        if case .modifier(let modifier) = command {
            held = modifier.key
            state = session.uiState.modifiers.state(of: modifier)
        }
        return Button {
            guard held == nil else { return }
            if command.isKeyOrStep {
                session.press(command, shownOn: isOn)
            } else {
                // Anything else has changed what is on screen.
                chosen = (command, isOn)
                isOpen = false
            }
        } label: {
            layout {
                if case .modifier(let modifier) = command, let state {
                    ToolbarModifierFace(session: session, modifier: modifier, state: state)
                } else {
                    PinnedKeyFace(command: command, isOn: isOn, size: 20).frame(minWidth: isLarge ? 44 : 0)
                }
                Text(title).font(.caption).lineLimit(2).minimumScaleFactor(0.7)
                    .multilineTextAlignment(isLarge ? .leading : .center)
            }
            .padding(isLarge ? 10 : 4)
            .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .center)
            // Room for a name on two lines, so that every key is as tall.
            .frame(minHeight: isLarge ? 44 : cell * 0.9)
            .background(.white.opacity(0.12), in: .rect(cornerRadius: 12))
            .overlay(alignment: .bottom) { if isOn, state == nil { ToolbarDot() } }
            .contentShape(.rect)
        }
        .buttonStyle(StripButtonStyle())
        .modifier(HeldKey(session: session, key: held, isEnabled: isEnabled) { session.press(command, shownOn: isOn) })
        .disabled(!isEnabled)
        .accessibilityLabel(title)
        .accessibilityValue(state?.value ?? Text(verbatim: ""))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(command.pinnedIdentifier)
    }
}

/// Has a button press a key for as long as a finger is on it, as the keys above the keyboard do.
/// Without a key the button is left as it is.
struct HeldKey: ViewModifier {
    let session: SessionModel
    let key: KeyCode?
    let isEnabled: Bool
    var onLanding: () -> Void = {}
    /// Presses the key without a finger on it, as VoiceOver does.
    let press: () -> Void

    func body(content: Content) -> some View {
        if let key {
            content
                .gesture(KeyTouch { phase in
                    if isEnabled, phase == .began { onLanding() }
                    if isEnabled || phase != .began { session.touchAccessoryKey(key, phase) }
                })
                .accessibilityAction { press() }
                .onDisappear { session.touchAccessoryKey(key, .cancelled) }
        } else {
            content
        }
    }
}

// MARK: Modifiers

private extension ModifierLatch.State {
    var value: Text {
        switch self {
        case .off: Text("Off")
        case .oneShot: Text("On for the next key")
        case .locked: Text("Locked")
        }
    }
}

private extension SessionCommand {
    var isKeyOrStep: Bool { if case .key = self { true } else { isStep } }

    var toolbarCap: String {
        if case .modifier(let modifier) = self { modifier.symbol } else { keyCap ?? title }
    }
}

/// A modifier for the next key or click, or until it is tapped again. Held, it goes with whatever is done meanwhile.
struct ToolbarModifierButton: View {
    let session: SessionModel
    let modifier: ModifierLatch.Modifier

    var body: some View {
        let state = session.uiState.modifiers.state(of: modifier, side: .left)
        let name = session.title(of: .modifier(modifier))
        let key = modifier.key ?? .function
        ToolbarModifierFace(session: session, modifier: modifier, state: state)
            .opacity(session.isToolbarKeyPressed(key) ? 0.6 : 1)
            .controlStripTarget()
            .keepsItsTouches()
            .gesture(KeyTouch { session.touchAccessoryKey(key, $0) })
            .onDisappear { session.touchAccessoryKey(key, .cancelled) }
            .sensoryFeedback(.selection, trigger: state)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(state == .off ? .isButton : [.isButton, .isSelected])
            .accessibilityLabel(name)
            .accessibilityValue(state.value)
            .accessibilityAction { session.tapModifier(modifier) }
            .accessibilityShowsLargeContentViewer { Text(verbatim: "\(modifier.symbol)  \(name)") }
            .accessibilityIdentifier("toolbar-\(modifier.rawValue)")
    }
}

/// Off has no mark, the next key a dot and locked a lock, so that they differ without colour too.
struct ToolbarModifierFace: View {
    let session: SessionModel
    let modifier: ModifierLatch.Modifier
    var state = ModifierLatch.State.off
    @Environment(\.toolbarKey) private var key

    var body: some View {
        Group {
            if session.callsCommandSuper, let label = ModifierKeyCap.pcLabel(of: modifier) {
                Text(label).font(.system(size: 13, weight: .semibold, design: .rounded)).minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, 5)
            } else {
                Text(verbatim: modifier.symbol).font(.system(size: 19, weight: .medium))
            }
        }
        .foregroundStyle(state == .off ? .primary : ToolbarFill.symbol(isStrong: state == .locked))
        .frame(maxWidth: ToolbarPlan.button, maxHeight: ToolbarPlan.button)
        .background { if state != .off { ToolbarFill(isStrong: state == .locked) } }
        .overlay {
            // It goes with the next letter by itself.
            if state == .off, modifier == .shift, session.uiState.modifiers.invitesShift {
                if let key {
                    RoundedRectangle(cornerRadius: KeyTone.cornerRadius).strokeBorder(.white.opacity(0.6)).frame(width: key.shape.width, height: key.shape.height)
                } else {
                    Circle().strokeBorder(.white.opacity(0.6)).padding(3)
                }
            }
        }
        .overlay(alignment: .bottom) { if state == .oneShot { Circle().fill(.white).frame(width: 4, height: 4).padding(.bottom, key == nil ? 5 : 7) } }
        .overlay(alignment: .bottomTrailing) {
            if state == .locked {
                Image(systemName: "lock.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(ToolbarFill.symbol(isStrong: true)).padding(8)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Takes the tap beside an open popover, which iOS gives to what is under it as well as closing the popover. Nothing
/// reaches the computer with it.
struct PopoverShield: ViewModifier {
    let session: SessionModel
    /// Over the content and no larger, for controls that would take the tap themselves.
    var isInFront = false
    @State private var isUp = false

    func body(content: Content) -> some View {
        let isOpen = session.controls.isShortcutsOpen
        content
            .background {
                if !isInFront, isOpen || isUp {
                    // The laptop row is small, and what is open over it is beside the desktop and the deck.
                    Color.clear.contentShape(.rect).frame(width: 4000, height: 4000).onTapGesture {}.accessibilityHidden(true)
                }
            }
            .overlay {
                if isInFront, isOpen || isUp {
                    Color.clear.contentShape(.rect).onTapGesture {}.accessibilityHidden(true)
                }
            }
            .task(id: isOpen) {
                if isOpen {
                    isUp = true
                } else if isUp {
                    // Until the finger that closed it has gone.
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled { isUp = false }
                }
            }
    }
}

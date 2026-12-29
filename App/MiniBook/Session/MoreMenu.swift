// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import SwiftUI
import UIKit

// MARK: Button

/// Opens More from the toolbar, the laptop row or the row above the iOS keyboard. ``MoreHost`` shows it, so it
/// stays when the bar it was opened from goes.
struct SessionMoreMenu: View {
    let session: SessionModel
    /// What the toolbar it is on shows. The keys row has none.
    var plan: ToolbarPlan?
    /// Of the keys row it is on.
    var keysRowWidth: CGFloat = 0
    @AccessibilityFocusState private var isFocused: Bool

    var body: some View {
        let warns = session.marksMoreAsNotSecure
        let controls = session.controls
        Button {
            controls.keysRowWidth = keysRowWidth
            session.openMore(fromKeysRow: plan == nil)
        } label: {
            ControlStripGlyph(systemImage: "ellipsis")
                .overlay(alignment: .topTrailing) {
                    if warns {
                        Image(systemName: "lock.open.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.yellow)
                            .padding(6)
                    }
                }
                .overlay { if session.marksMoreWithTransfers { MoreTransferRing(session: session) } }
        }
        .buttonStyle(StripButtonStyle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { controls.moreFrame = $0 }
        .accessibilityFocused($isFocused)
        .onChange(of: controls.isMoreOpen) { _, isOpen in if !isOpen { isFocused = true } }
        .accessibilityLabel("More")
        .modifier(MoreValue(session: session))
        .accessibilityShowsLargeContentViewer { Label("More", systemImage: warns ? "lock.open.fill" : "ellipsis") }
        .accessibilityIdentifier("more-menu")
    }
}

/// What More's marks say: Not Secure, and how the transfers go or ended. On its own, as is the ring.
private struct MoreValue: ViewModifier {
    let session: SessionModel

    func body(content: Content) -> some View {
        let activity = session.marksMoreWithTransfers ? session.transfers.activity : nil
        let isActive = if case .active = activity?.phase { true } else { false }
        let saysFailure = if case .failed = activity?.phase { true } else { false }
        let failed = session.marksMoreWithTransfers && session.controls.hasUnreviewedTransferFailure && !saysFailure
        content
            .accessibilityValue(Text(verbatim: [
                session.marksMoreAsNotSecure ? String(localized: "Not Secure") : nil,
                failed ? String(localized: "Transfer failed") : nil, activity?.summary,
            ].compactMap { $0 }.joined(separator: ", ")))
            .accessibilityAddTraits(isActive ? .updatesFrequently : [])
    }
}

/// How far the transfers are, around the button that leads to them, and how they ended. On its own, as it changes many
/// times a second.
private struct MoreTransferRing: View {
    let session: SessionModel

    var body: some View {
        let activity = session.transfers.activity
        let ending: String? = switch activity?.phase {
        case .active: nil
        case .finished: "checkmark.circle.fill"
        case .failed, nil: "exclamationmark.circle.fill"
        }
        let style = ending == "exclamationmark.circle.fill" ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary)
        Circle()
            .trim(from: 0, to: activity?.fraction ?? 1)
            .stroke(style, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .background { Circle().stroke(.primary.opacity(0.25), lineWidth: 2.5) }
            .overlay(alignment: .bottomTrailing) {
                if let ending {
                    Image(systemName: ending).font(.system(size: 12, weight: .bold)).foregroundStyle(.black, style).offset(x: 3, y: 3)
                }
            }
            .frame(width: 30, height: 30)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: Presentation

extension View {
    /// Shows More over this session's controls: a sheet on a phone, a popover at the button on an iPad and, folded
    /// like a laptop, either within the lower pane that this is at the top of.
    func morePresentation(_ session: SessionModel, plan: ToolbarPlan, isDocked: Bool) -> some View {
        modifier(MoreHost(session: session, plan: plan, isDocked: isDocked))
    }
}

private struct MoreHost: ViewModifier {
    let session: SessionModel
    let plan: ToolbarPlan
    let isDocked: Bool
    /// Waits for More to go: a sheet cannot open over it, and nothing may reach the computer from under it.
    @State private var pending: (() -> Void)?
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var hidesTitle: Bool { session.hidesTitleBar(isCompactHeight: verticalSizeClass == .compact) }

    /// Displays is a row of its own in More: `.view`, without zoom and quality.
    private var titleOffers: Set<SessionCommand> {
        Set(session.availableTitleActions.map { $0.command ?? .view })
    }

    /// A question or another tool needs the screen.
    private var mustClose: Bool {
        session.prompts.pending != nil || session.windowSetup != nil || session.uiState.presentedTool != nil
            || session.uiState.isFilesPresented || !session.phase.showsRemoteDisplay
    }

    func body(content: Content) -> some View {
        let controls = session.controls
        let isOpen = Binding(get: { controls.isMoreOpen }, set: { if !$0 { controls.closeMore() } })
        // Folded like a laptop, the desktop stays in sight above it.
        let height = isDocked ? controls.deckHeight : nil
        content
            .background {
                GeometryReader { proxy in
                    let origin = proxy.frame(in: .global).origin
                    let anchor = controls.moreFrame.offsetBy(dx: -origin.x, dy: -origin.y)
                    Color.clear
                        .popover(isPresented: isOpen, attachmentAnchor: .rect(.rect(anchor)), arrowEdge: isDocked ? .top : nil) {
                            more
                                .frame(idealWidth: 380, idealHeight: height.map { min(640, $0 - ToolbarPlan.button - 24) } ?? 640)
                                .presentationCompactAdaptation(.sheet)
                                .sessionPanelBackground()
                                .presentationDetents(height.map { [.height($0)] } ?? (verticalSizeClass == .compact ? [.large] : [.medium, .large]))
                                .presentationDragIndicator(isDocked ? .hidden : .visible)
                        }
                        .background {
                            KeysRowReader(session: session) { width in
                                if controls.isMoreOpen || (session.uiState.presentedTool == .toolbarEditor && controls.keysRowWidth > 0) {
                                    controls.keysRowWidth = width
                                }
                            }
                        }
                    if isDocked {
                        let top = origin.y
                        WindowReader { window, bottom in controls.deckHeight = max(200, window - top - bottom) }.id(top)
                    }
                }
                .allowsHitTesting(false)
            }
            .onChange(of: hidesTitle, initial: true) { _, new in controls.isTitleHidden = new }
            .onChange(of: titleOffers, initial: true) { _, new in controls.titleOffers = new }
            .onChange(of: session.transfers.hasUnreviewedFailure, initial: true) { _, new in controls.hasUnreviewedTransferFailure = new }
            .onChange(of: mustClose) { _, new in if new { controls.closeMore() } }
            .onChange(of: session.uiState.isKeyboardRequested) { _, requested in
                if !requested { controls.keysRowWidth = 0 }
            }
            .onChange(of: isDocked) { controls.closeMore() }
            .onDisappear { controls.closeMore() }
    }

    private var more: some View {
        MoreView(session: session, plan: session.controls.isMoreFromKeysRow ? nil : plan) { action in
            pending = action
            session.controls.closeMore()
        }
        .onDisappear {
            guard let action = pending else { return }
            pending = nil
            action()
        }
    }
}

/// The height of the window, which the lower pane reaches the bottom of, and what is unsafe there.
private struct WindowReader: UIViewRepresentable {
    let onChange: (CGFloat, CGFloat) -> Void

    final class Probe: UIView {
        var onChange: (CGFloat, CGFloat) -> Void = { _, _ in }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }
        func report() {
            guard let window else { return }
            // Not during an update of the view that it changes.
            DispatchQueue.main.async { [onChange, height = window.bounds.height, bottom = window.safeAreaInsets.bottom] in onChange(height, bottom) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.onChange = onChange
        view.report()
    }
}

/// How wide the row above the iOS keyboard comes back, each time that changes with the screen.
private struct KeysRowReader: UIViewRepresentable {
    let session: SessionModel
    let onChange: (CGFloat) -> Void

    final class Probe: UIView {
        weak var session: SessionModel?
        var onChange: (CGFloat) -> Void = { _ in }
        private var last: CGFloat?

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        private func report() {
            guard let session, let screen = window?.windowScene?.screen else { return }
            let width = KeyboardAccessoryView.barWidth(on: screen, beside: self, session: session)
            defer { last = width }
            guard let last, last != width else { return }
            // Not during an update of the view that it changes.
            DispatchQueue.main.async { [onChange] in onChange(width) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) { (view.session, view.onChange) = (session, onChange) }
}

// MARK: Focus

/// Has the hardware keyboard while a control of this app is open, so that no key gets to the computer. It does not
/// give it up to the remote display, which asks for it again whenever the session changes.
struct LocalFocus: UIViewRepresentable {
    let onEscape: () -> Void

    func makeUIView(context: Context) -> LocalFocusView { LocalFocusView() }
    func updateUIView(_ view: LocalFocusView, context: Context) { view.onEscape = onEscape }
    static func dismantleUIView(_ view: LocalFocusView, coordinator: ()) { view.release() }
}

final class LocalFocusView: UIView {
    var onEscape: () -> Void = {}
    private var isReleased = false
    private weak var home: UIWindow?

    override var canBecomeFirstResponder: Bool { !isReleased }
    override var canResignFirstResponder: Bool { isReleased }
    // Nothing on screen: the keyboard of the session is not for this.
    override var inputView: UIView? { UIView(frame: .zero) }

    override var keyCommands: [UIKeyCommand]? {
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escaped))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }

    @objc private func escaped() { onEscape() }

    /// Not every way to press Escape comes as the command.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.key?.keyCode == .keyboardEscape }) { onEscape() } else { super.pressesBegan(presses, with: event) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window else { return }
        home = window
        // Not during layout, which taking the keyboard starts again.
        Task { [weak self] in _ = self?.becomeFirstResponder() }
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { release() }
    }

    /// Gives the keyboard back to the session. A sheet that is still leaving can take it along, so this asks
    /// again for a moment, unless something else has it by then or is over the session.
    func release() {
        guard !isReleased else { return }
        isReleased = true
        resignFirstResponder()
        let home = home
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(100))
                guard let home, var top = home.rootViewController,
                      let stage = home.firstView(where: { $0 is InputCaptureView && $0.canBecomeFirstResponder }) else { return }
                while let next = top.presentedViewController { top = next }
                guard stage.isDescendant(of: top.view) else { continue }
                if let current = home.firstView(where: \.isFirstResponder), current !== stage { return }
                if !stage.isFirstResponder { stage.becomeFirstResponder() }
            }
        }
    }
}

private extension UIView {
    func firstView(where matches: (UIView) -> Bool) -> UIView? {
        if matches(self) { return self }
        for view in subviews {
            if let found = view.firstView(where: matches) { return found }
        }
        return nil
    }
}

// MARK: Contents

/// More's second screens.
private enum MorePage: Hashable {
    case zoom, connection, displays, quality, passwords, shortcuts, pins

    func title(on desktop: DesktopKind) -> String {
        switch self {
        case .zoom: SessionCommand.zoom.title
        case .connection: SessionCommand.connection.title
        case .displays: SessionCommand.view.moreTitle(on: desktop)
        case .quality: SessionCommand.quality.title
        case .passwords: String(localized: "Paste Password")
        case .shortcuts: SessionCommand.keyboardShortcuts.moreTitle(on: desktop)
        case .pins: SessionCommand.pinnedKeys.title
        }
    }
}

/// The commands of ``SessionCommandCatalog/moreMenu(_:in:)`` under short headings, and the way out in a footer that
/// stays in place.
private struct MoreView: View {
    let session: SessionModel
    let plan: ToolbarPlan?
    /// Closes More and then does this.
    let leave: (@escaping () -> Void) -> Void
    @State private var path: [MorePage] = []
    @State private var finger = RowFinger()
    /// Puts a switch back that a dragging finger turned.
    @State private var refusedSwitches = 0
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .footnote) private var tileSymbolSize: CGFloat = 20

    private var close: () -> Void { { session.controls.closeMore() } }

    /// As the row is now, also after the device was turned: it comes back like that.
    private var onKeysRow: Set<SessionCommand> {
        guard plan == nil else { return [] }
        return KeyboardAccessoryBar.commandsInReach(of: session, width: session.controls.keysRowWidth, textSize: textSize)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if #available(iOS 27.0, *) {
                    commands.toolbarMinimizationBehavior(.never, for: .navigationBar)
                } else {
                    commands
                }
            }
                .navigationTitle("More")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Close", systemImage: "xmark", role: .close, action: close)
                            .accessibilityIdentifier("close-more")
                    }
                }
                .navigationDestination(for: MorePage.self) { page in
                    MorePageView(session: session, page: page, plan: plan, onKeysRow: onKeysRow) { action in
                        // Zoom leaves by itself, to say later what could not be done.
                        if page == .zoom || !finger.isDragging { leave(action) }
                    }
                        .navigationTitle(page.title(on: session.commandContext.desktop))
                        .navigationBarTitleDisplayMode(.inline)
                }
        }
        .onChange(of: SessionCommandCatalog.pinsInMore(plan, in: session.commandContext, onKeysRow: onKeysRow).isEmpty) { _, isEmpty in
            // The bar has them all since the device was turned.
            if isEmpty { path.removeAll { $0 == .pins } }
        }
        .environment(\.sessionAccent, session.accent)
        .background { LocalFocus(onEscape: close) }
        .background { RowFingerReader(finger: finger) }
        .environment(\.rowFinger, finger)
        .accessibilityAction(.escape, close)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more-sheet")
    }

    private var commands: some View {
        let context = session.commandContext
        let groups = SessionCommandCatalog.moreMenu(plan, in: context, hasKeyPages: session.controls.hasKeyPages,
                                                    onKeysRow: onKeysRow)
        return ScrollView {
            column(groups, in: context).padding(16)
        }
        .accessibilityIdentifier("more-commands")
        .safeAreaBar(edge: .bottom, spacing: 0) { exit }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
    }

    private func column(_ groups: [SessionCommandGroup], in context: SessionCommandContext) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 8) {
                    if case .section(let title?) = group.kind {
                        Text(title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.supportingText)
                            .padding(.horizontal, 16)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if group.id == .main { tiles(group.commands, in: context) } else { card(group, in: context) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var exit: some View {
        let command = SessionCommandCatalog.moreExit
        return Button(role: .destructive) { if !finger.isDragging { leave { session.run(command) } } } label: {
            Label(command.title, systemImage: command.systemImage ?? "")
                .font(.body.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(Color.errorText)
                .background(moreFill, in: .rect(cornerRadius: 16))
                // Large text scrolls under it.
                .background(Color(uiColor: .tertiarySystemBackground), in: .rect(cornerRadius: 16))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("disconnect")
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    // MARK: Quick actions

    private func tiles(_ commands: [SessionCommand], in context: SessionCommandContext) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(commands, id: \.self) { command in
                let isOn = session.isOn(command)
                Button {
                    switch command {
                    case .zoom: path.append(.zoom)
                    case .mute: session.run(command)
                    default: leave { session.press(command, shownOn: isOn) }
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: command.systemImage(isOn: isOn, on: context.desktop) ?? "")
                            .font(.system(size: min(tileSymbolSize, 48), weight: .medium))
                        Text(command.moreTitle(isOn: isOn, on: context.desktop)).font(.footnote.weight(.medium)).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(command == .mute && isOn ? session.accent.glyph : .primary)
                    .padding(8)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background(command == .mute && isOn ? AnyShapeStyle(session.accent.tile) : AnyShapeStyle(moreFill), in: .rect(cornerRadius: 16))
                    .contentShape(.rect)
                }
                .buttonStyle(RowPressStyle(finger: finger, look: StripButtonStyle()))
                .disabled(!SessionCommandCatalog.isEnabled(command, in: context))
                .accessibilityAddTraits(command == .mute ? (isOn ? [.isToggle, .isSelected] : .isToggle) : [])
                .accessibilityIdentifier(command == .zoom ? "zoom-presets" : command.identifier(isOn: isOn) ?? "")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Rows

    private func card(_ group: SessionCommandGroup, in context: SessionCommandContext) -> some View {
        let hasPasswords = group.id == .text && SessionCommandCatalog.offersPasswords(in: context)
        return MoreCard {
            ForEach(group.commands, id: \.self) { command in
                if command != group.commands.first { MoreDivider() }
                row(command, in: context)
            }
            if hasPasswords {
                if !group.commands.isEmpty { MoreDivider() }
                pageRow(.passwords, title: String(localized: "Paste Password"), symbol: "key", identifier: "paste-password-menu")
            }
        }
    }

    @ViewBuilder
    private func row(_ command: SessionCommand, in context: SessionCommandContext) -> some View {
        let isOn = session.isOn(command)
        let isEnabled = SessionCommandCatalog.isEnabled(command, in: context)
        let title = command.moreTitle(isOn: isOn, on: context.desktop)
        let symbol = command.systemImage(isOn: isOn, on: context.desktop)
        let identifier = command.identifier(isOn: isOn) ?? "more-\(command.id)"
        switch command {
        case .connection:
            let isSecure = session.computer.isDemo || session.info == nil || session.isSessionEncrypted
            pageRow(.connection, title: title, detail: isSecure ? nil : String(localized: "Not Secure"), value: session.title,
                    symbol: isSecure ? symbol : "lock.open.fill", isWarning: !isSecure, identifier: identifier)
        case .view:
            pageRow(.displays, title: title, value: session.selectedDisplay?.name, symbol: symbol, identifier: identifier)
        case .zoom:
            pageRow(.zoom, title: String(localized: "Zoom Presets"), value: session.zoomName, symbol: symbol, identifier: "zoom-presets")
        case .quality:
            pageRow(.quality, title: title, value: QualityPicker.title(of: session.quality), symbol: symbol, identifier: identifier)
        case .keyboardShortcuts:
            pageRow(.shortcuts, title: title, symbol: symbol, isEnabled: isEnabled, identifier: "keyboard-shortcuts")
        case .pinnedKeys:
            pageRow(.pins, title: title, symbol: symbol, isEnabled: isEnabled, identifier: identifier)
        case .toggleInputMode:
            Button { session.run(command) } label: {
                MoreLabel(title: title, value: isOn ? String(localized: "Direct Input") : String(localized: "Trackpad"), symbol: symbol)
            }
            .buttonStyle(RowPressStyle(finger: finger, look: MoreRowStyle()))
            .disabled(!isEnabled)
            .accessibilityHint("Switches between touching the screen directly and using it as a trackpad")
            .accessibilityIdentifier(identifier)
        case .showWindows, .showApps:
            toggle(command, title: title, detail: String(localized: "Uses SSH"), symbol: symbol, isEnabled: isEnabled)
        case .curtain:
            if case .unavailable(let reason) = session.features.curtain {
                MoreLabel(title: title, detail: reason.explanation, symbol: symbol)
                    .opacity(0.5)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier(identifier)
                    .disabled(true)
            } else {
                toggle(command, title: title, symbol: symbol, isEnabled: isEnabled)
            }
        case .highDynamicRange:
            toggle(command, title: title, symbol: symbol, isEnabled: isEnabled)
        case .files:
            Button { leave { session.run(command) } } label: {
                MoreLabel(title: title, symbol: symbol, isDisclosure: true) { TransferSummary(session: session) }
            }
            .buttonStyle(RowPressStyle(finger: finger, look: MoreRowStyle()))
            .accessibilityIdentifier(identifier)
        default:
            Button { leave { session.press(command, shownOn: isOn) } } label: { MoreLabel(title: title, symbol: symbol, isOmarchy: command == .omarchy(.menu)) }
                .buttonStyle(RowPressStyle(finger: finger, look: MoreRowStyle()))
                .disabled(!isEnabled)
                .accessibilityIdentifier(identifier)
        }
    }

    private func pageRow(_ page: MorePage, title: String, detail: String? = nil, value: String? = nil, symbol: String?,
                         isWarning: Bool = false, isEnabled: Bool = true, identifier: String) -> some View {
        Button { path.append(page) } label: {
            MoreLabel(title: title, detail: detail, value: value, symbol: symbol, isWarning: isWarning, isDisclosure: true)
        }
        .buttonStyle(RowPressStyle(finger: finger, look: MoreRowStyle()))
        .disabled(!isEnabled)
        .accessibilityIdentifier(identifier)
    }

    private func toggle(_ command: SessionCommand, title: String, detail: String? = nil, symbol: String?, isEnabled: Bool) -> some View {
        Toggle(isOn: Binding(get: { session.isOn(command) }, set: {
            if finger.isDragging { refusedSwitches += 1 } else if $0 != session.isOn(command) { session.run(command) }
        })) {
            MoreLabel(title: title, detail: detail, symbol: symbol, isPadded: false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 48)
        .disabled(!isEnabled)
        .accessibilityIdentifier(command.identifier() ?? "")
        .id("\(command.id) \(refusedSwitches)")
    }
}

/// How many transfers there are, beside the way to them.
private struct TransferSummary: View {
    let session: SessionModel

    var body: some View {
        if let activity = session.transfers.activity {
            if case .failed = activity.phase {
                failure
            } else {
                Text(activity.fraction, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(Color.supportingText)
            }
        } else if session.controls.hasUnreviewedTransferFailure {
            failure
        }
    }

    private var failure: some View {
        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.yellow).accessibilityLabel("Transfer failed")
    }
}

private let moreFill = Color(uiColor: .tertiarySystemFill)

private struct MoreCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(moreFill, in: .rect(cornerRadius: 16))
            .clipShape(.rect(cornerRadius: 16))
    }
}

private struct MoreDivider: View {
    var body: some View { Divider().padding(.leading, 52) }
}

/// A row's symbol, name and what follows them. A long name wraps, and at the largest sizes the value goes under it.
private struct MoreLabel<Trailing: View>: View {
    let title: String
    var detail: String?
    var value: String?
    let symbol: String?
    var isWarning = false
    var isDisclosure = false
    var isOmarchy = false
    var isPadded = true
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = 20

    var body: some View {
        let size = min(symbolSize, 48)
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        HStack(spacing: 12) {
            Group {
                if isOmarchy { Image(.omarchy) } else if let symbol { Image(systemName: symbol) } else { Color.clear }
            }
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(isWarning ? AnyShapeStyle(.yellow) : AnyShapeStyle(.primary))
            .frame(width: size + 4, height: size + 4)
            .accessibilityHidden(true)
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Color.supportingText) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let value {
                    Text(value).font(.subheadline).foregroundStyle(Color.supportingText).lineLimit(2).multilineTextAlignment(.trailing)
                }
                trailing
            }
            if isDisclosure {
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, isPadded ? 16 : 0)
        .padding(.vertical, isPadded ? 10 : 4)
        .frame(minHeight: isPadded ? 48 : 0)
        .contentShape(.rect)
    }
}

extension MoreLabel where Trailing == EmptyView {
    init(title: String, detail: String? = nil, value: String? = nil, symbol: String?, isWarning: Bool = false, isDisclosure: Bool = false,
         isOmarchy: Bool = false, isPadded: Bool = true) {
        self.init(title: title, detail: detail, value: value, symbol: symbol, isWarning: isWarning, isDisclosure: isDisclosure,
                  isOmarchy: isOmarchy, isPadded: isPadded) { EmptyView() }
    }
}

private struct MoreRowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? 1 : 0.4)
            .background(configuration.isPressed ? Color.primary.opacity(0.12) : .clear)
    }
}

// MARK: Second screens

private struct MorePageView: View {
    let session: SessionModel
    let page: MorePage
    let plan: ToolbarPlan?
    let onKeysRow: Set<SessionCommand>
    let leave: (@escaping () -> Void) -> Void

    var body: some View {
        switch page {
        // These two have a layout of their own, the title bar's.
        case .connection:
            ScrollView { ConnectionDetailsView(session: session, showsName: true, statistics: session.statisticsSource) }
        case .displays:
            ScrollView { SessionDisplaysView(session: session) { leave {} } }
        default:
            List { content }
                .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .zoom: ZoomPresets(session: session, leave: leave)
        case .connection, .displays: EmptyView()
        case .quality: QualityPicker(session: session).pickerStyle(.inline).labelsHidden()
        case .passwords: passwords
        case .shortcuts: shortcuts
        case .pins:
            let pins = SessionCommandCatalog.pinsInMore(plan, in: session.commandContext, onKeysRow: onKeysRow)
            ForEach(pins, id: \.self) { command in
                commandRow(command, title: session.title(of: command)).accessibilityIdentifier(command.pinnedIdentifier)
            }
        }
    }

    @ViewBuilder private var passwords: some View {
        let hasLogin = session.hasLoginPassword
        Section {
            Button { leave { session.pasteLoginPassword() } } label: {
                Label {
                    VStack(alignment: .leading) {
                        Text("Login Password")
                        if !hasLogin { Text("Not available in this session").font(.footnote).foregroundStyle(Color.supportingText) }
                    }
                } icon: {
                    Image(systemName: "person.badge.key")
                }
            }
            .disabled(!hasLogin)
            .accessibilityIdentifier("paste-login-password")
            Button("Password…", systemImage: "key") { leave { session.setPasswordEntryPresented(true) } }
                .accessibilityIdentifier("paste-password")
        }
        .foregroundStyle(.primary)
    }

    @ViewBuilder private var shortcuts: some View {
        let desktop = session.commandContext.desktop
        ForEach(SessionCommandCatalog.keyboardShortcuts(for: desktop)) { group in
            if case .section(let title?) = group.kind {
                Section(title) {
                    ForEach(group.commands, id: \.self) { commandRow($0, title: $0.shortcutTitle(on: desktop)) }
                }
            }
        }
        ForEach(SessionCommandCatalog.keyPages, id: \.title) { page in
            Section(page.title) {
                ForEach(page.keys, id: \.self) { commandRow($0, title: session.title(of: $0)) }
            }
        }
    }

    private func commandRow(_ command: SessionCommand, title: String) -> some View {
        let isOn = session.isOn(command)
        return Button(title) { leave { session.press(command, shownOn: isOn) } }
            .foregroundStyle(.primary)
            .disabled(!SessionCommandCatalog.isEnabled(command, in: session.commandContext))
    }
}

private extension SessionModel {
    var zoomName: String {
        switch uiState.zoomMode {
        case .fit: String(localized: "Scale to Fit")
        case .actualSize: String(localized: "Actual Size")
        case .free: uiState.viewport.magnification.formatted(.percent.precision(.fractionLength(0)))
        }
    }
}

/// The two zooms with a name, and steps between them for those who cannot pinch or slide.
private struct ZoomPresets: View {
    let session: SessionModel
    let leave: (@escaping () -> Void) -> Void

    var body: some View {
        let mode = session.uiState.zoomMode
        Section {
            preset("Scale to Fit", isOn: mode == .fit, identifier: "scale-to-fit") { session.setScaleToFit(true) }
            preset("Actual Size", isOn: mode == .actualSize, identifier: "actual-size") { session.setZoomMode(.actualSize) }
            WindowZoomItems(session: session) { message in
                // More would be over what is said about it.
                if session.controls.isMoreOpen {
                    leave { session.showWindowZoomNotice(message) }
                } else {
                    session.showWindowZoomNotice(message)
                }
            }
            .labelStyle(.titleOnly)
            .foregroundStyle(.primary)
        }
        Section {
            Stepper {
                LabeledContent("Zoom", value: session.zoomName)
            } onIncrement: {
                session.stepZoom(increasing: true)
            } onDecrement: {
                session.stepZoom(increasing: false)
            }
            .accessibilityIdentifier("zoom-stepper")
        }
        .disabled(session.externalDisplayMode == .externalOnly)
    }

    private func preset(_ title: LocalizedStringKey, isOn: Bool, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                if isOn { Image(systemName: "checkmark").fontWeight(.semibold).accessibilityHidden(true) }
            }
            .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .disabled(session.externalDisplayMode == .externalOnly)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

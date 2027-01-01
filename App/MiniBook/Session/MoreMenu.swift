// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import SwiftUI
import UIKit

// MARK: Button

/// Opens More from the toolbar or the laptop row, and closes it again.
struct SessionMoreMenu: View {
    let session: SessionModel
    /// What the toolbar it is on shows.
    let plan: ToolbarPlan
    @AccessibilityFocusState private var isFocused: Bool
    @State private var pressed: ContinuousClock.Instant?

    var body: some View {
        let warns = session.marksMoreAsNotSecure
        let isOpen = session.controls.isMoreOpen
        Button { toggle() } label: {
            ControlStripGlyph(systemImage: "ellipsis")
                .foregroundStyle(isOpen ? ToolbarFill.symbol(isStrong: true) : .white)
                .background { if isOpen { ToolbarFill() } }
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
        .accessibilityFocused($isFocused)
        .onChange(of: session.controls.moreReturns) { isFocused = true }
        .accessibilityLabel("More")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityHint(isOpen ? Text("Hides this panel") : Text("Shows this panel"))
        .modifier(MoreValue(session: session))
        .accessibilityShowsLargeContentViewer { Label("More", systemImage: warns ? "lock.open.fill" : "ellipsis") }
        .accessibilityIdentifier("more-menu")
    }

    private func toggle() {
        // The second of two quick taps would undo the first, where the button has not moved from under the finger.
        if let pressed, pressed.duration(to: .now) < LastTouch.repeatTime { return }
        pressed = .now
        if session.controls.isMoreOpen { session.controls.closeMore() } else { session.openMore() }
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
    /// For the toolbar or laptop row that More is opened from. `plan`: what More need not have.
    func leadsToMore(_ session: SessionModel, plan: ToolbarPlan) -> some View { modifier(MoreContext(session: session, plan: plan)) }

    /// Folded like a laptop, how tall the lower pane is, which this is at the top of.
    func measuresDeck(of session: SessionModel) -> some View {
        background {
            GeometryReader { proxy in
                let top = proxy.frame(in: .global).minY
                WindowReader { window, bottom in session.controls.deckHeight = max(200, window - top - bottom) }.id(top)
            }
            .allowsHitTesting(false)
        }
    }
}

private struct MoreContext: ViewModifier {
    let session: SessionModel
    let plan: ToolbarPlan
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Displays is a tile of its own in More: `.view`, without zoom and quality.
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
        content
            .onChange(of: plan, initial: true) { _, new in controls.morePlan = new }
            .onChange(of: session.hidesTitleBar(isCompactHeight: verticalSizeClass == .compact), initial: true) { _, new in controls.isTitleHidden = new }
            .onChange(of: titleOffers, initial: true) { _, new in controls.titleOffers = new }
            .onChange(of: session.transfers.hasUnreviewedFailure, initial: true) { _, new in controls.hasUnreviewedTransferFailure = new }
            .onChange(of: mustClose) { _, new in if new { controls.dropMore() } }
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
            for turn in 0..<20 {
                if turn > 0 { try? await Task.sleep(for: .milliseconds(100)) }
                guard let home, var top = home.rootViewController,
                      let stage = home.firstView(where: { $0 is InputCaptureView && $0.canBecomeFirstResponder }) else { continue }
                while let next = top.presentedViewController { top = next }
                guard stage.isDescendant(of: top.view) else { continue }
                if let current = home.firstView(where: \.isFirstResponder), current !== stage { return }
                if !stage.isFirstResponder { stage.becomeFirstResponder() }
            }
        }
    }
}

extension UIView {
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
    case zoom, connection, displays, quality, passwords, keyboards, shortcuts

    func title(on desktop: DesktopKind) -> String {
        switch self {
        case .zoom: SessionCommand.zoom.title
        case .connection: SessionCommand.connection.title
        case .displays: SessionCommand.view.moreTitle(on: desktop)
        case .quality: SessionCommand.quality.title
        case .passwords: String(localized: "Paste Password")
        case .keyboards: String(localized: "Keyboard Type")
        case .shortcuts: SessionCommand.keyboardShortcuts.moreTitle(on: desktop)
        }
    }
}

/// More in the panels' place: the computer and the way out on top, where the other panels have the apps, and a tile for
/// each of ``SessionCommandCatalog/moreTiles(_:in:)``. What needs more room has a page in the same place.
struct MorePanel: View {
    let session: SessionModel
    @State private var page: MorePage?
    @State private var finger = RowFinger()
    @State private var isAskingToSleep = false
    /// Why the tile that was tapped cannot be used, in place of the name for a moment.
    @State private var reason: String?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 84
    @ScaledMetric(relativeTo: .caption) private var tileSymbolSize: CGFloat = 20

    private static let header: CGFloat = 42
    /// A finger's. It goes a little beyond the row.
    private static let target: CGFloat = 44

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) { if let page { back(from: page) } else { computer } }
                .padding(.vertical, (Self.header - Self.target) / 2)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            ZStack {
                // It keeps its place while a page is open.
                tiles.opacity(page == nil ? 1 : 0).allowsHitTesting(page == nil).accessibilityHidden(page != nil)
                if let page {
                    MorePageView(session: session, page: page) { action in
                        if !finger.isDragging { leave(action) }
                    } choose: { keyboard in
                        guard !finger.isDragging else { return }
                        // First, so that More doesn't wait for the one before to come up over it.
                        session.setKeyboardChoice(keyboard)
                        close()
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: page)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: reason)
        .environment(\.sessionAccent, session.accent)
        .background { if session.controls.isMoreOpen { LocalFocus(onEscape: session.controls.escapeLocalPanel).transition(.identity) } }
        .background { RowFingerReader(finger: finger) }
        .environment(\.rowFinger, finger)
        .task(id: reason) {
            guard reason != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { reason = nil }
        }
        // The battery, Hide App and Sleep go by what the Mac says now.
        .onAppear { session.macDesk.beginWatching() }
        .onDisappear { session.macDesk.endWatching() }
        .accessibilityAction(.escape, close)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("more-panel")
    }

    private func close() { session.controls.closeMore() }

    private func leave(_ action: () -> Void) {
        close()
        action()
    }

    // MARK: On top

    @ViewBuilder private var computer: some View {
        let isSecure = session.computer.isDemo || session.info == nil || session.isSessionEncrypted
        if let reason {
            Text(reason)
                .font(.footnote)
                .foregroundStyle(Color.supportingText)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("more-reason")
        } else {
            Button { page = .connection } label: {
                HStack(spacing: 8) {
                    if isSecure {
                        Circle().fill(session.phase == .connected ? .green : .yellow).frame(width: 9, height: 9)
                    } else {
                        Image(systemName: "lock.open.fill").font(.footnote.weight(.semibold)).foregroundStyle(.yellow)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.title).font(.subheadline.weight(.semibold))
                        if !isSecure { Text("Not Secure").font(.caption2).foregroundStyle(.yellow) }
                    }
                    .lineLimit(1)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: Self.target, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(RowPressStyle(finger: finger, look: StripButtonStyle()))
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(SessionCommand.connection.title)
            .accessibilityValue(isSecure ? session.title : "\(session.title), \(String(localized: "Not Secure"))")
            .accessibilityIdentifier("connection-menu")
        }
        if session.showsAppsPage, let battery = session.macDesk.state?.battery { MacBattery(battery: battery).fixedSize() }
        let exit = SessionCommandCatalog.moreExit
        Button(role: .destructive) { leave { session.run(exit) } } label: {
            Text(exit.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(Color.errorText)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(Color.errorText.opacity(0.16), in: .capsule)
                .frame(minHeight: Self.target)
                .contentShape(.rect)
        }
        .buttonStyle(RowPressStyle(finger: finger, look: StripButtonStyle()))
        .fixedSize()
        .accessibilityIdentifier("disconnect")
    }

    private func back(from page: MorePage) -> some View {
        Button { self.page = nil } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.backward").font(.body.weight(.semibold)).frame(width: 32)
                Text(page.title(on: session.commandContext.desktop)).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: Self.target, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(StripButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits([.isButton, .isHeader])
        .accessibilityLabel(page.title(on: session.commandContext.desktop))
        .accessibilityHint("Goes back to More")
        .accessibilityIdentifier("more-back")
    }

    // MARK: Tiles

    private var tiles: some View {
        let context = session.commandContext
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(tileWidth, textSize.isAccessibilitySize ? 220 : 120)), spacing: 8, alignment: .top)], spacing: 8) {
                ForEach(SessionCommandCatalog.moreTiles(session.controls.morePlan, in: context, hasKeyboardChoice: session.offersKeyboardChoice,
                                                            isLargeText: textSize.isAccessibilitySize,
                                                            hasSleep: session.showsAppsPage && session.showsWindows), id: \.self) { item in
                    switch item {
                    case .command(let command): tile(command, in: context)
                    case .passwords:
                        tile(symbol: "key", title: String(localized: "Password"), name: String(localized: "Paste Password"), identifier: "paste-password-menu") { page = .passwords }
                    case .keyboards:
                        tile(symbol: "keyboard", title: String(localized: "Keyboard Type"), name: String(localized: "Keyboard Type"),
                             value: session.uiState.keyboardChoice.title, identifier: "keyboard-types") { page = .keyboards }
                    case .hideApp:
                        let hide = MacShortcut.hide.shortcut.title
                        tile(symbol: "eye.slash", title: hide, name: hide, value: session.frontApp?.name,
                             unavailable: session.canPerform(.hide) ? nil : Self.notNow, identifier: "mac-hide-app") {
                            // First, while the Mac is still watched.
                            session.perform(MacShortcut.hide)
                            close()
                        }
                    case .sleep:
                        tile(symbol: "moon.zzz", title: String(localized: "Sleep"), name: String(localized: "Sleep"),
                             unavailable: session.canSleepMac ? nil : Self.notNow, identifier: "mac-sleep") { isAskingToSleep = true }
                            // On iPad, beside the tile that asked.
                            .confirmationDialog("Put “\(session.title)” to Sleep?", isPresented: $isAskingToSleep, titleVisibility: .visible) {
                                // More stays open to watch the Mac until the session ends with it.
                                Button("Sleep") { session.sleepMac() }.accessibilityIdentifier("mac-sleep-confirm")
                            } message: {
                                Text("Its screen goes dark and the session ends.")
                            }
                    }
                }
            }
            .padding(.bottom, 8)
        }
        .scrollIndicators(.hidden)
        .clipShape(.rect(cornerRadius: 14))
        .accessibilityIdentifier("more-commands")
    }

    /// These stay as they are set, and More with them.
    private static let switches: Set<SessionCommand> = [.mute, .highDynamicRange, .curtain, .showWindows, .showApps]

    @ViewBuilder private func tile(_ command: SessionCommand, in context: SessionCommandContext) -> some View {
        let isOn = session.isOn(command), isSwitch = Self.switches.contains(command)
        let next: MorePage? = switch command {
        case .zoom: .zoom
        case .view: .displays
        case .quality: .quality
        case .keyboardShortcuts: .shortcuts
        default: nil
        }
        let value: String? = switch command {
        case .zoom: session.zoomName
        case .view: session.selectedDisplay?.name
        case .quality: QualityPicker.title(of: session.quality)
        case .toggleInputMode: isOn ? String(localized: "Direct Input") : String(localized: "Trackpad")
        default: nil
        }
        tile(symbol: command.systemImage(isOn: isOn, on: context.desktop), isOmarchy: command == .omarchy(.menu),
             title: command.tileTitle(isOn: isOn, on: context.desktop), name: command.moreTitle(isOn: isOn, on: context.desktop), value: value,
             isFilled: isSwitch && isOn, isSwitch: isSwitch, unavailable: unavailable(command, in: context), hasTransfers: command == .files,
             hint: command == .showWindows || command == .showApps ? String(localized: "Uses SSH") : "",
             identifier: command == .zoom ? "zoom-presets" : command == .keyboardShortcuts ? "keyboard-shortcuts" : command.identifier(isOn: isOn) ?? "more-\(command.id)") {
            if let next {
                page = next
            } else if isSwitch || command == .toggleInputMode {
                session.run(command)
            } else {
                leave { session.press(command, shownOn: isOn) }
            }
        }
    }

    private static let notNow = String(localized: "Not available right now.")

    private func unavailable(_ command: SessionCommand, in context: SessionCommandContext) -> String? {
        if command == .curtain, case .unavailable(let reason) = session.features.curtain { return reason.explanation }
        return SessionCommandCatalog.isEnabled(command, in: context) ? nil : Self.notNow
    }

    private func tile(symbol: String?, isOmarchy: Bool = false, title: String, name: String, value: String? = nil, isFilled: Bool = false, isSwitch: Bool = false,
                      unavailable: String? = nil, hasTransfers: Bool = false, hint: String = "", identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            guard let unavailable else { return action() }
            reason = "\(name): \(unavailable)"
            AccessibilityNotification.Announcement(unavailable).post()
        } label: {
            VStack(spacing: 5) {
                Group { if isOmarchy { Image(.omarchy) } else { Image(systemName: symbol ?? "circle") } }
                    .font(.system(size: min(tileSymbolSize, 40), weight: .medium))
                    .frame(height: max(26, min(tileSymbolSize, 40) * 1.3))
                    .overlay(alignment: .topTrailing) { if hasTransfers { TransferSummary(session: session).fixedSize().offset(x: 22, y: -4) } }
                Text(title).font(.caption.weight(.medium)).lineLimit(textSize.isAccessibilitySize ? 3 : 2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
            }
            .foregroundStyle(isFilled ? session.accent.glyph : .primary)
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: 66, maxHeight: .infinity)
            .background(isFilled ? AnyShapeStyle(session.accent.tile) : AnyShapeStyle(moreFill), in: .rect(cornerRadius: 14))
            .contentShape(.rect)
            .opacity(unavailable == nil ? 1 : 0.4)
        }
        .buttonStyle(RowPressStyle(finger: finger, look: StripButtonStyle()))
        .accessibilityLabel(name)
        .accessibilityValue(value ?? "")
        .accessibilityHint(unavailable ?? hint)
        .accessibilityAddTraits(isSwitch ? (isFilled ? [.isToggle, .isSelected] : .isToggle) : [])
        .accessibilityIdentifier(identifier)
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

// MARK: Second screens

private struct MorePageView: View {
    let session: SessionModel
    let page: MorePage
    let leave: (@escaping () -> Void) -> Void
    let choose: (KeyboardChoice) -> Void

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
                .listSectionSpacing(.compact)
                .contentMargins(.top, 0, for: .scrollContent)
                .contentMargins(.horizontal, 8, for: .scrollContent)
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .zoom: ZoomPresets(session: session)
        case .connection, .displays: EmptyView()
        case .quality: QualityPicker(session: session).pickerStyle(.inline).labelsHidden()
        case .passwords: passwords
        case .keyboards:
            ForEach(KeyboardChoice.allCases, id: \.self) { choice in
                Button { choose(choice) } label: {
                    HStack {
                        Text(choice.title)
                        Spacer()
                        if session.uiState.keyboardChoice == choice { Image(systemName: "checkmark").fontWeight(.semibold) }
                    }
                }
                .accessibilityAddTraits(session.uiState.keyboardChoice == choice ? .isSelected : [])
                .accessibilityIdentifier(choice.identifier)
            }
        case .shortcuts: shortcuts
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
            Section(group.title) {
                ForEach(group.commands, id: \.self) { commandRow($0, title: $0.shortcutTitle(on: desktop)) }
            }
        }
        if !session.macKeys.isEmpty {
            Section("Mac Keys") {
                ForEach(session.macKeys, id: \.self) { commandRow($0, title: session.title(of: $0)) }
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
        return Button(title) {
            if command.isStep { session.press(command, shownOn: isOn) } else { leave { session.press(command, shownOn: isOn) } }
        }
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

    var body: some View {
        let mode = session.uiState.zoomMode
        Section {
            preset("Scale to Fit", isOn: mode == .fit, identifier: "scale-to-fit") { session.setScaleToFit(true) }
            preset("Actual Size", isOn: mode == .actualSize, identifier: "actual-size") { session.setZoomMode(.actualSize) }
            WindowZoomItems(session: session) { message in
                session.showWindowZoomNotice(message)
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

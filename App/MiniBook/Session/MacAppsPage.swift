// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI
import UIKit

/// A row of a Mac's Spaces with its running apps below, above the deck's trackpad. A tap brings an app
/// to the front, and holding one hides or quits it. All of that is asked for over SSH; without it the
/// page says how to turn Remote Login on. The keys below work either way. A Mac that tells nothing of its
/// Spaces has its apps on all of the page.
struct MacAppsPage: View {
    let session: SessionModel
    /// The same whatever the page shows, so that the keys and the trackpad below stay put. Zero in a
    /// deck with room for only the keys.
    let cardsHeight: CGFloat
    let inlineNotice: Bool
    @State private var explainsApps = false
    private var settings = LaptopKeyboardSettings()
    @State private var presses = 0
    @State private var images = AppIconImages()
    @State private var quitWidth: CGFloat = 0
    @Namespace private var front
    @AccessibilityFocusState private var focus: Focus?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlOn

    fileprivate enum Focus { case quit, question }

    private static let spacing = CGFloat(WorkspaceMapLayout.rowSpacing)
    /// Without an answer the question goes.
    private static let questionTime: Duration = {
        #if DEBUG
        // For UI tests, which can take longer to read it.
        if ProcessInfo.processInfo.arguments.contains("-MiniBookQuestionStays") { return .seconds(600) }
        #endif
        return .seconds(5)
    }()

    init(session: SessionModel, cardsHeight: CGFloat, inlineNotice: Bool = false) {
        self.session = session
        self.cardsHeight = cardsHeight
        self.inlineNotice = inlineNotice
    }

    var body: some View {
        VStack(spacing: Self.spacing) {
            if cardsHeight > 0 {
                Group {
                    if let state = session.macDesk.state, showsMap {
                        withMap(state)
                    } else {
                        Group {
                            if let state = session.macDesk.state { apps(state) } else { withoutSSH }
                        }
                        .deckPanel()
                    }
                }
                .frame(height: cardsHeight)
            }
            actions
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: session.macDesk.state?.frontApp)
        .frame(maxHeight: .infinity, alignment: .bottom)
        // The tiles cannot grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.impact(weight: .light), trigger: presses) { _, _ in settings.haptics }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-apps")
        .onAppear { session.macDesk.beginWatching() }
        .onDisappear { session.macDesk.endWatching() }
    }

    /// The page has the Spaces, or is about to. Wherever there is room for the Mac's apps while it can
    /// be asked for them, there is for these.
    private var showsMap: Bool { Self.showsMap(of: session, cardsHeight: cardsHeight) }

    private static func showsMap(of session: SessionModel, cardsHeight: CGFloat) -> Bool {
        cardsHeight > 0 && (session.macDesk.map != nil || !session.macDesk.hasMapReply)
    }

    /// What the page has a key for, on its map too.
    static func commands(for session: SessionModel, cardsHeight: CGFloat) -> [SessionCommand] {
        let map = cardsHeight > 0 && session.macDesk.state != nil ? session.macDesk.map : nil
        // With the Mac's shortcuts for them off, the map's buttons only say so.
        let hasSteps = map.map { !$0.showsEverySpace && $0.canStep } ?? false
        // Over SSH, Quit is for an app and not its keys, which can still be wanted.
        let keys = shortcuts(for: session, cardsHeight: cardsHeight).filter { session.macDesk.state == nil || $0 != .quit }
        return (keys.map(\.shortcut) + (hasSteps ? MacSpaceStep.allCases.map(\.shortcut) : []))
            .map(SessionCommand.shortcut)
    }

    /// The shortcuts among the page's keys. With the apps in view there is no need for the one that
    /// switches between them.
    static func shortcuts(for session: SessionModel, cardsHeight: CGFloat) -> [MacShortcut] {
        (session.macDesk.state == nil || !showsMap(of: session, cardsHeight: cardsHeight) ? [.appSwitcher] : [])
            + [.spotlight, .missionControl, .quit]
    }

    // MARK: Spaces

    private func withMap(_ state: MacState) -> some View {
        VStack(spacing: Self.spacing) {
            Group {
                if let map = session.macDesk.map {
                    MacSpacesMap(session: session, map: map, images: images, act: act)
                } else {
                    ProgressView().accessibilityLabel("Asking the Mac for its Spaces…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: hasNames ? MacMapLayout.rowHeight : nil)
            // In less the row at the top of the panel is all there is of them.
            if hasNames {
                panel(state)
                    .frame(height: MacMapLayout.appsHeight(of: cardsHeight))
                    .deckPanel()
            }
        }
    }

    private var hasNames: Bool { MacMapLayout.appsHeight(of: cardsHeight) > 100 }

    /// The running apps under the map with their names. Where the map has only what is on screen, those with windows elsewhere come first.
    private func panel(_ state: MacState) -> some View {
        let away = Set(session.macDesk.map?.elsewhere ?? [])
        let elsewhere = state.apps.filter { away.contains($0.id) }, others = state.apps.filter { !away.contains($0.id) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if !elsewhere.isEmpty {
                    title("On Other Spaces or Minimized").padding(.leading, 6)
                    tiles(elsewhere, front: state.frontApp)
                    if !others.isEmpty { Divider() }
                }
                tiles(others, front: state.frontApp)
            }
            .padding(6)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func title(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(Color.supportingText).fixedSize()
    }

    private func tiles(_ apps: [MacState.App], front: MacState.App.ID?) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 66, maximum: 90), spacing: 4)], spacing: 4) {
            ForEach(apps) { tile($0, isFront: $0.id == front) }
        }
    }

    // MARK: Apps

    private func apps(_ state: MacState) -> some View {
        ScrollView { tiles(state.apps, front: state.frontApp).padding(6) }
            .scrollBounceBehavior(.basedOnSize)
    }

    private func tile(_ app: MacState.App, isFront: Bool) -> some View {
        Button { act { session.switchToApp(app.id) } } label: {
            VStack(spacing: 3) {
                MacAppIcon(name: app.name, image: images.image(for: app.id, data: session.macDesk.icons[app.id]))
                    .frame(width: 40, height: 40)
                    .opacity(app.isHidden ? 0.45 : 1)
                Text(verbatim: app.name)
                    .font(.caption2.weight(isFront ? .semibold : .regular))
                    .foregroundStyle(isFront ? session.accent.glyph : .primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
            .frame(minWidth: MacMapLayout.target, maxWidth: .infinity, minHeight: MacMapLayout.target)
            .background {
                // For the one with the menu bar. It moves from one to the next.
                if isFront {
                    RoundedRectangle(cornerRadius: KeyTone.cornerRadius).fill(session.accent.tile).flatOutline()
                        .matchedGeometryEffect(id: "front", in: front)
                }
            }
            .contentShape(.rect(cornerRadius: KeyTone.cornerRadius))
        }
        .buttonStyle(StripButtonStyle())
        .contextMenu {
            Button("Hide", systemImage: "eye.slash") { act { session.hideApp(app.id) } }
                .disabled(app.isHidden)
            if app.canQuit {
                Button("Quit", systemImage: "xmark.circle") { act { session.quitApp(app.id) } }
            }
        }
        .accessibilityLabel(Text(verbatim: app.name))
        .accessibilityValue(isFront ? Text("In front") : app.isHidden ? Text("Hidden") : Text(verbatim: ""))
        .accessibilityAddTraits(isFront ? .isSelected : [])
        .accessibilityHint("Brings it to the front")
        .accessibilityShowsLargeContentViewer { Text(verbatim: app.name) }
        .accessibilityActions {
            if !app.isHidden { Button("Hide") { session.hideApp(app.id) } }
            if app.canQuit { Button("Quit") { session.quitApp(app.id) } }
        }
        .accessibilityIdentifier("app-\(app.id)")
    }

    // MARK: Without SSH

    private var withoutSSH: some View {
        VStack(alignment: .leading, spacing: 10) {
            if session.isOpeningWindows || session.showsWindows && !session.macDesk.hasReplied {
                // Signed in, or on the way, and waiting for the Mac's first answer.
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Asking the Mac for its apps…")
                }
                .font(.footnote)
                .foregroundStyle(Color.supportingText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                if session.showsWindows {
                    Label("The Mac Didn’t Answer", systemImage: "exclamationmark.triangle")
                        .font(.footnote.weight(.semibold))
                } else if !session.offersWindows {
                    Label("Apps Use SSH", systemImage: "terminal")
                        .font(.footnote.weight(.semibold))
                }
                CompactAppsPage.explanation(for: session)
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
                    .fixedSize(horizontal: false, vertical: true)
                if !session.showsWindows, session.offersWindows {
                    Button("Show Apps") { session.setShowsWindows(true) }
                        .buttonStyle(.compactAction)
                        .accessibilityIdentifier("apps-show")
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-apps-without-ssh")
    }

    // MARK: Keys

    private var actions: some View {
        let question = session.quitQuestion
        let timed = question?.timed(voiceOver: isVoiceOverOn, switchControl: isSwitchControlOn)
        return ZStack {
            if let question {
                ask(question)
                    .onDisappear { session.cancelQuit(question) }
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(1)
            } else if inlineNotice {
                actions(named: false)
            } else {
                // Beside the picture there is only room for the icons. A name on only some of the keys looks broken.
                ViewThatFits(in: .horizontal) {
                    actions(named: true)
                    actions(named: false)
                }
                .transition(.opacity)
            }
        }
        .buttonStyle(KeyCapButtonStyle())
        .frame(height: WorkspaceMapLayout.actionsHeight)
        .clipShape(.rect(cornerRadius: KeyTone.cornerRadius))
        .animation(reduceMotion ? .easeOut(duration: 0.18) : .snappy(duration: 0.26), value: question)
        .task(id: timed) {
            guard let timed else { return }
            try? await Task.sleep(for: Self.questionTime)
            if !Task.isCancelled { session.cancelQuit(timed) }
        }
        .onChange(of: question) { old, new in
            // Whatever ended it, it does not come back by itself.
            if new == nil, let old { session.cancelQuit(old) }
            focus = new != nil ? .question : old != nil ? .quit : nil
        }
    }

    private func actions(named: Bool) -> some View {
        HStack(spacing: Self.spacing) {
            if inlineNotice {
                Button { explainsApps = true } label: { Image(systemName: "info.circle") }
                    .accessibilityLabel("About Show Apps")
                    .accessibilityHint("Explains how to turn on Remote Login on your Mac.")
                    .accessibilityIdentifier("apps-info")
                    .alert("Remote Login", isPresented: $explainsApps) {
                        if session.offersWindows && !session.showsWindows {
                            Button("Show Apps") { session.setShowsWindows(true) }.accessibilityIdentifier("apps-show")
                        }
                        Button("Close", role: .cancel) {}
                    } message: {
                        CompactAppsPage.explanation(for: session)
                    }
            }
            ForEach(Self.shortcuts(for: session, cardsHeight: cardsHeight), id: \.self) { action($0, isNamed: named) }
        }
    }

    /// Quit's question, over the keys. Cancel is as wide as Quit was and in its place, where a second tap may land.
    private func ask(_ question: SessionModel.QuitQuestion) -> some View {
        HStack(spacing: Self.spacing) {
            Group {
                if let app = question.app { Text("Quit \(app.name)?") } else { Text("Quit the app in front?") }
            }
            .font(.footnote.weight(.semibold))
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .padding(.leading, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityFocused($focus, equals: .question)
            .accessibilityIdentifier("quit-question")
            Button {
                // On its way in, it passes under the finger.
                guard question.askedAt.duration(to: .now) > .milliseconds(350) else { return }
                act { session.quit(question) }
            } label: {
                Text("Quit").font(.footnote.weight(.semibold)).foregroundStyle(.white)
            }
            .buttonStyle(QuitButtonStyle())
            .frame(width: 74)
            .accessibilityIdentifier("quit-confirm")
            Button { session.cancelQuit(question) } label: { Text("Cancel").font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8) }
                .frame(width: max(quitWidth, 76))
                .accessibilityIdentifier("quit-cancel")
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { session.cancelQuit(question) }
    }

    private func face(of shortcut: MacShortcut) -> (title: LocalizedStringKey, icon: String) {
        switch shortcut {
        case .appSwitcher: ("Switch", "command")
        case .hide: ("Hide", "eye.slash")
        case .quit: ("Quit", "xmark")
        case .spotlight: ("Spotlight", "magnifyingglass")
        case .missionControl: ("Mission Control", "rectangle.3.group")
        }
    }

    private func action(_ shortcut: MacShortcut, isNamed: Bool) -> some View {
        let (title, icon) = face(of: shortcut)
        return Button {
            // A touch may have started before the question replaced the keys.
            guard session.quitQuestion == nil else { return }
            act {
                guard shortcut == .quit else { return session.perform(shortcut) }
                session.askToQuit()
            }
        } label: {
            // Not while the app in front is only being found out, as after every switch.
            keyLabel(title, icon: icon, isNamed: isNamed).opacity(session.frontApp != nil && !session.canPerform(shortcut) ? 0.35 : 1)
        }
        .disabled(!session.canPerform(shortcut))
        .accessibilityLabel(shortcut.shortcut.title)
        .accessibilityShowsLargeContentViewer { Label(shortcut.shortcut.title, systemImage: icon) }
        .accessibilityIdentifier("mac-apps-\(shortcut)")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if shortcut == .quit { quitWidth = $0 } }
        .modifier(FocusesQuit(isQuit: shortcut == .quit, focus: $focus))
    }

    private func keyLabel(_ title: LocalizedStringKey, icon: String, isNamed: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            if isNamed { Text(title).font(.footnote.weight(.medium)).lineLimit(1).fixedSize() }
        }
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 4)
    }

    private func act(_ body: () -> Void) {
        body()
        presses += 1
    }
}

private struct FocusesQuit: ViewModifier {
    let isQuit: Bool
    let focus: AccessibilityFocusState<MacAppsPage.Focus?>.Binding

    func body(content: Content) -> some View {
        if isQuit { content.accessibilityFocused(focus, equals: .quit) } else { content }
    }
}

private struct QuitButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.84, green: 0.20, blue: 0.23).opacity(configuration.isPressed ? 0.7 : 1), in: .rect(cornerRadius: KeyTone.cornerRadius))
            .contentShape(.rect)
    }
}

/// How full a Mac's battery is.
struct MacBattery: View {
    let battery: MacState.Battery

    var body: some View {
        Label { Text(Double(battery.percent) / 100, format: .percent).monospacedDigit() } icon: { Image(systemName: symbol(for: battery)) }
            .labelIconToTitleSpacing(4)
            .font(.footnote.weight(.medium))
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Battery")
            .accessibilityValue(value(of: battery))
            .accessibilityIdentifier("mac-battery")
    }

    private func symbol(for battery: MacState.Battery) -> String {
        if battery.isCharging { return "battery.100percent.bolt" }
        return switch battery.percent {
        case 88...: "battery.100percent"
        case 63..<88: "battery.75percent"
        case 38..<63: "battery.50percent"
        case 13..<38: "battery.25percent"
        default: "battery.0percent"
        }
    }

    private func value(of battery: MacState.Battery) -> Text {
        let percent = Text(Double(battery.percent) / 100, format: .percent)
        if battery.isCharging { return Text("\(percent), charging") }
        if battery.isOnPower { return Text("\(percent), on power") }
        return percent
    }
}

/// The icons as images, made once from the PNG files the Mac sent.
@MainActor final class AppIconImages {
    private var images: [MacState.App.ID: (data: Data, image: UIImage)] = [:]

    func image(for app: MacState.App.ID, data: Data?) -> UIImage? {
        guard let data else { return nil }
        if let made = images[app], made.data == data { return made.image }
        // Drawn for a 40-point tile on a 3× screen.
        guard let image = UIImage(data: data, scale: 3) else { return nil }
        images[app] = (data, image)
        return image
    }
}

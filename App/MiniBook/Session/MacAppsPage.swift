// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI
import UIKit

/// A map of a Mac's Spaces with its running apps below, above the deck's trackpad. A tap brings an app
/// to the front, and holding one hides or quits it. All of that is asked for over SSH; without it the
/// page says how to turn Remote Login on. The keys below work either way, on the app in front. A Mac
/// that tells nothing of its Spaces has its apps on all of the page, under its battery and Sleep. A deck
/// with room for only the keys has those two beside them.
struct MacAppsPage: View {
    let session: SessionModel
    /// The same whatever the page shows, so that the keys and the trackpad below stay put. Zero in a
    /// deck with room for only the keys.
    let cardsHeight: CGFloat
    private var settings = LaptopKeyboardSettings()
    @State private var presses = 0
    @State private var images = AppIconImages()
    @Namespace private var front
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let spacing = CGFloat(WorkspaceMapLayout.rowSpacing)

    init(session: SessionModel, cardsHeight: CGFloat) {
        self.session = session
        self.cardsHeight = cardsHeight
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
        // Over SSH, Hide and Quit are for an app and not its keys, which can still be wanted.
        let keys = shortcuts(for: session, cardsHeight: cardsHeight).filter { session.macDesk.state == nil || ![.hide, .quit].contains($0) }
        return (keys.map(\.shortcut) + (hasSteps ? MacSpaceStep.allCases.map(\.shortcut) : []))
            .map(SessionCommand.shortcut)
    }

    /// The shortcuts among the page's keys. With the apps in view there is no need for the one that
    /// switches between them.
    static func shortcuts(for session: SessionModel, cardsHeight: CGFloat) -> [MacShortcut] {
        (session.macDesk.state == nil || !showsMap(of: session, cardsHeight: cardsHeight) ? [.appSwitcher] : [])
            + [.hide, .quit, .spotlight, .missionControl]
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
            panel(state)
                .frame(height: MacMapLayout.appsHeight(of: cardsHeight))
                .deckPanel()
        }
    }

    /// The running apps under the map: a few rows with their names, or one row of icons to scroll
    /// along. Where the map has only what is on screen, those with windows elsewhere come first.
    @ViewBuilder private func panel(_ state: MacState) -> some View {
        let away = Set(session.macDesk.map?.elsewhere ?? [])
        let elsewhere = state.apps.filter { away.contains($0.id) }, others = state.apps.filter { !away.contains($0.id) }
        if MacMapLayout.appsHeight(of: cardsHeight) > 100 {
            ScrollView {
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
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    if !elsewhere.isEmpty {
                        title("Other Spaces\nor Minimized").padding(.horizontal, 4)
                        ForEach(elsewhere) { tile($0, isFront: $0.id == state.frontApp, showsName: false) }
                        if !others.isEmpty { Capsule().fill(.separator).frame(width: 2, height: 32).padding(.horizontal, 4) }
                    }
                    ForEach(others) { tile($0, isFront: $0.id == state.frontApp, showsName: false) }
                }
                .padding(.horizontal, 6)
                .frame(maxHeight: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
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
        VStack(spacing: 0) {
            MacStatusLine(session: session, battery: state.battery)
                .frame(height: WorkspaceMapLayout.headerHeight)
                .padding(.horizontal, 10)
            ScrollView {
                tiles(state.apps, front: state.frontApp)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func tile(_ app: MacState.App, isFront: Bool, showsName: Bool = true) -> some View {
        Button { act { session.switchToApp(app.id) } } label: {
            VStack(spacing: 3) {
                MacAppIcon(name: app.name, image: images.image(for: app.id, data: session.macDesk.icons[app.id]))
                    .frame(width: showsName ? 40 : 34, height: showsName ? 40 : 34)
                    .opacity(app.isHidden ? 0.45 : 1)
                if showsName {
                    Text(verbatim: app.name)
                        .font(.caption2.weight(isFront ? .semibold : .regular))
                        .foregroundStyle(isFront ? session.accent.glyph : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .padding(.vertical, showsName ? 6 : 3)
            .padding(.horizontal, 2)
            .frame(minWidth: MacMapLayout.target, maxWidth: showsName ? .infinity : nil, minHeight: MacMapLayout.target)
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
            } else if session.showsWindows {
                Label("The Mac Didn’t Answer", systemImage: "exclamationmark.triangle")
                    .font(.footnote.weight(.semibold))
                Text("MiniBook signed in, but the Mac didn’t say which apps are open. It may be at its login window, or someone else may be using its screen. Meanwhile, the keys below act on the app in front.")
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
                    .fixedSize(horizontal: false, vertical: true)
            } else if session.offersWindows {
                Text("See the Mac’s running apps here and switch between them. Uses SSH, so Remote Login needs to be on in the Mac’s System Settings › General › Sharing.")
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show Apps") { session.setShowsWindows(true) }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(session.accent.glyph)
                    .tint(session.accent.tile)
                    .accessibilityIdentifier("apps-show")
            } else {
                Label("Apps Use SSH", systemImage: "terminal")
                    .font(.footnote.weight(.semibold))
                Text("To see the Mac’s running apps here, turn on Remote Login in its System Settings › General › Sharing. Meanwhile, the keys below act on the app in front.")
                    .font(.footnote)
                    .foregroundStyle(Color.supportingText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-apps-without-ssh")
    }

    // MARK: Keys

    /// The battery and Sleep are here unless they are above the apps.
    private var actions: some View {
        // Beside the picture there is only room for the icons. A name on only some of the keys looks broken.
        ViewThatFits(in: .horizontal) {
            actions(named: true)
            actions(named: false)
        }
        .buttonStyle(KeyCapButtonStyle())
        .frame(height: WorkspaceMapLayout.actionsHeight)
    }

    private func actions(named: Bool) -> some View {
        let state = session.macDesk.state
        let hasStatus = state != nil && (showsMap || cardsHeight == 0)
        return HStack(spacing: Self.spacing) {
            if hasStatus, let battery = state?.battery {
                // One key more than under the map leaves less width for it.
                let isStacked = !showsMap
                MacBattery(battery: battery, showsState: false, isStacked: isStacked).padding(.horizontal, isStacked ? 0 : 4).fixedSize()
            }
            ForEach(Self.shortcuts(for: session, cardsHeight: cardsHeight), id: \.self) { action($0, isNamed: named) }
            if hasStatus { MacSleepButton(session: session) { keyLabel("Sleep", icon: "moon.zzz", isNamed: named) } }
        }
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
        return Button { act { session.perform(shortcut) } } label: {
            // Not while the app in front is only being found out, as after every switch.
            keyLabel(title, icon: icon, isNamed: isNamed).opacity(session.frontApp != nil && !session.canPerform(shortcut) ? 0.35 : 1)
        }
        .disabled(!session.canPerform(shortcut))
        .accessibilityLabel(shortcut.shortcut.title)
        .accessibilityShowsLargeContentViewer { Label(shortcut.shortcut.title, systemImage: icon) }
        .accessibilityIdentifier("mac-apps-\(shortcut)")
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

/// The Mac's battery, where it has one, and Sleep.
private struct MacStatusLine: View {
    let session: SessionModel
    let battery: MacState.Battery?

    var body: some View {
        HStack(spacing: 8) {
            if let battery { MacBattery(battery: battery, showsState: true) }
            Spacer(minLength: 0)
            MacSleepButton(session: session) {
                Label("Sleep", systemImage: "moon.zzz").labelStyle(.titleAndIcon).frame(minHeight: 30).contentShape(.rect)
            }
            .tint(.primary)
            .buttonStyle(StripButtonStyle())
        }
        .font(.footnote.weight(.medium))
        .lineLimit(1)
    }
}

/// Puts the Mac to sleep, once confirmed.
private struct MacSleepButton<Label: View>: View {
    let session: SessionModel
    @ViewBuilder let label: Label
    @State private var isConfirming = false

    var body: some View {
        Button { isConfirming = true } label: { label }
            .disabled(!session.canSleepMac)
            .accessibilityLabel("Sleep")
            .accessibilityShowsLargeContentViewer { SwiftUI.Label("Sleep", systemImage: "moon.zzz") }
            .accessibilityIdentifier("mac-sleep")
            // On iPad, beside the button that asked.
            .confirmationDialog("Put “\(session.title)” to Sleep?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Sleep") { session.sleepMac() }
                    .accessibilityIdentifier("mac-sleep-confirm")
            } message: {
                Text("Its screen goes dark and the session ends.")
            }
    }
}

private struct MacBattery: View {
    let battery: MacState.Battery
    /// Says that it is charging in words, beside the symbol.
    let showsState: Bool
    /// The symbol is above the percentage.
    var isStacked = false

    var body: some View {
        HStack(spacing: 8) {
            let symbol = Image(systemName: symbol(for: battery))
            let percent = Text(Double(battery.percent) / 100, format: .percent).monospacedDigit()
            Group {
                if isStacked {
                    VStack(spacing: 2) { symbol; percent }
                } else {
                    Label { percent } icon: { symbol }.labelIconToTitleSpacing(4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Battery")
            .accessibilityValue(value(of: battery))
            .accessibilityIdentifier("mac-battery")
            if showsState, battery.isCharging {
                Text("Charging").foregroundStyle(Color.supportingText)
            } else if showsState, battery.isOnPower {
                Text("On Power").foregroundStyle(Color.supportingText)
            }
        }
        .font(.footnote.weight(.medium))
        .lineLimit(1)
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

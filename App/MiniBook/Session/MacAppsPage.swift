// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI
import UIKit

/// A Mac's running apps with their icons, above the deck's trackpad. A tap brings one to the front,
/// and holding one hides or quits it. Its battery and a way to put it to sleep are above them. All of
/// that is asked for over SSH; without it the page says how to turn Remote Login on. The keys below
/// work either way, on the app in front.
struct MacAppsPage: View {
    let session: SessionModel
    /// The same whatever the page shows, so that the keys and the trackpad below stay put. Zero in a
    /// deck with room for only the keys.
    let cardsHeight: CGFloat
    private var settings = LaptopKeyboardSettings()
    @State private var presses = 0
    @State private var images = AppIconImages()

    private static let spacing = CGFloat(WorkspaceMapLayout.rowSpacing)

    init(session: SessionModel, cardsHeight: CGFloat) {
        self.session = session
        self.cardsHeight = cardsHeight
    }

    var body: some View {
        VStack(spacing: Self.spacing) {
            if cardsHeight > 0 {
                Group {
                    if let state = session.macDesk.state {
                        apps(state)
                    } else {
                        withoutSSH
                    }
                }
                .frame(height: cardsHeight)
                .background(Color(uiColor: .tertiarySystemBackground), in: .rect(cornerRadius: 12))
            }
            actions
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        // The tiles cannot grow with the text.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .sensoryFeedback(.impact(weight: .light), trigger: presses) { _, _ in settings.haptics }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-apps")
        .onAppear { session.macDesk.beginWatching() }
        .onDisappear { session.macDesk.endWatching() }
    }

    // MARK: Apps

    private func apps(_ state: MacState) -> some View {
        VStack(spacing: 0) {
            MacStatusLine(session: session, battery: state.battery)
                .frame(height: WorkspaceMapLayout.headerHeight)
                .padding(.horizontal, 10)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 66, maximum: 90), spacing: 4)], spacing: 4) {
                    ForEach(state.apps) { app in
                        tile(app, isFront: app.id == state.frontApp)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func tile(_ app: MacState.App, isFront: Bool) -> some View {
        Button { act { session.switchToApp(app.id) } } label: {
            VStack(spacing: 3) {
                icon(of: app)
                    .frame(width: 40, height: 40)
                    .opacity(app.isHidden ? 0.45 : 1)
                Text(verbatim: app.name)
                    .font(.caption2.weight(isFront ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                // As under the Dock's icons, for the one with the menu bar.
                Circle()
                    .fill(isFront ? Color.primary : .clear)
                    .frame(width: 4, height: 4)
            }
            .padding(.top, 6)
            .padding(.bottom, 3)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity)
            .background(isFront ? Color.prominentFill.opacity(0.3) : .clear, in: .rect(cornerRadius: 10))
            .contentShape(.rect(cornerRadius: 10))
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
        .accessibilityActions {
            if !app.isHidden { Button("Hide") { session.hideApp(app.id) } }
            if app.canQuit { Button("Quit") { session.quitApp(app.id) } }
        }
        .accessibilityIdentifier("app-\(app.id)")
    }

    @ViewBuilder private func icon(of app: MacState.App) -> some View {
        if let image = images.image(for: app.id, data: session.macDesk.icons[app.id]) {
            Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
        } else {
            // Until the Mac has sent it.
            RoundedRectangle(cornerRadius: 9)
                .fill(Color(uiColor: .systemGray4))
                .padding(3)
                .overlay {
                    Text(verbatim: String(app.name.prefix(1)))
                        .font(.system(.headline, design: .rounded).weight(.semibold))
                        .foregroundStyle(.secondary)
                }
        }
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
                    .tint(Color.prominentFill)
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

    private var actions: some View {
        HStack(spacing: Self.spacing) {
            action(.appSwitcher, title: "Switch", icon: "command")
            action(.hide, title: "Hide", icon: "eye.slash")
            action(.quit, title: "Quit", icon: "xmark")
            action(.spotlight, title: "Spotlight", icon: "magnifyingglass")
            action(.missionControl, title: "Mission Control", icon: "rectangle.3.group")
        }
        .buttonStyle(KeyCapButtonStyle())
        .frame(height: WorkspaceMapLayout.actionsHeight)
    }

    private func action(_ shortcut: MacShortcut, title: LocalizedStringKey, icon: String) -> some View {
        Button { act { session.perform(shortcut) } } label: {
            // Beside the picture there is only room for the icon.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                    Text(title).font(.footnote.weight(.medium)).lineLimit(1).fixedSize()
                }
                Image(systemName: icon)
            }
            .font(.system(size: 15, weight: .medium))
            .padding(.horizontal, 4)
        }
        .disabled(!session.canPerform(shortcut))
        .accessibilityLabel(shortcut.shortcut.title)
        .accessibilityShowsLargeContentViewer { Label(shortcut.shortcut.title, systemImage: icon) }
        .accessibilityIdentifier("mac-apps-\(shortcut)")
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
    @State private var isConfirmingSleep = false

    var body: some View {
        HStack(spacing: 8) {
            if let battery {
                Label {
                    Text(Double(battery.percent) / 100, format: .percent)
                        .monospacedDigit()
                } icon: {
                    Image(systemName: symbol(for: battery))
                }
                .labelIconToTitleSpacing(4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Battery")
                .accessibilityValue(value(of: battery))
                .accessibilityIdentifier("mac-battery")
                if battery.isCharging {
                    Text("Charging").foregroundStyle(Color.supportingText)
                } else if battery.isOnPower {
                    Text("On Power").foregroundStyle(Color.supportingText)
                }
            }
            Spacer(minLength: 0)
            Button("Sleep", systemImage: "moon.zzz") { isConfirmingSleep = true }
                .labelStyle(.titleAndIcon)
                .font(.footnote.weight(.medium))
                .tint(.primary)
                .buttonStyle(StripButtonStyle())
                .frame(minHeight: 30)
                .contentShape(.rect)
                .disabled(!session.canSleepMac)
                .accessibilityIdentifier("mac-sleep")
                // On iPad, beside the button that asked.
                .confirmationDialog("Put “\(session.title)” to Sleep?", isPresented: $isConfirmingSleep, titleVisibility: .visible) {
                    Button("Sleep") { session.sleepMac() }
                        .accessibilityIdentifier("mac-sleep-confirm")
                } message: {
                    Text("Its screen goes dark and the session ends. Waking it takes a key press or a click on the Mac itself.")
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
@MainActor private final class AppIconImages {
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

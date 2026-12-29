// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI
import UIKit

/// How to control this computer from this device: only what the session offers now, in the words of the
/// desktop it shows. In the demo each gesture can be tried straight away, and nothing done so far is lost.
struct GestureGuide: View {
    let session: SessionModel
    /// The topic that is open, by its title's key.
    @State private var openTopic: String?
    @Environment(\.dynamicTypeSize) private var textSize

    private var isMac: Bool { session.commandContext.desktop == .mac }
    private var isOmarchy: Bool { session.showsWorkspaceStrip }
    private var isDocked: Bool { session.uiState.isDeckDocked }

    var body: some View {
        NavigationStack {
            List {
                if session.computer.isDemo { practice }
                if session.acceptsInput { trackpad }
                desktop
                if session.acceptsInput { typing }
            }
            .navigationTitle("Controls and Gestures")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { session.setPresentedTool(nil) }
                        .accessibilityIdentifier("close-guide")
                }
            }
        }
        .onAppear { if openTopic == nil { openTopic = session.acceptsInput ? "Move and Click" : nil } }
    }

    private var practice: some View {
        Section("Practice") {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "checklist").font(.headline).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.demoProgress ?? String(localized: "Four things to try, in any order."))
                        .font(.headline)
                    Text("Open a gesture to see how it works, then try it. The demo stays as you left it.")
                        .font(.subheadline)
                        .foregroundStyle(Color.supportingText)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("practice-progress")
        }
    }

    private var trackpad: some View {
        Section("Trackpad") {
            topic("hand.draw", "Move and Click", "Slide one finger to move the pointer. Tap to click.", .fingers(1, .tap), tryOn: .trackpad)
            topic("arrow.up.and.down", "Scroll", "Slide two fingers up, down or sideways.", .fingers(2, .vertical), tryOn: .trackpad)
            topic("contextualmenu.and.cursorarrow", "Right-Click", "Tap with two fingers at the same time.", .fingers(2, .tap), tryOn: .trackpad)
            topic("hand.point.up.left", "Drag and Drop", "Touch and hold until you feel a tap, then slide your finger. Lift to drop.", .fingers(1, .drag), tryOn: .trackpad)
            if isOmarchy {
                topic("rectangle.split.3x1", "Change Workspace", "Swipe right with three fingers for the next workspace, or left for the previous one. Swipe down for the Omarchy menu, or up for the console where your version has it.", .fingers(3, .horizontal))
            } else if isMac {
                topic("rectangle.3.group", "Spaces and Windows", "Swipe left or right with three fingers to change Space. Swipe up for Mission Control, or down for the windows of the app you’re in.", .fingers(3, .horizontal))
            }
            if session.glidesPointer {
                topic("wind", "Glide", "Flick the pointer and it goes on by itself. Touch the trackpad to stop it.", .fingers(1, .horizontal), tryOn: .trackpad)
            }
            if session.zoomsWithTrackpad {
                topic("plus.magnifyingglass", "Zoom at the Pointer", "Pinch on the trackpad to zoom the desktop at the pointer.", .fingers(2, .pinch))
            }
            if session.uiState.isSidePanelResizable {
                topic("arrow.left.and.right", "Resize the Trackpad", "Drag the handle at the edge beside the desktop. Double-tap it for the usual width.", .fingers(1, .horizontal))
            }
        }
    }

    private var desktop: some View {
        Section("Desktop") {
            if session.externalDisplayMode == .externalOnly {
                topic("display", "External Display", "Choose Mirror This Device to see the desktop on this screen too.")
            } else if session.acceptsInput {
                topic("magnifyingglass", "Zoom", "Pinch the desktop. Where the toolbar has a magnifying glass, tap it to see the whole desktop and tap again for the zoom you had, or press and slide to zoom at the pointer. The zoom choices are in More too.", .fingers(2, .pinch), tryOn: .desktop)
                topic("hand.tap", "Touch Mode", "With the hand, your finger on the desktop clicks where it lands. With the pointer, the whole desktop works as a trackpad. Tap the button to change it. Where the toolbar has no room for it, look in More.")
            } else {
                topic("magnifyingglass", "Zoom", "Pinch the desktop to zoom. The choice that fits the whole desktop is in More.", .fingers(2, .pinch))
            }
            if session.acceptsInput, isOmarchy {
                topic("number.square", "Workspaces in the Toolbar", "Tap the workspace in the toolbar to see them all. Or press it, slide along to another and lift.", .fingers(1, .drag))
            } else if session.acceptsInput, isMac {
                topic("macwindow", "Switch Apps", session.desktopPage == nil
                    ? "Press the apps button in the toolbar and slide to hold ⌘Tab, then lift on the app you want. Tap it to go to the last app."
                    : "Tap the apps button in the toolbar to see the Mac’s apps. Or press it, slide to hold ⌘Tab and lift on the app you want.", .fingers(1, .drag))
            }
            if !isDocked {
                let inColumn = session.uiState.toolbarOccupiesColumn
                topic(inColumn ? "arrow.up.and.down.and.arrow.left.and.right" : "arrow.right.and.line.vertical.and.arrow.left", "Move the Toolbar", inColumn
                    ? "The toolbar stays open in this column. Drag it to another edge to collapse it there. With the panel hidden, you can also tap the four arrows to choose an edge."
                    : "Drag the arrows to another edge. Tap the inward arrows to collapse the toolbar, or the outward arrows to reopen it.")
            }
            if session.acceptsInput {
                // Held at the largest text sizes, a key shows its name.
                topic("slider.horizontal.3", "Edit the Toolbar", textSize.isAccessibilitySize
                    ? "In More, choose Edit Toolbar to add keys, record shortcuts and choose what stays when the toolbar collapses."
                    : "Touch and hold a toolbar key, or choose Edit Toolbar in More. Add keys, record shortcuts and choose what stays when the toolbar collapses.")
            }
        }
    }

    private var keyboardHelp: LocalizedStringResource {
        if isDocked { return "Use the switch at the end of the toolbar to choose the Mac keyboard or a larger trackpad." }
        if UIDevice.current.userInterfaceIdiom == .phone && SharedKeyLayout.isCompact(width: session.uiState.viewport.viewSize.width) {
            return "Tap Keyboard or Trackpad, or press and slide between them. Use the direction key for arrows. Look for Shortcuts when shown, or choose All Keyboard Shortcuts in More. The down arrow hides the panel."
        }
        return "Tap the keyboard or the trackpad at the end of the toolbar, or press and slide across them. Swipe along the row above the keyboard for more keys. The arrow pointing down hides the panel."
    }

    private var typing: some View {
        Section("Typing") {
            topic("keyboard", isDocked ? "Mac Keyboard" : "Keyboard and Trackpad", keyboardHelp, tryOn: .keyboard)
            topic(session.callsCommandSuper ? "keyboard" : "command", "Send a Shortcut", session.callsCommandSuper
                ? "Tap Super, then Return to open a terminal. Or hold Super while you press Return."
                : "Tap ⌘, then C to copy. Or hold ⌘ while you press C.", .keys(session.callsCommandSuper ? ["Super", "↩"] : ["⌘", "C"]), tryOn: .keyboard)
            topic("lock", "Lock a Modifier", "Tap a modifier once for the next key or click. Tap it twice to lock it, and again to release it. A dot marks one for the next key, and a lock one that stays.", tryOn: .keyboard)
            if isOmarchy {
                topic("macwindow.on.rectangle", "Windows and Workspaces", "On the Workspaces page, tap a window to go to it, or drag it to another workspace. Hold a workspace to list its windows, and tap the arrow beside one to move it.")
            }
            topic("square.and.pencil", "Compose Text", "Choose Compose Text in More. Type or dictate on this device, then tap Send to type the finished text on the computer.")
            if !session.computer.isDemo {
                topic("list.clipboard", "Paste", "Tap the clipboard to paste from this device. To paste what you copied on the computer, use the computer’s own shortcut. Passwords have their own choice in More, apart from Paste.")
            }
        }
    }

    private enum PracticeSurface { case desktop, trackpad, keyboard }

    private func topic(
        _ symbol: String, _ title: LocalizedStringResource, _ detail: LocalizedStringResource,
        _ figure: GestureFigure.Content? = nil, tryOn panel: PracticeSurface? = nil
    ) -> some View {
        let id = title.key
        return DisclosureGroup(isExpanded: Binding { openTopic == id } set: { opens in
            withAnimation(.easeOut(duration: 0.18)) { openTopic = opens ? id : nil }
        }) {
            VStack(alignment: .leading, spacing: 12) {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(Color.supportingText)
                    .fixedSize(horizontal: false, vertical: true)
                if let figure {
                    GestureFigure(content: figure, accent: session.accent)
                }
                if session.computer.isDemo, let panel {
                    Button("Try in Demo") { tryInDemo(on: panel) }
                        .buttonStyle(.bordered)
                        // The row's tint is for its chevron.
                        .tint(.primary)
                        .controlSize(.large)
                        .accessibilityIdentifier("try-in-demo")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
            .listRowSeparator(.hidden, edges: .top)
        } label: {
            Label {
                Text(title).font(.headline).foregroundStyle(Color.primary)
            } icon: {
                Image(systemName: symbol).foregroundStyle(Color.primary)
            }
            .frame(minHeight: 32)
        }
        .tint(.secondary)
    }

    /// Back to the demo as it was, with the panel that takes the gesture.
    private func tryInDemo(on panel: PracticeSurface) {
        session.setPresentedTool(nil)
        switch panel {
        case .keyboard: session.setDeckPage(.keyboard)
        case .trackpad: session.setInputPanel(.trackpad)
        case .desktop: break
        }
    }
}

/// A small picture of a gesture: the fingers and where they go, or the keys in order. It moves twice and
/// then rests, and with Reduce Motion it doesn't move.
private struct GestureFigure: View {
    enum Motion { case tap, vertical, horizontal, drag, pinch }

    enum Content {
        case fingers(Int, Motion)
        case keys([String])
    }

    let content: Content
    let accent: SessionAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.launchOptions) private var launchOptions
    @State private var plays = 0

    private struct Pose {
        /// How far along the way, from -1 to 1.
        var travel = 0.0
        var press = 1.0
    }

    var body: some View {
        Group {
            switch content {
            case .fingers(let count, let motion): fingers(count, motion)
            case .keys(let names): keys(names)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 88)
        .background(Color(uiColor: .tertiarySystemFill), in: .rect(cornerRadius: 12))
        // The words beside it say the same.
        .accessibilityHidden(true)
        .onAppear { if !reduceMotion, !launchOptions.isUITestMode { plays += 1 } }
    }

    private func fingers(_ count: Int, _ motion: Motion) -> some View {
        KeyframeAnimator(initialValue: Pose(), trigger: plays) { pose in
            ZStack {
                path(motion)
                HStack(spacing: motion == .pinch ? 16 + 28 * (pose.travel + 1) / 2 : 10) {
                    ForEach(0..<count, id: \.self) { _ in
                        Circle()
                            .fill(accent.tile)
                            .strokeBorder(accent.glyph, lineWidth: 1.5)
                            .frame(width: 24, height: 24)
                            .scaleEffect(pose.press)
                    }
                }
                .offset(
                    x: motion == .horizontal || motion == .drag ? 52 * pose.travel : 0,
                    y: motion == .vertical ? 24 * pose.travel : 0
                )
            }
        } keyframes: { _ in
            KeyframeTrack(\.travel) {
                slide(motion)
                slide(motion)
                CubicKeyframe(0, duration: 0.3)
            }
            KeyframeTrack(\.press) {
                touch(motion)
                touch(motion)
            }
        }
    }

    @KeyframeTrackContentBuilder<Double>
    private func slide(_ motion: Motion) -> some KeyframeTrackContent<Double> {
        let far = motion == .tap ? 0.0 : 1
        LinearKeyframe(-far, duration: 0.3)
        LinearKeyframe(-far, duration: motion == .drag ? 0.5 : 0.1)
        CubicKeyframe(far, duration: 0.7)
        LinearKeyframe(far, duration: 0.3)
    }

    @KeyframeTrackContentBuilder<Double>
    private func touch(_ motion: Motion) -> some KeyframeTrackContent<Double> {
        LinearKeyframe(1, duration: 0.3)
        CubicKeyframe(0.75, duration: 0.15)
        LinearKeyframe(motion == .tap ? 1 : 0.85, duration: 0.65)
        LinearKeyframe(1, duration: 0.3)
    }

    @ViewBuilder
    private func path(_ motion: Motion) -> some View {
        let arrow: String? = switch motion {
        case .tap: nil
        case .vertical: "arrow.up.and.down"
        case .horizontal: "arrow.left.and.right"
        case .drag: "arrow.right"
        case .pinch: nil
        }
        if let arrow {
            Image(systemName: arrow)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.tertiary)
                .offset(x: motion == .vertical ? 60 : 0, y: motion == .vertical ? 0 : 30)
        }
    }

    private func keys(_ names: [String]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                if index > 0 {
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                Text(verbatim: name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(accent.glyph)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 44, minHeight: 44)
                    .background(accent.tile, in: .rect(cornerRadius: 8))
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

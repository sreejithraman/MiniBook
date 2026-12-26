// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import SwiftUI

/// The same symbols and actions as the controls on this device, including the laptop layout.
struct GestureGuide: View {
    let session: SessionModel
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        NavigationStack {
            List {
                if session.acceptsInput {
                    Section("Trackpad") {
                        instruction("hand.draw", "Move and Click", "Slide one finger to move the pointer. Tap to click, or tap with two fingers to right-click.")
                        if session.glidesPointer {
                            instruction("wind", "Glide", "Flick the pointer and it goes on by itself. Touch the trackpad to stop it.")
                        }
                        instruction("arrow.up.and.down", "Scroll", "Slide two fingers up, down or sideways.")
                        if session.zoomsWithTrackpad {
                            instruction("plus.magnifyingglass", "Zoom", "Pinch to zoom the desktop at the pointer.")
                        }
                        instruction("hand.point.up.left", "Drag", "Touch and hold until you feel a tap, then slide your finger. Lift to drop.")
                        if session.uiState.isSidePanelResizable {
                            instruction("arrow.left.and.right", "Change Its Width", "Drag the handle at the edge beside the desktop. Double-tap it for the usual width.")
                        }
                    }
                }
                Section("Desktop") {
                    if session.externalDisplayMode == .externalOnly {
                        instruction("display", "External Display", "Choose Mirror This Device to see the desktop on this screen too.")
                    } else if session.acceptsInput {
                        instruction("plus.magnifyingglass", "Zoom", "Pinch the desktop, or press and slide the magnifying glass on the toolbar to zoom at the pointer. Tap it to see the whole desktop. Where the toolbar has no room for it, choose View in More.")
                        instruction("hand.tap", "Touch Mode", "Tap the hand to use the desktop as a trackpad. Tap the pointer to switch back to direct touch. Where the toolbar has no room for them, choose Touch Mode in More.")
                    } else {
                        instruction("plus.magnifyingglass", "Zoom", "Pinch the desktop to zoom. Choose Scale to Fit to see the whole desktop.")
                    }
                    if !session.uiState.isDeckDocked {
                        let inColumn = session.uiState.toolbarOccupiesColumn
                        let arrows = inColumn ? "arrow.up.and.down.and.arrow.left.and.right" : "arrow.right.and.line.vertical.and.arrow.left"
                        instruction(arrows, "Move the Toolbar", inColumn
                            ? "The toolbar stays open in this column. Drag it to another edge to collapse it there. With the panel hidden, you can also tap the four arrows to choose an edge."
                            : "Drag the arrows to another edge. Tap the inward arrows to collapse the toolbar or the outward arrows to reopen it. With Scale to Fit, the desktop can use the space behind the collapsed toolbar.")
                    }
                    if session.acceptsInput {
                        // Held at the largest text sizes, a key shows its name.
                        instruction("slider.horizontal.3", "Edit the Toolbar", textSize.isAccessibilitySize
                            ? "In More, choose Edit Toolbar to add keys, record shortcuts and choose what stays when the toolbar collapses."
                            : "Touch and hold a toolbar key or choose Edit Toolbar in More. Add keys, record shortcuts and choose what stays when the toolbar collapses.")
                    }
                    if session.acceptsInput, session.showsWorkspaceStrip {
                        instruction("number.square", "Change Workspace", "Press the workspace in the toolbar, slide along to another and lift. Tap it to see them all.")
                    } else if session.acceptsInput, session.commandContext.desktop == .mac {
                        if session.desktopPage == nil {
                            instruction("macwindow", "Switch Apps", "Press the apps button in the toolbar and slide to hold ⌘Tab, then lift on the app you want. Tap it to go to the last app.")
                        } else {
                            instruction("macwindow", "Switch Apps", "Press the apps button in the toolbar and slide to hold ⌘Tab, then lift on the app you want. Tap it to see the Mac’s apps.")
                        }
                    }
                }
                if session.acceptsInput {
                    Section("Typing") {
                        if session.uiState.isDeckDocked {
                            instruction("keyboard", "Mac Keyboard", "Use the switch at the end of the toolbar to choose the Mac keyboard or a larger trackpad.")
                        } else {
                            instruction("keyboard", "Keyboard and Trackpad", "Tap a panel in the toolbar, or press and slide across them. Swipe along the row above the keyboard for more keys. Tap the trackpad there to put one in the keyboard’s place, and tap again for the keyboard. Or hold it, slide to a panel and let go. Tap the keyboard with a down arrow to hide the panel.")
                        }
                        if session.showsWorkspaceStrip {
                            instruction("rectangle.split.3x1", "Workspaces", "Tap a window to go to it, or drag it to another workspace. Hold a workspace to list its windows, and tap the arrow beside one to move it to any workspace. Slide up from the trackpad to use the whole panel as one.")
                        }
                        instruction(session.callsCommandSuper ? "keyboard" : "command", "Modifier Keys", "Hold one while you tap other keys. Or tap it once for the next key, twice to lock, and again to release.")
                        instruction("square.and.pencil", "Compose Text", "Type or dictate on this device, then tap Send to type the finished text on the computer.")
                        if !session.computer.isDemo {
                            instruction("list.clipboard", "Paste", "Tap the clipboard in the toolbar to paste from this device, or to enter the computer’s password or another one. As you type, tap the clipboard above the keyboard; passwords are in More beside it. Tap ⌘V below the trackpad to paste from the computer’s clipboard.")
                        }
                    }
                }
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
    }

    private func instruction(_ symbol: String, _ title: LocalizedStringResource, _ detail: LocalizedStringResource) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Color.supportingText)
            }
            .padding(.vertical, 4)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.tint)
        }
        .accessibilityElement(children: .combine)
    }
}

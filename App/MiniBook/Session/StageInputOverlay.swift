// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI

/// What the input controls show over the desktop for a moment: the four arrows or the next keys for a modifier,
/// where a zoomed picture is, and that something is being dragged. In the stage's own coordinates.
struct StageInputOverlay: View {
    let session: SessionModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let suggestions = session.modifierSuggestions
        let hasPad = session.uiState.isArrowPadShown
        ZStack {
            DragMark(session: session)
            ViewportOverview(session: session).id(ObjectIdentifier(session))
            if hasPad || !suggestions.isEmpty {
                AboveControls(session: session) {
                    if hasPad { ArrowPad(session: session) } else { SuggestionBar(session: session, suggestions: suggestions) }
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hasPad)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: suggestions)
        .environment(\.sessionAccent, session.accent)
    }
}

/// Just above whatever the picture makes room for at the bottom. Apart, as it follows every step of a pan.
private struct AboveControls<Content: View>: View {
    let session: SessionModel
    @ViewBuilder var content: Content

    var body: some View {
        let viewport = session.uiState.viewport, room = viewport.availableRect
        content
            .padding(.horizontal, 10)
            .frame(width: room.width, height: room.height, alignment: .bottom)
            .padding(.bottom, 6)
            .position(x: room.midX, y: room.minY + room.height / 2 - 3)
            .environment(\.layoutDirection, .leftToRight)
    }
}

/// The next keys for the modifiers that are on.
private struct SuggestionBar: View {
    let session: SessionModel
    let suggestions: [ModifierSuggestion]
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row
            ScrollView(.horizontal) { row }.scrollIndicators(.hidden)
        }
        .modifier(FloatingPanel())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggested Shortcuts")
        .accessibilityIdentifier("modifier-suggestions")
    }

    private var row: some View {
        HStack(spacing: 2) {
            ForEach(suggestions) { suggestion in
                Button { session.perform(suggestion) } label: {
                    VStack(spacing: 3) {
                        Text(verbatim: suggestion.keyLabel).font(.system(.body, design: .rounded).weight(.semibold)).foregroundStyle(accent.glyph)
                        Text(suggestion.title).font(.caption).foregroundStyle(.white)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .frame(minWidth: 50, minHeight: 50)
                    .contentShape(.rect(cornerRadius: 14))
                }
                .buttonStyle(SuggestionStyle())
                .accessibilityLabel(suggestion.title)
                .accessibilityIdentifier("suggestion-\(suggestion.id)")
            }
        }
        .padding(5)
    }
}

private struct SuggestionStyle: ButtonStyle {
    @Environment(\.sessionAccent) private var accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? accent.tile : .clear, in: .rect(cornerRadius: 14))
    }
}

/// A small map of the desktop with the part in sight, while a zoom or a pan goes on and a moment after.
private struct ViewportOverview: View {
    let session: SessionModel
    @State private var isShown = false
    @State private var picture = OverviewPicture()
    @State private var isLeading = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sessionAccent) private var accent

    private struct Place: Equatable {
        var origin: ViewPoint
        var scale: Double
    }

    private struct Subject: Equatable {
        var display: DisplayID?
        var isShown: Bool
    }

    var body: some View {
        let viewport = session.uiState.viewport
        let size = viewport.contentSize
        ZStack {
            if isShown, viewport.isPannable, size.width > 0, size.height > 0 {
                let scale = min(132 / Double(size.width), 100 / Double(size.height))
                let map = CGSize(width: Double(size.width) * scale, height: Double(size.height) * scale)
                let room = viewport.availableRect, frame = viewport.contentFrame
                let seen = CGRect(x: max(0, room.minX - frame.minX), y: max(0, room.minY - frame.minY),
                                  width: min(room.width, frame.width), height: min(room.height, frame.height))
                    .applying(CGAffineTransform(scaleX: scale / viewport.scale, y: scale / viewport.scale))
                    .intersection(CGRect(origin: .zero, size: map))
                ZStack(alignment: .topLeading) {
                    if let image = picture.image(of: session.selectedDisplay?.id) { Image(decorative: image, scale: 1).resizable() } else { Color(white: 0.2) }
                    Color.black.opacity(0.35)
                    Rectangle().fill(.white.opacity(0.16)).strokeBorder(accent.glyph, lineWidth: 1.5)
                        .frame(width: max(8, seen.width), height: max(8, seen.height))
                        .offset(x: seen.minX, y: seen.minY)
                }
                .frame(width: map.width, height: map.height)
                .clipShape(.rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.5), lineWidth: 0.5) }
                .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                .position(x: isLeading ? room.minX + 12 + map.width / 2 : room.maxX - 12 - map.width / 2, y: room.minY + 12 + map.height / 2)
                .transition(.opacity)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: Place(origin: viewport.origin, scale: viewport.scale)) {
            guard viewport.isPannable, session.externalDisplayMode != .externalOnly else { isShown = false; return }
            guard !isShown else { return }
            // Clear of the pointer, and it stays on that side until it has gone.
            isLeading = viewport.viewPoint(for: session.uiState.pointer).x > viewport.availableRect.midX
            isShown = true
        }
        // The outline is there at once, and keeps up with the fingers while the picture is made.
        .task(id: Subject(display: session.selectedDisplay?.id, isShown: isShown)) {
            guard isShown else { return picture.clear() }
            let renderer = session.renderer
            await picture.load(session.selectedDisplay?.id, shown: { session.selectedDisplay?.id }) { renderer.snapshot(maximumPixelDimension: 400) }
        }
        .task(id: Place(origin: viewport.origin, scale: viewport.scale)) {
            try? await Task.sleep(for: .milliseconds(1100))
            if !Task.isCancelled { isShown = false }
        }
    }
}

/// Around the pointer while it carries something, for a device that cannot tap back.
private struct DragMark: View {
    let session: SessionModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        ZStack {
            if session.uiState.isDragging, session.uiState.pointerDisplay == nil, session.externalDisplayMode != .externalOnly {
                let at = session.uiState.viewport.viewPoint(for: session.uiState.pointer)
                Circle().strokeBorder(accent.solid, lineWidth: 2)
                    .background(accent.solid.opacity(0.18), in: .circle)
                    .overlay { Circle().strokeBorder(.white.opacity(0.8), lineWidth: 0.5) }
                    .frame(width: 30, height: 30)
                    .position(x: at.x, y: at.y)
                    .transition(.opacity)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: session.uiState.isDragging)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

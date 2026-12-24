// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopInteraction
import SwiftUI
import TipKit

/// Zoom on a toolbar. Press and slide to zoom around the pointer, with ``ZoomTrack`` over the
/// toolbar meanwhile. A tap goes to the whole desktop and back to the last zoom.
struct ZoomControl: View {
    let session: SessionModel
    /// The toolbar's, along which the finger slides.
    let space: NamedCoordinateSpace
    let length: CGFloat
    var vertical = false
    @Binding var slider: ZoomSlider?
    @Binding var isPressed: Bool
    /// The side of the tip its arrow is on: the toolbar's side, seen from the tip. `nil` in the laptop
    /// row, which has no tip.
    var tipArrowEdge: Edge?

    @State private var detents = 0

    private static let margin: CGFloat = 24

    var body: some View {
        ZoomGlyph(session: session)
            .opacity(isEnabled ? (isPressed ? 0.6 : 1) : 0.35)
            .contentShape(.rect)
            .pressAndSlide(PressAndSlide(space: space, isPressed: $isPressed, onChange: follow))
            .disabled(!isEnabled)
            .allowsHitTesting(isEnabled)
            .sensoryFeedback(.selection, trigger: detents)
            .overlay(alignment: tipAlignment) {
                if let tipArrowEdge {
                    // Across the screen the control is near the edge, too near for a tip with its
                    // arrow in the middle.
                    TipView(ZoomTip(), arrowEdge: isAcross ? nil : tipArrowEdge)
                        .frame(width: 230)
                        .fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.top) { $0.height + 4 }
                        .alignmentGuide(.bottom) { _ in -4 }
                        .alignmentGuide(HorizontalAlignment.leading) { [isAcross] in isAcross ? 0 : $0.width + 4 }
                        .alignmentGuide(HorizontalAlignment.trailing) { _ in -4 }
                }
            }
            .onDisappear {
                isPressed = false
                slider = nil
            }
    }

    private var isEnabled: Bool { session.externalDisplayMode != .externalOnly }

    private var isAcross: Bool { tipArrowEdge == .top || tipArrowEdge == .bottom }

    private var tipAlignment: Alignment {
        switch tipArrowEdge {
        case .leading: .trailing
        case .trailing: .leading
        case .top: .bottomLeading
        case .bottom, nil: .topLeading
        }
    }

    private func follow(_ phase: PressAndSlide.Phase, _ location: CGPoint) {
        let position = vertical ? location.y : location.x
        switch phase {
        case .tapped:
            session.toggleZoom()
            ZoomTip.hasTapped = true
        case .opened:
            let (near, far) = (Self.margin, length - Self.margin)
            // In the laptop row, leave room for the value before the track.
            let leading = tipArrowEdge == nil ? max(near, min(128, position - 32)) : near
            slider = ZoomSlider(pressedAt: position, fraction: session.zoomFraction,
                                fitEnd: vertical ? far : leading, limitEnd: vertical ? near : far)
            ZoomTip().invalidate(reason: .actionPerformed)
        case .moved:
            guard let slider else { return }
            if session.slideZoom(to: slider.fraction(at: position)) { detents += 1 }
        case .lifted:
            session.finishSlidingZoom()
            slider = nil
        case .cancelled:
            slider = nil
        }
    }
}

/// Apart from the control, so that a zoom redraws only this.
private struct ZoomGlyph: View {
    let session: SessionModel

    var body: some View {
        let isFitted = session.uiState.zoomMode == .fit
        ControlStripGlyph(systemImage: "plus.magnifyingglass")
            .offset(y: isFitted ? 0 : -5)
            .overlay(alignment: .bottom) {
                if !isFitted {
                    Text(session.zoomPercent)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.bottom, 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Zoom")
            .accessibilityValue(session.zoomTitle)
            .accessibilityHint("Press and slide to zoom at the pointer. Double-tap to see the whole desktop or go back to the last zoom.")
            .accessibilityAdjustableAction { direction in
                session.zoomFromTrackpad(to: session.uiState.viewport.scale * (direction == .increment ? 1.25 : 0.8))
            }
            .accessibilityAction { session.toggleZoom() }
            .accessibilityAction(named: "Scale to Fit") { session.setScaleToFit(true) }
            .accessibilityAction(named: "Actual Size") { session.setZoomMode(.actualSize) }
            .accessibilityShowsLargeContentViewer { Label("Zoom", systemImage: "plus.magnifyingglass") }
            .accessibilityIdentifier("zoom")
    }
}

/// The slider over the whole toolbar while a finger is on the zoom control. Takes no touches: the
/// control follows the finger that opened it.
struct ZoomTrack: View {
    let session: SessionModel
    let slider: ZoomSlider
    var vertical = false
    /// The side of the toolbar the value is on, clear of the finger. `nil`: on the toolbar's own
    /// leading end, where nothing may be drawn beyond it.
    var valueEdge: Edge?
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        GeometryReader { proxy in
            let across = (vertical ? proxy.size.width : proxy.size.height) / 2
            let thumb = slider.position(of: session.zoomFraction)
            let (fit, limit) = (slider.position(of: 0), slider.position(of: 1))
            ZStack(alignment: .topLeading) {
                line(from: fit, to: limit, across: across).fill(.white.opacity(0.28))
                line(from: fit, to: thumb, across: across).fill(accent.solid)
                if let actual = session.uiState.viewport.actualSizeFraction {
                    Capsule().fill(.white.opacity(0.7))
                        .frame(width: vertical ? 16 : 2, height: vertical ? 2 : 16)
                        .position(point(slider.position(of: actual), across))
                }
                Circle().fill(.white)
                    .frame(width: 26, height: 26)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .position(point(thumb, across))
                if let valueEdge {
                    value(in: proxy.size, edge: valueEdge, at: thumb)
                }
            }
        }
        .background(Color(white: 0.17), in: .capsule)
        .overlay(alignment: .leading) {
            if valueEdge == nil {
                Text(session.zoomTitle)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: max(0, slider.position(of: 0) - 36), alignment: .leading)
                    .padding(.leading, 16)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func point(_ along: Double, _ across: Double) -> CGPoint {
        vertical ? CGPoint(x: across, y: along) : CGPoint(x: along, y: across)
    }

    private func line(from start: Double, to end: Double, across: Double) -> Path {
        let (low, length) = (min(start, end), abs(end - start))
        let rect = vertical
            ? CGRect(x: across - 2, y: low, width: 4, height: length) : CGRect(x: low, y: across - 2, width: length, height: 4)
        return Path(roundedRect: rect, cornerRadius: 2)
    }

    private func value(in size: CGSize, edge: Edge, at thumb: Double) -> some View {
        let distance: CGFloat = 30
        let along = min(max(thumb, 44), (vertical ? size.height : size.width) - 44)
        let position = switch edge {
        case .top: CGPoint(x: along, y: -distance)
        case .bottom: CGPoint(x: along, y: size.height + distance)
        case .leading: CGPoint(x: -80, y: along)
        case .trailing: CGPoint(x: size.width + 80, y: along)
        }
        return Text(session.zoomTitle)
            .font(.subheadline.weight(.bold).monospacedDigit())
            .foregroundStyle(.black)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: vertical ? 112 : nil)
            .fixedSize(horizontal: !vertical, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.white, in: .capsule)
            .position(position)
    }
}

private extension SessionModel {
    var zoomPercent: String { uiState.viewport.magnification.formatted(.percent.precision(.fractionLength(0))) }

    var zoomTitle: String {
        switch uiState.zoomMode {
        case .fit: String(localized: "Fit")
        case .actualSize: String(localized: "Actual Size")
        case .free: zoomPercent
        }
    }
}

/// The slider is out of sight until the control is held, so point it out once the control is used.
struct ZoomTip: Tip {
    /// Set by the first tap.
    @Parameter static var hasTapped: Bool = false

    var title: Text { Text("Press and slide to zoom") }
    var message: Text? { Text("Tap to see the whole desktop, and again to go back.") }

    var rules: [Rule] {
        #Rule(Self.$hasTapped) { $0 }
    }
}

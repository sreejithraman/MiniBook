// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import MiniBookKit
import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit

/// Escape, Tab, the direction key, Shift and Paste, between a phone's keyboard and the bar above it.
struct SharedKeyRow: View {
    let session: SessionModel
    static let height = SharedKeyLayout.topMargin + SharedKeyLayout.height

    var body: some View {
        GeometryReader { proxy in
            let layout = SharedKeyLayout(width: proxy.size.width - 2 * SharedKeyLayout.sideMargin)
            ZStack(alignment: .topLeading) {
                SessionKeyCap(session: session, key: .escape, title: String(localized: "esc"), name: String(localized: "Escape"))
                    .placed(at: layout.escape)
                SessionKeyCap(session: session, key: .tab, title: "", name: String(localized: "Tab"), systemImage: "arrow.right.to.line")
                    .placed(at: layout.tab)
                DirectionKey(session: session).placed(at: layout.direction)
                ModifierKeyCap(session: session, modifier: .shift, showsName: true).placed(at: layout.shift)
                if session.offersDevicePaste { SharedPasteKey(session: session).placed(at: layout.paste) }
            }
            .padding(.leading, SharedKeyLayout.sideMargin)
            .padding(.top, SharedKeyLayout.topMargin)
        }
        .frame(height: Self.height)
        .background(Color(uiColor: .secondarySystemBackground), in: .rect(topLeadingRadius: 14, topTrailingRadius: 14))
        .disabled(!session.acceptsInput)
        .environment(\.hasFlatKeys, true)
        .environment(\.sessionAccent, session.accent)
        .environment(\.colorScheme, .dark)
        // The keys and the arrows are where a keyboard has them in every language.
        .environment(\.layoutDirection, .leftToRight)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shared-keys")
    }
}

/// Shift and Paste in the corner of a trackpad, where the keyboard has them. The deck's capture view, which lies over
/// this, reads the touches on Shift; those on Paste are the system control's until they slide. Both keep to the text
/// sizes of ``SharedKeyRow``, since they have the same room: the system's Paste is blank if its symbol does not fit.
struct SharedPadKeys: View {
    let session: SessionModel
    let layout: DeckLayout
    static let space = NamedCoordinateSpace.named("deck-surface")

    var body: some View {
        if let shift = layout.keyFrames.first {
            ModifierKeyCap(session: session, modifier: .shift, pressed: session.uiState.deckPressedKeys.contains(shift.key.id),
                           deckKey: shift.key, showsName: true)
                .placed(at: shift.frame)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }
}

/// ``SessionPasteControl`` as large as the key it is among. SwiftUI's button is never larger than its symbol.
struct SharedPasteKey: View {
    let session: SessionModel

    var body: some View {
        let offeredCount = UIPasteboard.general.changeCount
        // Read for the view to follow it: nothing else here says that there is a new copy.
        let _ = session.clipboard.hasUnsentChange
        SystemPasteKey(session: session, offeredCount: offeredCount)
            .id(offeredCount)
            // Behind it, since the control does nothing with anything over it.
            .background { Color.clear.flatOutline(cornerRadius: KeyTone.cornerRadius + 1).padding(-1) }
            .accessibilityIdentifier("shared-paste")
    }
}

private struct SystemPasteKey: UIViewRepresentable {
    let session: SessionModel
    let offeredCount: Int

    func makeCoordinator() -> Receiver { Receiver(session: session, offeredCount: offeredCount) }

    func makeUIView(context: Context) -> UIPasteControl {
        let configuration = UIPasteControl.Configuration()
        configuration.displayMode = .iconOnly
        configuration.cornerStyle = .fixed
        configuration.cornerRadius = KeyTone.cornerRadius
        configuration.baseForegroundColor = .white
        // The system draws it, without the panel's dark appearance.
        configuration.baseBackgroundColor = .systemGray5.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        let control = UIPasteControl(configuration: configuration)
        control.target = context.coordinator
        return control
    }

    func updateUIView(_ control: UIPasteControl, context: Context) { context.coordinator.session = session }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPasteControl, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: SharedKeyLayout.height, height: SharedKeyLayout.height))
    }

    /// Gets what the system hands over after a press.
    final class Receiver: UIResponder {
        weak var session: SessionModel?
        private let offeredCount: Int

        init(session: SessionModel, offeredCount: Int) {
            (self.session, self.offeredCount) = (session, offeredCount)
            super.init()
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }

        override func paste(itemProviders: [NSItemProvider]) {
            guard let session, session.offersDevicePaste else { return }
            let count = UIPasteboard.general.changeCount
            session.pasteFromDevice(changeCount: count == offeredCount ? count : nil) {
                var strings: [String] = []
                for provider in itemProviders {
                    guard !Task.isCancelled else { return nil }
                    if let string = await provider.text { strings.append(string) }
                }
                return strings.isEmpty ? nil : strings.joined(separator: "\n")
            }
        }
    }
}

private extension NSItemProvider {
    @MainActor var text: String? {
        get async {
            guard canLoadObject(ofClass: NSString.self) else { return nil }
            return await withCheckedContinuation { continuation in
                _ = loadObject(ofClass: NSString.self) { string, _ in continuation.resume(returning: string as? String) }
            }
        }
    }
}

/// Paste on a trackpad. A finger that slides is taken from the control, which then does nothing, and is the
/// trackpad's from where it is.
struct SharedPadPaste: View {
    let session: SessionModel
    let layout: DeckLayout

    var body: some View {
        SharedPasteKey(session: session)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .gesture(PadStroke { samples in
                session.setDeckLayout(layout, showsKeys: true)
                session.pointing { session.handleTouches(samples, on: .deck, hitTested: true) }
            })
    }
}

/// Hands a stroke that began on a control to the trackpad under it.
struct PadStroke: UIGestureRecognizerRepresentable {
    /// A SwiftUI button never lets go of a finger, so a stroke from one goes on beside it.
    var isBesideButton = false
    let send: ([TouchSample]) -> Void

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let recognizer = Recognizer()
        recognizer.isBesideButton = isBesideButton
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        let point = ViewPoint(context.converter.location(in: SharedPadKeys.space))
        func sample(_ phase: TouchSample.Phase, _ point: ViewPoint) -> TouchSample {
            TouchSample(id: recognizer.finger, phase: phase, location: point, timestamp: recognizer.time)
        }
        switch recognizer.state {
        case .began:
            let start = ViewPoint(x: point.x - recognizer.travel.width, y: point.y - recognizer.travel.height)
            send([sample(.began, start)])
            send([sample(.moved, point)])
        case .changed: send([sample(.moved, point)])
        case .ended: send([sample(.ended, point)])
        case .cancelled: send([sample(.cancelled, point)])
        default: break
        }
    }

    final class Recognizer: UIGestureRecognizer {
        /// Apart from the capture view's own fingers, which count up from 1.
        private(set) var finger = 1_000_000
        var isBesideButton = false
        private(set) var time: TimeInterval = 0
        private(set) var travel = CGSize.zero
        private var touch: UITouch?
        private var start = CGPoint.zero

        override func canBePrevented(by recognizer: UIGestureRecognizer) -> Bool { !isBesideButton }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            for new in touches {
                guard touch == nil else { ignore(new, for: event); continue }
                touch = new
                finger += 1
                (start, time) = (new.location(in: nil), new.timestamp)
            }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let touch, touches.contains(touch) else { return }
            let point = touch.location(in: nil)
            time = touch.timestamp
            travel = CGSize(width: point.x - start.x, height: point.y - start.y)
            if state != .possible { state = .changed } else if hypot(travel.width, travel.height) > GestureConfiguration().tapSlop { state = .began }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let touch, touches.contains(touch) else { return }
            time = touch.timestamp
            state = state == .possible ? .failed : .ended
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            state = state == .possible ? .failed : .cancelled
        }

        override func reset() {
            super.reset()
            touch = nil
            travel = .zero
        }
    }
}

/// Four arrows in one key. Slide to press one, which repeats while the finger stays there. A tap opens
/// ``ArrowPad`` instead, for those who would rather tap.
struct DirectionKey: View {
    let session: SessionModel
    @State private var slide = DirectionSlide()
    @State private var isActive = false
    /// Gone with the finger, also when the system takes it.
    @GestureState private var isDown = false
    @State private var haptics = DirectionHaptics()
    private var settings = LaptopKeyboardSettings()
    @Environment(\.sessionAccent) private var accent
    @Environment(\.colorScheme) private var colorScheme

    init(session: SessionModel) { self.session = session }

    var body: some View {
        let isOn = slide.direction != nil || session.uiState.isArrowPadShown
        Image(systemName: slide.direction?.symbol ?? "arrow.up.and.down.and.arrow.left.and.right")
            .font(.system(size: 19, weight: .medium))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(isOn ? accent.glyph : .primary)
            .background((isOn ? KeyTone.active : .control).fill(isPressed: isActive && !isOn, isFlat: true, accent: accent, in: colorScheme),
                        in: .rect(cornerRadius: KeyTone.cornerRadius))
            .flatOutline()
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($isDown) { _, down, _ in down = true }
                    .onChanged(follow)
                    .onEnded { _ in
                        if isActive, !slide.hasSlid { session.setArrowPadShown(!session.uiState.isArrowPadShown) }
                        finish()
                    }
            )
            .onChange(of: isDown) { _, down in if !down { finish() } }
            .onDisappear(perform: finish)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Arrow Keys")
            .accessibilityValue(session.uiState.isArrowPadShown ? Text("Open") : Text(verbatim: ""))
            .accessibilityHint("Shows four arrow keys. Slide in a direction to press one.")
            .accessibilityAction { session.setArrowPadShown(!session.uiState.isArrowPadShown) }
            .accessibilityActions {
                ForEach(DirectionSlide.Direction.allCases, id: \.self) { direction in
                    Button(direction.title) { session.pressKey(direction.key) }
                }
            }
            .accessibilityIdentifier("direction-key")
    }

    private func follow(_ drag: DragGesture.Value) {
        isActive = true
        let old = slide.direction
        guard slide.move(to: ViewVector(dx: drag.translation.width, dy: drag.translation.height)) else { return }
        session.setArrowPadShown(false)
        session.holdArrow(slide.direction, after: old)
        if settings.haptics { haptics.changed(to: slide.direction) }
    }

    private func finish() {
        guard isActive else { return }
        session.holdArrow(nil, after: slide.direction)
        slide = DirectionSlide()
        isActive = false
    }
}

extension DirectionSlide.Direction {
    var symbol: String {
        switch self {
        case .left: "arrow.left"
        case .down: "arrow.down"
        case .up: "arrow.up"
        case .right: "arrow.right"
        }
    }

    var title: String {
        switch self {
        case .left: String(localized: "Left Arrow")
        case .down: String(localized: "Down Arrow")
        case .up: String(localized: "Up Arrow")
        case .right: String(localized: "Right Arrow")
        }
    }
}

/// The arrows as keys of their own, just above the keyboard's bar until they are no longer wanted.
struct ArrowPad: View {
    let session: SessionModel

    var body: some View {
        HStack(spacing: 4) {
            ForEach(DirectionSlide.Direction.allCases, id: \.self) { ArrowKey(session: session, direction: $0) }
            Button("Close Arrow Keys", systemImage: "xmark") { session.setArrowPadShown(false) }
                .labelStyle(.iconOnly)
                .font(.footnote.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .accessibilityIdentifier("close-arrow-pad")
        }
        .foregroundStyle(.white)
        .padding(5)
        .modifier(FloatingPanel())
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("arrow-pad")
    }
}

private struct ArrowKey: View {
    let session: SessionModel
    let direction: DirectionSlide.Direction
    @GestureState private var isDown = false
    @State private var isHeld = false
    @Environment(\.sessionAccent) private var accent

    var body: some View {
        Image(systemName: direction.symbol)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 48, height: 44)
            .foregroundStyle(isHeld ? accent.glyph : .white)
            .background(isHeld ? AnyShapeStyle(accent.tile) : AnyShapeStyle(.white.opacity(0.12)), in: .rect(cornerRadius: KeyTone.cornerRadius))
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, down, _ in down = true }
                    .onChanged { _ in
                        guard !isHeld else { return }
                        isHeld = true
                        session.holdArrow(direction, after: nil)
                    }
                    .onEnded { _ in release() }
            )
            .onChange(of: isDown) { _, down in if !down { release() } }
            .onDisappear(perform: release)
            .accessibilityElement()
            .accessibilityAddTraits([.isButton, .isKeyboardKey])
            .accessibilityLabel(direction.title)
            .accessibilityAction { session.pressKey(direction.key) }
            .accessibilityIdentifier("arrow-\(direction)")
    }

    private func release() {
        guard isHeld else { return }
        isHeld = false
        session.holdArrow(nil, after: direction)
    }
}

/// Dark glass over the desktop, or an opaque panel for those who asked for less transparency.
struct FloatingPanel: ViewModifier {
    var cornerRadius: CGFloat = 20
    @Environment(\.accessibilityReduceTransparency) private var isOpaque
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        Group {
            if isOpaque {
                content.background(Color(white: 0.13), in: shape)
            } else {
                content.glassEffect(.regular.tint(.black.opacity(0.5)), in: shape)
            }
        }
        .overlay { if isOpaque || contrast == .increased { shape.strokeBorder(.white.opacity(contrast == .increased ? 0.7 : 0.18)).allowsHitTesting(false) } }
        .environment(\.colorScheme, .dark)
    }
}

extension View {
    /// Puts the view at `rect` of a top-leading `ZStack`.
    func placed(at rect: ViewRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .offset(x: rect.x, y: rect.y)
    }
}

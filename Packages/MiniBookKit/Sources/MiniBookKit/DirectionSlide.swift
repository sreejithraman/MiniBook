// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopCore
public import RemoteDesktopInteraction

/// A finger on the four-way direction key. Which arrow it holds depends on where it is from where it came down;
/// back in the middle it holds none.
public struct DirectionSlide: Sendable, Hashable {
    public enum Direction: Sendable, Hashable, CaseIterable {
        case left, down, up, right

        public var key: KeyCode {
            switch self {
            case .left: .leftArrow
            case .down: .downArrow
            case .up: .upArrow
            case .right: .rightArrow
            }
        }
    }

    public private(set) var direction: Direction?
    /// It has held an arrow, so lifting it is not a tap.
    public private(set) var hasSlid = false

    /// How far from the middle an arrow goes down, and how near it comes up again. The difference keeps a finger at
    /// the edge from pressing it over and over.
    static let reach = 12.0
    static let release = 8.0
    /// How much further along the other axis a finger has to be to turn.
    static let turn = 1.25

    public init() {}

    /// Returns whether the arrow changed. `offset` is in physical directions, also right to left.
    public mutating func move(to offset: ViewVector) -> Bool {
        let (x, y) = (abs(offset.dx), abs(offset.dy))
        let distance = (x * x + y * y).squareRoot()
        let old = direction
        if distance < (old == nil ? Self.reach : Self.release) {
            direction = nil
        } else {
            let wasAcross = old == .left || old == .right
            let isAcross = old == nil ? x >= y : wasAcross ? y <= x * Self.turn : x > y * Self.turn
            direction = isAcross ? (offset.dx < 0 ? .left : .right) : (offset.dy < 0 ? .up : .down)
        }
        if direction != nil { hasSlid = true }
        return direction != old
    }
}

extension SessionModel {
    /// Goes from one arrow to another. Each goes down at once and repeats while it is held, as a key does.
    public func holdArrow(_ new: DirectionSlide.Direction?, after old: DirectionSlide.Direction?) {
        guard new != old else { return }
        if let old { keyUp(old.key) }
        if let new { keyDown(new.key) }
    }

    public func setArrowPadShown(_ shown: Bool) {
        let shown = shown && acceptsInput
        if uiState.isArrowPadShown != shown { uiState.isArrowPadShown = shown }
    }

    /// See ``SessionUIState/keyboardPanelReach``.
    public func setKeyboardPanelReach(_ reach: Double?) {
        if uiState.keyboardPanelReach != reach { uiState.keyboardPanelReach = reach }
    }

    /// See ``SessionUIState/hasSharedKeys``.
    public func setSharedKeys(_ shown: Bool) {
        if uiState.hasSharedKeys != shown { uiState.hasSharedKeys = shown }
        if !shown { setArrowPadShown(false) }
    }
}

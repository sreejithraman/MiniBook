// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopCore
public import RemoteDesktopInteraction

extension ViewportModel {
    /// Shows a rectangle of the display, in its pixels: all of it, or as wide as it goes with `focus` in sight.
    mutating func show(_ rect: ViewRect, wholeHeight: Bool, focus: PixelPoint, margin: Double = 8) {
        let room = availableRect.inset(by: ViewInsets(top: margin, left: margin, bottom: margin, right: margin))
        guard rect.width > 0, rect.height > 0, room.width > 0, room.height > 0 else { return }
        let width = room.width / rect.width
        setScale(max(wholeHeight ? min(width, room.height / rect.height) : width, fitScale), around: room.center)
        func toCentre(_ point: PixelPoint) { let at = viewPoint(for: point); pan(by: ViewVector(dx: room.center.x - at.x, dy: room.center.y - at.y)) }
        let isInside = rect.contains(ViewPoint(x: focus.x, y: focus.y))
        guard rect.height * scale > room.height, !wholeHeight else { return toCentre(PixelPoint(x: rect.midX, y: rect.midY)) }
        toCentre(PixelPoint(x: rect.midX, y: isInside ? focus.y : rect.minY + room.height / scale / 2))
        // No further than the window goes.
        let top = viewPoint(for: PixelPoint(x: rect.midX, y: rect.minY)).y, bottom = viewPoint(for: PixelPoint(x: rect.midX, y: rect.maxY)).y
        if top > room.minY { pan(by: ViewVector(dx: 0, dy: room.minY - top)) } else if bottom < room.maxY { pan(by: ViewVector(dx: 0, dy: room.maxY - bottom)) }
    }
}

extension SessionModel {
    public enum WindowZoom: Sendable, Hashable, CaseIterable { case whole, width }

    /// The front window on the shown display, in its pixels. `nil` unless the Mac has just told where it is, which it
    /// does while its Spaces are on screen here: a window that has moved since would be cut off.
    public var activeWindowRect: ViewRect? {
        guard externalDisplayMode != .externalOnly, let shown = selectedDisplay, let front = frontApp?.id, let map = macDesk.map,
              let display = map.display(shownAs: shown.id, in: layout), display.size.width > 0, display.size.height > 0,
              let window = display.spaces.first(where: { $0.id == display.current })?.windows.first, window.app == front else { return nil }
        let (x, y) = (Double(shown.pixelSize.width) / display.size.width, Double(shown.pixelSize.height) / display.size.height)
        let left = max(0, window.frame.minX * x), top = max(0, window.frame.minY * y)
        let right = min(Double(shown.pixelSize.width), window.frame.maxX * x), bottom = min(Double(shown.pixelSize.height), window.frame.maxY * y)
        return right - left > 1 && bottom - top > 1 ? ViewRect(x: left, y: top, width: right - left, height: bottom - top) : nil
    }

    /// Zooms to the front window. Nothing happens where ``activeWindowRect`` is `nil`.
    public func zoom(to zoom: WindowZoom) {
        guard let window = activeWindowRect else { return }
        var viewport = uiState.viewport
        viewport.show(window, wholeHeight: zoom == .whole, focus: uiState.pointer)
        uiState.viewport = viewport
        // Tells the renderer too.
        setZoomMode(.free)
    }
}

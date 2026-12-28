// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation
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

extension MacDesk.Front {
    /// The window in front on the display shown as this one, in its pixels. `nil` where it is on another, where the
    /// app in front has none on top or has one on top of several displays, and where the displays cannot be told apart.
    func window(on shown: RemoteDisplay, in layout: DesktopLayout) -> ViewRect? {
        guard let display = map.display(shownAs: shown.id, in: layout), display.size.width > 0, display.size.height > 0 else { return nil }
        func top(of display: MacMap.Display) -> MacMap.Window? { display.spaces.first { $0.id == display.current }?.windows.first }
        guard map.displays.filter({ top(of: $0)?.app == app }).map(\.id) == [display.id], let frame = top(of: display)?.frame else { return nil }
        let (width, height) = (Double(shown.pixelSize.width), Double(shown.pixelSize.height))
        let (x, y) = (width / display.size.width, height / display.size.height)
        let left = max(0, frame.minX * x), top = max(0, frame.minY * y)
        let right = min(width, frame.maxX * x), bottom = min(height, frame.maxY * y)
        return right - left > 1 && bottom - top > 1 ? ViewRect(x: left, y: top, width: right - left, height: bottom - top) : nil
    }
}

/// What a look for the front window came to, and what it was about.
struct WindowZoomCheck: Sendable, Hashable {
    struct Subject: Sendable, Hashable {
        var connection: UUID
        var display: DisplayID
        var layout: DesktopLayout
    }

    let id = UUID()
    var subject: Subject
    /// `nil` while it is under way.
    var found: Bool?
}

public enum WindowZoomResult: Sendable, Hashable {
    case zoomed
    /// The Mac did not say in time where the window is, or it is not on this display. The zoom stays as it was.
    case unavailable
    /// The person did something else meanwhile, or the display or the connection changed. Nothing to tell them.
    case overtaken
}

extension SessionModel {
    public enum WindowZoom: Sendable, Hashable, CaseIterable { case whole, width }

    public enum WindowZoomState: Sendable, Hashable {
        /// Nothing to ask: not a Mac, or no SSH connection open to it for its apps.
        case unsupported
        /// Not asked since the display or the connection changed.
        case unknown
        case checking
        case available
        case unavailable
    }

    static let windowZoomPatience: Duration = .seconds(3)

    private var windowZoomSubject: WindowZoomCheck.Subject? {
        guard showsAppsPage, phase == .connected, externalDisplayMode != .externalOnly, !isLockedAtItsScreen, !isRemoteScreenLocked,
              let connection = macDesk.connection, let display = selectedDisplay?.id else { return nil }
        return .init(connection: connection, display: display, layout: layout)
    }

    /// There is a Mac to ask where its front window is. Changes only with the display and the connection, so that a menu
    /// which has the options for it is not built again while it is asked.
    public var offersWindowZoom: Bool { windowZoomSubject != nil }

    /// Whether the front window can be zoomed to, by the last ``checkWindowZoom()``.
    public var windowZoomState: WindowZoomState {
        guard let subject = windowZoomSubject else { return .unsupported }
        guard let check = uiState.windowZoomCheck, check.subject == subject else { return .unknown }
        return switch check.found {
        case nil: .checking
        case true?: .available
        case false?: .unavailable
        }
    }

    /// Asks the Mac, over the connection it has, where the front window is. For when the zoom options are opened.
    /// Never takes longer than three seconds. Cancel its task when they close.
    public func checkWindowZoom() async {
        guard let subject = windowZoomSubject else { return uiState.windowZoomCheck = nil }
        // The last answer stands until there is another, so that nothing flickers.
        let last = uiState.windowZoomCheck
        var check = WindowZoomCheck(subject: subject, found: last?.subject == subject ? last?.found : nil)
        uiState.windowZoomCheck = check
        let front = await macDesk.front(within: Self.windowZoomPatience) { self.uiState.windowZoomCheck?.id == check.id && self.windowZoomSubject == subject }
        // Another look, or nobody's.
        guard uiState.windowZoomCheck?.id == check.id else { return }
        guard !Task.isCancelled else { return uiState.windowZoomCheck = nil }
        check.found = selectedDisplay.flatMap { front?.window(on: $0, in: layout) } != nil
        uiState.windowZoomCheck = check
    }

    /// Whole Window or Window Width came to nothing. The zoom is as it was.
    public func showWindowZoomNotice(_ message: String) {
        show(SessionBanner(kind: .information, title: String(localized: "Couldn’t Find the Window", bundle: #bundle), message: message, needsAttention: true))
    }

    /// Zooms to the front window where it is now, which the Mac is asked first. Never takes longer than three seconds.
    @discardableResult
    public func zoom(to zoom: WindowZoom) async -> WindowZoomResult {
        guard let subject = windowZoomSubject else { return .unavailable }
        uiState.windowZooms += 1
        let number = uiState.windowZooms, input = inputRevision, before = uiState.viewport
        func isWanted() -> Bool {
            uiState.windowZooms == number && inputRevision == input && uiState.viewport == before && windowZoomSubject == subject && !Task.isCancelled
        }
        let front = await macDesk.front(within: Self.windowZoomPatience, while: isWanted)
        guard isWanted() else { return .overtaken }
        guard let shown = selectedDisplay, let window = front?.window(on: shown, in: layout) else {
            uiState.windowZoomCheck = WindowZoomCheck(subject: subject, found: false)
            return .unavailable
        }
        var viewport = before
        viewport.show(window, wholeHeight: zoom == .whole, focus: uiState.pointer)
        uiState.viewport = viewport
        // Tells the renderer too.
        setZoomMode(.free)
        return .zoomed
    }
}

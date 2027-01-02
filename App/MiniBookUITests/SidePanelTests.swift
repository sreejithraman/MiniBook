// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The trackpad beside the desktop and the toolbar on either side.
final class SidePanelTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication.minibook(autoConnect: true, extra: extra)
        app.remoteDisplay.waitToExist()
        try XCTSkipUnless(app.turnToLandscape(), "the interface did not rotate to landscape on this device")
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        app.enterFullScreen()
        app.showInputPanel("Trackpad")
        app.element("deck-trackpad").waitToExist()
        return app
    }

    @MainActor
    func testTheTrackpadsEdgeCanBeDraggedAndReset() throws {
        let app = try launch()
        let pad = app.element("deck-trackpad"), handle = app.element("side-panel-handle").waitToExist()
        let usual = pad.frame
        func drag(_ dx: CGFloat) {
            let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)))
        }
        let screen = app.windowFrame.width
        drag(-600)
        // Half of the room, and no more.
        pad.waitForFrame("held to the widest") { $0.width > usual.width + 10 && $0.width <= screen / 2 && abs($0.maxX - usual.maxX) < 1 }
        handle.doubleTap()
        pad.waitForFrame("as before") { abs($0.width - usual.width) < 1 }
        drag(400)
        // A panel of 300 points, less its margins.
        pad.waitForFrame("held to the narrowest") { $0.width > 275 && $0.width <= 300 && abs($0.maxX - usual.maxX) < 1 }
    }

    /// On an open iPhone Duo, or an iPad that stands for one.
    @MainActor
    func testTheToolbarAndTrackpadCanUseEitherSideOfAnOpenDuo() throws {
        let app = try launch(XCUIApplication.isOnDuo ? [] : ["-MiniBookFoldOverride", "open"])
        let screen = app.windowFrame
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs a screen as large as an open iPhone Duo's")
        let strip = app.element("control-strip"), pad = app.element("deck-trackpad")
        if strip.frame.minX > screen.midX || strip.frame.width > strip.frame.height { app.moveToolbar(to: .left) }
        strip.waitForFrame("at the left edge") { $0.minX <= 9 && $0.height > $0.width }
        XCTAssertFalse(pad.frame.intersects(strip.frame))
        app.moveToolbar(to: .right)
        strip.waitForFrame("at the right edge") { $0.maxX >= screen.maxX - 9 && $0.height > $0.width }
        XCTAssertFalse(pad.frame.intersects(strip.frame))
    }
}

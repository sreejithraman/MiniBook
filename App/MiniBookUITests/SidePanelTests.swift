// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The trackpad beside the desktop, whose edge can be dragged, and the column of an open iPhone Duo between it
/// and the edge of the screen.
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
    private func save(_ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testTheTrackpadsEdgeCanBeDraggedAndReset() throws {
        let app = try launch()
        let pad = app.element("deck-trackpad"), handle = app.element("side-panel-handle").waitToExist()
        let usual = pad.frame
        save("usual")
        func drag(_ dx: CGFloat) {
            let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)))
        }
        drag(-80)
        pad.waitForFrame("wider") { $0.width > usual.width + 50 && abs($0.maxX - usual.maxX) < 1 }
        save("wider")
        handle.doubleTap()
        pad.waitForFrame("as before") { abs($0.width - usual.width) < 1 }
        drag(400)
        // A panel of 68 points, less its margins. The keys below, which would not fit, are gone.
        pad.waitForFrame("held to the narrowest") { abs($0.width - 52) < 1 && abs($0.maxX - usual.maxX) < 1 }
        XCTAssertFalse(app.buttons["quick-editing.copy"].exists)
        save("narrowest")
    }

    @MainActor
    func testTheToolbarHasTheColumnOfAnOpenDuoUntilItIsDraggedOut() throws {
        let app = try launch(["-MiniBookFoldOverride", "open"])
        try XCTSkipUnless(app.windowFrame.height > 500, "needs a screen as tall as an open iPhone Duo's")
        let screen = app.windowFrame
        let strip = app.element("control-strip"), pad = app.element("deck-trackpad")
        strip.waitForFrame("in the column") { $0.minX >= screen.maxX - 84 }
        pad.waitForFrame("up to the column") { $0.maxX <= screen.maxX - 84 }
        save("column")

        // Out: the trackpad goes on to the edge, and the buttons stay clear of the camera.
        let grip = app.buttons["hide-panel"].exists ? app.buttons["hide-panel"] : strip
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)))
        strip.waitForFrame("on the left") { $0.maxX < screen.midX && $0.width < $0.height }
        pad.waitForFrame("up to the edge") { $0.maxX > screen.maxX - 20 }
        save("dragged-out")
    }
}

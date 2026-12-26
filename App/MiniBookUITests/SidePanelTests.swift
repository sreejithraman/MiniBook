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
        // A panel of 68 points, less its margins, and up to the toolbar where that has the column of an open iPhone
        // Duo. The keys below, which would not fit, are gone.
        pad.waitForFrame("held to the narrowest") { $0.width > 51 && $0.width < 80 && abs($0.maxX - usual.maxX) < 1 }
        XCTAssertFalse(app.buttons["quick-editing.copy"].exists)
        save("narrowest")
    }

    /// On an open iPhone Duo, or an iPad that stands for one.
    @MainActor
    func testTheToolbarHasTheColumnOfAnOpenDuoUntilItIsDraggedOut() throws {
        let isDuo = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] == "iPhone19,4"
        let app = try launch(isDuo ? [] : ["-MiniBookFoldOverride", "open"])
        let screen = app.windowFrame
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs a screen as large as an open iPhone Duo's")
        let strip = app.element("control-strip"), pad = app.element("deck-trackpad")
        strip.waitForFrame("in the column") { $0.minX >= screen.maxX - 84 }
        pad.waitForFrame("up to the column") { $0.maxX <= strip.frame.minX }
        // An iPad less the column is not wide enough for that, and has the trackpad below the desktop.
        let isBeside = pad.frame.minX > screen.midX
        if isDuo { XCTAssertTrue(isBeside) }
        save("column")

        // Out: the trackpad beside the desktop goes on to the edge, and the buttons stay clear of the camera.
        func drag(to x: CGFloat) {
            app.buttons["hide-panel"].waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.15, thenDragTo: app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)))
        }
        drag(to: 0.02)
        strip.waitForFrame("on the left") { $0.maxX < screen.midX && $0.width < $0.height }
        if isBeside { pad.waitForFrame("up to the edge") { $0.maxX > screen.maxX - 20 } }
        save("dragged-out")

        drag(to: 0.98)
        strip.waitForFrame("back in the column") { $0.minX >= screen.maxX - 84 }
        pad.waitForFrame("up to the column again") { $0.maxX <= strip.frame.minX }
        app.showInputPanel("System Keyboard")
        app.element("keyboard-accessory").waitForFrame("up to the edge") { $0.maxX > screen.maxX - 20 }
        save("keyboard")
    }
}

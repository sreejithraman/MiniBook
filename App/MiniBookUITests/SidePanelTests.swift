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
    func testTheTrackpadsEdgeCanBeDraggedAndReset() throws {
        let app = try launch()
        let pad = app.element("deck-trackpad"), handle = app.element("side-panel-handle").waitToExist()
        let usual = pad.frame
        func drag(_ dx: CGFloat) {
            let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: dx, dy: 0)))
        }
        drag(-80)
        pad.waitForFrame("wider") { $0.width > usual.width + 50 && abs($0.maxX - usual.maxX) < 1 }
        handle.doubleTap()
        pad.waitForFrame("as before") { abs($0.width - usual.width) < 1 }
        drag(400)
        // A panel of 68 points, less its margins, and up to the toolbar where that has the column of an open iPhone
        // Duo.
        pad.waitForFrame("held to the narrowest") { $0.width > 51 && $0.width < 80 && abs($0.maxX - usual.maxX) < 1 }
    }

    /// Held like a book, the fold sets the trackpad's width.
    @MainActor
    func testTheGuideHasTheHandleOnlyWhereThereIsOne() throws {
        for (pose, hasHandle) in [([], true), (["-MiniBookFoldOverride", "book"], false)] {
            XCUIDevice.shared.orientation = .landscapeLeft
            let app = XCUIApplication.minibook(scenario: "empty", extra: pose)
            app.buttons["try-demo"].waitToExist().tap()
            app.remoteDisplay.waitToExist()
            try XCTSkipUnless(app.turnToLandscape(), "the interface did not rotate to landscape on this device")
            app.element("deck-trackpad").waitToExist()
            XCTAssertEqual(app.element("side-panel-handle").waitForExistence(timeout: 5), hasHandle)
            // An iPhone on its side is in full screen, without the title bar that has the demo's button.
            if app.buttons["gesture-guide"].exists {
                app.buttons["gesture-guide"].tap()
            } else {
                app.buttons["more-menu"].tap()
                app.menuItem("Controls and Gestures").tap()
            }
            app.buttons["Move and Click"].waitToExist()
            let row = app.buttons["Resize the Trackpad"]
            // In the demo, Resize ends Trackpad and Zoom starts Desktop. Reach that boundary
            // even in book posture, where an offscreen row could otherwise pass as absent.
            let list = app.collectionViews.firstMatch
            let zoom = list.buttons["Zoom"]
            var drags = 0
            while drags < 8 && !(zoom.exists && zoom.isHittable) {
                if !hasHandle { XCTAssertFalse(row.exists) }
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)), withVelocity: .slow, thenHoldForDuration: 0.2)
                drags += 1
            }
            XCTContext.runActivity(named: "Guide \(hasHandle ? "ordinary" : "book") after \(drags) drags") { _ in
                XCTAssertTrue(zoom.exists && zoom.isHittable)
                XCTAssertEqual(row.exists, hasHandle)
                if hasHandle {
                    XCTAssertTrue(row.isHittable)
                } else {
                    let glide = list.buttons["Glide"]
                    let last = glide.exists ? glide : list.buttons["Spaces and Windows"]
                    XCTAssertTrue(last.exists && last.isHittable)
                }
            }
            app.terminate()
        }
    }

    /// On an open iPhone Duo, or an iPad that stands for one.
    @MainActor
    func testTheToolbarHasTheColumnOfAnOpenDuoUntilItIsDraggedOut() throws {
        let app = try launch(XCUIApplication.isOnDuo ? [] : ["-MiniBookFoldOverride", "open"])
        let screen = app.windowFrame
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs a screen as large as an open iPhone Duo's")
        let strip = app.element("control-strip"), pad = app.element("deck-trackpad")
        func isInColumn(_ frame: CGRect) -> Bool { frame.minX >= screen.maxX - 84 && frame.height > frame.width }
        strip.waitForFrame("in the column", where: isInColumn)
        XCTAssertFalse(pad.frame.intersects(strip.frame))
        app.moveToolbar(to: .left)
        XCTAssertFalse(pad.frame.intersects(strip.frame))
        app.moveToolbar(to: .right)
        strip.waitForFrame("back in the column", where: isInColumn)
        // It can be small there too, and stays.
        app.buttons["collapse-controls"].tap()
        app.buttons["expand-controls"].waitToExist()
        strip.waitForFrame("small in the column") { $0.minX >= screen.maxX - 84 && $0.height < 120 }
        app.buttons["expand-controls"].tap()
        app.buttons["collapse-controls"].waitToExist()
        app.showInputPanel("System Keyboard")
        strip.waitForFrame("still in the column", where: isInColumn)
    }

}

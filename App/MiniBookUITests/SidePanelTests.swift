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
        // Duo. The keys below, which would not fit, are gone.
        pad.waitForFrame("held to the narrowest") { $0.width > 51 && $0.width < 80 && abs($0.maxX - usual.maxX) < 1 }
        XCTAssertFalse(app.buttons["quick-editing.copy"].exists)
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
    func testTheColumnExpandsWithoutChangingTheFloatingHandle() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        let fold = XCUIApplication.isOnDuo ? [] : ["-MiniBookFoldOverride", "open"]
        let app = XCUIApplication.minibook(autoConnect: true, extra: fold + [
            "-session.fullScreen", "YES", "-session.controlsCollapsed", "YES", "-toolbar.kept.mac", "panel.trackpad",
        ])
        app.remoteDisplay.waitToExist(30)
        let screen = app.windowFrame
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs a screen as large as an open iPhone Duo's")
        let strip = app.element("control-strip"), move = app.buttons["move-toolbar"]
        strip.waitForFrame("expanded in the column") { $0.minX >= screen.maxX - 84 && $0.height >= 320 }
        XCTAssertEqual(move.waitToExist().label, "Move Toolbar")
        XCTAssertFalse(app.buttons["collapse-controls"].exists || app.buttons["expand-controls"].exists)
        let centre = CGVector(dx: 0.5, dy: 0.5)
        // A slow drag from the grip must not be taken by the menu for a tap.
        move.coordinate(withNormalizedOffset: centre).press(forDuration: 0.12, thenDragTo:
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)),
            withVelocity: .slow, thenHoldForDuration: 0.15)
        let expand = app.buttons["expand-controls"].waitToExist()
        strip.waitForFrame("folded on the left") { $0.maxX < screen.midX && $0.height == 88 }
        app.buttons["show-trackpad"].waitToExist()
        XCTAssertFalse(app.buttons["show-system-keyboard"].exists)
        expand.coordinate(withNormalizedOffset: centre).press(forDuration: 0.1, thenDragTo:
            app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)))
        move.waitToExist().tap()
        app.buttons["Move Down"].firstMatch.waitToExist().tap()
        strip.waitForFrame("still folded at the bottom") { $0.width == 88 && $0.midY > screen.midY }
        expand.tap()
        app.buttons["collapse-controls"].waitToExist()
    }

    @MainActor
    func testTheToolbarHasTheColumnOfAnOpenDuoUntilItIsDraggedOut() throws {
        let isDuo = XCUIApplication.isOnDuo
        let app = try launch(isDuo ? [] : ["-MiniBookFoldOverride", "open"])
        let screen = app.windowFrame
        try XCTSkipUnless(min(screen.width, screen.height) >= 600, "needs a screen as large as an open iPhone Duo's")
        let strip = app.element("control-strip"), pad = app.element("deck-trackpad")
        strip.waitForFrame("in the column") { $0.minX >= screen.maxX - 84 }
        pad.waitForFrame("up to the column") { $0.maxX <= strip.frame.minX }
        // An iPad less the column is not wide enough for that, and has the trackpad below the desktop.
        let isBeside = pad.frame.minX > screen.midX
        if isDuo { XCTAssertTrue(isBeside) }

        // Out: the trackpad beside the desktop goes on to the edge, and the buttons stay clear of the camera.
        func drag(to x: CGFloat, _ y: CGFloat = 0.5) {
            app.buttons["hide-panel"].waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.15, thenDragTo: app.remoteDisplay.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)))
        }
        drag(to: 0.02)
        strip.waitForFrame("on the left") { $0.maxX < screen.midX && $0.width < $0.height }
        if isBeside { pad.waitForFrame("up to the edge") { $0.maxX > screen.maxX - 20 } }

        drag(to: 0.98)
        strip.waitForFrame("back in the column") { $0.minX >= screen.maxX - 84 }
        if isBeside {
            // From the end of the row at the bottom, straight across the trackpad.
            drag(to: 0.3, 0.97)
            strip.waitForFrame("at the bottom") { $0.width > $0.height }
            let row = strip.frame.midY
            drag(to: 0.98, (row - app.remoteDisplay.frame.minY) / app.remoteDisplay.frame.height)
            strip.waitForFrame("in the column from the bottom") { $0.minX >= screen.maxX - 84 }
        }
        pad.waitForFrame("up to the column again") { $0.maxX <= strip.frame.minX }
        app.showInputPanel("System Keyboard")
        app.element("keyboard-accessory").waitForFrame("up to the edge") { $0.maxX > screen.maxX - 20 }
    }
}

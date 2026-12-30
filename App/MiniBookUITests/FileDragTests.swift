// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified 2026-12-13. Start the drag inside the fitted picture.

import UIKit
import XCTest

/// Files dragged on the simulated computer, taken with the drop well.
///
/// The other direction, a drag from another app onto the remote display, needs a second app beside
/// this one and is covered below the interface, in MiniBookKit's tests.
final class FileDragTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Also after a failure, which skips what a test defers.
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    private func copyFiles(extra: [String] = []) -> XCUIApplication {
        // In this scenario the simulated Mac picks two files up by itself a moment after connecting.
        let app = XCUIApplication.minibook(scenario: "remote-drag", autoConnect: true, extra: extra)
        app.remoteDisplay.waitToExist()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "High Performance"))
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let well = app.element("remote-drag-well").waitToExist()
        XCTAssertEqual(well.label, "Copy to \(device)")
        XCTAssertEqual(well.value as? String, "2 Items")
        XCTAssertFalse(app.buttons["transfer-indicator"].exists)
        XCTAssertFalse(well.frame.intersects(app.element("control-strip").frame))

        // A long press picks things up in touch mode, and the finger carries the Mac's pointer.
        // Letting go anywhere but on the well leaves the Mac's drag to the Mac.
        let start = app.element("remote-picture").waitToExist().coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6))
        let target = well.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.8, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 1.5)
        if well.exists { XCTAssertTrue(well.waitForNonExistence(timeout: 5)) }
        return app
    }

    @MainActor
    func testATopHandleLeavesTheDropWellClear() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = copyFiles(extra: ["-session.controlsCollapsed", "YES", "-session.controlsEdge", "top", "-session.fullScreen", "YES"])
        XCTAssertGreaterThan(app.windowFrame.width, app.windowFrame.height, "the interface did not turn")
        app.buttons["expand-controls"].waitToExist()
        app.buttons["transfer-indicator"].waitToExist()
    }

    @MainActor
    func testNothingLeavesRoomOnlyForProgressAndExpandDuringACopy() {
        let app = copyFiles(extra: ["-session.controlsCollapsed", "YES", "-toolbar.kept.mac", "nothing", "-session.fullScreen", "YES"])
        let progress = app.buttons["transfer-indicator"]
        let expand = app.buttons["expand-controls"]
        let strip = app.element("control-strip")
        // The simulated copy is short. Wait for the transfer beside the handle once, then tap
        // while progress is visible, without a separate polling delay for each button.
        strip.waitForFrame("progress and expand") { $0.width > 60 && $0.width < 110 && $0.height < 60 }
        XCTAssertTrue(progress.exists)
        XCTAssertTrue(expand.exists)
        let centre = CGVector(dx: 0.5, dy: 0.5)
        // The drag began with a primary press. Each tap beside the handle adds one more.
        let before = app.remoteDisplay.value as? String ?? ""
        XCTAssertTrue(before.contains(" 1 clicks"), before)
        progress.coordinate(withNormalizedOffset: centre).withOffset(CGVector(dx: -40, dy: 0)).tap()
        XCTAssertTrue(progress.exists)
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 2 clicks"), "\(app.remoteDisplay.value ?? "")")
        XCTAssertTrue(progress.waitForNonExistence(timeout: 20))
        strip.waitForFrame("only expand") { $0.width < 60 && $0.height < 60 }
        expand.coordinate(withNormalizedOffset: centre).withOffset(CGVector(dx: -40, dy: 0)).tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: " 3 clicks"), "\(app.remoteDisplay.value ?? "")")
    }

    @MainActor
    private func expectBothFilesSaved(in app: XCUIApplication) {
        let saved = NSPredicate(format: "label CONTAINS %@", "Saved to Files")
        for name in ["Holiday.mov", "Readme.txt"] {
            let transfer = app.element("transfer-\(name)").waitToExist()
            XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: saved, object: transfer)], timeout: 30), .completed, name)
        }
    }

    /// The title's folder shows the progress. The toolbar has none to show as well.
    @MainActor
    func testFilesDraggedOnTheComputerAreCopiedByLettingGoOverTheWell() {
        let app = copyFiles()
        let files = app.buttons["title-files"].waitToExist()
        XCTAssertTrue(files.waitForValue(containing: "transfer"), "\(files.value ?? "")")
        XCTAssertFalse(app.buttons["transfer-indicator"].exists)
        XCTAssertFalse((app.buttons["more-menu"].value as? String ?? "").localizedCaseInsensitiveContains("transfer"))
        files.tap()
        app.buttons["files-transfers"].waitToExist().tap()
        expectBothFilesSaved(in: app)
        app.buttons["files-drag-help"].waitToExist().tap()
        let help = app.navigationBars["About Dragging Files"].waitToExist()
        help.buttons["Done"].tap()
        XCTAssertTrue(help.waitForNonExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.remoteDisplay.waitForExistence(timeout: 5))
    }

    /// Without the title, More shows it and has the way to Files.
    @MainActor
    func testWithoutTheTitleMoreShowsTheProgress() {
        let app = copyFiles(extra: ["-session.fullScreen", "YES"])
        XCTAssertFalse(app.buttons["title-files"].exists)
        let more = app.buttons["more-menu"].waitToExist()
        // The copy may finish between letting go of the files and the first look at More.
        let activity = NSPredicate(format: "value MATCHES %@", #".*(?:(?:1 transfer|2 transfers), [0-9]+% done|2 transfers finished)"#)
        let shown = XCTNSPredicateExpectation(predicate: activity, object: more)
        XCTAssertEqual(XCTWaiter().wait(for: [shown], timeout: 10), .completed, "\(more.value ?? "")")
        app.tapSessionControl("open-files")
        XCTAssertTrue(app.buttons["files-quick-send"].waitToExist().label.contains("To Downloads"))
        XCTAssertTrue(app.buttons["files-send"].exists)
        expectBothFilesSaved(in: app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.remoteDisplay.waitForExistence(timeout: 5))
        // More said how the copies went, above, and stops.
        XCTAssertTrue(app.wait(15) { more.exists && !(more.value as? String ?? "").contains("transfer") }, "\(more.value ?? "")")
    }
}

// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import XCTest

/// Shift and Paste in the corner of an upright iPhone's trackpad look as they do above the keyboard, with large text too.
final class SharedKeyTextSizeTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    @MainActor
    func testPracticeOffersShiftWithoutDevicePasteOnAllThreeSurfaces() throws {
        let app = XCUIApplication.minibook(scenario: "empty")
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        UIPasteboard.general.string = "synthetic practice copy"
        app.buttons["try-demo"].waitToExist().tap()
        XCTAssertTrue(app.waitForRemoteDisplay(containing: "On this device"))
        app.showControls()
        func checkKeys(in surface: XCUIElement) {
            surface.descendants(matching: .any)["modifier-shift"].firstMatch.waitToExist()
            XCTAssertFalse(app.element("shared-paste").exists)
        }
        app.element("deck-trackpad").waitToExist()
        checkKeys(in: app)
        app.buttons["show-system-keyboard"].waitToExist().tap()
        let row = app.element("shared-keys").waitToExist()
        checkKeys(in: row)
        app.element("keyboard-accessory").buttons["show-trackpad"].waitToExist().tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        app.element("deck-trackpad").waitToExist()
        checkKeys(in: app)
    }

    private struct Look {
        var frame: CGRect
        var size: CGSize { frame.size }
        /// The part of the key that its symbol and word take. None is a blank key.
        var ink: Double
    }

    @MainActor
    private func look(_ key: XCUIElement, _ name: String) throws -> Look {
        let picture = key.screenshot()
        let kept = XCTAttachment(screenshot: picture)
        (kept.name, kept.lifetime) = (name, .keepAlways)
        add(kept)
        let image = try XCTUnwrap(picture.image.cgImage), (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            context.flush()
        }
        return Look(frame: key.frame, ink: Double(pixels.count { $0 > 140 }) / Double(pixels.count))
    }

    /// Paste, and Shift when it is off, on for the next key and locked. Shift is off again afterwards.
    @MainActor
    private func looks(_ app: XCUIApplication, in row: XCUIElement?, _ name: String) throws -> [String: Look] {
        // The keyboard's bar can have a Shift too, which is not a trackpad's "Left Shift".
        let shift = (row ?? app).descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'modifier-shift' AND label == %@", row == nil ? "Left Shift" : "Shift")).firstMatch.waitToExist()
        let paste = (row ?? app).descendants(matching: .any)["shared-paste"].firstMatch.waitToExist()
        XCTAssertEqual(paste.label, "Paste")
        func has(_ value: String) -> XCTestExpectation { XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: shift) }
        var looks = ["paste": try look(paste, "\(name)-paste")]
        for value in ["Off", "On for the next key", "Locked"] {
            wait(for: [has(value)], timeout: 5)
            // Its colour fades in.
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            looks["shift \(value)"] = try look(shift, "\(name)-shift-\(value)")
            shift.tap()
        }
        wait(for: [has("Off")], timeout: 5)
        return looks
    }

    @MainActor
    private func check(_ text: String, scenario: String?) throws {
        let app = XCUIApplication.minibook(scenario: scenario, autoConnect: true, extra: [
            "-session.inputPanel", "trackpad", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(text)",
        ])
        app.remoteDisplay.waitToExist(30)
        let size = app.windowFrame.size
        try XCTSkipUnless(size.width < 492 && size.height > size.width, "only on an iPhone held upright")
        let deck = try looks(app, in: nil, "deck")
        app.buttons["show-system-keyboard"].tap()
        let row = app.element("shared-keys").waitToExist()
        let keyboard = try looks(app, in: row, "keyboard")
        app.element("keyboard-accessory").buttons["show-trackpad"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        let inKeyboard = try looks(app, in: nil, "in-keyboard")
        for (place, looks) in [("deck", deck), ("in the keyboard's place", inKeyboard)] {
            for (name, look) in looks.sorted(by: { $0.key < $1.key }) {
                let model = try XCTUnwrap(keyboard[name])
                print("SHARED-KEYS \(text) \(place) \(name): \(look.frame), keyboard \(model.frame), ink \(look.ink.formatted()), keyboard's \(model.ink.formatted())")
                XCTAssertEqual(look.size.width, model.size.width, accuracy: 1, "\(place), \(name)")
                XCTAssertEqual(look.size.height, model.size.height, accuracy: 1, "\(place), \(name)")
                XCTAssertEqual(look.frame.midX, model.frame.midX, accuracy: 1, "\(place), \(name)")
                XCTAssertGreaterThan(model.ink, 0.02, "the keyboard's \(name) is blank")
                XCTAssertEqual(look.ink / model.ink, 1, accuracy: 0.15, "\(place), \(name)")
            }
        }
    }

    @MainActor func testAccessibilityMediumOnAMac() throws { try check("AccessibilityM", scenario: nil) }
    @MainActor func testTheLargestTextOnOmarchy() throws { try check("AccessibilityXXXL", scenario: "omarchy") }
}

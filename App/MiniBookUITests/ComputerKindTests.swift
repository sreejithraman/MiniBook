// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The icon beside each computer's name is spoken too: what kind of computer it is comes before
/// when it was last used.
final class ComputerKindTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testEachComputerSaysWhatItIs() {
        let app = XCUIApplication.minibook()
        // Each value may go on to say the computer is on this network, once it is found.
        assertValue(of: app.buttons["computer-Studio Mac"].waitToExist(), startsWith: "Mac Studio, Connected 18 minutes ago")
        assertValue(of: app.buttons["computer-Mac mini"], startsWith: "Mac mini, Connected 1 day ago")
        // A plain VNC server says nothing about the machine behind it.
        assertValue(of: app.buttons["computer-Build Server"], startsWith: "Connected 6 days ago")
        // A Mac seen nearby says which Mac it is, also for one never connected to.
        let laptop = app.buttons["computer-jamies-macbook-air.local"]
        XCTAssertTrue(laptop.waitForValue(containing: "MacBook", timeout: 10), "got “\(laptop.value as? String ?? "")”")
        XCTAssertEqual(app.buttons["discovered-Kitchen iMac"].waitToExist().value as? String, "iMac")
    }

    @MainActor
    func testAnOmarchyDesktopSaysSo() {
        let app = XCUIApplication.minibook(scenario: "omarchy")
        assertValue(of: app.buttons["computer-Studio Mac"].waitToExist(), startsWith: "Omarchy, Connected 18 minutes ago")
    }

    private func assertValue(of element: XCUIElement, startsWith text: String, file: StaticString = #filePath, line: UInt = #line) {
        let value = element.value as? String ?? ""
        XCTAssertTrue(value.hasPrefix(text), "got “\(value)”", file: file, line: line)
    }
}

private extension XCUIElement {
    func waitForValue(containing text: String, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", text), object: self)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}

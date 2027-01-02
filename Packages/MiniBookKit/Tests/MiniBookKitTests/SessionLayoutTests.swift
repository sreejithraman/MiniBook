// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MiniBookKit

/// Layout fixtures. The sideways and book cases also exercise a reserved side with controls below the clock.
private struct Device: Sendable, CustomTestStringConvertible {
    var name: String
    var screen: SessionLayout.Screen
    /// The camera and the clock.
    var covered: [CGRect] = []

    var testDescription: String { name }
    var column: SessionLayout.Column? { screen.column }

    init(_ name: String, _ width: CGFloat, _ height: CGFloat, safe: ViewInsets, keyboard: CGFloat, column: SessionLayout.Column? = nil,
         fold: Range<CGFloat>? = nil, covered: [CGRect] = []) {
        self.name = name
        self.covered = covered
        screen = SessionLayout.Screen(size: CGSize(width: width, height: height), safe: safe, fold: fold, column: column, keyboard: keyboard,
                                      grip: name.hasPrefix("iPad") ? SessionLayout.grip : 0)
    }

    static let phone = Device("iPhone", 402, 874, safe: ViewInsets(top: 116, bottom: 34), keyboard: 301)
    static let openDuo = Device("open Duo", 669, 951, safe: ViewInsets(top: 82, bottom: 34), keyboard: 311)
    static let sidewaysDuo = Device("open Duo on its side", 951, 669, safe: ViewInsets(top: 82, bottom: 34, right: 84), keyboard: 227,
                                    column: .init(edge: .right, width: 84, free: 124..<657), covered: [CGRect(x: 867, y: 0, width: 84, height: 124)])
    static let book = Device("Duo as a book", 951, 669, safe: ViewInsets(top: 82, bottom: 34, right: 84), keyboard: 227,
                             column: .init(edge: .right, width: 84, free: 124..<657), fold: 455.5..<495.5, covered: [CGRect(x: 867, y: 0, width: 84, height: 124)])
    static let shutDuo = Device("shut Duo", 466, 678, safe: ViewInsets(top: 82, bottom: 34, right: 84), keyboard: 262,
                                column: .init(edge: .right, width: 84, free: 174..<666, centre: 47.8), covered: [CGRect(x: 382, y: 0, width: 84, height: 174)])
    static let shutSideways = Device("shut Duo on its side", 678, 466, safe: ViewInsets(left: 84, bottom: 34), keyboard: 193,
                                     column: .init(edge: .left, width: 84, free: 82..<454, centre: 47.8), covered: [CGRect(x: 0, y: 0, width: 84, height: 82)])

    /// With MiniBook's own keyboard, on the screens that have room for it.
    var own: Device { own(.keyboard) }
    func own(_ choice: KeyboardChoice, hasRow: Bool = false) -> Device {
        guard LargeScreen(size: screen.size, isPad: name.hasPrefix("iPad")) != nil else { return self }
        var device = self
        device.screen = SessionLayout.Screen(
            size: screen.size, safe: screen.safe, fold: screen.fold, column: screen.column,
            keyboard: DeckLayout.keyboardReach(in: ViewSize(width: screen.size.width, height: screen.size.height), bottomInset: screen.safe.bottom, choice: choice),
            grip: screen.grip, hasOwnKeyboard: true, keyboardHasRow: hasRow
        )
        device.name += ", \(choice.rawValue)"
        return device
    }

    /// The camera stays where it is.
    var fromRightToLeft: Device {
        var device = self
        device.screen.isLeftToRight = false
        device.name += ", right to left"
        return device
    }

    static let large: [Device] = [openDuo, sidewaysDuo, book] + all.filter { $0.name.hasPrefix("iPad") }

    static let all: [Device] = [
        phone, openDuo, sidewaysDuo, book, shutDuo, shutSideways,
        Device("small iPhone", 375, 667, safe: ViewInsets(top: 72), keyboard: 216),
        Device("iPhone on its side", 874, 402, safe: ViewInsets(left: 62, bottom: 20, right: 62), keyboard: 209),
        Device("iPad mini", 756, 1158, safe: ViewInsets(top: 76, bottom: 20), keyboard: 302),
        Device("iPad on its side", 1376, 1032, safe: ViewInsets(top: 76, bottom: 20), keyboard: 402),
        Device("iPad 11-inch", 834, 1210, safe: ViewInsets(top: 76, bottom: 20), keyboard: 320),
        Device("iPad 11-inch on its side", 1210, 834, safe: ViewInsets(top: 76, bottom: 20), keyboard: 402),
        Device("iPad 13-inch", 1032, 1376, safe: ViewInsets(top: 76, bottom: 20), keyboard: 320),
    ]
}

private let panels: [SessionLayout.Panel?] = [nil, .page, .keyboard, .trackpad, .more]
private let positions: [ControlStripPosition?] = [nil] + DisplayEdge.allCases.flatMap { edge in [0, 0.5, 1].map { ControlStripPosition(edge: edge, fraction: $0) } }
private let mac = ToolbarContents()

private extension CGRect {
    init(_ rect: ViewRect) { self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height) }
    /// Side by side is not on top of each other.
    func covers(_ other: CGRect) -> Bool {
        let shared = intersection(other)
        return !shared.isNull && shared.width > 0.01 && shared.height > 0.01
    }
}

@Suite struct SessionLayoutTests {
    @Test func shortPhonePanelsKeepTheActionsOrFullView() throws {
        var screen = Device.phone.screen
        for apps in [true, false] {
            screen.keyboard = apps ? 150 : 160
            screen.bottomPanel = .init(content: apps ? .spaces : .workspaces, height: nil)
            let layout = SessionLayout(screen, panel: .page, position: .init(edge: .bottom), contents: mac, hasAppRow: true)
            let frame = try #require(layout.panel)
            let deck = frame.height - 16 - SessionLayout.heightHandleInset - DeckLayout.bottomMargin(screen.safe.bottom)
            if apps {
                #expect(!WorkspaceMapLayout.keepsAppRow(inDeckOf: deck))
                #expect(WorkspaceMapLayout.appsHeight(inDeckOf: deck) == 0)
            } else {
                #expect(WorkspaceMapLayout.workspacesHeight(inDeckOf: deck) == nil)
            }
        }
    }

    private func layout(_ device: Device, _ panel: SessionLayout.Panel? = nil, at position: ControlStripPosition? = nil, collapsed: Bool = false,
                        contents: ToolbarContents = mac, apps: Bool = false) -> SessionLayout {
        SessionLayout(device.screen, panel: panel, position: position, collapsed: collapsed, contents: contents, hasAppRow: apps)
    }

    /// Everything on every screen, at every edge, with every panel, is in sight and clear of all else.
    @Test(arguments: Device.all + Device.large.flatMap { [$0.own, $0.own(.keyboardAndTrackpad), $0.own(.keyboard, hasRow: true)] })
    fileprivate func nothingIsCoveredOrCutOff(_ device: Device) {
        let screen = CGRect(origin: .zero, size: device.screen.size), safe = device.screen.safe
        let contents = [mac, ToolbarContents(keyCount: 5, hasPaste: false), ToolbarContents(panelCount: 0), ToolbarContents(keyCount: 24, isTransferring: true)]
        for contents in contents {
            for position in positions {
                for panel in contents.panelCount == 0 ? [nil] : panels {
                    for apps in [false, true] {
                        let whole = layout(device, panel, at: position, contents: contents, apps: apps)
                        let place: Comment = "\(String(describing: position)) \(String(describing: panel)) \(contents)"
                        let parts = [whole.slot, whole.keys, whole.panel, whole.desktop].compactMap(\.self)
                        for (index, part) in parts.enumerated() {
                            #expect(screen.insetBy(dx: -0.01, dy: -0.01).contains(part), place)
                            for other in parts.dropFirst(index + 1) { #expect(!part.covers(other), place) }
                        }
                        for covered in device.covered {
                            for part in [whole.slot, whole.keys].compactMap(\.self) { #expect(!part.covers(covered), place) }
                        }
                        for x in [device.screen.grip - 100, screen.width - device.screen.grip] {
                            #expect(!whole.slot.covers(CGRect(x: x, y: screen.height - device.screen.grip, width: 100, height: 100)), place)
                        }
                        if whole.isInColumn {
                            #expect(whole.slot.minX >= (whole.edge == .right ? screen.width - safe.right : 0) && whole.slot.maxX <= (whole.edge == .left ? safe.left : screen.width), place)
                        } else {
                            #expect(whole.slot.minX >= safe.left && whole.slot.maxX <= screen.width - safe.right, place)
                        }
                        #expect(whole.slot.minY >= (whole.isInColumn ? 0 : safe.top), place)
                        // Lower down a swipe is the system's, and leaves the app.
                        #expect(whole.slot.maxY <= screen.height - max(safe.bottom, 8) + 0.01, place)
                        // The buttons keep their size, so they have to fit.
                        #expect(whole.plan.length(of: contents) <= (whole.edge.isVertical ? whole.slot.height : whole.slot.width) + 0.01, place)
                        #expect(whole.desktop.width >= 64 && whole.desktop.height >= 40, place)
                        if let fold = device.screen.fold {
                            let hinge = CGRect(x: fold.lowerBound, y: 0, width: fold.upperBound - fold.lowerBound, height: screen.height)
                            for part in [whole.slot, whole.keys].compactMap(\.self) { #expect(!part.covers(hinge), place) }
                        }
                        // The pill has the handle where the whole toolbar has it.
                        let pill = layout(device, panel, at: position, collapsed: true, contents: contents, apps: apps)
                        #expect(pill.slot == whole.slot && pill.panel == whole.panel && pill.slot.contains(pill.bar), place)
                        #expect(pill.bar.maxX == whole.bar.maxX && pill.bar.maxY == whole.bar.maxY, place)
                    }
                }
            }
        }
    }

    /// However the device is turned and whatever is open, More included, the pinned keys are on the toolbar, behind its
    /// button for them or in a row of their own.
    @Test(arguments: Device.all)
    fileprivate func pinnedKeysAreInReachWhicheverWayItIsTurned(_ device: Device) {
        for pinCount in [0, 1, 12] {
            let contents = ToolbarContents(keyCount: 15 + pinCount)
            for position in positions {
                for panel in panels {
                    let whole = layout(device, panel, at: position, contents: contents)
                    #expect(whole.plan.keys != .absent || whole.keys != nil, "\(String(describing: position)) \(String(describing: panel)), \(pinCount) pins")
                }
            }
        }
    }

    @Test func anOpenDuoOnItsSideHasAButtonForEachPanel() {
        for device in [Device.sidewaysDuo, .book] { #expect(layout(device).plan.panels == .shown && layout(device).plan.keys == .shown, "\(device.name)") }
    }

    // MARK: MiniBook's own keyboard

    private static let large = Device.large.map(\.own) + Device.large.map { $0.own(.keyboardAndTrackpad) }

    /// Whichever keyboard and panel it is, at every edge.
    @Test(arguments: Device.large + large)
    fileprivate func aLargeScreenAlwaysHasAButtonForEachPanel(_ device: Device) {
        for contents in [ToolbarContents(keyCount: 22, keepsPanels: true), ToolbarContents(keyCount: 22, isTransferring: true, keepsPanels: true)] {
            for position in positions {
                for panel in panels {
                    for apps in [false, true] {
                        #expect(layout(device, panel, at: position, contents: contents, apps: apps).plan.panels == .shown, "\(String(describing: position)) \(String(describing: panel))")
                    }
                }
            }
        }
    }

    /// Upright the keyboard, the trackpad, the apps and More have the same place, so that the toolbar and the desktop stay.
    @Test(arguments: large, [false, true])
    fileprivate func uprightNothingMovesAsThePanelsChange(_ device: Device, hasRow: Bool) throws {
        guard device.screen.isUpright else { return }
        var device = device
        device.screen.keyboardHasRow = hasRow
        for position in positions {
            for apps in [hasRow, true] {
                let layouts = panels.dropFirst().map { layout(device, $0, at: position, apps: apps) }
                #expect(Set(layouts.map(\.slot)).count == 1 && Set(layouts.map(\.desktop)).count == 1 && Set(layouts.map(\.panel)).count == 1)
                #expect(try #require(layouts.first?.panel).maxY == device.screen.size.height)
            }
        }
    }

    private static let shapes = [0.7, 1.3, 1.5, 1.54, 1.6, 16.0 / 9, 3.5] as [CGFloat]

    /// A Mac's apps are there whichever panel is open and whichever way the screen is held, and cost the desktop nothing. The
    /// function keys are there too where both cost it little.
    @Test(arguments: [KeyboardChoice.keyboard, .keyboardAndTrackpad])
    fileprivate func aMacsRowAlwaysStays(_ choice: KeyboardChoice) throws {
        for device in Device.large {
            for position in positions {
                for aspect in Self.shapes {
                    for isFullScreen in [false, true] {
                        func layout(_ panel: SessionLayout.Panel, apps: Bool = true, isOmarchy: Bool = false) -> SessionLayout {
                            var screen = device.own(choice, hasRow: isOmarchy).screen
                            (screen.aspect, screen.isFullScreen) = (aspect, isFullScreen)
                            return SessionLayout(screen, panel: panel, position: position, contents: mac, hasAppRow: apps)
                        }
                        func width(_ layout: SessionLayout) -> CGFloat { min(layout.desktop.width, layout.desktop.height * aspect) }
                        let place: Comment = "\(device.name) \(String(describing: position)) \(aspect)"
                        let keyboard = layout(.keyboard), plain = layout(.keyboard, apps: false), row = try #require(keyboard.topRow)
                        for panel in [SessionLayout.Panel.keyboard, .trackpad, .page] {
                            let other = layout(panel)
                            #expect(other.showsAppRow && other.topRow == row, place)
                        }
                        #expect(width(keyboard) >= (row.replacesKeys ? width(plain) - 1 : width(plain) * 0.96), place)
                        if row.replacesKeys {
                            // The keys are then just as an Omarchy desktop's.
                            let omarchy = layout(.keyboard, isOmarchy: true)
                            #expect(keyboard.panel == omarchy.panel && keyboard.desktop == omarchy.desktop && keyboard.bar == omarchy.bar, place)
                            #expect(omarchy.topRow?.replacesKeys == true, place)
                        } else {
                            let (higher, usual) = (try #require(keyboard.panel), try #require(plain.panel))
                            #expect(higher.height == usual.height + SessionLayout.appRow, place)
                        }
                    }
                }
            }
        }
    }

    /// Both rows on an upright screen with a usual desktop, and one on its side or with a tall desktop.
    @Test func whereAMacsFunctionKeysFitToo() throws {
        func replaces(_ device: Device, _ aspect: CGFloat = 1.6) throws -> Bool {
            var device = device.own
            device.screen.aspect = aspect
            let row = try #require(layout(device, .keyboard, apps: true).topRow)
            return row.replacesKeys
        }
        for device in Device.large {
            #expect(try replaces(device) == !device.screen.isUpright, "\(device.name)")
            #expect(try replaces(device, 0.7), "\(device.name)")
        }
        for usual in [1470.0 / 956, 1.54, 1.55, 1.6] { #expect(try !replaces(.openDuo, usual), "\(usual)") }
        #expect(try replaces(.openDuo, 4.0 / 3))
        // With iOS's keyboard, or no row, there is nothing to choose.
        #expect(layout(.openDuo, .keyboard, apps: true).topRow == nil && layout(Device.openDuo.own, .keyboard).topRow == nil)
        #expect(layout(Device.openDuo.own, apps: true).topRow == nil)
    }

    /// How wide for its height a desktop has to be for both rows.
    @Test(arguments: [
        ("open Duo", 669, 951, 1.522, 3.370), ("iPad mini", 744, 1133, 1.192, 3.454), ("iPad", 810, 1080, 1.473, 3.784),
        ("iPad 11-inch", 834, 1210, 1.217, 3.150), ("iPad 13-inch", 1032, 1376, 1.202, 2.752),
    ] as [(String, CGFloat, CGFloat, CGFloat, CGFloat)])
    func theShapeFromWhichBothRowsAreThere(_ name: String, _ short: CGFloat, _ long: CGFloat, upright: CGFloat, sideways: CGFloat) throws {
        for (device, border) in [
            (name == "open Duo" ? .openDuo : Device(name, short, long, safe: ViewInsets(top: 76, bottom: 20), keyboard: 320), upright),
            (name == "open Duo" ? .sidewaysDuo : Device(name, long, short, safe: ViewInsets(top: 76, bottom: 20), keyboard: 402), sideways),
        ] {
            for (aspect, replaces) in [(border - 0.01, true), (border + 0.01, false)] {
                var device = device.own
                device.screen.aspect = aspect
                for panel in [SessionLayout.Panel.keyboard, .trackpad] {
                    #expect(try #require(layout(device, panel, apps: true).topRow).replacesKeys == replaces, "\(device.name) \(aspect)")
                }
                let (keyboard, trackpad) = (layout(device, .keyboard, apps: true), layout(device, .trackpad, apps: true))
                #expect(keyboard.edge == trackpad.edge, "\(device.name) \(aspect)")
                // On its side the screen has the trackpad beside the desktop.
                if device.screen.isUpright { #expect(keyboard.desktop == trackpad.desktop && keyboard.slot == trackpad.slot, "\(device.name) \(aspect)") }
            }
        }
    }

    /// Connecting, or turning the device, gives a desktop that fits the device one new shape. The rows change at most once for it,
    /// and then stay, with the shape a little off and whichever panel is open.
    @Test(arguments: [KeyboardChoice.keyboard, .keyboardAndTrackpad])
    fileprivate func aDesktopThatFitsTheDeviceChangesTheRowsOnceAtMost(_ choice: KeyboardChoice) throws {
        let devices = Device.large.map { $0.own(choice) }
        /// The whole screen's, or what is left beside the toolbar alone. Neither depends on the rows.
        func fitted(_ device: Device, _ position: ControlStripPosition?, whole: Bool) -> CGFloat {
            let size = whole ? device.screen.size : layout(device, at: position).desktop.size
            return size.width / size.height
        }
        for device in devices {
            for (position, whole) in positions.flatMap({ [($0, true), ($0, false)] }) {
                // A display that has not come yet, a usual one, and what fitted the device before it was turned.
                for before in [1.6, 1.54] + devices.map({ fitted($0, position, whole: whole) }) {
                    let fit = fitted(device, position, whole: whole)
                    var screen = device.screen, rows: [SessionLayout.TopRow] = []
                    for aspect in [before, before, fit, fit, fit * 1.004, fit * 0.996, fit] {
                        screen.aspect = aspect
                        for panel in [SessionLayout.Panel.keyboard, .trackpad] {
                            let next = SessionLayout(screen, panel: panel, position: position, contents: mac, hasAppRow: true, last: rows.last)
                            rows.append(try #require(next.topRow))
                        }
                    }
                    let changes = zip(rows, rows.dropFirst()).count { $0 != $1 }, place: Comment = "\(device.name) \(String(describing: position)) \(before) \(fit)"
                    #expect(changes <= 1, place)
                    #expect(Set(rows.dropFirst(4)).count == 1, place)
                }
            }
        }
    }

    /// A MacBook's desktop has both rows again after a taller one, whatever was there before.
    @Test func aMacBooksRowsDoNotDependOnWhatWasThere() {
        var screen = Device.openDuo.own.screen
        screen.aspect = 0.7
        let tall = SessionLayout(screen, panel: .keyboard, contents: mac, hasAppRow: true).topRow
        #expect(tall?.replacesKeys == true)
        for macBook in [1470.0 / 956, 1512.0 / 982, 1728.0 / 1117] as [CGFloat] {
            screen.aspect = macBook
            #expect(SessionLayout(screen, panel: .keyboard, contents: mac, hasAppRow: true, last: tall).topRow?.replacesKeys == false)
        }
    }

    /// At the border a desktop whose shape changes a little, back and forth, changes the rows once and not each time.
    @Test func theRowsDoNotFlickerAsTheDesktopsShapeChanges() {
        for device in Device.large.map(\.own) where device.screen.isUpright {
            func next(_ aspect: CGFloat, after last: SessionLayout.TopRow?, panel: SessionLayout.Panel = .keyboard, position: ControlStripPosition? = nil) -> SessionLayout.TopRow? {
                var screen = device.screen
                screen.aspect = aspect
                return SessionLayout(screen, panel: panel, position: position, contents: mac, hasAppRow: true, last: last).topRow
            }
            var low: CGFloat = 0.5, high: CGFloat = 3
            for _ in 0..<40 {
                let middle = (low + high) / 2
                if next(middle, after: nil)?.replacesKeys == true { low = middle } else { high = middle }
            }
            var row = next(high * 1.004, after: nil), changes = 0
            #expect(row?.replacesKeys == false)
            for step in 0..<40 {
                let aspect = high * (step.isMultiple(of: 2) ? 0.996 : 1.004)
                let new = next(aspect, after: row, panel: step.isMultiple(of: 3) ? .trackpad : .keyboard)
                if new != row { changes += 1 }
                row = new
                // The same again, as a view that is drawn again asks.
                #expect(next(aspect, after: row) == row)
            }
            #expect(changes == 1 && row?.replacesKeys == true, "\(device.name)")
            // A real change brings them back. With the toolbar elsewhere, what was here does not count.
            #expect(next(high * 1.02, after: row)?.replacesKeys == false)
            let top = ControlStripPosition(edge: .top, fraction: 0)
            #expect(next(high * 1.004, after: row, position: top) == next(high * 1.004, after: nil, position: top))
        }
    }

    /// The desktop is as wide as the screen above it.
    @Test func anUprightDesktopKeepsTheFullWidth() {
        for device in [Device.openDuo] + Device.all.filter({ $0.name.hasPrefix("iPad") && $0.screen.isUpright }) {
            for hasRow in [false, true] {
                let layout = layout(device.own(.keyboard, hasRow: hasRow), .keyboard, apps: true)
                #expect(layout.desktop.height * 1.6 >= device.screen.size.width && layout.desktop.width == device.screen.size.width, "\(device.name)")
                #expect(layout.showsAppRow)
            }
        }
    }

    /// It stops beside the toolbar in the camera's column, which keeps its place and its length.
    @Test func sidewaysTheKeyboardStopsBesideTheColumn() throws {
        for (device, choice) in [(Device.sidewaysDuo, KeyboardChoice.keyboard), (.sidewaysDuo, .keyboardAndTrackpad), (.book, .keyboard)] {
            let none = layout(device), open = layout(device.own(choice), .keyboard), panel = try #require(open.panel)
            #expect(open.slot == none.slot && open.plan == none.plan && open.isInColumn && open.keys == nil, "\(device.name)")
            #expect(panel.minX == 0 && panel.maxX == 951 - 84 && panel.maxY == 669 && !open.isPanelBeside)
            #expect(open.desktop.maxY == panel.minY - 8 && open.desktop.maxX <= (device.screen.fold == nil ? 867 : 951))
        }
        // The trackpad with it is beside the keys there, and costs the desktop nothing.
        #expect(layout(Device.sidewaysDuo.own(.keyboardAndTrackpad), .keyboard).desktop == layout(Device.sidewaysDuo.own, .keyboard).desktop)
        // On the camera's other side too.
        var turned = Device.sidewaysDuo.own.screen
        (turned.safe, turned.column) = (ViewInsets(top: 82, left: 84, bottom: 34), .init(edge: .left, width: 84, free: 124..<657))
        #expect(try #require(SessionLayout(turned, panel: .keyboard, contents: mac).panel) == CGRect(x: 84, y: 669 - turned.keyboard, width: 867, height: turned.keyboard))
    }

    /// Put at a side by the person, the toolbar is never above the keys but beside them.
    @Test func theKeyboardIsBesideAToolbarAtASide() throws {
        for device in Device.large.map(\.own) {
            for edge in [DisplayEdge.left, .right] {
                let none = layout(device, at: .init(edge: edge)), open = layout(device, .keyboard, at: .init(edge: edge))
                let panel = try #require(open.panel)
                #expect(open.slot == none.slot && open.keys == nil && !panel.covers(open.slot), "\(device.name) \(edge)")
            }
        }
    }

    /// On an iPad's side it is below the desktop with the toolbar on it, and the trackpad is beside the desktop.
    @Test func onAnIPadsSideTheTrackpadIsBesideTheDesktop() throws {
        for device in Device.all.filter({ $0.name.hasPrefix("iPad") && !$0.screen.isUpright }).map(\.own) {
            let bottom = ControlStripPosition(edge: .bottom), keyboard = layout(device, .keyboard, at: bottom), trackpad = layout(device, .trackpad, at: bottom)
            let keys = try #require(keyboard.panel)
            #expect(keys.width == device.screen.size.width && keyboard.slot.maxY == keys.minY - 8)
            #expect(trackpad.isPanelBeside && trackpad.slot == layout(device, at: bottom).slot && trackpad.desktop.width > keyboard.desktop.height * 1.6)
        }
    }

    /// With a trackpad below its keys it is higher by that alone.
    @Test func theKeyboardIsAsHighAsItsRows() {
        for device in Device.large {
            let size = ViewSize(width: device.screen.size.width, height: device.screen.size.height), inset = Double(device.screen.safe.bottom)
            let keys = DeckLayout.keyboardReach(in: size, bottomInset: inset, choice: .keyboard), both = DeckLayout.keyboardReach(in: size, bottomInset: inset, choice: .keyboardAndTrackpad)
            #expect(both - keys == (device.screen.isUpright ? 92 : 0), "\(device.name)")
            #expect(keys < size.height * 0.45, "\(device.name)")
        }
        #expect(DeckLayout.keyboardReach(in: ViewSize(width: 669, height: 951), bottomInset: 34, choice: .keyboard) == 329)
    }

    @Test(arguments: [KeyboardChoice.keyboard, .keyboardAndTrackpad], [false, true])
    fileprivate func theKeysAndTheTrackpadShareTheKeyboard(_ choice: KeyboardChoice, functionRow: Bool) throws {
        for device in Device.large {
            let window = ViewSize(width: device.screen.size.width, height: device.screen.size.height)
            let frame = try #require(layout(device.own(choice), .keyboard).panel)
            let size = ViewSize(width: frame.width - 16, height: frame.height - 16 - DeckLayout.bottomMargin(device.screen.safe.bottom) - (functionRow ? 0 : 44 + WorkspaceRowLayout.gapBelow))
            let deck = DeckLayout(keysIn: size, trackpad: DeckLayout.trackpad(for: choice, in: window), functionRow: functionRow)
            #expect(deck.keyboard.rows.count == (functionRow ? 6 : 5) && deck.trackpadRegions.count == (choice == .keyboard ? 0 : 1))
            let whole = CGRect(x: 0, y: 0, width: size.width, height: size.height).insetBy(dx: -0.01, dy: -0.01)
            for key in deck.keyFrames {
                #expect(whole.contains(CGRect(key.frame)))
                if key.key.role == .character { #expect(key.frame.width >= 36 && key.frame.height >= 32, "\(device.name) \(key.key.id) \(key.frame)") }
                for pad in deck.trackpadRegions { #expect(!CGRect(pad).covers(CGRect(key.frame))) }
            }
            for pad in deck.trackpadRegions { #expect(whole.contains(CGRect(pad)) && pad.height >= 80 && pad.width >= DeckLayout.minimumColumn, "\(device.name) \(pad)") }
        }
    }

    /// An iPhone and a shut Duo keep iOS's, and so does a window of an iPad that is too small for the keys.
    @Test func whichScreensHaveRoomForIt() {
        for device in Device.all {
            let screen = LargeScreen(size: device.screen.size, isPad: device.name.hasPrefix("iPad"))
            #expect(screen == (device.name.hasPrefix("iPad") ? .pad : [Device.openDuo, .sidewaysDuo, .book].contains { $0.name == device.name } ? .duo : nil), "\(device.name)")
        }
        #expect(LargeScreen(size: CGSize(width: 956, height: 440), isPad: false) == nil)
        #expect(LargeScreen(size: CGSize(width: 402, height: 1210), isPad: true) == nil && LargeScreen(size: CGSize(width: 1000, height: 400), isPad: true) == nil)
    }

    // MARK: Where it starts

    @Test func uprightItAlwaysStartsAtTheBottom() {
        for device in Device.all where device.screen.isUpright && device.column == nil {
            for isFullScreen in [false, true] {
                var screen = device.screen
                (screen.isFullScreen, screen.isLeftToRight) = (isFullScreen, !isFullScreen)
                #expect(SessionLayout.automaticPosition(on: screen, contents: mac).edge == .bottom, "\(device.name)")
            }
        }
        // Whatever the system keeps free at a side of an open Duo that is upright, it is no column for the toolbar.
        let upright = SessionLayout.Screen(size: CGSize(width: 669, height: 951), safe: ViewInsets(top: 82, left: 84, bottom: 34),
                                           column: .init(edge: .left, width: 84, free: 124..<900), keyboard: 311)
        #expect(upright.column == nil && SessionLayout.automaticPosition(on: upright, contents: mac).edge == .bottom)
        #expect(upright.pose == .upright && Device.sidewaysDuo.screen.pose == .sideways)
        #expect(Device.shutDuo.screen.pose == .shutUpright && Device.shutSideways.screen.pose == .shutSideways)
    }

    @Test func itStartsWhereItCostsTheDesktopLeast() {
        let edges: [(Device, DisplayEdge)] = [(.phone, .bottom), (.openDuo, .bottom), (.sidewaysDuo, .right), (.book, .right), (.shutDuo, .right), (.shutSideways, .left)]
        for (device, edge) in edges {
            let layout = layout(device)
            #expect(layout.edge == edge && layout.isInColumn == (device.column != nil), "\(device.name)")
        }
        for device in Device.all.suffix(7) { #expect(layout(device).edge == (["iPhone on its side", "iPad 11-inch on its side"].contains(device.name) ? .right : .bottom), "\(device.name)") }
        // On its side in a right-to-left language the thumb it is for is the other one.
        var arabic = Device.all[7].screen
        arabic.isLeftToRight = false
        #expect(SessionLayout.automaticPosition(on: arabic, contents: mac).edge == .left)
    }

    /// A display of another shape must not send the toolbar to another side.
    @Test(arguments: Device.all)
    fileprivate func theComputersDisplayDoesNotMoveIt(_ device: Device) {
        let usual = layout(device)
        for aspect in [0.6, 1.33, 3.5, .nan] {
            var screen = device.screen
            screen.aspect = aspect.isNaN ? .nan : aspect
            #expect(SessionLayout(screen, panel: nil, contents: mac).slot == usual.slot)
        }
    }

    // MARK: Changing panels

    /// The gap that once opened between the toolbar and the trackpad of an open iPhone Duo after it was shut and opened
    /// again. The toolbar stands on the panel, whatever was there before.
    @Test func anUprightToolbarStandsOnThePanelThroughEveryFoldAndPanel() throws {
        for device in [Device.openDuo, .phone, Device.all[6], Device.all[8]] {
            for apps in [false, true] {
                let places = try panels.dropFirst().map { panel in
                    let layout = layout(device, panel, at: ControlStripPosition(edge: .bottom), apps: apps)
                    let frame = try #require(layout.panel)
                    #expect(layout.slot.maxY + 8 == frame.minY && frame.maxY == device.screen.size.height, "\(device.name) \(String(describing: panel))")
                    #expect(layout.desktop.maxY == layout.slot.minY - 8)
                    return layout
                }
                // And changing panels moves nothing.
                #expect(Set(places.map(\.slot)).count == 1 && Set(places.map(\.desktop)).count == 1)
            }
        }
    }

    /// Where the panel stands under the toolbar More is just as high as the rest, and beside the desktop as wide as a page.
    @Test func moreHasThePlaceOfTheOtherPanels() throws {
        for device in Device.all {
            for position in positions {
                for apps in [false, true] {
                    let more = layout(device, .more, at: position, apps: apps), page = layout(device, .page, at: position, apps: apps)
                    #expect(more.panel == page.panel && more.slot == page.slot && more.keys == nil && !more.showsAppRow, "\(device.name) \(String(describing: position))")
                    #expect(more.panelWidths == page.panelWidths)
                }
            }
        }
        // Without the keyboard a toolbar at the side has its whole length again, from the same place.
        let phone = try #require(Device.all.first { $0.name == "iPhone on its side" })
        #expect(layout(phone, .more).slot == layout(phone).slot && layout(phone, .keyboard).slot.minY == layout(phone, .more).slot.minY)
    }

    /// The system says what its keyboard covers only once it is up.
    @Test func theToolbarGoesStraightToWhereTheKeyboardWillBe() {
        for device in Device.all {
            let before = layout(device, .keyboard)
            var screen = device.screen
            screen.risen = screen.keyboard
            #expect(SessionLayout(screen, panel: .keyboard, contents: mac) == before)
            // With a hardware keyboard nothing comes up, and nothing is kept free for it.
            screen.risen = 0
            let hardware = SessionLayout(screen, panel: .keyboard, contents: mac)
            #expect(hardware.panel == nil && hardware.slot == layout(device).slot && hardware.desktop == layout(device).desktop, "\(device.name)")
        }
    }

    @Test func inTheColumnThePanelsLeaveTheToolbarWhereItIs() {
        for device in [Device.sidewaysDuo, .book, .shutDuo, .shutSideways] {
            let none = layout(device)
            #expect(layout(device, .trackpad).slot == none.slot && layout(device, .page).slot == none.slot, "\(device.name)")
            // The panel is beside it, never under it.
            #expect(layout(device, .trackpad).panel.map { !$0.covers(none.slot) } == true)
        }
    }

    // MARK: The keys above the keyboard

    /// The toolbar stays where it is, with the rest of its buttons, and the keys are in the middle of the keyboard.
    @Test func besideAKeyboardTheKeysHaveARowOfTheirOwnWhereTooFewFit() throws {
        let sidewaysPhone = try #require(Device.all.first { $0.name == "iPhone on its side" })
        for (device, isDuo) in [(Device.sidewaysDuo, true), (.shutSideways, true), (.shutDuo, true), (.book, true), (sidewaysPhone, false)] {
            let layout = layout(device, .keyboard)
            let keys = try #require(layout.keys, "\(device.name)"), panel = try #require(layout.panel)
            #expect(layout.isInColumn == isDuo && layout.edge.isVertical, "\(device.name)")
            #expect(layout.plan.keys == .absent && layout.plan.panels == .folded, "\(device.name)")
            #expect(keys.maxY + 8 == panel.minY && !keys.intersects(layout.slot), "\(device.name)")
            // As a book, on the desktop's page.
            if device.name == Device.book.name { #expect(keys.maxX <= 455.5 - 8) } else if !device.screen.isUpright { #expect(keys.midX == panel.midX, "\(device.name)") }
        }
        #expect(layout(.sidewaysDuo, .keyboard).plan.showsPaste)
        // With room for three keys there is no second row, and never one without a keyboard.
        #expect(layout(.openDuo, .keyboard, at: .init(edge: .left)).keys == nil)
        for device in Device.all {
            for panel in [nil, SessionLayout.Panel.page, .trackpad] {
                for position in positions { #expect(layout(device, panel, at: position).keys == nil) }
            }
            #expect(layout(device, .keyboard, at: .init(edge: .left), collapsed: true).keys == nil)
        }
    }

    @Test func aPickupProtectsOnlyAnActualRowOfKeys() throws {
        func intercepts(_ point: CGPoint, in layout: SessionLayout, pickedUp: Bool) -> Bool {
            let row = layout.keyGuard(pickedUp: pickedUp)
            var travel = ToolbarTravel()
            travel.note(row.target, to: row.target, isSent: true, at: 1)
            let handle = ToolbarShape(of: layout.bar, edge: layout.edge)
            return travel.intercepts(point, at: 1.1, handle: handle, pickedUp: row.pickedUp)
        }
        let pad = try #require(Device.all.first { $0.name == "iPad 13-inch" })
        let top = layout(pad, at: .init(edge: .top)), desktop = CGPoint(x: 516, y: 1102)
        #expect(top.keys == nil && top.desktop.contains(desktop))
        #expect(top.keyGuard(pickedUp: true).target.contains(desktop))
        #expect(!intercepts(desktop, in: top, pickedUp: true))

        let split = layout(.shutDuo, .keyboard), keys = try #require(split.keys)
        let key = CGPoint(x: keys.midX, y: keys.midY)
        #expect(intercepts(key, in: split, pickedUp: true))
        #expect(!intercepts(key, in: split, pickedUp: false))
    }

    /// Upright the keys have the whole width where the toolbar at a side can end above them, and else all of it up to the toolbar.
    /// Neither the camera nor the clock is ever below it.
    @Test(arguments: [false, true], [DisplayEdge.left, .right]) func uprightTheRowOfKeysIsAsWideAsItCanBe(apps: Bool, camera: DisplayEdge) throws {
        let duo = Device.shutDuo.screen
        for contents in [ToolbarContents(keyCount: 22), ToolbarContents(keyCount: 22, isTransferring: true), ToolbarContents(keyCount: 3)] {
            for lower in stride(from: CGFloat(0), through: 230, by: 6) {
                let safe = ViewInsets(top: 82, left: camera == .left ? 84 : 0, bottom: 34, right: camera == .right ? 84 : 0)
                let screen = SessionLayout.Screen(size: duo.size, safe: safe, column: .init(edge: camera, width: 84, free: lower..<666, centre: 47.8), keyboard: duo.keyboard,
                                                  isLeftToRight: camera == .right)
                let layout = SessionLayout(screen, panel: .keyboard, contents: contents, hasAppRow: apps)
                guard let keys = layout.keys else { continue }
                let place: Comment = "\(lower) \(contents.keyCount)", all = CGFloat(contents.keyCount) * ToolbarPlan.button + ToolbarPlan.padding
                #expect(!keys.insetBy(dx: -7.9, dy: -7.9).intersects(layout.slot) && keys.minY >= lower, place)
                #expect(layout.slot.minY >= lower + 8, place)
                let isAbove = layout.slot.maxY + 8 <= keys.minY, room: CGFloat = isAbove ? 466 - 24 : 466 - 84 - 12
                #expect(abs(keys.width - min(all, room)) < 0.01 && keys.minX >= 12 && keys.maxX <= 454, place)
                if isAbove, all > room { #expect(keys.minX == 12 && keys.maxX == 454, place) }
                // It only stands beside them where it has no room above, and never loses a button for them: it has those it has where it rests.
                let end = (layout.panel?.minY ?? 0) - 8, rest = SessionLayout(screen, panel: nil, contents: contents).slot.minY
                let start = end - rest >= ToolbarPlan.leastLength(for: contents, withoutKeys: true) ? rest : lower + 8
                let beside = ToolbarPlan.withoutKeys(end - start, contents: contents)
                #expect(layout.plan == beside, place)
                if !isAbove { #expect(keys.minY - 8 - (lower + 8) < beside.length(of: contents), place) }
            }
        }
    }

    /// Another keyboard can be higher than iOS's own. In Full View, with a desktop that is higher than wide, the toolbar keeps Paste.
    @Test func aHigherKeyboardOnAShutDuoLeavesTheToolbarAsItIs() throws {
        for height in stride(from: CGFloat(262), through: 320, by: 2) {
            let layout = SessionLayout(Self.fullView(keyboard: 262, risen: height), panel: .keyboard, contents: ToolbarContents(keyCount: 22), hasAppRow: true)
            let keys = try #require(layout.keys), place: Comment = "\(height)"
            #expect(layout.showsAppRow && layout.plan.showsPaste && layout.edge == .right && layout.slot.minY == 91, place)
            #expect(keys.minX == 12 && keys.width >= 370 && !keys.insetBy(dx: -7.9, dy: -7.9).intersects(layout.slot), place)
            #expect(layout.panel?.minY == 678 - height - SessionLayout.appRow && layout.desktop.maxY + 8 <= keys.minY && layout.desktop.height >= 240, place)
        }
    }

    /// Changing to another keyboard while one is open is one change, whichever was there before and whichever is remembered.
    @Test(arguments: [false, true]) func anotherKeyboardsHeightChangesTheLayoutOnce(isFullScreen: Bool) {
        var screens = [Self.fullView(keyboard: 262)]
        if !isFullScreen { screens = Device.all.map(\.screen).filter(\.isUpright) }
        for screen in screens {
            for aspect in [0.68, 1.6] as [CGFloat] {
                func layout(_ height: CGFloat, remembered: CGFloat, last: SessionLayout?) -> SessionLayout {
                    var screen = screen
                    (screen.aspect, screen.risen, screen.keyboard) = (aspect, screen.keyboard + height, screen.keyboard + remembered)
                    return SessionLayout(screen, panel: .keyboard, contents: ToolbarContents(keyCount: 22), hasAppRow: true, last: last?.topRow,
                                         lastYielded: last?.yieldsToKeyboard)
                }
                let own = layout(0, remembered: 0, last: nil), other = layout(38, remembered: 0, last: own)
                #expect(own.desktop.height > other.desktop.height && own.desktop.minY == other.desktop.minY)
                // It has come to rest and is remembered, and then the first one comes back.
                #expect(layout(38, remembered: 38, last: other) == other)
                #expect(layout(0, remembered: 38, last: other) == own && layout(0, remembered: 0, last: own) == own)
            }
        }
    }

    /// On a shut Duo with the title bar, a high keyboard with the apps above it leaves no room beside the desktop. The toolbar goes to
    /// the bottom once as the keyboard opens and back once as it closes, whatever iOS reports meanwhile and however it is remembered.
    @Test(arguments: [0.68, 1.6], [CGFloat(262), 300]) func theToolbarGivesWayToAHighKeyboardOnce(aspect: CGFloat, remembered: CGFloat) {
        var last: SessionLayout.Yielded?, edges: [DisplayEdge] = []
        func show(_ panel: SessionLayout.Panel?, risen: CGFloat?, keyboard: CGFloat) -> SessionLayout {
            var screen = Self.titled(keyboard: keyboard, risen: risen)
            screen.aspect = aspect
            // As the view does it, which lays out again once it has kept what came of it.
            let first = SessionLayout(screen, panel: panel, contents: ToolbarContents(keyCount: 22), hasAppRow: true, lastYielded: last)
            last = first.yieldsToKeyboard
            let layout = SessionLayout(screen, panel: panel, contents: ToolbarContents(keyCount: 22), hasAppRow: true, lastYielded: last)
            #expect(layout == first)
            if edges.last != layout.edge { edges.append(layout.edge) }
            return layout
        }
        _ = show(.trackpad, risen: nil, keyboard: remembered)
        _ = show(.keyboard, risen: nil, keyboard: remembered)
        let open = show(.keyboard, risen: 300, keyboard: remembered)
        #expect(open.edge == .bottom && open.showsAppRow && open.plan.showsPaste && open.yieldsToKeyboard?.toolbar == true && open.yieldsToKeyboard?.row == false)
        #expect(show(.keyboard, risen: 300, keyboard: 300) == open)
        let closed = show(.trackpad, risen: 0, keyboard: 300)
        #expect(closed.edge == .right && closed.yieldsToKeyboard == nil && last == nil)
        _ = show(nil, risen: 0, keyboard: 300)
        #expect(edges == [.right, .bottom, .right])
    }

    /// Where the toolbar only just has to give way, a keyboard that grows and shrinks by a little doesn't move it each time.
    @Test func aToolbarAtTheBorderMovesOnce() throws {
        func layout(_ height: CGFloat, _ last: SessionLayout.Yielded?) -> SessionLayout {
            SessionLayout(Self.titled(keyboard: 262, risen: height), panel: .keyboard, contents: ToolbarContents(keyCount: 22), hasAppRow: true, lastYielded: last)
        }
        let border = try #require((262..<320).map { CGFloat($0) }.first { layout($0, nil).edge == .bottom })
        #expect((280...300).contains(border))
        var last: SessionLayout.Yielded?, edges: [DisplayEdge] = []
        for height in [-2, 1, -3, 4, -8, 0, -11, 6, -1] as [CGFloat] {
            let layout = layout(border + height, last)
            last = layout.yieldsToKeyboard
            if edges.last != layout.edge { edges.append(layout.edge) }
        }
        #expect(edges == [.right, .bottom])
        // Another keyboard, which is lower by more than that, has the toolbar at its place again.
        #expect(layout(border - SessionLayout.returnRoom - 2, last).edge == .right)
        // And what one way of holding it came to says nothing about another.
        #expect(layout(border - 2, .init(toolbar: true, row: false, pose: .upright)).edge == .right)
    }

    /// With a hardware keyboard, or iOS's floating, nothing stands below the row and there is none.
    @Test func withoutAKeyboardAcrossTheScreenThereIsNoRow() {
        for device in Device.all {
            var screen = device.screen
            screen.risen = 0
            let layout = SessionLayout(screen, panel: .keyboard, contents: mac, hasAppRow: true)
            #expect(!layout.showsAppRow && layout.panel == nil && layout.desktop == self.layout(device).desktop, "\(device.name)")
        }
    }

    /// A window on an iPad can be as low as it is narrow. The desktop keeps a height to work in there, and the row is only above the
    /// keyboard where it costs nothing.
    @Test(arguments: [(500, 520), (375, 500), (414, 480), (500, 640), (700, 760)] as [(CGFloat, CGFloat)])
    func aLowWindowKeepsItsDesktop(width: CGFloat, height: CGFloat) {
        for keyboard in stride(from: CGFloat(200), through: 320, by: 4) {
            for aspect in [0.68, 1.6] as [CGFloat] {
                let screen = SessionLayout.Screen(size: CGSize(width: width, height: height), safe: ViewInsets(top: 76, bottom: 20), isWindowed: true,
                                                  keyboard: keyboard, aspect: aspect, grip: SessionLayout.grip)
                let with = SessionLayout(screen, panel: .keyboard, contents: mac, hasAppRow: true), without = SessionLayout(screen, panel: .keyboard, contents: mac)
                let trackpad = SessionLayout(screen, panel: .trackpad, contents: mac, hasAppRow: true), place: Comment = "\(keyboard) \(aspect)"
                if with.desktop.height < SessionLayout.leastDesktop { #expect(with.desktop.height == without.desktop.height || !with.showsAppRow, place) }
                #expect(with.showsAppRow || without.desktop.height - SessionLayout.appRow < SessionLayout.leastDesktop, place)
                #expect(with.panel?.minY == trackpad.panel?.minY, place)
            }
        }
    }

    /// At the limit the row goes once, and a keyboard that grows and shrinks by a little doesn't bring it back each time.
    @Test func theRowAtTheLimitOfALowWindowGoesOnce() throws {
        func layout(_ keyboard: CGFloat, _ last: SessionLayout.Yielded?) -> SessionLayout {
            let screen = SessionLayout.Screen(size: CGSize(width: 600, height: 640), safe: ViewInsets(top: 76, bottom: 20), isWindowed: true,
                                              keyboard: keyboard, risen: keyboard, aspect: 0.68, grip: SessionLayout.grip)
            return SessionLayout(screen, panel: .keyboard, contents: mac, hasAppRow: true, lastYielded: last)
        }
        let limit = try #require((200..<400).map { CGFloat($0) }.first { !layout($0, nil).showsAppRow })
        #expect(layout(limit - 1, nil).desktop.height >= SessionLayout.leastDesktop)
        var last: SessionLayout.Yielded?, rows: [Bool] = []
        for height in [-2, 1, -3, 4, -8, 0, -11, 6, -1] as [CGFloat] {
            let now = layout(limit + height, last)
            last = now.yieldsToKeyboard
            #expect(layout(limit + height, last) == now)
            if rows.last != now.showsAppRow { rows.append(now.showsAppRow) }
        }
        #expect(rows == [true, false])
        #expect(layout(limit - SessionLayout.returnRoom - 2, last).showsAppRow)
    }

    /// No screen of a phone, a Duo or an iPad is so low, also with a higher keyboard than iOS's.
    @Test func everyWholeScreenHasTheRowAboveIOSKeyboard() {
        for device in Device.all where device.screen.isUpright {
            for more in [0, 38] as [CGFloat] {
                for position in positions {
                    var screen = device.screen
                    screen.keyboard += more
                    let layout = SessionLayout(screen, panel: .keyboard, position: position, contents: mac, hasAppRow: true)
                    #expect(layout.showsAppRow && layout.desktop.height >= SessionLayout.leastDesktop, "\(device.name) \(more) \(String(describing: position))")
                }
            }
        }
        for isFullScreen in [false, true] {
            for risen in [262, 300] as [CGFloat] {
                let screen = isFullScreen ? Self.fullView(keyboard: risen) : Self.titled(keyboard: risen)
                #expect(SessionLayout(screen, panel: .keyboard, contents: ToolbarContents(keyCount: 22), hasAppRow: true).showsAppRow)
            }
        }
    }

    private static func titled(keyboard: CGFloat, risen: CGFloat? = nil) -> SessionLayout.Screen {
        .init(size: CGSize(width: 466, height: 678), safe: ViewInsets(top: 54, bottom: 34, right: 84),
              column: .init(edge: .right, width: 84, free: 174..<666, centre: 47.8), keyboard: keyboard, risen: risen)
    }

    private static func fullView(keyboard: CGFloat, risen: CGFloat? = nil) -> SessionLayout.Screen {
        .init(size: CGSize(width: 466, height: 678), safe: ViewInsets(bottom: 34, right: 84), isFullScreen: true,
              column: .init(edge: .right, width: 84, free: 83..<666, centre: 47.8), keyboard: keyboard, risen: risen, aspect: 628.0 / 923)
    }

    /// At a side of any upright screen, where too few fit beside it.
    @Test func aToolbarAtASideEndsAboveTheKeysUpright() {
        for device in Device.all where device.screen.isUpright {
            for edge in [DisplayEdge.left, .right] {
                for fraction in [0, 0.5, 1] {
                    for apps in [false, true] {
                        let layout = layout(device, .keyboard, at: .init(edge: edge, fraction: fraction), contents: ToolbarContents(keyCount: 22), apps: apps)
                        guard let keys = layout.keys, device.column == nil else { continue }
                        #expect(layout.slot.maxY + 8 <= keys.minY && keys.minX == 12 && keys.maxX == device.screen.size.width - 12, "\(device.name) \(edge) \(fraction)")
                    }
                }
            }
        }
    }

    /// Upright the iOS keyboard always has the row of apps or workspaces above it, whatever that costs the desktop, and nothing
    /// moves between it and the trackpad. On its side the row is only there where the desktop keeps its size.
    @Test func theIOSKeyboardHasTheAppsAboveItUpright() {
        for device in Device.all {
            for aspect in [0.6, 1.3, 1.6, 3.5] as [CGFloat] {
                var device = device
                device.screen.aspect = aspect
                for position in positions {
                    let keyboard = layout(device, .keyboard, at: position, apps: true), trackpad = layout(device, .trackpad, at: position, apps: true)
                    let place: Comment = "\(device.name) \(aspect) \(String(describing: position))"
                    #expect(trackpad.showsAppRow && !layout(device, .keyboard, at: position).showsAppRow, place)
                    guard device.screen.isUpright else {
                        #expect(keyboard.desktop.width >= layout(device, .keyboard, at: position).desktop.width - 1, place)
                        continue
                    }
                    #expect(keyboard.showsAppRow, place)
                    #expect(keyboard.panel?.minY == trackpad.panel?.minY && keyboard.panel?.minY == device.screen.size.height - device.screen.keyboard - SessionLayout.appRow, place)
                    if keyboard.edge == .bottom, trackpad.edge == .bottom { #expect(keyboard.desktop == trackpad.desktop && keyboard.slot == trackpad.slot, place) }
                }
            }
        }
        #expect(!layout(.sidewaysDuo, .keyboard, apps: true).showsAppRow && !layout(.shutSideways, .keyboard, apps: true).showsAppRow)
    }

    // MARK: A camera area that changes

    /// Whether the camera's area is small, large or grows for a call, only the keys give way: Paste, More and the handle
    /// are at the lower end, and neither the desktop nor an open panel moves.
    @Test(arguments: [Device.shutDuo, .shutSideways, .sidewaysDuo, .book], panels)
    fileprivate func onlyTheEndTheCameraReachesGivesWay(_ device: Device, panel: SessionLayout.Panel?) throws {
        let column = try #require(device.column), usual = layout(device, panel)
        for lower in stride(from: CGFloat(0), through: device.screen.size.height * 0.62, by: 6) {
            var screen = device.screen
            screen.column?.free = min(lower, column.free.upperBound)..<column.free.upperBound
            let layout = SessionLayout(screen, panel: panel, contents: mac)
            guard layout.isInColumn else {
                // Not even the shortest toolbar fits then. It is at the bottom, and still whole.
                let end = panel == .keyboard ? (layout.panel?.minY ?? 0) - 8 : min(column.free.upperBound, device.screen.size.height - device.screen.barMargin)
                #expect(end - lower - 8 < ToolbarPlan.leastLength(for: mac) && layout.edge == .bottom && layout.plan.length(of: mac) <= layout.slot.width)
                continue
            }
            #expect(layout.slot.minY >= lower + 8 && layout.slot.midX == usual.slot.midX, "\(lower)")
            // Beside the keyboard it can be without keys, and has none to give way.
            #expect(layout.slot.maxY == usual.slot.maxY || panel == .keyboard, "\(lower)")
            #expect(layout.plan.length(of: mac) <= layout.slot.height + 0.01)
            if layout.keys == usual.keys { #expect(layout.desktop == usual.desktop && layout.panel == usual.panel, "\(lower)") }
        }
    }

    @Test func aColumnAtItsOtherEndIsFollowedToo() {
        // Turned the other way, the camera of a shut Duo is at the lower end of the column.
        var screen = SessionLayout.Screen(size: CGSize(width: 678, height: 466), safe: ViewInsets(bottom: 34, right: 84),
                                          column: .init(edge: .right, width: 84, free: 0..<392, centre: 47.8), keyboard: 193)
        let first = SessionLayout(screen, panel: nil, contents: mac)
        #expect(first.isInColumn && first.edge == .right && first.slot.maxY <= 392 && first.slot.midX == 678 - 47.8)
        screen.column?.free = 0..<330
        #expect(SessionLayout(screen, panel: nil, contents: mac).slot.maxY <= 330)
        // Without a camera to stand under it is in the middle, and it never leaves the column.
        screen.column?.centre = nil
        #expect(SessionLayout(screen, panel: nil, contents: mac).slot.midX.rounded() == 636)
        screen.column?.centre = 3
        #expect(SessionLayout(screen, panel: nil, contents: mac).slot.maxX <= 678 - 4)
    }

    @Test func inFullScreenTheDesktopHasTheColumnTheToolbarLeft() {
        var screen = Device.shutDuo.screen
        screen.isFullScreen = true
        screen.column?.covered = 66
        #expect(SessionLayout(screen, panel: nil, contents: mac).desktop.maxX == 382)
        #expect(SessionLayout(screen, panel: nil, position: .init(edge: .bottom), contents: mac).desktop.maxX == 400)
        #expect(SessionLayout(screen, panel: nil, position: .init(edge: .left), contents: mac).desktop.maxX == 400)
    }

    // MARK: The panel's margins

    /// The camera and what is reserved beside it are at the same side of the device in every language. What there is to press in
    /// a panel keeps out of there only where the panel is as high up or as low down as they are, wherever the toolbar is.
    @Test(arguments: [true, false], [DisplayEdge.left, .right])
    func aPanelsKeysKeepClearOfTheCamera(isLeftToRight: Bool, camera: DisplayEdge) throws {
        for isCameraLow in [false, true] {
            let own = Device.sidewaysDuo.own.screen
            var safe = own.safe
            (safe.left, safe.right) = camera == .left ? (84, 0) : (0, 84)
            let screen = SessionLayout.Screen(size: own.size, safe: safe, column: .init(edge: camera, width: 84, free: isCameraLow ? 0..<545 : 124..<657),
                                              keyboard: own.keyboard, isLeftToRight: isLeftToRight, hasOwnKeyboard: true)
            let margin: CGFloat = isCameraLow ? 84 : 1
            for position in [nil, .init(edge: .bottom), .init(edge: .top), .init(edge: .left), .init(edge: .right)] as [ControlStripPosition?] {
                let frame = try #require(SessionLayout(screen, panel: .keyboard, position: position, contents: mac).panel)
                let margins = SessionLayout.PanelMargins(of: frame, on: screen)
                let left = frame.minX + (isLeftToRight ? margins.leading : margins.trailing), right = frame.maxX - (isLeftToRight ? margins.trailing : margins.leading)
                let (first, last) = (camera == .left ? margin : 0, screen.size.width - (camera == .right ? margin : 0))
                #expect(left == max(frame.minX, first) && right == min(frame.maxX, last), "\(String(describing: position))")
                #expect(margins.bottom == 20, "\(margins)")
            }
            let whole = try #require(SessionLayout(screen, panel: .keyboard, position: .init(edge: .bottom), contents: mac).panel)
            let margins = SessionLayout.PanelMargins(of: whole, on: screen)
            #expect((margins.leading, margins.trailing) == ((camera == .left) == isLeftToRight ? (margin, 0) : (0, margin)))
        }
    }

    /// What there is to press in an open panel, less the room around it.
    private func contents(of panel: CGRect, on screen: SessionLayout.Screen) -> CGRect {
        let isFlush = panel.maxY >= screen.size.height - 1, margins = isFlush ? SessionLayout.PanelMargins(of: panel, on: screen) : .zero
        let (left, right) = screen.isLeftToRight ? (margins.leading, margins.trailing) : (margins.trailing, margins.leading)
        return CGRect(x: panel.minX + 8 + left, y: panel.minY + 8, width: panel.width - 16 - left - right, height: panel.height - 16 - margins.bottom)
    }

    /// A shut Duo held upright has its camera and clock far above the panels, which go on to the side of the screen.
    @Test(arguments: [true, false], [false, true]) func belowTheCameraAPanelIsAsWideAsTheScreen(isLeftToRight: Bool, isFullScreen: Bool) throws {
        for toolbar in [DisplayEdge.bottom, .top, .left] {
            for panel in [SessionLayout.Panel.page, .keyboard, .trackpad, .more] {
                var device = Device.shutDuo
                (device.screen.isLeftToRight, device.screen.isFullScreen) = (isLeftToRight, isFullScreen)
                if isFullScreen { device.screen.column?.covered = 66 }
                let frame = try #require(layout(device, panel, at: .init(edge: toolbar), apps: true).panel), place: Comment = "\(toolbar) \(panel)"
                let pressed = contents(of: frame, on: device.screen)
                #expect(device.screen.size.width - pressed.maxX <= 16, place)
                if toolbar != .left || panel == .keyboard { #expect(pressed.minX == 8 && pressed.maxX == 457, place) }
            }
        }
    }

    /// Nothing to press in any panel is under the camera, the clock, the home indicator or a round corner of a Duo's screen.
    @Test(arguments: Device.all + Device.large.flatMap { [$0.own, $0.own(.keyboardAndTrackpad), $0.own(.keyboard, hasRow: true)] }, [true, false])
    fileprivate func nothingToPressIsUnderTheCameraOrInACorner(_ device: Device, isLeftToRight: Bool) throws {
        var device = device
        device.screen.isLeftToRight = isLeftToRight
        let size = device.screen.size
        // The side of a shut Duo that has the hinge is nearly square.
        let isOpen = min(size.width, size.height) >= 600
        let radii: (left: CGFloat, right: CGFloat) = !device.name.contains("Duo") ? (0, 0) : isOpen ? (55, 55) : device.screen.isUpright ? (8, 59) : (8, 8)
        for position in positions {
            for panel in panels.compactMap(\.self) {
                for apps in [false, true] {
                    guard let frame = layout(device, panel, at: position, apps: apps).panel else { continue }
                    let pressed = contents(of: frame, on: device.screen), place: Comment = "\(String(describing: position)) \(panel) \(apps) \(pressed)"
                    for covered in device.covered { #expect(!pressed.covers(covered), place) }
                    // iOS's own keys have the rest of its keyboard.
                    if panel == .keyboard, !device.screen.hasOwnKeyboard { continue }
                    #expect(pressed.maxY <= size.height - (device.screen.safe.bottom > 0 ? 14 : 8), place)
                    for (radius, x) in [(radii.left, pressed.minX), (radii.right, size.width - pressed.maxX)] {
                        let (dx, dy) = (radius - x, radius - (size.height - pressed.maxY))
                        #expect(dx <= 0 || dy <= 0 || hypot(dx, dy) <= radius, place)
                    }
                }
            }
        }
    }

    // MARK: The panel's spare height

    @Test(arguments: [PixelSize(width: 1194, height: 1050), PixelSize(width: 2560, height: 1600)])
    func theClockDoesNotMoveQuitWhileAnAlertCloses(content: PixelSize) throws {
        var screen = Device.shutDuo.screen
        screen.isFullScreen = true
        screen.hasTallPanels = true
        screen.safe.top = 0
        screen.aspect = CGFloat(content.width) / CGFloat(content.height)
        screen.padContent = .appNotice
        screen.bottomPanel = .init(content: .appNotice, height: nil)
        screen.column?.covered = 84
        screen.column?.cameraEnd = 82
        var viewport = ViewportModel(viewSize: ViewSize(width: 466, height: 678), contentSize: content)
        func edge(clock: Bool) throws -> CGFloat {
            let end: CGFloat = clock ? 174 : 82
            screen.column?.free = end..<666
            let layout = SessionLayout(screen, panel: .page, position: .init(edge: .left), contents: mac)
            viewport.safeAreaInsets = layout.insets(in: screen.size)
            let picture = CGRect(viewport.contentFrame)
            let panel = try #require(layout.panel)
            let top = panel.minY - layout.spareHeight(under: viewport, on: screen)
            #expect(picture.maxX <= 382.01 || picture.minY >= end)
            #expect(top >= end && top >= picture.maxY + 7.99)
            if !clock { #expect(abs(top - picture.maxY - 8) < 0.01) }
            return top
        }
        let before = try edge(clock: false)
        let during = try edge(clock: true)
        let after = try edge(clock: false)
        #expect(abs(during - before) < 0.01)
        #expect(abs(after - during) < 0.01)
    }

    /// A Duo with the toolbar at the left, in full screen, and its desktop at rest.
    private func tall(_ device: Device, _ panel: SessionLayout.Panel?, toolbar: DisplayEdge = .left, content: PixelSize = PixelSize(width: 2560, height: 1600),
                      apps: Bool = true, isLeftToRight: Bool = true) -> (layout: SessionLayout, screen: SessionLayout.Screen, viewport: ViewportModel) {
        var screen = device.screen
        (screen.isFullScreen, screen.hasTallPanels, screen.isLeftToRight) = (true, true, isLeftToRight)
        if screen.column != nil { screen.safe.top = 0; screen.column?.covered = 66 }
        screen.aspect = CGFloat(content.width) / CGFloat(content.height)
        let layout = SessionLayout(screen, panel: panel, position: .init(edge: toolbar), contents: mac, hasAppRow: apps)
        var viewport = ViewportModel(viewSize: ViewSize(width: screen.size.width, height: screen.size.height), contentSize: content)
        viewport.safeAreaInsets = layout.insets(in: screen.size)
        return (layout, screen, viewport)
    }

    /// The trackpad and the apps begin right below the desktop, which stays where it is and as big as it is.
    @Test(arguments: [Device.shutDuo, .openDuo.own], [true, false])
    fileprivate func aPanelHasWhatTheDesktopLeavesAboveIt(device: Device, isLeftToRight: Bool) throws {
        for toolbar in [DisplayEdge.left, .right, .top] {
            var spares: [CGFloat] = []
            for panel in [SessionLayout.Panel.trackpad, .page, .more] {
                let (layout, screen, viewport) = tall(device, panel, toolbar: toolbar, isLeftToRight: isLeftToRight), frame = try #require(layout.panel)
                let spare = layout.spareHeight(under: viewport, on: screen)
                // Across the top of an open one the toolbar leaves it next to nothing.
                #expect(spare > (toolbar == .top ? 0 : 30) && abs(frame.minY - spare - viewport.contentFrame.maxY - 8) < 0.01, "\(device) \(toolbar) \(panel) \(spare)")
                let raised = CGRect(x: frame.minX, y: frame.minY - spare, width: frame.width, height: frame.height + spare)
                #expect(!raised.covers(layout.slot) && !raised.covers(CGRect(viewport.contentFrame)))
                for covered in device.covered { #expect(!raised.covers(covered)) }
                // On the way there too, when the desktop is still somewhere else.
                var moving = viewport
                moving.safeAreaInsets = ViewInsets(top: 20, bottom: 20)
                #expect(layout.spareHeight(under: moving, on: screen) == spare)
                spares.append(spare)
            }
            // From one to another nothing moves.
            #expect(Set(spares).count == 1)
        }
    }

    @Test func wherePanelsHaveNothingToGainTheyStayAsTheyAre() {
        func spare(_ device: Device, _ panel: SessionLayout.Panel?, _ toolbar: DisplayEdge = .left, content: PixelSize = PixelSize(width: 2560, height: 1600), off: Bool = false) -> CGFloat {
            var (layout, screen, viewport) = tall(device, panel, toolbar: toolbar, content: content)
            if off {
                screen.hasTallPanels = false
                layout = SessionLayout(screen, panel: panel, position: .init(edge: toolbar), contents: mac, hasAppRow: true)
            }
            return layout.spareHeight(under: viewport, on: screen)
        }
        #expect(spare(.shutDuo, nil) == 0 && spare(.shutDuo, .keyboard) == 0 && spare(.openDuo.own, .keyboard) == 0)
        // The toolbar at the bottom is between the two.
        #expect(spare(.shutDuo, .trackpad, .bottom) == 0)
        // Beside the desktop it has all of the height already.
        #expect(spare(.sidewaysDuo.own, .trackpad) == 0 && spare(.shutSideways, .trackpad) == 0 && spare(.book.own, .trackpad) == 0)
        // A tall desktop leaves nothing.
        #expect(spare(.shutDuo, .trackpad, content: PixelSize(width: 1000, height: 1600)) == 0)
        #expect(spare(.shutDuo, .trackpad, content: .zero) == 0)
        #expect(spare(.shutDuo, .trackpad, off: true) == 0)
        // A low one leaves more than there is below the camera.
        let (layout, screen, viewport) = tall(.shutDuo, .trackpad, content: PixelSize(width: 5000, height: 300))
        #expect(layout.panel.map { $0.minY - layout.spareHeight(under: viewport, on: screen) >= 174 } == true)
    }

    /// A pinch takes the top of the panel along without a jump, and no part of the desktop goes under it.
    @Test(arguments: [Device.shutDuo, .openDuo.own], [DisplayEdge.left, .top])
    fileprivate func thePanelGivesWayToAZoomedDesktop(device: Device, toolbar: DisplayEdge) throws {
        let (layout, screen, start) = tall(device, .trackpad, toolbar: toolbar), panel = try #require(layout.panel)
        var viewport = start, last = layout.spareHeight(under: start, on: screen)
        let first = last
        for _ in 0..<80 {
            viewport.zoom(by: 1.02, around: viewport.availableRect.center)
            let spare = layout.spareHeight(under: viewport, on: screen)
            #expect(spare <= last && last - spare < 12)
            #expect(spare == 0 || panel.minY - spare >= viewport.contentFrame.maxY + 7.99)
            last = spare
        }
        #expect(last == 0)
        // All the way to either end of it.
        for dy in [-3000.0, 3000] {
            viewport.pan(by: ViewVector(dx: 0, dy: dy))
            #expect(layout.spareHeight(under: viewport, on: screen) == 0)
        }
        viewport.zoom(by: 0.1, around: viewport.availableRect.center)
        #expect(abs(viewport.scale - start.scale) < 0.0001)
        #expect(abs(layout.spareHeight(under: viewport, on: screen) - first) < 0.01)
        viewport.setMode(.fit)
        #expect(layout.spareHeight(under: viewport, on: screen) == first)
    }

    // MARK: The panel's width

    /// A shut Duo on its side has less than twice the narrowest trackpad beside the camera. The trackpad keeps its width there, and
    /// neither the desktop nor the toolbar is under it, with the toolbar beside the camera or anywhere else.
    @Test(arguments: [nil, DisplayEdge.top, .bottom, .left, .right]) func theNarrowestTrackpadFitsBesideTheDesktopOfAShutDuo(toolbar: DisplayEdge?) throws {
        for contents in [mac, ToolbarContents()] {
            for panel in [SessionLayout.Panel.trackpad, .page, .more] {
                let layout = SessionLayout(Device.shutSideways.screen, panel: panel, position: toolbar.map { ControlStripPosition(edge: $0) }, contents: contents, panelWidth: 300)
                let frame = try #require(layout.panel), screen = CGRect(origin: .zero, size: Device.shutSideways.screen.size)
                #expect(frame.width == 300 && layout.isPanelBeside && layout.isInColumn == (toolbar == nil || toolbar == .left))
                #expect(screen.contains(frame) && !frame.intersects(layout.desktop) && !frame.intersects(layout.bar))
                #expect(frame.minX >= 84 && layout.desktop.width >= 200)
            }
        }
    }

    /// At its narrowest its own buttons fit, and at its widest it has half of what the toolbar leaves. An earlier width
    /// outside of that is brought back in.
    @Test func aPanelBesideTheDesktopIsNeverTooNarrowForItsButtonsNorWiderThanHalf() throws {
        for device in Device.all.map(\.own) where device.screen.isWide && device.screen.fold == nil {
            for position in positions {
                for panel in [SessionLayout.Panel.trackpad, .page, .more] {
                    for wanted in [nil, -50, 68, 260, 433, 5000, CGFloat.nan] {
                        let layout = SessionLayout(device.screen, panel: panel, position: position, contents: mac, panelWidth: wanted)
                        let frame = try #require(layout.panel), room = layout.desktop.union(frame).width
                        let half = max(SessionLayout.leastPanelWidth, room / 2)
                        #expect(frame.width >= SessionLayout.leastPanelWidth && frame.width <= half + 0.01, "\(device.name) \(String(describing: position))")
                        #expect(layout.isPanelBeside && layout.desktop.width >= 200, "\(device.name)")
                        if let widths = layout.panelWidths { #expect(widths.lowerBound == SessionLayout.leastPanelWidth && widths.contains(frame.width)) }
                    }
                }
            }
        }
        #expect(try #require(layout(.sidewaysDuo, .trackpad).panelWidths) == 300...433)
        // Below the desktop, and in a book, there is nothing to drag.
        #expect(layout(.openDuo, .trackpad).panelWidths == nil && layout(.book, .trackpad).panelWidths == nil)
    }

    @Test func aBookHasThePanelOnAPageOfItsOwn() throws {
        let layout = layout(.book, .trackpad), panel = try #require(layout.panel)
        #expect(layout.desktop.maxX <= 455.5 && panel.minX >= 495.5 && layout.isInColumn && panel.maxX <= 867)
        var screen = Device.book.screen
        (screen.isLeftToRight, screen.column, screen.safe) = (false, .init(edge: .left, width: 84, free: 124..<657), ViewInsets(top: 82, left: 84, bottom: 34))
        let arabic = SessionLayout(screen, panel: .trackpad, contents: mac)
        #expect(arabic.desktop.minX >= 495.5 && arabic.panel.map { $0.maxX <= 455.5 && $0.minX >= 84 } == true)
    }

    @Test func aWindowsControlsAreLeftFree() {
        var screen = Device.all[8].screen
        screen.isWindowed = true
        #expect(SessionLayout(screen, panel: nil, position: .init(edge: .left, fraction: 0), contents: mac).slot.minY >= screen.safe.top + 44)
        #expect(SessionLayout(screen, panel: nil, position: .init(edge: .top), contents: mac).slot.minY >= screen.safe.top + 44)
    }

    /// Smaller than any window iOS makes.
    @Test func noRoomIsNoReasonToFail() {
        for size in [CGSize.zero, CGSize(width: 1, height: 1), CGSize(width: 120, height: 90), CGSize(width: 5000, height: 60)] {
            for panel in panels {
                for position in positions {
                    let screen = SessionLayout.Screen(size: size, safe: ViewInsets(top: 82, left: 84, bottom: 34, right: 84), fold: 40..<60,
                                                      column: .init(edge: .right, width: 84, free: 0..<size.height), keyboard: 300)
                    let layout = SessionLayout(screen, panel: panel, position: position, contents: mac, hasAppRow: true)
                    #expect(layout.desktop.width >= 0 && layout.desktop.height >= 0)
                }
            }
        }
    }

    // MARK: Dragging

    /// A hold that slips, or goes out and comes back, leaves the toolbar where it is, wherever the nearest edge is.
    @Test(arguments: Device.all + Device.large.map(\.own))
    fileprivate func aHoldThatSlipsMovesNothing(_ device: Device) {
        for panel in panels {
            for position in positions {
                for collapsed in [false, true] {
                    let before = layout(device, panel, at: position, collapsed: collapsed)
                    let handle = before.edge.isVertical ? CGPoint(x: before.bar.midX, y: before.bar.maxY - 20) : CGPoint(x: before.bar.maxX - 20, y: before.bar.midY)
                    func landing(_ x: CGFloat, _ y: CGFloat) -> ControlStripPosition? {
                        before.landing(at: CGPoint(x: handle.x + x, y: handle.y + y), travel: CGSize(width: x, height: y), lit: before.edge) {
                            layout(device, panel, at: $0, collapsed: collapsed)
                        }?.position
                    }
                    for (x, y) in [(0, 0), (9, 0), (-9, -8), (0, 16), (-16, 16), (0, -23)] as [(CGFloat, CGFloat)] { #expect(landing(x, y) == nil) }
                    // A real move is one still.
                    let top = layout(device, panel, at: .init(edge: .top), collapsed: collapsed).slot
                    let middle = CGPoint(x: top.midX - handle.x, y: top.minY + 10 - handle.y)
                    if hypot(middle.x, middle.y) > 100 { #expect(landing(middle.x, middle.y)?.edge == .top) }
                }
            }
        }
    }

    /// The row on top of MiniBook's own keyboard and of the trackpad has one frame upright.
    /// Workspaces have the place of the keyboard's own top row, and a Mac's apps a row more where there is room, over both.
    @Test(arguments: Device.large.filter(\.screen.isUpright), [false, true])
    fileprivate func theRowOnTopIsInOnePlaceUpright(_ device: Device, _ hasWorkspaces: Bool) {
        let device = device.own(.keyboard, hasRow: hasWorkspaces)
        let keyboard = layout(device, .keyboard, apps: true), trackpad = layout(device, .trackpad, apps: true)
        #expect(keyboard.showsAppRow && trackpad.showsAppRow && !keyboard.isPanelBeside)
        #expect(!trackpad.isPanelBeside && keyboard.panel == trackpad.panel && keyboard.bar == trackpad.bar)
    }

    /// The iOS keyboard, once chosen, has the trackpad's place, so that going from one to the other moves nothing.
    @Test(arguments: Device.large, [false, true])
    fileprivate func theIOSKeyboardAndTheTrackpadShareAPlaceUpright(_ device: Device, _ apps: Bool) {
        guard device.screen.isUpright else { return }
        for collapsed in [false, true] {
            let keyboard = layout(device, .keyboard, collapsed: collapsed, apps: apps), trackpad = layout(device, .trackpad, collapsed: collapsed, apps: apps)
            #expect(keyboard.bar == trackpad.bar && keyboard.desktop == trackpad.desktop, "\(keyboard.bar) \(trackpad.bar)")
        }
    }

    /// A drag of a toolbar.
    private struct Dragged {
        let from: SessionLayout
        let arrange: (ControlStripPosition) -> SessionLayout
        private(set) var landing: SessionLayout.Landing?
        let handle: CGPoint

        init(from: SessionLayout, isLeftToRight: Bool, arrange: @escaping (ControlStripPosition) -> SessionLayout) {
            (self.from, self.arrange) = (from, arrange)
            handle = from.edge.isVertical ? CGPoint(x: from.bar.midX, y: from.bar.maxY - 20)
                : CGPoint(x: isLeftToRight ? from.bar.maxX - 20 : from.bar.minX + 20, y: from.bar.midY)
            landing = .init(layout: from, position: nil)
        }

        func travel(to point: CGPoint) -> CGSize { CGSize(width: point.x - handle.x, height: point.y - handle.y) }
        mutating func move(to point: CGPoint) { landing = from.landing(at: point, travel: travel(to: point), lit: landing?.edge, arrange: arrange) }
        func moved(to point: CGPoint) -> Dragged {
            var drag = self
            drag.move(to: point)
            return drag
        }

        /// Where it would land at each edge that can have it, and how far away that is.
        func places(with point: CGPoint) -> [DisplayEdge: (slot: CGRect, distance: CGFloat)] {
            Dictionary(uniqueKeysWithValues: DisplayEdge.allCases.compactMap { edge in
                let place = arrange(from.position(at: edge, point: point, travel: travel(to: point), arrange: arrange)), slot = place.slot
                let distance = hypot(max(slot.minX - point.x, 0, point.x - slot.maxX), max(slot.minY - point.y, 0, point.y - slot.maxY))
                return place.edge == edge ? (edge, (slot, distance)) : nil
            })
        }
    }

    private func drag(_ device: Device, _ panel: SessionLayout.Panel?, at position: ControlStripPosition?, collapsed: Bool = false, apps: Bool = false) -> Dragged {
        Dragged(from: layout(device, panel, at: position, collapsed: collapsed, apps: apps), isLeftToRight: device.screen.isLeftToRight) {
            layout(device, panel, at: $0, collapsed: collapsed, apps: apps)
        }
    }

    private static let draggedOn: [Device] = (Device.all + Device.large.flatMap { [$0.own, $0.own(.keyboardAndTrackpad), $0.own(.keyboard, hasRow: true)] })
        .flatMap { [$0, $0.fromRightToLeft] }
    private static let draggedFrom: [(ControlStripPosition?, Bool)] = [(nil, false), (nil, true), (.init(edge: .left), false), (.init(edge: .top), true)]

    /// Wherever the toolbar comes from and whatever is open, and it lands there.
    @Test(arguments: draggedOn)
    fileprivate func aFingerOnALandingPlaceLightsItsOutline(_ device: Device) {
        for panel in panels {
            for (position, collapsed) in Self.draggedFrom {
                let drag = drag(device, panel, at: position, collapsed: collapsed, apps: panel == .page)
                for edge in DisplayEdge.allCases {
                    let place = drag.arrange(.init(edge: edge))
                    guard place.edge == edge else { continue }
                    for along in [0.3, 0.5, 0.7] {
                        let slot = place.slot, point = edge.isVertical ? CGPoint(x: slot.midX, y: slot.minY + slot.height * along) : CGPoint(x: slot.minX + slot.width * along, y: slot.midY)
                        let travel = drag.travel(to: point), others = drag.places(with: point).filter { $0.key != edge && $0.value.distance < SessionLayout.lead }
                        guard hypot(travel.width, travel.height) >= SessionLayout.leastTravel, others.isEmpty else { continue }
                        let landing = drag.moved(to: point).landing
                        #expect(landing?.edge == edge, "\(String(describing: panel)) \(String(describing: position)) \(edge) \(along)")
                        if let landed = landing?.position.map(drag.arrange) { #expect(landed.edge == edge && landed.slot.insetBy(dx: -1, dy: -1).contains(point)) }
                    }
                }
            }
        }
    }

    /// Nothing is lit in open space, and never more than the nearest.
    @Test(arguments: draggedOn)
    fileprivate func anOutlineLightsNearItsPlaceAndOnlyThere(_ device: Device) {
        for panel in panels {
            for (position, collapsed) in Self.draggedFrom {
                let drag = drag(device, panel, at: position, collapsed: collapsed)
                for (x, y) in (0...8).flatMap({ x in (0...10).map { (CGFloat(x) / 8, CGFloat($0) / 10) } }) {
                    let point = CGPoint(x: device.screen.size.width * x, y: device.screen.size.height * y), travel = drag.travel(to: point)
                    guard hypot(travel.width, travel.height) >= SessionLayout.leastTravel else { continue }
                    let places = drag.places(with: point), nearest = places.values.map(\.distance).min() ?? .infinity
                    let place: Comment = "\(String(describing: panel)) \(String(describing: position)) \(point)"
                    if let landing = drag.moved(to: point).landing {
                        let distance = places[landing.edge]?.distance ?? .infinity
                        #expect(distance < 96 && distance <= nearest + 20 && (distance < 76 || landing.edge == drag.from.edge), place)
                        #expect(landing.position.map(drag.arrange) == landing.layout, place)
                    } else {
                        #expect(nearest >= 76, place)
                    }
                }
            }
        }
    }

    /// In the corners, where two places are close together or on top of each other.
    @Test(arguments: draggedOn)
    fileprivate func betweenCloseLandingPlacesItIsTheNearestOrTheLitOne(_ device: Device) {
        let order = [DisplayEdge.bottom, .right, .left, .top]
        var checked = 0
        for panel in panels {
            for (position, collapsed) in Self.draggedFrom {
                let drag = drag(device, panel, at: position, collapsed: collapsed)
                for edge in order {
                    let slot = drag.arrange(.init(edge: edge)).slot
                    for (x, y) in [(0, 0), (1, 0), (0, 1), (1, 1), (0.08, 0.5), (0.92, 0.5), (0.5, 0.04), (0.5, 0.96)] as [(CGFloat, CGFloat)] {
                        let point = CGPoint(x: slot.minX + slot.width * x, y: slot.minY + slot.height * y), travel = drag.travel(to: point), places = drag.places(with: point)
                        guard hypot(travel.width, travel.height) >= SessionLayout.leastTravel, places.count(where: { $0.value.distance < 76 }) > 1 else { continue }
                        checked += 1
                        let place: Comment = "\(String(describing: panel)) \(String(describing: position)) \(edge) \(point)"
                        let least = places.values.map(\.distance).min() ?? 0, nearest = order.first { places[$0]?.distance == least }
                        #expect(drag.from.landing(at: point, travel: travel, lit: nil, arrange: drag.arrange)?.edge == nearest, place)
                        for (lit, near) in places {
                            let landing = drag.from.landing(at: point, travel: travel, lit: lit, arrange: drag.arrange)
                            if near.distance - 20 < least { #expect(landing?.edge == lit, place) }
                            if near.distance - 20 > least { #expect(landing?.edge == nearest, place) }
                        }
                    }
                }
            }
        }
        #expect(checked > 100)
    }

    /// Beside the trackpad of a shut Duo, where no other landing place is near.
    @Test func anOutlineLightsWithin76PointsAndStaysUntil96() {
        let drag = drag(.shutDuo, .trackpad, at: .init(edge: .top)), slot = layout(.shutDuo, .trackpad, at: .init(edge: .right)).slot
        func lights(at distance: CGFloat, lit: DisplayEdge?) -> DisplayEdge? {
            let point = CGPoint(x: slot.minX - distance, y: 560)
            #expect(drag.places(with: point).allSatisfy { $0.key == .right || $0.value.distance > 130 })
            return drag.from.landing(at: point, travel: drag.travel(to: point), lit: lit, arrange: drag.arrange)?.edge
        }
        #expect(lights(at: 75.9, lit: nil) == .right && lights(at: 76.1, lit: nil) == nil)
        #expect(lights(at: 95.9, lit: .right) == .right && lights(at: 96.1, lit: .right) == nil)
    }

    @Test func aShortSlipCannotLightADisplacedSlot() {
        let closed = layout(.phone, at: .init(edge: .bottom))
        let open = layout(.phone, .trackpad, at: .init(edge: .bottom))
        let point = CGPoint(x: closed.bar.maxX - 23, y: closed.bar.midY - 10), travel = CGSize(width: 0, height: -10)
        let slip = closed.landing(at: point, travel: travel, lit: .bottom) { layout(.phone, at: $0) }
        #expect(slip?.edge == .bottom && slip?.position == nil)
        #expect(open.landing(at: point, travel: travel, lit: slip?.edge) { layout(.phone, .trackpad, at: $0) } == nil)
    }

    @Test func switchingPanelsChangesTheSideBeforeTheFirstKeyboardReport() throws {
        let top = ControlStripPosition(edge: .top), point = CGPoint(x: 34, y: 780)
        let pad = layout(.phone, .trackpad, at: top), keyboard = layout(.phone, .keyboard, at: top)
        #expect(pad == keyboard && Device.phone.screen.risen == nil)
        let travel = CGSize(width: point.x - pad.bar.maxX + 23, height: point.y - pad.bar.midY)
        let first = try #require(pad.landing(at: point, travel: travel, lit: .top) { layout(.phone, .trackpad, at: $0) })
        #expect(first.edge == .left)
        let next = keyboard.landing(at: point, travel: travel, lit: first.edge) { layout(.phone, .keyboard, at: $0) }
        #expect(next == nil)
        #expect(layout(.phone, .keyboard, at: next?.position ?? top).bar == pad.bar)
    }

    /// The finger is still while the trackpad or a keyboard opens: the same point, asked again.
    @Test func aPanelThatOpensTakesThePlaceFromUnderTheFinger() throws {
        let closed = layout(.phone, at: .init(edge: .top)), open = layout(.phone, .trackpad, at: .init(edge: .top)), slot = layout(.phone, at: .init(edge: .bottom)).slot
        let point = CGPoint(x: slot.midX, y: slot.midY), travel = CGSize(width: 0, height: 600)
        #expect(closed.landing(at: point, travel: travel, lit: nil) { layout(.phone, at: $0) }?.edge == .bottom)
        #expect(open.landing(at: point, travel: travel, lit: .bottom) { layout(.phone, .trackpad, at: $0) } == nil)
        // There is no room beside a keyboard that is high enough.
        func duo(_ panel: SessionLayout.Panel?, _ position: ControlStripPosition, height: CGFloat) -> SessionLayout {
            SessionLayout(Self.titled(keyboard: height, risen: height), panel: panel, position: position, contents: mac)
        }
        let height = try #require((250..<450).map { CGFloat($0) }.first { duo(.keyboard, .init(edge: .right), height: $0).edge == .bottom })
        let side = duo(nil, .init(edge: .right), height: height).slot, beside = CGPoint(x: side.midX, y: side.midY)
        #expect(duo(nil, .init(edge: .top), height: height).landing(at: beside, travel: travel, lit: nil) { duo(nil, $0, height: height) }?.edge == .right)
        #expect(duo(.keyboard, .init(edge: .top), height: height).landing(at: beside, travel: travel, lit: .right) { duo(.keyboard, $0, height: height) }?.edge != .right)
    }

    /// The bottom one is in the middle of the screen then, and a side is nearer than the bottom of the screen.
    @Test(arguments: [nil, ControlStripPosition(edge: .left), .init(edge: .top)])
    func aboveAnOpenTrackpadItIsTheBottom(_ position: ControlStripPosition?) {
        for device in [Device.shutDuo, .phone, .openDuo] {
            let drag = drag(device, .trackpad, at: position), slot = layout(device, .trackpad, at: .init(edge: .bottom)).slot
            #expect(slot.maxY < device.screen.size.height - 200)
            #expect(drag.moved(to: CGPoint(x: slot.midX, y: slot.midY)).landing?.edge == .bottom, "\(device.name)")
            #expect(drag.moved(to: CGPoint(x: slot.midX, y: slot.maxY + 110)).landing == nil, "\(device.name)")
        }
        #expect(drag(.shutDuo, .trackpad, at: position).moved(to: CGPoint(x: 226, y: 530)).landing == nil)
    }

    /// A finger is never quite still.
    @Test func atTheBorderAnOutlineStaysAsItIs() {
        func edges(_ points: [CGPoint]) -> [DisplayEdge?] {
            var drag = drag(.phone, nil, at: .init(edge: .bottom)), edges: [DisplayEdge?] = []
            for point in points {
                for shake in [CGFloat(0), -8, 8, 0] {
                    drag.move(to: CGPoint(x: point.x + shake, y: point.y))
                    if edges.last.map({ $0 == drag.landing?.edge }) != true { edges.append(drag.landing?.edge) }
                }
            }
            return edges
        }
        // Across the middle of the screen, and along the top from the left outline to the top one.
        #expect(edges(stride(from: 30, through: 372, by: 1).map { CGPoint(x: $0, y: 440) }) == [.left, nil, .right])
        #expect(edges(stride(from: 30, through: 372, by: 1).map { CGPoint(x: $0, y: 230) }) == [.left, .top, .right])
    }

    @Test func aDraggedToolbarGoesWithTheFinger() {
        var drag = ToolbarDrag(at: CGPoint(x: 600, y: 900))
        drag.follow(CGPoint(x: 590, y: 890))
        #expect(drag.start == CGPoint(x: 600, y: 900) && drag.travel == CGSize(width: -10, height: -10))
        drag.follow(CGPoint(x: 10, y: 400))
        #expect(drag.start == CGPoint(x: 600, y: 900) && drag.travel == CGSize(width: -590, height: -500) && drag.point == CGPoint(x: 10, y: 400))
    }

    @Test func aDragCountsFromTheGripEvenWhenAPanelOpens() throws {
        let pad = try #require(Device.all.first { $0.name == "iPad 13-inch" })
        let origin = ControlStripPosition(edge: .top), top = layout(pad, at: origin)
        let grip = ToolbarShape(of: top.bar, edge: .top).handle
        var drag = ToolbarDrag(at: grip)
        func along(_ distance: CGFloat) -> CGPoint { CGPoint(x: grip.x + distance, y: grip.y) }
        func landing(_ drag: ToolbarDrag, _ panel: SessionLayout.Panel? = nil) -> SessionLayout.Landing? {
            layout(pad, panel, at: origin).landing(at: drag.point, travel: drag.travel, lit: .top) { layout(pad, panel, at: $0) }
        }
        drag.follow(along(6))
        #expect(!drag.hasMoved(beyond: 6))
        drag.follow(along(8))
        let first = try #require(landing(drag))
        #expect(drag.hasMoved(beyond: 6) && first.edge == .top && first.position == nil)
        drag.follow(along(25))
        let moved = try #require(landing(drag))
        #expect(moved.edge == .top && abs(moved.layout.slot.minX - top.slot.minX - 25) < 0.01)
        drag.follow(drag.point)
        #expect(landing(drag, .trackpad)?.position == moved.position)
        drag.follow(along(23))
        let back = try #require(landing(drag, .trackpad))
        #expect(back.edge == .top && back.position == nil)

        var direct = ToolbarDrag(at: grip)
        direct.follow(along(24))
        #expect(landing(direct)?.position != nil)
    }

    @Test func aStillFingerJustInsideTheOutlineStaysInside() {
        let bottom = layout(.phone, at: .init(edge: .bottom)), top = layout(.phone, at: .init(edge: .top))
        let point = CGPoint(x: top.slot.midX, y: (top.slot.maxY + SessionLayout.nearness).nextDown)
        var drag = ToolbarDrag(at: ToolbarShape(of: bottom.bar, edge: .bottom).handle)
        drag.follow(point)
        #expect(drag.point == point)
        let outline = bottom.landing(at: drag.point, travel: drag.travel, lit: nil) { layout(.phone, at: $0) }
        #expect(outline?.edge == .top)
    }

    private static let row = CGRect(x: 12, y: 60, width: 645, height: SessionLayout.thickness)
    private static let column = CGRect(x: 605, y: 90, width: SessionLayout.thickness, height: 760)

    /// A corner of the toolbar as it is laid out, turned to where it is seen.
    private func turned(_ point: CGPoint, with shape: ToolbarShape, isUpright: Bool) -> CGPoint {
        let angle = shape.turn(from: isUpright) * .pi / 180, (x, y) = (point.x - shape.handle.x, point.y - shape.handle.y)
        return CGPoint(x: shape.handle.x + x * cos(angle) - y * sin(angle), y: shape.handle.y + x * sin(angle) + y * cos(angle))
    }

    @Test func thePillAndTheBarNeverShareTheMoreButton() {
        for kept in [ToolbarButton.more, .nothing, .panels] {
            for transfer in [true, false] where kept != .more || !transfer {
                let contents = ToolbarContents(keptButton: kept, isTransferring: transfer)
                let more = CGFloat(46)..<CGFloat(90)
                for length in [contents.pillLength, 138, 182, 200, 369, 182, contents.pillLength] {
                    let visible = contents.revealedButtons(length: length, beneathPill: true)
                    if transfer || kept == .more {
                        #expect(!visible.overlaps(more))
                    } else if length >= 138 {
                        #expect(visible.overlaps(more))
                    }
                    if kept == .panels { #expect(visible.upperBound <= length - 48) }
                    if length >= 182 { #expect(visible.contains(110)) }
                }
                #expect(contents.revealedButtons(length: 370, beneathPill: false).overlaps(more))
            }
        }
    }

    @Test(arguments: [true, false]) func theEmptyPillKeepsItsEdgeAfterATransfer(_ isLeftToRight: Bool) {
        let device = isLeftToRight ? Device.phone : Device.phone.fromRightToLeft
        for edge in DisplayEdge.allCases {
            var previous: CGPoint?
            for active in [true, false] {
                let contents = ToolbarContents(keptButton: .nothing, isTransferring: active)
                let place = layout(device, at: .init(edge: edge), collapsed: true, contents: contents)
                let shape = ToolbarShape(of: place.bar, edge: place.edge, isLeftToRight: isLeftToRight)
                #expect(place.edge == edge)
                #expect(shape.turn(from: edge.isVertical) == 0)
                #expect(shape.length == contents.pillLength)
                #expect(shape.frame(isUpright: edge.isVertical, length: shape.length) == place.bar)
                let bar = place.bar
                let handle = edge.isVertical ? CGRect(x: bar.minX, y: bar.maxY - 46, width: 52, height: 46)
                    : CGRect(x: isLeftToRight ? bar.maxX - 46 : bar.minX, y: bar.minY, width: 46, height: 52)
                #expect(shape.handleFrame == handle)
                if let previous { #expect(shape.handle == previous) }
                previous = shape.handle
            }
        }
    }

    @Test(arguments: [true, false]) func theHandleTurnsWithItsTouchTarget(_ isLeftToRight: Bool) {
        var shape = ToolbarShape(handle: CGPoint(x: 200, y: 300), length: 94, isUpright: false, isLeftToRight: isLeftToRight)
        for angle in [CGFloat(0), 30, 45, 90, 45, 30, 0] {
            shape.angle = angle
            for upright in [true, false] {
                let inside = turned(CGPoint(x: 221, y: 321), with: shape, isUpright: upright)
                #expect(shape.containsHandle(inside))
            }
            if angle == 45 {
                let sign: CGFloat = isLeftToRight ? 1 : -1
                #expect(!shape.containsHandle(CGPoint(x: 200 - sign * 22, y: 278)))
                #expect(shape.containsHandle(CGPoint(x: 200 - sign * 28, y: 300)))
                #expect(shape.containsHandle(CGPoint(x: 200, y: 274)))
            }
        }
    }

    @Test(arguments: [true, false]) func atRestTheShapeIsTheToolbar(_ isLeftToRight: Bool) {
        for frame in [Self.row, Self.column] {
            let shape = ToolbarShape(of: frame, edge: frame == Self.column ? .right : .bottom, isLeftToRight: isLeftToRight), isUpright = frame == Self.column
            #expect(shape.frame(isUpright: isUpright, length: shape.shownLength(shortest: 98)) == frame && shape.turn(from: isUpright) == 0)
            let end = shape.handleFrame
            #expect(isUpright ? end == CGRect(x: 605, y: 850 - ToolbarShape.handleLength, width: 52, height: ToolbarShape.handleLength)
                : end == CGRect(x: isLeftToRight ? 657 - ToolbarShape.handleLength : 12, y: 60, width: ToolbarShape.handleLength, height: 52))
        }
    }

    /// Laid out one way or the other, it is seen in the same place at every angle, so nothing jumps as a turn begins or is turned back.
    @Test(arguments: [true, false]) func itTurnsAboutTheHandle(_ isLeftToRight: Bool) {
        var shape = ToolbarShape(handle: CGPoint(x: 200, y: 300), length: 98, isUpright: false, isLeftToRight: isLeftToRight), last: CGPoint?
        for angle in stride(from: CGFloat(0), through: 90, by: 3) {
            shape.angle = angle
            let flat = shape.frame(isUpright: false, length: 98), upright = shape.frame(isUpright: true, length: 98)
            let far = turned(CGPoint(x: isLeftToRight ? flat.minX : flat.maxX, y: flat.midY), with: shape, isUpright: false)
            let same = turned(CGPoint(x: upright.midX, y: upright.minY), with: shape, isUpright: true)
            #expect(hypot(far.x - same.x, far.y - same.y) < 0.01)
            #expect(shape.shownLength(shortest: 98) == 98 && shape.containsHandle(shape.handle))
            // Up and over, never through the finger and down.
            #expect(far.y <= 300.01 && (isLeftToRight ? far.x <= 200.01 : far.x >= 199.99))
            if let last { #expect(hypot(far.x - last.x, far.y - last.y) < 5) }
            last = far
        }
    }

    @Test(arguments: [true, false]) func theButtonsStayUprightAsTheToolbarTurnsBack(_ isLeftToRight: Bool) {
        var shape = ToolbarShape(of: Self.row, edge: .bottom, isLeftToRight: isLeftToRight)
        for angle in [CGFloat(90), 60, 30, 45, 15, 0] {
            shape.angle = angle
            for vertical in [true, false] {
                let turn = shape.turn(from: vertical)
                let glyph = shape.buttonTurn(from: vertical)
                #expect(turn + (isLeftToRight ? glyph : -glyph) == 0)
            }
        }
    }

    @Test func theKeyboardRemovesTheLeftOutlineWithoutChoosingTheBottom() throws {
        let device = Device("iPhone on its side with title", 874, 402, safe: ViewInsets(top: 78, left: 62, bottom: 20, right: 62), keyboard: 180)
        let origin = ControlStripPosition(edge: .top)
        let closed = layout(device, at: origin), open = layout(device, .keyboard, at: origin)
        let point = CGPoint(x: closed.bar.minX + 22, y: device.screen.size.height - 104)
        let travel = CGSize(width: point.x - closed.bar.maxX + 23, height: point.y - closed.bar.midY)
        #expect(layout(device, at: .init(edge: .bottom)).slot.minY - point.y > SessionLayout.lead)
        #expect(point.y - layout(device, .keyboard, at: .init(edge: .bottom)).slot.maxY > SessionLayout.nearness)
        let left = try #require(closed.landing(at: point, travel: travel, lit: .top) { layout(device, at: $0) })
        #expect(left.edge == .left && left.layout.slot.contains(point))
        let cleared = open.landing(at: point, travel: travel, lit: left.edge) { layout(device, .keyboard, at: $0) }
        #expect(cleared == nil)
        let restored = closed.landing(at: point, travel: travel, lit: cleared?.edge) { layout(device, at: $0) }
        #expect(restored?.position == left.position)
    }

    @Test func aLongToolbarGoesInToTheHandleWhileItTurns() {
        var shape = ToolbarShape(of: Self.column, edge: .right), last: CGFloat = 760
        for angle in stride(from: CGFloat(90), through: 45, by: -3) {
            shape.angle = angle
            #expect(shape.shownLength(shortest: 98) <= last)
            last = shape.shownLength(shortest: 98)
        }
        #expect(abs(last - 98) < 0.01)
        shape.angle = 0
        #expect(shape.shownLength(shortest: 98) == 760)
    }

    /// The button that opened the keyboard is still under the finger.
    @Test func aToolbarAtASideStaysWhereItStartsAsTheKeyboardOpens() {
        for device in Device.all {
            for edge in [DisplayEdge.left, .right] {
                let closed = layout(device, at: .init(edge: edge)), open = layout(device, .keyboard, at: .init(edge: edge))
                guard open.edge == edge else { continue }
                #expect(open.slot.minY == closed.slot.minY && open.slot.midX == closed.slot.midX, "\(device.name) \(edge) \(open.slot) \(closed.slot)")
            }
        }
    }

    @Test func aToolbarWithSlackIsPutDownWhereItWasLetGoOf() {
        // A wide iPad has more room than the toolbar has buttons.
        let few = ToolbarContents(keyCount: 4), arrange = { layout(Device.all[9], at: $0, contents: few) }, start = arrange(.init(edge: .bottom))
        #expect(start.edge == .bottom && start.slot.width < 1352)
        let moved = start.position(at: .bottom, point: .zero, travel: CGSize(width: -100, height: 3), arrange: arrange)
        #expect(abs(arrange(moved).slot.minX - (start.slot.minX - 100)) < 0.01)
        #expect(start.position(at: .bottom, point: .zero, travel: CGSize(width: -4000, height: 0), arrange: arrange).fraction == 0)
        let side = start.position(at: .right, point: CGPoint(x: 1370, y: 500), travel: .zero, arrange: arrange)
        #expect(side.edge == .right && abs(arrange(side).slot.midY - 500) < 0.01)
        // Without any it is where it has to be.
        #expect(layout(.phone).position(at: .top, point: CGPoint(x: 10, y: 120), travel: .zero) { layout(.phone, at: $0) } == ControlStripPosition(edge: .top))
        #expect(ControlStripPosition(edge: .top, fraction: .nan) == ControlStripPosition(edge: .top))
    }

    @Test(arguments: Device.all, DisplayEdge.allCases)
    fileprivate func whatOpensBesideAButtonIsNextToIt(_ device: Device, edge: DisplayEdge) {
        let layout = layout(device, .trackpad, at: .init(edge: edge)), size = CGSize(width: 180, height: 60)
        for point in [CGPoint(x: layout.slot.minX + 22, y: layout.slot.minY + 22), CGPoint(x: layout.slot.maxX - 22, y: layout.slot.maxY - 22)] {
            let centre = layout.centre(beside: CGRect(x: point.x - 22, y: point.y - 22, width: 44, height: 44), size: size)
            let frame = CGRect(x: centre.x - 90, y: centre.y - 30, width: 180, height: 60)
            guard layout.desktop.width >= 196, layout.desktop.height >= 76, let panel = layout.panel else { continue }
            let isBeside = panel.minX >= layout.desktop.maxX || panel.maxX <= layout.desktop.minX
            #expect((isBeside ? layout.desktop.union(panel) : layout.desktop).contains(frame) && !frame.intersects(layout.slot))
            // As near to a toolbar at a side whether a panel is between it and the desktop or not.
            if layout.edge.isVertical { #expect(layout.edge == .right ? layout.slot.minX - frame.maxX <= 24 : frame.minX - layout.slot.maxX <= 24, "\(device.name)") }
        }
    }
}

@Suite struct CoveredAreaTests {
    private let shut = CoveredArea.Screen(size: CGSize(width: 466, height: 678), isFullScreen: false)
    private let camera = [CGRect(x: 400, y: 29, width: 37, height: 37)], grown = [CGRect(x: 400, y: 29, width: 37, height: 120)]
    private let clock = [CGRect(x: 382, y: 0, width: 84, height: 174)]

    @Test func theFirstReportCountsAtOnce() {
        var area = CoveredArea()
        let wait = area.report(clock, on: shut)
        #expect(wait == nil && area.regions == clock && area.least == clock)
        // iOS 26 says nothing.
        let silence = area.report(nil, on: shut)
        #expect(silence == nil && area.regions == nil)
    }

    /// The island grows for a call. The toolbar gives way once it has stayed, and the desktop never.
    @Test func whatGrowsCountsOnceItHasLasted() {
        var area = CoveredArea()
        _ = area.report(camera, on: shut)
        let wait = area.report(grown, on: shut)
        #expect(wait == CoveredArea.growth && area.regions == camera)
        area.settle()
        #expect(area.regions == grown && area.least == camera && area.pending == nil)
        let after = area.report(camera, on: shut)
        #expect(after == CoveredArea.shrinkage && area.regions == grown)
        area.settle()
        #expect(area.regions == camera)
    }

    private static let turned = CoveredArea.Screen(size: CGSize(width: 678, height: 466), isFullScreen: false)
    private let turnedCamera = [CGRect(x: 29, y: 400, width: 37, height: 37)]

    /// Behind another app the system tells of its pictures for the app switcher: turned, and without the island.
    @Test func whatIsReportedBehindAnotherAppMovesNothing() {
        var area = CoveredArea()
        _ = area.report(grown, on: shut)
        for (regions, screen) in [(camera, shut), (turnedCamera, Self.turned), (camera, Self.turned), (camera, shut)] {
            let wait = area.report(regions, on: screen, isInFront: false)
            area.settle()
            #expect(wait == nil && (screen != shut || area.regions == grown && area.least == grown))
        }
        _ = area.report(turnedCamera, on: Self.turned, isInFront: false)
        let same = area.report(grown, on: shut)
        #expect(same == nil && area.regions == grown && area.least == grown)
    }

    /// Opened or turned with Control Center over the app, it is laid out for the new screen at once.
    @Test func anotherScreenBehindAnotherAppHasItsOwn() {
        var area = CoveredArea()
        _ = area.report(camera, on: shut)
        _ = area.report(camera, on: Self.turned, isInFront: false)
        _ = area.report(turnedCamera, on: Self.turned, isInFront: false)
        #expect(area.regions == turnedCamera)
        let after = area.report(turnedCamera, on: Self.turned)
        #expect(after == nil && area.regions == turnedCamera && area.least == turnedCamera)
        // What it said behind the other app may have been without the camera.
        _ = area.report([], on: shut, isInFront: false)
        let front = area.report(camera, on: shut)
        #expect(front == nil && area.regions == camera && area.least == camera)
        // One that starts there has nothing else to go by.
        var new = CoveredArea()
        _ = new.report(turnedCamera, on: Self.turned, isInFront: false)
        #expect(new.regions == turnedCamera)
        let first = new.report(camera, on: shut)
        #expect(first == nil && new.regions == camera && new.least == camera)
    }

    /// Nobody has seen the toolbar under the island yet.
    @Test func whatGrewMeanwhileCountsAtOnce() {
        var area = CoveredArea()
        _ = area.report(camera, on: shut)
        _ = area.report(camera, on: shut, isInFront: false)
        let back = area.report(grown, on: shut)
        #expect(back == nil && area.regions == grown && area.least == camera && area.pending == nil)
        // From then on it waits as ever.
        let less = area.report(camera, on: shut)
        #expect(less == CoveredArea.shrinkage && area.regions == grown)
    }

    @Test func whatLastsAMomentMovesNothing() {
        var area = CoveredArea()
        _ = area.report(camera, on: shut)
        _ = area.report(grown, on: shut)
        let wait = area.report(camera, on: shut)
        #expect(wait == nil && area.pending == nil)
        area.settle()
        #expect(area.regions == camera)
    }

    @Test func anotherScreenHasItsOwnFromTheStart() {
        var area = CoveredArea()
        _ = area.report(clock, on: shut)
        let wait = area.report([], on: .init(size: CGSize(width: 669, height: 951), isFullScreen: false))
        #expect(wait == nil && area.regions == [] && area.least == [])
    }

    /// From one side to the other: the size is the same, and the camera is at the other end of the other side.
    @Test func halfATurnHasItsOwnFromTheStart() {
        let side = CoveredArea.Screen(size: CGSize(width: 678, height: 466), isFullScreen: true)
        let left = [CGRect(x: 29, y: 29, width: 37, height: 37)], right = [CGRect(x: 612, y: 400, width: 37, height: 37)]
        var area = CoveredArea()
        _ = area.report(left, on: side)
        let wait = area.report(right, on: side)
        #expect(wait == nil && area.pending == nil && area.regions == right && area.least == right)
    }

    /// Full screen puts the clock away: the same screen, with less in its column.
    @Test func fullScreenWaitsLikeAnyOtherChange() {
        var area = CoveredArea()
        _ = area.report(clock, on: shut)
        let wait = area.report(camera, on: .init(size: shut.size, isFullScreen: true))
        #expect(wait == CoveredArea.shrinkage && area.regions == clock)
        area.settle()
        #expect(area.regions == camera && area.least == camera)
    }
}

@Suite struct DuoClearanceTests {
    @Test(arguments: [82.0, 174.0])
    func aBottomToolbarLeavesRoomForTheHandleBelowTheClock(end: Double) throws {
        var screen = Device.shutDuo.screen
        screen.hasTallPanels = true
        screen.column?.free = end..<666
        for height: Double? in [nil, 50, 1500] {
            screen.bottomPanel = .init(content: .spaces, height: height)
            let page = SessionLayout(screen, panel: .page, position: .init(edge: .bottom), contents: mac, hasAppRow: true)
            let frame = try #require(page.panel)
            let range = try #require(page.panelHeights)
            #expect(range.contains(screen.size.height - frame.minY))
            #expect(page.slot.minY >= end && frame.minY > page.slot.maxY)
            #expect(page.desktop.minY >= screen.safe.top && page.desktop.height >= 120)
            #expect(page.desktop.maxX <= 382 || page.desktop.minY >= end)
            #expect(!page.desktop.covers(page.slot))
        }
    }

    @Test(arguments: [DisplayEdge.left, .right])
    func theHandleKeepsThePlainTrackpadAtLeastAsTall(edge: DisplayEdge) throws {
        var screen = Device.shutDuo.screen
        screen.hasTallPanels = true
        screen.padContent = .trackpad
        let place = ControlStripPosition(edge: edge)
        let before = SessionLayout(screen, panel: .trackpad, position: place, contents: mac)
        screen.bottomPanel = .init(content: .trackpad, height: nil)
        let after = SessionLayout(screen, panel: .trackpad, position: place, contents: mac)
        let old = try #require(before.panel).height - 16
        let new = try #require(after.panel).height - 16 - SessionLayout.heightHandleInset
        #expect(before.edge == edge && after.edge == edge)
        #expect(new >= old)
        #expect(after.desktop.height >= 120 && !after.desktop.covers(after.slot))
    }

    @Test(arguments: [false, true])
    func draggingTheBottomPanelProtectsTheDesktopAndTheApps(fullScreen: Bool) throws {
        var screen = Device.shutDuo.screen
        screen.hasTallPanels = true
        screen.column?.free = 82..<666
        screen.isFullScreen = fullScreen
        if fullScreen { screen.safe.top = 0 }
        for edge in [DisplayEdge.left, .right, .bottom, .top] {
            for content in [SessionLayout.Screen.PadContent.spaces, .appNotice] {
                for height: Double? in [nil, 50, 380, 1500] {
                    screen.bottomPanel = .init(content: content, height: height)
                    let place = ControlStripPosition(edge: edge)
                    let page = SessionLayout(screen, panel: .page, position: place, contents: mac, hasAppRow: content == .spaces)
                    let pad = SessionLayout(screen, panel: .trackpad, position: place, contents: mac, hasAppRow: content == .spaces)
                    #expect(page.panel == pad.panel)
                    let frame = try #require(page.panel)
                    let heights = try #require(page.panelHeights)
                    #expect(heights.contains(screen.size.height - frame.minY))
                    #expect(!frame.covers(page.slot) && !frame.covers(page.desktop))
                    #expect(page.desktop.height >= 120)
                    if content == .spaces {
                        let deck = frame.height - 16 - SessionLayout.heightHandleInset - SessionLayout.appRow
                            - (edge.isVertical ? 0 : DeckLayout.bottomMargin(screen.safe.bottom))
                        let cards = try #require(MacMapLayout.height(inDeckOf: deck))
                        #expect(cards >= MacMapLayout.target)
                        let usable = deck - cards - WorkspaceMapLayout.actionsHeight - 2 * WorkspaceMapLayout.rowSpacing
                        #expect(usable >= (height == nil ? 128 : 64))
                    }
                }
            }
        }
        for panel in [SessionLayout.Panel.keyboard, .more] {
            #expect(SessionLayout(screen, panel: panel, contents: mac).panelHeights == nil)
        }
        screen.size = CGSize(width: 678, height: 466)
        #expect(SessionLayout(screen, panel: .trackpad, contents: mac).panelHeights == nil)
    }


    @Test func theInlineAppsActionsLeaveAUsableTrackpad() throws {
        let deck = DeckLayout(in: ViewSize(width: 366, height: 109), mapHeight: WorkspaceMapLayout.actionsHeight, inlineActions: true)
        let pad = try #require(deck.trackpadRegions.first)
        #expect(deck.keys.height == 44)
        #expect(pad.y == 45 && pad.height == 64)
        #expect(deck.keys.maxY < pad.y)
        let short = DeckLayout(in: ViewSize(width: 366, height: 108), mapHeight: WorkspaceMapLayout.actionsHeight, inlineActions: true)
        #expect(short.trackpadRegions.isEmpty)
    }

    @Test(arguments: [DisplayEdge.left, .right], [true, false])
    func aClockOnlyTakesTheCornerItCovers(side: DisplayEdge, showsClock: Bool) throws {
        for size in [CGSize(width: 951, height: 669), CGSize(width: 669, height: 951)] {
            let right = side == .right
            let safe = ViewInsets(top: showsClock ? 54 : 0, left: right ? 0 : 84, bottom: 34, right: right ? 84 : 0)
            let clock = CGRect(x: right ? size.width - 75 : 9, y: 18, width: 66, height: 106)
            let hinge: Range<CGFloat>? = size.width > size.height ? 455.5..<495.5 : nil
            for fold in [nil, hinge] {
                var screen = SessionLayout.Screen(size: size, safe: safe, isFullScreen: !showsClock, fold: fold, keyboard: 260, isLeftToRight: right)
                screen.useInnerDisplay(occlusions: showsClock ? [clock] : [])
                #expect(screen.column == nil && screen.safe.left == 0 && screen.safe.right == 0)
                for edge in [DisplayEdge.left, .right, .bottom, .top] {
                    let position = ControlStripPosition(edge: edge)
                    let pane = SessionLayout.displayPanes(on: screen, position: position, contents: mac).size
                    for kind in [SessionLayout.Panel.trackpad, .page, .more] {
                        let layout = SessionLayout(screen, panel: kind, position: position, contents: mac, hasAppRow: true)
                        let panel = try #require(layout.panel)
                        #expect(!panel.covers(layout.slot) && !panel.covers(layout.desktop))
                        for frame in [layout.desktop, layout.slot, panel] {
                            #expect(frame.minY >= safe.top)
                            if showsClock { #expect(!frame.covers(clock)) }
                            if let fold { #expect(frame.maxX <= fold.lowerBound || frame.minX >= fold.upperBound) }
                        }
                        var changed = screen
                        changed.aspect = layout.desktop.width / layout.desktop.height
                        #expect(SessionLayout.displayPanes(on: changed, position: position, contents: mac).size == pane)
                    }
                    let alone = SessionLayout(screen, panel: nil, position: position, contents: mac)
                    if !showsClock { #expect(alone.desktop.width == size.width - (edge.isVertical ? 68 : 0)) }
                }
            }
        }
    }

    @Test func theOuterDisplayUsesTheWidthBelowTheCameraOnlyWhenItHelps() {
        var screen = Device.shutDuo.screen
        screen.column?.free = 83..<666
        screen.hasTallPanels = true
        screen.safe.top = 0
        screen.isFullScreen = true
        let left = ControlStripPosition(edge: .left)
        let wide = SessionLayout(screen, panel: .page, position: left, contents: mac, hasAppRow: true)
        #expect(wide.desktop.minY >= 83 && wide.desktop.maxX == screen.size.width)
        #expect(wide.showsAppRow && !wide.slot.covers(wide.desktop))
        screen.aspect = 0.7
        let tall = SessionLayout(screen, panel: .trackpad, position: left, contents: mac)
        #expect(tall.desktop.minY == 0 && tall.desktop.maxX == 382)
    }

    @Test func theUpperPaneInLaptopPoseKeepsItsTitleAndClock() {
        var screen = SessionLayout.Screen(size: CGSize(width: 951, height: 320), safe: ViewInsets(top: 54, left: 84))
        screen.useInnerDisplay(occlusions: [CGRect(x: 10, y: 16, width: 60, height: 90)])
        #expect(screen.dockedInsets == ViewInsets(top: 54, left: 70))
        screen.aspect = 5
        #expect(screen.dockedInsets == ViewInsets(top: 106))
        screen.useInnerDisplay(occlusions: [])
        #expect(screen.dockedInsets == ViewInsets(top: 54))
    }

    @Test func thePadGetsShorterOnlyWhenTheDesktopCanGrow() throws {
        var screen = Device.shutDuo.screen
        screen.hasTallPanels = true
        screen.safe.top = 0
        screen.column?.free = 82..<666
        let left = ControlStripPosition(edge: .left)
        func make(_ collapsed: Bool = false) -> SessionLayout {
            SessionLayout(screen, panel: screen.padContent == .spaces ? .page : .trackpad, position: left,
                          collapsed: collapsed, contents: mac, hasAppRow: screen.padContent != .trackpad)
        }
        screen.padContent = .spaces
        let wide = make()
        #expect(wide.desktop.width == 398 && wide.panel?.height == wide.basePanelHeight)
        let collapsed = make(true)
        #expect(collapsed.desktop.width == 466 && !collapsed.desktop.covers(collapsed.bar))
        #expect(try #require(collapsed.panel).height >= 16 + 50 + 72 + 56 + 64)
        screen.column?.free = 174..<666
        let titled = make()
        #expect(titled.desktop.minY >= 174 && titled.panel?.height == 258)
        screen.padContent = .trackpad
        screen.aspect = 932.0 / 1752
        let tall = make()
        #expect(tall.desktop.height == 568 && tall.panel?.height == 80)
        #expect(tall.desktop.maxX == 382 && tall.desktop.minY == 0)
        #expect(tall.slot == wide.slot)
    }

    @Test func aMissingReportOrAWindowKeepsItsMargins() {
        let safe = ViewInsets(top: 54, right: 84)
        var screen = SessionLayout.Screen(size: CGSize(width: 951, height: 669), safe: safe)
        screen.useInnerDisplay(occlusions: nil)
        #expect(screen.safe == safe)
        screen.isWindowed = true
        screen.useInnerDisplay(occlusions: [])
        #expect(screen.safe == safe)
    }
}

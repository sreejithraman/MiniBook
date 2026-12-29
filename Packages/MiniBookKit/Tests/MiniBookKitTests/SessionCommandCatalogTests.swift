// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Observation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Synchronization
import Testing
@testable import MiniBookKit

/// What each surface offers, in order, as the catalog decides it. The lists are written out in full
/// so that any change shows here.
@Suite struct SessionCommandCatalogTests {
    private typealias Catalog = SessionCommandCatalog

    /// A connected High Performance Mac with everything on: sound, two displays, quality presets,
    /// Picture in Picture, an HDR screen, remote actions and the curtain.
    private let mac = SessionCommandContext(
        desktop: .mac,
        capabilities: [.input, .controls, .devicePaste, .audio, .displayChoice, .qualityPresets, .pictureInPicture,
                       .highPerformance, .highDynamicRange, .curtain, .curtainControl, .localPicture, .sheets],
        remoteActions: [.missionControl, .lockScreen],
        canCollapseControls: true, desktopPage: .apps
    )

    /// A plain VNC server that offers only the picture and the keyboard.
    private let vnc = SessionCommandContext(desktop: .other, capabilities: [.input, .controls, .devicePaste, .localPicture, .sheets])

    private let omarchy = SessionCommandContext(
        desktop: .omarchy, capabilities: [.input, .controls, .devicePaste, .windows, .localPicture, .sheets], isDeckDocked: true
    )

    /// A toolbar with room for everything and six pinned keys.
    private let wide = ToolbarPlan(pinnedCount: 6)
    /// A phone's, with everything it can leave out in More.
    private let shortest = ToolbarPlan(showsNames: false, showsZoom: false, showsTouchMode: false, showsPaste: false, showsKeys: true, isJoined: true)

    // MARK: Availability

    @Test func theSessionSaysWhichDesktopItIs() {
        func info(_ environment: DesktopEnvironment? = nil, macKeys: Bool = false) -> SessionInfo {
            SessionInfo(backendID: BackendID.vnc, mode: .standard, remoteName: "", securityDescription: "", isTunnelled: false,
                        desktopEnvironment: environment, takesMacKeys: macKeys)
        }
        #expect(DesktopKind(info(.hyprland)) == .omarchy)
        #expect(DesktopKind(info(macKeys: true)) == .mac)
        #expect(DesktopKind(info()) == .other && DesktopKind(nil) == .other)
    }

    @Test func omarchyCommandsAreOnlyOfferedOnOmarchy() {
        for desktop in [DesktopKind.mac, .other] {
            var context = omarchy
            context.desktop = desktop
            #expect(!Catalog.isAvailable(.omarchy(.close), in: context))
            #expect(!Catalog.isAvailable(.showWindows, in: context))
            #expect(Catalog.workspaceStripActions(in: context).isEmpty)
        }
        #expect(Catalog.isAvailable(.omarchy(.close), in: omarchy))
    }

    @Test func disabledIsNotTheSameAsUnavailable() {
        var covered = mac
        covered.capabilities.remove(.sheets)
        #expect(Catalog.isAvailable(.composeText, in: covered) && !Catalog.isEnabled(.composeText, in: covered))
        #expect(!Catalog.isEnabled(.gestureGuide, in: covered))
        var watching = mac
        watching.capabilities.subtract([.input, .devicePaste])
        #expect(!Catalog.isAvailable(.composeText, in: watching) && !Catalog.isAvailable(.paste, in: watching))
        #expect(Catalog.isAvailable(.keyboardShortcuts, in: watching) && !Catalog.isEnabled(.keyboardShortcuts, in: watching))
        #expect(!Catalog.isEnabled(.key(.escape), in: watching))
        #expect(Catalog.isAvailable(.remoteAction(.lockScreen), in: watching) && !Catalog.isEnabled(.remoteAction(.lockScreen), in: watching))
        #expect(Catalog.isEnabled(.remoteAction(.lockScreen), in: mac) && Catalog.isEnabled(.omarchy(.close), in: omarchy))
        var watchingOmarchy = omarchy
        watchingOmarchy.capabilities.remove(.input)
        #expect(!Catalog.isEnabled(.omarchy(.close), in: watchingOmarchy))
        var external = mac
        external.capabilities.remove(.localPicture)
        #expect(!Catalog.isEnabled(.toggleInputMode, in: external) && !Catalog.isEnabled(.zoom, in: external))
        #expect(Catalog.isEnabled(.zoom, in: mac) && Catalog.isEnabled(.curtain, in: mac))
        var uncurtained = mac
        uncurtained.capabilities.remove(.curtainControl)
        #expect(Catalog.isAvailable(.curtain, in: uncurtained) && !Catalog.isEnabled(.curtain, in: uncurtained))
        #expect(!Catalog.isAvailable(.curtain, in: vnc))
        var sdr = mac
        sdr.capabilities.remove(.highDynamicRange)
        #expect(Catalog.isAvailable(.highDynamicRange, in: sdr) && !Catalog.isEnabled(.highDynamicRange, in: sdr))
    }

    @Test func everyCommandASurfaceShowsIsAvailable() {
        for context in [mac, vnc, omarchy] {
            let pinned = Catalog.pinnedCommands(in: context)
            let contents = ToolbarContents(desktopLength: 90, pinnedCount: pinned.count)
            let plans = [nil] + [250, 400, 1000].map { ToolbarPlan.fitting($0, contents: contents) }
            var shown = plans.flatMap { Catalog.moreMenu($0, in: context).flatMap(\.commands) }
            shown += pinned + Catalog.workspaceStripActions(in: context) + Catalog.workspaceMapActions(in: context)
            shown += [AccessoryPage.keys, .functionKeys, .moreKeys].flatMap { Catalog.keysRow($0, compact: true, in: context) }.flatMap(\.self)
            for command in shown { #expect(Catalog.isAvailable(command, in: context), "\(command.id)") }
        }
    }

    @Test func idsAreUniqueAndStable() {
        let commands: [SessionCommand] = [
            .toggleInputMode, .inputPanel, .paste, .zoom, .fullScreen, .files, .mute, .view, .quality, .composeText, .dictate, .showWindows, .showApps,
            .collapseControls, .desktopOnly, .pictureInPicture, .highDynamicRange, .curtain, .keyboardShortcuts,
            .gestureGuide, .disconnect, .pinnedKeys, .connection, .editToolbar, .desktopPage(.apps), .desktopPage(.workspaces),
        ] + ShortcutCatalog.all.map(SessionCommand.shortcut) + RemoteAction.allCases.map(SessionCommand.remoteAction)
            + [AccessoryPage.keys, .functionKeys, .moreKeys].map(SessionCommand.accessoryPage)
            + ModifierLatch.Modifier.allCases.map(SessionCommand.modifier)
            + OmarchyShortcut.allCases.map(SessionCommand.omarchy)
            + [AccessoryPage.keys, .functionKeys, .moreKeys].flatMap { Catalog.keysRow($0, compact: false, in: mac) }.flatMap(\.self)
        let unique = Array(Set(commands))
        #expect(Set(unique.map(\.id)).count == unique.count)
        #expect(SessionCommand.key(.escape).id == "key.41")
        #expect(SessionCommand.omarchy(.close).id == "omarchy.close")
        #expect(SessionCommand.remoteAction(.missionControl).id == "remote.missionControl")
    }

    // MARK: Keyboard shortcuts

    /// A Mac's do something else on Omarchy: ⌘F fills the screen, and ⇧⌘3 moves the window to workspace 3.
    @Test func eachDesktopHasItsOwnKeyboardShortcuts() {
        let macs = ShortcutCatalog.all.map(SessionCommand.shortcut)
        for desktop in [DesktopKind.mac, .other] {
            #expect(Catalog.keyboardShortcuts(for: desktop).flatMap(\.commands) == macs)
        }
        let groups = Catalog.keyboardShortcuts(for: .omarchy), commands = groups.flatMap(\.commands)
        #expect(groups.map(\.id) == ShortcutCatalog.Category.allCases.map(SessionCommandGroup.ID.shortcuts))
        #expect(commands.filter(macs.contains).map(\.title) == ["Copy", "Cut", "Paste"])
        #expect(commands.starts(with: [.omarchy(.menu), .omarchy(.apps)]))
        #expect(Set(commands.map(\.id)).count == commands.count && Set(commands.map(\.combination)).count == commands.count)
    }

    // MARK: Pinned

    @Test func eachDesktopHasItsOwnPinnedKeys() {
        #expect(Catalog.pinnedCommands(in: mac).map(\.title) == ["Escape", "Tab", "Return", "Spotlight", "Mission Control", "Screenshot"])
        #expect(Catalog.pinnedCommands(in: mac).map(\.id) == [
            "key.41", "key.43", "key.40", "system.spotlight", "system.missionControl", "screenshots.selection",
        ])
        #expect(Catalog.pinnedCommands(in: omarchy) == [
            .key(.escape), .key(.returnOrEnter), .omarchy(.apps), .omarchy(.terminal), .omarchy(.fullScreen), .omarchy(.close),
        ])
        #expect(Catalog.pinnedCommands(in: omarchy).map(\.title) == ["Escape", "Return", "Apps", "Terminal", "Full Screen", "Close Window"])
        #expect(Catalog.pinnedCommands(in: vnc) == [.key(.escape), .key(.tab), .key(.returnOrEnter)])
        for context in [mac, omarchy, vnc] {
            let commands = Catalog.pinnedCommands(in: context)
            #expect(commands.allSatisfy { $0.systemImage != nil || $0.keyCap?.isEmpty == false })
            #expect(Set(commands.map(\.pinnedIdentifier)).count == commands.count)
            var watching = context
            watching.capabilities.subtract([.input, .controls])
            #expect(Catalog.pinnedCommands(in: watching).isEmpty)
            var reconnecting = context
            reconnecting.capabilities.remove(.input)
            #expect(Catalog.pinnedCommands(in: reconnecting) == commands, "the toolbar keeps its shape")
            #expect(commands.allSatisfy { !Catalog.isEnabled($0, in: reconnecting) })
        }
    }

    @Test func theToolbarLeavesOutWhatThePageBelowItHas() throws {
        var context = mac
        context.commandsBelow = [.key(.tab), .key(.returnOrEnter), .modifier(.command)]
        #expect(Catalog.pinnedCommands(in: context).map(\.title) == ["Escape", "Spotlight", "Mission Control", "Screenshot"],
                "a keyboard without room for esc leaves it on the toolbar")
        context.pinned = [.modifier(.command), .key(.tab), .key(.escape)]
        #expect(Catalog.pinnedCommands(in: context) == [.key(.escape)])
        context.commandsBelow = []
        #expect(Catalog.pinnedCommands(in: context) == context.pinned)

        // The Apps page's own Spotlight and Mission Control are the same keys as the catalog's.
        context.pinned = nil
        context.commandsBelow = [.shortcut(MacShortcut.spotlight.shortcut), .shortcut(MacShortcut.missionControl.shortcut)]
        #expect(Catalog.pinnedCommands(in: context).map(\.title) == ["Escape", "Tab", "Return", "Screenshot"])
        context.pinned = try [.recorded(#require(RecordedShortcut(.space, modifiers: .leftCommand))), .recorded(#require(RecordedShortcut(.space, modifiers: .leftOption)))]
        #expect(Catalog.pinnedCommands(in: context) == Array(try #require(context.pinned).dropFirst()))

        // The Mac keyboard's own key for Mission Control is not Control-Up, which may do something else there.
        let controlUp = try SessionCommand.recorded(#require(RecordedShortcut(.upArrow, modifiers: .leftControl)))
        context.pinned = try [.shortcut(#require(ShortcutCatalog.shortcut(withID: "system.missionControl"))), controlUp]
        context.commandsBelow = [.shortcut(MacSystemKey.missionControl.shortcut)]
        #expect(Catalog.pinnedCommands(in: context) == [controlUp])
        var desktop = omarchy
        desktop.commandsBelow = Set(Catalog.workspaceMapActions(in: desktop))
        #expect(Catalog.pinnedCommands(in: desktop).map(\.title) == ["Escape", "Return", "Terminal"])
        // Recorded, the menu's keys do what its button does, and Close Window's may not.
        let recorded = try [OmarchyShortcut.menu, .close].map { try SessionCommand.recorded(#require(SessionCommand.omarchy($0).combination)) }
        desktop.pinned = recorded
        #expect(Catalog.pinnedCommands(in: desktop) == [recorded[1]])
    }

    @Test func keysTrimmedFromTheToolbarAreBehindTheKeysButton() {
        #expect(Catalog.foldedCommands(wide, in: mac).isEmpty)
        #expect(Catalog.foldedCommands(ToolbarPlan(pinnedCount: 4, showsKeys: true), in: mac).map(\.title) == ["Mission Control", "Screenshot"])
        #expect(Catalog.foldedCommands(ToolbarPlan(showsKeys: true), in: mac) == Catalog.pinnedCommands(in: mac))
    }

    // MARK: More

    private func flat(_ groups: [SessionCommandGroup]) -> [SessionCommand] { groups.flatMap(\.commands) }

    /// Of a Mac's actions, Mission Control is pinned.
    private let macActions: [SessionCommand] = [.remoteAction(.lockScreen), .curtain]

    @Test func moreOnAWideToolbar() {
        let groups = Catalog.moreMenu(wide, in: mac)
        #expect(groups.map(\.kind) == [.inline, .inline, .inline, .section("On the Mac"), .section("View"), .section("Controls")])
        #expect(groups.map(\.commands) == [
            [.fullScreen, .mute], [.connection, .view, .files], [.composeText], macActions,
            [.zoom, .quality, .highDynamicRange, .desktopOnly, .collapseControls, .pictureInPicture],
            [.editToolbar, .keyboardShortcuts, .gestureGuide],
        ])
    }

    @Test func moreTakesWhatAShortToolbarHasNoRoomFor() {
        #expect(Catalog.moreMenu(shortest, in: mac).map(\.commands) == [
            [.zoom, .fullScreen, .mute], [.connection, .view, .files], [.paste, .composeText], macActions,
            [.quality, .highDynamicRange, .desktopOnly, .collapseControls, .pictureInPicture],
            [.toggleInputMode, .editToolbar, .keyboardShortcuts, .gestureGuide],
        ])
    }

    /// What does the same as a pin is not offered twice, and is back once the pin goes.
    @Test func moreLeavesOutWhatIsPinnedWithinReach() {
        let missionControl = SessionCommand.remoteAction(.missionControl)
        #expect(!flat(Catalog.moreMenu(shortest, in: mac)).contains(missionControl), "behind Shortcuts it is within reach")
        var context = mac
        context.pinned = [.key(.escape)]
        #expect(flat(Catalog.moreMenu(shortest, in: context)).contains(missionControl))
        context.pinned = [.mute, .files]
        #expect(!flat(Catalog.moreMenu(wide, in: context)).contains(.mute))
        // Collapsed, the pins are out of reach but for the way to them in More.
        #expect(flat(Catalog.moreMenu(.collapsed, in: context)).contains(.mute) && flat(Catalog.moreMenu(.collapsed, in: context)).contains(.pinnedKeys))
        var desktop = omarchy
        #expect(flat(Catalog.moreMenu(shortest, in: desktop)).filter { if case .omarchy = $0 { true } else { false } } == [.omarchy(.menu), .omarchy(.float)])
        desktop.pinned = []
        #expect(flat(Catalog.moreMenu(shortest, in: desktop)).filter { if case .omarchy = $0 { true } else { false } }
            == [.omarchy(.apps), .omarchy(.terminal), .omarchy(.menu), .omarchy(.float), .omarchy(.fullScreen), .omarchy(.close)])
    }

    @Test func moreHasTheTitlesCommandsWhileTheTitleIsHidden() {
        let title: Set<SessionCommand> = [.connection, .view, .files]
        #expect(title.isSubset(of: flat(Catalog.moreMenu(shortest, in: mac))), "also while nothing is transferring")
        var shown = mac
        shown.titleCommands = title
        for plan in [nil, wide, shortest, .collapsed] {
            let more = flat(Catalog.moreMenu(plan, in: shown))
            #expect(title.isDisjoint(with: more))
            // They are not a choice of display.
            #expect(more.contains(.zoom) && more.contains(.quality))
        }
        // With one display and no other screen there is nothing to choose.
        #expect(!flat(Catalog.moreMenu(shortest, in: vnc)).contains(.view))
    }

    /// Whatever a toolbar leaves out is one menu away.
    @Test func everyLengthKeepsEveryCommandInReach() {
        for (context, desktopLength) in [(mac, 118.0), (omarchy, 130), (vnc, nil)] as [(SessionCommandContext, CGFloat?)] {
            let pins = Catalog.pinnedCommands(in: context)
            let contents = ToolbarContents(desktopLength: desktopLength, pinnedCount: pins.count, hasPaste: true)
            for plan in [ToolbarPlan.collapsed] + stride(from: 290.0, through: 1400, by: 10).map({ ToolbarPlan.fitting($0, contents: contents) }) {
                let more = flat(Catalog.moreMenu(plan, in: context))
                #expect(plan.showsTouchMode != more.contains(.toggleInputMode))
                #expect(plan.showsPaste != more.contains(.paste))
                #expect(more.contains(.zoom), "the presets have no other place")
                #expect((plan.showsKeys || plan.pinnedCount == pins.count) != more.contains(.pinnedKeys))
                #expect(Set(more).count == more.count && !more.contains(Catalog.moreExit))
            }
        }
    }

    @Test func onlyTitleFilesReplacesTheTransferSummaryInMore() {
        var context = mac
        for hasTitle in [false, true] {
            context.titleCommands = hasTitle ? [.files] : []
            for transferring in [false, true] {
                context.isTransferring = transferring
                for pinned in [false, true] {
                    context.pinned = pinned ? [.files] : []
                    let row = Catalog.commandsOnKeysRow(.keys, compact: true, hasShortcuts: pinned, in: context)
                    for plan in [wide, shortest, nil] {
                        let commands = flat(Catalog.moreMenu(plan, in: context, onKeysRow: row))
                        #expect(commands.count { $0 == .files } == (hasTitle ? 0 : 1))
                    }
                }
            }
        }
    }

    @Test func passwordsAreInMoreWhereverTheyCanBeTyped() {
        var demo = mac
        demo.capabilities.remove(.devicePaste)
        #expect(!Catalog.offersPasswords(in: demo) && !flat(Catalog.moreMenu(shortest, in: demo)).contains(.paste))
        for var context in [mac, omarchy, vnc, demo] {
            let supported = context.capabilities.contains(.devicePaste)
            #expect(Catalog.offersPasswords(in: context) == supported)
            for page in [AccessoryPage.keys, .functionKeys, .moreKeys] {
                context.accessoryPage = page
                for pinned in [true, false] {
                    context.pinned = pinned ? [.paste] : []
                    for wideRow in [false, true] {
                        let grid = wideRow && !Catalog.pinsBesideKeysRow(page, in: context).isEmpty
                        let row = Catalog.commandsOnKeysRow(page, compact: !wideRow, hasShortcuts: grid, in: context)
                        let menu = flat(Catalog.moreMenu(nil, in: context, onKeysRow: row))
                        #expect(menu.contains(.paste) == (supported && page != .keys && !(wideRow && pinned)))
                    }
                }
            }
        }
    }

    @Test func aWindowAndTheUpperPaneAreAlwaysFullScreen() {
        var windowed = mac
        windowed.isWindowed = true
        #expect(!flat(Catalog.moreMenu(wide, in: windowed)).contains(.fullScreen))
        var docked = mac
        docked.isDeckDocked = true
        #expect(!flat(Catalog.moreMenu(wide, in: docked)).contains(.fullScreen))
    }

    @Test func moreOnTheKeysRowHasTheOtherPages() {
        let more = flat(Catalog.moreMenu(nil, in: mac))
        #expect(more.contains(.accessoryPage(.functionKeys)) && more.contains(.accessoryPage(.moreKeys)) && !more.contains(.accessoryPage(.keys)))
        #expect(more.contains(.pinnedKeys) && more.contains(.toggleInputMode))
        #expect(!flat(Catalog.moreMenu(nil, in: mac, hasKeyPages: false)).contains(.accessoryPage(.functionKeys)))
        #expect(!flat(Catalog.moreMenu(shortest, in: mac)).contains(.accessoryPage(.functionKeys)))
    }

    /// Those the pages of the keys row have, for wherever that row is not.
    @Test func everyKeyOfTheKeysRowIsAmongAllKeyboardShortcuts() {
        let listed = Set(Catalog.keyPages.flatMap(\.keys))
        let rows = [AccessoryPage.functionKeys, .moreKeys].flatMap { Catalog.keysRow($0, compact: true, in: mac) }.flatMap(\.self)
        for case .key(let key) in rows { #expect(listed.contains(.key(key)), "\(key)") }
    }

    @Test func groupsKeepTheirIdentityAsCommandsComeAndGo() {
        var titled = mac
        titled.titleCommands = [.connection]
        let before = Catalog.moreMenu(shortest, in: titled), after = Catalog.moreMenu(shortest, in: mac)
        #expect(before != after && before.map(\.id) == after.map(\.id))
        #expect(after.map(\.id) == [.main, .session, .text, .computer, .shown, .tools])
    }

    @Test func moreOnAPlainVNCServerHasNoComputerSection() {
        #expect(Catalog.moreMenu(wide, in: vnc).map(\.commands) == [
            [.fullScreen], [.connection, .files], [.composeText], [.zoom, .desktopOnly], [.editToolbar, .keyboardShortcuts, .gestureGuide],
        ])
    }

    @Test func watchingOnlyOffersNothingToSend() {
        var watching = vnc
        watching.capabilities = [.localPicture, .sheets]
        let more = flat(Catalog.moreMenu(ToolbarPlan(showsPaste: false, showsModifiers: false), in: watching))
        #expect(more == [.fullScreen, .connection, .files, .zoom, .desktopOnly, .keyboardShortcuts, .gestureGuide])
        #expect(!Catalog.isEnabled(.keyboardShortcuts, in: watching) && !Catalog.offersPasswords(in: watching))
    }

    @Test func dictateFollowsComposeTextWhereSpeechCanBeTyped() {
        var dictating = vnc
        dictating.capabilities.formUnion([.dictation, .dictationControl])
        let more = flat(Catalog.moreMenu(wide, in: dictating))
        #expect(more.firstIndex(of: .dictate) == more.firstIndex(of: .composeText).map { $0 + 1 })
        #expect(Catalog.isEnabled(.dictate, in: dictating))
        dictating.capabilities.remove(.dictationControl)
        #expect(Catalog.isAvailable(.dictate, in: dictating) && !Catalog.isEnabled(.dictate, in: dictating))
        #expect(!Catalog.isAvailable(.dictate, in: vnc))
    }

    @Test func aMacsAppsPageHasShowAppsAndOmarchyShowWindows() {
        var apps = vnc
        apps.desktop = .mac
        apps.capabilities.insert(.apps)
        #expect(flat(Catalog.moreMenu(wide, in: apps)).contains(.showApps) && !flat(Catalog.moreMenu(wide, in: apps)).contains(.showWindows))
        #expect(flat(Catalog.moreMenu(wide, in: omarchy)).contains(.showWindows))
        #expect(Catalog.workspaceStripActions(in: apps).isEmpty)
    }

    // MARK: Menu bar

    @Test func theMenuBarHasWhatEverySessionHasInPlace() {
        let always: [[SessionCommand]] = [
            [.desktopOnly, .fullScreen, .collapseControls],
            [.toggleInputMode, .inputPanel, .editToolbar, .composeText],
            [.zoom],
            [.files, .mute],
            [.disconnect],
        ]
        #expect(Catalog.menuBarSession(in: nil) == always)
        var watching = omarchy
        watching.capabilities = [.localPicture, .sheets]
        #expect(Catalog.menuBarSession(in: watching) == always)
        #expect(Catalog.menuBarComputer(in: watching).isEmpty)
    }

    @Test func theMenuBarAddsWhatASessionOffers() {
        var dictating = mac
        dictating.capabilities.formUnion([.dictation, .dictationControl])
        #expect(Catalog.menuBarSession(in: dictating) == [
            [.desktopOnly, .fullScreen, .collapseControls],
            [.toggleInputMode, .inputPanel, .editToolbar, .composeText, .dictate, .paste],
            [.zoom],
            [.view, .quality, .highDynamicRange, .pictureInPicture, .files, .mute],
            [.disconnect],
        ])
    }

    /// More says why the curtain cannot be used, and the menu bar leaves it out.
    @Test func theMenuBarsMacMenuHasTheCurtainOnlyWhereItCanBeUsed() {
        let actions: [SessionCommand] = [.remoteAction(.missionControl), .remoteAction(.lockScreen)]
        #expect(Catalog.menuBarComputer(in: mac) == actions + [.curtain])
        var other = mac
        other.capabilities.remove(.curtainControl)
        #expect(Catalog.menuBarComputer(in: other) == actions)
        other.whenConnected = .curtainControl
        #expect(Catalog.menuBarComputer(in: other) == actions + [.curtain], "it stays while a dropped connection comes back")
    }

    // MARK: Keys row

    @Test func theKeysPageKeepsModifiersAndPasteTogetherBeforePagingArrows() {
        let arrows: [SessionCommand] = [.key(.leftArrow), .key(.downArrow), .key(.upArrow), .key(.rightArrow)]
        let others: [SessionCommand] = [.modifier(.control), .modifier(.option), .modifier(.shift), .modifier(.function)]
        #expect(Catalog.keysRow(.keys, compact: true, in: mac) == [
            [.key(.escape), .key(.tab), .modifier(.control), .modifier(.option), .modifier(.command), .modifier(.shift), .paste]
                + arrows + [.modifier(.function), .key(.deleteBackward), .key(.deleteForward)],
        ])
        #expect(Catalog.keysRow(.keys, compact: false, in: mac) == [
            [.key(.escape), .key(.tab)] + others + [.modifier(.command)] + arrows + [.paste],
            [.key(.deleteBackward), .key(.deleteForward), .accessoryPage(.functionKeys)],
        ])
        var demo = mac
        demo.capabilities.remove(.devicePaste)
        #expect(!Catalog.keysRow(.keys, compact: false, in: demo).flatMap(\.self).contains(.paste))
    }

    @Test func theOtherPagesStartWithTheWayBack() {
        let functions: [SessionCommand] = [
            .key(.f1), .key(.f2), .key(.f3), .key(.f4), .key(.f5), .key(.f6),
            .key(.f7), .key(.f8), .key(.f9), .key(.f10), .key(.f11), .key(.f12),
        ]
        #expect(Catalog.keysRow(.functionKeys, compact: false, in: mac) == [[.accessoryPage(.keys)], functions])
        #expect(Catalog.keysRow(.functionKeys, compact: true, in: mac) == [[.accessoryPage(.keys)] + functions])
        let more = Catalog.keysRow(.moreKeys, compact: false, in: mac)
        #expect(more == [
            [.accessoryPage(.keys)],
            [.key(.home), .key(.end), .key(.pageUp), .key(.pageDown), .key(.insert)],
            [.key(.f13), .key(.f14), .key(.f15), .key(.f16), .key(.f17), .key(.f18), .key(.f19), .key(.f20)],
            [.key(.printScreen), .key(.scrollLock), .key(.pause), .key(.application), .key(.capsLock)],
            [
                .key(.keypadNumLock), .key(.keypadEqual), .key(.keypadSlash), .key(.keypadAsterisk),
                .key(.keypad7), .key(.keypad8), .key(.keypad9), .key(.keypadHyphen),
                .key(.keypad4), .key(.keypad5), .key(.keypad6), .key(.keypadPlus),
                .key(.keypad1), .key(.keypad2), .key(.keypad3),
                .key(.keypad0), .key(.keypadPeriod), .key(.keypadEnter),
            ],
        ])
        #expect(Catalog.keysRow(.moreKeys, compact: true, in: mac) == [more.flatMap(\.self)])
    }

    @Test func keysKeepTheirCapsNamesAndIdentifiers() {
        let escape = SessionCommand.key(.escape)
        #expect(escape.keyCap == "esc" && escape.title == "Escape")
        #expect(escape.stripIdentifier == "strip-escape")
        let tab = SessionCommand.key(.tab)
        #expect(tab.keyCap == "tab" && tab.systemImage == "arrow.right.to.line")
        #expect(SessionCommand.key(.leftArrow).keyCap == "" && SessionCommand.key(.leftArrow).title == "Left Arrow")
        #expect(SessionCommand.key(.f13).keyCap == "F13")
        #expect(SessionCommand.key(.keypad7).title == "Keypad 7" && SessionCommand.key(.keypad7).keyCap == "7")
        #expect(SessionCommand.key(.printScreen).keyCap == "prt sc")
        #expect(SessionCommand.key(.insert).title == "Insert (Help on a Mac)")
        let modifiers: [ModifierLatch.Modifier: String] = [
            .control: "Control", .option: "Option", .shift: "Shift", .command: "Command", .function: "Function",
        ]
        #expect(modifiers.count == ModifierLatch.Modifier.allCases.count)
        for (modifier, title) in modifiers { #expect(SessionCommand.modifier(modifier).title == title) }
    }

    @Test func commandsKeepTheirTitlesSymbolsAndIdentifiers() {
        #expect(SessionCommand.fullScreen.title(isOn: false) == "Full Screen")
        #expect(SessionCommand.fullScreen.identifier(isOn: false) == "enter-full-screen")
        #expect(SessionCommand.fullScreen.title(isOn: true) == "Exit Full Screen")
        #expect(SessionCommand.fullScreen.identifier(isOn: true) == "exit-full-screen")
        #expect(SessionCommand.fullScreen.systemImage(isOn: true) == "arrow.down.right.and.arrow.up.left")
        #expect(SessionCommand.pictureInPicture.title(isOn: true) == "Stop Picture in Picture")
        #expect(SessionCommand.pictureInPicture.systemImage(isOn: false) == "pip.enter")
        #expect(SessionCommand.mute.systemImage == "speaker.slash")
        #expect(SessionCommand.mute.systemImage(isOn: false) == "speaker.wave.2")
        #expect(SessionCommand.toggleInputMode.systemImage(isOn: true) == "hand.tap")
        #expect(SessionCommand.toggleInputMode.systemImage(isOn: false) == "cursorarrow.motionlines")
        let identifiers: [SessionCommand: String] = [
            .toggleInputMode: "toggle-input-mode", .files: "open-files", .mute: "mute-sound", .view: "view-menu",
            .quality: "quality-menu", .composeText: "compose-text", .dictate: "dictate", .showWindows: "show-windows",
            .collapseControls: "collapse-from-menu", .desktopOnly: "desktop-only", .pictureInPicture: "picture-in-picture",
            .highDynamicRange: "high-dynamic-range", .curtain: "curtain-mode", .gestureGuide: "guide-in-menu",
        ]
        for (command, identifier) in identifiers { #expect(command.identifier() == identifier) }
        #expect(SessionCommand.files.moreTitle(on: .mac) == "Files & Transfers" && SessionCommand.view.moreTitle(on: .mac) == "Displays")
        #expect(SessionCommand.desktopOnly.title == "Fit & Hide Controls")
        #expect(SessionCommand.files.title == "Files…" && SessionCommand.composeText.title == "Compose Text…")
        #expect(SessionCommand.dictate.title(isOn: false) == "Dictate" && SessionCommand.dictate.systemImage(isOn: false) == "mic")
        #expect(SessionCommand.dictate.title(isOn: true) == "Stop Dictation" && SessionCommand.dictate.systemImage(isOn: true) == "mic.slash")
        #expect(SessionCommand.showWindows.title == "Show Windows" && SessionCommand.showWindows.systemImage == "macwindow.on.rectangle")
        #expect(SessionCommand.showApps.title == "Show Apps" && SessionCommand.showApps.systemImage == "square.grid.2x2")
        #expect(SessionCommand.showApps.identifier() == "show-windows")
        #expect(SessionCommand.collapseControls.title == "Hide Controls" && SessionCommand.collapseControls.systemImage == "arrow.right.and.line.vertical.and.arrow.left")
    }

    // MARK: Workspaces

    @Test func theWorkspaceMapHasOmarchysActions() {
        let actions = Catalog.workspaceMapActions(in: omarchy)
        #expect(actions == [.omarchy(.menu), .omarchy(.apps), .omarchy(.fullScreen), .omarchy(.float), .shortcut(OmarchyShortcut.layout), .omarchy(.close)])
        #expect(actions.map(\.title) == ["Omarchy Menu", "Apps", "Full Screen", "Float Window", "Change Layout", "Close Window"])
        #expect(actions.map(\.mapIdentifier) == ["map-menu", "map-apps", "map-fullScreen", "map-float", "map-layout", "map-close"])
        #expect(Catalog.workspaceMapActions(in: mac).isEmpty)
    }

    @Test func theWorkspaceStripOffersWindowsUntilTheyAreShown() {
        #expect(Catalog.workspaceStripLeading(in: omarchy) == [.key(.escape)])
        #expect(Catalog.workspaceStripActions(in: omarchy) == [.showWindows, .omarchy(.fullScreen), .omarchy(.close), .omarchy(.menu)])
        #expect(Catalog.workspaceStripActions(in: omarchy, seesWindows: true) == [.omarchy(.fullScreen), .omarchy(.close), .omarchy(.menu)])
        var noSSH = omarchy
        noSSH.capabilities.remove(.windows)
        #expect(Catalog.workspaceStripActions(in: noSSH) == [.omarchy(.fullScreen), .omarchy(.close), .omarchy(.menu)])
        #expect(SessionCommand.omarchy(.fullScreen).stripIdentifier == "strip-fullScreen")
        #expect(SessionCommand.omarchy(.menu).stripIdentifier == "strip-menu")
        #expect(SessionCommand.showWindows.stripIdentifier == "strip-show-windows")
        #expect(SessionCommand.omarchy(.menu).systemImage == nil)
    }
}

/// The catalog as a real session drives it.
@MainActor
@Suite(.timeLimit(.minutes(10))) struct SessionCommandSessionTests {
    @Test func aConnectedMacOffersWhatItsCapabilitiesAllow() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let context = model.commandContext
        #expect(context.capabilities.isSuperset(of: [.input, .devicePaste, .highPerformance, .curtain, .localPicture, .sheets]))
        #expect(context.capabilities.contains(.audio) == model.features.audio.isAvailable)
        #expect(!context.capabilities.contains(.windows))
        #expect(context.remoteActions == [.missionControl, .appExpose, .launchpad, .showDesktop, .lockScreen])
        #expect(context.desktop == .mac)

        model.setPresentedTool(.gestureGuide)
        #expect(!model.commandContext.capabilities.contains(.sheets))
        model.setPresentedTool(nil)
    }

    @Test func theCurtainIsOfferedInHighPerformanceButUsedInStandard() async throws {
        let highPerformance = try await Fixture().connectedModel()
        defer { highPerformance.disconnect() }
        #expect(SessionCommandCatalog.isAvailable(.curtain, in: highPerformance.commandContext))
        #expect(!SessionCommandCatalog.isEnabled(.curtain, in: highPerformance.commandContext))

        var scenario = fastScenario(.standard)
        scenario.offeredModes = [.standard]
        let standard = try await Fixture([scenario], claimedModes: [.standard]).connectedModel()
        #expect(SessionCommandCatalog.isEnabled(.curtain, in: standard.commandContext))
        standard.disconnect()
        #expect(standard.phase != .connected)
        #expect(SessionCommandCatalog.isAvailable(.curtain, in: standard.commandContext))
        #expect(!SessionCommandCatalog.isEnabled(.curtain, in: standard.commandContext))
        #expect(SessionCommandCatalog.menuBarComputer(in: standard.commandContext).contains(.curtain))
        #expect(!SessionCommandCatalog.menuBarComputer(in: highPerformance.commandContext).contains(.curtain))
    }

    @Test func aViewOnlySessionShowsTheComputersActionsDisabled() async throws {
        var fixture = try Fixture()
        fixture.computer.observeOnly = true
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let action = SessionCommand.remoteAction(try #require(model.features.remoteActions.first))
        #expect(SessionCommandCatalog.moreMenu(nil, in: model.commandContext).flatMap(\.commands).contains(action))
        #expect(!SessionCommandCatalog.isEnabled(action, in: model.commandContext))
    }

    /// Omarchy's Close would arrive at a Mac as Command-W.
    @Test func anOmarchyCommandTypesNothingOnAMac() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        model.run(.omarchy(.close))
        model.run(.key(.escape))
        try await waitUntil { session.receivedInput.contains { $0.key?.key == .escape && $0.key?.phase == .up } }
        #expect(!session.receivedInput.contains { $0.key.map { $0.key != .escape } ?? false })
    }

    /// Pressed as VoiceOver does it, from what the button showed: next key, locked, off.
    @Test func aModifiersButtonGoesThroughItsThreeStates() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = try #require(fixture.backend.sessions.first)
        for modifier in [ModifierLatch.Modifier.control, .option, .command] {
            let command = SessionCommand.modifier(modifier)
            for expected in [ModifierLatch.State.oneShot, .locked, .off] {
                #expect(model.run(command, shownOn: model.isOn(command)) == .done)
                #expect(model.uiState.modifiers.state(of: modifier) == expected && model.isOn(command) == (expected != .off))
            }
        }
        try await waitUntil { session.receivedInput.compactMap(\.key).count >= 6 }
        #expect(session.receivedInput.compactMap(\.key).map(\.key)
            == [.leftControl, .leftControl, .leftOption, .leftOption, .leftCommand, .leftCommand])

        // The next key used it up since the button showed it.
        model.run(.modifier(.command))
        model.run(.key(.escape))
        #expect(!model.isOn(.modifier(.command)))
        model.run(.modifier(.command), shownOn: true)
        #expect(!model.isOn(.modifier(.command)))

        model.disconnect()
        #expect(model.run(.modifier(.command), shownOn: false) != .done && !model.isOn(.modifier(.command)))
    }

    @Test func runningACommandDoesWhatItsControlDid() async throws {
        var scenario = fastScenario()
        scenario.playsTone = true
        let fixture = try Fixture([scenario])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let mode = model.uiState.inputMode
        model.run(.toggleInputMode)
        #expect(model.uiState.inputMode != mode && model.isOn(.toggleInputMode) == (model.uiState.inputMode == .touch))
        let muted = model.isAudioMuted
        model.run(.mute)
        #expect(model.isAudioMuted != muted && model.isOn(.mute) == model.isAudioMuted)
        model.run(.mute)
        #expect(model.isAudioMuted == muted)
        model.run(.accessoryPage(.moreKeys))
        #expect(model.uiState.accessoryPage == .moreKeys)
        model.run(.files)
        #expect(model.uiState.isFilesPresented)
        model.setFilesPresented(false)
        model.run(.gestureGuide)
        #expect(model.uiState.presentedTool == .gestureGuide)
        model.setPresentedTool(nil)

        let session = try #require(fixture.backend.sessions.first)
        model.run(.key(.escape))
        try await waitUntil { session.receivedInput.contains { $0.key?.key == .escape && $0.key?.phase == .down } }
        let spotlight = try #require(SessionCommandCatalog.pinnedCommands(in: model.commandContext).first { $0.id == "system.spotlight" })
        model.run(spotlight)
        #expect(session.receivedInput.contains { $0.key?.key == .space && $0.key?.modifiers.hasCommand == true })
        model.run(.disconnect)
        #expect(model.phase != .connected)
    }

    @Test func dictateStartsAndStopsDictation() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.commandContext.capabilities.isSuperset(of: [.dictation, .dictationControl]))
        #expect(!model.isOn(.dictate))
        model.run(.dictate)
        #expect(model.dictation?.phase == .starting && model.isOn(.dictate))
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        #expect(model.commandContext.capabilities.contains(.dictationControl))
        model.run(.dictate)
        #expect(model.dictation?.phase == .finishing)
        // Stopping again would do nothing while the last words settle.
        #expect(model.isOn(.dictate) && !model.commandContext.capabilities.contains(.dictationControl))
    }

    @Test func wordsHeardDoNotRedrawTheControls() async throws {
        let engine = ManualDictation()
        var fixture = try Fixture()
        fixture.dictation = engine
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.run(.dictate)
        engine.send(.listening)
        try await waitUntil { model.dictation?.phase == .listening }
        let redraws = Mutex(0)
        withObservationTracking {
            _ = (model.commandContext, model.isOn(.dictate))
        } onChange: {
            redraws.withLock { $0 += 1 }
        }
        engine.send(.segment(DictationSegment("Meet me", isFinal: false, start: 0, end: 0.6)))
        try await waitUntil { model.dictation?.heard == "Meet me" }
        #expect(redraws.withLock { $0 } == 0)
        model.run(.dictate)
        #expect(redraws.withLock { $0 } == 1)
    }

    @Test func aMacsAppsAreOfferedOnTheirPage() async throws {
        var scenario = fastScenario()
        // Screen Sharing's own file transfer sends, but cannot browse, so SSH is offered.
        scenario.fileTransferCanBrowse = false
        var fixture = try Fixture([scenario])
        fixture.repository.setKind(.macStudio, id: fixture.computer.id)
        fixture.ssh = SSHServices(connector: ScriptedSSHConnector(ScriptedSSHConnector.Server()), hostKeys: InMemoryKnownHostsStore(),
                                  keys: SSHKeyStore(secrets: fixture.secrets))
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        func more() -> [SessionCommand] { SessionCommandCatalog.moreMenu(nil, in: model.commandContext).flatMap(\.commands) }
        #expect(!more().contains(.showApps))
        model.setDeckPage(.apps)
        #expect(model.offersWindows && more().contains(.showApps) && !more().contains(.showWindows))
        #expect(!model.isOn(.showApps))
        model.run(.showApps)
        #expect(model.isOn(.showApps))
        model.run(.showApps)
        #expect(!model.isOn(.showApps))
    }

    @Test func aSessionWithoutDictationDoesNotOfferIt() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        #expect(!model.commandContext.capabilities.contains(.dictation))
        #expect(!SessionCommandCatalog.moreMenu(nil, in: model.commandContext).flatMap(\.commands).contains(.dictate))
    }

    @Test func anOmarchyDesktopIsOmarchys() async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        let fixture = try Fixture([scenario])
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setDeckDocked(true)
        let context = model.commandContext
        #expect(context.desktop == .omarchy && context.isDeckDocked)
        #expect(SessionCommandCatalog.workspaceStripActions(in: context).contains(.omarchy(.menu)))

        let session = try #require(fixture.backend.sessions.first)
        model.run(.omarchy(.close))
        try await waitUntil { session.receivedInput.contains { $0.key?.key == .w && $0.key?.phase == .down } }
    }
}

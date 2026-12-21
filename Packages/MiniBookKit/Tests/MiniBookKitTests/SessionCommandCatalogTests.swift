// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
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
        capabilities: [.input, .devicePaste, .audio, .displayChoice, .qualityPresets, .pictureInPicture,
                       .highPerformance, .highDynamicRange, .curtain, .localPicture, .sheets],
        remoteActions: [.missionControl, .lockScreen],
        canCollapseControls: true
    )

    /// A plain VNC server that offers only the picture and the keyboard.
    private let vnc = SessionCommandContext(desktop: .other, capabilities: [.input, .devicePaste, .localPicture, .sheets])

    private let omarchy = SessionCommandContext(
        desktop: .omarchy, capabilities: [.input, .devicePaste, .windows, .localPicture, .sheets], isDeckDocked: true
    )

    /// A toolbar with room for everything, for a Mac's display picker and six pinned keys.
    private let wide = ToolbarPlan(showsDisplays: true, pinnedCount: 6)
    /// The shortest, with everything it can leave out in More.
    private let shortest = ToolbarPlan(showsNames: false, showsComputer: false, showsZoom: false, showsTouchMode: false, isJoined: true)

    // MARK: Availability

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
        var external = mac
        external.capabilities.remove(.localPicture)
        #expect(!Catalog.isEnabled(.toggleInputMode, in: external))
        var sdr = mac
        sdr.capabilities.remove(.highDynamicRange)
        #expect(Catalog.isAvailable(.highDynamicRange, in: sdr) && !Catalog.isEnabled(.highDynamicRange, in: sdr))
    }

    @Test func idsAreUniqueAndStable() {
        let commands: [SessionCommand] = [
            .toggleInputMode, .paste, .zoom, .fullScreen, .files, .mute, .view, .quality, .composeText, .dictate, .showWindows,
            .collapseControls, .desktopOnly, .pictureInPicture, .highDynamicRange, .curtain, .keyboardShortcuts,
            .gestureGuide, .disconnect, .pinnedKeys,
        ] + ShortcutCatalog.all.map(SessionCommand.shortcut) + RemoteAction.allCases.map(SessionCommand.remoteAction)
            + [AccessoryPage.keys, .functionKeys, .moreKeys].map(SessionCommand.accessoryPage)
            + ModifierLatch.Modifier.allCases.map(SessionCommand.modifier)
            + [OmarchyShortcut.menu, .apps, .fullScreen, .float, .close, .terminal].map(SessionCommand.omarchy)
            + [AccessoryPage.keys, .functionKeys, .moreKeys].flatMap { Catalog.keysRow($0, compact: false, in: mac) }.flatMap(\.self)
        let unique = Array(Set(commands))
        #expect(Set(unique.map(\.id)).count == unique.count)
        #expect(SessionCommand.key(.escape).id == "key.41")
        #expect(SessionCommand.omarchy(.close).id == "omarchy.close")
        #expect(SessionCommand.remoteAction(.missionControl).id == "remote.missionControl")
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
        #expect(Catalog.pinnedCommands(in: omarchy).map(\.title) == ["Escape", "Return", "Launcher", "Terminal", "Full Screen", "Close Window"])
        #expect(Catalog.pinnedCommands(in: vnc) == [.key(.escape), .key(.tab), .key(.returnOrEnter)])
        for context in [mac, omarchy, vnc] {
            let commands = Catalog.pinnedCommands(in: context)
            #expect(commands.allSatisfy { $0.systemImage != nil || $0.keyCap?.isEmpty == false })
            #expect(Set(commands.map(\.pinnedIdentifier)).count == commands.count)
            var watching = context
            watching.capabilities.remove(.input)
            #expect(Catalog.pinnedCommands(in: watching).isEmpty)
        }
    }

    @Test func keysTrimmedFromTheToolbarAreBehindTheKeysButton() {
        #expect(Catalog.foldedCommands(wide, in: mac).isEmpty)
        #expect(Catalog.foldedCommands(ToolbarPlan(pinnedCount: 4, showsKeys: true), in: mac).map(\.title) == ["Mission Control", "Screenshot"])
        #expect(Catalog.foldedCommands(ToolbarPlan(showsKeys: true), in: mac) == Catalog.pinnedCommands(in: mac))
    }

    // MARK: More

    private func flat(_ groups: [SessionCommandGroup]) -> [SessionCommand] { groups.flatMap(\.commands) }

    @Test func moreOnAWideToolbar() {
        let groups = Catalog.moreMenu(wide, in: mac)
        #expect(groups.map(\.kind) == [.inline, .section("On the Computer"), .inline, .section(nil)])
        #expect(flat(groups) == [
            .paste, .fullScreen, .composeText, .collapseControls, .desktopOnly, .quality, .pictureInPicture, .highDynamicRange,
            .remoteAction(.missionControl), .remoteAction(.lockScreen), .curtain,
            .keyboardShortcuts, .files, .mute,
            .gestureGuide, .disconnect,
        ])
    }

    @Test func moreTakesWhatAShortToolbarHasNoRoomFor() {
        #expect(flat(Catalog.moreMenu(shortest, in: mac)) == [
            .toggleInputMode, .paste, .fullScreen, .composeText, .collapseControls, .desktopOnly, .view, .quality,
            .pictureInPicture, .highDynamicRange,
            .remoteAction(.missionControl), .remoteAction(.lockScreen), .curtain,
            .pinnedKeys, .keyboardShortcuts, .files, .mute,
            .gestureGuide, .disconnect,
        ])
        #expect(Catalog.viewMenuIncludesZoom(shortest) && !Catalog.viewMenuIncludesZoom(wide))
        // With Zoom on the toolbar, View is only for choosing displays.
        var zoomed = shortest
        zoomed.showsZoom = true
        #expect(flat(Catalog.moreMenu(zoomed, in: mac)).contains(.view))
        #expect(!flat(Catalog.moreMenu(zoomed, in: vnc)).contains(.view))
        #expect(flat(Catalog.moreMenu(shortest, in: vnc)).contains(.view))
    }

    /// Whatever a toolbar leaves out is one menu away.
    @Test func everyRungKeepsEveryCommandInReach() {
        let contents = ToolbarContents(computerLength: 150, desktopLength: 118, hasDisplays: true, pinnedCount: 6)
        for isLaptopRow in [false, true] {
            var contents = contents
            contents.isLaptopRow = isLaptopRow
            for plan in ToolbarPlan.ladder(for: contents, vertical: false) {
                let more = flat(Catalog.moreMenu(plan, in: mac))
                #expect(plan.showsTouchMode != more.contains(.toggleInputMode))
                #expect(plan.showsZoom != Catalog.viewMenuIncludesZoom(plan))
                #expect((plan.showsZoom && plan.showsDisplays) != more.contains(.view))
                #expect((plan.showsKeys || plan.pinnedCount == 6) != more.contains(.pinnedKeys))
                #expect(Set(more).count == more.count)
            }
        }
    }

    @Test func aTransfersProgressOpensFilesInPlaceOfMore() {
        var transferring = mac
        transferring.isTransferring = true
        #expect(!flat(Catalog.moreMenu(wide, in: transferring)).contains(.files))
    }

    @Test func aWindowAndTheUpperPaneAreAlwaysFullScreen() {
        var windowed = mac
        windowed.isWindowed = true
        #expect(!flat(Catalog.moreMenu(wide, in: windowed)).contains(.fullScreen))
        var docked = mac
        docked.isDeckDocked = true
        #expect(!flat(Catalog.moreMenu(wide, in: docked)).contains(.fullScreen))
    }

    @Test func moreOnTheKeysRowHasTheToolbarsCommandsAndTheOtherPages() {
        #expect(flat(Catalog.moreMenu(nil, in: mac)) == [
            .accessoryPage(.functionKeys), .accessoryPage(.moreKeys), .toggleInputMode, .paste, .fullScreen,
            .composeText, .desktopOnly, .view, .quality, .pictureInPicture, .highDynamicRange,
            .remoteAction(.missionControl), .remoteAction(.lockScreen), .curtain,
            .keyboardShortcuts, .files, .mute,
            .gestureGuide, .disconnect,
        ])
        var functions = vnc
        functions.accessoryPage = .functionKeys
        functions.isWindowed = true
        functions.isTransferring = true
        // The transfer's progress opens Files; a window is always full screen.
        #expect(flat(Catalog.moreMenu(nil, in: functions)) == [
            .accessoryPage(.keys), .accessoryPage(.moreKeys), .toggleInputMode, .paste,
            .composeText, .desktopOnly, .view,
            .keyboardShortcuts,
            .gestureGuide, .disconnect,
        ])
        #expect(Catalog.viewMenuIncludesZoom(nil))
    }

    @Test func moreOnAPlainVNCServerHasNoComputerSection() {
        let groups = Catalog.moreMenu(wide, in: vnc)
        #expect(groups.map(\.kind) == [.inline, .inline, .section(nil)])
        #expect(flat(groups) == [.paste, .fullScreen, .composeText, .desktopOnly, .keyboardShortcuts, .files, .gestureGuide, .disconnect])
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

    @Test func moreOnOmarchyFoldedLikeALaptop() {
        #expect(flat(Catalog.moreMenu(wide, in: omarchy)) == [
            .paste, .composeText, .showWindows, .keyboardShortcuts, .files, .gestureGuide, .disconnect,
        ])
    }

    // MARK: Keys row

    @Test func theKeysPageFitsEscapeTabCommandAndTheArrowsFirstOnAPhone() {
        let arrows: [SessionCommand] = [.key(.leftArrow), .key(.downArrow), .key(.upArrow), .key(.rightArrow)]
        let others: [SessionCommand] = [.modifier(.control), .modifier(.option), .modifier(.shift), .modifier(.function)]
        #expect(Catalog.keysRow(.keys, compact: true, in: mac) == [
            [.key(.escape), .key(.tab), .modifier(.command)] + arrows + [.paste] + others + [.key(.deleteForward)],
        ])
        #expect(Catalog.keysRow(.keys, compact: false, in: mac) == [
            [.key(.escape), .key(.tab)] + others + [.modifier(.command)] + arrows + [.paste],
            [.key(.deleteForward), .accessoryPage(.functionKeys)],
        ])
        var demo = mac
        demo.capabilities.remove(.devicePaste)
        #expect(!Catalog.keysRow(.keys, compact: false, in: demo).flatMap(\.self).contains(.paste))
    }

    @Test func theOtherPagesStartWithTheWayBack() {
        let functions = SessionCommand.functionKeys.map(SessionCommand.key)
        #expect(Catalog.keysRow(.functionKeys, compact: false, in: mac) == [[.accessoryPage(.keys)], functions])
        #expect(Catalog.keysRow(.functionKeys, compact: true, in: mac) == [[.accessoryPage(.keys)] + functions])
        let more = Catalog.keysRow(.moreKeys, compact: false, in: mac)
        #expect(more.map(\.count) == [1, 5, 8, 5, 18])
        #expect(more[0] == [.accessoryPage(.keys)])
        #expect(more[1] == [.key(.home), .key(.end), .key(.pageUp), .key(.pageDown), .key(.insert)])
        #expect(more[4].first == .key(.keypadNumLock) && more[4].last == .key(.keypadEnter))
        #expect(Catalog.keysRow(.moreKeys, compact: true, in: mac) == [more.flatMap(\.self)])
    }

    @Test func keysKeepTheirCapsNamesAndIdentifiers() {
        let escape = SessionCommand.key(.escape)
        #expect(escape.keyCap == "esc" && escape.title == "Escape" && escape.identifier() == "key-Escape")
        #expect(escape.stripIdentifier == "strip-escape")
        let tab = SessionCommand.key(.tab)
        #expect(tab.keyCap == "tab" && tab.systemImage == "arrow.right.to.line")
        #expect(SessionCommand.key(.leftArrow).keyCap == "" && SessionCommand.key(.leftArrow).title == "Left Arrow")
        #expect(SessionCommand.key(.f5).identifier() == "key-F5")
        #expect(SessionCommand.key(.f13).keyCap == "F13")
        #expect(SessionCommand.key(.keypad7).title == "Keypad 7" && SessionCommand.key(.keypad7).keyCap == "7")
        #expect(SessionCommand.key(.printScreen).keyCap == "prt sc")
        #expect(SessionCommand.key(.insert).title == "Insert (Help on a Mac)")
        #expect(SessionCommand.modifier(.shift).identifier() == "modifier-shift")
        #expect(SessionCommand.accessoryPage(.functionKeys).identifier() == "accessory-page-functionKeys")
        #expect(SessionCommand.accessoryPage(.functionKeys).title == "Function Keys")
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
        #expect(SessionCommand.files.title == "Files…" && SessionCommand.composeText.title == "Compose Text…")
        #expect(SessionCommand.dictate.title(isOn: false) == "Dictate" && SessionCommand.dictate.systemImage(isOn: false) == "mic")
        #expect(SessionCommand.dictate.title(isOn: true) == "Stop Dictation" && SessionCommand.dictate.systemImage(isOn: true) == "mic.slash")
        #expect(SessionCommand.collapseControls.title == "Hide Controls" && SessionCommand.collapseControls.systemImage == "chevron.right.2")
    }

    // MARK: Workspace strip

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
@Suite(.timeLimit(.minutes(1))) struct SessionCommandSessionTests {
    @Test func aConnectedMacOffersWhatItsCapabilitiesAllow() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let context = model.commandContext
        #expect(context.capabilities.isSuperset(of: [.input, .devicePaste, .highPerformance, .curtain, .localPicture, .sheets]))
        #expect(context.capabilities.contains(.audio) == model.features.audio.isAvailable)
        #expect(!context.capabilities.contains(.windows))
        #expect(context.remoteActions == model.features.remoteActions)
        #expect(context.desktop != .omarchy)

        model.setPresentedTool(.gestureGuide)
        #expect(!model.commandContext.capabilities.contains(.sheets))
        model.setPresentedTool(nil)
    }

    @Test func runningACommandDoesWhatItsControlDid() async throws {
        let fixture = try Fixture()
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

    @Test func aSessionWithoutDictationDoesNotOfferIt() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        #expect(!model.commandContext.capabilities.contains(.dictation))
        #expect(!SessionCommandCatalog.moreMenu(nil, in: model.commandContext).flatMap(\.commands).contains(.dictate))
    }

    @Test func anOmarchyDesktopIsOmarchys() async throws {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        let model = try await Fixture([scenario]).connectedModel()
        defer { model.disconnect() }
        model.setDeckDocked(true)
        let context = model.commandContext
        #expect(context.desktop == .omarchy && context.isDeckDocked)
        #expect(SessionCommandCatalog.workspaceStripActions(in: context).contains(.omarchy(.menu)))
    }
}

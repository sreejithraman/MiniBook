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

/// What each surface offers, in order, as the catalog decides it. The lists are the ones the
/// surfaces had before the catalog, written out in full so that any change shows here.
@Suite struct SessionCommandCatalogTests {
    private typealias Catalog = SessionCommandCatalog

    /// A connected High Performance Mac with everything on: sound, two displays, quality presets,
    /// Picture in Picture, an HDR screen, remote actions and the curtain.
    private let mac = SessionCommandContext(
        desktop: .mac,
        capabilities: [.input, .devicePaste, .audio, .displayChoice, .qualityPresets, .pictureInPicture,
                       .highPerformance, .highDynamicRange, .curtain, .curtainControl, .localPicture, .sheets],
        remoteActions: [.missionControl, .lockScreen],
        canCollapseControls: true
    )

    /// A plain VNC server that offers only the picture and the keyboard.
    private let vnc = SessionCommandContext(desktop: .other, capabilities: [.input, .devicePaste, .localPicture, .sheets])

    private let omarchy = SessionCommandContext(
        desktop: .omarchy, capabilities: [.input, .devicePaste, .windows, .localPicture, .sheets], isDeckDocked: true
    )

    private func strip(_ available: Set<ControlStripAction>, width: CGFloat) -> ControlStripActions {
        ControlStripLayout(bounds: CGRect(x: 0, y: 0, width: width, height: width), position: .init(edge: .bottom),
                           collapsed: false, acceptsInput: true, windowed: false, transferring: false,
                           availableActions: available).actions
    }

    // MARK: Availability

    @Test func theMovableCommandsAreThoseTheSessionOffers() {
        #expect(Catalog.stripActions(in: vnc) == [.zoom, .files])
        #expect(Catalog.stripActions(in: mac) == Set(ControlStripAction.allCases))
        var audioOnly = vnc
        audioOnly.capabilities.insert(.audio)
        #expect(Catalog.stripActions(in: audioOnly) == [.zoom, .files, .mute])
        var quality = vnc
        quality.capabilities.insert(.qualityPresets)
        #expect(Catalog.stripActions(in: quality) == [.zoom, .files, .quality])
    }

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

    /// One display leaves View no place on the toolbar, but More's still holds the zoom commands.
    @Test func everyCommandASurfaceShowsIsAvailable() {
        #expect(Catalog.isAvailable(.view, in: vnc) && !Catalog.stripActions(in: vnc).contains(.displays))
        for context in [mac, vnc, omarchy] {
            let available = Catalog.stripActions(in: context)
            let strips = [nil, strip(available, width: 290), strip(available, width: 700)]
            var shown = strips.flatMap { Catalog.moreMenu($0, in: context).flatMap(\.commands) }
            shown += strips.compactMap(\.self).flatMap(Catalog.promotedCommands)
            shown += Catalog.inputCommands(in: context) + Catalog.workspaceStripActions(in: context)
            shown += [AccessoryPage.keys, .functionKeys, .moreKeys].flatMap { Catalog.keysRow($0, compact: true, in: context) }.flatMap(\.self)
            for command in shown { #expect(Catalog.isAvailable(command, in: context), "\(command.id)") }
        }
    }

    @Test func idsAreUniqueAndStable() {
        let commands: [SessionCommand] = [
            .toggleInputMode, .paste, .zoom, .fullScreen, .files, .mute, .view, .quality, .composeText, .dictate, .showWindows, .showApps,
            .collapseControls, .desktopOnly, .pictureInPicture, .highDynamicRange, .curtain, .keyboardShortcuts,
            .gestureGuide, .disconnect,
        ] + RemoteAction.allCases.map(SessionCommand.remoteAction)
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

    // MARK: Toolbar and laptop row

    @Test func theToolbarStartsWithTouchModeAndPaste() {
        #expect(Catalog.inputCommands(in: mac) == [.toggleInputMode, .paste])
        var demo = mac
        demo.capabilities.remove(.devicePaste)
        #expect(Catalog.inputCommands(in: demo) == [.toggleInputMode])
    }

    @Test func fullScreenIsOnTheFloatingToolbarOutsideAWindow() {
        let wide = strip(Set(ControlStripAction.allCases), width: 700)
        #expect(Catalog.viewCommands(wide, floating: true, in: mac) == [.zoom, .fullScreen])
        #expect(Catalog.viewCommands(wide, floating: false, in: mac) == [.zoom])
        var windowed = mac
        windowed.isWindowed = true
        #expect(Catalog.viewCommands(wide, floating: true, in: windowed) == [.zoom])
        let narrow = strip(Set(ControlStripAction.allCases), width: 250)
        #expect(Catalog.viewCommands(narrow, floating: true, in: mac) == [.fullScreen])
    }

    @Test func promotedCommandsKeepTheirPriorityOrder() {
        let all = Set(ControlStripAction.allCases)
        #expect(Catalog.promotedCommands(strip(all, width: 700)) == [.files, .mute, .view, .quality])
        #expect(Catalog.promotedCommands(strip(all, width: 448)) == [.files, .mute])
        #expect(Catalog.promotedCommands(strip(all, width: 300)).isEmpty)
        let laptop = ControlStripActions.laptop(width: 614, available: [.zoom, .files, .displays], acceptsInput: true, transferring: false)
        #expect(Catalog.promotedCommands(laptop) == [.files, .view])
    }

    // MARK: More

    private func flat(_ groups: [SessionCommandGroup]) -> [SessionCommand] { groups.flatMap(\.commands) }

    @Test func moreAtTheEndOfAWideToolbar() {
        let wide = strip(Set(ControlStripAction.allCases), width: 700)
        let groups = Catalog.moreMenu(wide, in: mac)
        #expect(groups.map(\.kind) == [.inline, .section("On the Computer"), .inline, .section(nil)])
        #expect(flat(groups) == [
            .composeText, .collapseControls, .desktopOnly, .pictureInPicture, .highDynamicRange,
            .remoteAction(.missionControl), .remoteAction(.lockScreen), .curtain,
            .keyboardShortcuts,
            .gestureGuide, .disconnect,
        ])
    }

    @Test func moreTakesWhatANarrowToolbarHasNoRoomFor() {
        let narrow = strip(Set(ControlStripAction.allCases), width: 290)
        #expect(narrow.inline.isEmpty)
        #expect(flat(Catalog.moreMenu(narrow, in: mac)) == [
            .composeText, .collapseControls, .desktopOnly, .view, .quality, .pictureInPicture, .highDynamicRange,
            .remoteAction(.missionControl), .remoteAction(.lockScreen), .curtain,
            .keyboardShortcuts, .files, .mute,
            .gestureGuide, .disconnect,
        ])
        #expect(Catalog.viewMenuIncludesZoom(narrow, in: mac))
        #expect(!Catalog.viewMenuIncludesZoom(strip(Set(ControlStripAction.allCases), width: 700), in: mac))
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
        #expect(Catalog.viewMenuIncludesZoom(nil, in: functions))
    }

    @Test func groupsKeepTheirIdentityAsCommandsComeAndGo() {
        var transferring = mac
        transferring.isTransferring = true
        let before = Catalog.moreMenu(nil, in: transferring), after = Catalog.moreMenu(nil, in: mac)
        #expect(before != after && before.map(\.id) == after.map(\.id))
        #expect(after.map(\.id) == [.main, .computer, .tools, .session])
        #expect(Catalog.moreMenu(nil, in: vnc).map(\.id) == [.main, .tools, .session])
    }

    @Test func moreOnAPlainVNCServerHasNoComputerSection() {
        let groups = Catalog.moreMenu(strip([.zoom, .files], width: 700), in: vnc)
        #expect(groups.map(\.kind) == [.inline, .inline, .section(nil)])
        #expect(flat(groups) == [.composeText, .desktopOnly, .keyboardShortcuts, .gestureGuide, .disconnect])
    }

    @Test func dictateFollowsComposeTextWhereSpeechCanBeTyped() {
        var dictating = vnc
        dictating.capabilities.formUnion([.dictation, .dictationControl])
        let groups = Catalog.moreMenu(strip([.zoom, .files], width: 700), in: dictating)
        #expect(flat(groups) == [.composeText, .dictate, .desktopOnly, .keyboardShortcuts, .gestureGuide, .disconnect])
        #expect(Catalog.isEnabled(.dictate, in: dictating))
        dictating.capabilities.remove(.dictationControl)
        #expect(Catalog.isAvailable(.dictate, in: dictating) && !Catalog.isEnabled(.dictate, in: dictating))
        #expect(!Catalog.isAvailable(.dictate, in: vnc))
    }

    @Test func moreOnAMacsAppsPageHasShowAppsInPlaceOfShowWindows() {
        var apps = vnc
        apps.desktop = .mac
        apps.capabilities.insert(.apps)
        let groups = Catalog.moreMenu(strip([.zoom, .files], width: 700), in: apps)
        #expect(flat(groups) == [.composeText, .showApps, .desktopOnly, .keyboardShortcuts, .gestureGuide, .disconnect])
        #expect(Catalog.workspaceStripActions(in: apps).isEmpty)
    }

    @Test func moreOnOmarchyFoldedLikeALaptop() {
        let laptop = ControlStripActions.laptop(width: 700, available: Catalog.stripActions(in: omarchy), acceptsInput: true,
                                                transferring: false, pages: 3)
        #expect(flat(Catalog.moreMenu(laptop, in: omarchy)) == [.composeText, .showWindows, .keyboardShortcuts, .gestureGuide, .disconnect])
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
        #expect(SessionCommand.files.title == "Files…" && SessionCommand.composeText.title == "Compose Text…")
        #expect(SessionCommand.dictate.title(isOn: false) == "Dictate" && SessionCommand.dictate.systemImage(isOn: false) == "mic")
        #expect(SessionCommand.dictate.title(isOn: true) == "Stop Dictation" && SessionCommand.dictate.systemImage(isOn: true) == "mic.slash")
        #expect(SessionCommand.showWindows.title == "Show Windows" && SessionCommand.showWindows.systemImage == "macwindow.on.rectangle")
        #expect(SessionCommand.showApps.title == "Show Apps" && SessionCommand.showApps.systemImage == "square.grid.2x2")
        #expect(SessionCommand.showApps.identifier() == "show-windows")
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
        #expect(context.remoteActions == [.missionControl, .appExpose, .launchpad, .showDesktop, .lockScreen])
        #expect(context.desktop == .mac)
        #expect(model.controlStripActions == SessionCommandCatalog.stripActions(in: context))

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

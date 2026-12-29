// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopSimulated
import Testing
@testable import MiniBookKit

/// The commands a person pins to the toolbar and the combinations they record: what is saved, what
/// each surface then shows, and what reaches the computer.
@MainActor
@Suite struct PinnedCommandsTests {
    private typealias Catalog = SessionCommandCatalog

    private static let connected: CommandCapabilities = [.input, .controls, .devicePaste, .audio, .localPicture, .sheets]
    private let mac = SessionCommandContext(desktop: .mac, capabilities: connected, remoteActions: [.missionControl, .showDesktop])
    private let omarchy = SessionCommandContext(desktop: .omarchy, capabilities: connected)
    private let vnc = SessionCommandContext(desktop: .other, capabilities: connected)

    private func recorded(_ key: KeyCode, _ modifiers: KeyModifiers) throws -> SessionCommand {
        .recorded(try #require(RecordedShortcut(key, modifiers: modifiers)))
    }

    private func omarchyScenario() -> SimulationScenario {
        var scenario = fastScenario()
        scenario.desktopEnvironment = .hyprland
        return scenario
    }

    private func toolbar(_ model: SessionModel) -> [SessionCommand] { Catalog.pinnedCommands(in: model.commandContext) }

    // MARK: Identifiers

    @Test func shortcutsHasOneNameAndSymbolOnEveryDesktop() {
        for desktop in DesktopKind.allCases { #expect(SessionCommand.pinnedKeys.systemImage(on: desktop) == "ellipsis.rectangle") }
        #expect(SessionCommand.pinnedKeys.title == "Shortcuts")
    }

    @Test func whatCanBePinnedComesBackFromItsIdentifier() throws {
        for context in [mac, omarchy, vnc] {
            let commands = Catalog.tray(in: context).flatMap(\.commands) + Catalog.defaultPins(for: context.desktop)
            for command in commands { #expect(SessionCommand(pinnedID: command.id) == command, "\(command.id)") }
        }
        let combination = try recorded(.k, [.leftOption, .leftCommand])
        #expect(combination.id == "recorded.option+command.14")
        #expect(SessionCommand(pinnedID: combination.id) == combination)
        #expect(SessionCommand(pinnedID: "key.62") == .key(.f5))
    }

    @Test(arguments: [
        "", "key", "key.", "key.0", "key.041", "key.-4", "key.99999999", "key.224", "key.41.1", "page.keys", "disconnect", "zoom",
        "recorded.command", "recorded.command.0", "recorded.command.227", "recorded.hyper.14", "recorded.command+option.14",
        "recorded.command+command.14", "recorded..14", "recorded.command.14.name", "macro.3",
    ])
    func anIdentifierThisVersionCannotPinIsNoCommand(_ id: String) {
        #expect(SessionCommand(pinnedID: id) == nil)
    }

    // MARK: Keys with a name

    @Test func aKeyWithNoNameCanBeNeitherOfferedNorRecorded() async throws {
        for key in [KeyCode(rawValue: 0), KeyCode(rawValue: 0x64), .leftCommand, .function, .brightnessUp] {
            #expect(!Catalog.isAvailable(.key(key), in: mac), "\(key.rawValue)")
            #expect(RecordedShortcut(key, modifiers: .leftCommand) == nil, "\(key.rawValue)")
        }
        #expect(SessionCommand.key(.k).title == "K" && SessionCommand.key(.k).keyCap == "K")
        #expect(SessionCommand.key(.deleteBackward).title == "Delete")

        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        #expect(model.run(.key(KeyCode(rawValue: 0x64))) == .unavailable)
        #expect(model.run(.key(.escape)) == .done)
        try await waitUntil { session.receivedInput.contains { $0.key?.phase == .up } }
        #expect(session.receivedInput.compactMap(\.key).allSatisfy { $0.key == .escape })
    }

    @Test func aRecordedCombinationReadsAsAMacPrintsAndSaysIt() throws {
        let all = try #require(RecordedShortcut(.space, modifiers: [.rightCommand, .leftShift, .rightOption, .leftControl, .capsLock]))
        #expect(all.symbols == "⌃⌥⇧⌘Space" && all.name(on: .mac) == "Control-Option-Shift-Command-Space")
        #expect(all.modifiers == [.leftControl, .leftOption, .leftShift, .leftCommand], "either side's key is the same combination")
        #expect(RecordedShortcut(.keypad5, modifiers: .leftCommand)?.symbols == "⌘5")
        #expect(RecordedShortcut(.keypad5, modifiers: .leftCommand)?.name(on: .mac) == "Command-Keypad 5")
        #expect(all.text(on: .mac) == all.symbols && all.text(on: .other) == all.symbols)
        #expect(all.name(on: .omarchy) == "Ctrl-Alt-Shift-Super-Space" && all.text(on: .omarchy) == all.name(on: .omarchy))
        #expect(RecordedShortcut(.printScreen, modifiers: .leftOption)?.name(on: .omarchy) == "Alt-Print", "as Omarchy's own list has it")
        let screenshot = try #require(OmarchyShortcut.more.first { $0.id == "omarchy.screenshot" })
        #expect(SessionCommand.shortcut(screenshot).shortcutTitle(on: .omarchy) == "Screenshot  Print", "a key alone")
    }

    // MARK: Results

    @Test func aFailedTransferOnMoreStillLeadsToFilesWithAFoldedPin() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setPinnedCommands([.key(.escape), .files])
        model.controls.titleOffers = [.files]
        model.controls.hasUnreviewedTransferFailure = true
        let plan = ToolbarPlan(pinnedCount: 1, showsKeys: true)
        func hasFiles() -> Bool { Catalog.moreMenu(plan, in: model.commandContext).flatMap(\.commands).contains(.files) }
        #expect(!model.marksMoreWithTransfers && !hasFiles())
        model.controls.isTitleHidden = true
        #expect(Catalog.foldedCommands(plan, in: model.commandContext) == [.files])
        #expect(model.marksMoreWithTransfers && hasFiles())
        #expect(model.run(.files) == .done)
    }

    @Test func aCommandSaysWhyItDidNothing() async throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        #expect(model.run(.key(.escape)) == .disabled, "nothing is connected yet")
        #expect(model.run(.mute) == .unavailable)
        model.start()
        try await waitUntil { model.phase == .connected }
        #expect(model.run(.omarchy(.close)) == .unavailable)
        #expect(model.run(.remoteAction(.launchpad)) == (model.features.remoteActions.contains(.launchpad) ? .done : .unavailable))
        #expect(model.run(.view) == .unavailable, "a menu acts through its items")
        #expect(model.run(.files) == .done)
        model.setFilesPresented(false)
        #expect(model.run(.composeText) == .done)
        #expect(model.run(.files) == .disabled, "the draft has the screen")
        #expect(model.run(.gestureGuide) == .disabled)
        model.setPresentedTool(nil)
        model.disconnect()
        #expect(model.run(try recorded(.k, .leftCommand)) == .disabled)
    }

    @Test func aButtonDoesOnlyWhatItSaid() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.run(.fullScreen, shownOn: false) == .done && model.uiState.isFullScreen)
        #expect(model.run(.fullScreen, shownOn: false) == .done && model.uiState.isFullScreen, "it was on already")
        #expect(model.run(.fullScreen, shownOn: true) == .done && !model.uiState.isFullScreen)
    }

    @Test func theClipboardIsReadOnlyForASessionThatCanTakeIt() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        var reads = 0
        func paste(_ text: String?) -> CommandResult {
            model.paste { reads += 1; return text.map { ($0, nil) } }
        }
        #expect(paste("hello") == .done && reads == 1)
        #expect(paste(nil) == .disabled && paste("") == .disabled && reads == 3, "nothing to paste")
        model.disconnect()
        #expect(paste("hello") == .disabled && reads == 3)
    }

    // MARK: The toolbar

    @Test func theToolbarShowsTheChosenCommandsInOrder() throws {
        var context = mac
        context.pinned = [.mute, .key(.escape), try recorded(.k, .leftCommand)]
        #expect(Catalog.pinnedCommands(in: context) == context.pinned)
        context.pinned = []
        #expect(Catalog.pinnedCommands(in: context).isEmpty)
        context.pinned = nil
        #expect(Catalog.pinnedCommands(in: context) == Catalog.defaultPins(for: .mac))
    }

    @Test func aPinnedCommandThisComputerCannotRunIsLeftOut() {
        var context = mac
        context.pinned = [.quality, .remoteAction(.launchpad), .dictate, .fullScreen, .key(.tab)]
        #expect(Catalog.pinnedCommands(in: context) == [.fullScreen, .key(.tab)])
        // A window is always full screen.
        context.isWindowed = true
        #expect(Catalog.pinnedCommands(in: context) == [.key(.tab)])
    }

    /// macOS 26 put an Applications panel in Launchpad's place, and nothing says which this Mac has.
    @Test func aMacsApplicationsAreInMoreAndCanBePinned() {
        let applications = SessionCommand.remoteAction(.launchpad)
        #expect(applications.title == "Applications" && applications.id == "remote.launchpad")
        var context = mac
        context.remoteActions = [.missionControl, .appExpose, .launchpad, .showDesktop]
        #expect(Catalog.moreMenu(ToolbarPlan(), in: context).flatMap(\.commands).contains(applications))
        #expect(Catalog.tray(in: context).first { $0.id == .computer }?.commands.contains(applications) == true)
        context.pinned = [applications]
        #expect(Catalog.pinnedCommands(in: context) == [applications])
    }

    @Test func theToolbarKeepsItsShapeWhileAConnectionComesBack() {
        var context = mac
        context.capabilities.formUnion([.dictation, .dictationControl])
        context.whenConnected = [.input, .devicePaste, .dictation]
        context.pinned = [.paste, .composeText, .dictate, .key(.tab), .mute]
        let before = Catalog.pinnedCommands(in: context)
        #expect(before == context.pinned)
        context.capabilities.subtract([.input, .devicePaste, .dictation, .dictationControl])
        #expect(Catalog.pinnedCommands(in: context) == before)
        #expect(before.filter { Catalog.isEnabled($0, in: context) } == [.mute])
        #expect(!Catalog.isAvailable(.composeText, in: context), "only the toolbar's shape is kept")
    }

    @Test func aDroppedConnectionNeitherTakesAPinNorAddsOne() async throws {
        var fixture = try Fixture([fastScenario(), fastScenario()])
        fixture.reconnection.initialDelay = .seconds(2)
        fixture.reconnection.maximumDelay = .seconds(2)
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setPictureInPictureAvailable(true)
        try await waitUntil { model.canTogglePictureInPicture }
        // Nothing here can hear speech.
        model.setPinnedCommands([.pictureInPicture, .dictate, .key(.escape)])
        let shown: [SessionCommand] = [.pictureInPicture, .key(.escape)]
        #expect(toolbar(model) == shown)
        #expect(model.hasPasteMenu && model.offersDevicePaste)
        fixture.backend.sessions[0].simulateDisconnect(.connectionLost(detail: ""))
        try await waitUntil { if case .reconnecting = model.phase { true } else { false } }
        #expect(toolbar(model) == shown)
        #expect(model.hasPasteMenu && !model.offersDevicePaste)
        #expect(shown.allSatisfy { !Catalog.isEnabled($0, in: model.commandContext) })
        try await waitUntil { model.phase == .connected }
        #expect(toolbar(model) == shown)
    }

    @Test func oneKeyIsNotFoldedIntoAButtonOfTheSameSize() {
        let contents = ToolbarContents(desktopLength: 118, pinnedCount: 1)
        for length in stride(from: 1000.0, through: 332, by: -1) {
            let plan = ToolbarPlan.fitting(length, contents: contents)
            #expect(plan.pinnedCount == 1 && !plan.showsKeys, "\(length)")
        }
        // Shortcuts has the modifiers where they have no room, and the key with them.
        #expect(ToolbarPlan.fitting(331, contents: contents).showsKeys)
    }

    /// What the keyboard or the trackpad below has is not pinned twice, and can leave nothing for Shortcuts.
    @Test(arguments: [DesktopKind.mac, .omarchy], [DeckPage.keyboard, .trackpad])
    func withEveryPinOnThePanelBelowThereIsNoShortcutsButton(_ desktop: DesktopKind, _ panel: DeckPage) async throws {
        let model = try await Fixture(desktop == .omarchy ? [omarchyScenario()] : [fastScenario()]).connectedModel()
        defer { model.disconnect() }
        #expect(model.desktopKind == desktop)
        let pins: [SessionCommand] = [.key(.tab), .key(.escape), .key(.returnOrEnter)]
        func plan(_ length: CGFloat) -> ToolbarPlan {
            ToolbarPlan.fitting(length, contents: ToolbarContents(desktopLength: 118, pinnedCount: toolbar(model).count))
        }
        model.setPinnedCommands(pins)
        model.setDeckDocked(true)
        model.setDeckPage(panel)
        #expect(model.deckPage == panel)
        model.setDockedCommands([])
        #expect(toolbar(model) == pins)
        for length: CGFloat in [296, 351, 378] { #expect(plan(length).showsKeys, "\(length)") }
        #expect(Catalog.foldedCommands(plan(296), in: model.commandContext) == pins)

        model.setDockedCommands([.key(.escape), .key(.returnOrEnter)])
        #expect(toolbar(model) == [.key(.tab)])
        #expect(plan(351).pinnedCount == 1 && !plan(351).showsKeys && plan(351).showsModifiers)

        model.setDockedCommands(Set(pins))
        #expect(toolbar(model).isEmpty)
        for length: CGFloat in [296, 351, 378, 1000] {
            #expect(!plan(length).showsKeys && plan(length).showsModifiers, "\(length)")
        }
        // The list itself is as it was left.
        model.setDockedCommands([])
        #expect(toolbar(model) == pins)
    }

    /// The keys a phone's keyboard and trackpad share are not in the row above them too.
    @Test func aPhonesSharedKeysLeaveNoShortcutsButtonOfTheirOwn() throws {
        for var context in [mac, omarchy] {
            let own = try recorded(.k, .leftCommand)
            context.pinned = [.key(.tab), own, .key(.escape), .modifier(.shift), .key(.upArrow)]
            context.commandsBelow = Catalog.sharedKeys(withTrackpad: false)
            #expect(Catalog.pinnedCommands(in: context) == [own])
            context.commandsBelow = Catalog.sharedKeys(withTrackpad: true)
            #expect(Catalog.pinnedCommands(in: context) == [.key(.tab), own, .key(.escape), .key(.upArrow)])

            context.pinned = [.key(.tab), .key(.escape)]
            context.commandsBelow = Catalog.sharedKeys(withTrackpad: false)
            let contents = ToolbarContents(desktopLength: 118, pinnedCount: Catalog.pinnedCommands(in: context).count)
            // The row's widths on phones 320, 375 and 402 points across.
            for length: CGFloat in [308, 363, 390] {
                let plan = ToolbarPlan.fitting(length, contents: contents)
                #expect(!plan.showsKeys && plan.showsModifiers && plan.pinnedCount == 0)
            }
        }
    }

    /// More opened from a phone's row over its shared keys. Its pins are on that row or behind its Shortcuts.
    @Test func moreLeavesOutWhatAPhonesSharedRowHas() {
        for var context in [mac, omarchy] {
            for pins in [nil, [], [.key(.escape), .key(.tab)], [.key(.escape), .key(.returnOrEnter)]] as [[SessionCommand]?] {
                context.pinned = pins
                for withTrackpad in [false, true] {
                    var row = context
                    row.commandsBelow = Catalog.sharedKeys(withTrackpad: withTrackpad)
                    let shown = Catalog.pinnedCommands(in: row)
                    for length: CGFloat in [308, 363, 390, 600] {
                        let plan = ToolbarPlan.fitting(length, contents: ToolbarContents(desktopLength: 118, pinnedCount: shown.count))
                        let onRow = Catalog.commandsOnSharedRow(plan, withTrackpad: withTrackpad, in: context)
                        #expect(onRow.isSuperset(of: shown) && !onRow.contains(.pinnedKeys))
                        #expect(Catalog.pinsInMore(nil, in: context, onKeysRow: onRow).isEmpty)
                        let more = Catalog.moreMenu(nil, in: context, hasKeyPages: false, onKeysRow: onRow).flatMap(\.commands)
                        #expect(!more.contains(.pinnedKeys), "\(length)")
                        #expect(!more.contains { command in shown.contains { $0.doesTheSame(as: command) } })
                        #expect(more.contains(.keyboardShortcuts) && more.contains(.editToolbar) && more.contains(.gestureGuide))
                    }
                }
            }
        }
    }

    /// A pin that a row has no room or button for is behind Shortcuts in More, in the order it was saved.
    @Test func moreKeepsThePinsThatTheRowHasNoWayTo() {
        var context = mac
        context.pinned = [.key(.returnOrEnter), .key(.tab), .key(.home)]
        let plan = ToolbarPlan(pinnedCount: 1)
        let onRow = Catalog.commandsOnSharedRow(plan, withTrackpad: false, in: context)
        #expect(Catalog.pinsInMore(nil, in: context, onKeysRow: onRow) == [.key(.home)])
        #expect(Catalog.moreMenu(nil, in: context, onKeysRow: onRow).flatMap(\.commands).contains(.pinnedKeys))
    }

    @Test func moreOnThePlainKeysRowHasOnlyThePinsThatRowLacks() throws {
        for var context in [mac, omarchy] {
            func onRow(_ page: AccessoryPage = .keys, compact: Bool = true, hasShortcuts: Bool = false) -> Set<SessionCommand> {
                Catalog.commandsOnKeysRow(page, compact: compact, hasShortcuts: hasShortcuts, in: context)
            }
            func more(_ row: Set<SessionCommand>) -> [SessionCommand] { Catalog.moreMenu(nil, in: context, onKeysRow: row).flatMap(\.commands) }
            func pins(_ row: Set<SessionCommand>) -> [SessionCommand] { Catalog.pinsInMore(nil, in: context, onKeysRow: row) }
            let own = try recorded(.k, .leftCommand)

            // A phone's has no Shortcuts button.
            context.pinned = [own, .key(.escape), .key(.f5), .key(.tab)]
            #expect(pins(onRow()) == [own, .key(.f5)] && more(onRow()).contains(.pinnedKeys))
            #expect(pins(onRow(.functionKeys)) == [own, .key(.escape), .key(.tab)], "another page has other keys")
            context.pinned = [.key(.escape), .key(.tab)]
            #expect(pins(onRow()).isEmpty && !more(onRow()).contains(.pinnedKeys))
            #expect(more(onRow(.functionKeys)).contains(.pinnedKeys))
            context.pinned = []
            #expect(!more(onRow()).contains(.pinnedKeys) && more(onRow()).contains(.keyboardShortcuts))

            // A wide one has, with every pin.
            context.pinned = nil
            let wide = onRow(compact: false, hasShortcuts: true)
            #expect(pins(wide).isEmpty && !more(wide).contains(.pinnedKeys) && more(wide).contains(.keyboardShortcuts))
            // Without the button the way through More is back, and so is what has a place of its own there.
            #expect(more(onRow(compact: false)).contains(.pinnedKeys))
            let own2: SessionCommand = context.desktop == .omarchy ? .omarchy(.terminal) : .remoteAction(.missionControl)
            #expect(!more(wide).contains(own2) && more(onRow(compact: false)).contains(own2))
        }
    }

    /// Behind a wide row's own Shortcuts. With none left there is no button.
    @Test func aWideRowsShortcutsHasOnlyThePinsThatItsPageLacks() throws {
        for var context in [mac, omarchy] {
            let defaults = Catalog.pinnedCommands(in: context)
            #expect(Catalog.pinsBesideKeysRow(.keys, in: context) == defaults.filter { ![.key(.escape), .key(.tab)].contains($0) })
            let own = try recorded(.k, .leftCommand)
            context.pinned = [.key(.tab), own, .key(.f5), .key(.escape)]
            #expect(Catalog.pinsBesideKeysRow(.keys, in: context) == [own, .key(.f5)])
            #expect(Catalog.pinsBesideKeysRow(.functionKeys, in: context) == [.key(.tab), own, .key(.escape)])
            context.pinned = [.key(.escape), .key(.tab)]
            #expect(Catalog.pinsBesideKeysRow(.keys, in: context).isEmpty)
            #expect(Catalog.pinsBesideKeysRow(.moreKeys, in: context) == [.key(.escape), .key(.tab)])
            context.pinned = []
            for page in [AccessoryPage.keys, .functionKeys, .moreKeys] { #expect(Catalog.pinsBesideKeysRow(page, in: context).isEmpty) }
            // Whether the button is there decides how much room the keys have, so it must not go by that.
            for page in [AccessoryPage.keys, .functionKeys, .moreKeys] {
                func keys(_ compact: Bool) -> Set<SessionCommand> {
                    Set(Catalog.keysRow(page, compact: compact, in: context).flatMap(\.self)).filter { if case .accessoryPage = $0 { false } else { true } }
                }
                #expect(keys(true) == keys(false))
            }
        }
    }

    /// Only the page that the row itself turns to is left out.
    @Test func moreKeepsThePagesThatTheKeysRowHasNoKeyFor() {
        func pages(_ page: AccessoryPage, compact: Bool) -> [SessionCommand] {
            var context = mac
            context.accessoryPage = page
            let row = Catalog.commandsOnKeysRow(page, compact: compact, hasShortcuts: !compact, in: context)
            return Catalog.moreMenu(nil, in: context, onKeysRow: row).flatMap(\.commands).filter { if case .accessoryPage = $0 { true } else { false } }
        }
        #expect(pages(.keys, compact: false) == [.accessoryPage(.moreKeys)])
        #expect(pages(.keys, compact: true) == [.accessoryPage(.functionKeys), .accessoryPage(.moreKeys)])
        for compact in [true, false] {
            #expect(pages(.functionKeys, compact: compact) == [.accessoryPage(.moreKeys)])
            #expect(pages(.moreKeys, compact: compact) == [.accessoryPage(.functionKeys)])
        }
    }

    @Test func theSameKeysUnderAnotherNameCountAsPinned() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        #expect(model.isPinned(try recorded(.space, .leftCommand)), "Spotlight's keys")
        #expect(!model.isPinned(try recorded(.space, .leftOption)) && !model.isPinned(.mute) && model.isPinned(.key(.escape)))
        #expect(model.recordedPinCount == 0)
        model.setPinnedCommands(model.pinnedCommands + [try recorded(.a, .leftCommand)])
        #expect(model.recordedPinCount == 1)
    }

    @Test func recorderOnlyKeysStillNeedConfirmationAfterRelaunch() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let pins = try [KeyCode.f13, .k, .escape].map { key in
            try #require(RecordedShortcut(key, modifiers: [])).command
        } + [recorded(.b, .leftOption)]
        model.setPinnedCommands(pins)
        model.setKeptButton(.pinned(.key(.f13)))
        #expect(model.recordedPinCount == 3)
        model.disconnect()

        let again = try await fixture.connectedModel()
        defer { again.disconnect() }
        #expect(again.pinnedCommands == pins)
        #expect(again.pinnedCommands.map(Catalog.requiresRecording) == [true, true, false, true])
        #expect(again.recordedPinCount == 3 && again.keptButton == .pinned(.key(.f13)))
        again.setPinnedCommands(Array(pins.dropFirst()))
        #expect(again.recordedPinCount == 2 && again.keptButton == .page(.keyboard))
        again.resetToolbar()
        #expect(again.recordedPinCount == 0)
    }

    @Test func theDefaultsPutBackByHandHaveNothingToReset() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        let pins = model.pinnedCommands
        model.setPinnedCommands(pins.reversed())
        #expect(model.hasCustomizedToolbar)
        model.setPinnedCommands(pins)
        #expect(!model.hasCustomizedToolbar)
    }

    // MARK: The tray

    @Test func theTrayHasEachDesktopsOwnCommands() {
        var mac = mac
        mac.remoteActions = RemoteAction.allCases
        func ids(_ context: SessionCommandContext) -> Set<String> { Set(Catalog.tray(in: context).flatMap(\.commands).map(\.id)) }
        #expect(ids(mac).isSuperset(of: ["key.41", "system.spotlight", "editing.copy", "remote.showDesktop", "paste", "fullScreen", "files"]))
        #expect(!ids(mac).contains("omarchy.close"))
        #expect(ids(mac).isDisjoint(with: ["remote.missionControl", "remote.lockScreen"]), "their shortcuts are there under the same names")
        #expect(ids(omarchy).isSuperset(of: ["key.41", "omarchy.menu", "omarchy.float", "editing.copy", "editing.paste"]))
        #expect(!ids(omarchy).contains("system.spotlight"))
        let buttons = ["minimize", "layout", "scratchpad", "clipboard", "screenshot", "lock"].map { "omarchy.\($0)" }
        #expect(ids(omarchy).isSuperset(of: buttons))
        #expect(Catalog.tray(in: omarchy).flatMap(\.commands).filter { buttons.contains($0.id) }.allSatisfy { $0.systemImage != nil })
        #expect(!ids(vnc).contains { $0.hasPrefix("remote.") || $0.hasPrefix("omarchy.") })
        for context in [mac, omarchy, vnc] {
            let commands = Catalog.tray(in: context).flatMap(\.commands)
            #expect(Set(commands).count == commands.count)
            #expect(commands.allSatisfy { Catalog.isAvailable($0, in: context) })
            #expect(Set(commands).isSuperset(of: Catalog.defaultPins(for: context.desktop)), "a default taken off can be put back")
            #expect(Set(commands.map { $0.pinnedTitle(isOn: false) }).count == commands.count, "no two sound the same")
        }
        #expect(SessionCommand.fullScreen.pinnedImage(isOn: false) != SessionCommand.omarchy(.fullScreen).pinnedImage(isOn: false))
    }

    @Test func editToolbarIsInMoreWhereThereIsAToolbarToEdit() {
        #expect(Catalog.moreMenu(nil, in: mac).flatMap(\.commands).contains(.editToolbar))
        #expect(Catalog.isEnabled(.editToolbar, in: mac))
        var watching = mac
        watching.capabilities.subtract([.input, .controls])
        #expect(!Catalog.moreMenu(ToolbarPlan(), in: watching).flatMap(\.commands).contains(.editToolbar))
    }

    // MARK: Saving

    @Test func theCollapsedChoiceAloneCanBeReset() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        #expect(model.keptButton == .page(.keyboard))
        #expect(!model.hasCustomizedToolbar)
        model.setKeptButton(.nothing)
        #expect(model.keptButton == .nothing)
        #expect(model.hasCustomizedToolbar && !model.hasChosenPins)
        model.disconnect()

        var other = try Fixture([omarchyScenario()])
        other.defaults = fixture.defaults
        let linux = try await other.connectedModel()
        #expect(linux.keptButton == .page(.keyboard))
        linux.setKeptButton(.page(.trackpad))
        #expect(linux.keptButton == .page(.trackpad))
        linux.disconnect()

        let again = try await fixture.connectedModel()
        #expect(again.keptButton == .nothing)
        again.resetToolbar()
        #expect(again.keptButton == .page(.keyboard) && !again.hasCustomizedToolbar)
        again.disconnect()
        let next = try await other.connectedModel()
        #expect(next.keptButton == .page(.trackpad))
        next.disconnect()
    }

    @Test func theCollapsedButtonFollowsARecordingThroughOverflowAndReordering() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        let first = try recorded(.a, .leftCommand)
        let second = try recorded(.b, .leftOption)
        let keys = model.pinnedCommands
        model.setPinnedCommands(keys + [first, second])
        model.setKeptButton(.pinned(second))
        model.setPinnedCommands(keys + [second, first])
        let plan = ToolbarPlan.fitting(350, contents: ToolbarContents(pinnedCount: keys.count + 2))
        #expect(Catalog.foldedCommands(plan, in: model.commandContext).contains(second))
        guard case .pinned(let command) = model.keptButton else { Issue.record("Missing shortcut"); return }
        #expect(model.run(command) == .done)
        try await waitUntil { strokes(session).count == 4 }
        #expect(strokes(session).map(\.key) == [.leftOption, .b, .b, .leftOption])
        model.setPinnedCommands(keys + [first])
        #expect(model.keptButton == .page(.keyboard))
        model.setPinnedCommands(keys + [first, second])
        #expect(model.keptButton == .page(.keyboard))
    }

    @Test func theLaptopRowStillEditsTheFloatingToolbar() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        let spotlight = try recorded(.space, .leftCommand)
        model.setPinnedCommands([.key(.tab), spotlight, .desktopOnly])
        model.setKeptButton(.pinned(.key(.tab)))
        let floating = model.toolbarButtons
        model.setDeckDocked(true)
        model.setDockedCommands([.key(.tab), .shortcut(MacShortcut.spotlight.shortcut)])
        #expect(toolbar(model).isEmpty)
        #expect(model.toolbarButtons == floating)
        #expect(model.keptButton == .pinned(.key(.tab)))
        model.setKeptButton(.pinned(spotlight))
        #expect(model.keptButton == .pinned(spotlight))
        model.setDockedCommands([])
        model.setDeckDocked(false)
        #expect(model.keptButton == .pinned(spotlight))
    }

    @Test func moreCanHideOnlyTheExpandedToolbar() async throws {
        let model = try await Fixture().connectedModel()
        defer { model.disconnect() }
        model.setKeptButton(.more)
        model.setDeckPage(.trackpad)
        func more() -> [SessionCommand] { Catalog.moreMenu(.collapsed, in: model.commandContext).flatMap(\.commands) }
        #expect(more().contains(.collapseControls))
        model.setControlsCollapsed(true)
        #expect(!more().contains(.collapseControls))
        #expect(more().contains(.editToolbar))
        model.setControlsCollapsed(false)
        #expect(more().contains(.collapseControls))
    }

    @Test func onlyAnExactMatchCanRestoreARecordedShortcut() async throws {
        let fixture = try Fixture()
        let id = "pinned.recorded.command.4"
        fixture.defaults.set(id, forKey: "toolbar.kept.mac")
        fixture.defaults.set(["recorded.option.4"], forKey: "toolbar.pinned.mac")
        let model = try await fixture.connectedModel()
        #expect(model.keptButton == .page(.keyboard))
        #expect(fixture.defaults.string(forKey: "toolbar.kept.mac") == id)
        model.disconnect()

        fixture.defaults.set(["recorded.command.4"], forKey: "toolbar.pinned.mac")
        let again = try await fixture.connectedModel()
        let command = try recorded(.a, .leftCommand)
        #expect(again.keptButton == .pinned(command))
        again.disconnect()

        var watcher = fixture
        watcher.computer.observeOnly = true
        let watching = try await watcher.connectedModel()
        #expect(watching.keptButton == .nothing)
        #expect(watching.toolbarButtons == [.nothing])
        watching.disconnect()
    }

    @Test func anUnavailableChoiceReturnsWithItsHostCapability() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        model.setPictureInPictureAvailable(true)
        try await waitUntil { model.canTogglePictureInPicture }
        model.setPinnedCommands([.pictureInPicture])
        model.setKeptButton(.pinned(.pictureInPicture))
        #expect(model.keptButton == .pinned(.pictureInPicture))
        model.setPictureInPictureAvailable(false)
        #expect(model.keptButton == .page(.keyboard))
        model.setPictureInPictureAvailable(true)
        try await waitUntil { model.canTogglePictureInPicture }
        #expect(model.keptButton == .pinned(.pictureInPicture))
    }

    @Test func eachKindOfDesktopKeepsItsOwn() async throws {
        let fixture = try Fixture()
        let combination = try recorded(.k, [.leftOption, .leftCommand])
        let model = try await fixture.connectedModel()
        #expect(!model.hasChosenPins && model.pinnedCommands == Catalog.defaultPins(for: .mac))
        model.setPinnedCommands([combination, .files, .key(.escape), .files])
        #expect(toolbar(model) == [combination, .files, .key(.escape)], "each command once, as soon as it is chosen")
        model.disconnect()

        var other = try Fixture([omarchyScenario()])
        other.defaults = fixture.defaults
        let linux = try await other.connectedModel()
        #expect(toolbar(linux) == Catalog.defaultPins(for: .omarchy))
        linux.setPinnedCommands([])
        #expect(toolbar(linux).isEmpty && linux.hasChosenPins)
        linux.disconnect()

        var plain = fastScenario()
        plain.takesMacKeys = false
        var third = try Fixture([plain])
        third.defaults = fixture.defaults
        let vnc = try await third.connectedModel()
        #expect(toolbar(vnc) == Catalog.defaultPins(for: .other))
        vnc.setPinnedCommands([.key(.f5)])
        let lock = try #require(SessionCommand(pinnedID: "system.lockScreen"))
        #expect(vnc.title(of: lock) == "Lock Screen (⌃⌘Q)", "only the keys are sure to arrive")
        #expect(model.title(of: lock) == "Lock Screen")
        vnc.disconnect()
        #expect(fixture.defaults.stringArray(forKey: "toolbar.pinned.other") == ["key.62"])

        let again = try await fixture.connectedModel()
        defer { again.disconnect() }
        #expect(again.hasChosenPins && toolbar(again) == [combination, .files, .key(.escape)])
        again.resetPinnedCommands()
        #expect(!again.hasChosenPins && toolbar(again) == Catalog.defaultPins(for: .mac))
        #expect(fixture.defaults.object(forKey: "toolbar.pinned.mac") == nil)
        // The others come back as they were left.
        let linuxAgain = try await other.connectedModel()
        #expect(linuxAgain.hasChosenPins && toolbar(linuxAgain).isEmpty)
        linuxAgain.disconnect()
        let vncAgain = try await third.connectedModel()
        #expect(vncAgain.hasChosenPins && toolbar(vncAgain) == [.key(.f5)])
        vncAgain.disconnect()
    }

    @Test func aCommandThisComputerCannotRunStaysSaved() async throws {
        let fixture = try Fixture()
        fixture.defaults.set(["remote.launchpad", "key.41", "omarchy.close"], forKey: "toolbar.pinned.mac")
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(!toolbar(model).contains(.omarchy(.close)))
        #expect(model.pinnedCommands == [.remoteAction(.launchpad), .key(.escape), .omarchy(.close)])
        model.setPinnedCommands(model.pinnedCommands + [.key(.tab)])
        #expect(fixture.defaults.stringArray(forKey: "toolbar.pinned.mac") == ["remote.launchpad", "key.41", "omarchy.close", "key.43"])
    }

    @Test func whatANewerVersionSavedKeepsItsPlaceThroughAnEdit() async throws {
        let fixture = try Fixture()
        fixture.defaults.set(["key.41", "macro.3", "key.43", "recorded.hyper.14", "key.40"], forKey: "toolbar.pinned.mac")
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        #expect(model.pinnedCommands == [.key(.escape), .key(.tab), .key(.returnOrEnter)])
        #expect(toolbar(model) == model.pinnedCommands)
        model.setPinnedCommands([.key(.returnOrEnter), .key(.escape)])
        #expect(fixture.defaults.stringArray(forKey: "toolbar.pinned.mac") == ["key.40", "macro.3", "key.41", "recorded.hyper.14"])
        model.setPinnedCommands([.key(.returnOrEnter), .key(.escape), .mute])
        #expect(fixture.defaults.stringArray(forKey: "toolbar.pinned.mac") == ["key.40", "macro.3", "key.41", "recorded.hyper.14", "mute"])
    }

    @Test func damagedDataShowsTheDefaultsAndIsLeftAlone() async throws {
        let fixture = try Fixture()
        fixture.defaults.set(Data([1, 2, 3]), forKey: "toolbar.pinned.mac")
        let model = try await fixture.connectedModel()
        #expect(toolbar(model) == Catalog.defaultPins(for: .mac))
        // Another choice being saved must not take it with it.
        model.toggleInputMode()
        #expect(fixture.defaults.data(forKey: "toolbar.pinned.mac") == Data([1, 2, 3]))
        model.disconnect()

        fixture.defaults.set([7, "key.41", ["key.43"], "key.41"] as [Any], forKey: "toolbar.pinned.mac")
        let partly = try await fixture.connectedModel()
        defer { partly.disconnect() }
        #expect(partly.pinnedCommands == [.key(.escape)])
    }

    @Test func theDemoIsForPractice() async throws {
        let fixture = try Fixture()
        fixture.defaults.set(["mute"], forKey: "toolbar.pinned.mac")
        let sessions = SessionStore {
            SessionModel.Dependencies(
                ladder: fixture.ladder, secrets: fixture.secrets, pasteboard: fixture.pasteboard,
                clock: fixture.clock, repository: fixture.repository, defaults: fixture.defaults
            )
        }
        let model = sessions.open(.demo)
        defer { model.disconnect() }
        try await waitUntil { model.phase == .connected }
        #expect(!model.hasChosenPins)
        model.setPinnedCommands([.key(.tab)])
        #expect(toolbar(model) == [.key(.tab)])
        #expect(fixture.defaults.stringArray(forKey: "toolbar.pinned.mac") == ["mute"])
    }

    @Test func theEditorOpensOnlyOverALiveSessionThatTakesInput() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.keyDown(.leftCommand)
        #expect(model.run(.editToolbar) == .done && model.uiState.presentedTool == .toolbarEditor)
        #expect(!model.hasHeldKeys, "nothing stays down on the computer behind it")
        model.disconnect()
        #expect(model.uiState.presentedTool == nil)

        var watching = try Fixture()
        watching.computer.observeOnly = true
        let watcher = try await watching.connectedModel()
        defer { watcher.disconnect() }
        #expect(!watcher.hasPasteMenu, "there is nothing to paste into")
        #expect(!watcher.canPresent(.toolbarEditor) && watcher.run(.editToolbar) == .unavailable)
    }

    // MARK: Recording

    @Test func aHardwareKeyboardRecordsWhatIsHeld() {
        var recorder = ShortcutRecorder()
        #expect(recorder.shortcut == nil)
        recorder.press(.leftCommand, characters: nil, modifiers: .command)
        #expect(recorder.shortcut == nil && !recorder.isRefused, "a modifier alone is only the start")
        recorder.press(.k, characters: "k", modifiers: [.command, .option])
        #expect(recorder.shortcut?.symbols == "⌥⌘K")
        // The next press is another combination, not more of this one.
        recorder.press(.f5, characters: nil, modifiers: [])
        #expect(recorder.shortcut?.symbols == "F5")
        recorder.press(.slash, characters: "/", modifiers: [.shift, .command])
        #expect(recorder.shortcut?.symbols == "⇧⌘/")
        recorder.press(.digit5, characters: "5", modifiers: [.shift, .command])
        #expect(recorder.shortcut?.symbols == "⇧⌘5")
        recorder.press(.keypad1, characters: "1", modifiers: .control)
        #expect(recorder.shortcut?.key == .keypad1)
        // With Caps Lock on the system says "K", but Shift is not held.
        recorder.press(.k, characters: "K", modifiers: .command)
        #expect(recorder.shortcut?.symbols == "⌘K")
    }

    /// A key is sent as the character it types on a US keyboard, so another layout's "a" is A.
    @Test func anotherLayoutRecordsTheCharacterOnTheKey() {
        var recorder = ShortcutRecorder()
        recorder.press(.q, characters: "a", modifiers: .command)
        #expect(recorder.shortcut?.key == .a)
        recorder.press(.k, characters: "л", modifiers: .command)
        #expect(recorder.shortcut?.key == .k, "a character no US key types leaves the key's place")
        // A French keyboard's 1 types "&" without Shift.
        recorder.press(.digit1, characters: "&", modifiers: .command)
        #expect(recorder.shortcut?.symbols == "⌘1")
        // A German keyboard has the hyphen where a US one has the slash. Shift is the person's own.
        recorder.press(.slash, characters: "-", modifiers: [.shift, .command])
        #expect(recorder.shortcut?.symbols == "⇧⌘-")
    }

    @Test func withoutAKeyboardModifiersAreChosenAndAKeyTyped() {
        var recorder = ShortcutRecorder()
        recorder.toggle(.command)
        #expect(recorder.modifiers == .leftCommand && recorder.shortcut == nil)
        recorder.type("k")
        #expect(recorder.shortcut?.symbols == "⌘K")
        recorder.type("?")
        #expect(recorder.shortcut?.symbols == "⇧⌘/")
        recorder.type("j")
        #expect(recorder.shortcut?.symbols == "⌘J", "the Shift was the question mark's")
        recorder.type("?")
        recorder.toggle(.shift)
        #expect(recorder.shortcut?.symbols == "⌘/")
        recorder.choose(.upArrow)
        recorder.toggle(.command)
        recorder.toggle(.control)
        #expect(recorder.shortcut?.symbols == "⌃↑")
        recorder.type("\n")
        #expect(recorder.shortcut?.key == .returnOrEnter)
        recorder.type("é")
        #expect(recorder.isRefused && recorder.shortcut?.key == .returnOrEnter, "what was there stays")
        recorder.type(" ")
        #expect(!recorder.isRefused && recorder.shortcut?.symbols == "⌃Space")
    }

    @Test func aRecordingIsTheKeysWhateverElseHasThem() throws {
        #expect(try #require(RecordedShortcut(.space, modifiers: .leftCommand)).command == recorded(.space, .leftCommand))
        #expect(try #require(RecordedShortcut(.f5, modifiers: [])).command == .key(.f5))
    }

    // MARK: Replaying

    /// What the computer's keyboard would see: which key, which way, and the modifiers down with it.
    private struct Stroke: Equatable, CustomStringConvertible {
        var key: KeyCode?, phase: KeyEvent.Phase, modifiers: KeyModifiers
        var description: String { "\(key?.shortcutSymbol ?? "–") \(phase) \(modifiers.shortcutSymbols)" }
    }

    private func strokes(_ session: SimulatedSession) -> [Stroke] {
        session.receivedInput.compactMap(\.key).map { Stroke(key: $0.key, phase: $0.phase, modifiers: $0.modifiers) }
    }

    @Test func aRecordedCombinationPressesItsKeysAndLetsGoInReverse() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        let command = try recorded(.k, [.leftOption, .leftCommand])
        model.setPinnedCommands([command])
        #expect(model.run(command) == .done)
        try await waitUntil { strokes(session).count == 6 }
        #expect(strokes(session) == [
            Stroke(key: .leftOption, phase: .down, modifiers: []),
            Stroke(key: .leftCommand, phase: .down, modifiers: .leftOption),
            Stroke(key: .k, phase: .down, modifiers: [.leftOption, .leftCommand]),
            Stroke(key: .k, phase: .up, modifiers: [.leftOption, .leftCommand]),
            Stroke(key: .leftCommand, phase: .up, modifiers: .leftOption),
            Stroke(key: .leftOption, phase: .up, modifiers: []),
        ])
    }

    /// Typing straight after a combination must not become part of it.
    @Test func whatFollowsACombinationComesAfterItsModifiersAreUp() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        defer { model.disconnect() }
        let session = try #require(fixture.backend.sessions.first)
        model.run(try recorded(.k, [.leftControl, .leftShift]))
        model.run(try recorded(.j, .leftCommand))
        model.run(.key(.escape))
        try await waitUntil { strokes(session).last == Stroke(key: .escape, phase: .up, modifiers: []) }
        var down: [KeyCode] = []
        for stroke in strokes(session) {
            guard let key = stroke.key else { continue }
            if stroke.phase == .down { down.append(key) } else { down.removeAll { $0 == key } }
            if key == .escape { #expect(stroke.modifiers == []) }
            if key == .j { #expect(stroke.modifiers == .leftCommand) }
        }
        #expect(down.isEmpty)
        #expect(!model.hasHeldKeys)
    }

    @Test func droppingTheSessionMidCombinationLeavesNothingDown() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        let session = try #require(fixture.backend.sessions.first)
        model.run(try recorded(.k, .leftCommand))
        model.disconnect()
        try await waitUntil { strokes(session).filter { $0.phase == .up }.count == 2 }
        #expect(strokes(session).suffix(2).map(\.key) == [.k, .leftCommand])
    }
}

// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// What a session's toolbar has to show, and the room its two names take. The names are measured
/// by the view, since they depend on the text size and language.
public struct ToolbarContents: Sendable, Hashable {
    /// The computer menu's length with its name.
    public var computerLength: CGFloat
    /// The Desktop zone's length with its name. `nil` where there is no Desktop zone.
    public var desktopLength: CGFloat?
    /// More than one display to choose from.
    public var hasDisplays: Bool
    public var pinnedCount: Int
    /// In the switch between the keyboard, the trackpad and so on. None while only watching.
    public var pageCount: Int
    /// A transfer's progress stands beside More.
    public var isTransferring: Bool
    /// The fixed row above the laptop keyboard: one strip, without Hide, and with the computer menu
    /// at any width, as there is no title bar to have it instead.
    public var isLaptopRow: Bool
    /// The laptop row's switch for the preview of a pressed key.
    public var hasKeyPreviewToggle: Bool

    public init(computerLength: CGFloat = ToolbarPlan.button, desktopLength: CGFloat? = nil, hasDisplays: Bool = false,
                pinnedCount: Int = 0, pageCount: Int = 2, isTransferring: Bool = false, isLaptopRow: Bool = false,
                hasKeyPreviewToggle: Bool = false) {
        self.computerLength = computerLength
        self.desktopLength = desktopLength
        self.hasDisplays = hasDisplays
        self.pinnedCount = pinnedCount
        self.pageCount = pageCount
        self.isTransferring = isTransferring
        self.isLaptopRow = isLaptopRow
        self.hasKeyPreviewToggle = hasKeyPreviewToggle
    }
}

/// How the toolbar's four zones (Session, Desktop, Pinned and Input) are shown at one length: the
/// first rung of ``ladder(for:vertical:)`` that fits. What a rung leaves out is in Keys or More.
///
/// There are three islands with room for them: Session and Desktop, Pinned, and Input. Pinned folds
/// into a Keys button on the first island, and then the islands join into one bar.
public struct ToolbarPlan: Sendable, Hashable {
    /// The computer's and the desktop's names are beside their symbols.
    public var showsNames = true
    public var showsComputer = true
    public var showsDisplays = false
    public var showsZoom = true
    /// How many of the pinned keys have a button of their own, from the start of the list.
    public var pinnedCount = 0
    /// The Keys button, with the pinned keys that have none.
    public var showsKeys = false
    public var showsTouchMode = true
    public var isJoined = false

    public static let button: CGFloat = 44
    /// Zoom is in use all the time on a phone, so the buttons narrow before it goes. Once it has, they
    /// narrow to keep Keys.
    static let narrowButton: CGFloat = 36
    /// The Desktop zone with only its symbol.
    public static let desktopSymbol: CGFloat = 52
    public static let divider: CGFloat = 9
    /// At both ends of an island together.
    public static let padding: CGFloat = 8
    /// The least room between two islands.
    public static let islandGap: CGFloat = 12
    /// Fewer pinned keys than this are not worth an island beside a Keys button.
    static let fewestPinned = 3

    /// Every way to show `contents`, from the longest to the shortest.
    static func ladder(for contents: ToolbarContents, vertical: Bool) -> [ToolbarPlan] {
        let pinned = contents.pinnedCount
        var plan = ToolbarPlan(showsNames: !vertical, showsDisplays: contents.hasDisplays, pinnedCount: pinned,
                               isJoined: contents.isLaptopRow)
        var ladder = [plan]
        // The Keys button takes the first trimmed key's room, so two go at first.
        for count in stride(from: pinned - 2, through: fewestPinned, by: -1) {
            plan.pinnedCount = count
            plan.showsKeys = true
            ladder.append(plan)
        }
        plan.showsNames = false
        ladder.append(plan)
        if pinned > 0 {
            plan.pinnedCount = 0
            plan.showsKeys = true
            ladder.append(plan)
        }
        plan.isJoined = true
        ladder.append(plan)
        plan.showsTouchMode = false
        ladder.append(plan)
        plan.showsDisplays = false
        if !contents.isLaptopRow { plan.showsComputer = false }
        ladder.append(plan)
        plan.showsZoom = false
        ladder.append(plan)
        plan.showsKeys = false
        ladder.append(plan)
        return ladder
    }

    public static func fitting(_ length: CGFloat, contents: ToolbarContents, vertical: Bool = false) -> ToolbarPlan {
        let ladder = ladder(for: contents, vertical: vertical)
        let zoomed = ladder.filter(\.showsZoom)
        let others = ladder.filter { !$0.showsZoom }
        return zoomed.first { $0.length(of: contents) <= length }
            ?? zoomed.last.flatMap { $0.length(of: contents, button: narrowButton) <= length ? $0 : nil }
            ?? others.first { $0.length(of: contents, button: narrowButton) <= length }
            ?? ladder[ladder.count - 1]
    }

    /// The least room in which the toolbar works at all, and in which it still has Zoom.
    static func leastLengths(for contents: ToolbarContents) -> (any: CGFloat, withZoom: CGFloat) {
        let ladder = ladder(for: contents, vertical: true)
        let shortest = ladder[ladder.count - 1]
        let zoomed = ladder.last { $0.showsZoom } ?? shortest
        return (shortest.length(of: contents, button: narrowButton), zoomed.length(of: contents, button: narrowButton))
    }

    /// The length of all the islands and the least gaps between them, or of the bar.
    public func length(of contents: ToolbarContents) -> CGFloat { length(of: contents, button: Self.button) }

    private func length(of contents: ToolbarContents, button: CGFloat) -> CGFloat {
        let sessionButtons = [showsDisplays, showsZoom, contents.isTransferring, true].count { $0 }
        var session = CGFloat(sessionButtons) * button
        if showsComputer { session += showsNames ? contents.computerLength : button }
        let desktop = contents.desktopLength.map { showsNames ? $0 : Self.desktopSymbol }
        let pinned = CGFloat(pinnedCount + (showsKeys ? 1 : 0)) * button
        // Touch Mode, the preview switch and Hide or Collapse, around the pages.
        let inputButtons = contents.pageCount + [showsTouchMode, contents.hasKeyPreviewToggle, !contents.isLaptopRow].count { $0 }
        let input = CGFloat(inputButtons) * button

        // Keys ends the first island once it is all there is of Pinned.
        let first = [session, desktop, pinnedCount == 0 && showsKeys ? pinned : nil].compactMap(\.self)
        let islands = [first, pinnedCount > 0 ? [pinned] : [], [input]].filter { !$0.isEmpty }
        let zones = islands.flatMap(\.self)
        let dividers = zones.count - (isJoined ? 1 : islands.count)
        let capsules = isJoined ? 1 : islands.count
        return zones.reduce(0, +) + CGFloat(dividers) * Self.divider + CGFloat(capsules) * Self.padding
            + CGFloat(capsules - 1) * Self.islandGap
    }
}

/// A finger sliding along the Desktop zone: what it is on, `steps` along from where it began.
public enum DesktopSlide {
    /// Points of travel from one app or workspace to the next.
    public static let step: CGFloat = 30

    /// Whole steps, either way.
    public static func steps(_ travel: CGFloat) -> Int { Int((travel / step).rounded(.towardZero)) }

    /// The workspace `steps` along from the current one, stopping at the ends. Where nobody knows
    /// which is current, the first step takes the first.
    public static func workspace(_ steps: Int, along numbers: [Int], from current: Int?) -> Int? {
        guard !numbers.isEmpty, let start = current.flatMap(numbers.firstIndex(of:)) ?? (steps > 0 ? -1 : nil) else { return nil }
        return numbers[min(max(start + steps, 0), numbers.count - 1)]
    }
}

/// ⌘Tab on the Mac with ⌘ held, while a finger slides along the Desktop zone.
public struct AppSwitch: Sendable, Hashable {
    /// How many apps along from the one in front the Mac's own switcher is: 1 is the app used before.
    public internal(set) var offset = 0
    /// ⌘ was down already, and is not this switch's to let go of.
    var borrowsCommand: Bool
}

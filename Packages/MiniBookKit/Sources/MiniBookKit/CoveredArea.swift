// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import Foundation

/// What the system's camera, clock and Dynamic Island cover of a screen, as it says itself. The island grows for a call, a
/// timer or music and shrinks again, so a change on the same screen only counts once it has lasted.
public struct CoveredArea: Sendable, Hashable {
    /// `nil` where the system does not say.
    public private(set) var regions: [CGRect]?
    /// The least that has been covered on this screen, for what may not move as the island grows.
    public private(set) var least: [CGRect]?
    /// Reported, and not used yet.
    public private(set) var pending: [CGRect]?
    private var screen: Screen?
    /// Of the screen the app was last in front on, while it is behind another app and laid out for another size.
    private var before: Settled?
    private var wasBehind = false

    private struct Settled: Sendable, Hashable {
        var regions: [CGRect]?, least: [CGRect]?, screen: Screen?
    }

    /// Another one has another area: the device was turned, opened or shut, or full screen put the clock away.
    public struct Screen: Sendable, Hashable {
        public var size: CGSize
        public var isFullScreen: Bool

        public init(size: CGSize, isFullScreen: Bool) {
            self.size = size
            self.isFullScreen = isFullScreen
        }
    }

    /// Something grows over a control for no longer than this. What it leaves is used again later, in case it comes back.
    public static let growth = Duration.milliseconds(250)
    public static let shrinkage = Duration.milliseconds(700)

    public init() {}

    /// After how long to call ``settle()``, unless there is another report first. `nil`: there is nothing to wait for.
    /// - Parameter isInFront: Behind another app the system also tells of its pictures for the app switcher, turned and without
    ///   the island. None of that is on the screen, so it only counts for as long as the app has another size.
    public mutating func report(_ new: [CGRect]?, on screen: Screen, isInFront: Bool = true) -> Duration? {
        if let before, before.screen?.size == screen.size { (regions, least, self.screen, self.before) = (before.regions, before.least, before.screen, nil) }
        guard isInFront || regions == nil else {
            (pending, wasBehind) = (nil, true)
            if before != nil || screen.size != self.screen?.size {
                let settled = before ?? Settled(regions: regions, least: least, screen: self.screen)
                (regions, least, self.screen, before) = (new, new, screen, settled)
            }
            return nil
        }
        // What was reported of this screen behind the other app was only provisional.
        let isBack = isInFront && wasBehind, isNew = before != nil
        (before, wasBehind) = (nil, !isInFront)
        guard !isNew, let new, let regions, screen.size == self.screen?.size, !Self.hasTurned(from: regions, to: new) else {
            self = CoveredArea()
            (self.regions, least, self.screen) = (new, new, screen)
            return nil
        }
        if self.screen != screen {
            self.screen = screen
            least = regions
        }
        guard new != regions else {
            pending = nil
            return nil
        }
        pending = new
        guard Self.area(of: new) > Self.area(of: regions) else { return Self.shrinkage }
        // It grew meanwhile, and nothing has been seen to move yet.
        guard isBack else { return Self.growth }
        settle()
        return nil
    }

    public mutating func settle() {
        guard let pending else { return }
        regions = pending
        if Self.area(of: pending) < Self.area(of: least ?? []) || least == nil { least = pending }
        self.pending = nil
    }

    /// Half a turn keeps the size of the screen. What grows or shrinks stays around the camera.
    private static func hasTurned(from old: [CGRect], to new: [CGRect]) -> Bool {
        !old.isEmpty && !new.isEmpty && !old.contains { region in new.contains(where: region.intersects) }
    }

    private static func area(of regions: [CGRect]) -> CGFloat { regions.reduce(0) { $0 + $1.width * $1.height } }
}

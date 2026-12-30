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
    ///   the island. None of that is on the screen. What it says as the app is in front again counts.
    public mutating func report(_ new: [CGRect]?, on screen: Screen, isInFront: Bool = true) -> Duration? {
        guard isInFront || regions == nil else {
            pending = nil
            return nil
        }
        guard let new, let regions, screen.size == self.screen?.size, !Self.hasTurned(from: regions, to: new) else {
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
        return Self.area(of: new) > Self.area(of: regions) ? Self.growth : Self.shrinkage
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

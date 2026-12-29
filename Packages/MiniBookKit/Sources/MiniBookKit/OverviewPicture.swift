// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

public import CoreGraphics
import Observation
public import RemoteDesktopCore

/// The small picture of the desktop in the zoom overview. Reading a frame back and scaling it can take longer than a
/// step of a pinch may, so it is done elsewhere and the overview does without until it is there.
@MainActor
@Observable
public final class OverviewPicture {
    private var latest: (display: DisplayID?, image: CGImage)?
    @ObservationIgnored private var requests = 0

    public init() {}

    /// Only of the display it is asked for.
    public func image(of display: DisplayID?) -> CGImage? { latest?.display == display ? latest?.image : nil }

    /// `shown`: the display on the screen once the picture is ready. One that has gone meanwhile, or a picture that a
    /// later request or ``clear()`` has overtaken, is dropped.
    public func load(_ display: DisplayID?, shown: () -> DisplayID?, from read: @escaping @Sendable () -> CGImage?) async {
        requests += 1
        let request = requests
        latest = nil
        let image = await Task.detached(priority: .userInitiated, operation: read).value
        guard !Task.isCancelled, request == requests, shown() == display, let image else { return }
        latest = (display, image)
    }

    public func clear() {
        requests += 1
        latest = nil
    }
}

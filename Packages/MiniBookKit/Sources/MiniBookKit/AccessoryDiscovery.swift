// Copyright © 2026 Sree Raman
// SPDX-License-Identifier: Apache-2.0

import Foundation
import GameController
import Observation

/// Which keyboard and pointing device are attached. iOS tells an app about those that were there all along only a
/// moment after it first asks, so this asks as soon as a session is made, before it has connected.
@MainActor
@Observable
public final class AccessoryDiscovery {
    public static let shared = AccessoryDiscovery(arguments: ProcessInfo.processInfo.arguments)

    /// How long what iOS reports still counts as attached before.
    static let duration = Duration.seconds(1)

    public private(set) var attached: InputAccessories = []
    /// Whatever is reported from now on was attached just now.
    public private(set) var isSettled = false

    /// For a test: what to report instead, and how long after ``start()``.
    @ObservationIgnored private let simulated: (accessories: InputAccessories, delay: Duration)?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    /// `-MiniBookAccessories keyboard,pointer` stands in for what is attached and `-MiniBookAccessoryDelay 400` has it
    /// reported that many milliseconds late. Otherwise UI tests have nothing attached: a simulator reports the
    /// keyboard and mouse of the Mac it runs on.
    init(arguments: [String]) {
        func value(_ name: String) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        if let names = value("-MiniBookAccessories")?.split(separator: ",") {
            let accessories = (names.contains("keyboard") ? InputAccessories.keyboard : []).union(names.contains("pointer") ? .pointer : [])
            simulated = (accessories, .milliseconds(value("-MiniBookAccessoryDelay").flatMap(Int.init) ?? 0))
        } else {
            simulated = arguments.contains("-MiniBookUITestMode") ? ([], .zero) : nil
        }
    }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        Task {
            try? await Task.sleep(for: Self.duration)
            isSettled = true
        }
        if let simulated {
            guard simulated.delay > .zero else { return attached = simulated.accessories }
            Task {
                try? await Task.sleep(for: simulated.delay)
                attached = simulated.accessories
            }
            return
        }
        for name in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect, .GCMouseDidConnect, .GCMouseDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            })
        }
        look()
    }

    private func look() {
        let now = (GCKeyboard.coalesced == nil ? InputAccessories() : .keyboard).union(GCMouse.current == nil ? [] : .pointer)
        if now != attached { attached = now }
    }
}

// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import CoreGraphics
import CoreVideo
import Foundation
import RemoteDesktopCore
import RemoteDesktopSimulated

/// Fills the simulated environment's library so tests and screenshots start from a known state.
enum SeedData {
    static let studioMacID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static let macMiniID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
    static let buildServerID = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!
    static let macBookID = UUID(uuidString: "00000000-0000-4000-8000-000000000004")!

    /// A seeded computer: what is saved, how it was last used and how long ago, the simulated
    /// desktop its thumbnail shows and what it was seen to be.
    private typealias Entry = (
        configuration: ComputerConfiguration, mode: SessionMode?, ago: TimeInterval?, desktop: SimulationScenario?, kind: ComputerKind?
    )

    /// `thumbnails` is the folder of `-MiniBookThumbnails`. `sharesName` is `-MiniBookSharedName`.
    @MainActor
    static func seed(
        _ setup: ScenarioSetup,
        into repository: ComputerRepository,
        secrets: any SecretStore,
        clock: any AppClock,
        thumbnails: URL? = nil,
        sharesName: Bool = false
    ) async {
        var entries: [Entry]
        switch setup.seed {
        case .empty: return
        case .populated: entries = populated(setup)
        case .showcase: entries = showcase(setup)
        }
        if sharesName { entries[0].configuration.name = "" }
        let now = clock.now
        for (offset, entry) in entries.enumerated() {
            let configuration = entry.configuration
            // Creation dates a second apart keep the grid order stable.
            repository.save(configuration, now: now.addingTimeInterval(Double(offset) - 30 * 86400))
            if let mode = entry.mode, let ago = entry.ago {
                repository.recordConnection(id: configuration.id, mode: mode, at: now.addingTimeInterval(ago))
            }
            repository.setKind(entry.kind, id: configuration.id)
            if let picture = thumbnails.flatMap({ try? Data(contentsOf: $0.appending(path: "\(configuration.displayName).jpg")) }) {
                repository.setThumbnail(picture, id: configuration.id)
            } else if let desktop = entry.desktop, let thumbnail = await thumbnail(for: desktop) {
                repository.setThumbnail(thumbnail, id: configuration.id)
            }
            if setup.savesPasswords || setup.savesWrongPassword {
                let password = setup.savesWrongPassword ? "not-the-password" : "demo"
                try? secrets.setSecret(password, for: .remoteDesktopPassword(for: configuration), protection: configuration.passwordProtection)
            }
        }
        if sharesName {
            repository.learnName("Studio Mac", id: studioMacID)
            // The other one takes the name that the first gives on connecting.
            Task {
                while repository.record(id: studioMacID)?.remoteName == nil { try? await Task.sleep(for: .milliseconds(50)) }
                if let name = repository.record(id: studioMacID)?.remoteName { repository.learnName(name, id: macBookID) }
            }
        }
    }

    private static func populated(_ setup: ScenarioSetup) -> [Entry] {
        // Remote displays rather than fitted ones, so screenshots look the same on every device.
        var studio = ComputerConfiguration(id: studioMacID, name: "Studio Mac", host: "studio-mac.local", username: "demo", display: .remoteDisplays)
        // It can be woken from the library; the others can't yet.
        studio.wakeAddress = HardwareAddress("3c:22:fb:5d:9a:10")
        setup.primaryComputer(&studio)
        var mini = ComputerConfiguration(id: macMiniID, name: "Mac mini", host: "mini.example.com", username: "demo", display: .remoteDisplays)
        mini.tunnel.isEnabled = true
        mini.tunnel.username = "demo"
        let server = ComputerConfiguration(id: buildServerID, name: "Build Server", host: "192.168.1.40", port: 5901, backendID: BackendID.vnc)
        let laptop = ComputerConfiguration(id: macBookID, name: "", host: "jamies-macbook-air.local", username: "jamie")
        return [
            (studio, .highPerformance, -18 * 60, .highPerformance, primaryKind(setup)),
            (mini, .standard, -26 * 3600, .standard, .macMini),
            // A plain VNC server says nothing of the machine behind it, and the laptop was never reached.
            (server, .standard, -6 * 86400, .genericVNC, nil),
            (laptop, nil, nil, nil, nil),
        ]
    }

    private static func showcase(_ setup: ScenarioSetup) -> [Entry] {
        var studio = ComputerConfiguration(id: studioMacID, name: "Studio Mac", host: "studio-mac.local", username: "demo", display: .remoteDisplays)
        setup.primaryComputer(&studio)
        let laptop = ComputerConfiguration(id: macBookID, name: "MacBook Pro", host: "macbook-pro.local", username: "demo", display: .remoteDisplays)
        var mini = ComputerConfiguration(id: macMiniID, name: "Mac mini", host: "mini.example.com", username: "demo", display: .remoteDisplays)
        mini.tunnel.isEnabled = true
        mini.tunnel.username = "demo"
        // Times whose descriptions fit on one line under a card on an iPhone.
        return [
            (studio, .highPerformance, -2 * 3600, .highPerformance, primaryKind(setup)),
            (laptop, .highPerformance, -26 * 3600, .highPerformance, .macBook),
            (mini, .standard, -6 * 86400, .standard, .macMini),
        ]
    }

    /// The scenario's desktop is the first computer's.
    private static func primaryKind(_ setup: ScenarioSetup) -> ComputerKind {
        setup.scenarios.first?.desktopEnvironment == .hyprland ? .omarchy : .macStudio
    }

    /// The first frame the simulated desktop draws for a scenario, as JPEG.
    static func thumbnail(for base: SimulationScenario) async -> Data? {
        var scenario = base
        scenario.phaseDelay = .zero
        scenario.frameRate = 0
        scenario.playsTone = false
        scenario.disconnect = nil
        scenario.failure = nil
        scenario.tunnelPrompts = []
        scenario.consoleUser = nil
        scenario.displays = scenario.displays.prefix(1).map {
            SimulationScenario.Display(name: $0.name, pixelSize: PixelSize(width: $0.pixelSize.width / 2, height: $0.pixelSize.height / 2), scale: $0.scale / 2)
        }
        let request = ConnectionRequest(
            transport: SimulatedTransport(),
            prompts: StaticPromptHandler(username: scenario.account?.username ?? "", password: scenario.account?.password ?? "")
        )
        guard let session = try? await SimulatedBackend(scenario: scenario).connect(request) else { return nil }
        defer { Task { await session.disconnect() } }
        guard let display = session.layout.displays.first, let frame = await session.frames(for: display.id).next() else { return nil }
        let image: CGImage? = frame.surface.withUnsafeBuffer { buffer in
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
            return CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: CVPixelBufferGetWidth(buffer),
                height: CVPixelBufferGetHeight(buffer),
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )?.makeImage()
        }
        return image.flatMap { ThumbnailEncoder.jpegData(from: $0) }
    }
}

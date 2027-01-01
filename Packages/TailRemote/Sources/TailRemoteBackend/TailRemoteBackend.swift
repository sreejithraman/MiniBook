// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Synchronization
public import RemoteDesktopCore

/// Shared by one opening and its redials, including attempts that never deliver a frame.
final class TailRemoteHistory: Sendable {
    private let sessions = Mutex<Set<String>>([])
    let display: MacDisplayOwnership

    init(display: MacDisplayOwnership = MacDisplayOwnership()) {
        self.display = display
    }

    var ids: Set<String> { sessions.withLock { $0 } }
    func record(_ id: String) { sessions.withLock { _ = $0.insert(id) } }
}

/// TailRemote reuses the ID "virtual". Only the latest selection may remove it.
/// A new attempt supersedes an old status check immediately. If DELETE already
/// started, finish it before checking which displays are still on the Mac.
actor MacDisplayOwnership {
    struct Claim: Sendable, Equatable {
        let origin: URL
        let id: String
        let token = UUID()
    }

    private var current: Claim?
    private var deletion: Task<Void, Never>?

    func take(on origin: URL) async throws -> Claim? {
        if let deletion {
            let (done, signal) = AsyncStream.makeStream(of: Void.self)
            let deadline = Task {
                try await Task.sleep(for: .seconds(2))
                signal.finish()
            }
            defer { deadline.cancel() }
            Task { await deletion.value; signal.finish() }
            for await _ in done {}
            try Task.checkCancellation()
            guard self.deletion == nil else { throw URLError(.timedOut) }
        }
        guard let current, current.origin == origin else { return nil }
        return record(current.id, on: origin)
    }

    func record(_ id: String?, on origin: URL) -> Claim? {
        current = id.map { Claim(origin: origin, id: $0) }
        return current
    }

    func remove(_ claim: Claim, using action: @escaping @Sendable () async -> Bool) async {
        guard current == claim, deletion == nil else { return }
        let task = Task {
            if await action() { current = nil }
            deletion = nil
        }
        deletion = task
        await task.value
    }
}

public struct TailRemoteBackend: RemoteDesktopBackend {
    public static let id = "tailremote"
    public let descriptor = BackendDescriptor(
        id: Self.id, displayName: "TailRemote", defaultPort: 7443, bonjourServiceType: nil, supportedModes: [.highPerformance]
    )

    public static let displayLimits = DisplayConfigurationLimits(
        maximumVirtualDisplays: 1,
        minimumPointSize: PixelSize(width: 640, height: 480),
        maximumPixelSize: PixelSize(width: 3840, height: 2160),
        canSelectPhysicalDisplays: false
    )

    private let send: TailRemoteHost.Send

    private let retry: TailRemoteHistory?
    private var previousDisplay: MacDisplayOwnership?

    public init() { self.init(send: TailRemoteHost.perform) }
    init(history: TailRemoteHistory? = nil, send: @escaping TailRemoteHost.Send) {
        retry = history
        self.send = send
    }

    /// Physical displays use the same UUID as the Mac’s Space map. The fitted
    /// display has only a host-local alias, never a physical UUID.
    package struct MacDisplays: Sendable {
        package let physical: Set<UUID>
        package let primary: UUID?
        package let shown: UUID?

        init?(shown display: TailRemoteHost.Display, available: [TailRemoteHost.Display]) {
            let panels = available.filter { $0.isVirtual != true }
            let ids = Set(panels.compactMap { UUID(uuidString: $0.id) })
            guard ids.count == panels.count, !ids.isEmpty,
                  !ids.contains(where: { $0.uuidString == "00000000-0000-0000-0000-000000000000" }) else { return nil }
            if display.isVirtual == true {
                guard display.id == "virtual" else { return nil }
                shown = nil
            } else {
                guard let id = UUID(uuidString: display.id), ids.contains(id) else { return nil }
                shown = id
            }
            physical = ids
            let main = panels.filter { $0.primary == true }
            primary = main.count == 1 ? UUID(uuidString: main[0].id) : nil
        }
    }

    package static func macDisplays(of session: any RemoteSession) -> MacDisplays? {
        (session as? TailRemoteSession)?.macDisplays
    }

    package static func resuming(_ session: any RemoteSession) -> Self? {
        guard let viewer = session as? TailRemoteSession else { return nil }
        return Self(history: viewer.history, send: viewer.host.send)
    }

    /// An explicit Reconnect can take over another session. Only display ownership carries over.
    package func reopening() -> Self {
        var backend = Self(send: send)
        backend.previousDisplay = retry?.display ?? previousDisplay
        return backend
    }

    public static func host(from address: String) -> String? {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let match = text.wholeMatch(of: /https:\/\/([a-z0-9-]+\.[a-z0-9-]+\.ts\.net):7443\/?/) else { return nil }
        return String(match.1)
    }

    static func origin(for endpoint: Endpoint) -> URL? {
        guard let host = host(from: "https://\(endpoint)") else { return nil }
        return URL(string: "https://\(host):7443")
    }

    package enum Platform: String, Sendable { case linux, macos }

    package static func availablePlatform(on name: String, control: Bool) async -> Platform? {
        guard let host = try? TailRemoteHost(endpoint: Endpoint(host: name, port: 7443)) else { return nil }
        return await host.availablePlatform(control: control)
    }

    public func connect(_ request: ConnectionRequest) async throws(ConnectionFailure) -> any RemoteSession {
        guard !request.transport.isTunnelled else {
            throw .tunnelFailed(detail: "TailRemote needs a direct Tailscale connection.")
        }
        guard !request.options.requiresServerAuthentication else {
            throw .identityUnverifiable(detail: "TailRemote uses Tailscale access instead of a computer password.")
        }
        guard request.options.mode != .require(.standard) else {
            throw .modeUnavailable(mode: .standard, reason: .notSupportedByBackend)
        }
        let endpoint = request.transport.peer
        var session: TailRemoteSession?
        do {
            request.progress(.reachingHost)
            let host = try TailRemoteHost(endpoint: endpoint, send: send)
            let options = request.options
            let history = retry ?? TailRemoteHistory(display: previousDisplay ?? MacDisplayOwnership())
            func open(hevc: Bool) async throws -> TailRemoteSession {
                try Task.checkCancellation()
                let intent: TailRemoteHost.Intent = retry == nil && session == nil
                    ? .userInitiated : .retry(knownIDs: history.ids)
                let control = options.controlMode == .control
                let selection = try await host.select(
                    options.displays, refreshRate: options.maximumFramesPerSecond, intent: intent, control: control, history: history
                )
                let viewer: TailRemoteSession
                do {
                    try Task.checkCancellation()
                    request.progress(.negotiating)
                    try Task.checkCancellation()
                    viewer = try TailRemoteSession(host: host, platform: selection.platform, audio: options.wantsAudio,
                                                   control: control, hevc: hevc, clipboard: options.wantsClipboard,
                                                   createdDisplay: selection.createdDisplay, history: history, macDisplays: selection.macDisplays)
                } catch {
                    if let claim = selection.createdDisplay { await host.removeCreatedDisplay(claim, history: history) }
                    throw error
                }
                session = viewer
                request.progress(.startingMedia)
                try await viewer.start(display: selection.display, options: options)
                return viewer
            }
            guard options.allowsHEVC else { return try await open(hevc: false) }
            do {
                return try await open(hevc: true)
            } catch {
                // An older peer can accept HEVC and then fail to produce a decodable first frame.
                guard let first = session, !Task.isCancelled, !(error is URLError) else { throw error }
                if case ConnectionFailure.hostInterruption = error { throw error }
                if case ConnectionFailure.permissionDenied = error { throw error }
                await first.disconnect()
                return try await open(hevc: false)
            }
        } catch {
            await session?.disconnect()
            if Task.isCancelled || error is CancellationError { throw .cancelled }
            if let failure = error as? ConnectionFailure { throw failure }
            if error is URLError {
                throw .unreachable(host: endpoint.host, detail: "Check TailRemote and Tailscale on both devices.")
            }
            throw .protocolViolation(detail: "Couldn’t negotiate a TailRemote session.")
        }
    }
}

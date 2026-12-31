// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

extension HostInterruption {
    init?(tailRemoteCode code: String) {
        switch code {
        case "session-locked": self = .locked
        case "session-replaced": self = .replaced
        case "direction-switched", "reverse-control": self = .directionSwitched
        default: return nil
        }
    }
}

struct TailRemoteHost: Sendable {
    typealias Platform = TailRemoteBackend.Platform

    struct Display: Codable {
        let id: String
        var refreshRate: Double?
        var framesPerSecond: Int {
            guard let refreshRate, refreshRate > 0 else { return 60 }
            return Int(min(120, refreshRate).rounded())
        }
        var primary: Bool?
        var isVirtual: Bool?
        var width: Int?
        var height: Int?
        var pixelWidth: Int?
        var pixelHeight: Int?
    }

    struct Status: Decodable {
        let platform: String
        let displays: [Display]
        let virtualDisplays: Bool?
        let screenRecording: Bool?
        let accessibility: Bool?
        let sessionLocked: Bool?
        struct Viewer: Decodable { let id: String }
        let sessions: [Viewer]?
    }

    struct DisplayRequest: Codable {
        let width: Int
        let height: Int
        let hiDPI: Bool

        let refreshRate: Int

        init(_ request: VirtualDisplayRequest, refreshRate: Int = 60, platform: Platform = .linux) {
            self.refreshRate = TailRemoteStream.rate(refreshRate)
            let w = Double(max(1, request.pointSize.width))
            let h = Double(max(1, request.pointSize.height))
            hiDPI = request.scale == 2
            let maximum = hiDPI ? 4096.0 : 8192.0
            let minimumHeight = platform == .macos ? 600.0 : 480.0
            let factor = min(maximum / max(w, h), max(1, 640 / w, minimumHeight / h))
            // A 1× mode can gain an odd pixel when scaled up to the host's minimum.
            let mask = hiDPI ? ~0 : ~1
            width = max(640, Int((w * factor).rounded())) & mask
            height = max(Int(minimumHeight), Int((h * factor).rounded())) & mask
        }

        func matches(_ display: Display) -> Bool {
            let scale = hiDPI ? 2 : 1
            return display.isVirtual == true && display.pixelWidth == width * scale && display.pixelHeight == height * scale
                && display.width == width && display.height == height
        }
    }

    private struct VirtualDisplayUnavailable: Error {}

    struct Offer: Codable {
        let sdp: String
        let displayID: String
        let audio: Bool
        var clientId = UUID().uuidString
        let fps: Int
        let maxBitrateMbps: Int?
        let codec: String
        var showCursor = true
    }

    struct Answer: Decodable {
        let sessionID: String
        let sdp: String
    }

    let origin: URL
    typealias Send = @Sendable (URLRequest) async throws -> (status: Int, data: Data)
    let send: Send

    init(endpoint: Endpoint, send: @escaping Send = Self.perform) throws {
        guard let url = TailRemoteBackend.origin(for: endpoint) else {
            throw ConnectionFailure.unsupportedServer(detail: "Use the TailRemote HTTPS address on Tailscale.")
        }
        self.origin = url
        self.send = send
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static func perform(_ request: URLRequest) async throws -> (status: Int, data: Data) {
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private func request(_ path: String, body: (any Encodable)? = nil, delete: Bool = false, timeout: TimeInterval? = nil) async throws -> Data {
        var request = URLRequest(url: origin.appending(path: "api/" + path))
        if let timeout { request.timeoutInterval = timeout }
        request.setValue(origin.absoluteString, forHTTPHeaderField: "Origin")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        } else if delete {
            request.httpMethod = "DELETE"
            request.timeoutInterval = timeout ?? 3
        }
        let (status, data) = try await send(request)
        struct Interruption: Decodable { let code: String }
        switch status {
        case 200..<300:
            return data
        case 401, 403:
            throw ConnectionFailure.permissionDenied(detail: "Check TailRemote’s Tailscale access settings.")
        default:
            if let rejection = try? JSONDecoder().decode(Interruption.self, from: data),
               let reason = HostInterruption(tailRemoteCode: rejection.code) {
                throw ConnectionFailure.hostInterruption(reason)
            }
            if path == "displays", [400, 409, 422, 500].contains(status) { throw VirtualDisplayUnavailable() }
            throw ConnectionFailure.protocolViolation(detail: "TailRemote could not complete the request.")
        }
    }

    private func supportedStatus(control: Bool, timeout: TimeInterval? = nil) async throws -> (Platform, Status) {
        let status = try JSONDecoder().decode(Status.self, from: await request("status", timeout: timeout))
        guard let platform = Platform(rawValue: status.platform) else {
            throw ConnectionFailure.unsupportedServer(detail: "Use a TailRemote host running on a Mac or Omarchy.")
        }
        if platform == .macos {
            if status.screenRecording == false {
                throw ConnectionFailure.permissionDenied(detail: "Allow Screen Recording for TailRemote in Privacy & Security on the Mac.")
            }
            if control && status.accessibility == false {
                throw ConnectionFailure.permissionDenied(detail: "Allow Accessibility for TailRemote on the Mac or turn on Observe Only.")
            }
        }
        return (platform, status)
    }

    func availablePlatform(control: Bool = true) async -> Platform? {
        guard let (platform, status) = try? await supportedStatus(control: control, timeout: 2),
              status.displays.contains(where: { !$0.id.isEmpty && $0.isVirtual != true }) else { return nil }
        return platform
    }

    enum Intent {
        case userInitiated
        /// An offer can be superseded even before the host assigns it an ID.
        case retry(knownIDs: Set<String>)
    }

    struct Selection: Sendable {
        let platform: Platform
        let display: Display
        let createdDisplay: MacDisplayOwnership.Claim?
        var macDisplays: TailRemoteBackend.MacDisplays?
    }

    func select(
        _ preference: SessionOptions.DisplayPreference, refreshRate: Int = 60, intent: Intent = .userInitiated,
        control: Bool = true, history: TailRemoteHistory = TailRemoteHistory()
    ) async throws -> Selection {
        var claim = try await history.display.take(on: origin)
        let (platform, status) = try await supportedStatus(control: control)
        if status.sessionLocked == true { throw ConnectionFailure.hostInterruption(.locked) }
        // A transport close can arrive before the session-replaced message.
        // Check before changing a display or posting another offer.
        if case .retry(let knownIDs) = intent, status.sessions?.contains(where: { !knownIDs.contains($0.id) }) == true {
            throw ConnectionFailure.hostInterruption(.replaced)
        }
        if let id = claim?.id,
           platform != .macos || !status.displays.contains(where: { $0.id == id && $0.isVirtual == true }) {
            claim = await history.display.record(nil, on: origin)
        }
        func selection(_ display: Display) -> Selection {
            Selection(platform: platform, display: display, createdDisplay: claim,
                      macDisplays: platform == .macos ? .init(shown: display, available: status.displays) : nil)
        }
        if case .virtual(let requests) = preference, let first = requests.first, status.virtualDisplays ?? (platform == .macos) {
            let target = DisplayRequest(first, refreshRate: refreshRate, platform: platform)
            do {
                // A cancelled HTTP request can leave a persistent Mac display without its ID.
                // Finish the mutation, then let the caller tear down the selection on cancellation.
                try Task.checkCancellation()
                let data = try await Task { try await request("displays", body: target) }.value
                let display = try JSONDecoder().decode(Display.self, from: data)
                let created = platform == .macos && display.isVirtual == true
                    && !status.displays.contains { $0.isVirtual == true || $0.id == display.id }
                if created { claim = await history.display.record(display.id, on: origin) }
                if target.matches(display) {
                    return selection(display)
                }
                if let claim { await removeCreatedDisplay(claim, history: history) }
            } catch is VirtualDisplayUnavailable {
                // Hyprland can advertise virtual displays but reject the requested mode.
            }
        }
        let physical = status.displays.filter { !$0.id.isEmpty && $0.isVirtual != true }
        guard let display = physical.first(where: { $0.primary == true }) ?? physical.first else {
            throw ConnectionFailure.unsupportedServer(detail: "TailRemote found no physical display.")
        }
        return selection(display)
    }

    func offer(sdp: String, display: Display, audio: Bool, stream: TailRemoteStream, hevc: Bool) async throws -> Answer {
        let body = Offer(sdp: sdp, displayID: display.id, audio: audio, fps: stream.fps,
                         maxBitrateMbps: stream.maxBitrateMbps, codec: hevc ? "H265" : "H264")
        let answer = try JSONDecoder().decode(Answer.self, from: await request("offer", body: body))
        guard answer.sessionID.wholeMatch(of: /[a-zA-Z0-9_-]{1,128}/) != nil else {
            throw ConnectionFailure.protocolViolation(detail: "Invalid TailRemote session identifier.")
        }
        return answer
    }

    func clipboardText() async throws -> String {
        struct Contents: Decodable { let text: String }
        return try JSONDecoder().decode(Contents.self, from: await request("clipboard")).text
    }

    func setClipboardText(_ text: String) async throws {
        _ = try await request("clipboard", body: ["text": text])
    }

    func updateStream(_ stream: TailRemoteStream, sessionID: String) async throws {
        _ = try await request("sessions/\(sessionID)/stream", body: stream)
    }

    @discardableResult
    func resize(_ request: VirtualDisplayRequest, displayID: String, sessionID: String,
                refreshRate: Int = 60, platform: Platform = .linux) async throws -> Display {
        guard displayID.wholeMatch(of: /[a-zA-Z0-9_-]{1,128}/) != nil else {
            throw ConnectionFailure.protocolViolation(detail: "Invalid TailRemote display identifier.")
        }
        let target = DisplayRequest(request, refreshRate: refreshRate, platform: platform)
        let data = try await self.request("displays/\(displayID)/mode", body: target)
        let display = try JSONDecoder().decode(Display.self, from: data)
        guard display.id == displayID, target.matches(display) else { throw VirtualDisplayUnavailable() }
        try Task.checkCancellation()
        // The mode changes the output. Rebind capture so the encoder follows it on the same peer.
        _ = try await self.request("sessions/\(sessionID)/display", body: ["displayId": displayID])
        return display
    }

    func removeCreatedDisplay(_ claim: MacDisplayOwnership.Claim, history: TailRemoteHistory) async {
        let id = claim.id
        guard claim.origin == origin, id.wholeMatch(of: /[a-zA-Z0-9_-]{1,128}/) != nil else { return }
        await Task {
            // A replacement viewer may already be using the Mac's single virtual display.
            guard let data = try? await request("status", timeout: 3),
                  let status = try? JSONDecoder().decode(Status.self, from: data),
                  status.platform == "macos", status.sessions?.isEmpty == true,
                  status.displays.contains(where: { $0.id == id && $0.isVirtual == true })
            else { return }
            await history.display.remove(claim) {
                (try? await request("displays/\(id)", delete: true, timeout: 1.5)) != nil
            }
        }.value
    }

    func close(_ id: String) async {
        _ = try? await request("sessions/" + id, delete: true)
    }
}

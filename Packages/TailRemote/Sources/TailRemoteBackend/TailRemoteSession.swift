// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import CoreImage
import Foundation
import RemoteDesktopCore
import Synchronization
@preconcurrency import WebRTC

/// WebRTC delivers decoded H.264 as NV12. The shared Metal renderer takes BGRA.
final class VideoSink: NSObject, RTCVideoRenderer {
    weak var session: TailRemoteSession?
    private let context = CIContext(options: [.cacheIntermediates: false])

    private struct Picture: Sendable {
        let pixels: CVReadOnlyPixelBuffer
        let size: PixelSize
    }

    // Serialize resume with the video callback so a cached picture never overwrites a newer one.
    private let pending = Mutex<Picture?>(nil)

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, let buffer = frame.buffer as? RTCCVPixelBuffer else { return }
        let picture = Picture(pixels: CVReadOnlyPixelBuffer(unsafeBuffer: buffer.pixelBuffer),
                              size: PixelSize(width: Int(frame.width), height: Int(frame.height)))
        pending.withLock { cached in
            guard let session else { return }
            cached = picture
            if session.state == .connected {
                publish(picture, to: session)
                cached = nil
            }
        }
    }

    func resume() {
        pending.withLock { cached in
            guard let session, session.state == .connected, let picture = cached else { return }
            publish(picture, to: session)
            cached = nil
        }
    }

    private func publish(_ picture: Picture, to session: TailRemoteSession) {
        let size = picture.size
        picture.pixels.withUnsafeBuffer { buffer in
            if CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA {
                session.publish(picture.pixels, size: size)
                return
            }
            var output: CVPixelBuffer?
            let attributes = [kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary
            guard CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_32BGRA, attributes, &output) == kCVReturnSuccess,
                  let output else { return }
            context.render(CIImage(cvPixelBuffer: buffer), to: output)
            session.publish(.adopting(output), size: size)
        }
    }
}

// WebRTC proxies serialize calls on their own threads. State shared with callbacks
// is behind the mutex. No synchronous WebRTC call is made while it is locked.
final class TailRemoteSession: NSObject, RemoteSession, InputSink, RTCDataChannelDelegate, @unchecked Sendable {
    private struct State {
        var status = SessionState.connected
        var shutdown: Task<Void, Never>?
        var layout = DesktopLayout.empty
        var encoder = TailRemoteInput()
        var id: String?
        var display: TailRemoteHost.Display?
        var viewerFPS = 60
    }

    private let shared = Mutex(State())
    private let channel: RTCDataChannel
    private let peer: RTCPeerConnection
    private let audioTrack: RTCAudioTrack?
    private let track: RTCVideoTrack
    let sink = VideoSink()
    let host: TailRemoteHost
    private let platform: TailRemoteHost.Platform
    let history: TailRemoteHistory
    private let createdDisplay: MacDisplayOwnership.Claim?
    private let control: Bool
    private let hevc: Bool
    private let clipboard: TailRemoteClipboard?
    private let changes = Broadcaster<SessionEvent>(replaysLatest: true)
    private let hub = FrameHub()
    private let outgoing = DispatchQueue(label: "MiniBook.TailRemote.input")
    let info: SessionInfo
    var capabilities: SessionCapabilities {
        var result = SessionCapabilities()
        result.quality = .available(self)
        if let clipboard { result.clipboard = .available(clipboard) }
        #if os(iOS)
        if let output, audioTrack != nil { result.audio = .available(output) }
        #endif
        if shared.withLock({ $0.display?.isVirtual == true && !$0.status.isDisconnected }) {
            result.displayConfiguration = .available(self)
        }
        return result
    }
    let macDisplays: TailRemoteBackend.MacDisplays?
    private let factory: RTCPeerConnectionFactory
    #if os(iOS)
    private let output: TailRemoteAudio?
    #endif
    var state: SessionState { shared.withLock { $0.status } }
    var layout: DesktopLayout { shared.withLock { $0.layout } }
    var input: any InputSink { self }
    var isTakingInput: Bool { control && state == .connected }

    private static let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
    private static let initializeSSL = RTCInitializeSSL()

    init(host: TailRemoteHost, platform: TailRemoteHost.Platform, audio: Bool, control: Bool,
         hevc: Bool = true, clipboard: Bool = false, createdDisplay: MacDisplayOwnership.Claim? = nil,
         history: TailRemoteHistory = TailRemoteHistory(), macDisplays: TailRemoteBackend.MacDisplays? = nil) throws {
        self.macDisplays = macDisplays
        self.history = history
        self.createdDisplay = createdDisplay
        self.platform = platform
        self.clipboard = clipboard && control ? TailRemoteClipboard(host: host) : nil
        self.hevc = hevc
        let decoders = TailRemoteVideoDecoderFactory()
        decoders.allowsHEVC = hevc
        self.host = host
        self.control = control
        _ = Self.initializeSSL
        #if os(iOS)
        // A shared audio device would mix simultaneous desktops into one stream.
        let output = audio ? TailRemoteAudio() : nil
        self.output = output
        factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: decoders, audioDevice: output
        )
        #else
        // WebRTC's macOS framework doesn't export the custom audio device protocol.
        factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(), decoderFactory: decoders
        )
        #endif
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .maxBundle
        let receive = RTCRtpTransceiverInit()
        receive.direction = .recvOnly
        guard let peer = factory.peerConnection(with: configuration, constraints: Self.constraints, delegate: nil),
              let channel = peer.dataChannel(forLabel: "input", configuration: RTCDataChannelConfiguration()),
              let video = peer.addTransceiver(of: .video, init: receive),
              let track = video.receiver.track as? RTCVideoTrack else {
            throw ConnectionFailure.protocolViolation(detail: "Could not prepare WebRTC.")
        }
        #if os(iOS)
        audioTrack = audio ? peer.addTransceiver(of: .audio, init: receive)?.receiver.track as? RTCAudioTrack : nil
        #else
        audioTrack = nil
        #endif
        self.channel = channel
        self.peer = peer
        self.track = track
        info = SessionInfo(
            backendID: TailRemoteBackend.id, mode: .highPerformance, remoteName: host.origin.host() ?? "TailRemote",
            securityDescription: "TailRemote · HTTPS + WebRTC", isTunnelled: false, isEncrypted: true,
            desktopEnvironment: platform == .linux ? .hyprland : nil
        )
        super.init()
        sink.session = self
        track.add(sink)
        channel.delegate = self
        peer.delegate = self
    }

    func localOffer() async throws -> String {
        let offer = try await peer.offer(for: Self.constraints)
        try await peer.setLocalDescription(offer)
        return offer.sdp
    }

    func start(display: TailRemoteHost.Display, options: SessionOptions) async throws {
        let viewerFPS = options.maximumFramesPerSecond
        let hostFPS = display.framesPerSecond
        let stream = TailRemoteStream(quality: options.quality, viewerFPS: viewerFPS, hostFPS: hostFPS)
        let answer = try await host.offer(sdp: localOffer(), display: display, audio: audioTrack != nil,
                                          stream: stream, hevc: hevc)
        bind(sessionID: answer.sessionID, display: display, viewerFPS: viewerFPS)
        try Task.checkCancellation()
        do {
            try await peer.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: answer.sdp))
            let deadline = ContinuousClock.now + .seconds(15)
            while channel.readyState != .open || hub.latestFrame == nil {
                guard !state.isDisconnected else { throw ConnectionFailure.closed(host: info.remoteName) }
                guard ContinuousClock.now < deadline else { throw ConnectionFailure.timedOut(phase: .startingMedia) }
                try await Task.sleep(for: .milliseconds(30))
            }
            try Task.checkCancellation()
            guard !state.isDisconnected else { throw ConnectionFailure.closed(host: info.remoteName) }
        } catch {
            if case .disconnected(.hostInterruption(let reason)) = state {
                throw ConnectionFailure.hostInterruption(reason)
            }
            throw error
        }
    }

    func bind(sessionID: String, display: TailRemoteHost.Display, viewerFPS: Int) {
        history.record(sessionID)
        shared.withLock {
            $0.viewerFPS = viewerFPS
            $0.id = sessionID
            $0.display = display
        }
    }

    func publish(_ buffer: CVReadOnlyPixelBuffer, size: PixelSize) {
        shared.withLock { publish(buffer, size: size, in: &$0) }
    }

    // A mode reply or suspension can overtake the only picture of a still desktop.
    private func refreshLayout(_ state: inout State) {
        if let frame = hub.latestFrame {
            publish(frame.surface, size: frame.pixelSize, in: &state, refreshing: true)
        }
    }

    private func publish(_ buffer: CVReadOnlyPixelBuffer, size: PixelSize, in state: inout State, refreshing: Bool = false) {
        guard !state.status.isDisconnected else { return }
        let scale = platform == .macos ? state.display?.scale(of: size) ?? 1 : 1
        if state.status == .connected, state.layout.displays.first?.pixelSize != size || state.layout.displays.first?.scale != scale {
            let display = RemoteDisplay(
                id: DisplayID(1), name: platform == .macos ? "Mac" : "Omarchy",
                kind: state.display?.isVirtual == true ? .virtual : .physical, frameInDesktop: PixelRect(size: size), scale: scale
            )
            state.layout = DesktopLayout(generation: state.layout.generation + 1, displays: [display])
            changes.send(.layoutChanged(state.layout))
        } else if refreshing { return }
        hub.publish(DisplayFrame(display: DisplayID(1), surface: buffer, pixelSize: size, damage: .full(size),
                                 layoutGeneration: state.layout.generation))
    }

    func events() -> AsyncStream<SessionEvent> { changes.subscribe() }
    func frames(for display: DisplayID) -> FrameMailbox { hub.subscribe() }
    func cursor() -> AsyncStream<CursorState> {
        AsyncStream { $0.yield(CursorState(isCompositedInFrames: true)); $0.finish() }
    }

    func send(_ event: InputEvent) {
        guard control else { return }
        outgoing.async { [self] in
            let packets = shared.withLock { state -> [Data] in
                guard state.status == .connected || event == .releaseAll,
                      let display = state.layout.displays.first else { return [] }
                switch event {
                case .pointer(let p) where p.layoutGeneration != state.layout.generation: return []
                case .scroll(let s) where s.layoutGeneration != state.layout.generation: return []
                default: break
                }
                return state.encoder.packets(event, size: display.pixelSize)
            }
            for packet in packets {
                if !channel.sendData(RTCDataBuffer(data: packet, isBinary: true)) { lost(); break }
            }
        }
    }

    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        switch dataChannel.readyState {
        case .open: _ = dataChannel.sendData(RTCDataBuffer(data: Data("video-ready".utf8), isBinary: false))
        case .closed: lost()
        default: break
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        receive(buffer)
    }

    func receive(_ buffer: RTCDataBuffer) {
        if buffer.isBinary {
            if state == .connected { clipboard?.receive(buffer.data) }
            return
        }
        let message = String(decoding: buffer.data, as: UTF8.self)
        if let reason = HostInterruption(tailRemoteCode: message) {
            end(.hostInterruption(reason))
        } else if message == "display-configuration-changed" {
            // TailRemote stops publishing frames when the encoder changes codec.
            // Rebuild the peer once with H.264, even if the input channel is healthy.
            end(hevc ? .mediaStalled(.codecChanged) : .protocolViolation(detail: "TailRemote could not keep sending H.264 video."))
        }
    }

    private func lost() {
        end(.connectionLost(detail: "TailRemote disconnected."))
    }

    func suspend() async {
        send(.releaseAll)
        transition(from: .connected, to: .suspended)
        audioTrack?.isEnabled = false
    }

    func resume() async {
        transition(from: .suspended, to: .connected)
        sink.resume()
        audioTrack?.isEnabled = true
    }

    private func transition(from: SessionState, to: SessionState) {
        shared.withLock {
            guard $0.status == from else { return }
            $0.status = to
            changes.send(.stateChanged(to))
            if to == .connected { refreshLayout(&$0) }
        }
    }

    func disconnect() async { await end(.userInitiated).value }

    // Record the host's decision before a following channel close can turn it
    // into a recoverable network loss. Tear down WebRTC outside its callback.
    @discardableResult
    private func end(_ reason: DisconnectReason) -> Task<Void, Never> {
        shared.withLock { state in
            if let shutdown = state.shutdown { return shutdown }
            state.status = .disconnected(reason)
            changes.send(.stateChanged(state.status))
            let shutdown = Task { await closeResources() }
            state.shutdown = shutdown
            return shutdown
        }
    }

    private func closeResources() async {
        clipboard?.finish()
        // Closing blocks until WebRTC's event log queue has run, and that queue draws on a limited
        // pool of threads. Waiting on Swift's own limited pool could leave neither able to continue.
        await withCheckedContinuation { closed in
            outgoing.async { [self] in
                peer.delegate = nil
                channel.delegate = nil
                track.remove(sink)
                peer.close()
                closed.resume()
            }
        }
        #if os(iOS)
        output?.finish()
        #endif
        hub.finish()
        changes.finish()
        if let id = shared.withLock({ $0.id }) {
            await host.close(id)
        }
        if let createdDisplay { await host.removeCreatedDisplay(createdDisplay, history: history) }
    }
}

extension TailRemoteSession: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        if newState == .failed || newState == .closed { lost() }
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
}

extension TailRemoteSession: DisplayConfiguration {
    var limits: DisplayConfigurationLimits { TailRemoteBackend.displayLimits }

    func setVirtualDisplays(_ requests: [VirtualDisplayRequest]) async throws {
        let (status, display, sessionID) = shared.withLock { ($0.status, $0.display, $0.id) }
        guard status == .connected, let display, display.isVirtual == true, let sessionID, requests.count == 1 else {
            throw ConnectionFailure.unsupportedServer(detail: "TailRemote needs one active virtual display.")
        }
        try Task.checkCancellation()
        var resized = try await host.resize(requests[0], displayID: display.id, sessionID: sessionID,
                                            refreshRate: display.framesPerSecond, platform: platform)
        resized.refreshRate = display.refreshRate
        shared.withLock { state in
            state.display = resized
            if platform == .macos { refreshLayout(&state) }
        }
    }

    func selectPhysicalDisplays(_ selection: PhysicalDisplaySelection) async throws {
        throw ConnectionFailure.unsupportedServer(detail: "Reconnect to use the primary display.")
    }
}

extension TailRemoteSession: TailRemoteStreamControl {
    var supportedPresets: [QualityPreset] { [.adaptive, .dataSaver] }

    func setPreset(_ preset: QualityPreset) async throws {
        try await setPreset(preset, viewerFPS: shared.withLock { $0.viewerFPS })
    }

    func setPreset(_ preset: QualityPreset, viewerFPS: Int) async throws {
        let (status, id, hostFPS) = shared.withLock { ($0.status, $0.id, $0.display?.framesPerSecond ?? 60) }
        guard !status.isDisconnected, let id else { throw ConnectionFailure.closed(host: info.remoteName) }
        let stream = TailRemoteStream(quality: preset, viewerFPS: viewerFPS, hostFPS: hostFPS)
        try await host.updateStream(stream, sessionID: id)
        shared.withLock { $0.viewerFPS = viewerFPS }
    }
}

extension TailRemoteHost.Display {
    func scale(of size: PixelSize) -> Double {
        guard let width, let height, width > 0, height > 0, !size.isEmpty else { return 1 }
        let scale = Double(size.width) / Double(width)
        return abs(Double(size.height) - Double(height) * scale) <= max(2, scale) ? scale : 1
    }
}

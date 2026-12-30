// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import AVFoundation
import RemoteDesktopDecode
import Synchronization
@preconcurrency import WebRTC

/// TailRemote sizes the stream from the advertised H.264 level. WebRTC can
/// default to Level 3.1 even when Apple's decoder can play a larger picture.
final class TailRemoteVideoDecoderFactory: RTCDefaultVideoDecoderFactory {
    var allowsHEVC = true

    override func createDecoder(_ info: RTCVideoCodecInfo) -> (any RTCVideoDecoder)? {
        if info.name == "H265" { return HEVCDecoder() }
        return super.createDecoder(info)
    }

    override func supportedCodecs() -> [RTCVideoCodecInfo] {
        var codecs = super.supportedCodecs().map { codec in
            guard codec.name == "H264", codec.parameters["packetization-mode"] == "1",
                  codec.parameters["level-asymmetry-allowed"] == "1",
                  let id = codec.parameters["profile-level-id"], id.count == 6,
                  let level = Int(id.suffix(2), radix: 16) else { return codec }

            // Keep WebRTC's profile and packetization, raising only the receive level.
            for candidate in [52, 51, 50, 42, 41, 40, 32] where candidate > level {
                let higher = id.prefix(4) + String(candidate, radix: 16)
                guard AVURLAsset.isPlayableExtendedMIMEType("video/mp4; codecs=\"avc1.\(higher)\"") else { continue }
                var parameters = codec.parameters
                parameters["profile-level-id"] = String(higher)
                return RTCVideoCodecInfo(name: codec.name, parameters: parameters, scalabilityModes: codec.scalabilityModes)
            }
            return codec
        }
        if allowsHEVC {
            codecs.insert(RTCVideoCodecInfo(name: "H265", parameters: [
                "profile-id": "1", "tier-flag": "0", "level-id": "156", "tx-mode": "SRST"
            ]), at: 0)
        }
        return codecs
    }
}

/// WebRTC assembles RTP packets into Annex B access units. VideoToolbox returns
/// Metal-compatible BGRA, so the renderer can use the decoded surface directly.
final class HEVCDecoder: NSObject, RTCVideoDecoder {
    final class Receiver: Sendable {
        // WebRTC registers a callback on its decode queue and accepts frames on the VT output thread.
        private struct Callback: @unchecked Sendable { let send: RTCVideoDecoderCallback }
        private let callback = Mutex<Callback?>(nil)

        func set(_ value: RTCVideoDecoderCallback?) { callback.withLock { $0 = value.map(Callback.init) } }

        private let failure = Mutex<VideoDecoderError?>(nil)

        func takeFailure() -> VideoDecoderError? {
            failure.withLock { pending in
                defer { pending = nil }
                return pending
            }
        }

        func deliver(_ result: Result<DecodedPicture, VideoDecoderError>) {
            if case .failure(let error) = result, error != .noImage {
                failure.withLock { pending in
                    // A later skipped picture must not hide a decoder failure.
                    if case .pictureSkipped = error, pending != nil { return }
                    pending = error
                }
            }
            guard case .success(let picture) = result else { return }
            guard let target = callback.withLock({ $0 }) else { return }
            picture.surface.withUnsafeBuffer { buffer in
                let frame = RTCVideoFrame(buffer: RTCCVPixelBuffer(pixelBuffer: buffer), rotation: ._0,
                                          timeStampNs: Int64(picture.timestamp) * 1_000_000_000 / 90_000)
                frame.timeStamp = Int32(bitPattern: picture.timestamp)
                target.send(frame)
            }
        }
    }

    protocol Decoding: AnyObject {
        func decode(_ picture: EncodedPicture) throws(VideoDecoderError)
        func invalidate()
    }

    private let receiver: Receiver
    private let decoder: any Decoding

    init(receiver: Receiver = Receiver(), decoder: (any Decoding)? = nil) {
        self.receiver = receiver
        self.decoder = decoder ?? VideoDecoder { result in receiver.deliver(result) }
        super.init()
    }

    func implementationName() -> String { "VideoToolbox HEVC" }
    func setCallback(_ callback: @escaping RTCVideoDecoderCallback) { receiver.set(callback) }
    func startDecode(withNumberOfCores numberOfCores: Int32) -> Int { 0 }

    func release() -> Int {
        receiver.set(nil)
        decoder.invalidate()
        return 0
    }

    func decode(_ image: RTCEncodedImage, missingFrames: Bool, codecSpecificInfo: (any RTCCodecSpecificInfo)?,
                renderTimeMs: Int64) -> Int {
        // An asynchronous VideoToolbox error arrives after WebRTC accepted the last frame.
        // Report it on the decode queue so WebRTC requests a keyframe.
        if let error = receiver.takeFailure() { return recover(from: error) }
        let units = AnnexB.nalUnits(in: image.buffer)
        guard !units.isEmpty else { return -1 }
        let picture = EncodedPicture(codec: .hevc, nalUnits: units, isKeyframe: image.frameType == .videoFrameKey,
                                     timestamp: image.timeStamp)
        do {
            try decoder.decode(picture)
            return 0
        } catch {
            return recover(from: error)
        }
    }

    private func recover(from error: VideoDecoderError) -> Int {
        switch error {
        case .noImage: return 0
        case .pictureSkipped: return -1
        default:
            decoder.invalidate()
            return -1
        }
    }
}

extension VideoDecoder: HEVCDecoder.Decoding {}

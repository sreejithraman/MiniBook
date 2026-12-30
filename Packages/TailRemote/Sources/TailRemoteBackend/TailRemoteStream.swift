// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

public import RemoteDesktopCore

public protocol TailRemoteStreamControl: QualityControl {
    var sessionID: String? { get }
    func setPreset(_ preset: QualityPreset, viewerFPS: Int) async throws
}

struct TailRemoteStream: Encodable {
    let fps: Int
    let maxBitrateMbps: Int?
    let updateBitrate = true

    // These are the four rates accepted by TailRemote's offer and stream APIs.
    static func rate(_ hz: Int) -> Int {
        if hz >= 120 { return 120 }
        if hz >= 90 { return 90 }
        if hz >= 60 { return 60 }
        return 30
    }

    init(quality: QualityPreset, viewerFPS: Int, hostFPS: Int) {
        fps = quality == .dataSaver ? 30 : Self.rate(min(viewerFPS, hostFPS))
        maxBitrateMbps = quality == .dataSaver ? 3 : nil
    }
}

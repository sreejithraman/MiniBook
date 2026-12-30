// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import Synchronization

/// TailRemote sends short text on the input channel. Larger copies carry a
/// notification only, so fetch them lazily while the offer is still current.
final class TailRemoteClipboard: ClipboardSync {
    private struct UnsupportedContent: Error {}

    private let host: TailRemoteHost
    private let offers = Broadcaster<RemoteClipboardOffer>(replaysLatest: true, bufferingPolicy: .bufferingNewest(1))
    private let revision = Mutex<UInt64?>(0)

    init(host: TailRemoteHost) { self.host = host }

    func remoteOffers() -> AsyncStream<RemoteClipboardOffer> { offers.subscribe() }

    func receive(_ data: Data) {
        guard data.count >= 6, data.first == 0x12 else { return }
        let fetch = data[data.startIndex + 1] & 1 != 0
        let length = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 2, as: UInt32.self).littleEndian }
        guard fetch || length == data.count - 6 else { return }
        let inline = fetch ? nil : String(data: data.dropFirst(6), encoding: .utf8)
        guard fetch || inline != nil else { return }
        let next = revision.withLock { current -> UInt64? in
            guard let value = current else { return nil }
            current = value &+ 1
            return current
        }
        guard let next else { return }
        offers.send(RemoteClipboardOffer(changeCount: next, typeIdentifiers: ["public.utf8-plain-text"]) { [weak self] in
            guard let self, revision.withLock({ $0 == next }) else { throw CancellationError() }
            let text: String
            if let inline { text = inline } else { text = try await host.clipboardText() }
            guard revision.withLock({ $0 == next }), !Task.isCancelled else { throw CancellationError() }
            return text.isEmpty ? [] : [ClipboardItem(text: text)]
        })
    }

    func sendToRemote(_ items: [ClipboardItem]) async throws {
        guard revision.withLock({ $0 != nil }), !Task.isCancelled else { throw CancellationError() }
        let parts = items.compactMap(\.text)
        guard parts.count == items.count else { throw UnsupportedContent() }
        let text = parts.joined(separator: "\n")
        guard !text.utf8.contains(0) else { throw UnsupportedContent() }
        try await host.setClipboardText(text)
    }

    func finish() {
        revision.withLock { $0 = nil }
        offers.finish()
    }
}

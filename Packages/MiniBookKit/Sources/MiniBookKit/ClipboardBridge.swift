// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
// Modified 2026-12-12 for MiniBook.

import Foundation
import Observation
import RemoteDesktopCore

/// How the clipboards of this device and the remote computer are kept in step. App-wide, chosen in
/// Settings, read when a session opens.
public enum ClipboardMode: String, Sendable, Hashable, Codable, CaseIterable {
    /// The default. What the remote computer copies arrives here by itself; what this device copies
    /// goes over when the user pastes it (the paste control, or ⌘V on a hardware keyboard). iOS hands
    /// the clipboard over for those without asking.
    case explicit
    /// As `explicit`, and in addition whatever this device copies is sent as soon as MiniBook sees it.
    /// Reading the clipboard without a paste gesture makes iOS ask "Allow Paste?" each time the
    /// contents came from another app. Contents marked as concealed (passwords) are never sent this way.
    case automatic
    /// Nothing is shared in either direction.
    case off

    public var title: String {
        switch self {
        case .explicit: String(localized: "When You Paste", bundle: #bundle)
        case .automatic: String(localized: "Automatically", bundle: #bundle)
        case .off: String(localized: "Off", bundle: #bundle)
        }
    }
}

/// Type identifiers MiniBook looks for on the local pasteboard.
public enum PasteboardType {
    /// Set by password managers on what they copy: the item must not be synced or shown.
    public static let concealed = "org.nspasteboard.ConcealedType"
}

/// The clipboard side of one session: carries remote copies to this device, notices when this
/// device's clipboard changes, and — in ``ClipboardMode/automatic`` — sends those changes.
///
/// Echoes are suppressed in both directions: what MiniBook itself wrote to the local pasteboard never
/// counts as a local change (so it is neither flagged nor sent back), and a remote offer that only
/// repeats what was just sent from here is not written again. A Mac also announces its clipboard
/// again, unchanged, after clicks and copy shortcuts; such a repeat is never written, so it cannot
/// replace something copied here since.
///
/// On a session that is not encrypted, ``ClipboardMode/automatic`` acts as
/// ``ClipboardMode/explicit``: what is copied here (passwords included) crosses the network only
/// when the user pastes it.
@MainActor
@Observable
public final class ClipboardBridge {
    public let mode: ClipboardMode
    /// This device's clipboard has changed since MiniBook last sent it or wrote to it. The paste controls
    /// follow it, to be up to date with each copy.
    public var hasUnsentChange: Bool { flaggedChangeCount != nil }
    /// The session can take this device's clipboard right now.
    public private(set) var isAvailable = false
    /// What this device copies is sent without a paste: ``ClipboardMode/automatic`` on an
    /// encrypted session.
    public private(set) var sendsAutomatically = false
    /// How many times this device's clipboard has been sent, for accessibility and tests.
    @ObservationIgnored public private(set) var sendCount = 0
    /// How many looks at this device's clipboard have finished, for tests to wait on.
    @ObservationIgnored private(set) var finishedPolls = 0
    /// How many of the remote computer's clipboard offers have been dealt with, for tests to wait on.
    @ObservationIgnored private(set) var handledOffers = 0
    /// Whether anything watches either clipboard: the remote computer's offers or this device's
    /// change count. Nothing does with sharing off or no session.
    var isWatching: Bool { !tasks.isEmpty }

    @ObservationIgnored private let pasteboard: any LocalPasteboard
    @ObservationIgnored private let clock: any AppClock
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private let convert: Conversion
    @ObservationIgnored private var sync: (any ClipboardSync)?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    /// The local change count that needs no attention: the one MiniBook wrote or sent last. A write
    /// raises the count by one before it returns, and it does not move afterwards (measured on an
    /// iPhone Duo with iOS 27.1 and in the simulator), so the count read right after
    /// MiniBook's own write is the whole of it: any later change is the user's.
    @ObservationIgnored private var acknowledgedChangeCount: Int?
    /// True while MiniBook is writing remote contents locally; the change that causes is not the user's.
    @ObservationIgnored private var isWriting = false
    /// Counts MiniBook's writes. A look at the change count that one of them overtook answers
    /// with the count from before it, which is no change of the user's.
    @ObservationIgnored private var writes = 0
    /// The change count of the copy a paste sent last, read together with what was pasted. A look
    /// that found that copy or an earlier one has nothing left to do; a look that found a later
    /// copy still has.
    @ObservationIgnored private var pastedChangeCount: Int?
    /// The latest change not sent. A paste of an earlier copy leaves it.
    /// Observed so the keyboard's paste button also refreshes when one unsent copy replaces another.
    private var flaggedChangeCount: Int?
    /// A private pasteboard type, new for each write, that MiniBook's last write carries. The
    /// change count an app sees can move after its own write with nothing new on the clipboard:
    /// it catches up late with writes made in other processes before (seen in the iOS 27.0
    /// simulator, after the test runner's writes). While the stamp is there, the contents are
    /// still MiniBook's.
    @ObservationIgnored private var ownStamp: String?
    /// What the remote clipboard may hold of what MiniBook knows, ending with what was last sent.
    /// The rest is what it held before the latest sends: a send into a connection that is already
    /// lost looks like any other, so after a reconnect the remote clipboard may still hold that.
    @ObservationIgnored private var remoteMayHold: [[ClipboardItem]] = []
    /// Contents can be large, and few copies are made before a lost connection is noticed.
    private static let maximumRemembered = 5
    /// The session has reconnected, and the remote clipboard has not been delivered since.
    @ObservationIgnored private var awaitsFirstDeliveryAfterReconnect = false
    /// The last contents the remote computer delivered, as it delivered them; kept across
    /// reconnects, which deliver the remote clipboard again.
    @ObservationIgnored private var lastRemote: [ClipboardItem]?
    /// The last delivery, while it is being converted: the local change count when it arrived, and
    /// what it may echo. One the connection did not outlast stays here, so that the same contents
    /// delivered again after the reconnect are not taken for a repeat.
    @ObservationIgnored private var unfinishedDelivery: (changeCount: Int, known: [[ClipboardItem]])?
    /// What the local clipboard held at a change count, as MiniBook last wrote it there.
    @ObservationIgnored private var lastWritten: (items: [ClipboardItem], changeCount: Int)?
    @ObservationIgnored private var isActive = true
    /// Counts connections so that work started for an old one is dropped.
    @ObservationIgnored private var generation = 0
    /// Counts ended sessions. A capability that changes during one leaves it alone.
    @ObservationIgnored private var endedSessions = 0

    /// Makes what the remote computer delivered ready to write here; nothing if it echoes what is known.
    typealias Conversion = @Sendable (_ items: [ClipboardItem], _ known: [[ClipboardItem]]) async -> [ClipboardItem]

    init(
        mode: ClipboardMode, pasteboard: any LocalPasteboard, clock: any AppClock, pollInterval: Duration,
        convert: @escaping Conversion = ClipboardBridge.converted
    ) {
        self.mode = mode
        self.pasteboard = pasteboard
        self.clock = clock
        self.pollInterval = pollInterval
        self.convert = convert
        guard mode != .off else { return }
        // What is on the clipboard when the session opens is not news. Read now, well before the
        // connection is up, so a copy made just after connecting still counts as a change.
        Task { [weak self, pasteboard] in
            let count = await pasteboard.changeCount
            guard let self, self.acknowledgedChangeCount == nil else { return }
            self.acknowledgedChangeCount = count
        }
    }

    /// A session connected, with clipboard sharing or without, or that changed during it.
    /// `isEncrypted`: nothing on the way can read what is sent (the protocol encrypts, or a tunnel does).
    func connected(_ sync: (any ClipboardSync)?, isEncrypted: Bool) {
        stop()
        guard mode != .off, let sync else { return }
        self.sync = sync
        isAvailable = true
        sendsAutomatically = mode == .automatic && isEncrypted
        let token = generation
        tasks.append(Task { [weak self] in
            for await offer in sync.remoteOffers() {
                guard let self, self.generation == token else { return }
                await self.receive(offer, token: token)
                self.handledOffers += 1
            }
        })
        tasks.append(Task { [weak self, clock, pollInterval] in
            // Other apps change the clipboard without telling anyone; the change count is cheap to
            // read and never makes iOS ask for permission.
            while !Task.isCancelled {
                try? await clock.sleep(for: pollInterval)
                guard let self, self.generation == token, !Task.isCancelled else { return }
                await self.checkLocalPasteboard()
                self.finishedPolls += 1
            }
        })
    }

    /// The session ended. Nothing read during it is sent over the next one.
    func disconnected() {
        endedSessions += 1
        stop()
    }

    private func stop() {
        generation += 1
        for task in tasks { task.cancel() }
        tasks.removeAll()
        if sync != nil { awaitsFirstDeliveryAfterReconnect = true }
        sync = nil
        isAvailable = false
        sendsAutomatically = false
        clearFlag()
        isWriting = false
    }

    /// Whether the app is in the foreground. Nothing is read from the clipboard in the background.
    func setActive(_ active: Bool) {
        isActive = active
        if active { Task { await checkLocalPasteboard() } }
    }

    nonisolated static func converted(_ items: [ClipboardItem], known: [[ClipboardItem]]) -> [ClipboardItem] {
        if known.contains(where: { ClipboardConversion.isEcho(items, of: $0) }) { return [] }
        return ClipboardConversion.incoming(items)
    }

    private func receive(_ offer: RemoteClipboardOffer, token: Int) async {
        guard let items = try? await offer.load(), !items.isEmpty, generation == token else { return }
        let changeCount = await pasteboard.changeCount
        guard generation == token else { return }
        // A repeat of the remote clipboard is not news: either this device still holds it, or
        // what was copied here since is newer and must stay.
        let isRepeat = items == lastRemote
        lastRemote = items
        // What was sent from here comes back after a reconnect, or from a server that announces our
        // own write. Writing it could replace something copied here since.
        let lastSent = remoteMayHold.suffix(1)
        var known = awaitsFirstDeliveryAfterReconnect ? remoteMayHold : Array(lastSent)
        remoteMayHold = Array(lastSent)
        awaitsFirstDeliveryAfterReconnect = false
        let unfinished = unfinishedDelivery
        unfinishedDelivery = nil
        if isRepeat {
            // Never written here, so still news, unless something was copied here since.
            guard let unfinished, unfinished.changeCount == changeCount else { return }
            known = unfinished.known
        }
        unfinishedDelivery = (changeCount, known)
        let converted = await Task.detached(priority: .userInitiated) { [convert, known] in
            await convert(items, known)
        }.value
        let changeCountNow = await pasteboard.changeCount
        guard generation == token else { return }
        unfinishedDelivery = nil
        // The same goes for what was copied here, or sent from here, while a repeat was converted.
        if isRepeat, changeCountNow != changeCount || lastRemote == nil { return }
        guard !converted.isEmpty else { return }
        if let lastWritten, lastWritten.items == converted, changeCountNow == lastWritten.changeCount { return }
        isWriting = true
        writes += 1
        let stamp = "world.sree.minibook.write.\(UUID().uuidString)"
        var stamped = converted
        stamped[0].representations[stamp] = Data([1])
        // Kept off Universal Clipboard: it came from another computer, not from this person's devices.
        let count = await pasteboard.write(stamped, localOnly: true)
        isWriting = false
        ownStamp = stamp
        guard generation == token else { return }
        acknowledgedChangeCount = count
        lastWritten = (converted, count)
        remoteMayHold = []
        clearFlag()
    }

    /// Looks at the local change count; flags a change, and in automatic mode sends it.
    public func checkLocalPasteboard() async {
        guard let sync, isActive, !isWriting else { return }
        let token = generation, writesBefore = writes
        let count = await pasteboard.changeCount
        // Checked after each wait before this look reads the clipboard or raises the dot: the session
        // is the same, no write of remote contents has replaced what the look found, and neither a
        // paste nor another look has dealt with this copy or a later one. The count only rises.
        func isCurrent() -> Bool {
            generation == token && !isWriting && writes == writesBefore
                && (pastedChangeCount ?? .min) < count && (acknowledgedChangeCount ?? .min) <= count
        }
        guard isCurrent(), let acknowledged = acknowledgedChangeCount, count != acknowledged else { return }
        if let ownStamp, await pasteboard.contains(ownStamp) {
            if isCurrent() { acknowledgedChangeCount = count }
            return
        }
        guard isCurrent() else { return }
        guard sendsAutomatically else {
            flag(count)
            return
        }
        // Whatever happens next, this change has had its turn: a refused paste prompt must not come
        // back every second.
        acknowledgedChangeCount = count
        let isConcealed = await pasteboard.isConcealed
        guard isCurrent() else { return }
        if isConcealed {
            // Never sent by itself; the user can still paste it on purpose.
            flag(count)
            return
        }
        let items = await pasteboard.read()
        guard isCurrent(), !items.isEmpty else { return }
        do {
            try await sync.sendToRemote(items)
            sendCount += 1
            guard generation == token else { return }
            noteSent(items)
            clearFlag(upTo: count)
        } catch {
            guard isCurrent() else { return }
            flag(count)
        }
    }

    /// Puts items on the remote clipboard because the user pasted them. `changeCount` is the local
    /// clipboard's change count read together with the items; nil when they did not come from the
    /// clipboard, or it changed while they were read. That copy has then been sent, and the dot
    /// goes out unless it stands for a later one.
    func sendPasted(_ items: [ClipboardItem], changeCount: Int?) async throws {
        guard let sync else { throw CancellationError() }
        let token = generation
        try await sync.sendToRemote(items)
        sendCount += 1
        guard generation == token else { return }
        noteSent(items)
        guard let changeCount else { return }
        pastedChangeCount = max(pastedChangeCount ?? changeCount, changeCount)
        // Never back: a look that already acknowledged a later copy has dealt with it.
        if acknowledgedChangeCount.map({ changeCount > $0 }) ?? true { acknowledgedChangeCount = changeCount }
        clearFlag(upTo: changeCount)
    }

    private func flag(_ count: Int) {
        if count > (flaggedChangeCount ?? .min) { flaggedChangeCount = count }
    }

    /// Takes the dot down, unless it stands for a copy after `count`.
    private func clearFlag(upTo count: Int? = nil) {
        if let count, let flagged = flaggedChangeCount, flagged > count { return }
        flaggedChangeCount = nil
    }

    /// The remote clipboard now holds `items`: whatever it delivers next, even what it held
    /// before, is a change there.
    private func noteSent(_ items: [ClipboardItem]) {
        if let lastRemote { remoteMayHold.append(lastRemote) }
        remoteMayHold.removeAll { $0 == items }
        remoteMayHold = (remoteMayHold + [items]).suffix(Self.maximumRemembered)
        lastRemote = nil
    }

    /// Sends whatever the local clipboard holds. Reading it this way may make iOS ask first.
    func sendCurrentContents() async {
        guard sync != nil else { return }
        let session = endedSessions
        let before = await pasteboard.changeCount
        let items = await pasteboard.read()
        guard !items.isEmpty else { return }
        // The count only rises, so the same count on both sides of the read is the copy it read.
        let after = await pasteboard.changeCount
        guard endedSessions == session else { return }
        try? await sendPasted(items, changeCount: before == after ? before : nil)
    }
}

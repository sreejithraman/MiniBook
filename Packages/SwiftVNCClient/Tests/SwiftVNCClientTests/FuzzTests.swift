// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import SwiftVNCClient
import SwiftVNCClientTestSupport
import Synchronization
import Testing
import zlib

/// Well-formed server messages in every encoding LibVNCClient decodes, for a 64 × 48 desktop in the
/// 32-bit pixel format the client asks for.
private enum Messages {
    static func update(_ rectangles: [Data]) -> Data {
        Data([0, 0, UInt8(rectangles.count >> 8), UInt8(rectangles.count & 0xff)]) + rectangles.reduce(Data(), +)
    }

    static func header(_ x: Int, _ y: Int, _ w: Int, _ h: Int, encoding: Int32) -> Data {
        var data = Data()
        for value in [x, y, w, h] { data.append(contentsOf: [UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]) }
        let e = UInt32(bitPattern: encoding)
        data.append(contentsOf: [UInt8(e >> 24), UInt8(e >> 16 & 0xff), UInt8(e >> 8 & 0xff), UInt8(e & 0xff)])
        return data
    }

    static func u32(_ value: Int) -> Data { Data([UInt8(value >> 24 & 0xff), UInt8(value >> 16 & 0xff), UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]) }
    static func u16(_ value: Int) -> Data { Data([UInt8(value >> 8 & 0xff), UInt8(value & 0xff)]) }
    static func pixel(_ seed: Int) -> Data { Data([UInt8(truncatingIfNeeded: seed), UInt8(truncatingIfNeeded: seed * 3), UInt8(truncatingIfNeeded: seed * 7), 0]) }

    static func deflate(_ data: Data) -> Data {
        var output = [UInt8](repeating: 0, count: Int(compressBound(uLong(data.count))))
        var length = uLongf(output.count)
        let bytes = [UInt8](data)
        _ = compress2(&output, &length, bytes, uLong(bytes.count), 6)
        return Data(output.prefix(Int(length)))
    }

    /// Concatenates parts without one long `+` chain, which the type checker gives up on.
    static func join(_ parts: [Data]) -> Data {
        var data = Data()
        for part in parts { data.append(part) }
        return data
    }

    static let bell = Data([2])

    static func pixels(_ count: Int) -> Data { join((0..<count).map { pixel($0) }) }

    static func counted(_ body: Data) -> Data { join([u32(body.count), body]) }

    static let all: [Data] = {
        var messages: [Data] = []
        messages.append(update([join([header(0, 0, 8, 4, encoding: 0), pixels(32)])]))
        messages.append(update([join([header(10, 10, 8, 8, encoding: 1), u16(0), u16(0)])]))
        messages.append(update([join([
            header(0, 0, 16, 16, encoding: 2), u32(2), pixel(1),
            pixel(2), u16(1), u16(1), u16(4), u16(4),
            pixel(3), u16(5), u16(5), u16(3), u16(3),
        ])]))
        messages.append(update([join([header(0, 0, 16, 16, encoding: 4), u32(1), pixel(1), pixel(9), Data([2, 2, 5, 5])])]))
        messages.append(update([join([
            header(0, 0, 32, 16, encoding: 5),
            Data([1]), pixels(256),
            Data([2]), pixel(4), Data([8, 2, 0x11, 0x33, 0x22, 0x44]),
        ])]))
        messages.append(update([join([header(0, 0, 16, 8, encoding: 6), counted(deflate(pixels(128)))])]))
        // ZRLE: one solid tile (subencoding 1 and a three-byte pixel), then a raw one.
        var tiles = Data([1, 10, 20, 30, 0])
        tiles.append(Data((0..<(64 * 48 * 3)).map { UInt8(truncatingIfNeeded: $0) }))
        messages.append(update([join([header(0, 0, 64, 48, encoding: 16), counted(deflate(tiles))])]))
        messages.append(update([join([header(0, 0, 8, 8, encoding: 9), counted(Data(repeating: 0x11, count: 12))])]))
        messages.append(update([join([header(2, 3, 8, 8, encoding: -239), pixels(64), Data(repeating: 0xf0, count: 8)])]))
        messages.append(update([join([header(1, 1, 8, 8, encoding: -240), Data([255, 255, 255, 0, 0, 0]), Data(repeating: 0xaa, count: 8), Data(repeating: 0x55, count: 8)])]))
        messages.append(update([header(0, 0, 80, 60, encoding: -223)]))
        messages.append(update([join([header(0, 0, 70, 50, encoding: -308), Data([1, 0, 0, 0]), u32(1), u16(0), u16(0), u16(70), u16(50), u32(0)])]))
        messages.append(update([header(5, 5, 0, 0, encoding: -232), header(0, 0, 0, 0, encoding: -224)]))
        messages.append(join([Data([3, 0, 0, 0]), counted(Data("hello".utf8))]))
        // Extended clipboard: a negative length, then flags and what they carry: Provide (text,
        // deflated), Caps (text, with its size), Notify, Request and Peek.
        func extendedClipboard(_ payload: Data) -> Data {
            join([Data([3, 0, 0, 0]), u32(Int(UInt32(bitPattern: -Int32(payload.count)))), payload])
        }
        messages.append(extendedClipboard(join([Data([0x10, 0, 0, 1]), deflate(join([u32(6), Data("hello\0".utf8)]))])))
        messages.append(extendedClipboard(join([Data([0x1f, 0, 0, 1]), u32(1 << 20)])))
        messages.append(extendedClipboard(Data([0x08, 0, 0, 1])))
        messages.append(extendedClipboard(Data([0x02, 0, 0, 1])))
        messages.append(extendedClipboard(Data([0x04, 0, 0, 0])))
        // Tight: a solid fill, then a JPEG rectangle.
        messages.append(update([join([header(0, 0, 8, 8, encoding: 7), Data([0x80, 10, 20, 30])])]))
        if let jpeg = VNCClientTests.jpeg(width: 16, height: 8, red: 9, green: 99, blue: 199) {
            messages.append(update([join([header(4, 4, 16, 8, encoding: 7), Data([0x90, UInt8(jpeg.count & 0x7f | 0x80), UInt8(jpeg.count >> 7)]), jpeg])]))
        }
        messages.append(bell)
        messages.append(join([Data([1, 0]), u16(0), u16(2), Data(repeating: 0x80, count: 12)]))
        return messages
    }()
}

private func damage(_ data: Data, _ generator: inout some RandomNumberGenerator) -> Data {
    var bytes = [UInt8](data)
    for _ in 0..<Int.random(in: 1...8, using: &generator) {
        guard !bytes.isEmpty else { break }
        let index = Int.random(in: 0..<bytes.count, using: &generator)
        switch Int.random(in: 0..<5, using: &generator) {
        case 0: bytes[index] = UInt8.random(in: .min ... .max, using: &generator)
        case 1: bytes.remove(at: index)
        case 2: bytes.insert(UInt8.random(in: .min ... .max, using: &generator), at: index)
        case 3: bytes.removeSubrange(index...)
        default: for offset in index..<min(bytes.count, index + Int.random(in: 1...4, using: &generator)) { bytes[offset] = 0xff }
        }
    }
    return Data(bytes)
}

/// SplitMix64, so a failing case can be found again.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58_476d_1ce4_e5b9
        z = (z ^ (z >> 27)) &* 0x94d0_49bb_1331_11eb
        return z ^ (z >> 31)
    }
}

/// How long a client may take to end after the server hangs up.
private let endLimit = Duration.seconds(30)
/// How long a client that misses `endLimit` is watched, to tell a late end from none.
private let lateWatch = Duration.seconds(30)

/// What is wrong with a client's end, timed by its disconnect callback, or nil if it was in time.
private func missedEnd(hungUp: ContinuousClock.Instant, ended: ContinuousClock.Instant?) -> String? {
    guard let ended else { return "had not ended" }
    return ended - hungUp > endLimit ? "ended \(ended - hungUp) after the server hung up" : nil
}

/// Ends a test at its first stuck client, so its remaining runs do not each wait as long.
private struct ClientStuck: Error, CustomStringConvertible {
    let description: String
}

/// The result of `operation`, or `ClientStuck` once `limit` has passed. It does not wait for
/// `operation` to end: a client stuck in C ignores cancellation, and the test must still end. Once
/// the time is up the outcome is settled, so an operation that ends while the stacks are being
/// sampled neither passes nor cuts the sample short.
private func within<T: Sendable>(
    _ limit: Duration, _ what: String, _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let settled = Mutex(false)
    @Sendable func settle() -> Bool { settled.withLock { let first = !$0; $0 = true; return first } }
    return try await withCheckedThrowingContinuation { continuation in
        let timer = Task {
            try await Task.sleep(for: limit)
            guard settle() else { return }
            await printThreadStacks()
            continuation.resume(throwing: ClientStuck(description: "\(what) took longer than \(limit)"))
        }
        Task {
            let result: Result<T, any Error>
            do {
                result = .success(try await operation())
            } catch {
                result = .failure(error)
            }
            guard settle() else { return }
            timer.cancel()
            continuation.resume(with: result)
        }
    }
}

/// The call graphs, from a `sample` report, of the threads that involve the VNC client, its bridge
/// or this test, with the home directory written as `~`, in at most `limit` lines. The rest of the
/// report describes the machine and every loaded image, which a log does not need.
private func relevantStacks(in report: String, home: String = NSHomeDirectory(), limit: Int = 400) -> String {
    let lines = report.split(separator: "\n", omittingEmptySubsequences: false)
    guard let start = lines.firstIndex(where: { $0.hasPrefix("Call graph:") }) else { return "" }
    var threads: [[Substring]] = []
    for line in lines[(start + 1)...] {
        if line.trimmingCharacters(in: .whitespaces).isEmpty || line.hasPrefix("Total number") { break }
        if line.firstMatch(of: #/^ {4}\d+ Thread_/#) != nil {
            threads.append([line])
        } else if !threads.isEmpty {
            threads[threads.count - 1].append(line)
        }
    }
    let markers = ["SwiftVNCClient", "minibook_vnc", "VNCClient", "ScriptedServer", "PipeBuffer", "VNCFuzzTests"]
    var kept = threads.filter { thread in thread.contains { line in markers.contains { line.contains($0) } } }.flatMap { $0 }
    if kept.count > limit {
        let dropped = kept.count - limit
        kept = Array(kept.prefix(limit)) + ["… \(dropped) more lines"]
    }
    var text = kept.joined(separator: "\n")
    if home.count > 1 { text = text.replacingOccurrences(of: home, with: "~") }
    return text.replacingOccurrences(of: #"/Users/[^/\s]+"#, with: "~", options: .regularExpression)
}

private let stacksPrinted = Mutex(false)

/// Prints the stacks of the test process's VNC threads, once per process, to show where a stuck
/// client is stuck. Best effort: bounded, and nothing in it fails the test. On GitHub's Macs
/// `sample` takes about 30 s, most of it symbolicating.
private func printThreadStacks() async {
    guard stacksPrinted.withLock({ let first = !$0; $0 = true; return first }) else { return }
    #if os(macOS)
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("VNCFuzzTests-\(UUID().uuidString).txt")
    defer { try? FileManager.default.removeItem(at: file) }
    let sample = Process()
    sample.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
    sample.arguments = [String(getpid()), "1", "-mayDie", "-file", file.path]
    sample.standardOutput = FileHandle.nullDevice
    sample.standardError = FileHandle.nullDevice
    do { try sample.run() } catch {
        print("VNCFuzzTests could not sample its threads: \(error)")
        return
    }
    let deadline = ContinuousClock.now + .seconds(60)
    while sample.isRunning, ContinuousClock.now < deadline, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    guard !sample.isRunning else {
        sample.terminate()
        print("VNCFuzzTests gave up sampling its threads")
        return
    }
    guard let stacks = try? String(contentsOf: file, encoding: .utf8) else {
        print("VNCFuzzTests found no thread sample (sample exited with \(sample.terminationStatus))")
        return
    }
    let relevant = relevantStacks(in: stacks)
    print("VNCFuzzTests thread stacks of the client, its bridge and this test:\n\(relevant.isEmpty ? "none found" : relevant)")
    #endif
}

/// LibVNCClient is C, parsing whatever a server sends. Run under AddressSanitizer
/// (`swift test --sanitize=address --filter VNCFuzzTests`) to turn a quiet overrun into a failure.
/// Each connection has its own pipe and server, and the batches mostly wait on them, so they run in
/// parallel. A test that runs past its time limit is cancelled and fails, rather than holding up the
/// whole run: a stuck client takes a few minutes at most to report.
@Suite(.timeLimit(.minutes(10))) struct VNCFuzzTests {
    /// One connection: the handshake, the first picture, then `payload` as the server's next
    /// messages, then a hang-up. The client must end, and end without crashing. With `lowColour`
    /// the client asks for 256 colours from the first picture on, so the payload is decoded, and
    /// converted, as 8-bit pixels. Returns how many bells the client reported before it ended.
    /// Throws `ClientStuck` if the client takes 30 s to connect, shows no first picture within 30 s,
    /// misses `endLimit`, or ends without its bridge closing the transport.
    @discardableResult
    private func run(_ payload: Data, lowColour: Bool = false) async throws -> Int {
        let (clientEnd, serverEnd) = PipeEnd.pair()
        let server = ScriptedServer(end: serverEnd)
        let served = Mutex(false)
        let serving = Task {
            try? await server.run()
            served.withLock { $0 = true }
        }
        // Both callbacks come from the client's thread, so no bell is counted after its end.
        let observed = Mutex<(bells: Int, ended: ContinuousClock.Instant?)>((0, nil))
        let updated = Mutex(false)
        var handlers = VNCHandlers()
        handlers.updated = { _, _ in updated.withLock { $0 = true } }
        handlers.bell = { observed.withLock { $0.bells += 1 } }
        handlers.disconnected = { _ in observed.withLock { $0.ended = .now } }
        var configuration = VNCConfiguration()
        if lowColour { configuration.initialBitsPerSecond = 1_000 }
        let client = VNCClient(transport: clientEnd, configuration: configuration, handlers: handlers)
        // Every way out closes the connection. A server left reading the pipe ignores
        // cancellation, and the client's thread waits on it, so both would outlive the test.
        func hangUpAndDisconnect() async {
            await server.hangUp()
            client.disconnect()
            serving.cancel()
        }
        do {
            _ = try await within(.seconds(30), "connecting") { try await client.connect() }
            let start = ContinuousClock.now
            while !updated.withLock({ $0 }), ContinuousClock.now - start < .seconds(30) { try await Task.sleep(for: .milliseconds(2)) }
            guard updated.withLock({ $0 }) else {
                await printThreadStacks()
                throw ClientStuck(description: "the client showed no first picture within 30 s of connecting")
            }
            // A request beside the client's own keeps the colour depth fixed for the rest of the session.
            client.requestFullUpdate()
            // Written straight into the pipe, which hands the client every byte before the hang-up.
            try await serverEnd.write(payload)
            await server.hangUp()
            let hungUp = ContinuousClock.now
            func waitForTheEnd(within limit: Duration) async throws {
                while observed.withLock({ $0.ended }) == nil, ContinuousClock.now - hungUp < limit { try await Task.sleep(for: .milliseconds(5)) }
            }
            try await waitForTheEnd(within: endLimit)
            let ended = observed.withLock { $0.ended }
            if missedEnd(hungUp: hungUp, ended: ended) != nil {
                // Only the first such run in a test watches longer: the error ends the test.
                if ended == nil { await printThreadStacks() }
                try await waitForTheEnd(within: lateWatch)
                let missed = missedEnd(hungUp: hungUp, ended: observed.withLock { $0.ended }) ?? "ended in time"
                let serverState = served.withLock { $0 } ? "had finished" : "had not finished"
                throw ClientStuck(description: """
                    the client did not end within \(endLimit) of the hang-up: it \(missed), watched for \
                    \(ContinuousClock.now - hungUp). The server task \(serverState). \
                    Payload: \(payload.map { String(format: "%02x", $0) }.joined())
                    """)
            }
            // The library's end closing ends the bridge, which closes the transport: a connection to
            // the server left open would outlive the session.
            if let ended {
                while !clientEnd.isClosed, ContinuousClock.now - ended < endLimit { try await Task.sleep(for: .milliseconds(5)) }
                guard clientEnd.isClosed else {
                    await printThreadStacks()
                    throw ClientStuck(description: "the client ended, but its bridge had not closed the transport \(endLimit) later")
                }
            }
        } catch {
            await hangUpAndDisconnect()
            throw error
        }
        await hangUpAndDisconnect()
        return observed.withLock { $0.bells }
    }

    /// The end is timed from the disconnect callback, not from when the test next looks.
    @Test func theEndIsTimedFromTheDisconnectCallback() {
        let hungUp = ContinuousClock.now
        #expect(missedEnd(hungUp: hungUp, ended: hungUp + endLimit - .milliseconds(1)) == nil)
        #expect(missedEnd(hungUp: hungUp, ended: hungUp + endLimit + .milliseconds(1))?.hasPrefix("ended 30.0") == true)
        #expect(missedEnd(hungUp: hungUp, ended: nil)?.hasPrefix("had not ended") == true)
    }

    /// A thread sample keeps the client's threads, without the machine's details or home directory.
    @Test func threadStacksKeepOnlyTheClientsThreadsAndNoHomeDirectory() {
        let report = """
            Process:         swiftpm-testing-helper [123]
            Path:            /Users/someone/Library/Developer/helper
            Date/Time:       2026-01-01 00:00:00 +0000

            Call graph:
                10 Thread_1   DispatchQueue_1: com.apple.main-thread  (serial)
                + 10 start  (in dyld) + 1  [0x1]
                10 Thread_2: world.sree.minibook.SwiftVNCClient
                + 10 VNCClient.run(librarySocket:wakeReader:connected:)  (in Tests) + 1  [0x2]  /Users/someone/src/VNCClient.swift:472
                +   10 read  (in libsystem_kernel.dylib) + 8  [0x3]

            Total number in stack (recursive counted multiple, when >=5):

            Binary Images:
                   0x1 -        0x2 +minibook.SwiftVNCClientTests (0) <ABC> /Users/someone/SwiftVNCClientTests
            """
        let stacks = relevantStacks(in: report, home: "/Users/someone")
        #expect(stacks.hasPrefix("    10 Thread_2: world.sree.minibook.SwiftVNCClient"))
        #expect(stacks.contains("read  (in libsystem_kernel.dylib)"))
        #expect(stacks.contains("~/src/VNCClient.swift:472"))
        for leak in ["someone", "main-thread", "Binary Images", "Path:", "Date/Time"] {
            #expect(!stacks.contains(leak), "\(leak) is in the output")
        }
        #expect(relevantStacks(in: report, home: "/elsewhere").contains("~/src/VNCClient.swift"))
        let long = "Call graph:\n    1 Thread_9: world.sree.minibook.SwiftVNCClient\n" + String(repeating: "    + 1 frame\n", count: 1_000)
        let capped = relevantStacks(in: long, limit: 50).split(separator: "\n")
        #expect(capped.count == 51)
        #expect(capped.last == "… 951 more lines")
    }

    /// The payload must reach the client before the hang-up ends it, or every fuzz case passes
    /// without testing anything. A bell is a message the client reports.
    @Test func thePayloadReachesTheClient() async throws {
        let bells = try await run(Messages.bell)
        #expect(bells == 1)
    }

    @Test func wellFormedMessagesAreAllHandled() async throws {
        for message in Messages.all { try await run(message) }
        try await run(Messages.all.reduce(Data(), +))
    }

    @Test(arguments: 0..<6)
    func damagedMessagesNeverCrashTheClient(batch: Int) async throws {
        var generator = Seeded(state: UInt64(1000 + batch))
        for _ in 0..<60 {
            var payload = Data()
            for _ in 0..<Int.random(in: 1...4, using: &generator) {
                payload.append(damage(Messages.all.randomElement(using: &generator)!, &generator))
            }
            try await run(payload)
        }
    }

    @Test(arguments: 0..<2)
    func damagedMessagesNeverCrashTheClientIn256Colours(batch: Int) async throws {
        var generator = Seeded(state: UInt64(2000 + batch))
        try await run(Messages.all.reduce(Data(), +), lowColour: true)
        for _ in 0..<60 {
            var payload = Data()
            for _ in 0..<Int.random(in: 1...4, using: &generator) {
                payload.append(damage(Messages.all.randomElement(using: &generator)!, &generator))
            }
            try await run(payload, lowColour: true)
        }
    }

    @Test func randomBytesNeverCrashTheClient() async throws {
        var generator = Seeded(state: 77)
        for _ in 0..<100 {
            try await run(Data((0..<Int.random(in: 1...300, using: &generator)).map { _ in UInt8.random(in: 0...255, using: &generator) }))
        }
    }
}

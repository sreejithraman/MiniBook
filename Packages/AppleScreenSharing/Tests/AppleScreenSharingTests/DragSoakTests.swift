// DIAGNOSTIC, temporary (to be dropped): repeats the drag-in test while the rest of the suite runs.
import Foundation
import Testing

private let soakSeconds = ProcessInfo.processInfo.environment["MINIBOOK_SOAK_SECONDS"].flatMap(Double.init)

private func soakLoop(until end: ContinuousClock.Instant) async -> Int {
    var runs = 0
    while ContinuousClock.now < end {
        try? await ScriptedFileDragTests().aDragInIsAnnouncedBetweenAMoveAndAPressAndDroppedByTheRelease()
        runs += 1
    }
    return runs
}

@Suite struct DragSoakTests {
    @Test(.enabled(if: soakSeconds != nil)) func soakTheDragIn() async {
        let end = ContinuousClock.now + .seconds(soakSeconds ?? 0)
        let loops = (0..<4).map { _ in Task { await soakLoop(until: end) } }
        var runs = 0
        for loop in loops { runs += await loop.value }
        print("SOAKCOUNT dragIn=\(runs)")
    }
}

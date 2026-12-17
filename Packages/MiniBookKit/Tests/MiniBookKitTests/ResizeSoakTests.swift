// DIAGNOSTIC, temporary (to be dropped): repeats the resize tests while the rest of the suite runs.
import Foundation
import Testing

private let soakSeconds = ProcessInfo.processInfo.environment["MINIBOOK_SOAK_SECONDS"].flatMap(Double.init)

@MainActor
private func soakLoop(until end: ContinuousClock.Instant) async -> Int {
    var runs = 0
    let suite = SessionResilienceTests()
    while ContinuousClock.now < end {
        try? await suite.turnsMadeWhileAResizeIsOnItsWayCostOneMoreResize()
        try? await suite.turningBackWhileAResizeIsOnItsWayAsksForTheFirstSizeAgain()
        try? await suite.turningAwayAndBackWhileTheNextResizeIsOnItsWayCostsNothing()
        runs += 1
    }
    return runs
}

@MainActor
@Suite struct ResizeSoakTests {
    @Test(.enabled(if: soakSeconds != nil)) func soakTheResizeTests() async {
        let end = ContinuousClock.now + .seconds(soakSeconds ?? 0)
        let loops = (0..<3).map { _ in Task { @MainActor in await soakLoop(until: end) } }
        var runs = 0
        for loop in loops { runs += await loop.value }
        print("SOAKCOUNT resizeRounds=\(runs)")
    }
}

// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import Foundation
import MiniBookDirectory
import Testing
@testable import MiniBookIntents

/// The query Siri, Shortcuts, widgets and controls find saved computers with.
@Suite struct ComputerQueryTests {
    /// More than a system picker shows at once, the last of them used last.
    private static let computers = (1...15).map { number in
        ComputerSummary(
            id: UUID(), name: "Computer \(number)", kind: number == 15 ? .omarchy : .macMini,
            lastConnected: number > 13 ? Date(timeIntervalSince1970: Double(number)) : nil
        )
    }

    private func query(_ computers: [ComputerSummary] = Self.computers) -> ComputerQuery {
        ComputerQuery(computers: ComputerIntentServices(
            directory: { ComputerDirectory(computers) }, connect: { _ in }, disconnect: { _ in nil }
        ))
    }

    @Test func findsComputersByIdentifierAsTheyAreNow() async throws {
        var changed = Self.computers
        changed[2].name = "Desk"
        changed.removeLast()
        let found = try await query(changed).entities(for: [Self.computers[14].id, Self.computers[2].id, Self.computers[0].id])
        #expect(found.map(\.id) == [Self.computers[2].id, Self.computers[0].id], "one deleted since is left out")
        #expect(found.map(\.name) == ["Desk", "Computer 1"])
        #expect(found.map(\.kind) == [.macMini, .macMini])
    }

    @Test func searchesByName() async throws {
        #expect(try await query().entities(matching: "computer 14").map(\.id) == [Self.computers[13].id])
        #expect(try await query().entities(matching: "printer").isEmpty)
    }

    @Test func suggestsEveryComputerMostRecentFirst() async throws {
        let suggested = try await query().suggestedEntities()
        #expect(suggested.map(\.name) == ["Computer 15", "Computer 14"] + (1...13).map { "Computer \($0)" }, "Siri knows only the names suggested")
        #expect(suggested.first?.kind == .omarchy)
    }

    /// Omarchy's is not a system symbol. A Mac of unknown model must not look like an unknown computer.
    @Test func everyKindHasAPictureOfItsOwn() {
        let kinds: [ComputerKind?] = [nil] + ComputerKind.allCases.filter { $0 != .omarchy }
        #expect(Set(kinds.map(\.symbolName)).count == kinds.count)
    }
}

// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import Testing
@testable import TailRemoteBackend

@Suite struct TailRemoteInputTests {
    @Test func dragAndRelease() {
        var input = TailRemoteInput()
        let size = PixelSize(width: 100, height: 100)
        let pointer = PointerEvent(display: DisplayID(1), position: PixelPoint(x: 50, y: 100), buttons: .primary, layoutGeneration: 1)
        #expect(input.packets(.pointer(pointer), size: size) == [Data([2, 0, 0, 0, 128, 255, 255, 1, 0, 0, 0])])
        #expect(input.packets(.releaseAll, size: size) == [Data([3, 0, 0, 0, 128, 255, 255, 2, 0, 0, 0])])
        #expect(input.packets(.releaseAll, size: size).isEmpty)
    }

    @Test func superShortcutAndUnicode() {
        var input = TailRemoteInput()
        let key = KeyEvent(key: .a, modifiers: .leftCommand, phase: .down)
        #expect(input.packets(.key(key), size: .zero) == [Data([5, 8, 0, 4]) + Data("KeyA".utf8)])
        #expect(input.packets(.releaseAll, size: .zero) == [Data([6, 0, 0, 4]) + Data("KeyA".utf8)])
        #expect(input.packets(.text("é"), size: .zero) == [Data([7, 2, 0, 195, 169])])
    }
}

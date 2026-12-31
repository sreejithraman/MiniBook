// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore

/// TailRemote 2.5 binary frames on the ordered input channel. Pointer coordinates
/// are fractions of the video, independent of the host's Wayland scale.
struct TailRemoteInput {
    private var sequence: UInt32 = 0
    private var buttons: PointerButtons = []
    private var position = PixelPoint.zero
    private var keys: [KeyCode] = []
    private var modifiers: KeyModifiers = []

    mutating func packets(_ event: InputEvent, size: PixelSize) -> [Data] {
        switch event {
        case .key(let key):
            guard let code = key.key, let name = Self.name(code) else {
                return key.phase == .down ? text(key.characters ?? "") : []
            }
            modifiers = key.modifiers
            if key.phase == .down {
                if !keys.contains(code) { keys.append(code) }
                if let flag = code.modifier { modifiers.insert(flag) }
            } else {
                keys.removeAll { $0 == code }
                if let flag = code.modifier { modifiers.remove(flag) }
            }
            return [Self.key(name, down: key.phase == .down, flags: key.modifiers.flags, repeated: key.isRepeat)]
        case .text(let string):
            return text(string)
        case .pointer(let event):
            position = event.position
            return pointer(event.buttons, size: size)
        case .scroll(let event):
            var data = Data([4, event.modifiers.flags, event.isPrecise ? 3 : 2])
            data.appendPosition(event.position, size: size)
            data.littleEndian(Float(-event.deltaX).bitPattern)
            data.littleEndian(Float(-event.deltaY).bitPattern)
            return [data]
        case .releaseAll:
            modifiers = []
            var packets = keys.reversed().compactMap(Self.name).map { Self.key($0, down: false, flags: 0, repeated: false) }
            keys.removeAll()
            if !buttons.isEmpty { packets += pointer([], size: size) }
            return packets
        case .touch, .gesture:
            return []
        }
    }

    private func text(_ string: String) -> [Data] {
        guard !string.isEmpty else { return [] }
        var result: [Data] = []
        var bytes = Data()
        func flush() {
            var packet = Data([7])
            packet.littleEndian(UInt16(bytes.count))
            result.append(packet + bytes)
            bytes.removeAll(keepingCapacity: true)
        }
        for scalar in string.unicodeScalars {
            if bytes.count + scalar.utf8.count > 4096 { flush() }
            bytes.append(contentsOf: scalar.utf8)
        }
        flush()
        return result
    }

    private mutating func pointer(_ next: PointerButtons, size: PixelSize) -> [Data] {
        var packets: [Data] = []
        func emit(_ prefix: [UInt8]) {
            sequence = sequence == .max ? 1 : sequence + 1
            var data = Data(prefix)
            data.appendPosition(position, size: size)
            data.littleEndian(sequence)
            packets.append(data)
        }
        let order: [PointerButtons] = [.primary, .middle, .secondary, .back, .forward]
        for (index, button) in order.enumerated() where buttons.contains(button) != next.contains(button) {
            emit([next.contains(button) ? 2 : 3, modifiers.flags, UInt8(index)])
        }
        if packets.isEmpty { emit([1, modifiers.flags]) }
        buttons = next
        return packets
    }

    private static func key(_ name: String, down: Bool, flags: UInt8, repeated: Bool) -> Data {
        Data([down ? 5 : 6, flags, repeated ? 1 : 0, UInt8(name.utf8.count)]) + Data(name.utf8)
    }

    // USB HID usage to KeyboardEvent.code.
    private static func name(_ key: KeyCode) -> String? {
        let n = Int(key.rawValue)
        switch n {
        case 4...29: return "Key" + String(UnicodeScalar(65 + n - 4)!)
        case 30...39: return "Digit\((n - 29) % 10)"
        case 40...57:
            return ["Enter", "Escape", "Backspace", "Tab", "Space", "Minus", "Equal", "BracketLeft", "BracketRight",
                    "Backslash", "IntlHash", "Semicolon", "Quote", "Backquote", "Comma", "Period", "Slash", "CapsLock"][n - 40]
        case 58...69: return "F\(n - 57)"
        case 70...82:
            return ["PrintScreen", "ScrollLock", "Pause", "Insert", "Home", "PageUp", "Delete", "End", "PageDown",
                    "ArrowRight", "ArrowLeft", "ArrowDown", "ArrowUp"][n - 70]
        case 83...88: return ["NumLock", "NumpadDivide", "NumpadMultiply", "NumpadSubtract", "NumpadAdd", "NumpadEnter"][n - 83]
        case 89...98: return "Numpad\((n - 88) % 10)"
        case 99: return "NumpadDecimal"
        case 100: return "IntlBackslash"
        case 101: return "ContextMenu"
        case 104...115: return "F\(n - 91)"
        case 224...231: return ["Control", "Shift", "Alt", "Meta"][n % 4] + (n < 228 ? "Left" : "Right")
        default: return nil
        }
    }
}

private extension KeyModifiers {
    var flags: UInt8 {
        var flags: UInt8 = 0
        if hasShift { flags |= 1 }
        if hasControl { flags |= 2 }
        if hasOption { flags |= 4 }
        if hasCommand { flags |= 8 }
        if contains(.capsLock) { flags |= 16 }
        return flags
    }
}

private extension Data {
    mutating func littleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func appendPosition(_ point: PixelPoint, size: PixelSize) {
        func normalized(_ value: Double, _ extent: Int) -> UInt16 {
            guard extent > 0, value.isFinite else { return 0 }
            return UInt16((Swift.min(1, Swift.max(0, value / Double(extent))) * 65535).rounded())
        }
        littleEndian(normalized(point.x, size.width))
        littleEndian(normalized(point.y, size.height))
    }
}

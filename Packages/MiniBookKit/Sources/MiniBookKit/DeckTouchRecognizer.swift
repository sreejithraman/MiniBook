// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopCore
import RemoteDesktopInteraction

/// Decides, for every finger on the input deck while the Mac keyboard is up, whether it is typing
/// or using the trackpad, and when the trackpad has grown over the keys.
///
/// A finger that starts beside the keys (``DeckLayout/trackpadRegions``) is the trackpad's. A finger
/// that starts on a key sends nothing until its intent is plain, as the system keyboard sends a
/// letter only when it lifts:
///
/// - Lifted before anything else happened, it was a tap: the key goes down and up.
/// - Held still for ``holdDelay``, it is holding the key, which goes down then and stays down until
///   it lifts. It is a key from then on, whatever it does.
/// - Slid further than a key is wide within ``holdDelay``, or moving at the same time as another
///   finger on the keys, it was never typing: typing does not slide, and fingers that type do not
///   move together. The trackpad grows over the keys and takes it, and every finger that lands until
///   the last one lifts. A key already held stays held, so holding Space while dragging works.
/// - Moved, but neither of those: it is not holding the key, and a tap does not last that long. It
///   becomes the trackpad's once it has slid ``minimumSlide``; lifted before then, it sends nothing.
///
/// Keys go down in the order they were touched: a key is sent only after every key touched before
/// it, which keeps fast, overlapping typing in order and a held modifier ahead of its letter.
///
/// A modifier, fn included, is tapped or held by the same rules, and a tap latches it. It is also
/// held as soon as a finger that landed after it types a key or uses the trackpad, or if it lifts with
/// such a key still to be sent. Held, it applies to every key touched and trackpad tap begun before it
/// lifts, whichever finger lifts first: its key-up waits for those to be sent, or for the next key. It
/// may drift while its chord is typed, and never counts as moving with another finger. Fingers that only
/// hold modifiers do not keep the trackpad over the keys.
///
/// The keys of the bar above the system keyboard follow the same rules (``press(_:finger:at:)``). They
/// have no place on the deck and their fingers do not slide: the bar's own scrolling cancels them, for
/// which it has ``scrollDelay`` more before a key is held. What
/// comes from elsewhere, such as the system keyboard's letters, is a key touched and sent at once
/// (``makeWayForOtherInput(at:)``).
///
/// Points are in the coordinates of the deck's surface, as ``DeckLayout`` gives them; times are the
/// touches' timestamps.
struct DeckTouchRecognizer: Sendable, Hashable {
    /// The parts of the surface that are trackpad while the keys are up.
    var regions: [ViewRect] = []
    /// Where the keys are, gaps between them included.
    var keys = ViewRect.zero
    var keyFrames: [DeckLayout.KeyFrame] = []
    /// The width of a key one unit wide, in points.
    var keyUnit = 0.0
    /// The deck shows the Mac keyboard. Otherwise it shows the trackpad alone, and all of it is
    /// trackpad; so it is until the deck has said otherwise.
    var showsKeys = false
    /// The keys can be used. While they cannot, touches on them are left to the keys, which are
    /// drawn disabled. So are those on a map of workspaces in the keys' place, which reads its own.
    var acceptsKeys = true
    /// How far the trackpad has grown over the keys, from 0 (not at all) to 1 (it has them).
    private(set) var growth = 0.0
    /// As the session has it.
    var keysReturn = 0.0
    /// Drawn as a modifier, and pressed as any other key: nothing is held with it.
    var menuKey: KeyCode?
    /// The keys under a finger, to be drawn pressed: held, or waiting to see what the finger does.
    private(set) var pressedKeys: Set<String> = []

    enum Effect: Sendable, Hashable {
        /// Touches for the trackpad's interpreter.
        case trackpad([TouchSample])
        case keyDown(MacKeyboardLayout.Key)
        case keyUp(MacKeyboardLayout.Key)
        /// A modifier key was tapped, which latches it. One that is held goes down and up as any key.
        case modifierTapped(MacKeyboardLayout.Key)
    }

    private enum Role: Sendable, Hashable {
        case trackpad
        /// On a key, or between keys (`nil`), and not yet known to be typing.
        case pending(MacKeyboardLayout.Key?)
        /// On a key that it can't press.
        case ignored
        case held(MacKeyboardLayout.Key)
    }

    private struct Finger: Sendable, Hashable {
        var role: Role
        var start: ViewPoint
        var last: ViewPoint
        var startTime: Double
        /// When it was put down, among the fingers that are down: keys go down in this order.
        var order: Int
        /// Has gone further than a tap may.
        var hasTravelled = false
        /// On a modifier that can be held and not tapped.
        var isEarly = false

        var isPendingModifier: Bool {
            if case .pending(let key?) = role { DeckTouchRecognizer.isModifier(key) } else { false }
        }

        var isPendingKey: Bool {
            if case .pending(let key?) = role { !DeckTouchRecognizer.isModifier(key) } else { false }
        }

        var isHeldModifier: Bool {
            if case .held(let key) = role { DeckTouchRecognizer.isModifier(key) } else { false }
        }

        var holdTime: Double { startTime + DeckTouchRecognizer.holdDelay }

        /// On a key that can still be sent: a finger that has moved can only have tapped it.
        func mayType(at time: Double) -> Bool {
            isPendingKey && (!hasTravelled || time < holdTime)
        }

        /// When a finger on the trackpad stops being a tap.
        var clickTime: Double { startTime + DeckTouchRecognizer.clickDelay }

        /// On the trackpad, and can still be a tap.
        func mayClick(at time: Double) -> Bool {
            role == .trackpad && !hasTravelled && time < clickTime
        }
    }

    /// A held modifier whose finger has lifted. It goes up once what was touched under it is sent.
    private struct LiftedModifier: Sendable, Hashable {
        var key: MacKeyboardLayout.Key
        /// The fingers that landed while its own was down, by ``Finger/order``.
        var span: Range<Int>
    }

    private var fingers: [Int: Finger] = [:]
    private var liftedModifiers: [LiftedModifier] = []
    /// When a finger that a lifted modifier waits for can no longer send its key or click.
    private var modifierDeadline: Double?
    private var nextOrder = 0
    private var hasGrown = false
    /// The trackpad had grown when the deck's view last claimed a touch. UIKit asks before it
    /// delivers, and the last finger of a grown trackpad can lift in between: the touch it claimed
    /// is still the trackpad's.
    private var claimedWhileGrown = false

    /// How long a finger stays still on a key before the key is held, in seconds: longer than a
    /// typing tap lasts. The key then starts repeating ``KeyboardState/repeatDelay`` later.
    static let holdDelay = 0.3
    /// How much longer than ``holdDelay`` a finger on the bar stays still: it may be about to scroll the bar.
    static let scrollDelay = 0.2
    /// How long the trackpad takes a finger that stays still for a tap.
    static let clickDelay = GestureConfiguration().longPressDuration
    /// The least distance, in points, a finger slides from a key to be using the trackpad: about a
    /// key's width within ``holdDelay``, this much at any time after.
    static let minimumSlide = 28.0
    /// The distance from the keys at which they begin to give way to a finger approaching them
    /// from beside them, in points.
    static let approachDistance = 12.0

    var isTracking: Bool { !fingers.isEmpty }

    /// When ``advance(to:)`` has a key to hold, if a finger stays where it is, or a modifier to let go.
    var nextDeadline: Double? {
        let holds = fingers.values.compactMap { finger -> Double? in
            guard case .pending(.some) = finger.role, !finger.hasTravelled else { return nil }
            let time = holdTime(of: finger)
            return time.isFinite ? time : nil
        }
        return (holds + [modifierDeadline].compactMap(\.self)).min()
    }

    /// Whether a finger landing at `point` is the deck's to read: the trackpad's, or a key's, which
    /// it reads too so that a stroke begun on the keys can become the trackpad's.
    mutating func claims(_ point: ViewPoint) -> Bool {
        claimedWhileGrown = hasGrown
        return isTrackpad(point) || (acceptsKeys && keys.contains(point))
    }

    /// Takes one event's touches and returns what they come to.
    /// - Parameters:
    ///   - tapSlop: how far a finger may travel and still be a tap, in points.
    ///   - hitTested: the touches came to the deck's view because it claimed each one where it
    ///     landed. Such a finger is the deck's even if the claim has lapsed since.
    mutating func admit(_ samples: [TouchSample], tapSlop: Double, hitTested: Bool) -> [Effect] {
        // The timer may be late.
        var effects = samples.map(\.timestamp).min().map { hold(due: fingers.values.filter(\.isEarly), at: $0) } ?? []
        var trackpad: [TouchSample] = []
        var moved: Set<Int> = []
        var slid = false
        for sample in samples {
            switch sample.phase {
            case .began:
                let trackpadFinger = isTrackpad(sample.location) || (hitTested && claimedWhileGrown)
                guard trackpadFinger || (acceptsKeys && keys.contains(sample.location)) || hitTested else { continue }
                let role: Role = trackpadFinger ? .trackpad : .pending(acceptsKeys ? key(at: sample.location) : nil)
                fingers[sample.id] = landed(Finger(role: role, start: sample.location, last: sample.location, startTime: sample.timestamp, order: nextOrder), at: sample.timestamp)
                nextOrder += 1
                if role == .trackpad { trackpad.append(sample) }
            case .moved:
                guard var finger = fingers[sample.id] else { continue }
                finger.last = sample.location
                if sample.location.distance(to: finger.start) > tapSlop { finger.hasTravelled = true }
                fingers[sample.id] = finger
                moved.insert(sample.id)
                switch finger.role {
                case .trackpad:
                    if finger.hasTravelled { effects += holdModifiers(touchedBefore: finger.order, at: sample.timestamp) }
                    trackpad.append(sample)
                case .pending where !finger.isEarly:
                    let distance = sample.location.distance(to: finger.start)
                    let quick = sample.timestamp - finger.startTime < Self.holdDelay
                    // Keys that lie on a trackpad, with no keyboard around them, are not typed on in haste.
                    let slide = keyUnit == 0 ? tapSlop : quick ? max(Self.minimumSlide, keyUnit) : Self.minimumSlide
                    if distance > slide { slid = true }
                default:
                    break
                }
            case .ended, .cancelled:
                guard let finger = fingers.removeValue(forKey: sample.id) else { continue }
                switch finger.role {
                case .trackpad:
                    if sample.phase == .ended { effects += holdModifiers(touchedBefore: finger.order, at: sample.timestamp) }
                    trackpad.append(sample)
                case .pending(let key?) where sample.phase == .ended:
                    if finger.isEarly, !hasKeyToType(after: finger, at: sample.timestamp) {
                        break
                    } else if Self.isModifier(key) {
                        if !hasKeyToType(after: finger, at: sample.timestamp), sample.timestamp < finger.holdTime {
                            // Modifiers touched together are each tapped, so only keys, and what is
                            // held with them, go first.
                            let keysBefore = fingers.values.filter { $0.isPendingKey && $0.order < finger.order }
                            if let last = keysBefore.map(\.order).max() { effects += sendKeys(touchedBefore: last + 1, at: sample.timestamp) }
                            effects += letGoOfModifiers(before: finger.order)
                            effects.append(.modifierTapped(key))
                        } else if hasKeyToType(after: finger, at: sample.timestamp) || !finger.hasTravelled {
                            effects += sendKeys(touchedBefore: finger.order, at: sample.timestamp)
                            effects += letGoOfModifiers(before: finger.order)
                            effects.append(.keyDown(key))
                            liftedModifiers.append(LiftedModifier(key: key, span: finger.order..<nextOrder))
                        }
                    } else if finger.mayType(at: sample.timestamp) {
                        effects += sendKeys(touchedBefore: finger.order, at: sample.timestamp)
                        effects += letGoOfModifiers(before: finger.order)
                        effects += [.keyDown(key), .keyUp(key)]
                    }
                case .held(let key):
                    if sample.phase == .ended, Self.isModifier(key) {
                        // Goes up below, unless what was touched while it was held is still to be sent.
                        liftedModifiers.append(LiftedModifier(key: key, span: finger.order..<nextOrder))
                    } else {
                        effects.append(.keyUp(key))
                    }
                case .pending, .ignored:
                    break
                }
            }
        }
        // Two fingers moving on the keys at once are not typing.
        let movingTogether = fingers.filter { id, finger in
            guard case .pending = finger.role, !finger.isPendingModifier else { return false }
            return finger.hasTravelled && moved.contains(id)
        }
        let time = samples.map(\.timestamp).max() ?? 0
        if slid || movingTogether.count >= 2 || approachReachesKeys() {
            grow(at: time, into: &trackpad)
        }
        if !trackpad.isEmpty { effects.append(.trackpad(trackpad)) }
        effects += letGoOfModifiers(at: time)
        if fingers.values.allSatisfy(\.isHeldModifier) { hasGrown = false }
        if fingers.isEmpty { nextOrder = 0 }
        updateAppearance()
        return effects
    }

    /// Holds the keys whose fingers have stayed put for ``holdDelay`` by `time`.
    mutating func advance(to time: Double) -> [Effect] {
        var effects = hold(due: Array(fingers.values), at: time)
        effects += letGoOfModifiers(at: time)
        updateAppearance()
        return effects
    }

    private mutating func hold(due candidates: [Finger], at time: Double) -> [Effect] {
        let due = candidates.filter { finger in
            guard case .pending(.some) = finger.role else { return false }
            return !finger.hasTravelled && holdTime(of: finger) <= time
        }
        return due.map(\.order).max().map { sendKeys(touchedBefore: $0 + 1, at: time) } ?? []
    }

    // MARK: The bar above the system keyboard

    /// A finger went down on a key of the bar. It lifts, or is cancelled, through ``lift(finger:cancelled:at:)``.
    mutating func press(_ key: MacKeyboardLayout.Key, finger id: Int, at time: Double) {
        guard fingers[id] == nil else { return }
        fingers[id] = landed(Finger(role: .pending(key), start: .zero, last: .zero, startTime: time + Self.scrollDelay, order: nextOrder), at: time)
        nextOrder += 1
        updateAppearance()
    }

    mutating func lift(finger id: Int, cancelled: Bool, at time: Double) -> [Effect] {
        admit([TouchSample(id: id, phase: cancelled ? .cancelled : .ended, location: .zero, timestamp: time)], tapSlop: 0, hitTested: false)
    }

    /// What these fingers were on has gone. They let go of what they hold and come to nothing more.
    mutating func cancel(_ ids: some Sequence<Int>, at time: Double) -> [Effect] {
        let samples = ids.sorted().compactMap { id in
            fingers[id].map { TouchSample(id: id, phase: .cancelled, location: $0.last, timestamp: time) }
        }
        return samples.isEmpty ? [] : admit(samples, tapSlop: 0, hitTested: false)
    }

    /// The bar has gone, and with it the fingers on its keys.
    mutating func cancelBar(at time: Double) -> [Effect] {
        cancel(fingers.keys.filter { $0 < 0 }, at: time)
    }

    /// The finger on one of the bar's keys, apart from those of the deck, which count up from 0.
    static func barFinger(on key: KeyCode) -> Int { -1 - Int(key.rawValue) }

    var holdsBarModifier: Bool { fingers.contains { $0.key < 0 && $0.value.isHeldModifier } }

    /// Something else is about to be sent, as a key touched now would be: the modifiers under a finger go
    /// with it. Those whose finger has lifted do not, so the keys they wait for go first.
    mutating func makeWayForOtherInput(at time: Double) -> [Effect] {
        let modifiers = fingers.values.filter(\.isPendingModifier).map { $0.order + 1 } + liftedModifiers.map(\.span.upperBound)
        guard let last = modifiers.max() else { return [] }
        let effects = sendKeys(touchedBefore: last, at: time) + letGoOfModifiers(before: nextOrder)
        updateAppearance()
        return effects
    }

    /// The modifiers have been let go of, whatever their fingers go on doing.
    mutating func forgetModifiers() {
        for (id, finger) in fingers where finger.isPendingModifier || finger.isHeldModifier { fingers[id]?.role = .pending(nil) }
        liftedModifiers = []
        modifierDeadline = nil
        updateAppearance()
    }

    /// Forgets the fingers that are down: their gesture was abandoned, and what they do next is not
    /// the deck's. Returns the key-ups for the keys they held, the last touched first.
    mutating func reset() -> [Effect] {
        let held = fingers.values.sorted { $0.order > $1.order }.compactMap { finger -> Effect? in
            if case .held(let key) = finger.role { .keyUp(key) } else { nil }
        } + liftedModifiers.map { .keyUp($0.key) }
        fingers = [:]
        liftedModifiers = []
        modifierDeadline = nil
        hasGrown = false
        nextOrder = 0
        updateAppearance()
        return held
    }

    // MARK: Deciding

    private func landed(_ finger: Finger, at time: Double) -> Finger {
        guard case .pending(let key?) = finger.role, time < keysReturn else { return finger }
        var finger = finger
        if Self.isModifier(key), key.key != menuKey { finger.isEarly = true } else { finger.role = .ignored }
        return finger
    }

    private func holdTime(of finger: Finger) -> Double { finger.isEarly ? keysReturn : finger.holdTime }

    private func isTrackpad(_ point: ViewPoint) -> Bool {
        !showsKeys || hasGrown || regions.contains { $0.contains(point) }
    }

    private func key(at point: ViewPoint) -> MacKeyboardLayout.Key? {
        keyFrames.first { $0.frame.contains(point) }?.key
    }

    /// A key touched while `modifier` was down is still to be sent.
    private func hasKeyToType(after modifier: Finger, at time: Double) -> Bool {
        fingers.values.contains { $0.order > modifier.order && $0.mayType(at: time) }
    }

    /// Lets go of the lifted modifiers that do not apply to the finger that landed as number `order`.
    private mutating func letGoOfModifiers(before order: Int) -> [Effect] {
        letGo(of: liftedModifiers.filter { $0.span.upperBound <= order })
    }

    /// Lets go of the lifted modifiers that no finger still down can type or click with.
    private mutating func letGoOfModifiers(at time: Double) -> [Effect] {
        let undecided = fingers.values.filter { $0.mayType(at: time) || $0.mayClick(at: time) }
        let effects = letGo(of: liftedModifiers.filter { modifier in !undecided.contains { modifier.span.contains($0.order) } })
        // A key whose finger has not moved has a deadline of its own.
        let ending = undecided.filter { $0.hasTravelled || $0.role == .trackpad }
        modifierDeadline = liftedModifiers.isEmpty ? nil : ending.map { $0.role == .trackpad ? $0.clickTime : $0.holdTime }.min()
        return effects
    }

    private mutating func letGo(of modifiers: [LiftedModifier]) -> [Effect] {
        liftedModifiers.removeAll { modifiers.contains($0) }
        return modifiers.map { .keyUp($0.key) }
    }

    fileprivate static func isModifier(_ key: MacKeyboardLayout.Key) -> Bool {
        if case .modifier = key.role { true } else { false }
    }

    /// A finger that started beside the keys has travelled into them.
    private func approachReachesKeys() -> Bool {
        guard showsKeys, !hasGrown, !regions.isEmpty else { return false }
        return fingers.values.contains { $0.role == .trackpad && $0.hasTravelled && distance(from: $0.last, to: keys) <= 0 }
    }

    /// Holds every key whose finger went down before `order` and is still waiting. A finger that has
    /// moved is not holding its key, unless that is a modifier, and sends nothing. The exception is one that
    /// a lifted modifier waits for, which is about to go: its key is typed now, with the modifier.
    private mutating func sendKeys(touchedBefore order: Int, at time: Double) -> [Effect] {
        var effects: [Effect] = []
        for (id, finger) in fingers.sorted(by: { $0.value.order < $1.value.order }) where finger.order < order {
            guard case .pending(let key?) = finger.role, !finger.isEarly || time >= keysReturn else { continue }
            if finger.hasTravelled, !Self.isModifier(key) {
                guard finger.mayType(at: time), liftedModifiers.contains(where: { $0.span.contains(finger.order) }) else { continue }
                fingers[id]?.role = .pending(nil)
                effects += letGoOfModifiers(before: finger.order) + [.keyDown(key), .keyUp(key)]
                continue
            }
            fingers[id]?.role = .held(key)
            effects += letGoOfModifiers(before: finger.order)
            effects.append(.keyDown(key))
        }
        return effects
    }

    /// What the trackpad does with a finger that landed under a modifier's, as number `order`, it does with
    /// that modifier.
    private mutating func holdModifiers(touchedBefore order: Int, at time: Double) -> [Effect] {
        let modifiers = fingers.values.filter { $0.isPendingModifier && $0.order < order }
        return modifiers.map(\.order).max().map { sendKeys(touchedBefore: $0 + 1, at: time) } ?? []
    }

    /// The Mac keyboard gives way where the fingers are now to avoid a jump. On a trackpad key,
    /// hand over the movement too. It may be the only move before the finger lifts.
    private mutating func grow(at time: Double, into trackpad: inout [TouchSample]) {
        hasGrown = true
        for (id, finger) in fingers.sorted(by: { $0.key < $1.key }) {
            guard case .pending = finger.role, !finger.isEarly else { continue }
            fingers[id]?.role = .trackpad
            let stroke = keyUnit == 0 && finger.hasTravelled
            trackpad.append(TouchSample(id: id, phase: .began, location: stroke ? finger.start : finger.last, timestamp: time))
            if stroke { trackpad.append(TouchSample(id: id, phase: .moved, location: finger.last, timestamp: time)) }
        }
    }

    private mutating func updateAppearance() {
        pressedKeys = Set(fingers.values.compactMap { finger -> String? in
            switch finger.role {
            case .pending(let key?) where !finger.isEarly: key.id
            case .held(let key): key.id
            default: nil
            }
        })
        if hasGrown {
            growth = 1
            return
        }
        let nearest = fingers.values
            .filter { $0.role == .trackpad && $0.hasTravelled }
            .map { distance(from: $0.last, to: keys) }
            .min()
        guard showsKeys, !regions.isEmpty, let nearest else {
            growth = 0
            return
        }
        growth = max(0, 1 - nearest / Self.approachDistance)
    }

    private func distance(from point: ViewPoint, to rect: ViewRect) -> Double {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}

// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

public import Foundation

extension SessionPreferences {
    /// Save only what changed in this sheet. Other windows can edit the same defaults.
    public func saveSettingsChanges(since previous: Self, to defaults: UserDefaults) {
        if defaultInputPanel != previous.defaultInputPanel { defaults.set(defaultInputPanel.rawValue, forKey: Self.defaultInputPanelKey) }
        if naturalScrolling != previous.naturalScrolling { defaults.set(naturalScrolling, forKey: Self.naturalScrollingKey) }
        if pointerSpeed != previous.pointerSpeed { defaults.set(pointerSpeed, forKey: Self.pointerSpeedKey) }
        if pointerMomentum != previous.pointerMomentum {
            defaults.set(pointerMomentum == Self.defaultPointerMomentum ? nil : pointerMomentum, forKey: Self.pointerMomentumKey)
        }
        if secondaryDisplayEdge != previous.secondaryDisplayEdge { defaults.set(secondaryDisplayEdge.rawValue, forKey: Self.secondaryDisplayEdgeKey) }
        if clipboardMode != previous.clipboardMode { defaults.set(clipboardMode.rawValue, forKey: Self.clipboardModeKey) }
        if startsPictureInPicture != previous.startsPictureInPicture { defaults.set(startsPictureInPicture, forKey: Self.pictureInPictureKey) }
    }

    /// Sharing may have been turned off while the confirmation was open.
    public static func resetSettings(in defaults: UserDefaults, warnedAboutClipboard: Bool) -> Bool {
        let current = Self(defaults: defaults)
        guard current.clipboardMode != .off || warnedAboutClipboard else { return false }
        Self().saveSettingsChanges(since: current, to: defaults)
        return true
    }

    /// Takes the preferences that Settings shows. The others are how sessions were last left.
    public mutating func takeSettings(from other: SessionPreferences) {
        defaultInputPanel = other.defaultInputPanel
        naturalScrolling = other.naturalScrolling
        pointerSpeed = other.pointerSpeed
        pointerMomentum = other.pointerMomentum
        secondaryDisplayEdge = other.secondaryDisplayEdge
        clipboardMode = other.clipboardMode
        startsPictureInPicture = other.startsPictureInPicture
    }

    /// Whether everything Settings shows is as it is for someone who never changed it.
    public var hasDefaultSettings: Bool {
        var untouched = self
        untouched.resetSettings()
        return untouched == self
    }

    /// Puts what Settings shows back to its defaults and leaves how sessions were last left.
    public mutating func resetSettings() { takeSettings(from: SessionPreferences()) }
}

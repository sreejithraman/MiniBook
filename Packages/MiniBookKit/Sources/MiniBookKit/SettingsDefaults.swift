// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

extension SessionPreferences {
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

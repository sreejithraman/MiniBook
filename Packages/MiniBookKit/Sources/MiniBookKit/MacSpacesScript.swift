// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

/// The part of the Spaces map that macOS has no documented calls for: which Spaces there are, the
/// windows of those not on screen, and two settings. Everything undocumented the app names is in this file.
///
/// It is text that the Mac's own `osascript` runs there, over SSH. Nothing here is called on the
/// iPhone or iPad. A build without `MINIBOOK_MAC_SPACES` (see `Package.swift`) has none of it, and
/// shows only what documented calls tell.
enum MacSpacesScript {
    #if MINIBOOK_MAC_SPACES
    /// Sets `spaces` to a list of `{display, current, all: [{id, kind, windows}]}`, one for each
    /// display with Spaces of its own, in the Mac's order. Throws where a later macOS has changed
    /// any of it.
    ///
    /// A Space's windows come front to back. Option 2 leaves out those in the Dock.
    static let source: String? = """
    $.NSBundle.bundleWithPath("/System/Library/PrivateFrameworks/SkyLight.framework").load;
    ObjC.bindFunction("CGSMainConnectionID", ["int", []]);
    ObjC.bindFunction("CGSCopyManagedDisplaySpaces", ["id", ["int"]]);
    ObjC.bindFunction("SLSCopyWindowsWithOptionsAndTags", ["id", ["int", "unsigned int", "id", "unsigned int", "void *", "void *"]]);
    var connection = $.CGSMainConnectionID();
    spaces = ObjC.deepUnwrap($.CGSCopyManagedDisplaySpaces(connection)).map(function (display) {
        return {
            display: display["Display Identifier"],
            current: display["Current Space"].ManagedSpaceID,
            all: display.Spaces.map(function (space) {
                var set = $.NSMutableData.dataWithLength(8), clear = $.NSMutableData.dataWithLength(8);
                return {
                    id: space.ManagedSpaceID,
                    kind: space.type,
                    windows: ObjC.deepUnwrap($.SLSCopyWindowsWithOptionsAndTags(connection, 0, $([space.ManagedSpaceID]), 2, set.mutableBytes, clear.mutableBytes)) || []
                };
            })
        };
    });
    """

    /// Sets `canStep` and `followsApps` from the Mac's settings, which have no documented names. Both
    /// are on unless somebody turned them off: “Move left a space” and “Move right a space” with their
    /// usual keys, and “When switching to an application, switch to a Space with open windows”.
    static let settings: String? = steps.map { """
    \($0)
    followsApps = ObjC.unwrap($.NSUserDefaults.standardUserDefaults.objectForKey("AppleSpacesSwitchOnActivate")) !== false;
    """ }

    /// Sets `canStep` alone.
    static let steps: String? = """
    var keys = ObjC.deepUnwrap($.NSUserDefaults.alloc.initWithSuiteName("com.apple.symbolichotkeys").dictionaryForKey("AppleSymbolicHotKeys")) || {};
    function isArrow(number, code) {
        var key = keys[number], parameters = key && key.value && key.value.parameters;
        return !key || !!key.enabled && (!parameters || parameters[1] === code && (parameters[2] & 0x1E0000) === 0x40000);
    }
    canStep = isArrow(79, 123) && isArrow(81, 124);
    """
    #else
    static let source: String? = nil
    static let settings: String? = nil
    static let steps: String? = nil
    #endif
}

// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

/// The part of the Spaces map that macOS has no documented calls for: which Spaces there are, and the
/// windows of those not on screen. Everything undocumented the app names is in this file.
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
    #else
    static let source: String? = nil
    #endif
}

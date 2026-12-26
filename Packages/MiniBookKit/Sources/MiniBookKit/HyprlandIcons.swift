// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Asks a Linux desktop for the icons of its apps, found as its launcher does: by the app's `.desktop` file,
/// in the icon theme every app installs to. It only reads files.
enum HyprlandIcons {
    static let perRequest = MacCommand.iconsPerRequest

    /// A window's class goes into a command line, so one of any other characters has no icon. A web app's has
    /// the address of its page and the name of its profile, which can be that of an account.
    static func isClass(_ text: String) -> Bool {
        (1...255).contains(text.utf8.count) && text.first?.isLetter == true
            && text.utf8.allSatisfy { $0 < 0x80 && (Character(UnicodeScalar($0)).isLetter || Character(UnicodeScalar($0)).isNumber || "._@+-".utf8.contains($0)) }
    }

    /// Prints a line for each class that has an icon: the class, a tab, and a PNG file in base64.
    static func commandLine(_ classes: [String]) -> String {
        let script = #"""
        data="${XDG_DATA_HOME:-$HOME/.local/share} $HOME/.local/share/flatpak/exports/share /var/lib/flatpak/exports/share /usr/local/share /usr/share"
        for class in \#(classes.filter(isClass).joined(separator: " ")); do
        lower="$(printf %s "$class" | tr "[:upper:]" "[:lower:]")"; file=""; icon=""; found=""
        site="$(printf %s "$class" | sed -n "s/^[a-z]*-\([^_]*[.][^_]*\)__.*/\1/p")"; name="${site%.*}"; name="${name##*.}"
        for dir in $data; do for try in "$class" "$lower"; do
        [ -n "$file" ] || [ ! -f "$dir/applications/$try.desktop" ] || file="$dir/applications/$try.desktop"; done; done
        for dir in $data; do
        [ -n "$file" ] || file="$(grep -ilsxF "StartupWMClass=$class" "$dir"/applications/*.desktop | head -n 1)"
        [ -n "$file" ] || [ -z "$site" ] || file="$(grep -lsF "//$site" "$dir"/applications/*.desktop | head -n 1)"
        [ -n "$file" ] || [ -z "$name" ] || file="$(ls "$dir"/applications/*.desktop 2>/dev/null | grep -iF "/$name.desktop" | head -n 1)"; done
        [ -z "$file" ] || icon="$(sed -n "s/^Icon=//p" "$file" | head -n 1)"
        [ -n "$icon" ] || icon="$lower"
        case "$icon" in /*) found="$icon";; *) for dir in $data; do for size in 128x128 256x256 scalable 512x512 96x96 64x64 48x48; do for type in png svg; do
        [ -n "$found" ] || [ ! -f "$dir/icons/hicolor/$size/apps/$icon.$type" ] || found="$dir/icons/hicolor/$size/apps/$icon.$type"; done; done
        for type in png svg; do [ -n "$found" ] || [ ! -f "$dir/pixmaps/$icon.$type" ] || found="$dir/pixmaps/$icon.$type"; done; done;; esac
        [ -f "$found" ] || continue
        printf "%s\t" "$class"
        case "$found" in *.svg) rsvg-convert -a -w \#(MacCommand.iconSide) -h \#(MacCommand.iconSide) "$found";;
        *) magick "$found" -resize \#(MacCommand.iconSide)x\#(MacCommand.iconSide) png:- || cat "$found";; esac 2>/dev/null | base64 | tr -d "\n"
        printf "\n"; done
        """#
        return "exec sh -c '\(script)'"
    }
}

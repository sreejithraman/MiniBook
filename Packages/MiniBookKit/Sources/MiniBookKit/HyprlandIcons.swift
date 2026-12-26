// Copyright © 2026 MiniBook contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Asks a Linux desktop for the icons of its apps, found as its launcher does: by the app's `.desktop` file,
/// in the icon theme every app installs to. It only reads files, and sends nothing but pictures.
enum HyprlandIcons {
    static let perRequest = MacCommand.iconsPerRequest
    /// In seconds, for one request and for one picture. Less than ``HyprlandDesk/patience``, so that the
    /// desktop is done before the answer is given up.
    private static let patience = 6, picturePatience = 2
    /// The most bytes a file may have to be drawn, and to be sent as it is. An answer may be no longer than
    /// 1 MiB, in base64.
    private static let mostDrawn = 4_000_000, mostSent = 60_000

    /// A window's class goes into a command line, so one of any other characters has no icon. A web app's has
    /// the address of its page and the name of its profile, which can be that of an account.
    static func isClass(_ text: String) -> Bool {
        text.utf8.count <= 255 && text.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._@+-]*/) != nil
    }

    static func isRequest(_ commandLine: String) -> Bool { commandLine.contains("StartupWMClass") }

    /// Prints a line for each class that has an icon: the class, a tab, and a PNG file in base64.
    ///
    /// Whatever a `.desktop` file names as its icon is untrusted: it may be no picture, or a huge one. The
    /// tools that draw it get its contents only, not its name, in which they would find options and other files.
    static func commandLine(_ classes: [String]) -> String {
        let side = MacCommand.iconSide
        let script = #"""
        exec 2>/dev/null
        set -- "${XDG_DATA_HOME:-$HOME/.local/share}" "$HOME/.local/share/flatpak/exports/share" /var/lib/flatpak/exports/share /usr/local/share /usr/share
        types="png svg"; command -v rsvg-convert >/dev/null || types=png
        for class in \#(classes.filter(isClass).joined(separator: " ")); do
        lower="$(printf %s "$class" | tr "[:upper:]" "[:lower:]")"; file=""; icon=""; found=""; png=""
        site="$(printf %s "$class" | sed -n "s/^[a-z]*-\([^_]*[.][^_]*\)__.*/\1/p")"; name="${site%.*}"; name="${name##*.}"
        for dir; do for try in "$class" "$lower"; do
        [ -n "$file" ] || [ ! -f "$dir/applications/$try.desktop" ] || file="$dir/applications/$try.desktop"; done; done
        for dir; do
        [ -n "$file" ] || file="$(grep -D skip -ilsxF "StartupWMClass=$class" "$dir"/applications/*.desktop | head -n 1)"
        [ -n "$file" ] || [ -z "$site" ] || file="$(grep -D skip -lsF "//$site" "$dir"/applications/*.desktop | head -n 1)"
        [ -n "$file" ] || [ -z "$name" ] || file="$(ls "$dir"/applications/*.desktop | grep -iF "/$name.desktop" | head -n 1)"; done
        [ ! -f "$file" ] || icon="$(sed -n "s/^Icon=//p" "$file" | head -n 1)"
        [ -n "$icon" ] || icon="$lower"
        case "$icon" in /*) found="$icon";; */*) ;; *) for dir; do for size in 128x128 256x256 scalable 512x512 96x96 64x64 48x48; do for type in $types; do
        [ -n "$found" ] || [ ! -f "$dir/icons/hicolor/$size/apps/$icon.$type" ] || found="$dir/icons/hicolor/$size/apps/$icon.$type"; done; done
        for type in $types; do [ -n "$found" ] || [ ! -f "$dir/pixmaps/$icon.$type" ] || found="$dir/pixmaps/$icon.$type"; done; done;; esac
        [ -f "$found" ] && [ -r "$found" ] || continue
        bytes="$(wc -c < "$found")"; [ "$bytes" -le \#(mostDrawn) ] || continue
        case "$found" in
        *.svg) png="$(timeout \#(picturePatience) rsvg-convert -a -w \#(side) -h \#(side) < "$found" | base64 | tr -d "\n")";;
        *) [ "$(head -c 4 "$found" | od -An -tx1 | tr -d " \n")" = 89504e47 ] || continue
        png="$(timeout \#(picturePatience) magick -limit memory 128MiB -limit map 128MiB -limit disk 0 -limit thread 1 "png:-[0]" -strip -resize \#(side)x\#(side) png:- < "$found" | base64 | tr -d "\n")"
        [ -n "$png" ] || [ "$bytes" -gt \#(mostSent) ] || png="$(base64 < "$found" | tr -d "\n")";; esac
        [ -z "$png" ] || [ "${#png}" -gt \#(mostSent * 4 / 3 + 4) ] || printf "%s\t%s\n" "$class" "$png"; done
        """#
        return "exec timeout \(patience) sh -c '\(script)'"
    }
}

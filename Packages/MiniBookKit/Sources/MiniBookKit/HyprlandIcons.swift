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
    /// The most of a `.desktop` file that is read, in blocks of 512 bytes. A longer one is not searched.
    private static let mostRead = 128

    /// The same for up to two bytes more, so three more are read of what may be too long.
    private static func inBase64(_ bytes: Int) -> Int { (bytes + 2) / 3 * 4 }

    /// The shell takes a window's class for a word, so one of any other characters has no icon.
    static func isClass(_ text: String) -> Bool {
        text.utf8.count <= 255 && text.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._@+-]*/) != nil
    }

    /// What ``commandLine`` reads: the classes to look for. They are in no command line, as a web app's has
    /// the address of its page and the name of its profile, which can be that of an account.
    static func input(_ classes: [String]) -> Data { Data(classes.filter(isClass).joined(separator: "\n").utf8) }

    /// The other way round.
    static func classes(in input: Data) -> [String] { String(decoding: input, as: UTF8.self).split(separator: "\n").map(String.init) }

    /// Prints each class as it comes to it, and again if it has an icon: the class, a tab, and a PNG file in
    /// base64. An answer cut short by a slow picture says that way which classes it never came to.
    ///
    /// Whatever a `.desktop` file names as its icon is untrusted: it may be no picture, or a huge one. The
    /// tools that draw it get its contents only, not its name, in which they would find options and other files.
    /// It is read once, so that what was checked is what they get.
    static let commandLine: String = {
        let side = MacCommand.iconSide
        let script = #"""
        exec 2>/dev/null
        set -- "${XDG_DATA_HOME:-$HOME/.local/share}" "$HOME/.local/share/flatpak/exports/share" /var/lib/flatpak/exports/share /usr/local/share /usr/share
        types="png svg"; command -v rsvg-convert >/dev/null || types=png
        line="
        "
        find_apps() { { printf "%s\n" "$3"; find -L "$1/applications" -maxdepth 1 -type f -name "*.desktop" ! -name "*$line*" -size -\#(mostRead + 1) | sort; } | awk -v whole="$2" "NR == 1 { text = whole ? tolower(\$0) : \$0; next }
        { file = \$0; while ((getline line < file) > 0) if (whole ? tolower(line) == text : index(line, text)) { print file; exit }; close(file) }"; }
        for class in $(cat); do
        printf "%s\n" "$class"
        lower="$(printf %s "$class" | tr "[:upper:]" "[:lower:]")"; file=""; icon=""; found=""; png=""
        site="$(printf %s "$class" | sed -n "s/^[a-z]*-\([^_]*[.][^_]*\)__.*/\1/p")"; name="${site%.*}"; name="${name##*.}"
        for dir; do for try in "$class" "$lower"; do
        [ -n "$file" ] || [ ! -f "$dir/applications/$try.desktop" ] || file="$dir/applications/$try.desktop"; done; done
        for dir; do
        case "$dir" in *"$line"*) continue;; esac
        [ -n "$file" ] || file="$(find_apps "$dir" 1 "StartupWMClass=$class")"
        [ -n "$file" ] || [ -z "$site" ] || file="$(find_apps "$dir" 0 "//$site")"
        [ -n "$file" ] || [ -z "$name" ] || file="$(find -L "$dir/applications" -maxdepth 1 -type f -iname "$name.desktop" | sort | head -n 1)"; done
        [ ! -f "$file" ] || icon="$(head -c \#(mostRead * 512) < "$file" | sed -n "s/^Icon=//p" | head -n 1)"
        [ -n "$icon" ] || icon="$lower"
        case "$icon" in /*) found="$icon";; */*) ;; *) for dir; do for size in 128x128 256x256 scalable 96x96 64x64 48x48 512x512; do for type in $types; do
        [ -n "$found" ] || [ ! -f "$dir/icons/hicolor/$size/apps/$icon.$type" ] || found="$dir/icons/hicolor/$size/apps/$icon.$type"; done; done
        for type in $types; do [ -n "$found" ] || [ ! -f "$dir/pixmaps/$icon.$type" ] || found="$dir/pixmaps/$icon.$type"; done; done;; esac
        [ -f "$found" ] && [ -r "$found" ] || continue
        data="$(head -c \#(mostDrawn + 3) < "$found" | base64 | tr -d "\n")"; [ "${#data}" -le \#(inBase64(mostDrawn)) ] || continue
        case "$found" in
        *.svg) png="$(printf %s "$data" | base64 -d | timeout \#(picturePatience) rsvg-convert -a -w \#(side) -h \#(side) | head -c \#(mostSent + 3) | base64 | tr -d "\n")";;
        *) case "$data" in iVBORw0KGg*) ;; *) continue;; esac
        png="$(printf %s "$data" | base64 -d | timeout \#(picturePatience) magick -limit memory 128MiB -limit map 128MiB -limit disk 0 -limit thread 1 "png:-[0]" -strip -resize \#(side)x\#(side) png:- | head -c \#(mostSent + 3) | base64 | tr -d "\n")"
        [ -n "$png" ] || png="$data";; esac
        [ -z "$png" ] || [ "${#png}" -gt \#(inBase64(mostSent)) ] || printf "%s\t%s\n" "$class" "$png"; done
        """#
        return "exec timeout \(patience) sh -c '\(script)'"
    }()
}

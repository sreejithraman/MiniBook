#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Makes a MiniBook Dev app, which installs beside MiniBook and beside other Dev apps. Each has its own
# app ID, data, name and icon colour, so several branches can be tried on one device at once.
#
#   Scripts/dev-build.sh archive [--label <text>]   archives it for a device, unsigned
#   Scripts/dev-build.sh project [--label <text>]   only makes MiniBookDev.xcodeproj
#   Scripts/dev-build.sh list                       which slot holds what
#   Scripts/dev-build.sh release <1-4>              frees a slot
#
# The label says what is being tried; it is the branch's name unless given, and Settings > About
# shows it. A label keeps its slot, so the next build with it updates the same app, whatever the
# branch. A new label takes a free slot, and an app installed from that slot before is updated too,
# keeping its saved computers. Slots are remembered per Mac.
set -euo pipefail
cd "$(dirname "$0")/.."

state="${MINIBOOK_DEV_STATE:-$HOME/Library/Application Support/MiniBook Development}/slots"
last=4
usage() { sed -n '/^#   Scripts\//,/^#$/s/^# //p' "$0" >&2; exit 2; }
fail() { echo "error: $*" >&2; exit 1; }
holder() { cat "$state/$1" 2>/dev/null || true; }
is_slot() { [[ "$1" == [1-"$last"] ]] || fail "slots are numbered 1 to $last."; }

list() {
    local slot label
    for (( slot = 1; slot <= last; slot++ )); do
        label="$(holder "$slot")"
        echo "$slot  $(name_of "$slot")  ${label:-(free)}"
    done
}

name_of() { if [[ "$1" == 1 ]]; then echo "MiniBook Dev"; else echo "MiniBook Dev $1"; fi; }

# The background's two colours, top and bottom, in light and dark. MiniBook's own is navy.
colours_of() {
    case "$1" in
        1) echo "0.52000,0.16000,0.42000 0.17000,0.03500,0.15000" ;;  # plum
        2) echo "0.72000,0.36000,0.05000 0.26000,0.11000,0.01000" ;;  # orange
        3) echo "0.02000,0.44000,0.42000 0.00500,0.14000,0.14000" ;;  # teal
        4) echo "0.46000,0.47000,0.50000 0.15000,0.15000,0.17000" ;;  # grey
    esac
}

# A link takes a slot and names its holder in one step, even against another worktree's build. That
# build may be for the same label, and then the slot serves both.
take() {
    rm -f "$state/.$$"  # A killed build may have left one that is still a slot's file.
    printf '%s\n' "$label" >"$state/.$$"
    ln "$state/.$$" "$state/$1" 2>/dev/null || [[ "$(holder "$1")" == "$label" ]]
}

claim() {  # sets $slot
    local n
    mkdir -p "$state"
    for (( n = 1; n <= last; n++ )); do
        if [[ "$(holder "$n")" == "$label" ]]; then slot="$n"; return; fi
    done
    for (( n = 1; n <= last; n++ )); do
        if take "$n"; then slot="$n"; return; fi
    done
    list >&2
    fail "every slot is taken. Release one whose work is finished: Scripts/dev-build.sh release <slot>"
}

command="${1:-}"
[[ $# -gt 0 ]] && shift
case "$command" in
    list) [[ $# -eq 0 ]] || usage; list; exit ;;
    release)
        [[ $# -eq 1 ]] || usage
        is_slot "$1"
        rm -f "$state/$1"
        echo "Slot $1 is free. The app stays on any device that has it."
        exit ;;
    archive | project) ;;
    *) usage ;;
esac

label=""
if [[ $# -gt 0 ]]; then
    [[ $# -eq 2 && "$1" == --label ]] || usage
    label="$2"
fi
[[ -n "$label" ]] || label="$(git symbolic-ref --quiet --short HEAD)" || fail "no branch is checked out: pass --label."
# It goes into YAML and a property list.
[[ "$label" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._/#-]*$ ]] || fail "a label is letters, digits, spaces and . _ / # -"
command -v xcodegen >/dev/null || fail "xcodegen is needed: brew install xcodegen"
# Builds in one checkout would overwrite each other's project.
lock="Artifacts/dev.lock"
mkdir -p Artifacts
mkdir "$lock" 2>/dev/null || fail "a Dev build is running in this checkout. If none is, remove $lock."
trap 'rm -rf "$lock" "$state/.$$"' EXIT
claim

# MARK: - Project

name="$(name_of "$slot")"
bundle_id="world.sree.minibook.dev"
[[ "$slot" == 1 ]] || bundle_id+="$slot"
folder="Artifacts/dev"
icon="$folder/AppIconDev.icon"
rm -rf "$folder"
mkdir -p "$folder"
cp -R App/MiniBook/Resources/AppIcon.icon "$icon"
read -r top bottom < <(colours_of "$slot")
jq --arg top "srgb:$top,1.00000" --arg bottom "srgb:$bottom,1.00000" \
    '{value: {"linear-gradient": [$top, $bottom]}} as $fill
        | ."fill-specializations" = [$fill, $fill + {appearance: "dark"}]' \
    App/MiniBook/Resources/AppIcon.icon/icon.json >"$icon/icon.json"
cat >"$folder/project.yml" <<EOF
include:
  - path: "$PWD/project.yml"
    relativePaths: false
name: MiniBookDev
targets:
  MiniBook:
    sources:
      - path: $icon
    info:
      path: $folder/Info.plist
      properties:
        CFBundleDisplayName: "$name"
        MiniBookDevLabel: "$label"
    entitlements:
      path: $folder/MiniBook.entitlements
      properties:REPLACE: {}
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $bundle_id
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIconDev
  # Neither has the App Group: it is MiniBook's own, and the Dev app's computers are not.
  MiniBookWidgets:
    entitlements:
      path: $folder/MiniBookWidgets.entitlements
      properties:REPLACE: {}
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $bundle_id.widgets
EOF
xcodegen generate --quiet --spec "$folder/project.yml" --project . --project-root .
echo "==> $name ($bundle_id): $label"
[[ "$command" == archive ]] || { echo "MiniBookDev.xcodeproj"; exit; }

# MARK: - Archive

# The time as the build number is above any earlier one, so a device takes the new build as an update.
build="$(date -u +%Y%m%d%H%M)"
archive="$folder/MiniBookDev.xcarchive"
xcodebuild archive -project MiniBookDev.xcodeproj -scheme MiniBook -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath DerivedData-dev -archivePath "$archive" \
    CURRENT_PROJECT_VERSION="$build" CODE_SIGNING_ALLOWED=NO -quiet
info="$archive/Products/Applications/MiniBook.app/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$info")" == "$bundle_id" ]] || fail "the archive has another app ID."
widgets="${info%/*}/PlugIns/MiniBookWidgets.appex/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$widgets")" == "$bundle_id.widgets" ]] || fail "the archive's widgets have another app ID."
[[ "$(plutil -extract CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName raw -o - "$info")" == AppIconDev ]] || fail "the archive has MiniBook's own icon."
# A translated name wins over the one above.
for strings in "${info%/*}"/*.lproj/InfoPlist.strings; do
    [[ -f "$strings" ]] || continue
    translated="$(plutil -extract CFBundleDisplayName raw -o - "$strings" 2>/dev/null)" || continue
    [[ "$translated" == "$name" ]] || fail "$strings names the app \"$translated\", not \"$name\"."
done
echo "Build $build, unsigned: $archive"

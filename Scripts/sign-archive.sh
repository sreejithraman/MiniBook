#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: Apache-2.0
# Modified 2026-12-12 for MiniBook.
#
# Signs an unsigned MiniBook archive, such as the one each GitHub Actions run builds, and either
# installs it on a device or uploads it to App Store Connect.
#
#   Scripts/sign-archive.sh device <archive> [--profile <development profile>]
#                                  [--widgets-profile <development profile>] [--device <udid>]
#   Scripts/sign-archive.sh upload <archive> [--profile <App Store profile>]
#                                  [--widgets-profile <App Store profile>] [--key <AuthKey_<key id>.p8>]
#                                  [--issuer <issuer id>] [--key-id <key id>]
#   Scripts/sign-archive.sh check device|upload      checks the settings without signing anything
#
# <archive> is a .xcarchive or a .zip holding one (the workflow's artifact). The app and its widget
# extension each take a profile of their own. Settings not given as options come from .env (see
# Scripts/env.sh): MINIBOOK_DEVELOPMENT_PROFILE, MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE and
# MINIBOOK_DEVICE for a device; MINIBOOK_DISTRIBUTION_PROFILE, MINIBOOK_WIDGETS_DISTRIBUTION_PROFILE,
# MINIBOOK_ASC_KEY, MINIBOOK_ASC_ISSUER and, when the key's file name does not give it,
# MINIBOOK_ASC_KEY_ID for an upload. The signing
# certificate (Apple Development or Apple Distribution) must be in the login keychain. The team,
# profile, device and key identifiers are kept out of everything this prints.
set -euo pipefail
# No cd: relative paths in the arguments are the caller's.
scripts="$(cd "$(dirname "$0")" && pwd)"
bundle_id="world.sree.minibook"
widgets_bundle_id="world.sree.minibook.widgets"
app_group="group.world.sree.minibook"

usage() { sed -n '/^#   Scripts\//,/^#$/s/^# //p' "$0" >&2; exit 2; }
fail() { echo "error: $*" >&2; exit 1; }

while IFS= read -r -d '' setting; do export "$setting"; done < <("$scripts/env.sh" load)

mode="${1:-}"
[[ $# -gt 0 ]] && shift
checking=0
if [[ "$mode" == check ]]; then
    checking=1
    mode="${1:-}"
    [[ $# -gt 0 ]] && shift
    archive=""
else
    archive="${1:-}"
    [[ $# -gt 0 ]] && shift
    [[ -n "$archive" ]] || usage
fi
[[ "$mode" == device || "$mode" == upload ]] || usage

if [[ "$mode" == device ]]; then
    profile="${MINIBOOK_DEVELOPMENT_PROFILE:-}"
    widgets_profile="${MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE:-}"
else
    profile="${MINIBOOK_DISTRIBUTION_PROFILE:-}"
    widgets_profile="${MINIBOOK_WIDGETS_DISTRIBUTION_PROFILE:-}"
fi
device="${MINIBOOK_DEVICE:-}"
key="${MINIBOOK_ASC_KEY:-}"
issuer="${MINIBOOK_ASC_ISSUER:-}"
key_id="${MINIBOOK_ASC_KEY_ID:-}"
while [[ $# -gt 0 ]]; do
    [[ $# -ge 2 ]] || usage
    case "$1" in
        --profile) profile="$2" ;;
        --widgets-profile) widgets_profile="$2" ;;
        --device) [[ "$mode" == device ]] || usage; device="$2" ;;
        --key) [[ "$mode" == upload ]] || usage; key="$2" ;;
        --issuer) [[ "$mode" == upload ]] || usage; issuer="$2" ;;
        --key-id) [[ "$mode" == upload ]] || usage; key_id="$2" ;;
        *) usage ;;
    esac
    shift 2
done

# MARK: - Settings

if [[ "$mode" == device ]]; then
    [[ -n "$profile" ]] || fail "no development profile: pass --profile, or save one with Scripts/env.sh set MINIBOOK_DEVELOPMENT_PROFILE <path>"
    [[ -n "$widgets_profile" ]] || fail "no development profile for the widgets: pass --widgets-profile, or save one with Scripts/env.sh set MINIBOOK_WIDGETS_DEVELOPMENT_PROFILE <path>"
    [[ -n "$device" ]] || fail "no device: pass --device, or save the connected one with Scripts/env.sh set MINIBOOK_DEVICE --connected"
    read -r uuid team < <("$scripts/provisioning-profile.sh" development "$profile" "$device") || exit 1
    read -r widgets_uuid widgets_team < <("$scripts/provisioning-profile.sh" --widgets development "$widgets_profile" "$device") || exit 1
    certificate="Apple Development"
else
    [[ -n "$profile" ]] || fail "no App Store profile: pass --profile, or save one with Scripts/env.sh set MINIBOOK_DISTRIBUTION_PROFILE <path>"
    [[ -n "$widgets_profile" ]] || fail "no App Store profile for the widgets: pass --widgets-profile, or save one with Scripts/env.sh set MINIBOOK_WIDGETS_DISTRIBUTION_PROFILE <path>"
    [[ -n "$key" ]] || fail "no App Store Connect API key: pass --key, or save one with Scripts/env.sh set MINIBOOK_ASC_KEY <path to the .p8>"
    [[ -n "$issuer" ]] || fail "no issuer ID: pass --issuer, or save it with Scripts/env.sh set MINIBOOK_ASC_ISSUER <issuer id>"
    [[ -f "$key" ]] || fail "the API key is not where its path says."
    grep -q "BEGIN PRIVATE KEY" "$key" || fail "the API key file is not a .p8 private key."
    if [[ -z "$key_id" ]]; then
        key_id="$(basename "$key" .p8)"
        key_id="${key_id#AuthKey_}"
        [[ "$(basename "$key")" == AuthKey_*.p8 ]] || fail "the key's file name does not give its ID: pass --key-id, or save it with Scripts/env.sh set MINIBOOK_ASC_KEY_ID <key id>"
    fi
    read -r uuid team < <("$scripts/provisioning-profile.sh" app-store "$profile") || exit 1
    read -r widgets_uuid widgets_team < <("$scripts/provisioning-profile.sh" --widgets app-store "$widgets_profile") || exit 1
    certificate="Apple Distribution"
fi
[[ "$widgets_team" == "$team" ]] || fail "the app's and the widgets' profiles belong to different teams."
# A certificate's team is its subject's OU; the name in brackets is the holder's, not always the team.
has_certificate() {
    local folder hash
    folder="$(mktemp -d)"
    security find-certificate -a -c "$certificate: " -Z -p 2>/dev/null | awk -v folder="$folder" '
        /^SHA-1 hash:/ { file = folder "/" $3 }
        /BEGIN CERTIFICATE/ { writing = 1 }
        writing { print > file }
        /END CERTIFICATE/ { writing = 0; close(file) }'
    for hash in $(security find-identity -v -p codesigning | awk '/\)/ { print $2 }'); do
        if [[ -f "$folder/$hash" ]] && openssl x509 -in "$folder/$hash" -noout -subject | grep -Eq "OU ?= ?$team([,/]|$)"; then
            rm -rf "$folder"
            return 0
        fi
    done
    rm -rf "$folder"
    return 1
}
has_certificate || fail "no $certificate certificate for the profile's team in the keychain. Download it in Xcode: Settings > Accounts > Manage Certificates."

redact() {
    if [[ -n "$device" ]]; then
        "$scripts/redact.sh" --device "$device" "$uuid" "$widgets_uuid" "$team" "$key_id" "$issuer"
    else
        "$scripts/redact.sh" "$uuid" "$widgets_uuid" "$team" "$key_id" "$issuer"
    fi
}

if (( checking )); then
    echo "Settings for $mode are complete."
    exit 0
fi

# MARK: - Archive

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
if [[ "$archive" == *.zip ]]; then
    ditto -x -k "$archive" "$work/unzipped" || fail "could not unpack $archive."
    archive="$(find "$work/unzipped" -maxdepth 2 -name '*.xcarchive' -type d | head -1)"
    [[ -n "$archive" ]] || fail "the zip holds no .xcarchive."
fi
[[ -f "$archive/Info.plist" ]] || fail "$archive is not an Xcode archive."
property() { plutil -extract "ApplicationProperties.$1" raw -o - "$archive/Info.plist"; }
[[ "$(property CFBundleIdentifier)" == "$bundle_id" ]] || fail "the archive is not MiniBook."
version="$(property CFBundleShortVersionString)"
build="$(property CFBundleVersion)"
echo "==> MiniBook $version ($build)"

# An archive built without signing, as CI's is, carries no entitlements, and the export keeps only
# those a bundle is already signed with. A copy signed for this Mac with the project's own keeps the
# App Group; the export then signs it again for real. The widgets go first, being inside the app.
if [[ "$archive" != "$work"/* ]]; then
    ditto "$archive" "$work/MiniBook.xcarchive"
    archive="$work/MiniBook.xcarchive"
fi
archived="$archive/Products/Applications/MiniBook.app"
codesign --force --sign - --entitlements "$scripts/../App/MiniBookWidgets/MiniBookWidgets.entitlements" \
    "$archived/PlugIns/MiniBookWidgets.appex" >/dev/null 2>&1 || fail "could not prepare the archive's widgets for signing."
codesign --force --sign - --entitlements "$scripts/../App/MiniBook/MiniBook.entitlements" \
    "$archived" >/dev/null 2>&1 || fail "could not prepare the archived app for signing."

# MARK: - Signing

export_archive() {  # export_archive <method> <destination> <output folder> [xcodebuild options…]
    local method="$1" destination="$2" output="$3"
    shift 3
    cat >"$work/options.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>$method</string>
    <key>destination</key><string>$destination</string>
    <key>signingStyle</key><string>manual</string>
    <key>teamID</key><string>$team</string>
    <key>signingCertificate</key><string>$certificate</string>
    <key>provisioningProfiles</key><dict>
        <key>$bundle_id</key><string>$uuid</string>
        <key>$widgets_bundle_id</key><string>$widgets_uuid</string>
    </dict>
    <key>manageAppVersionAndBuildNumber</key><false/>
    <key>uploadSymbols</key><true/>
</dict>
</plist>
EOF
    if ! xcodebuild -exportArchive -archivePath "$archive" -exportPath "$output" \
        -exportOptionsPlist "$work/options.plist" "$@" >"$work/export.log" 2>&1; then
        grep -E "error|Error|failed" "$work/export.log" | redact >&2 || tail -20 "$work/export.log" | redact >&2
        fail "xcodebuild could not sign the archive."
    fi
}

# Not plutil -extract, which reads the dots in "com.apple.developer.team-identifier" as a key path.
entitlement() { plutil -convert json -o - "$work/entitlements.plist" | jq -r --arg key "$1" '.[$key] // empty'; }

if [[ "$mode" == device ]]; then
    echo "==> Signing for development"
    export_archive debugging export "$work/export"
else
    echo "==> Signing for the App Store"
    export_archive app-store-connect export "$work/export"
fi
ipa="$(find "$work/export" -maxdepth 1 -name '*.ipa' | head -1)"
[[ -n "$ipa" ]] || fail "xcodebuild made no .ipa."
ditto -x -k "$ipa" "$work/ipa"
app="$work/ipa/Payload/MiniBook.app"

# Check what the export gave the app before it goes anywhere.
codesign --verify --deep --strict "$app" || fail "the signed app does not verify."
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")" == "$bundle_id" &&
   "$(plutil -extract CFBundleShortVersionString raw -o - "$app/Info.plist")" == "$version" &&
   "$(plutil -extract CFBundleVersion raw -o - "$app/Info.plist")" == "$build" ]] ||
    fail "the signed app's identity or version differs from the archive."
check_entitlements() {  # check_entitlements <bundle> <bundle id> <what it is>
    codesign -d --entitlements - --xml "$1" >"$work/entitlements.plist" 2>/dev/null
    [[ "$(entitlement application-identifier)" == *".$2" ]] || fail "the signed $3 has no application identifier."
    [[ "$(entitlement com.apple.developer.team-identifier)" == "$team" ]] || fail "the signed $3 is not signed for the profile's team."
    plutil -convert json -o - "$work/entitlements.plist" | jq -e --arg group "$app_group" \
        '.["com.apple.security.application-groups"] // [] | index($group) != null' >/dev/null ||
        fail "the signed $3 cannot use the App Group the app shares with its widgets."
    local debuggable
    debuggable="$(entitlement get-task-allow)"
    if [[ "$mode" == device ]]; then
        [[ "$debuggable" == true ]] || fail "the signed $3 cannot be debugged."
    else
        [[ "$debuggable" != true ]] || fail "the signed $3 allows debugging, which the App Store refuses."
    fi
}
check_entitlements "$app" "$bundle_id" app
widgets="$app/PlugIns/MiniBookWidgets.appex"
[[ -f "$widgets/Info.plist" ]] || fail "the signed app has no widget extension."
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$widgets/Info.plist")" == "$widgets_bundle_id" &&
   "$(plutil -extract CFBundleShortVersionString raw -o - "$widgets/Info.plist")" == "$version" &&
   "$(plutil -extract CFBundleVersion raw -o - "$widgets/Info.plist")" == "$build" ]] ||
    fail "the signed widgets' identity or version differs from the app's."
check_entitlements "$widgets" "$widgets_bundle_id" widgets

# MARK: - Delivery

if [[ "$mode" == device ]]; then
    echo "==> Installing"
    xcrun devicectl device install app --device "$device" --quiet "$app" 2>&1 | redact || fail "the install failed."
    echo "==> Launching"
    # A locked device refuses the launch; the install has still succeeded.
    if ! xcrun devicectl device process launch --device "$device" --terminate-existing --quiet "$bundle_id" 2>&1 | redact; then
        echo "The app is installed but did not launch: unlock the device and open it." >&2
    fi
else
    echo "==> Uploading to App Store Connect"
    export_archive app-store-connect upload "$work/upload" \
        -authenticationKeyPath "$(cd "$(dirname "$key")" && pwd)/$(basename "$key")" \
        -authenticationKeyID "$key_id" -authenticationKeyIssuerID "$issuer"
    echo "Uploaded MiniBook $version ($build). App Store Connect lists it once it has been processed."
fi

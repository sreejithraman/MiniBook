#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Checks how Scripts/ui-test.sh uses a simulator it is given, with stand-ins for Xcode and macOS: that
# simulator only, and nothing else on the Mac is changed.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/checkout/Scripts" "$work/bin" "$work/tmp"
cp Scripts/ui-test.sh "$work/checkout/Scripts/"
cd "$work/checkout"

# Each notes what it was asked. DeviceHub and Simulator are running, and there is a virtual machine.
for tool in xcrun xcodegen xcodebuild defaults osascript open; do
    cat > "$work/bin/$tool" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
echo "$(basename "$0") $*" >> "$here/asked"
case "$(basename "$0") $*" in
    "xcodebuild test-without-building "*) echo "** TEST EXECUTE FINISHED **"; exit "$(cat "$here/ends")" ;;
esac
FAKE
done
printf '#!/bin/bash\n' > "$work/bin/pgrep"
printf '#!/bin/bash\necho "System-wide memory free percentage: 80%%"\n' > "$work/bin/memory_pressure"
printf '#!/bin/bash\necho /Xcode/Contents/Developer\n' > "$work/bin/xcode-select"
chmod +x "$work/bin/"*
export PATH="$work/bin:$PATH" TMPDIR="$work/tmp"

fail() { echo "$*" >&2; cat "$work/log" "$work/bin/asked" >&2; exit 1; }
# run <expected status> [argument…]
run() {
    local status=0
    : > "$work/bin/asked"
    Scripts/ui-test.sh "${@:2}" > "$work/log" 2>&1 || status=$?
    echo "Expected status $1: $status (${*:2})"
    [[ "$status" == "$1" ]] || fail "Ended with status $status."
}
tested() { grep '^xcodebuild test-without-building ' "$work/bin/asked"; }

echo 0 > "$work/bin/ends"
run 0 --device GIVEN --set /devices -only-testing:MiniBookUITests/SessionFlowTests
if grep -vE '^(xcodegen|xcodebuild) ' "$work/bin/asked"; then fail "It did more than build and test."; fi
grep -q '^xcodebuild build-for-testing ' "$work/bin/asked" || fail "It didn't build."
grep -qE '^xcodebuild build-for-testing .* ARCHS=arm64( |$)' "$work/bin/asked" || fail "It built the packages for Intel too."
[[ "$(tested | wc -l | tr -d ' ')" == 1 ]] || fail "It didn't test once."
grep -qF -- "-destination platform=iOS Simulator,id=GIVEN " <<<"$(tested)" || fail "It tested on another simulator."
grep -qF -- "-DVTSimulatorSetLocation=/devices " <<<"$(tested)" || fail "It didn't look in the device set."
grep -qF -- "-only-testing:MiniBookUITests/SessionFlowTests" <<<"$(tested)" || fail "It dropped xcodebuild's arguments."
[[ -z "$(ls "$work/tmp")" ]] || fail "It left its lock."

run 0 --no-build --repeat 2 --device GIVEN
if grep -vE '^(xcodebuild test-without-building|defaults read) ' "$work/bin/asked"; then fail "It did more than test."; fi
grep -q "DeviceHub is open" "$work/log" || fail "It didn't warn about DeviceHub."
[[ "$(tested | wc -l | tr -d ' ')" == 2 ]] || fail "It didn't test twice."
if tested | grep DVTSimulatorSetLocation; then fail "It made up a device set."; fi

echo 65 > "$work/bin/ends"; run 1 --no-build --device GIVEN; echo 0 > "$work/bin/ends"
# What makes no sense together is refused before anything happens.
for arguments in "--device" "--set /devices" "--device GIVEN ipad"; do
    # shellcheck disable=SC2086
    run 2 $arguments
    [[ ! -s "$work/bin/asked" ]] || fail "Refused too late."
done
# Another run has this simulator, but not every simulator.
mkdir "$work/tmp/minibook-ui-test-GIVEN.lock"
run 1 --no-build --device GIVEN
[[ ! -s "$work/bin/asked" ]] || fail "It tested on a simulator in use."
run 0 --no-build --device OTHER
echo "UI test script checks passed."

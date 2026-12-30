#!/bin/bash
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
#
# Checks how Scripts/ui-test.sh uses a simulator it is given, with stand-ins for Xcode and macOS: that
# simulator only, and nothing else on the Mac is changed. Then how Scripts/ui-tests.py chooses the tests
# and shares them among simulators.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
root="$PWD"
mkdir -p "$work/checkout/Scripts" "$work/checkout/App" "$work/bin" "$work/tmp"
cp Scripts/ui-test* "$work/checkout/Scripts/"
cp -R App/MiniBookUITests "$work/checkout/App/"
cd "$work/checkout"

# Each notes what it was asked. DeviceHub and Simulator are running, and there is a virtual machine.
for tool in xcrun xcodegen xcodebuild defaults osascript open; do
    cat > "$work/bin/$tool" <<'FAKE'
#!/bin/bash
here="$(dirname "$0")"
# Written whole, as several can ask at once and bash writes a long line in pieces.
echo "$(basename "$0") $*" > "$here/asked.$$"
cat "$here/asked.$$" >> "$here/asked"
rm "$here/asked.$$"
case "$(basename "$0") $*" in
    "xcodebuild test-without-building "*)
        # Every test it is asked for ends, but for those in `left-out`. They pass, are skipped and fail in turn.
        ends=(passed skipped failed)
        for argument in "$@"; do
            [[ "$argument" == -only-testing:* ]] || continue
            IFS=/ read -r target class test <<<"${argument#*:}"
            ! grep -qx "$class/${test:-testOne}" "$here/left-out" || continue
            echo "Test Case '-[$target.$class ${test:-testOne}]' ${ends[count++ % 3]} (1.0 seconds)."
        done
        echo "** TEST EXECUTE FINISHED **"; exit "$(cat "$here/ends")" ;;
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
: > "$work/bin/left-out"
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
rmdir "$work/tmp/minibook-ui-test-GIVEN.lock"

named() { sed -n 's/.*-only-testing:MiniBookUITests\///p' | sort; }
arguments() { tested | tr ' ' '\n'; }
run 0 --no-build --everyday --device GIVEN
[[ "$(arguments | named)" == "$(Scripts/ui-tests.py --everyday 2>/dev/null | sed 's/.*UITests\///' | sort)" ]] || fail "It didn't run the everyday tests."
run 2 --everyday --device GIVEN -only-testing:MiniBookUITests/SessionFlowTests
run 2 --device GIVEN --device GIVEN
run 2 --device GIVEN --device OTHER -only-testing:MiniBookUITests/SessionFlowTests
run 0 --no-build --device GIVEN
arguments | named > "$work/normal"
if grep -E '^(ScreenshotTests|LiveConnectionTests|Store|ManualTestSetup)' "$work/normal"; then fail "It ran tests that are only for a request."; fi

# Three simulators run every test once between them, from what one build wrote.
mkdir -p DerivedData/Build/Products
touch DerivedData/Build/Products/MiniBook.xctestrun
run 0 --device ONE --device TWO --device THREE
[[ "$(grep -c '^xcodebuild build-for-testing ' "$work/bin/asked")" == 1 ]] || fail "It didn't build once."
for device in ONE TWO THREE; do
    [[ "$(tested | grep -c -- "id=$device .*-only-testing:")" == 1 ]] || fail "$device didn't get a share."
done
arguments | named | diff "$work/normal" - || fail "The shares aren't the normal suite."
[[ -z "$(ls "$work/tmp")" ]] || fail "It left a lock."
echo 65 > "$work/bin/ends"; run 1 --no-build --device ONE --device TWO; echo 0 > "$work/bin/ends"
mkdir "$work/tmp/minibook-ui-test-TWO.lock"
run 1 --no-build --device ONE --device TWO
[[ "$(ls "$work/tmp")" == minibook-ui-test-TWO.lock ]] || fail "It took another run's lock or left its own."

rmdir "$work/tmp/minibook-ui-test-TWO.lock"

# Xcode ends well, and one test never ran, or none did: with one simulator, several, and tests named by hand.
sed -n 2p "$work/normal" > "$work/bin/left-out"
for arguments in "--device ONE" "--device ONE --device TWO"; do
    # shellcheck disable=SC2086
    run 1 --no-build $arguments
    grep -q "error: 1 of the tests asked for did not finish" "$work/log" || fail "It didn't say that one is missing."
    grep -qF "MiniBookUITests/$(cat "$work/bin/left-out")" "$work/log" || fail "It didn't name it."
done
cat "$work/normal" - > "$work/bin/left-out" <<<"SessionFlowTests/testOne"
for arguments in "--device ONE" "--device ONE --device TWO" "--device ONE -only-testing:MiniBookUITests/SessionFlowTests"; do
    # shellcheck disable=SC2086
    run 1 --no-build $arguments
    grep -q "error: no test ran" "$work/log" || fail "It didn't say that none ran."
done
: > "$work/bin/left-out"

# Choosing goes wrong altogether, for the second share only, or leaves that one empty: nothing is tested.
mv Scripts/ui-tests.py "$work/chooser"
for wrong in 'exit 1' '[[ "$*" != *2/2* ]] || exit 1' '[[ "$*" != *2/2* ]] || exit 0'; do
    printf '#!/bin/bash\n%s\nexec python3 "%s" "$@"\n' "$wrong" "$PWD/Scripts/chooser.py" > Scripts/ui-tests.py
    cp "$work/chooser" Scripts/chooser.py
    chmod +x Scripts/ui-tests.py
    run 1 --device ONE --device TWO
    [[ ! -s "$work/bin/asked" ]] || fail "It went on without its tests."
    [[ -z "$(ls "$work/tmp")" ]] || fail "It left a lock."
done
mv "$work/chooser" Scripts/ui-tests.py

cd "$root"
.github/scripts/test_ui_tests.py
echo "UI test script checks passed."

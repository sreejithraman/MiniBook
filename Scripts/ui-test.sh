#!/bin/bash
# Copyright © 2026 Turing Software, LLC
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Runs the UI tests on simulators that belong to this script and are made afresh for every run, so
# that no state from an earlier run, another test or someone's own use of a simulator decides the
# result. Only one run at a time: the simulators are this script's, and two runs load the Mac enough
# for tests to time out.
#
#   Scripts/ui-test.sh                          builds, then runs the suite on the iPhone and the iPad
#   Scripts/ui-test.sh iphone                   only the iPhone ("ipad" only the iPad)
#   Scripts/ui-test.sh --everyday iphone        only the tests of what every session needs
#   Scripts/ui-test.sh --changed main iphone    only those for what this checkout changed since it left main
#   Scripts/ui-test.sh --repeat 5               the whole matrix five times; any failure fails the run
#   Scripts/ui-test.sh --no-build ipad -only-testing:MiniBookUITests/SessionFlowTests
#   Scripts/ui-test.sh --pause-vms              stops UTM's running virtual machines for the run
#
#   Scripts/ui-test.sh --device <udid> [--set <device set>]
#                                               on a booted simulator of yours, such as a leased one
#   Scripts/ui-test.sh --device <udid> --device <udid>…
#                                               shares the tests among them, by how long each takes
#
#   Scripts/ui-test.sh iphone -- -only-testing:MiniBookUITests/SessionFlowTests/testAboutShowsMiniBookVersionAndUpstreamCredit -test-iterations 5
#
# With --device the script makes, boots, shuts down and deletes no simulator and leaves DeviceHub and
# this Mac's clipboard settings alone, so it can run on a Mac that others use. --set names the folder
# of the device set the simulator is in, when that isn't Xcode's own.
#
# Scripts/ui-tests.py says which tests those are. Tests that need a real computer, a monitor or a
# prepared device, or that take pictures, run only when -only-testing names them.
#
# Arguments that start with "-" and are not the script's own go to xcodebuild, and so does all that
# follows "--". Results are kept in
# Artifacts/ui-tests/<iphone, ipad or udid>/<time>.xcresult; open one in Xcode to see a failure's screenshots.
set -euo pipefail
cd "$(dirname "$0")/.."

# key | simulator this script creates | device type | runtime
MATRIX=(
    "iphone|MiniBook UI Tests iPhone|com.apple.CoreSimulator.SimDeviceType.iPhone-17|com.apple.CoreSimulator.SimRuntime.iOS-27-0"
    "ipad|MiniBook UI Tests iPad|com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB|com.apple.CoreSimulator.SimRuntime.iOS-27-0"
)
DERIVED="DerivedData"
RESULTS="Artifacts/ui-tests"

usage() { echo "error: $*" >&2; exit 2; }
build=1
pause_vms=0
repeat=1
given=()
selection=()
device_set=""
devices=()
passthrough=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-build) build=0 ;;
        --pause-vms) pause_vms=1 ;;
        --repeat) repeat="$2"; shift ;;
        --device)
            [[ -n "${2:-}" ]] || usage "--device needs a simulator's UDID"
            for udid in ${given[@]+"${given[@]}"}; do [[ "$udid" != "$2" ]] || usage "$2 is given twice"; done
            given+=("$2"); shift ;;
        --everyday) selection+=(--everyday) ;;
        --changed) [[ -n "${2:-}" ]] || usage "--changed needs a branch or commit"; selection+=(--changed "$2"); shift ;;
        --set) device_set="${2:-}"; [[ -n "$device_set" ]] || usage "--set needs a folder"; shift ;;
        iphone|ipad) devices+=("$1") ;;
        --) shift; passthrough+=("$@"); break ;;
        -*) passthrough+=("$1") ;;
        *) usage "unknown argument $1" ;;
    esac
    shift
done
if [[ ${#given[@]} -gt 0 ]]; then
    [[ ${#devices[@]} -eq 0 ]] || usage "--device already says which simulator: leave out ${devices[*]}"
elif [[ -n "$device_set" ]]; then
    usage "--set goes with --device"
elif [[ ${#devices[@]} -eq 0 ]]; then
    devices=(iphone ipad)
fi

# The tests of each simulator's share, a line each. They are chosen once, here, so that every simulator has
# its part of the same tests and a mistake stops the run before it starts.
shares=()
if [[ " ${passthrough[*]-}" == *" -only-testing"* ]]; then
    [[ ${#selection[@]} -eq 0 ]] || usage "-only-testing already says which tests: leave out ${selection[*]}"
    [[ ${#given[@]} -lt 2 ]] || usage "-only-testing goes with one simulator"
    for argument in "${passthrough[@]}"; do
        [[ "$argument" != -only-testing:* ]] || shares[0]="${shares[0]:+${shares[0]}$'\n'}${argument#-only-testing:}"
    done
    [[ ${#shares[@]} -eq 1 ]] || usage "-only-testing: needs a test right after its colon"
    chosen=1
else
    chosen=0
    tests="$(Scripts/ui-tests.py ${selection[@]+"${selection[@]}"})" || { echo "error: could not choose the tests" >&2; exit 1; }
    if [[ -z "$tests" ]]; then echo "No UI tests to run."; exit 0; fi
    many=${#given[@]}
    [[ "$many" -gt 0 ]] || many=1
    for ((share = 1; share <= many; share++)); do
        part="$(Scripts/ui-tests.py --share "$share/$many" --of <<<"$tests")" || { echo "error: could not choose the tests of share $share" >&2; exit 1; }
        [[ -n "$part" ]] || { echo "error: share $share of $many has no tests, of $(wc -l <<<"$tests" | tr -d ' ')" >&2; exit 1; }
        shares+=("$part")
    done
fi

udid_named() {
    xcrun simctl list devices -j | /usr/bin/python3 -c '
import json, sys
for devices in json.load(sys.stdin)["devices"].values():
    for device in devices:
        if device["name"] == sys.argv[1] and device.get("isAvailable", True):
            print(device["udid"]); sys.exit(0)
sys.exit(1)' "$1"
}

# Waits, up to the given number of seconds, until this Mac's one-minute load is below one and a half
# times its number of cores. A simulator's first boot keeps it far above that for minutes, and UI
# tests then time out.
wait_until_quiet() {
    local limit="$1" cores load waited=0
    cores="$(sysctl -n hw.activecpu)"
    while :; do
        load="$(sysctl -n vm.loadavg | awk '{ print int($2) }')"
        if [[ "$load" -lt $((cores * 3 / 2)) ]]; then return 0; fi
        if [[ "$waited" -ge "$limit" ]]; then
            echo "warning: the load is still $load on $cores cores; running anyway" >&2
            return 0
        fi
        sleep 10
        waited=$((waited + 10))
    done
}

# The simulator a run uses is a clone of a template that has been through its first boot, so every
# run starts from the same state without paying for that boot. A freshly erased simulator spends its
# first minutes indexing and setting itself up.
fresh_simulator() {
    local name="$1" type="$2" runtime="$3" template="$1 (template)" udid
    if ! udid="$(udid_named "$template")"; then
        echo "    preparing $template" >&2
        udid="$(xcrun simctl create "$template" "$type" "$runtime")"
        xcrun simctl boot "$udid"
        xcrun simctl bootstatus "$udid" -b >/dev/null
        # A new simulator covers the keyboard with a one-time tip about slide typing.
        xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
        wait_until_quiet 900
        xcrun simctl shutdown "$udid"
    fi
    if udid="$(udid_named "$name")"; then
        xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        xcrun simctl delete "$udid"
    fi
    udid="$(xcrun simctl clone "$(udid_named "$template")" "$name")"
    xcrun simctl boot "$udid"
    xcrun simctl bootstatus "$udid" -b >/dev/null
    wait_until_quiet 300
    echo "$udid"
}

# A given simulator is its owner's, so only a second run on that one is refused.
locks=()
unlock() { for lock in ${locks[@]+"${locks[@]}"}; do rmdir "$lock"; done; }
trap unlock EXIT
for udid in ${given[@]+"${given[@]}"} ""; do
    [[ -n "$udid" || ${#given[@]} -eq 0 ]] || continue
    lock="${TMPDIR:-/tmp}/minibook-ui-test${udid:+-$udid}.lock"
    if ! mkdir "$lock" 2>/dev/null; then
        echo "error: another UI test run holds $lock; remove it if no run is going" >&2
        exit 1
    fi
    locks+=("$lock")
done
UTMCTL="/Applications/UTM.app/Contents/MacOS/utmctl"
paused_vms=()
DEVICEHUB="$(xcode-select -p)/../Applications/DeviceHub.app"
devicehub_was_running=0
pasteboard_sync=""
cleanup() {
    if [[ -n "$pasteboard_sync" ]]; then
        if [[ "$pasteboard_sync" == "unset" ]]; then
            defaults delete com.apple.dt.Devices pasteboardSyncEnabled 2>/dev/null || true
        else
            defaults write com.apple.dt.Devices pasteboardSyncEnabled -bool "$pasteboard_sync"
        fi
        if [[ "$devicehub_was_running" -eq 1 ]]; then
            echo "==> Opening DeviceHub again"
            open -g "$DEVICEHUB" || echo "warning: could not open DeviceHub" >&2
        fi
    fi
    for vm in ${paused_vms[@]+"${paused_vms[@]}"}; do
        echo "==> Starting $vm again"
        "$UTMCTL" start "$vm" >/dev/null 2>&1 || echo "warning: could not start $vm" >&2
    done
    unlock
}
trap cleanup EXIT

# A virtual machine keeps all of its memory while it runs. One that can save its state (an Apple
# virtual machine) is saved and stopped, and resumes where it was; one that cannot (QEMU with GPU
# acceleration) is asked to shut down.
if [[ "$pause_vms" -eq 1 && -x "$UTMCTL" ]]; then
    while IFS= read -r vm; do
        [[ -n "$vm" ]] || continue
        echo "==> Stopping $vm for the run"
        if "$UTMCTL" suspend --save-state "$vm" >/dev/null 2>&1; then
            "$UTMCTL" stop "$vm" >/dev/null
        else
            "$UTMCTL" stop --request "$vm" >/dev/null
            for _ in $(seq 60); do
                [[ "$("$UTMCTL" status "$vm" 2>/dev/null)" == "stopped" ]] && break
                sleep 5
            done
        fi
        paused_vms+=("$vm")
    done < <("$UTMCTL" list | awk 'NR > 1 && $2 == "started" { $1 = ""; $2 = ""; sub(/^  /, ""); print }')
fi

# DeviceHub, Xcode's device window, copies every booted simulator's clipboard to this Mac's and
# back. The copy coming back moves the simulator's change count after the app's own write, which
# the app rightly takes for a copy of the user's, and the tests put their text on this Mac's
# clipboard. A running DeviceHub reads its setting only at launch, so it is quit for the run with
# its sync turned off, and opened again with the setting restored afterwards. Quitting it shuts
# down the simulators it was showing.
# With a given simulator both are left as they are: they are shared with whoever else uses this Mac.
if [[ ${#given[@]} -eq 0 ]]; then
    pasteboard_sync="$(defaults read com.apple.dt.Devices pasteboardSyncEnabled 2>/dev/null || echo unset)"
    if pgrep -xq DeviceHub; then
        echo "==> Quitting DeviceHub for the run: it syncs simulators' clipboards with this Mac's"
        devicehub_was_running=1
        osascript -e 'tell application id "com.apple.dt.Devices" to quit' >/dev/null
        for _ in $(seq 30); do pgrep -xq DeviceHub || break; sleep 1; done
        if pgrep -xq DeviceHub; then
            echo "error: DeviceHub did not quit" >&2
            exit 1
        fi
    fi
    defaults write com.apple.dt.Devices pasteboardSyncEnabled -bool false
elif [[ -z "$device_set" ]] && pgrep -xq DeviceHub; then
    echo "warning: DeviceHub is open and may sync simulators' clipboards with this Mac's; tests of the clipboard can fail" >&2
fi
if [[ -z "$device_set" ]] && pgrep -xq Simulator && [[ "$(defaults read com.apple.iphonesimulator PasteboardAutomaticSync 2>/dev/null || echo 1)" == "1" ]]; then
    echo "warning: Simulator is open and syncs simulators' clipboards with this Mac's; quit it for a reliable run" >&2
fi

# Other simulators, and virtual machines, take memory a simulator needs: once this Mac swaps, a
# test's taps and waits stretch past its timeouts. They are someone's, so they are only named here.
if [[ ${#given[@]} -eq 0 ]]; then
    booted="$(xcrun simctl list devices booted | grep "(Booted)" | grep -vc "MiniBook UI Tests" || true)"
    if [[ "$booted" -gt 0 ]]; then
        echo "warning: $booted simulator(s) already booted; UI tests are reliable only with none" >&2
    fi
fi
free_memory="$(memory_pressure 2>/dev/null | awk -F': ' '/free percentage/ { print int($2) }')"
if [[ "${free_memory:-100}" -lt 30 ]]; then
    echo "warning: only ${free_memory}% of memory is free; quit other heavy apps (--pause-vms stops UTM's virtual machines) for a reliable run" >&2
fi

if [[ "$build" -eq 1 ]]; then
    if command -v xcodegen >/dev/null 2>&1; then xcodegen generate --quiet; fi
    echo "==> Building"
    # The project's excluded architectures don't reach the packages, which would build for Intel too.
    xcodebuild build-for-testing -project MiniBook.xcodeproj -scheme MiniBook \
        -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED" -quiet ARCHS=arm64
fi

status=0
# all_finished <log> <tests>: whether each of the tests, or of the classes, ended. xcodebuild can say that all is
# well after it ran fewer than it was asked for, or none.
all_finished() {
    local finished test missing=()
    finished="$(sed -nE "s#.*Test Case '-\[([^. ]+)\.([^ ]+) ([^]]+)\]' (passed|failed|skipped).*#\1/\2/\3/#p" "$1" | sort -u)"
    [[ -n "$finished" ]] || { echo "error: no test ran" >&2; return 1; }
    # What xcodebuild was told to leave out is not known here.
    [[ " ${passthrough[*]-}" != *" -skip-testing"* ]] || return 0
    while IFS= read -r test; do
        grep -q "^${test%()}/" <<<"$finished" || missing+=("$test")
    done <<<"$2"
    [[ ${#missing[@]} -gt 0 ]] || return 0
    echo "error: ${#missing[@]} of the tests asked for did not finish:" >&2
    printf '    %s\n' "${missing[@]}" >&2
    return 1
}

# run_suite <name> <key> <udid> [share]
run_suite() {
    local bundle what=(-project MiniBook.xcodeproj -scheme MiniBook -derivedDataPath "$DERIVED") only=() test result=0
    local tests="${shares[${4:-1} - 1]}"
    mkdir -p "$RESULTS/$2"
    bundle="$RESULTS/$2/$(date +%Y%m%d-%H%M%S).xcresult"
    if [[ "$chosen" -eq 0 ]]; then
        while IFS= read -r test; do only+=("-only-testing:$test"); done <<<"$tests"
    fi
    if [[ ${#shares[@]} -gt 1 ]]; then
        # Several at once can't share the project's build folder. This is what the build wrote for them.
        what=("$DERIVED"/Build/Products/*.xctestrun)
        [[ ${#what[@]} -eq 1 && -f "${what[0]}" ]] || { echo "error: expected one .xctestrun, found: ${what[*]}" >&2; return 1; }
        what=(-xctestrun "${what[0]}")
    fi
    echo "==> $1, run $run of $repeat ($bundle)"
    # Scripts/ui-tests.py --record-times reads how long each test took from the log.
    xcodebuild test-without-building "${what[@]}" \
        -destination "platform=iOS Simulator,id=$3" ${device_set:+"-DVTSimulatorSetLocation=$device_set"} \
        -resultBundlePath "$bundle" -parallel-testing-enabled NO -collect-test-diagnostics never \
        ${only[@]+"${only[@]}"} ${passthrough[@]+"${passthrough[@]}"} 2>&1 | tee "${bundle%.xcresult}.log" \
        | grep --line-buffered -E "Test Case .* (passed|failed)|error:|\*\* TEST|Executed [0-9]+ tests" \
        | grep --line-buffered -vE "Test Case .* passed" | sed 's/^/    /' || result=1
    all_finished "${bundle%.xcresult}.log" "$tests" || result=1
    return "$result"
}
for ((run = 1; run <= repeat; run++)); do
    if [[ ${#given[@]} -gt 0 ]]; then
        running=()
        for ((share = 1; share <= ${#given[@]}; share++)); do
            udid="${given[share - 1]}"
            run_suite "The given simulator $udid" "$udid" "$udid" "$share" &
            running+=($!)
        done
        for pid in "${running[@]}"; do wait "$pid" || status=1; done
        continue
    fi
    for key in "${devices[@]}"; do
        for row in "${MATRIX[@]}"; do
            IFS='|' read -r rowkey name type runtime <<<"$row"
            [[ "$rowkey" == "$key" ]] || continue
            udid="$(fresh_simulator "$name" "$type" "$runtime")"
            run_suite "$name" "$key" "$udid" || status=1
            xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
        done
    done
done
exit $status

#!/bin/bash
# DIAGNOSTIC, temporary (to be dropped): show each flake's cause by undoing its fix, then repeat
# the fixed tests inside full package runs that compete with them for the CPU.
set -uo pipefail
export SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH="$(sysctl -n hw.activecpu)"
out="$RUNNER_TEMP/soak"
mkdir -p "$out"
model=Packages/MiniBookKit/Sources/MiniBookKit/SessionModel.swift
mac=Packages/AppleScreenSharing/Tests/AppleScreenSharingTests/ScriptedMac.swift
resize='turnsMadeWhileAResizeIsOnItsWayCostOneMoreResize|turningBackWhileAResizeIsOnItsWay|turningAwayAndBackWhileTheNextResizeIsOnItsWay'
drag='aDragInIsAnnouncedBetweenAMoveAndAPressAndDroppedByTheRelease'
passes=0 fails=0 hangs=0

build() {
    echo "::group::build $1"
    swift build --build-tests >"$out/build-$1.log" 2>&1 || { grep -E "error:" "$out/build-$1.log" | head -40; tail -40 "$out/build-$1.log"; echo "::error::build $1 failed"; exit 1; }
    tail -2 "$out/build-$1.log"
    echo "::endgroup::"
}

# run <label> <limit seconds> <command…>: prints PASSED, FAILED with the failures, or HUNG.
run() {
    local label=$1 limit=$2
    shift 2
    local log="$out/$label.log" start=$SECONDS
    "$@" >"$log" 2>&1 &
    local pid=$!
    while kill -0 "$pid" 2>/dev/null && ((SECONDS - start < limit)); do sleep 1; done
    if kill -0 "$pid" 2>/dev/null; then
        hangs=$((hangs + 1))
        echo "::warning::SOAK $label HUNG after ${limit}s"
        tail -30 "$log"
        pkill -9 -f 'swiftpm-testing-helper|PackageTests|xctest'; kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
        return
    fi
    wait "$pid"
    local rc=$?
    if ((rc != 0)); then
        fails=$((fails + 1))
        echo "SOAK $label FAILED rc=$rc after $((SECONDS - start))s"
        grep -E "✘|Caught error|Time limit|Fatal|signal|crash|↳" "$log" | cut -c1-600 | head -60
    else
        passes=$((passes + 1))
        echo "SOAK $label PASSED in $((SECONDS - start))s"
    fi
    grep -h '^SOAKCOUNT' "$log" || true
}

build fixed
echo "== proof 0: the fixed tests and their suites"
run proof0 600 swift test --skip-build --filter 'SessionResilienceTests|ScriptedFileDragTests'

echo "== proof 1: without the model's skip, the new resize test fails and the held ones still pass"
perl -0pi -e 's/, requests != sentDisplays\?\.requests//' "$model"
git diff --stat
build noskip
run proof1 300 swift test --skip-build --filter "$resize"
git checkout -- "$model"

echo "== proof 2: answering the drop before recording it, with 0.2 s between, fails the drag test"
perl -0pi -e 's/\n *record\.withLock \{ \$0\.namedDrops\.append\(drag\.token\) \}//; s/(\n( *)send\(destination\.data\)\n)/$1$2usleep(200_000)\n$2record.withLock { \$0.namedDrops.append(drag.token) }\n/' "$mac"
git diff "$mac"
build lateRecord
run proof2 300 swift test --skip-build --filter "$drag"
git checkout -- "$mac"

echo "== proof 3: recording first, the same 0.2 s after the answer does not fail it"
perl -0pi -e 's/(\n( *)send\(destination\.data\)\n)/$1$2usleep(200_000)\n/' "$mac"
git diff "$mac"
build earlyRecord
run proof3 300 swift test --skip-build --filter "$drag"
git checkout -- "$mac"

build soak
passes=0 fails=0 hangs=0
i=0
while ((SECONDS < 4500)); do
    i=$((i + 1))
    MINIBOOK_SOAK_SECONDS=40 run "full-$i" 420 swift test --skip-build
    echo "SOAK after full-$i: passes $passes fails $fails hangs $hangs"
done
echo "SOAK totals:"
grep -h '^SOAKCOUNT' "$out"/full-*.log | awk -F'[ =]' '{ n[$2] += $3 } END { for (k in n) print "  " k, n[k] }'

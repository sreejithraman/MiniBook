#!/usr/bin/env python3
# Copyright © 2026 MiniBook contributors
# SPDX-License-Identifier: Apache-2.0
"""Names the UI tests to run, one a line, as Scripts/ui-test.sh and other test runners take them.

  Scripts/ui-tests.py                      the normal suite: all but the tests in ON_REQUEST
  Scripts/ui-tests.py --everyday           the few that cover what every session needs
  Scripts/ui-tests.py --changed main       those for what this checkout changed since it left main
  Scripts/ui-tests.py --share 2/3          the second of three shares that take about as long
  Scripts/ui-tests.py --share 2/3 --of     the same, of the tests it reads
  Scripts/ui-tests.py --record-times LOG…  keeps the times in these test logs for later shares
"""
import argparse
import fnmatch
import pathlib
import re
import statistics
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TESTS = "App/MiniBookUITests"
TIMES = ROOT / "Scripts/ui-test-times.tsv"

# These need a real computer, a monitor or a prepared device, or take pictures for someone to look at.
ON_REQUEST = [
    "ExternalDisplayTests/testViewMenuSwitchesBetweenExternalOnlyAndMirror",
    "LiveConnectionTests",
    "ManualTestSetup",
    "PasteboardMeasurement",
    "ScreenshotTests",
    "StoreDirector",
    "StoreScreenshots",
    "SystemSurfaceChecks",
]

EVERYDAY = [
    "ComputerEditorTests/testOnlySaveChangesTheComputer",
    "PasteMenuTests/testTheLoginPasswordIsTypedAndNotSentAsAClipboard",
    "SessionFlowTests/testAddingAComputerFromTheEmptyLibrary",
    "SessionFlowTests/testClipboardHardwarePasteAndPasteControl",
    "SessionFlowTests/testConnectTypeClickZoomAndDisconnect",
    "SessionFlowTests/testHardwareKeyCombination",
    "SessionFlowTests/testSwitchingPanelsLeavesTheToolbarWhereItIs",
    "SessionFlowTests/testWrongPasswordShowsInlineErrorThenConnects",
    "UnlockOfferTests/testTheOfferTypesThePasswordWithoutReturnAndGoes",
]

NOTHING, NORMAL = None, "the normal suite"
# The tests that check that no stray click or key reaches the computer, by how they check it. A change to how
# touches and keys are read, or to which panel is open, can break any of them.
STRAY = "the tests for stray input"
STRAY_CHECK = re.compile(r"expectRemoteDisplay\(staysAt:|expectNothingSent\(since:")
FILES = [
    "FileDragTests", "TitlePanelInputTests", "TitlePanelRecoveryTests", "DestinationsTests",
    "SessionFlowTests/testFilesBrowseAndDownload", "SessionFlowTests/testFilesSSHSetupAtTheLargestTextSize",
]
APPS_AND_WINDOWS = [
    "MacAppsTests", "MacSpacesTests", "CompactPagesTests", "KeyboardSwapTests", "ToolbarTests",
    "SessionFlowTests/testTheTrackpadUnderTheMapGrowsOverItWhileAFingerCrossesIt",
    "SessionFlowTests/testAnOmarchyDesktopShowsItsWorkspacesAndWindowsAboveTheKeyboard",
    "SessionFlowTests/testAWindowIsMovedToAnEmptyWorkspaceThatHasNoCard",
    "SessionFlowTests/testHiddenWindowsComeBackToTheWorkspaceOnScreen",
    "SessionFlowTests/testAHeldWorkspaceListsItsWindows",
    "SessionFlowTests/testAFingerHoldsAWorkspaceAndSlidesToAWindow",
    "SessionFlowTests/testWindowsAreOnTheMapWhereTheyAreOnTheDesktop",
    "SessionFlowTests/testACoveredWindowCannotTakeATapOrDrag",
    "SessionFlowTests/testATileTooSmallToTapIsReachedFromTheList",
    "SessionFlowTests/testFullViewHasTheWorkspacesInRows",
    "SessionFlowTests/testWindowsOffEveryScreenAreBroughtBackOrClosedFromTheMap",
    "SessionFlowTests/testAnOmarchyDesktopIsSetUpToShowItsWindows",
    "SessionFlowTests/testSSHIsTurnedOnFromTheSessionToShowAnOmarchyDesktopsWindows",
]
PASSWORDS = ["PasteMenuTests", "UnlockOfferTests", "LandscapeReachTests"]
SESSION = "App/MiniBook/Session/"
KIT = "Packages/MiniBookKit/Sources/MiniBookKit/"

# What a changed file needs besides the everyday tests. The first pattern that fits decides, and a file
# without one needs the normal suite: a gap here costs time, not coverage. Only name an area whose views
# nothing else uses.
AREAS = [
    ("*.md", NOTHING),
    ("Docs/*", NOTHING),
    (".agents/*", NOTHING),
    (".github/*", NOTHING),
    # The simulated computers of every UI test, and the places of everything in a session.
    (KIT + "Scenarios.swift", NORMAL),
    (KIT + "SeedData.swift", NORMAL),
    (KIT + "AppEnvironment.swift", NORMAL),
    (KIT + "*Layout.swift", NORMAL),
    (KIT + "ToolbarZones.swift", NORMAL),
    (KIT + "CoveredArea.swift", NORMAL),
    (KIT + "KeyboardReach.swift", NORMAL),
    (KIT + "InputPanelContext.swift", NORMAL),
    (KIT + "Scripted*.swift", NORMAL),
    ("Packages/RemoteDesktopCore/Sources/RemoteDesktopSimulated/*", NORMAL),
    ("Packages/*/Tests/*", NOTHING),
    # Touches, keys, the pointer, what is typed or pasted, and the open panels.
    ("Packages/RemoteDesktopInteraction/*", STRAY),
    ("Packages/RemoteDesktopCore/Sources/RemoteDesktopCore/Input.swift", STRAY),
    ("Packages/RemoteDesktopCore/Sources/RemoteDesktopCore/X11Keysym.swift", STRAY),
    (KIT + "Session*.swift", STRAY),
    (KIT + "TitlePanelState.swift", STRAY),
    (KIT + "DeckTouchRecognizer.swift", STRAY),
    (KIT + "HardwareKeys.swift", STRAY),
    (KIT + "AccessoryDiscovery.swift", STRAY),
    (KIT + "ModifierSuggestions.swift", STRAY),
    (KIT + "PinnedCommands.swift", STRAY),
    (KIT + "Clipboard*.swift", STRAY),
    (KIT + "*Dictation.swift", STRAY),
    (KIT + "FileDrags.swift", STRAY),
    (KIT + "UnlockOffer.swift", PASSWORDS),
    (KIT + "*Zoom*.swift", STRAY),
    (KIT + "WorkspaceTiles.swift", APPS_AND_WINDOWS),
    # The package tests cover the rest.
    ("Packages/*.swift", []),
    ("App/MiniBookWidgets/*", []),
    ("App/MiniBook/Intents/*", []),
    (SESSION + "ToolbarEditor.swift", ["ToolbarEditorTests", "ToolbarTests"]),
    (SESSION + "ToolbarPreview.swift", ["ToolbarEditorTests"]),
    (SESSION + "DictationBar.swift", ["DictationTests"]),
    (SESSION + "ComposeTextSheet.swift", [
        "SessionFlowTests/testComposeTextKeepsEditsLocalUntilSendAndReturnsTheKeyboard",
        "SessionFlowTests/testSendingMultipleLinesRequiresConfirmationAndAddsNoTrailingReturn",
    ]),
    (SESSION + "Files*.swift", FILES),
    (SESSION + "RemoteDragWell.swift", FILES),
    (SESSION + "TransferIndicator.swift", FILES),
    (SESSION + "Mac*Page.swift", APPS_AND_WINDOWS),
    (SESSION + "MacSpacesMap.swift", APPS_AND_WINDOWS),
    (SESSION + "Workspace*.swift", APPS_AND_WINDOWS),
    (SESSION + "WindowSetupSheet.swift", APPS_AND_WINDOWS),
    (SESSION + "PasswordEntryBar.swift", PASSWORDS),
    (SESSION + "UnlockControl.swift", PASSWORDS),
    (SESSION + "OwnerCheckOffer.swift", PASSWORDS),
]


def suites():
    """Each test's file and Class/test, in the order they are written."""
    found = {}
    for path in sorted((ROOT / TESTS).glob("*.swift")):
        name = None
        for line in path.read_text().splitlines():
            if match := re.match(r"(?:final )?class (\w+): XCTestCase\b", line):
                name = match[1]
            elif match := re.match(r"\s+func (test\w*)\(\)", line):
                found[f"{name}/{match[1]}"] = f"{TESTS}/{path.name}"
    return found


def stray_checks():
    """The tests with a STRAY_CHECK. One in a helper counts for all of its class."""
    found = set()
    for path in (ROOT / TESTS).glob("*.swift"):
        for group in re.split(r"^(?=(?:final )?class )", path.read_text(), flags=re.M)[1:]:
            name = re.match(r"(?:final )?class (\w+)", group)[1]
            for method in re.split(r"^    (?=(?:private )?func )", group, flags=re.M)[1:]:
                if STRAY_CHECK.search(method):
                    test = re.match(r"func (test\w*)\(\)", method)
                    found.add(f"{name}/{test[1]}" if test else name)
    return found


def is_named(test, names):
    return test in names or test.split("/")[0] in names


def changed_files(base):
    def git(*arguments):
        return subprocess.run(["git", *arguments], cwd=ROOT, check=True, capture_output=True, text=True).stdout
    start = git("merge-base", base, "HEAD").strip()
    # Without renames, so that the old path counts too.
    paths = git("diff", "-z", "--name-only", "--no-renames", start) + git("ls-files", "-z", "--others", "--exclude-standard")
    return sorted(set(filter(None, paths.split("\0"))))


def for_changes(paths, tests):
    """The tests for these changed files, and why."""
    chosen, needs_any = set(), False
    for path in paths:
        own = {test for test, file in tests.items() if file == path}
        area = sorted(own) if own else next((area for pattern, area in AREAS if fnmatch.fnmatchcase(path, pattern)), NORMAL)
        if area == NORMAL:
            return [test for test in tests if not is_named(test, ON_REQUEST)], f"the normal suite, for {path}"
        if area is NOTHING:
            continue
        needs_any = True
        if area == STRAY:
            area = stray_checks()
        chosen |= {test for test in tests if is_named(test, area)}
        if left := [test for test in own if is_named(test, ON_REQUEST)]:
            print(f"note: {path} has {len(left)} tests that only run on request", file=sys.stderr)
    if not needs_any:
        return [], "no UI tests, for changes that aren't in the app"
    return [test for test in tests if (test in chosen and not is_named(test, ON_REQUEST)) or test in EVERYDAY], "the everyday tests and those of what changed"


def read_times():
    if not TIMES.exists():
        return {}
    return {test: float(seconds) for test, seconds in (line.split("\t") for line in TIMES.read_text().splitlines())}


def share(tests, number, count):
    """Longest first, each to the share with the least so far. A test's time is not known until it is recorded."""
    times = read_times()
    usual = statistics.median(times.values()) if times else 1
    shares = [[0, []] for _ in range(count)]
    for test in sorted(tests, key=lambda test: (-times.get(test, usual), test)):
        least = min(shares, key=lambda share: share[0])
        least[0] += times.get(test, usual)
        least[1].append(test)
    mine = set(shares[number - 1][1])
    return [test for test in tests if test in mine]


def record_times(logs, tests):
    new = {}
    for log in logs:
        for name, test, seconds in re.findall(
            r"Test Case '-\[MiniBookUITests\.(\w+) (\w+)\]' passed \(([\d.]+) seconds\)", pathlib.Path(log).read_text(errors="replace")
        ):
            # A test can be short on one kind of device. The longest time is the one to plan with.
            new[f"{name}/{test}"] = max(new.get(f"{name}/{test}", 0), float(seconds))
    times = {test: seconds for test, seconds in {**read_times(), **new}.items() if test in tests and not is_named(test, ON_REQUEST)}
    TIMES.write_text("".join(f"{test}\t{times[test]:.0f}\n" for test in sorted(times)))
    print(f"Recorded {len(new.keys() & times.keys())} times, {len(times)} in all.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    which = parser.add_mutually_exclusive_group()
    which.add_argument("--everyday", action="store_true")
    which.add_argument("--changed", metavar="REF")
    which.add_argument("--record-times", metavar="LOG", nargs="+")
    which.add_argument("--of", action="store_true")
    parser.add_argument("--share", metavar="K/N", default="1/1")
    options = parser.parse_args()
    number, count = map(int, options.share.split("/")) if re.fullmatch(r"\d+/\d+", options.share) else (0, 0)
    if not 1 <= number <= count:
        parser.error("--share needs a share and how many there are, such as 2/3")
    tests = suites()
    if options.record_times:
        return record_times(options.record_times, tests)
    if options.of:
        asked = {line.strip().removeprefix("MiniBookUITests/") for line in sys.stdin}
        if unknown := asked - tests.keys():
            parser.error(f"no such test: {', '.join(sorted(unknown))}")
        print(*(f"MiniBookUITests/{test}" for test in share([test for test in tests if test in asked], number, count)), sep="\n")
        return
    if options.everyday:
        chosen, why = [test for test in tests if test in EVERYDAY], "the everyday tests"
    elif options.changed:
        chosen, why = for_changes(changed_files(options.changed), tests)
    else:
        chosen, why = [test for test in tests if not is_named(test, ON_REQUEST)], "the normal suite"
    mine = share(chosen, number, count)
    print(f"UI tests: {why}: {len(mine)} of {len(chosen)}", file=sys.stderr)
    for test in mine:
        print(f"MiniBookUITests/{test}")


if __name__ == "__main__":
    main()

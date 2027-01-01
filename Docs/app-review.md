# App Review

What to tell App Review about features a reviewer may ask about. Add the text to **App Review
Information → Notes** when a version with the feature is submitted.

## Unlocking an Omarchy desktop, and turning on SSH there

> Omarchy is a Linux desktop that users can share with MiniBook. If they turn on Show Windows, MiniBook
> signs in to that computer over SSH to list its windows.
>
> Unlock: while the windows show, MiniBook asks that computer whether its screen is locked, and if so offers
> to unlock it. When the user taps Unlock, MiniBook asks for the password they unlock that computer with, or
> uses the one they saved. It sends it over SSH to that computer only, whose own `unix_chkpwd` tool says
> whether it is right. If it is wrong, MiniBook doesn't type it. Otherwise it checks that the screen is still
> locked, types the password there, checks that once more and presses Return. If the second check fails,
> the user presses Return. After a wrong password it types nothing until the user taps Unlock again.
>
> SSH: it is off in a new Omarchy. If the user asks for windows or files and SSH doesn't answer, MiniBook
> offers to turn it on. It first shows the whole command and what it changes. The command is Omarchy's own,
> `omarchy-setup-security-sshd`, with the public half of this device's SSH key. Open Terminal opens a
> terminal there, and Enter Command types the command without pressing Return. The user reads it, presses
> Return and types their password. If SSH is on but doesn't know this device's key, MiniBook shows a command
> that adds it, and runs it when the user taps Add This iPhone.

## A Mac's Spaces on the Apps page

> With a Mac that has Remote Login turned on, the Apps page can show the Mac's Spaces and running
> apps. The user turns this on with Show Apps and signs in to their own Mac over SSH.
>
> MiniBook then runs a short script on that Mac with the `osascript` tool that comes with macOS. It
> reads which Spaces the Mac has, and the position and app of each window. It doesn't read window
> titles or contents, installs nothing, and leaves nothing running. It runs only while the page,
> the row of apps above another panel, or More is open, or once more to finish a tap made just before it closed. Tapping a Space sends the Mac's own
> Control-Left or Control-Right shortcut. With more than one display, the pointer first moves to the
> display that Space is on.
>
> macOS has no public API that lists Spaces, so the script calls three functions of the Mac's SkyLight
> framework: `CGSMainConnectionID`, `CGSCopyManagedDisplaySpaces` and
> `SLSCopyWindowsWithOptionsAndTags`. It also reads two of the Mac's settings, to know whether those
> shortcuts are on and whether switching to an app switches Spaces. All of this runs on the user's Mac.
> The iOS app contains the names only as the text of the script, and calls no private API on the iPhone
> or iPad. If they aren't available, the page shows only the Space on screen, which public APIs provide.
>
> MiniBook keeps the icons of a saved Mac's running apps on the iPhone or iPad, so that the page fills in
> at once next time. They are encrypted while the device is locked and left out of backups. They are deleted
> when the user deletes that Mac, changes its address or turns Show Apps off.
>
> With the running apps, MiniBook also reads the accent color chosen in the Mac's System Settings, and marks
> the current app and Space with it. The color is kept on the iPhone or iPad until the user
> deletes that Mac, changes its address or turns Show Apps off.
>
> The user can also add Move Left a Space and Move Right a Space to the toolbar. If the page hasn't
> already told MiniBook whether the Mac's shortcuts for these are on, tapping one makes MiniBook read
> only that setting, at most once per session, or again after it has told the user they are off. This
> happens only if the user has turned on Show Apps and is already signed in. It doesn't run the script
> above or call SkyLight.
>
> With Show Apps on and the user signed in, MiniBook also asks the Mac, with its own `ioreg` tool, whose
> session is on its screen and whether that is locked, so that it can offer to type the password the user
> saved for that Mac. It types there only when the user taps the offer and the Mac still says it is locked.
>
> To try it: open a Mac in MiniBook, choose the Apps page beside the keyboard and trackpad, tap Show
> Apps and sign in.

The rule most likely to come up is [2.5.1](https://developer.apple.com/app-store/review/guidelines/#software-requirements),
which allows only public APIs. Describe the feature as it is, and don't disguise the names.

### Leaving it out

If App Review objects, set `mapsMacSpaces` in [Package.swift](../Package.swift) to `false` and submit
again. The undocumented calls and settings are all in `MacSpacesScript.swift` and are then not compiled. The page
shows the Space on screen, buttons for the previous and next Space, and which apps have windows
elsewhere. Then run the tests, and check the archived app:

```
Scripts/test.sh --filter MacMap
strings -a <MiniBook.app>/MiniBook | grep -E 'SkyLight|CGSMain|CGSCopy|SLSCopy|symbolichotkeys|SymbolicHotKeys|AppleSpaces'
```

The second command should find nothing. UI tests of such an app need
`TEST_RUNNER_MINIBOOK_WITHOUT_SPACES=1`. Leave the paragraph about the three functions and two
settings, and the one about the toolbar, out of the notes above.

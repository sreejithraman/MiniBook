# App Review

What to tell App Review about features a reviewer may ask about. Add the text to **App Review
Information → Notes** when a version with the feature is submitted.

## A Mac's Spaces on the Apps page

> With a Mac that has Remote Login turned on, the Apps page can show the Mac's Spaces and running
> apps. The user turns this on with Show Apps and signs in to their own Mac over SSH.
>
> MiniBook then runs a short script on that Mac with the `osascript` tool that comes with macOS. It
> reads which Spaces the Mac has, and the position and app of each window. It doesn't read window
> titles or contents, installs nothing, and leaves nothing running. It runs only while the page is
> open.
>
> macOS has no public API that lists Spaces, so the script calls three functions of the Mac's SkyLight
> framework: `CGSMainConnectionID`, `CGSCopyManagedDisplaySpaces` and
> `SLSCopyWindowsWithOptionsAndTags`. They run on the user's Mac. The iOS app contains them only as
> the text of the script, and calls no private API on the iPhone or iPad. If they aren't available,
> the page shows only the Space on screen, which public APIs provide.
>
> To try it: open a Mac in MiniBook, choose the Apps page beside the keyboard and trackpad, tap Show
> Apps and sign in.

The rule most likely to come up is [2.5.1](https://developer.apple.com/app-store/review/guidelines/#software-requirements),
which allows only public APIs. Describe the feature as it is, and don't disguise the names.

### Leaving it out

If App Review objects, set `mapsMacSpaces` in [Package.swift](../Package.swift) to `false` and submit
again. The undocumented calls are all in `MacSpacesScript.swift` and are then not compiled. The page
shows the Space on screen, buttons for the previous and next Space, and which apps have windows
elsewhere. Then run the tests, and check the archived app:

```
Scripts/test.sh --filter MacMap
strings -a <MiniBook.app>/MiniBook | grep -E 'SkyLight|CGSMain|CGSCopy|SLSCopy'
```

The second command should find nothing. UI tests of such an app need
`TEST_RUNNER_MINIBOOK_WITHOUT_SPACES=1`. Leave out the paragraph about the three functions from the notes above.

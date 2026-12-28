# MiniBook on TestFlight

On `main`, [Build](../.github/workflows/build.yml) creates one unsigned iOS archive for iPhone and
iPad, runs the package tests and checks the laptop controls, Desktop Only and About in an iPhone
simulator. These steps run without Apple credentials. If GitHub never gives the iPhone checks a Mac,
[a pass on the owner's Mac](#when-github-has-no-mac-for-the-iphone-tests) can stand in for them.
[Pull request checks](testing.md#continuous-integration-and-releases) depend on the files changed.
Tags and pull requests cannot start delivery.

## Send a beta

With automatic delivery enabled, push to `main`. For another build of the current commit, use
**Actions → Build → Run workflow**, choose `main` and select **Send this build**. A manual run with
the box unchecked stops after building and testing.

```sh
gh workflow run build.yml --ref main -f testflight=true
```

The workflow reads the marketing version from `project.yml`. It assigns the run number plus three
as the build number, continuing above the last upstream build. Gaps are expected. The build number
in `project.yml` is for local development. Re-running a build keeps its number, which Apple accepts
once, so the upload job first reads GitHub's record of the earlier attempts. It refuses unless every
one of them ended without starting the upload.

When several changes land together, a push that `main` has already moved past
[starts no Mac job](testing.md#continuous-integration-and-releases) if the newer commit has a Build of
its own. A run that has started its jobs is never cancelled for a newer one.

Signing runs one build at a time. After testing, a superseded commit skips signing. The upload job
selects the Xcode the archive was built with, checks it and the archive's SHA-256, then signs that
same archive with a temporary keychain. If its runner lacks that Xcode, it stops before signing. It
checks the bundle ID, team, version, build number and entitlements before upload.
The notes job waits for that exact iOS build to finish processing and reads back its en-US notes.
It checks [Apple's internal testing state](https://developer.apple.com/documentation/appstoreconnectapi/internalbetastate)
and verifies automatic access for MiniBook Internal. Group membership is a separate step.

## When GitHub has no Mac for the iPhone tests

GitHub often cancels a Mac job after 15 minutes without starting it. The repository's owner can run the
same iPhone tests locally instead, on a commit that has been pushed:

```sh
Scripts/record-local-pass.sh [--phone <simulator udid> [--set <device set>]] [<commit>]
```

It runs the commit's own code as you, with your sign-ins in reach, so it takes only the head of a branch
in this repository. Read a contributor's changes before you put them on one.

It needs a stable Xcode 27.1 or later, and tests a clean checkout of that commit on an iPhone 17
simulator, with the same script as Build. Only
if every test passes does it put a status, `iPhone UI tests (local)`, on the commit. Build's
**Accept the iPhone UI tests** job reads it when its own iPhone job was lost. The upload then goes
ahead, and the run's summary says that it relies on a local run. Everything else must still pass on
GitHub. That includes the archive: [a local pass of it](testing.md#when-github-has-no-mac-for-a-pull-request)
counts only for a pull request. Because of the lost job, the run is marked as failed or cancelled even
after a good upload.

The local pass counts only if:

- **No Mac ever took the job.** GitHub's note on the job must say so for every attempt of the run that
  started it. If it was cancelled by someone, or GitHub can't tell, dispatch a fresh build. If it took a
  Mac and didn't pass, in this or any other build of the commit, no local pass counts for that commit. That
  includes a job someone cancelled partway, but not one stopped by a newer build of the same pull request.
  Fix the cause in a new commit, or dispatch a fresh build and let GitHub run the tests.
- **The source is the same.** The status must be on the commit being built, or on a parent with the
  same Git tree: a pull request that was up to date can be tested before it is merged. The rule above
  then holds for the builds of both commits.
- **The owner recorded it.** Pushing to this repository is enough to write a status, and a workflow can be
  given leave to, so only the owner's own account counts, and its newest status.

To withdraw a pass, record a newer status with the same context and another state. The upload job reads it
again just before it signs.

A build that is still waiting for a Mac reads the status once the wait ends. If it has already looked and
only the iPhone tests are missing, the restart after it ends starts only the job that looks. If the archive is
missing too, both Mac jobs start again. With the pass accepted, a restart repeats only the archive or upload
job that was lost.

When no restarts are left, do the same by hand: re-run **Accept the iPhone UI tests**, then the archive or
upload job if that is missing. **Re-run failed jobs** would wait for the iPhone tests again.

## What to Test

Each build's notes are made from the [changelog](../CHANGELOG.md) section for its version, so they
need no separate edit. They list what is new since the last beta testers received, then the standing
request in [TestFlight.txt](../App/TestFlight.txt), then the rest of that version. The oldest entries
give way to a link if the notes pass Apple's 4,000 characters. Keep each entry under 1,000.

A pull request that changes the app adds an entry at the top of the version's section: what people
will notice, in plain text, and what to try if that isn't obvious. The `checks` job fails without
one. For a change nobody will notice, put `Changelog: none` on its own line in the pull request
description. After editing the description, re-run the failed job.

`Scripts/changelog.py notes` previews the current version's notes. Add the version and the
[last beta's commit](#resolve-a-blocked-build) to see what the next build will list as new.

A new marketing version needs its own `## <version>` section at the top of the changelog.

## Configure a release environment

1. Register the explicit iOS app ID `world.sree.minibook`. Create an iOS record for
   **MiniBook: Remote Desktop** with primary language English (US) and SKU `minibook-ios`.
   [Check the identifiers before uploading](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information/).
   Register the App Group `group.world.sree.minibook` and the explicit app ID
   `world.sree.minibook.widgets` for the widget extension, and enable the App Group capability with
   that group on both app IDs. The app shares its saved computers' names with its widgets there.
   Make an App Store profile for each app ID with the distribution certificate, after the group is
   enabled; a profile made before lacks it, and signing stops with an explanation.
2. In TestFlight, create **MiniBook Internal** as an
   [internal group](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/)
   with automatic distribution and feedback enabled. Membership is managed in App Store Connect.
   The workflow sends no invitations, creates no public link and makes no App Review submission.
   Under **TestFlight → Additional → Test Information**, save the English (US)
   [test information](https://developer.apple.com/help/app-store-connect/test-a-beta-version/provide-test-information/)
   once. The notes job adds What to Test to each build, but the release API key may not be allowed
   to create this app-level record.
3. Create the GitHub environment `apple-release`. Under **Deployment branches and tags**, use
   **Selected branches and tags** with one branch rule for `main` and no tag rules. Only trusted
   maintainers should be able to land changes to `main`, including changes to release scripts.
4. Add the following **environment secrets**. Keep them out of repository secrets, the source tree,
   build artifacts and logs.

| Secret | Value |
| --- | --- |
| `APPLE_TEAM_ID` | Team on the distribution profile |
| `APPLE_API_ISSUER_ID`, `APPLE_API_KEY_ID` | App Store Connect team API key identifiers |
| `APPLE_API_PRIVATE_KEY` | Raw multiline PEM from the matching .p8 file |
| `IOS_DISTRIBUTION_CERTIFICATE_BASE64` | Base64 of a password-protected Apple Distribution .p12 including the private key |
| `IOS_DISTRIBUTION_CERTIFICATE_PASSWORD` | Password for that .p12 |
| `IOS_APP_STORE_PROFILE_BASE64` | Base64 of the App Store profile for this app and certificate |
| `IOS_WIDGETS_APP_STORE_PROFILE_BASE64` | Base64 of the App Store profile for `world.sree.minibook.widgets` and the same certificate |

5. Run Build once without delivery. After the checks pass, set the **repository variable**
   `MINIBOOK_BETA_DELIVERY_ENABLED` to `true`. Dispatch the first beta. Set the variable to
   `false` to stop new deliveries while keeping unsigned builds and tests running. An upload that
   has already started may still finish.

## Resolve a blocked build

- **A job that never got a machine.** GitHub cancels it after about 15 minutes, with no runner and
  no steps. [Restart unstarted jobs](../.github/workflows/restart.yml) runs the failed jobs again
  under the same build number, up to five times, while the build is the newest on `main`, its commit
  is still the head and no job ran and failed, apart from `test` or **Accept the iPhone UI tests**
  reporting a lost job. It leaves alone a build someone cancelled. To do the same by hand, choose
  **Re-run failed jobs**. Not **Re-run all jobs**, which archives again. If the iPhone tests passed
  locally, or could, see [the local pass](#when-github-has-no-mac-for-the-iphone-tests).
- **Failed tests.** Fix the reported cause, then dispatch a fresh build.
- **Failed signing or upload.** If the upload job says an earlier attempt may have used the build
  number, or can't tell, dispatch a fresh build. A signing runner without the archive's Xcode, which
  happens while GitHub updates its images, stops before the upload: re-run the failed jobs, or
  dispatch a fresh build if the archive's Xcode is gone.
- **Processing timeout or missing notes.** Re-run only the failed notes job. If that isn't possible,
  run `Scripts/testflight-notes.sh <version> <build> <commit of the last beta>` from the same commit
  with [asc](https://github.com/rorkai/App-Store-Connect-CLI) 7.18.0 authenticated. It never uploads
  another binary. The last beta is the one delivered before this build, whose run number is the
  build number minus three. This prints its commit:

  ```sh
  GITHUB_REPOSITORY=sreejithraman/MiniBook .github/scripts/last-beta.sh <run number>
  ```

  If it prints nothing, leave the commit out. Notes sent by hand aren't recorded on GitHub, so the
  next build lists the same entries as new again. If
  asc reports `failed to create TestFlight app localization for locale "en-US"`, save the English
  (US) test information as in [step 2](#configure-a-release-environment), then re-run only the
  failed notes job.
- **Missing compliance.** The publisher confirmed that MiniBook's current encryption use is
  exempt. [project.yml](../project.yml) sets `ITSAppUsesNonExemptEncryption` to `false` in the
  generated app Info.plist. Recheck [Apple's export compliance questions](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance)
  if the app's encryption or distribution territories change. For an already uploaded build,
  complete any required answers in App Store Connect and re-run only the failed notes job.

For a development device or an explicitly requested manual upload, see
[local signing](testing.md#continuous-integration-and-releases).

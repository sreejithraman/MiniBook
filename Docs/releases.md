# MiniBook releases

A tag such as `v1.2.0` identifies the exact source of the build people received on the App Store.
Each TestFlight build has its own number. Several builds can share one marketing version.

## Work on two versions

Use `main` for the version going to TestFlight. When work on the next version overlaps,
create `next/X.Y.Z` from `main`. For example, while testing 1.3.0 on `main`, start new
1.4.0 features from `origin/next/1.4.0`.

Target feature pull requests at `next/1.4.0`. Add visible changes under `## 1.4.0` in
[CHANGELOG.md](../CHANGELOG.md). Only `main` can deliver a beta.

Land 1.3.0 fixes and shared maintenance on `main`, then merge them forward by pull request
into `next/1.4.0`. Keep the newer marketing version and both changelog sections. Leave fixes
already documented under 1.3.0 there. If the forward merge adds no further user-visible
behaviour, put `Changelog: none` on its own line in the PR description. Document any
additional visible behaviour under 1.4.0.

Test the release candidate from the intended `main` commit. Keep the version, source and
test results together. A pass on diverging next-version code cannot establish that the release
candidate works. For a test-only Build, leave **Send this build** unchecked.

After 1.3.0 ships and is tagged, bring in the last fixes and open a pull request from
`next/1.4.0` to `main` when 1.4.0 is ready for TestFlight. Merging can upload a build.
Resume development on `main` after the merge.

## Choose a version

- Increment the patch for fixes, the minor for new features and the major for breaking changes.
  Reset the parts to the right to zero.
- On the branch for the new version, set `MARKETING_VERSION` in [project.yml](../project.yml) and
  add the matching heading at the top of the changelog. For a version-only pull request, put
  `Changelog: none` on its own line in the description.
- Leave `CURRENT_PROJECT_VERSION` alone. Build assigns the workflow run number plus three. A
  retry keeps that number. Record the source commit, run URL and build selected in App Store Connect.

## TestFlight

[Build](../.github/workflows/build.yml) creates an unsigned archive and runs package tests
on `main`. A separate job checks the app on an iPhone simulator.
[Pull request checks](testing.md#continuous-integration-and-releases)
depend on the files changed. Tags and pull requests cannot start delivery.

### Send a beta

With automatic delivery enabled, a push to `main` already requests a beta. Check existing runs
for that exact commit before starting another. For a requested fresh beta, choose
**Actions → Build → Run workflow**, select `main` and check **Send this build**.

A push that `main` has already moved past starts no Mac job if the newer commit has a Build of its own.
A running build is never cancelled for a newer one.

Signing runs one build at a time. A superseded commit skips signing. The upload job checks
the archive's SHA-256 and Xcode version, then signs that archive with a temporary keychain.
A retry can upload only if every earlier attempt is known to have stopped before upload.

The notes job waits for that exact iOS build to finish processing and reads back its en-US
notes. It checks [Apple's internal testing state](https://developer.apple.com/documentation/appstoreconnectapi/internalbetastate)
and verifies automatic access for MiniBook Internal. Group membership is a separate step.

## When GitHub has no Mac for the iPhone tests

For a local check alone, use the [iPhone test runner](../.github/scripts/iphone-tests.sh)
on the assigned simulator. **Recording a pass publishes a GitHub status and can enable an
upload.** The repository owner can record one for a pushed branch head after reviewing the
code, which runs with access to the owner's sign-ins.

```sh
Scripts/record-local-pass.sh --phone <iPhone 17 simulator udid> [--set <device set>] <commit>
```

Use the assigned booted iPhone on a shared Mac and a stable Xcode 27.1 or later. The script
runs Build's tests in a clean checkout. It posts `iPhone UI tests (local)` only after verifying every test passed.
[Build's acceptance check](../.github/scripts/check-local-pass.sh) requires all of the following.

- Wherever the iPhone job took a Mac, in any Build of the commit, it passed. After a failure or a
  job stopped partway, use a new commit or let GitHub run the tests in a fresh build. Why a job never
  got a Mac doesn't matter. Uncertain history is refused.
- The status covers the commit being built or a parent with the identical Git tree.
  Builds of that parent then count too.
- The owner's newest status passes. To withdraw it, record a newer status in the same
  context with another state. The upload job checks again before signing.

Everything else must pass on GitHub, including the archive. Once the wait ends, **Accept the
iPhone UI tests** reads the status. The overall run can still show failure or cancellation after delivery.
If automatic restarts run out, re-run the acceptance job first, then a missing archive or
upload job. Re-running all failed jobs would wait for the iPhone again.

## When GitHub has no Mac for the upload

Once the newest Build of `main` has ended with only Mac jobs missing, sign its build here. The first
command uploads nothing.

```sh
Scripts/local-testflight.sh <run id>
Scripts/local-testflight.sh --upload <build number> <run id>
```

**An upload uses up the build number, even if it fails.**

## What to Test

The PR check looks for a new entry under the project's marketing version. When the previous
beta is known, the notes instead collect new entries across all versions so a forwarded fix
can appear once without duplicating its entry. The standing request in
[TestFlight.txt](../App/TestFlight.txt) follows, then the rest of the current version.
Without a previous beta, only the current section supplies entries. The oldest entries give
way to a link if the notes pass Apple's 4,000 characters. Keep each entry under 1,000.

A pull request that changes the app adds an entry at the top of the version's section. Describe what
people will notice in plain text and what to try if that isn't obvious. The `checks` job fails without
one. For a change nobody will notice, put `Changelog: none` on its own line in the pull request
description. After editing the description, re-run the failed job.

`Scripts/changelog.py notes` previews the current version's notes. Add the version and the
[last beta's commit](#resolve-a-blocked-build) to see what the next build will list as new.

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
4. Set the **environment secrets** named by the upload and notes jobs in Build. Use the team
   ID, App Store Connect API issuer and key IDs, raw multiline PEM key, base64 distribution
   certificate and both base64 App Store profiles. Supply the certificate password separately.
   Keep them out of repository secrets, the source tree, build artefacts and logs.
5. Run Build once without delivery. After the checks pass and delivery is authorised, set the
   repository variable `MINIBOOK_BETA_DELIVERY_ENABLED` to `true`. Set it to
   `false` to stop new deliveries while keeping unsigned builds and tests running. An upload that
   has already started may still finish.

## Resolve a blocked build

Check whether signing ran, Apple accepted the binary and the notes job verified processing.
A green run can skip delivery, and a failed run can still upload after a local iPhone pass.
Never upload an accepted binary again.

- **A job that never got a machine.** GitHub cancels it after about 15 minutes, with no runner and
  no steps. [Restart unstarted jobs](../.github/workflows/restart.yml) runs the failed jobs again
  under the same build number, up to five times, while the build is the newest on `main`, its commit
  is still the head and no job ran and failed, apart from `test` or **Accept the iPhone UI tests**
  reporting a lost job. It leaves alone a build someone cancelled. To do the same by hand, choose
  **Re-run failed jobs**. Re-running all jobs archives again. If the iPhone tests passed
  locally, or could, see [the local pass](#when-github-has-no-mac-for-the-iphone-tests).
- **Failed tests.** Fix the reported cause, then dispatch a fresh build.
- **Failed signing or upload.** If the upload job says an earlier attempt may have used the build
  number, or can't tell, dispatch a fresh build. A signing runner without the archive's Xcode, which
  happens while GitHub updates its images, stops before the upload: re-run the failed jobs, or
  dispatch a fresh build if the archive's Xcode is gone.
- **Processing timeout or missing notes.** Re-run only the failed notes job. If that isn't possible,
  run `Scripts/testflight-notes.sh <version> <build> <commit of the last beta>` from the same commit
  with [asc](https://github.com/rorkai/App-Store-Connect-CLI) 7.18.0 authenticated. It never uploads
  another binary. Use the current build number minus three as the run number below.
  The helper finds the previous build whose notes reached testers.

  ```sh
  GITHUB_REPOSITORY=sreejithraman/MiniBook .github/scripts/last-beta.sh <run number>
  ```

  If it prints nothing, leave the commit out. Notes sent by hand aren't recorded on GitHub, so the
  next build lists the same entries as new again. If
  asc reports `failed to create TestFlight app localization for locale "en-US"`, save the English
  (US) test information in the [release environment](#configure-a-release-environment), then
  re-run only the failed notes job.
- **Missing compliance.** The publisher confirmed that MiniBook's current encryption use is
  exempt. [project.yml](../project.yml) sets `ITSAppUsesNonExemptEncryption` to `false` in the
  generated app Info.plist. Recheck [Apple's export compliance questions](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance)
  if the app's encryption or distribution territories change. For an already uploaded build,
  complete any required answers in App Store Connect and re-run only the failed notes job.

## Manual upload

Only for an explicitly requested upload outside CI, use the tested `MiniBook.xcarchive`
artifact of a `main` Build dispatched with delivery unchecked. A restart of that run cannot
upload it. GitHub has no record of a separate local upload.

Compare the ZIP's SHA-256, version and build with the run summary. Use the
[local signing settings](testing.md#local-settings) and matching distribution certificate.
Run `Scripts/sign-archive.sh check upload` before `Scripts/sign-archive.sh upload <archive>`.
Keep the receipt private. Send the notes from the same commit using the processing recovery
instructions above. Verify the exact build, compliance, en-US notes and MiniBook Internal access.

## Prepare a release

After [App Review](app-review.md), confirm the version is live on the App Store. Match Apple's
selected iOS build to the Build run on `main`, including the upload and processing jobs. Read
the version and changelog at the shipped commit, even if development has moved on.

Check for a successful run and any conflicting remote tag. On `next/1.4.0`,
`Scripts/prepare_release.py <version> <numeric GitHub run ID>` performs these checks and
prints a Markdown draft using Git, Python 3 and an authenticated `asc` CLI. Review the
notes for users and include a comparison with the previous shipped tag.

If CI cannot prove delivery, verify the archive's source commit, version and build against the
upload receipt and Apple's selected build. This includes manual uploads and runs marked failed
after an accepted local test pass. A matching build number alone is insufficient. Stop if the
evidence disagrees or is incomplete.

## Publish with approval

Get explicit approval for the tag and GitHub release. Create an annotated `vX.Y.Z` tag at the
verified commit, including the build number and delivery reference in its message. Push only that
tag and verify that the remote tag resolves to the same commit. If a tag already exists, reuse it
only when it points to that commit. Never move a published tag.

Publish the reviewed notes as a GitHub release against the verified tag. Keep archives, symbols
and private receipts out of the release. Leave inherited tags and `native-*` dependency tags alone.

## Release history

| Version | Build | Source | Delivery |
| --- | ---: | --- | --- |
| [1.2.0](https://github.com/sreejithraman/MiniBook/releases/tag/v1.2.0) | 329 | `5678efa` | Manual upload after [CI cancellation](https://github.com/sreejithraman/MiniBook/actions/runs/51376764214). The original lightweight tag stays in place. |
| [1.1.0](https://github.com/sreejithraman/MiniBook/tree/v1.1.0) | 144 | `601449f` | [Build run](https://github.com/sreejithraman/MiniBook/actions/runs/50562042005). The annotated tag was added after release. |

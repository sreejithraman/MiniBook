# MiniBook releases

A tag such as `v1.2.0` identifies the exact source of the build people received on the App Store.
Each TestFlight build has its own number. Several builds can share one marketing version.

## Work on two versions

Use `main` for the version going to [TestFlight](testflight.md). When the next version needs to start
before the current one ships, create `next/X.Y.Z` from `main`. For example, while 1.3.0 is on
`main`, start a 1.4.0 feature with:

```sh
git fetch origin
git switch -c feat/my-feature origin/next/1.4.0
```

Target the pull request at **`next/1.4.0`**. Add visible changes under `## 1.4.0` in
[CHANGELOG.md](../CHANGELOG.md). Pull requests run checks. Only `main` can deliver a beta.

Keep 1.3.0 fixes on `main` and merge them forward by pull request into `next/1.4.0`. Keep the
newer marketing version and both changelog sections. After 1.3.0 ships and is tagged, bring in
the last fixes and open a pull request from `next/1.4.0` to `main` when 1.4.0 is ready for
TestFlight. Merging can upload a build. Resume development on `main` after the merge.

## Choose a version

- Increment the patch for fixes, the minor for new features and the major for breaking changes.
  Reset the parts to the right to zero.
- On the branch for the new version, set `MARKETING_VERSION` in [project.yml](../project.yml) and
  add the matching heading at the top of the changelog. For a version-only pull request, put
  `Changelog: none` on its own line in the description.
- Leave `CURRENT_PROJECT_VERSION` alone. Build assigns the workflow run number plus three. A
  retry keeps that number. Record the source commit, run URL and build selected in App Store Connect.

## Prepare a release

After [App Review](app-review.md), confirm the version is live on the App Store. From a checkout
with Python 3, Git and an authenticated `asc` CLI, supply the version and the numeric ID at the end
of the GitHub Actions run URL. This example checks MiniBook 1.1.0:

```sh
git fetch origin main
Scripts/prepare_release.py 1.1.0 50562042005
```

The command only prints a Markdown draft. It matches Apple's selected build to a successful
Build run on `main`, checks the upload and processing jobs, reads the version and changelog at
that commit and checks the remote tag. Review the notes for users and include a comparison
with the previous shipped tag.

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

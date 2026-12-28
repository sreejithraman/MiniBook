---
name: release
description: Prepare a MiniBook version, test a release candidate, deliver or diagnose an internal TestFlight beta, or verify a shipped App Store build for release notes and tagging. Excludes local Dev installs and store artwork.
---

# MiniBook releases

Identify the requested milestone, repository, version and source commit using the
[release guide](../../../Docs/releases.md). Stop at that milestone. Testing or drafting notes
doesn't authorise a push, upload, invitation, public link, submission, tag or GitHub release.
Use the host's approved signing and credential tools. Keep credentials and receipts private.

- **Version preparation.** Check the target branch and matching changelog section. Change the
  marketing version only when requested. Regenerate after project changes, preview What to Test
  and leave the local build number alone.
- **Release testing.** Test the intended revision of `main`, separately from next-version work.
  Look for an existing Build run first. A test-only dispatch leaves delivery unchecked. Recording
  a local iPhone pass publishes a status that can enable delivery and requires authorisation.
- **Beta delivery or diagnosis.** Verify the current remote `main` head, release environment
  restrictions, secret names and delivery switch. Leave delivery disabled unless enabling it
  was authorised. Check the actual upload and notes jobs even on failed or cancelled runs.
  Retry missing notes on their own. Follow the recovery guide before requesting another build.
  Never resubmit an accepted binary. Only sign locally for an authorised manual upload.
- **Shipped release.** Match the build Apple selected to its source and delivery evidence.
  Draft from that commit. Stop on incomplete or conflicting evidence. Get explicit approval
  before tagging or publishing and never move a published tag.

Report the source, version, checks and gaps. For delivery include the run link, build number,
processing and compliance state, verified notes and internal group availability. For a shipped
release identify the verified tag target and distinguish a draft from a published release.

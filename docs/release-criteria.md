# Release checklist

Copy the relevant checks into the release record. Record build, commit, devices, OS versions, test evidence, outstanding risks and the person making the release decision. Mark untested items explicitly.

## Every app change

- [ ] Link the issue, describe user-visible behavior and include regression coverage. Follow the [version and changelog rules](../README.md#contributing-and-releases).
- [ ] Confirm core and SSH tests, simulator build and automated QA pass on the proposed commit.
- [ ] Run the affected [QA flows](qa-flows/README.md). Record physical-device results for device-dependent changes, including discovery and hardware input.
- [ ] For interaction changes, check [usability](design-principles.md) and compare [performance](performance-standards.md). For trust or data changes, record [security evidence](security-model.md).

## Before a TestFlight rollout

- [ ] Test a fresh install and upgrade from the previous distributed build using synthetic saved computers. Verify credentials, history, group membership and recovery after interruption.
- [ ] Exercise a failed connection, cancellation, retry, backgrounding and an interrupted network. Verify no unintended input or lost data.
- [ ] Verify the build number, version, signing, release notes and export compliance answers. Name the last known good build and how to halt distribution and deliver a corrective build.
- [ ] Hold the rollout for unresolved credential exposure, unintended remote actions, data loss, repeatable launch crashes or a broken primary connection flow.

## Before public beta and 1.0

- [ ] Confirm a working private reporting channel and support contact. Review transport protection, dependency revisions, privacy disclosures and independent assessment findings. Resolve release blockers.
- [ ] Cover the oldest supported and a current OS, iPhone and iPad, local and remote routes, large text, VoiceOver, external keyboard and pointer, and sustained sessions.
- [ ] Observe first-time users connecting, controlling and recovering without coaching. Record blockers, failed attempts and fixes.
- [ ] Agree on measured performance and stability thresholds before expansion. Record sample size and observation window alongside crash-free sessions, failed connections and input errors. Treat missing evidence as unknown.
- [ ] Expand in cohorts. Pause on a blocker or a reproducible regression against agreed limits. Re-test the corrective build before expansion.

## SSH readiness for 1.0

- [ ] Verify password and private-key login against macOS and Linux SSH servers on physical iPhone and iPad devices. Cover terminal-only computers and computers with both services enabled.
- [ ] Import a passphrase-protected key. Verify device-local Keychain storage, failed replacement, deletion and upgrade without exposing secrets or changing Screen credentials.
- [ ] Verify the server before user authentication. Reject changed host keys and stop on cancellation without silently switching authentication methods.
- [ ] Interrupt and reconnect a session. Identify a fresh shell and confirm no commands are replayed.
- [ ] Record independent security review of SSH trust and credential handling and resolve blockers. Keep sensitive findings private.

SFTP, persistent shells, SSH tunnels and advanced authentication are not prerequisites unless the security review identifies a release blocker.

## Decision record

Record the decision (ship, hold or restrict the cohort), evidence links, exceptions with owners, next review date and recovery plan. Keep confidential findings in private reports.

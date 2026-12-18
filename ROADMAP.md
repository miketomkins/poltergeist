# Poltergeist roadmap

Open a computer, get useful work done and return to it after an interruption. Keep those three actions fast and predictable on both iPhone and iPad. Preserve direct access without requiring a Poltergeist account, relay or desktop agent.

[What ships today](CHANGELOG.md) · [Open work](https://github.com/miketomkins/poltergeist/issues) · [Release checklist](docs/release-criteria.md)

## Now

**0.9.x | Trust and correctness.** Before expanding the beta, review how connections establish trust, make saving credentials deliberate, verify Observe mode, and test recovery when local storage is unavailable. Start with [authentication policy #28](https://github.com/miketomkins/poltergeist/issues/28). Keep sensitive reports [private](SECURITY.md).

Exit when a fresh installation and an upgrade both pass the trust, privacy and data recovery checks in the release checklist. Document any remaining transport limitations in the connection flow.

**Measure in parallel.** Repeat the [motion study #42](https://github.com/miketomkins/poltergeist/issues/42) on the current build. Publish a sanitized [benchmark record](docs/performance-standards.md) before selecting a rendering or protocol change.

## Next

| Candidate | User outcome | Evidence to move on |
| --- | --- | --- |
| 0.10 | Taps feel immediate, scrolling stays controllable and dragging looks smoother. | Compare input latency, click accuracy and delivered frames against the baseline. Evaluate quality controls from [#14](https://github.com/miketomkins/poltergeist/issues/14) only where the server supports them. |
| 0.11 | Open a saved screen or terminal in one action. Find or try an unfamiliar host easily. Sign in to key-only servers with a saved SSH key. | Test first connection, search and Quick Connect with new users. Evaluate [#10](https://github.com/miketomkins/poltergeist/issues/10) before adding tabs. |
| 0.12 | Resume work after switching apps or networks. | Restore a valid viewport, respect cancellation and repeat trust checks. Distinguish a new SSH shell from a resumed session. |

### [SSH access and continuity #91](https://github.com/miketomkins/poltergeist/issues/91)

- **0.11:** Verify [key-only login #92](https://github.com/miketomkins/poltergeist/issues/92) with a [passphrase-protected key imported from Files #93](https://github.com/miketomkins/poltergeist/issues/93) and [selected per computer #94](https://github.com/miketomkins/poltergeist/issues/94). Confirm password login still works after upgrade. Offer [local generation and public-key sharing #95](https://github.com/miketomkins/poltergeist/issues/95) separately.
- **0.12:** Test [safe reconnection #96](https://github.com/miketomkins/poltergeist/issues/96) without replaying commands. Compare fresh shells with [opt-in tmux recovery #97](https://github.com/miketomkins/poltergeist/issues/97) before committing to persistence.

## Later

- **0.13**. Explore [SFTP transfers #98](https://github.com/miketomkins/poltergeist/issues/98) and [Screen Sharing over SSH #99](https://github.com/miketomkins/poltergeist/issues/99). Bring the tunnel decision forward if required by [transport review #58](https://github.com/miketomkins/poltergeist/issues/58). Keep private keys out of optional [iCloud sync #43](https://github.com/miketomkins/poltergeist/issues/43). Review migration, conflicts, deletion and credential consent before shipping sync.
- **0.14**. Expand TestFlight in stages after independent security review, device and accessibility testing, and a rehearsal of support and recovery procedures.
- **1.0**. Decide on general availability using the [release criteria](docs/release-criteria.md). Record unresolved limitations in the release notes.

Versions describe proposed sequencing. Research may end with a documented limitation. At each release, move delivered work into the changelog, revisit the next outcome and link any new tracking issues here.

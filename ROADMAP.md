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
| 0.11 | Open a saved screen or terminal in one action. Find or try an unfamiliar host easily. | Test first connection, search and Quick Connect with new users. Evaluate [#10](https://github.com/miketomkins/poltergeist/issues/10) before adding tabs. |
| 0.12 | Resume work after switching apps or networks. | Restore a valid viewport, respect cancellation and repeat trust checks. Clearly identify a new SSH shell. |

## Later

- **0.13**. Explore SSH keys, persistent shells and optional [iCloud sync #43](https://github.com/miketomkins/poltergeist/issues/43). Review migration, conflicts, deletion and credential consent before shipping sync.
- **0.14**. Expand TestFlight in stages after independent security review, device and accessibility testing, and a rehearsal of support and recovery procedures.
- **1.0**. Decide on general availability using the [release criteria](docs/release-criteria.md). Record unresolved limitations in the release notes.

Versions describe proposed sequencing. Research may end with a documented limitation. At each release, move delivered work into the changelog, revisit the next outcome and link any new tracking issues here.

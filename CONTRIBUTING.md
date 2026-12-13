# Contributing to Poltergeist

Open a [bug report, feature request or research proposal](https://github.com/miketomkins/poltergeist/issues/new/choose). Check for [existing work](https://github.com/miketomkins/poltergeist/issues) first. Use synthetic examples. For security concerns, contact the developer through TestFlight or request a private contact without posting details.

## Triage

1. Identify the user task and the smallest independently verifiable result. Attach related issues and preserve existing decisions. For research, define the question, comparison and stopping rule before starting.
2. Select one priority and relevant areas. Use the [milestone](https://github.com/miketomkins/poltergeist/milestones) for the intended release. Keep any release label aligned when rescheduling. Leave unscheduled work without a milestone.
3. Keep `builder-hold` on work awaiting triage. Only a maintainer should lift it when implementation is intended. A milestone or priority alone does not authorize automation. Keep existing approval and mockup decisions intact.
4. Track unstarted work in Todo. Move active work to In Progress and link the PR. Close when verification is recorded and the fix merges, or when the research decision is documented. Use the changelog to confirm what actually shipped.

| Priority | When to use it |
| --- | --- |
| P0 | Blocks wider rollout, covers a serious trust or data risk, or prevents the primary task |
| P1 | Substantial impairment to a common task or a critical measurement needed to guide the next release |
| P2 | Important improvement with a workable alternative |
| P3 | Refinement or exploration that can wait |

Use area labels such as `input`, `rendering`, `vnc`, `ssh`, `storage`, `privacy` and `accessibility` to identify expertise. Mark physical checks with `needs-device-testing`. Reserve `research` for investigations whose result may be a decision to leave behavior unchanged.

## First work to review

- [Trust and correctness](https://github.com/miketomkins/poltergeist/milestone/1). Review [#28](https://github.com/miketomkins/poltergeist/issues/28) and [#58](https://github.com/miketomkins/poltergeist/issues/58) before broadening TestFlight.
- [Responsiveness](https://github.com/miketomkins/poltergeist/milestone/2). Use [#66](https://github.com/miketomkins/poltergeist/issues/66) to reproduce [#42](https://github.com/miketomkins/poltergeist/issues/42) and [#68](https://github.com/miketomkins/poltergeist/issues/68) to establish a baseline before judging [#67](https://github.com/miketomkins/poltergeist/issues/67).
- [Effortless access](https://github.com/miketomkins/poltergeist/milestone/3). Use [#60](https://github.com/miketomkins/poltergeist/issues/60) to guide [#77](https://github.com/miketomkins/poltergeist/issues/77). Record findings from [#83](https://github.com/miketomkins/poltergeist/issues/83) before deciding on tabs in [#10](https://github.com/miketomkins/poltergeist/issues/10).

## Submit a change

Follow the [branch, version and release rules](README.md#contributing-and-releases). Use the [PR template](.github/pull_request_template.md), include a closing reference and distinguish CI from real-device verification. Link the relevant [QA flow](docs/qa-flows/README.md) or add a reproducible check. Keep reports free of credentials, real desktops and private network details.

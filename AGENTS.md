# Working on Poltergeist

Read the [roadmap](ROADMAP.md) and [architecture](docs/architecture.md). Follow the issue's acceptance criteria. A proposed milestone or research idea alone does not authorize a feature or a release.

## Before editing

- Check the working tree and preserve unrelated changes. Use the existing issue and a focused feature or fix branch off main. Follow [contribution rules](README.md#contributing-and-releases).
- Keep sensitive findings [private](SECURITY.md). Use synthetic data in tests, screenshots and logs.
- Inspect current Swift declarations before changing a cross-module interface. Keep RoyalVNCKit in App/Session and Citadel in PoltergeistSSH. Keep PoltergeistCore independent of UIKit and SwiftUI.
- Edit project.yml for project settings. Regenerate with XcodeGen. Generated Xcode files stay out of git.

## Verify and hand off

- Run `swift test --package-path Packages/PoltergeistCore` for core changes. Use the [CI workflow](.github/workflows/ci.yml) for SSH fixtures and simulator build commands. The simulator QA script erases its target. Use a designated disposable simulator only.
- Cover changed behavior with the relevant [QA flows](docs/qa-flows/README.md). Distinguish local results, CI, device evidence and checks still outstanding.
- Compare performance claims using the [benchmark procedure](docs/performance-standards.md). Check [trust boundaries](docs/security-model.md) when changing credentials, input, storage or transport.
- For app changes, bump the marketing version and link the issue under Unreleased. Follow the [PR template](.github/pull_request_template.md) and [release checklist](docs/release-criteria.md). Keep implementation, merge and distribution separate decisions.

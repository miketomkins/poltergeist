# Changelog

All notable changes to Poltergeist are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Each heading is the app version (`MARKETING_VERSION`) shipped to TestFlight; the build number in TestFlight is the UTC time of the upload.

## [Unreleased]

### Added
- Library card grid: each saved Mac shows its last frame (or a gradient if it has never connected), with a Grid/List layout and Name, Last Connected, Connection Count or Custom Order sorting that persist across launches. The connecting screen now shows the blurred last frame ([#6](https://github.com/miketomkins/poltergeist/issues/6)).

### Changed
- Connecting screen shows the Mac's name, a progress ring, the connection status and a Cancel pill; empty states share one short pattern, and Screen Sharing setup moved to a help sheet ([#9](https://github.com/miketomkins/poltergeist/issues/9)).
- Connection editor and sign-in sheet restyled with grouped icon rows and round close and confirm buttons ([#8](https://github.com/miketomkins/poltergeist/issues/8)).

## [0.1.0] - 2026-12-03

First TestFlight build (0.1.0, build 202612040109).

### Added
- Library of saved screens with groups, plus Bonjour discovery of Macs on the local network.
- Remote session against the stock macOS Screen Sharing server: Touch and Trackpad modes, on-screen and hardware keyboard, modifier keys, plain text clipboard, observe-only.
- Floating radial toolbar with a docked fallback.
- App icon and logo.

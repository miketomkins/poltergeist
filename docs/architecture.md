# Poltergeist architecture

The app runs on iOS and iPadOS 17 or later. A saved computer can offer Screen Sharing, Terminal or both. The two services have separate transports and lifecycles. Neither requires a Poltergeist backend.

## From the library to a live session

1. [LibraryView](../App/Library/LibraryView.swift) combines saved computers with local Screen Sharing services from [BonjourBrowser](../App/Discovery/BonjourBrowser.swift). A Nearby connection may be temporary. A terminal-only card opens SSH directly.
2. [SessionView](../App/Session/SessionView.swift) presents Screen Sharing. [RemoteSession](../App/Session/RemoteSession.swift) bridges RoyalVNCKit callbacks to the main actor and tracks connection attempts. [FramebufferView](../App/Session/FramebufferView.swift) handles UIKit input and display layers. High-frequency image changes bypass SwiftUI observation.
3. [TerminalSession](../App/Terminal/TerminalSession.swift) handles SSH trust prompts, login and reconnect. [PoltergeistSSH](../Packages/PoltergeistSSH/Sources/PoltergeistSSH/SSHTerminal.swift) wraps Citadel. Each connection offers exactly one sign-in method, a password or an Ed25519 [key](../Packages/PoltergeistSSH/Sources/PoltergeistSSH/SSHKey.swift), only after the server key is trusted. A rejected key never falls back to a password. [TerminalHostView](../App/Terminal/TerminalHostView.swift) integrates SwiftTerm.
4. Both flows record successful connections in the library. A background grace period permits short interruptions. A new SSH connection opens a new shell.

## State and privacy

[PoltergeistCore](../Packages/PoltergeistCore) contains the models, storage, input mapping, viewport math and trust decisions. [Models.swift](../Packages/PoltergeistCore/Sources/PoltergeistCore/Models.swift) defines the current Codable schema and defaults for older records.

- [LibraryStore](../Packages/PoltergeistCore/Sources/PoltergeistCore/LibraryStore.swift) writes computers and groups to library.json in Application Support. Thumbnails are separate files keyed by computer ID.
- [SSH keys](../Packages/PoltergeistCore/Sources/PoltergeistCore/SSHKeys.swift) keep private bytes in a separate Keychain service and names and public keys in the library. [SSHKeysView](../App/Keys/SSHKeysView.swift) imports and manages them. A computer refers to its Terminal key by public key (`SavedScreen.sshIdentityKey`); `TerminalSession` resolves it at connect time and stops, rather than asking for a password, when the key is missing.
- [Credentials](../Packages/PoltergeistCore/Sources/PoltergeistCore/Credentials.swift) stores passwords in the Keychain. The same username can share an item across services. A separate SSH username has its own item.
- The [security model](security-model.md) explains the limits of VNC address checks, SSH host verification and transport protection.

## Build and verification

[XcodeGen configuration](../project.yml) defines the app and pins the RoyalVNCKit fork and SwiftTerm. [PoltergeistSSH's manifest](../Packages/PoltergeistSSH/Package.swift) defines its transport dependencies. [CI](../.github/workflows/ci.yml) runs package tests, a simulator build and an end-to-end input check. See the [QA guide](qa-flows/README.md) for manual coverage.

The [original contracts](contracts.md) preserve early design decisions. The [roadmap](../ROADMAP.md) describes proposed changes.

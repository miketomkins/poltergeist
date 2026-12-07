# Architecture: Poltergeist

Scoped on 2026-12-03: personal use, not a commercial product. An iPhone and iPad client for the stock macOS Screen Sharing server, reached over the LAN or Tailscale. No host software, no account backend, no paywall.

## Stack

| layer | choice | why |
| --- | --- | --- |
| app | SwiftUI on iOS and iPadOS 17, UIKit for the framebuffer view | gestures, hardware keyboard and pointer input need UIKit; everything else is forms and lists |
| protocol engine | RoyalVNCKit (MIT), from the fork [miketomkins/royalvnc](https://github.com/miketomkins/royalvnc), pinned by exact revision in `project.yml` | implements RFB plus Apple Remote Desktop authentication, so no protocol reverse engineering. Upstream was archived on 2026-10-05, so Poltergeist depends on its own fork and wraps it behind `RemoteSession` so it can still be replaced |
| core logic | local Swift package `PoltergeistCore` | models, persistence, keysyms, modifier latching, viewport and trackpad math, all unit testable without a device |
| persistence | one JSON file in Application Support | two small tables; a database would be overhead |
| secrets | iOS Keychain, generic password per screen | passwords never touch the JSON file |
| discovery | Network.framework `NWBrowser` for `_rfb._tcp` | what macOS Screen Sharing advertises |
| remote access | Tailscale, used as plain hostnames | already on every device; WireGuard encrypts the path, which removes the SSH tunnel work |
| project | XcodeGen `project.yml` | no hand-edited .xcodeproj in git |
| CI | GitHub Actions, macOS runner | `swift test` for the core, `xcodebuild` simulator build for the app. This is the only place the code compiles outside your Mac |

## Schema

No SQL. Two Codable records in `library.json`, plus Keychain items.

```
SavedScreen   id, name, host, port (5900), os, username, groupID?, controlMode, observeOnly, lastConnectedAt?, sortIndex
ScreenGroup   id, name, sortIndex
Keychain      service com.miketomkins.poltergeist, account = SavedScreen.id, value = password
```

Rules: deleting a group ungroups its screens; deleting a screen deletes its Keychain item; a corrupt library file is moved to `library.json.bak` and the app starts empty. Exact Swift signatures are in `docs/contracts.md`.

## API

There is no server. The equivalent is the module boundary:

| surface | what it does | flow |
| --- | --- | --- |
| `LibraryStore` | upsert, delete, group, markConnected | F02 |
| `CredentialStore` | read and write a password per screen | F01, F02 |
| `BonjourBrowser` | publish nearby hosts and permission state | F01 |
| `SessionView(screen:credentials:onClose:)` | the whole remote session, including the credential prompt | F01, F04 |
| `RemoteSession` | connect, state, framebuffer, pointer, keys, clipboard | F04 |

Wire protocol: RFB (RFC 6143) to port 5900, Apple Remote Desktop auth for Macs, VNC password auth for everything else.

## The parts that bite

- Nothing has been compiled yet. The build machine is Linux with no Swift toolchain. CI on a macOS runner or the first Xcode build is the first compile, so expect a round of fixes.
- Quality ceiling. Standard Screen Sharing is VNC-grade: no audio, no HEVC, laggy for video. That is the accepted trade for no host software.
- Encryption. The pinned RoyalVNCKit opens a plain TCP socket (`NWParameters(tls: nil, …)`) and implements no session cipher: no TLS, VeNCrypt or RSA-AES security type. Its only crypto is in the handshake (DES challenge/response for VNC password auth, AES-128-ECB for the Apple Remote Desktop credential blob over an unauthenticated Diffie-Hellman exchange). Everything after login, including the screen, keystrokes and clipboard, is plaintext, and an active man-in-the-middle can capture the Mac password and inject input. Use it on a trusted LAN or over Tailscale only; never forward port 5900 to the internet.
- Keyboard mapping. Command and Option map to Super and Alt keysyms for macOS hosts; international layouts are the usual source of bugs.
- Local Network permission. Bonjour fails silently when denied; the Library needs a visible denied state.
- Reconnect. iOS suspends sockets in the background; the session must fail cleanly and reconnect on return.
- Archived dependency. RoyalVNCKit will not get fixes upstream, so Poltergeist depends on the fork [miketomkins/royalvnc](https://github.com/miketomkins/royalvnc) (MIT license and Royal Apps attribution kept). Fork policy: `project.yml` always pins an exact fork revision, never a branch; the first pin is the unchanged upstream revision `090b96e`; engine fixes (for example security-type policy or clipboard behavior) are committed to the fork, and each Poltergeist PR that moves the pin links the fork commits it picks up.
- Retina framebuffers. A 5K Mac sends a lot of pixels; full-frame CGImage redraws may need to become region updates or Metal later.

## Build order

1. Vertical slice (this pass): S01 Library with saved screens and Nearby, S02 editor, S05 credential prompt, S06 connecting, S08 session with Touch and Trackpad modes, docked toolbar, plain text clipboard.
2. Remaining must rows: nothing else is must after the rescope; payments and SSH dropped out.
3. Should rows next: display selection (S10), shared or private session choice (S07), Curtain Mode, adaptive quality, app lock, iCloud sync, URL scheme, multiple windows on iPad.
4. Could rows: floating and carousel toolbars, toolbar customisation, widgets and Shortcuts, Pencil, file transfer, macOS and visionOS targets.
5. Later, if standard quality is not enough: a small Mac host agent (ScreenCaptureKit plus VideoToolbox) behind the same `RemoteSession` interface.

Out of scope: hosted connection broker, remote-support links, Windows helper, StoreKit, SSH tunnelling and keys, localisations.

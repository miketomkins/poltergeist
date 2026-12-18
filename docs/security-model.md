# Security model

Poltergeist connects from the user's device directly to a remote computer. The remote host, local network, device storage and diagnostic exports are separate trust boundaries. Protect credentials, remote input, desktop pixels, terminal output, clipboard contents and connection metadata.

| Boundary | Current behavior | Evidence required before broader distribution |
| --- | --- | --- |
| Screen Sharing | RoyalVNCKit uses standard RFB. The address-change check compares DNS results. Session traffic lacks application-layer encryption. | Review server authentication, reject silent downgrades and make protected access the default path. Explain any remaining exposure before sign-in. |
| Terminal | SSH checks the server key against a saved decision. First use requires confirmation. Sign-in offers one method, password or Ed25519 key, and never falls back to the other. Tested key files: OpenSSH-format Ed25519, unencrypted or passphrase-protected (bcrypt with aes128-ctr or aes256-ctr), against OpenSSH 10.5 and the CI fixture. RSA and ECDSA files are named as unsupported. | Prove a changed key stops sign-in and cancellation sends no password. Review recovery after a legitimate key change. |
| Local storage | Passwords and SSH private keys use device-local Keychain items (keys in their own service, never synced or restored to another device). Library metadata, including key names and public keys, and thumbnails use file protection. Import passphrases are used once and not stored. | Exercise upgrade, deletion, failed writes and temporarily inaccessible storage. Preserve recoverable data. Review retention of screenshots and previews. |
| Input and clipboard | Clipboard sync defaults off. One-off sends are explicit. | Exercise both directions, mode changes, reconnects and backgrounding. Verify that Observe mode sends no input or clipboard content. |
| Diagnostics | CI uses simulated services and can retain test artifacts. | Check logs, recordings and exports for sensitive content. Use synthetic hosts, screens and credentials. |

For any change crossing a boundary, record the asset, what the user authorized, what happens on failure and the test that proves it. Include server identity and credential lifecycle in any synchronization design. Keep private details in the [reporting process](../SECURITY.md).

Use [OWASP MASVS](https://mas.owasp.org/MASVS/) to organize review evidence. Record gaps and owners. Commission an independent assessment before public beta. This document makes no certification claim.

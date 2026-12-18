# Flow 13: SSH keys (import, inspect, delete)

**Goal:** an OpenSSH Ed25519 key file can be imported from Files, including a passphrase-protected one. A wrong passphrase, an unsupported or non-key file, a duplicate and cancellation all leave existing keys untouched. The key survives relaunch, its public half can be shared, and deletion removes it from the Keychain.

Keychain items need a signed build: use the ad-hoc signed build from the README's setup notes (`CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual`), not `CODE_SIGNING_ALLOWED=NO`.

## Fixtures (synthetic, never real keys)

```sh
D=$(mktemp -d)
ssh-keygen -q -t ed25519 -N "synthetic pass" -C synthetic -f $D/id_ed25519
ssh-keygen -q -t rsa -b 2048 -N "" -C synthetic -f $D/id_rsa
ssh-keygen -lf $D/id_ed25519.pub       # expected fingerprint
```

Put the files where the simulator's Files app can reach them (On My iPhone), for example by dragging them onto the simulator window or saving them from Safari.

## Steps

1. Library → `library.display` → `library.ssh-keys`. **Check:** "No SSH Keys" with Import from Files (`action.import-from-files`).
2. Import `id_rsa`. **Check:** alert "RSA keys aren't supported yet"; still no keys.
3. Import `id_ed25519.pub`. **Check:** alert says it isn't an OpenSSH private key.
4. Import `id_ed25519`. **Check:** the Import Key sheet shows the file name, ED25519, Name and Passphrase; `sheet.confirm` is disabled until a passphrase is entered.
5. Enter `wrong` and confirm. **Check:** `keys.import.error` reads "That passphrase didn't unlock the key"; the sheet stays open.
6. Cancel with `sheet.close`. **Check:** still no keys.
7. Import `id_ed25519` again with `synthetic pass`, name `QA Key`. **Check:** the detail page opens; `keys.fingerprint` equals the `ssh-keygen -lf` value.
8. Tap `keys.share-public-key`. **Check:** the share sheet's text starts with `ssh-ed25519 ` and contains no `PRIVATE KEY`. Cancel it.
9. Import `id_ed25519` a third time. **Check:** "This key is already saved as “QA Key”"; one key in the list.
10. Terminate and relaunch the app. **Check:** `keys.key.qa-key` is listed and its fingerprint is unchanged.
11. Rename it to `QA Key 2`, go back, relaunch. **Check:** the new name persisted.
12. Delete Key… → Delete Key. **Check:** the list is empty again.

Verdict: PASS when every check holds. Run at the largest accessibility text size too: the fingerprint and public key wrap, nothing truncates.

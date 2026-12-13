# Trust and interaction release checks

**Decision for #58**. Hold wider distribution. The explicit login policy changes how a session starts. Standard VNC still lacks authenticated session encryption. An address match cannot verify server identity. Prefer a protected route between endpoints. SSH protects its own shell only.

| Connection | Before sign-in | Release evidence |
| --- | --- | --- |
| Screen Sharing over a protected route | Verify the intended endpoint independently. Offer cancellation before changing trust. | Real Mac sign-in, rejection, cancellation, retry and address-change flow |
| Direct VNC | Explain the lack of session encryption before users enter credentials. | Flow 02 checks cancellation before network contact and retry on a restored legacy record. Verify protected routes independently on hardware. |
| Legacy server without authentication | Reject by default. A saved exception disables clipboard access and must be visible while connected without authentication. | Flow 02, upgrade from a pre-exception library, and mixed-method negotiation tests |
| Terminal | Verify the fingerprint independently and stop on an unexpected change. | Flow 07 and the shared-account checks below |

Use synthetic accounts on isolated test hosts. Record build, upgrade path, platform and results. Keep host details and private findings out of reports.

1. Cancel the Screen notice and verify no server contact, stored decision or login. Reopen, confirm the host and port, and continue. Reopen the same saved destination without a second notice this launch. Repeat after relaunch, changing the host or port, and opening Nearby twice. Each must prompt again. Terminal must retain its independent key check.
2. Start with a fresh installation and repeat with an upgraded library. Verify every computer defaults to refusing unauthenticated VNC. Complete flows 02, 05, 06 and 07.
3. With saved logins, edit the host, port, service and username one at a time. Cancel the password decision and discard the edit. Reopen the original computer and verify that its prior login still works. Repeat with shared and separate Terminal accounts.
4. Choose Forget without entering a replacement. Confirm the next sign-in prompts. Repeat with Keep and verify only the intended accounts are reused. Verify changing a host clears the prior host key and legacy exception. Duplicate and verify a fresh trust prompt and no inherited passwords.
5. In Touch and Trackpad, log synthetic pointer masks. Single tap sends 1 then 0. Double tap sends two pairs. Tap then drag in Trackpad sends one press, held movement and one release. Repeat with a physical pointer. Check a right click and verify pinch and toolbar taps add no clicks.
6. Switch to Observe with a modifier or mouse button held. Verify one final release, then no further remote input. Verify local panning and zooming and no clipboard traffic in either direction. Resume Control and confirm no replay. Repeat after reconnecting while observing.
7. Run the [measurement procedure](../benchmarks.md). Record press and release timing separately. Test a control that activates on release in addition to the mouse-down fixture. Report any duplicate actions or stuck buttons.

8. With separate synthetic Screen and Terminal accounts, remove just the Terminal password. Save and reopen the editor. Confirm Screen still signs in and Terminal prompts. Restore both passwords and repeat in the other direction. Cancel each edit once and check that neither credential changed.
9. Sign in once with a different Screen username. A rejected login may suggest that name during retry. Disconnect and reconnect manually. Check that the saved account is offered again. Verify that no one-time password was persisted.

A successful test of the login policy alone cannot clear the transport, migration or device checks. Record remaining risks before any decision to expand the beta.

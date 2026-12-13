# Security policy

## Reporting a concern

Please keep potential vulnerabilities out of public issues, pull requests and CI artifacts.

1. Use [GitHub private reporting](https://github.com/miketomkins/poltergeist/security/advisories/new) if the repository offers it. TestFlight participants can also use Send Beta Feedback in TestFlight to contact the developer.
2. If neither route is available, open an issue titled “Request for a private security contact” with no technical details. Wait for a private channel before sharing the report.
3. Include the affected build, OS version, impact and a minimal description using test data. Omit passwords, keys, clipboard contents, real hostnames, screenshots of private desktops and raw logs.

The current TestFlight line is the focus for fixes. Identify older affected versions where known. Maintainers should confirm scope privately, coordinate fixes across affected dependencies, add regression coverage and publish user guidance when a fix is available.

## Connecting safely

Standard VNC in this build does not encrypt the session. Prefer a protected route such as Tailscale between your devices. Never expose the VNC port directly to the internet. A remembered address does not prove server identity.

Terminal uses a separate SSH connection. Verify the host key fingerprint through a trusted channel before accepting it. Investigate an unexpected change before replacing a trusted key. SSH does not automatically protect a separate Screen Sharing connection.

See the [security model](docs/security-model.md) for current boundaries and proposed release checks.

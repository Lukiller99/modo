# Security policy

Modo can close apps, run optional Terminal commands you write, and (only if you turn it on) set the fan speed through a small helper. That makes security reports important to me.

**Please report vulnerabilities privately**, not in a public issue: go to the **Security** tab of this repository → **Report a vulnerability**. I'll answer as soon as I can; this is a one-person project, so please be patient.

Things I consider in scope: the fan-control helper and its `sudoers` entry (`Sources/Modo/Fans.swift`), anything that makes Modo run a command you didn't write or confirm (including the AI assistant), and anything that leaks data off your Mac.

Only the latest release is supported.

**Never paste in an issue:** API keys, passwords, your Mac's serial number or any personal data.

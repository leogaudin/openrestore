# Security Policy

## Supported versions

Only the latest release receives security fixes. Until the first release, that means the `main` branch.

## Reporting a vulnerability

**Please do not open a public issue for security vulnerabilities.**

Report privately through GitHub's private vulnerability reporting:

1. Open the [Report a vulnerability](https://github.com/leogaudin/openrestore/security/advisories/new) form.
2. Include the affected version or commit, steps to reproduce, and impact.

This is a single-maintainer project, so triage is best-effort. You will get an acknowledgement when the report is
picked up and a follow-up when a fix ships. Please give a fix a chance to land before publishing details.

## Scope

The app is sandboxed, has no server and no accounts. What it takes in from outside is the photos you open and the
models it downloads from Hugging Face, each at a fixed revision and checked against a SHA-256 checksum before use.

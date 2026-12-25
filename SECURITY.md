# Security Policy

## Supported versions

Only the latest release receives security fixes.

## Reporting a vulnerability

Report vulnerabilities privately through GitHub: open the [Security tab](https://github.com/vlewin/splash-control/security/advisories/new) and click "Report a vulnerability". Do not report them in a public issue.

## Scope

In scope:

- This app, a menu-bar controller whose only peer is the local splash server on `127.0.0.1`.
- Its network-exposure settings (bind scope, allowed host).
- Its API-key handling.

Out of scope:

- The splash runtime itself. Report those to [incoai/splash](https://github.com/incoai/splash).

## Response

Reports are handled on a best-effort basis. No response time is promised.

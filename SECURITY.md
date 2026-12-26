# Security Policy

## Reporting a vulnerability

Do not open a public issue. Use GitHub private vulnerability reporting:
<https://github.com/D10Scot/audiobookshelf-hardened/security/advisories/new>

## Supported tags

| Tag | Meaning |
| --- | --- |
| `latest` | Newest build of the newest packaged upstream version. |
| `<version>` | Rolling for that upstream version, rebuilt weekly. |
| `<version>-<shortsha>` | One per commit of this repository; immutable. |

Pin by digest. Tags are conveniences. The workflows schedule a weekly rebuild (Mondays 03:00 UTC) and a weekly rescan
(Mondays 05:00 UTC), in which a fixable HIGH or CRITICAL finding opens an issue labelled `cve`. Neither has run on
schedule yet.

No patch-automation pull request has been
observed for this repository yet. Known gaps: [docs/known-defects.md](docs/known-defects.md).

How to verify an image: see [docs/VERIFY.md](docs/VERIFY.md).

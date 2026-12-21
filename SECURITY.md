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

Pin by digest. Tags are conveniences. The image is rebuilt weekly (Mondays 03:00 UTC) and rescanned
weekly (Mondays 05:00 UTC); a fixable HIGH or CRITICAL finding opens an issue labelled `cve`.

No image is published yet, so the tags above describe what publishing will produce. Patch automation is inactive while the central
Renovate runs in dry run, and FFmpeg and nunicode are not tracked at all. Known gaps: [docs/known-defects.md](docs/known-defects.md).

How to verify an image: see [docs/VERIFY.md](docs/VERIFY.md).

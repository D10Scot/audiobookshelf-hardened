# audiobookshelf-hardened

- **Mode:** S (source build)
- **SLSA claim:** Designed for L3, not observed: the published image's signature, provenance and SBOMs verify, but claiming L3 is the repository owner's decision, not yet made.
- **Image:** `ghcr.io/d10scot/audiobookshelf`

Hardened, rebuilt-from-source packaging of [audiobookshelf](https://github.com/audiobookshelf/audiobookshelf) 3.x and its web client
[audiobookshelf-client-react](https://github.com/audiobookshelf/audiobookshelf-client-react) (versions pinned in the Dockerfile), built by the
central pipeline in [D10Scot/hardened-images](https://github.com/D10Scot/hardened-images).
Runs as `99:100` on a read-only root filesystem with all capabilities dropped, on the Docker Hardened Images Node 24
runtime (no shell, no package manager, no npm). ffmpeg is built from its GPG-verified release tarball.

## Status

The first image was published from `main` at `f5a3c2e` (build run [51935902276](https://github.com/D10Scot/audiobookshelf-hardened/actions/runs/51935902276), amd64 and arm64):

`ghcr.io/d10scot/audiobookshelf@sha256:9d4aafb2920d2737945412a4a74a3b18f1e10fdaedc56f1dcf638bf94d48a40a`

It was tagged `latest`, `3.0.1` and `3.0.1-f5a3c2e`. On 2026-12-26 its signature, provenance and per-platform SPDX SBOMs
verified, and it could be pulled anonymously. A later build moves the `latest` and version tags, so pin and verify by digest.
The repository owner waived the rest of the 7-day release age of server v3.0.1 and web client v1.1.0 on 2026-12-26, because
this was the first release.

## Before you upgrade from 2.x

- **Back up `/config` first** (and keep the old image digest), so you can go back.
- **`/config` and `/metadata` must be owned by `99:100`.** Upstream's image runs as root, so before upgrading run
  `chown -R 99:100` on both. Otherwise v3 does not work properly. With a root-owned `/config` it exits at start with a database
  error. With a root-owned `/metadata` it may start and look healthy but cannot write there, or, if the folder is empty, repeat a
  permission error without stopping and fill the container log.
- **Create the first admin account before you expose the server.** A new install lets whoever reaches it first create that account.
- **The old permanent API tokens are gone.** Scripts and integrations that used a user's token need an API key.
- Version 3 replaces the web client. Mobile apps, OpenID sign-in, a real reverse proxy and a real library have not been
  tested with this image.

## Run

```bash
docker run -d --name audiobookshelf \
  --read-only \
  -v audiobookshelf-config:/config \
  -v audiobookshelf-metadata:/metadata \
  -v /path/to/audiobooks:/audiobooks \
  -v /path/to/podcasts:/podcasts \
  --tmpfs /tmp:size=64m,mode=1777 \
  --cap-drop ALL \
  --security-opt no-new-privileges=true \
  --user 99:100 \
  -p 127.0.0.1:13378:13378 \
  ghcr.io/d10scot/audiobookshelf:latest
```

Compose equivalent:

```yaml
services:
  audiobookshelf:
    image: ghcr.io/d10scot/audiobookshelf:latest   # pin by digest
    read_only: true
    user: "99:100"
    cap_drop: [ALL]
    security_opt: ["no-new-privileges=true"]
    tmpfs:
      - /tmp:size=64m,mode=1777
    volumes:
      - audiobookshelf-config:/config
      - audiobookshelf-metadata:/metadata
      - /path/to/audiobooks:/audiobooks
      - /path/to/podcasts:/podcasts
    ports: ["127.0.0.1:13378:13378"]
volumes:
  audiobookshelf-config:
  audiobookshelf-metadata:
```

The media mounts are read-write on purpose: the server embeds metadata into audio files, accepts uploads and downloads podcasts.
Verify before running: [docs/VERIFY.md](docs/VERIFY.md).

## Behind a reverse proxy

- Send `X-Forwarded-Host` and `X-Forwarded-Proto` once each, with a single value. With repeated, comma-separated values the web
  client logs `ERR_INVALID_URL`, and refuses login with `403 Cross-origin request refused` from a browser that sends no
  `Sec-Fetch-Site` header (browsers leave it out over plain HTTP, except to localhost). Upstream issue
  [#5903](https://github.com/advplyr/audiobookshelf/issues/5903) may be related; we have not confirmed that.
- The web client is served under `/audiobookshelf`. Leave `ROUTER_BASE_PATH` unset: the path is fixed when the image is built, and
  with another value the server stops at start because the client cannot be rewritten on a read-only filesystem.
- The log line `Can't write to /app/client-react/.next/cache, so Next's image and data disk caches are disabled` is expected.

## How patches arrive

The central self-hosted Renovate, with the shared preset `renovate/image.json`, is intended to open pull requests for base
digests, the upstream version, the web client, FFmpeg, nunicode and GitHub Actions. None has been observed for this repository yet. Base digest
bumps (no release-age wait for Docker Hardened Images) would automerge once the required checks are green; FFmpeg and nunicode
bumps always wait for review. Three things do not arrive automatically:

- **Upstream app versions.** Every bump fails the build until someone runs `scripts/gen-lock.sh` and commits `lock/`
  (known-defects KD-001). Security fixes often arrive as minor releases, which also wait for review (KD-009).
- **The web client** must be the release the server pins. A bump needs `scripts/gen-client-lock.sh` and an update to the
  expected differences in `scripts/check-client-lock.mjs` (KD-016).
- **The dependency overlay** in `overrides.json`, edited by hand when a scan names a newly vulnerable package (KD-013).

The workflows schedule a rebuild (Mondays 03:00 UTC) and a rescan (Mondays 05:00 UTC) each week to report gaps; neither has
run on schedule yet.

## Differences from the upstream image

- Server and web client are built from source at pinned commits (upstream's image downloads a prebuilt client); `sqlite3` is compiled in the build against the system (DHI-patched) SQLite, and the
  unchecksummed downloads in upstream's Dockerfile (nunicode zip, sqlite3 prebuilt) are replaced by source builds.
- ffmpeg 9.1 is built from the signed release tarball (LGPL, audio and image focused, no libopus or libmp3lame); not the Alpine package.
- Debian 13 (glibc) DHI Node 24 runtime instead of Alpine; no shell, `npm` or `apk`, and no `tini` (the stop signal is `SIGINT`).
- Server dependencies are overlaid with newer versions than upstream's lockfile to clear published advisories (for some of them the affected code was not seen to run, KD-001), including `axios`
  0.27 to 0.35 and `nodemailer` 6 to 10 (known-defects KD-001). Upstream's own test suite runs against the result in the build.
  The web client's lockfile moves `domutils` to 4.1.2 (KD-016).
- Listens on `13378` (upstream: 80) and runs as `99:100`; an existing config volume must be owned by that user.
- A `HEALTHCHECK` using the bundled Node runtime probes `/healthcheck`.

## Licence

The packaging in this repository is GPL-3.0 licensed ([LICENSE](LICENSE)), matching upstream.

Upstream [audiobookshelf](https://github.com/audiobookshelf/audiobookshelf) and its web client are GPL-3.0-only. Redistributing the image carries
the GPL's obligation to give recipients the licence and the Corresponding Source. This image carries the licence text and a source
statement in `/usr/share/doc/audiobookshelf/` (`LICENSE`, `SOURCE.md`) and points, through its labels and tags, at the upstream commit
and at the commit of this repository that built it, together with every modification (the dependency overlay is itself listed
in the image). Source archives for the server, the web client, foliate-js and ffmpeg, and this repository's build recipe with its
lockfiles, are in the image under `source/`. The bundled ffmpeg is LGPL-2.1-or-later (`third-party/ffmpeg/`, with its build configuration and the signed source
location), libwebp is BSD-3-Clause, SQLite is public domain, nunicode is MIT, and the licence and NOTICE files of every
installed server package are shipped under `third-party/` (`pause` and `cookie-signature` as their README, which holds the text),
with the licence files found in the client's build tree and, for `@next/env`, the `@edge-runtime` packages and `string-hash`,
the text from their own repositories (`notices/LICENCE-SOURCES.md`). `client-only` has none to copy (KD-018).
This is not legal advice.

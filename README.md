# audiobookshelf-hardened

- **Mode:** S (source build)
- **SLSA claim:** Designed for L3, not observed: no image has been published and verified yet.
- **Image:** `ghcr.io/d10scot/audiobookshelf`

Hardened, rebuilt-from-source packaging of [advplyr/audiobookshelf](https://github.com/advplyr/audiobookshelf), built by the
central pipeline in [D10Scot/hardened-images](https://github.com/D10Scot/hardened-images).
Runs as `99:100` on a read-only root filesystem with all capabilities dropped, on the Docker Hardened Images Node 24
runtime (no shell, no package manager, no npm). ffmpeg is built from its GPG-verified release tarball.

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

## How patches arrive

**Patch automation is inactive today:** the central self-hosted Renovate is in dry run, so no update pull request is opened.

Once it is active (shared preset `renovate/image.json`), it is intended to open pull requests for base digests, the upstream
version and GitHub Actions. Base digest bumps (no release-age wait for Docker Hardened Images) would automerge once the required
checks are green. Three things do not arrive automatically:

- **Upstream app versions.** Every bump fails the build until someone runs `scripts/gen-lock.sh` and commits `lock/`
  (known-defects KD-001). Security fixes often arrive as minor releases, which also wait for review (KD-009).
- **FFmpeg and nunicode.** Nothing tracks them; they are bumped by hand (KD-005).
- **The dependency overlay** in `overrides.json`, edited by hand when a scan names a newly vulnerable package (KD-013).

A weekly rebuild and rescan of published images is designed to report gaps; nothing is published yet.

## Differences from the upstream image

- Built from source at a pinned commit; `sqlite3` is compiled in the build against the system (DHI-patched) SQLite, and the
  unchecksummed downloads in upstream's Dockerfile (nunicode zip, sqlite3 prebuilt) are replaced by source builds.
- ffmpeg 9.1 is built from the signed release tarball (LGPL, audio and image focused, no libopus or libmp3lame); not the Alpine package.
- Debian 13 (glibc) DHI Node 24 runtime instead of Alpine; no shell, `npm` or `apk`, and no `tini` (the stop signal is `SIGINT`).
- Dependencies are overlaid with newer versions than upstream's lockfile to clear published vulnerabilities, including `axios`
  0.27 to 0.35 and `nodemailer` 6 to 10 (known-defects KD-001). Upstream's own test suite runs against the result in the build.
- Listens on `13378` (upstream: 80) and runs as `99:100`; an existing config volume must be owned by that user.
- A `HEALTHCHECK` using the bundled Node runtime probes `/healthcheck`.

## Licence

The packaging in this repository is GPL-3.0 licensed ([LICENSE](LICENSE)), matching upstream.

Upstream [advplyr/audiobookshelf](https://github.com/advplyr/audiobookshelf) is GPL-3.0-only. Redistributing the image carries
the GPL's obligation to give recipients the licence and the Corresponding Source. This image carries the licence text and a source
statement in `/usr/share/doc/audiobookshelf/` (`LICENSE`, `SOURCE.md`) and points, through its labels and tags, at the upstream commit
and at the commit of this repository that built it, together with every modification (the dependency overlay is itself listed
in the image). The bundled ffmpeg is LGPL-2.1-or-later (`third-party/ffmpeg/`, with its build configuration and the signed source
location), libwebp is BSD-3-Clause, SQLite is public domain, nunicode is MIT, and the licence and NOTICE files of every
installed npm package (server and the client bundle's build tree) are shipped under `third-party/`. This is not legal advice.

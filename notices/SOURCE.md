# Corresponding source and modifications

This image redistributes audiobookshelf, licensed GPL-3.0-only (`LICENSE` in this directory), and other components under the
licences in `third-party/`. This file tells you where the source for everything in the image is. It is not legal advice.

## audiobookshelf (GPL-3.0)

- Upstream source: <https://github.com/advplyr/audiobookshelf>, tag in the `org.opencontainers.image.version` label, commit in
  the `org.opencontainers.image.revision` label (the build fails unless the tag resolves to that commit).
- Packaging and the exact build recipe (Dockerfile, scripts, dependency overlay): <https://github.com/D10Scot/audiobookshelf-hardened>.
  The image tag `<version>-<shortsha>` names the commit of that repository that built it.
- Modifications to upstream, all applied at build time and listed in full:
  1. Dependency overlay: `dependency-overlay/overrides.json` re-pins three direct dependencies (axios, nodemailer, sequelize)
     and adds npm `overrides` for transitive packages, to clear published vulnerabilities. `dependency-overlay/lock-changes.txt`
     lists every lockfile entry that differs from upstream's.
  2. The `sqlite3` add-on is compiled against the system SQLite (`/opt/sqlite/lib/libsqlite3.so.0`) instead of the SQLite
     amalgamation bundled in the npm package. The packages sqlite3 needs only to install itself (prebuild-install, tar and
     their dependencies) are removed from `node_modules`.
  3. Compiled output: `dist-server` is upstream's own `tsc` build; `client/dist` is upstream's own `nuxt generate`. Upstream's test
     output (`dist-server/test`) is not shipped.
  4. `client/components/readers/PdfReader.vue` is edited at build time (one line added in two places: `isEvalSupported: false`)
     to disable pdf.js's eval path (CVE-2024-4367). The dependency overlay also replaces the server `package.json` and
     `package-lock.json` with the committed `lock/` files, which are upstream's plus the overlay.
  No other upstream source file is edited.
- Defaults changed by environment only: `PORT=13378` (upstream image: 80), `SOURCE=docker`.

## ffmpeg and ffprobe (LGPL-2.1-or-later)

- Built from the unmodified release tarball `ffmpeg-<version>.tar.xz` from <https://ffmpeg.org/releases/>, whose detached
  signature is verified against the FFmpeg release signing key (fingerprint `FCF986EA15E6E293A5644F10B4322F04D67658D8`, committed
  in this repository at `keys/ffmpeg-release.asc`). The configure line is in `third-party/ffmpeg/build-configuration.txt`; no
  `--enable-gpl`, `--enable-nonfree` or `--enable-version3`.
- The binaries link libavcodec and the other FFmpeg libraries statically, and libwebp and libsharpyuv (BSD-3-Clause) statically.
  To replace the FFmpeg libraries with a modified version, rebuild the image from this repository with another
  `FFMPEG_VERSION`, or build ffmpeg yourself with the recorded configure line and substitute `/usr/local/bin/ffmpeg`.

## SQLite, nunicode

- SQLite is public domain; the shipped `libsqlite3.so.0` is the Docker Hardened Images build of the Debian 13 package
  (`third-party/sqlite/copyright`; version in `/var/lib/dpkg/status.d/libsqlite3-0`).
- nunicode (MIT) is built from <https://bitbucket.org/alekseyt/nunicode> at the commit pinned in the Dockerfile; this is an
  optional extension (`NUSQLITE3_PATH`) that adds unicode folding and unaccent to search.

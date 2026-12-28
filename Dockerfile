# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# renovate: datasource=github-tags depName=audiobookshelf/audiobookshelf versioning=semver
ARG APP_VERSION=v3.0.1
ARG APP_COMMIT=a77c777f792148efb6cca180c3dae3c80e61677b
# FFmpeg and nunicode are annotated as components (STANDARD 10.2): their update PRs are never automerged.
# FFmpeg: https://ffmpeg.org/releases/ (stay on 9.x; a new line is a reviewed change). The build checks its signature.
# renovate: component datasource=github-tags depName=FFmpeg/FFmpeg versioning=regex:^(?<major>9)\.(?<minor>\d+)(\.(?<patch>\d+))?$ extractVersion=^n(?<version>.*)$
ARG FFMPEG_VERSION=9.1
# nunicode: NUNICODE_VERSION and NUNICODE_COMMIT change together; the line is held at 1.11 (KD-011).
# renovate: component datasource=bitbucket-tags depName=alekseyt/nunicode versioning=regex:^(?<major>1)\.(?<minor>11)(\.(?<patch>\d+))?$
ARG NUNICODE_VERSION=1.11.1
ARG NUNICODE_COMMIT=bf3d7f6569627333185a32ac00c383d4731ff733
# The web client is a second repository. CLIENT_VERSION must equal `clientReactRelease` in the server's package.json (the build
# fails otherwise), and a bump needs scripts/gen-client-lock.sh.
# renovate: component datasource=github-tags depName=audiobookshelf/audiobookshelf-client-react versioning=semver
ARG CLIENT_VERSION=v1.1.0
ARG CLIENT_COMMIT=7ee3752f79597c6b914b8f5b19965d574953a01e

# Node (binary, npm and its node-gyp) comes from the DHI node -dev image; the C toolchain, python3, git, curl, gpg and the
# -dev libraries (libsqlite3, libwebp, libsharpyuv; already installed, so pinned by this digest) come from the DHI
# buildpack-deps -dev image. Both are Debian 13 with glibc 2.41, so everything compiled here matches the runtime.
FROM dhi.io/node:24.24.0-debian13-dev@sha256:cf3822110770ad4c3b7b9d1895c95a65b7c00f0c4114159bdc03f4c0b4da937a AS nodedev

FROM dhi.io/buildpack-deps:trixie-debian13-dev@sha256:6572b1bafc9b1063631cfc9764a466b0b33f491fb0140245aa1e373ace54cdf2 AS base
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
COPY --from=nodedev /usr/bin/node /usr/bin/node
COPY --from=nodedev /usr/lib/nodejs /usr/lib/nodejs
# Node headers for node-gyp, so it never downloads them. sqlite3 is an N-API add-on, so these need not track the runtime's
# patch version. Hash from nodejs.org SHASUMS256.txt (KD-004).
ADD --checksum=sha256:5e9405ddbc35b4272cea7c6a45065eb446d88793dc0a4ff8756a91af82c472a5 https://nodejs.org/dist/v24.24.0/node-v24.24.0-headers.tar.gz /tmp/node-headers.tgz
ENV CI=true NPM_CONFIG_UPDATE_NOTIFIER=false NPM_CONFIG_FUND=false NPM_CONFIG_AUDIT=false \
    NODE_GYP=/usr/lib/nodejs/npm/node_modules/node-gyp/bin/node-gyp.js NODEDIR=/opt/node-headers/node-v24.24.0
RUN set -eux \
 && mkdir -p /usr/local/bin /opt/node-headers /opt/sqlite/include /opt/sqlite/lib \
 && ln -s /usr/lib/nodejs/npm/bin/npm-cli.js /usr/local/bin/npm \
 && tar xzf /tmp/node-headers.tgz -C /opt/node-headers \
 && test -f "${NODEDIR}/include/node/node_api.h" \
 && node --version && npm --version \
# The system SQLite (DHI-patched libsqlite3 from the dpkg database of this image) is what the sqlite3 add-on links
# against, instead of the 3.44.2 amalgamation bundled in the npm package. A static libsqlite3.a is not -fPIC, so the
# shared library is shipped to the same /opt/sqlite/lib path in the runtime.
 && cp /usr/include/sqlite3.h /usr/include/sqlite3ext.h /opt/sqlite/include/ \
 && cp -L "$(ls /usr/lib/*-linux-gnu/libsqlite3.so.0)" /opt/sqlite/lib/libsqlite3.so.0 \
 && ln -s libsqlite3.so.0 /opt/sqlite/lib/libsqlite3.so \
 && dpkg-query -W -f='libsqlite3-0 ${Version}\n' libsqlite3-0

# ---- ffmpeg: GPG-verified release tarball, LGPL, audio/image-focused, libwebp and libsharpyuv linked statically ----
FROM base AS ffmpeg
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ARG FFMPEG_VERSION
COPY keys/ffmpeg-release.asc /keys/ffmpeg-release.asc
WORKDIR /build
# The signature is the integrity gate (no tarball hash is committed, so a version bump needs no hash edit). The key and its
# fingerprint are committed in this repository; a key rotation is a reviewed PR.
RUN set -eux \
 && curl -fsSLO "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz" \
 && curl -fsSLO "https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz.asc" \
 && GNUPGHOME="$(mktemp -d)" \
 && export GNUPGHOME \
 && gpg --batch --import /keys/ffmpeg-release.asc \
 && test "$(gpg --batch --with-colons --list-keys | awk -F: '$1=="fpr"{print $10; exit}')" = "FCF986EA15E6E293A5644F10B4322F04D67658D8" \
 && gpg --batch --export > /tmp/ffmpeg-release.gpg \
 && gpgv --keyring /tmp/ffmpeg-release.gpg --status-fd 1 "ffmpeg-${FFMPEG_VERSION}.tar.xz.asc" "ffmpeg-${FFMPEG_VERSION}.tar.xz" > /tmp/gpgv.status \
 && grep -q '^\[GNUPG:\] GOODSIG ' /tmp/gpgv.status \
 && grep -q '^\[GNUPG:\] VALIDSIG FCF986EA15E6E293A5644F10B4322F04D67658D8 ' /tmp/gpgv.status \
 && mkdir -p /out/source \
 && cp "ffmpeg-${FFMPEG_VERSION}.tar.xz" "ffmpeg-${FFMPEG_VERSION}.tar.xz.asc" /out/source/ \
 && tar xJf "ffmpeg-${FFMPEG_VERSION}.tar.xz" --strip-components=1 \
 && rm -f "ffmpeg-${FFMPEG_VERSION}.tar.xz"
# No --enable-gpl / --enable-nonfree / --enable-version3: the result is LGPL-2.1-or-later. --disable-autodetect keeps every
# optional external library out unless named. --disable-x86asm: nasm exists only in the non-DHI Debian archive; audio-only
# decoding does not need it. libwebp is required for the default cover cache format (server/CacheManager.js).
RUN set -eux \
 && mkdir -p /opt/static-libs \
 && cp /usr/lib/*-linux-gnu/libwebp.a /usr/lib/*-linux-gnu/libwebpmux.a /usr/lib/*-linux-gnu/libsharpyuv.a /opt/static-libs/ \
 && ./configure --prefix=/opt/ffmpeg --pkg-config-flags=--static --enable-pic \
      --disable-autodetect --disable-network --disable-devices --disable-ffplay --disable-doc --disable-debug --disable-x86asm \
      --enable-zlib --enable-libwebp --toolchain=hardened \
      --extra-ldflags='-L/opt/static-libs -Wl,-z,relro,-z,now' \
 && make -j"$(nproc)" \
 && make install \
 && /opt/ffmpeg/bin/ffmpeg -hide_banner -buildconf > /tmp/ffmpeg-buildconf.txt \
 && cat /tmp/ffmpeg-buildconf.txt \
 && /opt/ffmpeg/bin/ffmpeg -hide_banner -encoders > /tmp/encoders.txt \
 && for e in libwebp aac png mjpeg; do grep -qE "^ [A-Z.]+ ${e} " /tmp/encoders.txt || { echo "missing encoder ${e}" >&2; exit 1; }; done \
 && { ! grep -qE -- '--enable-(gpl|nonfree|version3)' /tmp/ffmpeg-buildconf.txt || { echo "ffmpeg was configured with a GPL, nonfree or version3 option: the LGPL-2.1-or-later claim does not hold" >&2; exit 1; }; } \
 && for b in ffmpeg ffprobe; do \
      readelf -d "/opt/ffmpeg/bin/${b}" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort > "/tmp/${b}.needed" \
        || { echo "cannot read the dynamic section of ${b}" >&2; exit 1; }; \
      cat "/tmp/${b}.needed"; \
      # only glibc and zlib (zlib1g is in the runtime) may be dynamic; libwebp, libwebpmux, libsharpyuv and the codecs are static
      # explicit exit: this loop sits inside an && list, where set -e is ignored and only the last iteration's status would count
      unexpected="$(grep -vxE 'libc\.so\.6|libm\.so\.6|libz\.so\.1|ld-linux-[a-z0-9_-]+\.so\.[0-9]+' "/tmp/${b}.needed" || true)"; \
      test -z "${unexpected}" || { echo "${b} links unexpected shared libraries (only glibc and zlib may be dynamic): ${unexpected}" >&2; exit 1; }; \
    done \
 && mkdir -p /out/bin /out/doc/ffmpeg /out/dpkg \
 && cp /opt/ffmpeg/bin/ffmpeg /opt/ffmpeg/bin/ffprobe /out/bin/ \
 && cp COPYING.LGPLv2.1 LICENSE.md /out/doc/ffmpeg/ \
 && cp /tmp/ffmpeg-buildconf.txt /out/doc/ffmpeg/build-configuration.txt \
 && cp /usr/share/doc/libwebp7/copyright /out/doc/ffmpeg/libwebp-copyright \
 # libwebp and libsharpyuv are linked statically; their Debian package records are shipped so scanners can match advisories
 && for p in libwebp7 libwebpmux3 libsharpyuv0; do dpkg-query -s "${p}" > "/out/dpkg/${p}"; done

# ---- nunicode SQLite extension (unicode folding and unaccent), from pinned source; loaded only via NUSQLITE3_PATH ----
FROM base AS nunicode
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ARG NUNICODE_VERSION
ARG NUNICODE_COMMIT
WORKDIR /build
RUN set -eux \
 && git clone https://bitbucket.org/alekseyt/nunicode.git . \
 && git checkout --detach "${NUNICODE_VERSION}" \
 && { test "$(git rev-parse HEAD)" = "${NUNICODE_COMMIT}" || { echo "nunicode tag ${NUNICODE_VERSION} does not resolve to NUNICODE_COMMIT ${NUNICODE_COMMIT}" >&2; exit 1; }; } \
 && mkdir -p /out/lib /out/doc/nunicode \
 && gcc -std=c99 -O2 -fPIC -fstack-protector-strong -D_FORTIFY_SOURCE=2 -shared -fdata-sections -ffunction-sections -Wl,--gc-sections -Wl,-z,relro,-z,now -s \
      -DNU_BUILD_STATIC -DNU_WITH_EVERYTHING -DNU_DISABLE_CONTRACTIONS -DNU_DYNAMIC_EXTENSION=1 \
      '-DNU_SQLITE_COLLATION_NAME="NU1300"' '-DNU_SQLITE_NOCASE_COLLATION_NAME="NU1300_NOCASE"' \
      -I. -Ilibnu -Isqlite3 libnu/*.c sqlite3/nusqlite3.c -o /out/lib/libnusqlite3.so \
 && cp LICENSE /out/doc/nunicode/LICENSE \
 && readelf -d /out/lib/libnusqlite3.so | grep NEEDED

# ---- audiobookshelf source: pinned commit, then the recorded dependency overlay (KD-001) ----
FROM base AS src
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ARG APP_VERSION
ARG APP_COMMIT
COPY overrides.json /opt/ctx/overrides.json
COPY scripts/ /opt/ctx/scripts/
WORKDIR /src
RUN set -eux \
 && git clone --depth 1 --branch "${APP_VERSION}" https://github.com/audiobookshelf/audiobookshelf.git . \
 && { test "$(git rev-parse HEAD)" = "${APP_COMMIT}" || { echo "tag ${APP_VERSION} does not resolve to APP_COMMIT ${APP_COMMIT}" >&2; exit 1; }; } \
 && mkdir -p /opt/source \
 && git archive --format=tar.gz --prefix="audiobookshelf-${APP_VERSION#v}/" -o "/opt/source/audiobookshelf-${APP_COMMIT}.tar.gz" HEAD \
 && rm -rf .git
# Dependency overlay (KD-001): lock/ holds the committed manifest and lockfile produced by scripts/gen-lock.sh (7-day release-age
# cutoff). Nothing is resolved at build time: refuse to proceed unless upstream's files are the ones lock/ was generated from, the
# committed manifest is exactly upstream's plus overrides.json, and the lock differs from upstream's only inside the overlay closure.
COPY lock/ /opt/ctx/lock/
RUN set -eux \
 && cp package-lock.json /tmp/upstream-package-lock.json \
 && { grep -v '^#\|^upstream_cutoff' /opt/ctx/lock/BASE.txt | sha256sum --check --strict \
      || { echo "upstream package.json/package-lock.json differ from lock/BASE.txt: run scripts/gen-lock.sh and commit lock/" >&2; exit 1; }; } \
 && node /opt/ctx/scripts/apply-overrides.mjs package.json /opt/ctx/overrides.json \
 && { cmp package.json /opt/ctx/lock/package.json \
      || { echo "lock/package.json is not upstream's package.json plus overrides.json: run scripts/gen-lock.sh and commit lock/" >&2; exit 1; }; } \
 && cp /opt/ctx/lock/package-lock.json package-lock.json \
 && node /opt/ctx/scripts/lock-guard.mjs /tmp/upstream-package-lock.json package-lock.json /opt/ctx/overrides.json | tee /opt/ctx/lock-changes.txt
# ---- web client (Next.js), from its own repository at a pinned commit, with a committed in-range lockfile change (KD-016) ----
FROM base AS client
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ARG CLIENT_VERSION
ARG CLIENT_COMMIT
ENV NODE_OPTIONS=--max-old-space-size=4096 CYPRESS_INSTALL_BINARY=0 NEXT_TELEMETRY_DISABLED=1
# pnpm, including its per-architecture native binary, comes from the committed npm lockfile in lock/pnpm/ (sha512 integrity).
# Its install script only links that binary into place; it is run explicitly so that no other install script runs.
COPY lock/pnpm/ /opt/pnpm/
WORKDIR /opt/pnpm
RUN set -eux \
 && npm ci --ignore-scripts \
 && node node_modules/pnpm/install.js
ENV PATH=/opt/pnpm/node_modules/.bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
WORKDIR /client
COPY --from=src /src/package.json /tmp/server-package.json
COPY lock/client/ /opt/ctx/client-lock/
COPY scripts/check-client-lock.mjs scripts/client-build-check.mjs scripts/check-sri.mjs /opt/ctx/
RUN set -eux \
 && git clone --depth 1 --branch "${CLIENT_VERSION}" https://github.com/audiobookshelf/audiobookshelf-client-react.git . \
 && { test "$(git rev-parse HEAD)" = "${CLIENT_COMMIT}" \
      || { echo "GATE client-commit: web client tag ${CLIENT_VERSION} does not resolve to CLIENT_COMMIT ${CLIENT_COMMIT}" >&2; exit 1; }; } \
 && want="$(node -p "require('/tmp/server-package.json').clientReactRelease")" \
 && { test "${want}" = "${CLIENT_VERSION}" \
      || { echo "GATE client-server-version: the server pins web client ${want}, this build has CLIENT_VERSION ${CLIENT_VERSION}" >&2; exit 1; }; } \
 && got="v$(node -p "require('/client/package.json').version")" \
 && { test "${got}" = "${CLIENT_VERSION}" \
      || { echo "GATE client-server-version: the web client's package.json says ${got}, CLIENT_VERSION is ${CLIENT_VERSION}" >&2; exit 1; }; } \
 && node /opt/ctx/check-client-lock.mjs /client /opt/ctx/client-lock \
 && mkdir -p /out/source \
 && git archive --format=tar.gz --prefix="audiobookshelf-client-react-${CLIENT_VERSION#v}/" -o "/out/source/audiobookshelf-client-react-${CLIENT_COMMIT}.tar.gz" HEAD \
 && rm -rf .git \
 && cp /opt/ctx/client-lock/pnpm-lock.yaml pnpm-lock.yaml
# foliate-js (the web reader, a git dependency) is shipped as source too; its URL and sha512 are read from the lockfile the
# install uses, so the archive cannot drift from what is built.
RUN set -eux \
 && line="$(grep -m1 -F 'tarball: https://codeload.github.com/audiobookshelf/foliate-js/' pnpm-lock.yaml)" \
 && url="$(printf '%s\n' "${line}" | sed -n 's/.*tarball: \([^},]*\).*/\1/p' )" \
 && sri="$(printf '%s\n' "${line}" | sed -n 's/.*integrity: \(sha512-[^,}]*\).*/\1/p' )" \
 && file="/out/source/foliate-js-${url##*/}.tar.gz" \
 && curl -fsSL -o "${file}" "${url}" \
 && node /opt/ctx/check-sri.mjs source-foliate "${file}" "${sri}"
RUN set -eux \
 && want="$(node -p "require('/client/package.json').packageManager.split('+')[0]")" \
 && got="pnpm@$(pnpm --version)" \
 && { test "${got}" = "${want}" \
      || { echo "GATE client-pnpm: the web client asks for ${want}, lock/pnpm installed ${got}" >&2; exit 1; }; } \
 && pnpm install --frozen-lockfile --ignore-scripts
# No network from here on: the build itself downloads nothing (fonts, SWC, telemetry). The base path is baked in now because
# the runtime root filesystem is read-only and the client would otherwise rewrite its files at start.
RUN --network=none set -eux \
 && pnpm build \
 && pnpm assemble-runtime \
 && node /opt/ctx/client-build-check.mjs /client/dist/client-react /audiobookshelf \
 && mkdir -p /out/licenses \
 && find -L node_modules/.pnpm -path '*/.pnpm/*/node_modules/*' -type f \( -iname 'LICEN[CS]E*' -o -iname 'NOTICE*' -o -iname 'COPYING*' \) > /tmp/lics \
 && while read -r f; do install -D -m 0444 "${f}" "/out/licenses/${f#node_modules/.pnpm/}" || { echo "cannot copy licence file ${f}" >&2; exit 1; }; done < /tmp/lics \
 && test -s /tmp/lics

# ---- server: dev tree (compile, upstream's own test suite) ----
FROM base AS server
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
COPY --from=src /src /server
WORKDIR /server
RUN set -eux && npm ci --include=dev --ignore-scripts
WORKDIR /server/node_modules/sqlite3
RUN set -eux && node "${NODE_GYP}" rebuild --nodedir="${NODEDIR}" --sqlite=/opt/sqlite --sqlite_libname=sqlite3
WORKDIR /server
RUN set -eux \
 && node -e "const s=require('sqlite3');const d=new s.Database(':memory:');d.get('select sqlite_version() v',(e,r)=>{if(e)throw e;console.log('sqlite',r.v);if(r.v==='3.44.2'){console.error('sqlite3 add-on linked the bundled SQLite 3.44.2, not /opt/sqlite');process.exit(1)}})" \
 && readelf -d node_modules/sqlite3/build/Release/node_sqlite3.node | grep -E 'NEEDED|RUNPATH|RPATH'
RUN set -eux && npm run build:server && test -f dist-server/index.js
# Upstream's own mocha suite against the overlaid tree (evidence that the axios/nodemailer/sequelize jumps do not break it).
COPY --from=nunicode /out/lib/libnusqlite3.so /usr/local/lib/nusqlite3/libnusqlite3.so
RUN set -eux && NUSQLITE3_PATH=/usr/local/lib/nusqlite3/libnusqlite3.so node_modules/.bin/mocha --exit dist-server/test

# ---- production tree: omit dev and optional (the optional set is node-gyp 8's tree), prune sqlite3's install-only deps ----
FROM base AS prod
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
COPY --from=src /src/package.json /src/package-lock.json /prod/
COPY scripts/ /opt/ctx/scripts/
WORKDIR /prod
RUN set -eux \
 && npm ci --omit=dev --omit=optional --ignore-scripts \
 && node /opt/ctx/scripts/prune.mjs /prod | tee /opt/prune.txt \
 && ! test -e node_modules/tar && ! test -e node_modules/prebuild-install
COPY --from=server /server/node_modules/sqlite3/build/Release/node_sqlite3.node /prod/node_modules/sqlite3/build/Release/node_sqlite3.node
RUN set -eux \
 && rm -rf node_modules/sqlite3/deps node_modules/sqlite3/src node_modules/sqlite3/binding.gyp \
 && node -e "require('sqlite3');require('express');require('sequelize');require('axios');require('nodemailer');require('socket.io');require('openid-client')" \
 && mkdir -p /out/licenses \
 && find node_modules -type f \( -iname 'LICEN[CS]E*' -o -iname 'NOTICE*' -o -iname 'COPYING*' \) > /tmp/lics \
 && while read -r f; do install -D -m 0444 "${f}" "/out/licenses/${f#node_modules/}" || { echo "cannot copy licence file ${f}" >&2; exit 1; }; done < /tmp/lics \
 && test -s /tmp/lics \
 && node /opt/ctx/scripts/check-server-licences.mjs node_modules /out/licenses

# ---- our build recipe, with every lockfile, as one archive (kept packed so scanners do not read it as installed software) ----
FROM base AS recipe
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# README.md and renovate.json are left out: the build does not use them, and copying them makes a docs-only change publish.
COPY Dockerfile LICENSE hardening.yaml overrides.json /recipe/audiobookshelf-hardened/
COPY keys/ /recipe/audiobookshelf-hardened/keys/
COPY lock/ /recipe/audiobookshelf-hardened/lock/
COPY notices/ /recipe/audiobookshelf-hardened/notices/
COPY scripts/ /recipe/audiobookshelf-hardened/scripts/
COPY tests/ /recipe/audiobookshelf-hardened/tests/
RUN set -eux \
 && mkdir -p /out/source \
 && tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -czf /out/source/audiobookshelf-hardened-recipe.tar.gz -C /recipe audiobookshelf-hardened

# ---- assemble everything the runtime copies ----
FROM base AS assemble
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
ARG APP_COMMIT
ARG CLIENT_COMMIT
ARG FFMPEG_VERSION
COPY --from=server /server/dist-server /out/app/dist-server
COPY --from=server /server/server /out/app/server
COPY --from=server /server/index.js /server/package.json /out/app/
COPY --from=prod /prod/node_modules /out/app/node_modules
COPY --from=client /client/dist/client-react /out/app/client-react
COPY --from=client /out/licenses /out/doc/third-party/client
COPY --from=prod /out/licenses /out/doc/third-party/server
# client packages that ship no licence file; sources in notices/LICENCE-SOURCES.md
COPY notices/licenses/ /out/doc/third-party/client/
COPY --from=src /src/LICENSE /out/doc/LICENSE
COPY --from=src /opt/ctx/lock-changes.txt /out/doc/dependency-overlay/lock-changes.txt
COPY overrides.json /out/doc/dependency-overlay/overrides.json
COPY notices/SOURCE.md /out/doc/SOURCE.md
# Corresponding source, shipped in the image (notices/SOURCE.md).
COPY --from=src /opt/source/ /out/doc/source/
COPY --from=client /out/source/ /out/doc/source/
COPY --from=ffmpeg /out/source/ /out/doc/source/
COPY --from=recipe /out/source/ /out/doc/source/
COPY scripts/check-sources.sh /opt/ctx/check-sources.sh
COPY --from=ffmpeg /out/bin /out/bin
COPY --from=ffmpeg /out/doc/ffmpeg /out/doc/third-party/ffmpeg
COPY --from=ffmpeg /out/dpkg /out/dpkg
COPY --from=nunicode /out/lib /out/nusqlite3
COPY --from=nunicode /out/doc/nunicode /out/doc/third-party/nunicode
RUN set -eux \
 && rm -rf /out/app/dist-server/test /out/app/dist-server/.tsbuildinfo \
 && mkdir -p /out/sqlite/lib /out/doc/third-party/sqlite \
 && cp -a /opt/sqlite/lib/libsqlite3.so.0 /opt/sqlite/lib/libsqlite3.so /out/sqlite/lib/ \
 && cp /usr/share/doc/libsqlite3-0/copyright /out/doc/third-party/sqlite/copyright \
 && dpkg-query -s libsqlite3-0 >> /out/dpkg/libsqlite3-0 \
 && mkdir -p /out/dirs/config /out/dirs/metadata /out/dirs/audiobooks /out/dirs/podcasts \
 && test -f /out/app/dist-server/index.js && test -f /out/app/client-react/.next/BUILD_ID \
 && test ! -e /out/app/node_modules/tar && test ! -e /out/app/node_modules/prebuild-install \
 && bash /opt/ctx/check-sources.sh /out/doc/source "${APP_COMMIT}" "${CLIENT_COMMIT}" "${FFMPEG_VERSION}"

FROM dhi.io/node:24.24.0-debian13@sha256:1358b5eba9e6a28d22b27370b7c32ca2a8f5fe83879445978801405a5616d9dd
ARG APP_VERSION
ARG APP_COMMIT
LABEL org.opencontainers.image.source="https://github.com/D10Scot/audiobookshelf-hardened" \
      org.opencontainers.image.title="audiobookshelf" \
      org.opencontainers.image.licenses="GPL-3.0-only" \
      org.opencontainers.image.version="${APP_VERSION}" \
      org.opencontainers.image.revision="${APP_COMMIT}"
WORKDIR /app
COPY --from=assemble /out/app/ /app/
COPY --from=assemble /out/bin/ /usr/local/bin/
COPY --from=assemble /out/sqlite/lib/ /opt/sqlite/lib/
COPY --from=assemble /out/nusqlite3/ /usr/local/lib/nusqlite3/
COPY --from=assemble /out/dpkg/ /var/lib/dpkg/status.d/
COPY --from=assemble /out/doc/ /usr/share/doc/audiobookshelf/
COPY --from=assemble --chown=99:100 /out/dirs/ /
USER 99:100
ENV NODE_ENV=production PORT=13378 CONFIG_PATH=/config METADATA_PATH=/metadata SOURCE=docker TZ=UTC REACT_CLIENT_PATH=/app/client-react NEXT_TELEMETRY_DISABLED=1 \
    FFMPEG_PATH=/usr/local/bin/ffmpeg FFPROBE_PATH=/usr/local/bin/ffprobe \
    NUSQLITE3_DIR=/usr/local/lib/nusqlite3 NUSQLITE3_PATH=/usr/local/lib/nusqlite3/libnusqlite3.so
EXPOSE 13378
VOLUME ["/config", "/metadata"]
# The server shuts down gracefully on SIGINT (server/Server.js); node as PID 1 ignores an unhandled SIGTERM.
STOPSIGNAL SIGINT
HEALTHCHECK --interval=30s --timeout=10s --start-period=60s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:13378/healthcheck').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
ENTRYPOINT ["node", "dist-server/index.js"]

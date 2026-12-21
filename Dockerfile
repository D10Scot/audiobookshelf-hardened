# syntax=docker/dockerfile:1@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# renovate: datasource=github-tags depName=advplyr/audiobookshelf versioning=semver
ARG APP_VERSION=v2.38.0
ARG APP_COMMIT=1430c9fc642d586ff91c8d4cbed20aab2c47e473
# FFmpeg and nunicode have no patch automation: the central preset tracks only APP_VERSION, and the central scan requires exactly
# one renovate annotation in this file. Bump them by hand (known-defects KD-005).
# The comment above each such ARG starts with "# renovate:" for checker C08 but deliberately matches no manager or scan pattern.
# FFmpeg: https://ffmpeg.org/releases/ (stay on 9.x; a new line is a reviewed change).
# renovate: untracked, bump by hand (depName=FFmpeg/FFmpeg datasource=github-tags)
ARG FFMPEG_VERSION=9.1
# nunicode: change NUNICODE_VERSION and NUNICODE_COMMIT together (KD-011).
# renovate: untracked, bump by hand (depName=alekseyt/nunicode datasource=bitbucket-tags)
ARG NUNICODE_VERSION=1.11
ARG NUNICODE_COMMIT=2154642bf208e8f238e9a809f5b457c96903dde2

# Node (binary, npm and its node-gyp) comes from the DHI node -dev image; the C toolchain, python3, git, curl, gpg and the
# -dev libraries (libsqlite3, libwebp, libsharpyuv; already installed, so pinned by this digest) come from the DHI
# buildpack-deps -dev image. Both are Debian 13 with glibc 2.41, so everything compiled here matches the runtime.
FROM dhi.io/node:24.24.0-debian13-dev@sha256:b9990c7e1497a64a023bd19e879fe7b7756b6677e96519187d391c528223d6e6 AS nodedev

FROM dhi.io/buildpack-deps:trixie-debian13-dev@sha256:2064f755cfcfc211f3b0495cdb4b778ed29255df047a210091327de73f41522f AS base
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
 && git clone --depth 1 --branch "${APP_VERSION}" https://github.com/advplyr/audiobookshelf.git . \
 && { test "$(git rev-parse HEAD)" = "${APP_COMMIT}" || { echo "tag ${APP_VERSION} does not resolve to APP_COMMIT ${APP_COMMIT}" >&2; exit 1; }; } \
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
# CVE-2024-4367 (UD-003): @teckel/vue-pdf bundles pdfjs-dist 2.7.570, whose default evaluates generated font code. pdf.js's
# documented mitigation is isEvalSupported:false; vue-pdf copies the src object into getDocument, so set it where upstream builds it.
RUN set -eux \
 && f=client/components/readers/PdfReader.vue \
 && test "$(grep -c '^        url: this.ebookUrl,$' "${f}")" = 2 \
 && sed -i 's/^        url: this.ebookUrl,$/        url: this.ebookUrl,\n        isEvalSupported: false,/' "${f}" \
 && test "$(grep -c '^        isEvalSupported: false,$' "${f}")" = 2

# ---- client (Nuxt 2, static output): only client/dist is shipped ----
FROM base AS client
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
COPY --from=src /src/client /client
WORKDIR /client
ENV NODE_OPTIONS=--max-old-space-size=4096 CYPRESS_INSTALL_BINARY=0
# --ignore-scripts: no Cypress binary download, no dependency install scripts.
RUN set -eux \
 && npm ci --ignore-scripts \
 && npm run generate \
 && test -f dist/index.html \
 && { grep -rEl 'isEvalSupported:(!1|false)' dist/_nuxt >/dev/null || { echo "client bundle lacks isEvalSupported:false (CVE-2024-4367 mitigation, UD-003)" >&2; exit 1; }; } \
 && mkdir -p /out/licenses \
 && find node_modules -type f \( -iname 'LICEN[CS]E*' -o -iname 'NOTICE*' -o -iname 'COPYING*' \) > /tmp/lics \
 && sed -i '1i node_modules/bc-missing/LICENSE' /tmp/lics \
 && while read -r f; do install -D -m 0444 "${f}" "/out/licenses/${f#node_modules/}" || { echo "cannot copy licence file ${f}" >&2; exit 1; }; done < /tmp/lics \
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
RUN set -eux && node_modules/.bin/mocha --exit dist-server/test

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
 && test -s /tmp/lics

# ---- assemble everything the runtime copies ----
FROM base AS assemble
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
COPY --from=server /server/dist-server /out/app/dist-server
COPY --from=server /server/server /out/app/server
COPY --from=server /server/index.js /server/package.json /out/app/
COPY --from=prod /prod/node_modules /out/app/node_modules
COPY --from=client /client/dist /out/app/client/dist
COPY --from=client /out/licenses /out/doc/third-party/client
COPY --from=prod /out/licenses /out/doc/third-party/server
COPY --from=src /src/LICENSE /out/doc/LICENSE
COPY --from=src /opt/ctx/lock-changes.txt /out/doc/dependency-overlay/lock-changes.txt
COPY overrides.json /out/doc/dependency-overlay/overrides.json
COPY notices/SOURCE.md /out/doc/SOURCE.md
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
 && test -f /out/app/dist-server/index.js && test -f /out/app/client/dist/index.html \
 && test ! -e /out/app/node_modules/tar && test ! -e /out/app/node_modules/prebuild-install

FROM dhi.io/node:24.24.0-debian13@sha256:d2d8b4a8cf9b669d1cdff930d1d3d0eebfbeb611458ec3132be2667bcc9ef274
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
ENV NODE_ENV=production PORT=13378 CONFIG_PATH=/config METADATA_PATH=/metadata SOURCE=docker TZ=UTC \
    FFMPEG_PATH=/usr/local/bin/ffmpeg FFPROBE_PATH=/usr/local/bin/ffprobe \
    NUSQLITE3_DIR=/usr/local/lib/nusqlite3 NUSQLITE3_PATH=/usr/local/lib/nusqlite3/libnusqlite3.so
EXPOSE 13378
VOLUME ["/config", "/metadata"]
# The server shuts down gracefully on SIGINT (server/Server.js); node as PID 1 ignores an unhandled SIGTERM.
STOPSIGNAL SIGINT
HEALTHCHECK --interval=30s --timeout=10s --start-period=60s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:13378/healthcheck').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]
ENTRYPOINT ["node", "dist-server/index.js"]

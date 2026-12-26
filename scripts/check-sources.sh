#!/usr/bin/env bash
# Build stage: fail unless every corresponding-source archive is present and holds what its name says, then write SHA256SUMS.
# Usage: check-sources.sh <dir> <app commit> <client commit> <ffmpeg version>
set -euo pipefail
dir="$1"
need() {
  local file="$1" member list
  shift
  test -s "${dir}/${file}" || { echo "GATE source-archive: ${file} is missing from ${dir}" >&2; exit 1; }
  list="$(tar -tf "${dir}/${file}")" || { echo "GATE source-archive: ${file} is not a readable tar archive" >&2; exit 1; }
  for member in "$@"; do
    grep -qE "^[^/]+/${member}\$" <<<"${list}" || { echo "GATE source-archive: ${file} does not contain ${member}" >&2; exit 1; }
  done
}
need "audiobookshelf-$2.tar.gz" package.json server/Server.js LICENSE
need "audiobookshelf-client-react-$3.tar.gz" package.json pnpm-lock.yaml next.config.ts LICENSE
foliate=("${dir}"/foliate-js-*.tar.gz)
need "$(basename "${foliate[0]}")" package.json pdf.js
need "ffmpeg-$4.tar.xz" configure libavcodec/avcodec.h
need audiobookshelf-hardened-recipe.tar.gz Dockerfile overrides.json lock/package-lock.json lock/client/pnpm-lock.yaml lock/pnpm/package-lock.json
# The runtime image has no shell or sha256sum; tests/smoke.sh checks the shipped files against this list.
cd "${dir}"
sha256sum -- *.tar.* > SHA256SUMS
cat SHA256SUMS
echo "source archives ok"

#!/usr/bin/env bash
# Regenerates lock/client/: upstream's web client pnpm-lock.yaml with domutils moved to 4.1.2 (and the two packages it needs,
# dom-serializer 3.2.0 and entities 9.0.0), using the pnpm pinned in lock/pnpm/. The build fails closed until the committed
# lock matches upstream and differs from it only as scripts/check-client-lock.mjs lists. Run on a client version bump, review
# the diff, update the expected entries in check-client-lock.mjs, then commit.
# Usage: scripts/gen-client-lock.sh <client checkout at CLIENT_COMMIT>
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
up="$(cd "${1:?usage: gen-client-lock.sh <client-checkout>}" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
mkdir "${work}/tool" "${work}/src" "${work}/home"
cp "${here}/lock/pnpm/package.json" "${here}/lock/pnpm/package-lock.json" "${work}/tool/"
(cd "${work}/tool" && npm ci --ignore-scripts --no-audit --no-fund && node node_modules/pnpm/install.js)
cp "${up}/package.json" "${up}/pnpm-lock.yaml" "${up}/pnpm-workspace.yaml" "${work}/src/"
# A clean environment, so no user npm or pnpm configuration changes the result. pnpm 12 rejects --depth Infinity.
# Lockfile-only, so the host Node need not satisfy the client's devEngines.
(cd "${work}/src" && env -i PATH="${PATH}" HOME="${work}/home" CI=true \
  "${work}/tool/node_modules/pnpm/pnpm" update domutils --depth 99 --lockfile-only --ignore-scripts --runtime-on-fail=ignore \
  --store-dir "${work}/store")
for f in package.json pnpm-workspace.yaml; do
  cmp "${up}/${f}" "${work}/src/${f}" || { echo "pnpm changed ${f}; only pnpm-lock.yaml may differ" >&2; exit 1; }
done
mkdir -p "${here}/lock/client"
cp "${work}/src/pnpm-lock.yaml" "${here}/lock/client/"
{
  echo "# sha256 of upstream's client files this lock was generated from; the build refuses to use lock/client/ if upstream's differ"
  (cd "${up}" && shasum -a 256 package.json pnpm-lock.yaml pnpm-workspace.yaml)
} > "${here}/lock/client/BASE.txt"
node "${here}/scripts/check-client-lock.mjs" "${up}" "${here}/lock/client"

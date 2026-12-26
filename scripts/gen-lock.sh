#!/usr/bin/env bash
# Regenerates lock/package.json and lock/package-lock.json: upstream's server manifest with overrides.json applied, resolved with a
# 7-day release-age cutoff (STANDARD 6.2). Run this on a version bump (the build fails closed until the committed lock matches
# upstream), review the diff and the lock-guard output, then commit lock/.
# Usage: scripts/gen-lock.sh <upstream-checkout-at-APP_COMMIT> [cutoff-date YYYY-MM-DD, default today minus 7 days]
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
up="$(cd "${1:?usage: gen-lock.sh <upstream-checkout> [cutoff]}" && pwd)"
cutoff="${2:-$(date -u -d '7 days ago' +%F 2>/dev/null || date -u -v-7d +%F)}"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
cp "${up}/package.json" "${up}/package-lock.json" "${work}/"
cp "${up}/package-lock.json" "${work}/upstream-package-lock.json"
node "${here}/scripts/apply-overrides.mjs" "${work}/package.json" "${here}/overrides.json"
(cd "${work}" && npm install --package-lock-only --ignore-scripts --before="${cutoff}")
node "${here}/scripts/lock-guard.mjs" "${work}/upstream-package-lock.json" "${work}/package-lock.json" "${here}/overrides.json"
mkdir -p "${here}/lock"
cp "${work}/package.json" "${work}/package-lock.json" "${here}/lock/"
{
  echo "# sha256 of upstream's files this lock was generated from; the build refuses to use lock/ if upstream's differ"
  echo "upstream_cutoff ${cutoff}"
  (cd "${up}" && shasum -a 256 package.json package-lock.json)
} > "${here}/lock/BASE.txt"
echo "wrote lock/ (cutoff ${cutoff})"

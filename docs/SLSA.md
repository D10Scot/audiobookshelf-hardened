# SLSA statement

- **Mode:** S (source build). Upstream [advplyr/audiobookshelf](https://github.com/advplyr/audiobookshelf) is public GPL-3.0 source with
  integrity-locked npm lockfiles. DHI has no audiobookshelf image (Mode W impossible; the research note records the 404s).
  Mode R (repackaging upstream's image) is strictly weaker and inherits an unpinned Alpine runtime with a shell, `apk` and root,
  an unchecksummed nunicode download, an unverified `sqlite3` prebuilt binary and an unsigned buildx provenance with no SBOM.
- **SLSA claim:** Designed for L3, not observed: no image has been published and verified yet.
  Publishing runs only from `main`, so nothing is observable until the first pull request merges.
- **Upstream assurance (observed 2026-11-30):**
  - The `v2.38.0` tag is annotated and unsigned, the release commit is unsigned, there are no release assets, and the upstream image
    carries unsigned buildx provenance only (no SBOM, no cosign signature, no GitHub attestation). Source integrity is therefore
    "pinned commit" (`APP_COMMIT`, the peeled commit of the tag; the build fails if the tag stops resolving to it). Upstream makes no SLSA claim.
  - DHI base images (node runtime, node `-dev`, buildpack-deps `-dev`) are checked on every build against their SLSA Build L3
    provenance and VSA (`verify-bases` job summary).
  - ffmpeg is built from the release tarball, whose detached signature is verified against the FFmpeg release signing key
    (fingerprint `FCF986EA15E6E293A5644F10B4322F04D67658D8`, committed in `keys/`). nunicode is built from a commit pin (no signature exists).
- **Why not a higher mode:** Mode S is the highest.
- **Build inputs beyond the lockfile:** the Node headers tarball (`ADD --checksum`), the ffmpeg tarball (GPG), the nunicode commit,
  and the libraries that already ship in the digest-pinned DHI `buildpack-deps` image (`libsqlite3`, `libwebp`, `libsharpyuv`).
  `sqlite3` is compiled from source (no prebuilt binary); install scripts of all other dependencies are skipped (`--ignore-scripts`).
- **Deviations:** see [known-defects.md](known-defects.md). The substantive one is KD-001: the build overlays newer dependency
  versions (including two out-of-range majors) on upstream's lockfile to clear fixable HIGH/CRITICAL advisories. The vulnerability
  gate does not pass today (KD-012), and no patch-automation pull request has been observed for FFmpeg or nunicode (KD-005).

Signing and attestation happen only inside `D10Scot/hardened-images/.github/workflows/publish-image.yml`,
on GitHub-hosted runners, keyless via GitHub OIDC. This repository can influence the build only
through the declared inputs of that workflow.

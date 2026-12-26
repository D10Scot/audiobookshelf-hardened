# SLSA statement

- **Mode:** S (source build). Upstream [audiobookshelf](https://github.com/audiobookshelf/audiobookshelf) and its web client are public GPL-3.0 source with
  integrity-locked npm lockfiles. DHI has no audiobookshelf image (Mode W impossible; the research note records the 404s).
  Mode R (repackaging upstream's image) is strictly weaker and inherits an unpinned Alpine runtime with a shell, `apk` and root,
  an unchecksummed nunicode download, an unverified `sqlite3` prebuilt binary and an unsigned buildx provenance with no SBOM.
- **SLSA claim:** Designed for L3, not observed: the published image's signature, provenance and SBOMs verify, but claiming L3 is the repository owner's decision, not yet made.
  What has been verified is listed below.
- **Verified on the first published image** (2026-12-26, `ghcr.io/d10scot/audiobookshelf@sha256:9d4aafb2920d2737945412a4a74a3b18f1e10fdaedc56f1dcf638bf94d48a40a`,
  build run [51935902276](https://github.com/D10Scot/audiobookshelf-hardened/actions/runs/51935902276)):
  - cosign signature on the index;
  - SLSA provenance on the index: signer `D10Scot/hardened-images/.github/workflows/publish-image.yml` at
    `d51fee34dd3a6a018070d9a54e611533af68d0ba`, source ref `refs/heads/main`, source digest
    `f5a3c2eafe8605ddafee9d698c2ce949c9879756`, GitHub-hosted runner;
  - SPDX SBOM attestations on the amd64 and arm64 manifests;
  - anonymous pull.
- **Upstream assurance (observed 2026-12-25):**
  - The server tag `v3.0.1` and the client tag `v1.1.0` are annotated and unsigned, and both release commits are unsigned. The server
    release has no assets; the client release has a prebuilt runtime archive, which this build does not use. The upstream image
    has buildx provenance and no SBOM attestation. Source integrity is therefore "pinned commit" (`APP_COMMIT`, `CLIENT_COMMIT`;
    the build fails if a tag stops resolving to its commit). Upstream makes no SLSA claim.
  - DHI base images (node runtime, node `-dev`, buildpack-deps `-dev`) are checked on every build against their SLSA Build L3
    provenance and VSA (`verify-bases` job summary).
  - ffmpeg is built from the release tarball, whose detached signature is verified against the FFmpeg release signing key
    (fingerprint `FCF986EA15E6E293A5644F10B4322F04D67658D8`, committed in `keys/`). nunicode is built from a commit pin (no signature exists).
- **Why not a higher mode:** Mode S is the highest.
- **Build inputs beyond the lockfile:** the Node headers tarball (`ADD --checksum`), the ffmpeg tarball (GPG), the nunicode commit,
  and the libraries that already ship in the digest-pinned DHI `buildpack-deps` image (`libsqlite3`, `libwebp`, `libsharpyuv`).
  `sqlite3` is compiled from source (no prebuilt binary); install scripts of all other dependencies are skipped (`--ignore-scripts`).
  pnpm, which installs the web client, comes from the committed `lock/pnpm/package-lock.json`, its per-architecture binary included;
  only its own script that links that binary is run. The foliate-js source archive is checked against the sha512 in the client
  lockfile. The client build (`next build`) runs with networking off.
- **Deviations:** see [known-defects.md](known-defects.md). The substantive one is KD-001: the build overlays newer dependency
  versions (including out-of-range majors) on upstream's lockfile to clear fixable HIGH/CRITICAL advisories, and KD-016 does the
  same for one package of the web client. No patch-automation pull request has been observed (KD-005).

Signing and attestation happen only inside `D10Scot/hardened-images/.github/workflows/publish-image.yml`,
on GitHub-hosted runners, keyless via GitHub OIDC. This repository can influence the build only
through the declared inputs of that workflow.

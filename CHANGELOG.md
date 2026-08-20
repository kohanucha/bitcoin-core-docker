# Changelog

## What's different from upstream

This fork keeps the same core idea — a minimal, auditable `bitcoind` container — but changes how the image is built, verified, and shipped.

### Build & reproducibility

* Base images are pinned by digest (multi-arch index) and every Alpine package is version-pinned, so rebuilds are reproducible
* The release source is verified against the signed `SHA256SUMS` (≥3 good signatures, **0 bad**) before the build starts
* Guix builder keys are vendored in-repo instead of fetched from a keyserver on every build (`update-builder-keys.sh`)
* Only Bitcoin Core 31.1 is built (upstream also built knots/inq variants and older versions)

### Security hardening

* The build now **fails on any BAD signature** (upstream only checked for ≥3 good)
* Removed dead build dependencies (`chrpath`) and vestigial flags (ccache, Berkeley DB paths)
* The final image copies exactly the five shipped binaries — no wildcard
* gpg runs in batch mode and keyboxd/gpg-agent are shut down after import, eliminating the `pubring.db.lock` hang
* Added a HEALTHCHECK that probes the node via `bitcoin-cli getblockchaininfo`
* Unit tests are disabled (build time); the `bitcoin-wallet` tool is enabled explicitly

### CI/CD

* Multi-arch image is built with buildx and pushed with BuildKit **provenance (mode=max)** and **SBOM** attestations
* Images are scanned with Trivy on a staging tag (all three architectures); release tags are promoted only after every scan passes (fails on CRITICAL/HIGH unfixed)
* GitHub Actions are pinned to commit SHAs; Dependabot keeps them current
* Docker Hub authentication uses an access token, never the account password
* Releases happen only on `vX.Y.Z+buildN` tag pushes

### Docs

* Rewritten README with RPC security guidance and a project disclaimer
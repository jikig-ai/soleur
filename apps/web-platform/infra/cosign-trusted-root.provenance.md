# cosign-trusted-root.json — provenance

Pinned Sigstore **public-good** trusted root, vendored to the deploy host and mounted
into the ephemeral cosign verifier (`ci-deploy.sh` `verify_image_signature`, ADR-087)
so image-signature verification runs against a **local** trust anchor — no live
Fulcio/Rekor/TUF egress (the container egress firewall #5046/ADR-052 blocks sigstore).

`trusted_root.json` is pure JSON (no comment syntax), so provenance lives here.

| Field | Value |
|---|---|
| Capture date (UTC) | **2026-12-03** |
| sha256 | `6494e21ea73fa7ee769f85f57d5a3e6a08725eae1e38c755fc3517c9e6bc0b66` |
| bytes | 6787 |
| mediaType | `application/vnd.dev.sigstore.trustedroot+json;version=0.1` |
| Source | Sigstore public-good TUF repo (`tuf-repo-cdn.sigstore.dev`), TUF-verified |
| Capture method | `cosign initialize` in the SHA-pinned verifier container `gcr.io/projectsigstore/cosign@sha256:57c0e93a… (v3.1.1)` (the rotation recipe below), then copied from `~/.sigstore/root/tuf-repo-cdn.sigstore.dev/targets/trusted_root.json` |
| Previous captures | 2026-07-04 (#6005, landed on main via #6011), captured in `ghcr.io/sigstore/cosign/cosign@sha256:57c0e93a…`, the same manifest digest before the verifier moved to gcr.io (#8714). The 2026-12-03 re-capture (#13329) came back byte-identical: same sha256, same 6787 bytes, so the TUF-served root had not changed in between. |
| Last live re-verify | 2026-12-03, operator-run (output in PR #13449, no committed log): a reproduction of the `ci-deploy.sh` `verify_image_signature` flags (same identity regexp, OIDC issuer, workflow-ref and repository pins, `--offline --trusted-root`) passed against this root for the GHCR copy of the live prod image `web-v0.418.16`, `ghcr.io/jikig-ai/soleur-web-platform@sha256:70850f9cf0c316d6ada621550d5c74478d8f341cd433749187bf6ece9db5b588` (rc 0). Production verifies the same digest via its zot ref. |

## Integrity / TOFU note

The `sha256` above is a **trust-on-first-capture** anchor: `cosign initialize` TUF-verifies
the root at capture time; this record + the CI capture-age gate guard against silent
substitution afterward. Pinning a local root **disables TUF revocation propagation** — a
compromised-then-rotated Sigstore key stays trusted here until a human re-captures. That is
the deliberate trade-off of an air-gapped root (security-sentinel HIGH #2, ADR-087).

## Staleness

Sigstore's `trusted_root.json` has **no root-level expiry** — current CA/tlog/ctlog/tsa key
material is open-ended; the only `validFor.end` timestamps in the file are 2022 (retired
keys), always in the past by design. So "parse expiry, fail within N days" does **not** map
onto this structure. The actionable staleness signal is the **capture age**: when Sigstore
rotates to new key material, a stale pinned root will not contain it and new signatures
fail to verify. `apps/web-platform/infra/cosign-trusted-root-staleness.test.sh` fails CI once
this capture date exceeds the re-capture threshold, forcing a periodic re-capture +
re-verify against a live signed image. `IMAGE_VERIFY_MODE` has defaulted to `enforce` since
#6129, so a stale root fail-closes every deploy.

## Rotation recipe

```sh
# On a network-connected machine, re-capture the current public-good root. The verifier image is
# pulled from gcr.io since #8714 (same digest as the ghcr.io ref the 2026-07-04 capture used):
d=$(mktemp -d)
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/out -v "$d":/out \
  gcr.io/projectsigstore/cosign@sha256:57c0e93a829ae213ab4273b5bd31bc24812043183040882d7cc215a12b5a6870 initialize
cp "$d/.sigstore/root/tuf-repo-cdn.sigstore.dev/targets/trusted_root.json" \
  apps/web-platform/infra/cosign-trusted-root.json
# Then update the Capture date + sha256 above, and re-verify a live signed digest offline.
```

# cloudflared — CI pin provenance

Analysis of record for the `CLOUDFLARED_VERSION` / `CLOUDFLARED_SHA256` pin
replicated across `.github/` (13 sites in 11 workflows: 6 env-form pairs + 7
call-site literals; canonical = `apply-web-platform-infra.yml`'s env pair, every
other site pinned equal by the terraform-target-parity census). Read by
`cloudflared-pin-staleness.test.sh` (CI gate) and by the `Detect cloudflared pin
staleness` poll step in `.github/workflows/rule-audit.yml` (detection, 1st +
15th). Mirrors the shape of `inngest-cli.provenance.md` so the sidecars share
one parseable format.

**The pin is the trust store.** Cloudflare's 2026-10-20 advisory disclosed that
the private keys of eight eMudhra (emSign) intermediate CA certificates are
compromised; cloudflared `>= 2026.10.2` removes them from the trusted set. Every
CI bridge run downloads the pinned `cloudflared-linux-amd64` release binary and
sha256-verifies it before opening the tunnel — a stale pin re-ships the
vulnerable client to the management plane. **Go toolchain co-invariant (#13770,
ADR-343):** any pinned release MUST also be built with **Go >= 1.24** (`2026.12.2`
ships on Go 1.27.5), which enables `X25519MLKEM768` by default in `crypto/tls` for
`cloudflared access tcp` (which rejects `--post-quantum`) and supports strict hybrid
PQ mode (`TUNNEL_POST_QUANTUM=true`, `X25519MLKEM768`-only via `TUN-11734`, TLS 1.3
minimum via `TUN-11733`, and `api.cftunnel.com:443` bootstrap via `TUN-11732`) on
the `web-2` and `soleur-bastion` `cloudflared tunnel run` connectors. Treat every
row below as load-bearing.

| Field | Value |
|---|---|
| Pinned version | **2026.12.2** |
| Upstream release date | 2026-12-17T17:26:42Z |
| Capture date (UTC) | **2026-12-29** |
| Superseded | 2026.12.0 — unblocked `TUN-11732` via conditional `soleur_egress_cf_bootstrap` bastion egress (#14823), picking up Go 1.27.5 / `x/net v0.64.0` fixes (`GO-2026-7037/7038/7039/7049/7051/7052`), `TUN-11733` (TLS 1.3 minimum), and `TUN-11734` (`X25519MLKEM768`-only strict curve list); eMudhra advisory floor stays 2026.10.2 (2026.10.3 for non-Homebrew macOS) |

## Current pin

Release tag: **2026.12.2** (bare semver — cloudflared tags carry no `v` prefix).

| Asset | sha256 |
|---|---|
| cloudflared-linux-amd64 | `758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2` |
| cloudflared-linux-amd64.deb | `a260a36f2ca67f64f71c8cdfda0e1c7a5c8bc32c6da0bb186f4a3e4481a11ac9` |

Each row was re-verified at bump time by downloading the real release asset and
re-hashing it (`curl -sSfL <url> | sha256sum`), never pasted from docs or
release notes — per the composite-action headers and the 2026-03-21
server-provisioning learning (Session Error #4). The bare binary row is the
artifact the two `cf-tunnel-*-bridge` composites install; the `.deb` row is the
artifact `cloud-init.yml` and `bastion-cloud-init.yml` install:

`https://github.com/cloudflare/cloudflared/releases/download/2026.12.2/cloudflared-linux-amd64`
`https://github.com/cloudflare/cloudflared/releases/download/2026.12.2/cloudflared-linux-amd64.deb`

## Previous known-good pin

**This is the rollback target.** The bump erases the superseded checksum from
every `.github/` pin site, so without this section it survives only in git
history — a git-archaeology exercise under incident pressure. Asserted by the
staleness gate's previous-known-good check; rotate it on every bump.

| Asset | sha256 | Superseded |
|---|---|---|
| cloudflared-linux-amd64 | `55a73f40dfac9bee4a3bde83d8e8ff9364ba35816c4921adca949dc4fb9ba3ef` (2026.12.0) | 2026-12-29 |
| cloudflared-linux-amd64.deb | `463f9762f77350d19cccfa2e8a518f7d69465af9532ef68427c6d1f740c5417d` (2026.12.0) | 2026-12-29 |

Recovery: a rollback is a coherent revert of every `.github/` pin site, both
composite-action `e.g.` claims, both `.deb` cloud-init templates
(`cloud-init.yml` and `bastion-cloud-init.yml`), any test fixture pinning
`cloudflared-version` (`git grep -n 'cloudflared-version' apps/web-platform/test/`),
and this sidecar (`Pinned version`, `Upstream release date`, `## Current pin`, and rotating `## Previous
known-good pin` to `2026.12.2`; previous==current reds the gate, deliberately).
**Check the advisory floor before rolling back:** 2026.12.0 is above the
2026.10.2 eMudhra floor and ships on Go 1.27.4, so a coherent rollback to
2026.12.0 stays compliant; a rollback below 2026.10.2 re-opens the compromise.
The version floor itself is enforced by `scripts/cloudflared-compliance-probe.sh`
and the census monitor's `client_version` classifier, not by this gate — so a
coherent rollback to a post-floor pin stays sanctioned.

## Drift threshold (the poll's trip point — recorded here so the two cannot diverge)

The `rule-audit.yml` poll (`Detect cloudflared pin staleness`) files the
`cloudflared-pin-drift` issue when the pinned version is **`>= 5` stable
releases behind `releases/latest` OR the pinned release's upstream date is
`>= 45` days old** — the same thresholds the inngest pin poll carries. The
offline `MAX_AGE_DAYS=60` in `cloudflared-pin-staleness.test.sh` is the backstop
for the poll's OWN failure — the two mechanisms are different failures, not
redundancy.

## Version-scoped claim register

The staleness gate's claim check enforces that `e.g. <version>` claims in the
two composite actions name the pinned version. **The claim phrasing contract is
`e.g. X.Y.Z`** inside the `cloudflared-version` input description — write it in
the canonical form when re-stamping. The REQUIRED claim locations (each must
carry >= 1 claim) are `.github/actions/cf-tunnel-ssh-bridge/action.yml` and
`.github/actions/cf-tunnel-registry-bridge/action.yml`.

| Claim | Location | Status |
|---|---|---|
| `cloudflared-version` input example names the pinned release | `.github/actions/cf-tunnel-ssh-bridge/action.yml` (`e.g. 2026.12.2`) | Re-stamped at the 2026.12.2 bump |
| `cloudflared-version` input example names the pinned release | `.github/actions/cf-tunnel-registry-bridge/action.yml` (`e.g. 2026.12.2`) | Re-stamped at the 2026.12.2 bump |

## Refresh recipe (capture date aged out, pin unchanged)

Use when the age gate reddens but upstream has **not** moved: re-confirm the two
release assets still resolve upstream (`curl -fsSI` both URLs above), then
re-stamp `Capture date (UTC)`.

**Do not re-stamp the date to clear a red gate without doing the work.** The
date is an attestation that the analysis above is current; typing today's date
makes the backstop permanently green while the analysis rots. If upstream HAS
moved, use the bump procedure below instead.

## Bump procedure

1. **Rotate `## Previous known-good pin`** to the pin you are about to replace,
   with today's date. Do this FIRST.
2. **Resolve the target:** `gh api repos/cloudflare/cloudflared/releases/latest`
   → tag (bare semver, no `v` prefix). Confirm the tag is `>=` the advisory
   floor — a bump below floor is a compliance regression, not a rollback.
3. **Recompute both checksums against the real release assets** —
   `curl -sSfL` the `cloudflared-linux-amd64` binary and the
   `cloudflared-linux-amd64.deb` at the target tag and `sha256sum` each. Never
   paste a checksum from docs, release notes, or prior output.
4. **Update every `.github/` pin site together** — the census
   (`terraform-target-parity.test.ts`, Guard 1) discovers them; do not restate
   the file list here. Both `e.g.` claim comments in the two composite actions
   move with the bump (claim register above), along with any test fixture
   pinning `cloudflared-version` (`git grep -n 'cloudflared-version' apps/web-platform/test/`).
5. **Update the two `.deb` install pairs outside `.github/`** — `cloud-init.yml`'s
   `CLOUDFLARED_VERSION`/`CLOUDFLARED_SHA256` and the bastion template's
   `bastion-connector.sh install <version> <deb-sha256>` line in
   `bastion-cloud-init.yml`. Both carry the `.deb` sha, not the binary's; the
   staleness test's parity rows hold them to this sidecar. **The bastion takes a
   bump only through a bastion replace** (#12867, plan F4): the line is part of its
   user data, read once at first boot. While the bastion is a connector holder
   (`tunnel_connector_holders` names `bastion`), a bump to that line is a
   `bastion-host-replace.yml` run, planned like any other bastion replace; until
   that run lands, the tunnel connector census's version check flags the bastion's
   connector if it falls below the advisory floor. While the bastion is not a
   holder, the line sits inside the template's connector block and the bump does
   not change its render.
6. **Re-stamp `Capture date (UTC)` + the `Pinned version` header row**, then run
   `bash apps/web-platform/infra/cloudflared-pin-staleness.test.sh` — it must
   exit 0 — and `bash scripts/cloudflared-compliance-probe.sh` — it must print
   `PINS_OK`.

Agent entry point:

```
/soleur:one-shot "refresh the cloudflared pin provenance sidecar per apps/web-platform/infra/cloudflared.provenance.md section 'Bump procedure'"
```

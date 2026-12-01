---
title: "iron-proxy dependency review: NFR-034 bus factor and the AP-012 checklist (gate A-5)"
date: 2026-12-01
issue: 11637
epic: 9842
gate: "A-5 of knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md"
adr: "knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md"
pin: "apps/web-platform/infra/iron-proxy-image.provenance.md"
owners: "CTO agent (bus-factor substance); CLO agent (the AP-012 section)"
---

# iron-proxy dependency review (2026-12-01)

The egress credential injector of ADR-325 runs the third-party iron-proxy image. Gate A-5 requires,
before any production configuration references that image, that it is mirrored to our registry and
pinned by digest, and that this review and the AP-012 checklist are complete. This file is the
review and the checklist. The pin itself lives only in
`apps/web-platform/infra/iron-proxy-image.provenance.md`.

## What we depend on

| Item | Value | Label |
|---|---|---|
| Image | the index pinned in the provenance file (Docker Hub tag `0.56.0`; two platforms, two build attestations) | measured 2026-12-01 |
| Source | `github.com/paradigmxyz/iron-proxy`, tag `v0.56.0` = commit `3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04` (committed 2026-11-04) | measured 2026-12-01 |
| Licence at that commit | Apache-2.0 | measured 2026-12-01 |
| Base image | upstream `Dockerfile.release` is `alpine:latest` plus the release binary; the image config carries no labels (no `org.opencontainers.image.source`) | read from file; labels measured 2026-12-01 (`crane config`, amd64 child) |
| Size of the code | about 1.5 MB of Go, 134 module requirements in `go.mod` at `v0.56.0` | measured 2026-12-01 (GitHub API) |

## NFR-034 bus-factor review

Measured 2026-12-01 through the GitHub API.

| Signal | Reading |
|---|---|
| Owner | the `paradigmxyz` organization |
| Archived or disabled | no |
| Contributors (non-bot) | 15; one maintainer authored 166 commits, no other contributor more than 2 |
| Commits since 2026-09-01 | 32 by 11 authors; the same maintainer 20, dependabot 4, nine others 1 each |
| Releases | v0.54.0 2026-10-21, v0.55.0 2026-11-02, v0.56.0 2026-11-04, v0.57.0 2026-11-18, v0.58.0 2026-11-18, v0.59.0 2026-11-19, v0.60.0 2026-11-25, v0.61.0 2026-11-25 |
| Last push | 2026-11-29 |
| Popularity | 892 stars, 76 forks, 49 open issues |
| Published security advisories | 2: GHSA-wr9r-h2x5-jqjc (high, patched 0.53.0) and GHSA-vfgh-6jv3-4348 (medium, patched 0.50.0); both predate the pinned 0.56.0 |

**Verdict.** Bus factor 1: the project is in practice one maintainer, with a fast release cadence.
Ruled by CTO agent, 2026-12-01: accepted for dark adoption only (broker flag off). It must be
reviewed again before the flag leaves dark.

**Mitigations.**

1. Digest pin. The image is pinned by index digest, so an upstream re-tag or a compromised later
   release cannot change what we run.
2. Two private copies. GHCR (zot's restore source, ADR-169) and zot (the production pull path,
   ADR-096) both hold the pinned index, so an upstream deletion does not take the image away.
3. Source recorded. The tag, commit and licence at the pinned version are recorded in the
   provenance file.
4. Fork-and-build fallback. If upstream disappears or goes hostile, we fork the repository at the
   recorded commit and build the binary and image ourselves (goreleaser config and
   `Dockerfile.release` are in the repository). Owner: the CTO agent, on the trigger. Size: a
   single Go binary, about 1.5 MB of source and 134 module requirements; the Alpine base would be
   pinned by digest in our own build.

**If the upstream digest disappears from Docker Hub.** Nothing breaks while both private copies
hold it: production pulls from zot, and zot restores from GHCR. A re-mirror is then impossible,
so the copies must not be deleted, and the fork-and-build fallback becomes the path for any change.
Run the `verify` mode of `.github/workflows/iron-proxy-image-mirror.yml` to confirm both copies
still hold the pin.

**Re-review triggers.** Any one of these re-opens this review:

- any change of the pinned version (every re-pin also re-reads the licence at the source tag);
- before the broker flag leaves dark;
- the maintainer leaves, or the repository is archived, transferred or relicensed;
- 90 days with no release;
- a GHSA touching the grpc transform, allowlist, secrets, tunnel or TLS code.

## AP-012 new-vendor checklist

Ruled by CLO agent, 2026-12-01 (the operator keeps an optional veto). iron-proxy is not a vendor
and not a processor: it is third-party software we run ourselves, and no data reaches Paradigm or
Docker. The checklist is completed anyway because gate A-5 names it.

Three conditions hold every N/A answer below:

1. The N/A answers depend on gate B-9. That iron-proxy opens no outbound connection of its own is
   unmeasured, not a fact; if B-9 finds any connection other than through the forwarder, items 2-6
   re-open.
2. The flag-on processing is the PA-2 extension owned by gate B-8. This checklist does not
   discharge it.
3. The N/A answers rest on there being no new recipient, not on gate A-4.

| # | Item | Answer |
|---|---|---|
| 1 | Expense ledger | N/A: zero cost, no account, no contract. Storage is under the existing Hetzner Volume (registry, 60 GB) and GitHub rows; operations decides any ledger change. |
| 2 | DPA | N/A: no processor. GHCR is used under the existing GitHub terms, zot under the existing Hetzner AVV; the image holds no personal data. |
| 3 | Privacy Policy | N/A: no new recipient, category, basis or activity. |
| 4 | Data Protection Disclosure 4.2 | N/A: as item 3. |
| 5 | GDPR Policy 2.2, 3.x, 4.2, 6 and 10 | N/A: as item 3. B-8 owns the register amendment at flag-on. |
| 6 | International transfer | N/A: the image flows in from a US source; no personal data goes out. |
| 7 | Grep the legal documents for blanket statements the change could contradict | Run; nothing new (below). |

**Item 7, the grep.** Run 2026-12-01 over `docs/legal` and `plugins/soleur/docs/pages/legal`:

```bash
grep -rniE 'container image|docker hub|image registr|iron-?proxy' docs/legal plugins/soleur/docs/pages/legal | wc -l
# 0
grep -rniE 'sub-?processor|EU[- ]only|only (in|within) the EU|container image|docker hub|registr(y|ies)' docs/legal plugins/soleur/docs/pages/legal | wc -l
# 218 lines in 12 files
```

The 218 broad hits are sub-processor lists, company-registry numbers, the code-static template
registry, and the "EU-only hosting" statements (for example Privacy Policy, "hosted on Hetzner data
centres in the EU -- EU-only processing"). Those statements are about where personal data is
processed. The mirror copies a container image with no personal data into GHCR, which already holds
every one of our images under the existing GitHub row, and into zot on Hetzner in the EU. No
statement is contradicted. Two runtime contradictions are already known and owed elsewhere, not
re-argued here: the DPIA memo's section 11 (the "TLS end-to-end" residual and Schedule 4 item 18 (v))
and section 13 item 4 ("no network egress by default").

**Licence (CLO ruling L3).** Copying the unmodified image into a private registry and running it
only on our hosts is reproduction under Apache-2.0 section 2, not distribution under section 4, so
there is no NOTICE or publication duty; the same digest keeps upstream notices intact. The image is
`alpine:latest` plus the binary, so it carries Alpine packages under other licences (GPL-2.0
BusyBox among them). Condition: every copy stays private. The mirror engine reads the GHCR package
visibility and fails unless it is `private`, before the copy reaches zot; zot stays non-public
(otherwise #10136 is void). A public copy is redistribution and needs a CLO re-ruling first. The
name is used only to identify the software (section 6).

**Docker Hub terms.** The mirror pulls anonymously, which is use under Docker's terms with no
account; it is IP-rate-limited and sends only the runner IP and request metadata. Production
already pulls `ubuntu/squid` this way. Terms: `https://www.docker.com/legal/docker-terms-use/`
(the old `docker-terms-service` URL redirects there); limits:
`https://docs.docker.com/docker-hub/usage/`. Both retrieved 2026-12-01.

**What becomes an operator decision (CLO ruling L6).** Only if (a) an account, click-through or
paid terms are accepted with Docker, Paradigm or a new provider; (b) a copy is made public; (c) B-9
or later evidence shows iron-proxy connecting other than through the forwarder; (d) a re-pin lands
on a non-permissive licence; (e) the zot exposure that voids #10136 happens.

## PR-3 obligations

The single list. ADR-325's amendment and the DPIA memo's section 14 point here.

1. Before any production configuration references the image, a green `mirror` run and a green
   `verify` run (at least three hours later) are recorded in the provenance file: run ids, the
   observed index digest at GHCR and zot, and the GHCR visibility.
2. Production configuration references the image by the pinned digest from zot, never by tag and
   never from Docker Hub.
3. The CLO re-screen of section 13 item 5 of the DPIA memo confirms gate A-5 against that run.
4. Gate B-9 is measured (no connection except through the forwarder; fail closed with the hook
   down), and this file's AP-012 answers are re-confirmed against it.
5. This bus-factor review is repeated before the broker flag leaves dark.
6. The guard in `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` that forbids any
   production reference to the image is narrowed, in the same PR, to allow exactly the reference
   PR-3 adds.

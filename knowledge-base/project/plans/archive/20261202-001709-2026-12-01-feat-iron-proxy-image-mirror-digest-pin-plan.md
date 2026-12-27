---
title: "feat: mirror and digest-pin the iron-proxy image (gate A-5, PR-2 of #11637)"
date: 2026-12-01
slug: feat-iron-proxy-image-mirror-digest-pin
branch: feat-one-shot-iron-proxy-image-mirror-pr2
issue: 11637
pr: 13316
brand_survival_threshold: none
---

# feat: mirror and digest-pin the iron-proxy image (gate A-5, PR-2 of #11637)

## Enhancement Summary

**Deepened on:** 2026-12-01. Mandatory gates 4.6, 4.7, 4.10, 4.11, 4.12, 4.13 checked; plan-review (3 reviewers) findings applied before this pass.

### Key Improvements

1. Per-child verification replaces whole-index `crane validate` (#7378), which would have reddened every run.
2. GHCR visibility is asserted right after the push, before the copy reaches zot, and its API path is self-tested pre-merge.
3. The rehearsal runs both hops on the production-pinned zot, so the second hop and the target count are proven before merge.

### New Considerations Discovered

- zot retention matching is unanchored (measured on v2.1.22).
- Live-verified: upstream tag v0.56.0 = commit 3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04 (`gh api repos/paradigmxyz/iron-proxy/git/ref/tags/v0.56.0` → `commit 3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04`); LICENSE at that tag is Apache License 2.0; crane pin `v0.20.2` / `c14340087103ba9dadf61d45acd20675490fd0ccbd56ac7901fc1b502137f44b` (64-char) in `build-inngest-config-bundle.yml`.
- No repo precedent for a CI-local registry; the rehearsal reuses the production zot pin rather than adding a new image literal.

## Overview

Step 3 of the credential broker sequence the CTO ruled on #11637 (2026-11-19). The egress
credential injector (ADR-325) runs the third-party iron-proxy image. Before any production
configuration may reference that image, gate A-5 of the 2026-11-18 DPIA re-screen requires that
the image is copied into a registry this project controls, pinned by digest, and that two
records exist for it: the dependency-stability (bus-factor) review that NFR-034 asks for, and the
new-vendor checklist of AP-012. This plan delivers the copy mechanism, the pin, and the two
records. It adds no production configuration that uses the image; the broker stays dark.

`Ref #11637` (not Closes: PR-3 remains). Epic #9601, parent #9543 (as #11637 states). Draft PR #13316.

All technical forks were ruled by the CTO agent, legal items by the CLO agent, operations items
by the COO agent: `knowledge-base/project/specs/archive/20261202-001709-feat-one-shot-iron-proxy-image-mirror-pr2/decision-challenges.md`
(rows T1-T10, L1-L6, O1, R1-R2). The operator answers no technical question.

## Research Insights

### Premise Validation

- #11637 OPEN (CTO ruling comment 7006086781 step 3 is this PR). PR-1 (#12967) merged as 1dda5c4301.
- Gate A-5 text holds at `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`
  (section "Gates", item A-5). ADR-325 is `adopting`; its NFR-034 consequence names mirroring and a
  bus-factor review as adoption preconditions.
- Upstream `docker.io/ironsh/iron-proxy@sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff`
  still resolves (tag 0.56.0); it is an OCI index (amd64, arm64, two attestation manifests). Latest is 0.61.0.
- GHCR `jikig-ai/iron-proxy` does not exist (404): no collision. No open PR names the mirror.
- The A-5 scope guard exists only as a plan check: `git grep -nE "iron-proxy|ironproxy" -- apps/web-platform/server apps/web-platform/lib apps/web-platform/supabase` is empty, and no test enforces it.

### Property List

1. P1: a copy of the exact measured image (digest D) exists in a registry we control, and survives
   loss of Docker Hub and loss of zot.
2. P2: the production pin of the image is one recorded value that anything consuming it reads (no
   second literal), and it equals the spike-measured digest.
3. P3: the copy is made only by an operator-authorized run, fails closed, and proves at each target
   that the digest equals the pin and the blobs are present.
4. P4: the copy survives zot retention (tag kept, index children kept).
5. P5: no production configuration references the image until PR-3 (A-5 "before production config references it").
6. P6: the NFR-034 bus-factor review and the AP-012 checklist exist, with recorded decisions and re-review triggers.
7. P7: every mirrored copy stays private (licence condition, L3).

### Cut List

- Cosign signature over D (T7) → P3 is met by digest equality plus `crane validate`; nothing verifies a signature until PR-3 → cut to PR-3.
- Restore-set inclusion (T2) → P1's zot-loss half is met by the GHCR copy; restore inclusion needs a signature (restore engine exits 4 unsigned) → PR-3.
- Red-on-age staleness gate (T6) → no property needs it before deployment; weekly upstream releases would keep it red → record-only triggers.
- Sentry check-in (T4) → a one-shot dispatch has no schedule; the red run is the signal.
- `.tf` variable for the pin (T5) → would be production config (violates P5) → provenance sidecar instead.
- Expense ledger row (R1) → the ledger owner ruled no row.

### Research Reconciliation

| Claim | Reality | Plan response |
|---|---|---|
| "Mirror to our registry" could mean zot only | zot is refilled only from GHCR (ADR-169); a zot-only copy dies with a zot recut once Docker Hub drops D | Copy to GHCR then zot (T2) |
| zot keepTags patterns are anchored | zot v2.1.22 `pkg/retention/matcher.go` uses Go `regexp.MatchString`, unanchored (measured 2026-12-01) | Guard (b) applies unanchored semantics (R2) |
| `crane digest` equality proves the copy | The restore engine header records a green `crane digest` over missing layer blobs | `crane validate --remote` at each target (T3) |
| The image is Apache-2.0 | Release image is `alpine:latest` + binary, so it carries Alpine packages incl. GPL-2.0 BusyBox | Every copy private; GHCR visibility asserted (L3) |
| The image does not phone home | The spike ran with no route out; outbound connections are unmeasured (gate B-9) | Records say "unmeasured, B-9" (L1) |
| A restore "tags manifest" file exists to keep iron-proxy out of | The restore set is derived at run time by `scripts/registry-pull-path-health.sh --prepare` | Guard (e) scans that script and `scripts/registry-restore-from-ghcr.sh` for the image name |

## Files to Create

- `apps/web-platform/infra/iron-proxy-image.provenance.md` — production pin sidecar (T5, PR-S1). One `| Pin |` table with three separate fields: `digest` (D, `sha256:` + 64 lowercase hex), `upstream_repo` (`docker.io/ironsh/iron-proxy`), `mirror_tag` (`v0.56.0`); the engine builds `docker.io/ironsh/iron-proxy@D`, `ghcr.io/jikig-ai/iron-proxy:v0.56.0` and zot `jikig-ai/iron-proxy:v0.56.0` from them. Also: source tag v0.56.0 = commit `3d96ce8dd2ca093051b75ccb0c9e5e1db52d1c04`, licence at that commit, upstream `org.opencontainers.image.source` label (drives GHCR repo linking), retrieval date, GHCR and zot locations. Run ids are NOT recorded here by this PR (PR-D5): they are posted on #11637 after the runs and written here by PR-3.
- `scripts/iron-proxy-image-mirror.sh` — the single engine (T4). Accepts exactly `--mode mirror|verify|rehearse` and rejects any other argument (PR-D7). Reads the three pin fields with one parser and refuses zero or more than one Pin row or a malformed digest. `set -euo pipefail`. Per copy 3 bounded attempts of `timeout 180`. Two hops in every write mode: source → hop-1 target, then hop-1 target → hop-2 target (mirror: docker.io → GHCR → zot; rehearse: docker.io → `localhost:5000/a` → `localhost:5000/b` on a throwaway zot started with `docker run` from the production pin in `apps/web-platform/infra/zot-image.provenance.md` (no new image literal; no repo precedent for a CI-local registry, so this uses the same registry software as production), so the second hop and the target count are proven pre-merge, PR-K5). Verification per target (PR-D1, PR-K1): `crane digest` == D; then read the index by digest and, per child, `crane validate --remote` on each platform child and `crane blob` presence for each attestation child's layers (the per-child routine shape of `scripts/registry-restore-from-ghcr.sh`, #7378: a whole-index validate fails on in-toto layers). Visibility function `assert_ghcr_private` (PR-D2, PR-K3): mirror mode runs it right after the GHCR push and before the zot copy; verify runs it again; rehearse runs it against the existing private package `soleur-inngest-bootstrap` to prove `GITHUB_TOKEN` + `packages: read` can read org package visibility (an unreadable visibility fails, never reads as private). Prints `IRON_PROXY_MIRROR target=<ref> digest=<D> children=ok` per target and exits non-zero unless every target printed it; last line `IRON_PROXY_MIRROR_DONE mode=<mode> targets=<n>` (mirror 2, verify 2, rehearse 2). Also a `--mode print-pin` no-network mode that prints the parsed fields, for the test (PR-K8).
- `.github/workflows/iron-proxy-image-mirror.yml` — triggers `pull_request` (paths: the workflow, the engine, the sidecar) and `workflow_dispatch` with exactly one input `mode` (choice: mirror, verify). Jobs (PR-D3, PR-K7): `rehearse` (pull_request only; throwaway zot from the zot provenance pin; `packages: read`; no environment, no prd secret); `mirror` (`if: github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main' && inputs.mode == 'mirror'`, `environment: infra-privileged`, `packages: write`, bridge with push login); `verify` (same gate with `inputs.mode == 'verify'`, `packages: read`, bridge with `skip-docker-login: 'true'` and the `ZOT_PULL_*` read credential, engine does its own origin-reachability check per the bridge header). Crane install copies only the `CRANE_VERSION`/SHA256 curl, `sha256sum -c` and tar lines (hard-fail, the `reusable-release.yml` blocking precedent), not the soft-fail `zot_mirror` step; `runs-on: ubuntu-24.04` x64 (tarball is `Linux_x86_64`) (PR-K6). Each bridge caller copies the bridge's caller-side teardown step verbatim. Final step per write job requires `IRON_PROXY_MIRROR_DONE mode=<mode> targets=2` in the engine log (T4; proves the engine step was not skipped). Step summary prints the source and per-target digests. No `continue-on-error` and no `|| true` on engine steps; no `schedule`, no `push`. Dispatch-only workflows can take 30+ min to appear after merge (`registry-zot-inventory.yml` precedent); the post-merge ACTION is not time-critical, so no push-registration trigger (PR-S5).
- `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` — no-network vitest guards, Guards 1-4 below; its own JS parser for the sidecar, compared against `bash scripts/iron-proxy-image-mirror.sh --mode print-pin` output.
- `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` — NFR-034 bus-factor review (T9) plus section "AP-012 new-vendor checklist" (L1, L1b, L3, signed "Ruled by CLO agent, 2026-12-01"). Holds the single list of PR-3 obligations (PR-D8); ADR-325 and memo section 14 point to it.

## Files to Edit

- `apps/web-platform/test/repo-wide-suites.ts` — register the new suite (it reads `.github/workflows/`, `scripts/` and `cloud-init-registry.yml`; `test/repo-wide-containment.test.ts` fails otherwise, and the `unit` project would skip it on workflow-only diffs) (PR-K2).
- `apps/web-platform/test/infra/egress-injector-spike/iron-proxy-image.provenance.md` — add one pointer line naming only the production sidecar path (it must not repeat the image ref: `injector-spike-docker.test.sh` takes the first backticked ref in the file, `head -1`) (PR-K9). The measured Pin row stays unchanged (T5).
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` — append section 14 (L4 wording; the mirror limb's run id lands in the provenance file through the PR that first references the image, PR-D5) and frontmatter key `addendum_2026_12_01`; nothing else (not docs/legal, so A-4 holds).
- `knowledge-base/engineering/architecture/nfr-register.md` — NFR-034 gains row "Egress Injector (iron-proxy image)", status Partial, enforced by the guard test and the mirror workflow (T9).
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md` — short dated amendment 2026-12-01 via soleur:architecture, pointing at the review file and the sidecar; status stays adopting (T9, PR-S2).
- `knowledge-base/engineering/architecture/diagrams/model.c4` (and `views.c4` if the CI view lists elements) — external `dockerHub` system and the CI-mirror read edge (T9).

Not edited (A-4): anything under `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `web-egress-toggle.tsx`, DPA Schedule 4, GDPR Policy section 9. Not edited (P5): any `.tf`, any `cloud-init-*.yml`, anything under `apps/web-platform/server|lib|supabase`, `knowledge-base/operations/expenses.md` (R1).

## Merge Effect

Does merging this PR alone mutate production? Yes, through the ordinary web-platform release, not through anything that names the image. Corrected at review 2026-12-01 (git-history seat): the earlier text said "no registry or host state changes". Two push workflows fire by path: `apply-web-platform-infra.yml` (`apps/web-platform/infra/**`, matched by the new provenance sidecar; no `.tf` changes, so its plan is empty, the same as the `egress-gw-image.provenance.md` and `zot-image.provenance.md` precedents), and `web-platform-release.yml` (`apps/web-platform/**`, matched by the new test and the sidecar; its `check_changed` gate sees `apps/web-platform/` changed, so it publishes a patch release: a new `soleur-web-platform` image pushed to GHCR and cosign-signed, a `web-v*` tag and GitHub release, and a deploy of that unchanged app code through the `workflow_run` arm). The apply's empty plan is expected, not verified from git. The mirror workflow has no push trigger. The engine sits in `scripts/` (precedent `scripts/registry-restore-from-ghcr.sh`), so it does not widen the infra-apply trigger. The PR body's first line states this.

Corrected again at the fix-round review 2026-12-02 (architecture seat): the branch also touches `plugins/soleur/skills/plan/references/plan-sharp-edges.md` (the compound phase's routed sharp edge) and `apps/web-platform/infra/inngest-bootstrap-mirror-only.test.sh`. So the merge also fires `version-bump-and-release.yml` (a Soleur plugin patch release: a `v*` tag and GitHub release), `deploy-docs.yml` (the docs site redeploy, from the push path and again after the plugin release), and `mint-inngest-bootstrap-tag.yml`, whose dry-run decide step compares only the `cp`-staged image carriers and so decides noop for a test-file change. None of these names the image.

## Scope Check

Brief: the one-shot arguments for PR-2 (frontmatter issue 11637, CTO ruling comment 7006086781 step 3).

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "mirror the iron-proxy image to our registry and pin it by digest" | sidecar pin, engine, workflow (T1-T5, T8) | mapped |
| 2 | "the NFR-034 and AP-012 records" | dependency review with AP-012 section; NFR-034 row | mapped |
| 3 | "NOT in scope: no production config referencing the image, no session CA, router, mTLS hook, NO_PROXY change or SandboxNetworkAccess allow" | Guard 3; Not-edited list | mapped |
| 4 | "Production writes ... need the operator's explicit go-ahead: name each as one plain ACTION" | Operator ACTIONs; Post-merge ACs | mapped |
| 5 | "A-4 holds: no edit to docs/legal, the published legal mirror, web-egress-toggle.tsx copy, DPA Schedule 4 or GDPR Policy section 9" | Not-edited list; AC6 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/web-platform/infra/iron-proxy-image.provenance.md` | "pin it by digest" | asked |
| `scripts/iron-proxy-image-mirror.sh` | "mirror the iron-proxy image to our registry" | asked |
| `.github/workflows/iron-proxy-image-mirror.yml` | "mirror the iron-proxy image to our registry" | asked |
| `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` | "the NFR-034 and AP-012 records" | asked |
| NFR-034 register row | "the NFR-034 and AP-012 records" | asked |
| `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` + `repo-wide-suites.ts` entry | — | inferred — justification: CTO T6; the pin and the A-5 "before production config references it" condition must hold after merge against any later PR, which only a CI guard enforces |
| Spike sidecar pointer line | — | inferred — justification: CTO T5; keeps the measured record and the production pin linked without a second source |
| DPIA memo section 14 | — | inferred — justification: CLO L4; gate A-5 bookkeeping in the memo that defines the gate (not docs/legal, A-4 unaffected) |
| ADR-325 amendment, C4 `dockerHub` node, squid follow-up issue | — | inferred — justification: CTO T9 and plan gate 2.10 (image source of truth for an adopting ADR); the squid issue per wg-when-an-audit-identifies-pre-existing |

### Split Assessment

- Subsystems touched: 4 — `.github/workflows`, `scripts`, `apps/web-platform` (infra sidecar, test), `knowledge-base` (records, ADR, C4, memo)
- Planned files: 13 | Estimated changed lines: ~750
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the four roots are one deliverable (A-5 needs mirror mechanism and records together; the knowledge-base files are records of the same decision, not separate code), and splitting would land a pin with no record or a record with no pin.

Out of scope (PR-3): production config pulling zot@D, cosign signing, restore inclusion, upstream drift and GHSA poll, image-cve-scan entry, egressInjector C4 element, relaxing Guard 3, B-2 re-measure, session CA, router, mTLS, NO_PROXY, SandboxNetworkAccess (the single list lives in the review file).

## Domain Review

### Engineering

CTO agent rulings T1-T10 (decision-challenges.md). Bus factor 1 accepted for dark adoption only, with mitigations and triggers in the review.

### Legal

CLO agent rulings L1-L6. iron-proxy is self-run software, not a vendor or processor; AP-012 completed as a written record with the grep item actually run; every copy private; DPIA memo section 14 appended, mirror limb pending the verify run.

### Operations

COO agent ruling O1: no ledger row; disk headroom is no concern (60 GB volume, `registry_volume_size`); retention requires a `v`-tag.

### Product/UX Gate

Tier NONE: no user-facing surface.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; the image is referenced by no production config. A broken mirror shows as a red dispatched run, and PR-3 cannot cite a verify run.
- **If this leaks, the user's data / workflow / money is exposed via:** no user data is involved; the only leak class is a mirrored copy becoming public (a licence exposure, L3), which verify mode and the review guard against.
- **Brand-survival threshold:** none
- threshold: none, reason: the change mirrors a public third-party image and adds records and CI guards; no production configuration, user data path, credential or runtime behaviour changes until PR-3, which is re-screened.

## Infrastructure (IaC)

### Terraform changes

None. The GHCR package is created by the first push (GitHub-side, no Terraform provider resource in this repo for packages); zot accepts the repo under its existing `**` accessControl. No new secret: the workflow reuses `ZOT_PUSH_*` from Doppler prd via the existing bridge action and `GITHUB_TOKEN` for GHCR.

### Apply path

No host change. The production write is the dispatched workflow run (operator ACTION after merge).

### Host fan-out

None: no `terraform_data` provisioner touched.

### Distinctness / drift safeguards

The rehearsal job never receives prd credentials (pull_request trigger, no environment). The dispatch job is main-only under `infra-privileged`.

### Vendor-tier reality check

GHCR private storage for one image of tens of MB; flips only if the org's package storage is over quota (not measured; T10).

## Observability

```yaml
liveness_signal:
  what: the dispatched iron-proxy-image-mirror run and its step summary (source and target digests)
  cadence: per operator dispatch (mirror, then verify >= 3 h later); per PR touching the workflow, script or sidecar (rehearse)
  alert_target: GitHub Actions run conclusion on the main branch (red run notifies the dispatcher, who arms a watch per hr-dispatch-async-must-arm-watch)
  configured_in: .github/workflows/iron-proxy-image-mirror.yml
error_reporting:
  destination: GitHub Actions job log and step summary (::error:: annotations)
  fail_loud: set -euo pipefail, no continue-on-error, final IRON_PROXY_MIRROR_DONE count check fails the job when a copy step was skipped
failure_modes:
  - mode: Docker Hub no longer serves D
    detection: crane copy fails after 3 attempts; ::error:: names the source ref
    alert_route: red run
  - mode: zot or tunnel unreachable
    detection: bridge action health check or copy timeout
    alert_route: red run
  - mode: target digest differs from D or blobs missing
    detection: crane digest / crane validate --remote mismatch
    alert_route: red run
  - mode: zot retention pruned the tag or index children
    detection: verify run >= 3 h later fails digest or validate at zot
    alert_route: red verify run; A-5 mirror limb stays unticked
  - mode: GHCR package became public
    detection: verify mode visibility check
    alert_route: red verify run
  - mode: upstream D no longer served by Docker Hub
    detection: rehearse job red on every PR touching the workflow, engine or sidecar, while the GHCR copy stays healthy
    alert_route: red PR check; remedy recorded in the review: re-point the rehearse source to ghcr.io/jikig-ai/iron-proxy@D with packages read
  - mode: attestation child blob missing at a target
    detection: per-child crane blob presence check
    alert_route: red run
  - mode: copy step skipped while the job is green
    detection: final step requires IRON_PROXY_MIRROR_DONE with the expected target count
    alert_route: red run
logs:
  where: GitHub Actions run logs and step summaries for jikig-ai/soleur
  retention: GitHub default (90 days); the durable record is the run ids plus the observed digests and visibility, posted on #11637 and written into the provenance sidecar by PR-3
discoverability_test:
  command: curl -fsS "https://api.github.com/repos/jikig-ai/soleur/actions/workflows/iron-proxy-image-mirror.yml/runs?per_page=1"
  expected_output: "workflow_runs"
```

## Encryption Posture

```yaml
at_rest:
  - store: zot registry store (existing Hetzner volume)
    mechanism: guest-side LUKS on the raw registry store volume (cloud-init-registry.yml cryptsetup, #6895)
    evidence: apps/web-platform/infra/cloud-init-registry.yml cryptsetup package and store_luks probe
    defends_against: volume snapshot or detached-disk read at the provider
    does_not_defend: a compromised registry host or zot credentials
    disclosed_as: not disclosed; the stored object is a public third-party image with no personal data
    live_verification: existing store_luks probe of the registry host (unchanged by this PR)
  - store: GHCR package jikig-ai/iron-proxy (private)
    mechanism: GitHub-managed storage under the existing GitHub terms
    evidence: verify mode asserts visibility == private
    defends_against: public exposure of the copy (licence condition L3)
    does_not_defend: GitHub-side access by GitHub itself
    disclosed_as: not disclosed; no personal data
    live_verification: verify mode visibility check
in_transit:
  - connection: CI runner to docker.io (pull)
    tls: HTTPS
    cert_verification: on
    does_not_defend: a compromised upstream publishing a different image under the tag; the copy is by digest D, so content is pinned
    disclosed_as: not disclosed
  - connection: CI runner to ghcr.io (push and read)
    tls: HTTPS
    cert_verification: on
    does_not_defend: a GITHUB_TOKEN leak inside the job
    disclosed_as: not disclosed
  - connection: CI runner to zot via cf-tunnel-registry-bridge (existing)
    tls: Cloudflare tunnel TLS between runner and edge and edge to host; 127.0.0.1:5000 plain HTTP is loopback only on the runner
    cert_verification: on (cloudflared)
    does_not_defend: a compromised runner
    disclosed_as: not disclosed
```

## Task Design

```yaml
tasks:
  - task: iron-proxy-image-mirror (rehearse job)
    trigger: pull_request touching the workflow, scripts/iron-proxy-image-mirror.sh or the provenance sidecar
    services: reads docker.io/ironsh/iron-proxy@D and the zot provenance pin; writes only a throwaway zot inside the runner; reads GHCR package metadata (visibility self-test)
    next: nothing
    human_reentry: re-run or cancel the PR check; fix the PR
    dedupe: content-addressed copy by digest D into a fresh per-run registry; nothing persists between runs
    source_dedupe: not a ticket source
  - task: iron-proxy-image-mirror (mirror job)
    trigger: workflow_dispatch mode=mirror on main, operator-authorized ACTION only
    services: reads docker.io@D; writes ghcr.io/jikig-ai/iron-proxy:v0.56.0 and zot jikig-ai/iron-proxy:v0.56.0 via the bridge
    next: nothing automatic; the operator-authorized verify dispatch >= 3 h later
    human_reentry: the dispatcher's armed watch reports the run; cancel the run in Actions; re-dispatch after a fix
    dedupe: crane copy by digest is idempotent per target (same digest = no new blobs); the engine reads crane digest at each target and the run is a no-op re-tag when D is already present
    source_dedupe: not a ticket source
  - task: iron-proxy-image-mirror (verify job)
    trigger: workflow_dispatch mode=verify on main, operator-authorized ACTION only
    services: reads GHCR and zot (ZOT_PULL_* read credential, no push login) and GHCR package visibility
    next: nothing; results posted on #11637 by the agent
    human_reentry: re-dispatch verify at any time; it writes nothing
    dedupe: read-only; repeated runs measure the same state
    source_dedupe: not a ticket source
```

## Architecture Decision (ADR/C4)

### ADR

ADR-325 dated amendment (2026-12-01), via soleur:architecture, status stays adopting: the image's source of truth is the production sidecar; copies at GHCR (restore source) and zot (pull path); bus factor 1 accepted for dark adoption only with the review's mitigations and triggers; PR-3 obligations (signing, restore inclusion, drift and GHSA poll, image-cve-scan, scope-guard relaxation, B-2 on D). No new ADR (T9).

### C4 views

Read all three of `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}` before editing. Model `model.c4` has no Docker Hub element (grep empty). Add external system `dockerHub` and a read edge from the CI element that already reads `projectZot`/GHCR (precedent: the projectZot element). No `egressInjector` element (production topology, PR-3, ADR-325). File the pre-existing unmodeled host-to-docker.io squid pull edge as its own issue.

## Guard Contract

Mapping to T6: Guard 1 = T6(a)+(b); Guard 2 = T6(c)+(d); Guard 3 = T6(e)+(g); Guard 4 = T6(f).

### Guard 1 — pin shape and retention fit

**Property.** The sidecar holds exactly one pin whose digest is well formed, the engine and the test parse the same values from it, and the mirror tag is one zot retention keeps.
**Assembly.** `apps/web-platform/infra/iron-proxy-image.provenance.md` (the only pin), parsed by the test's own JS parser and by `scripts/iron-proxy-image-mirror.sh --mode print-pin`, compared field by field; keepTags patterns read from the retention block of `apps/web-platform/infra/cloud-init-registry.yml`, matched with unanchored semantics (R2).

**Mutation matrix.**

| Mutation | Expected |
|---|---|
| digest with 63 hex chars | RED |
| uppercase hex in the digest | RED |
| mirror tag `0.56.0` (no v) | RED (no keepTags match) |
| a second Pin row after a compliant first | RED |
| engine parser and test parser disagree (engine reads a different column) | RED |
| harness: sidecar path points at a missing file | RED (existence check, not 0 checked) |
| must-PASS: tag cell `v0.56.0` with surrounding whitespace | PASS |

### Guard 2 — workflow shape

**Property.** The mirror workflow writes to a production registry only on an operator dispatch from main, the engine steps fail closed, and the workflow carries no copy of the pin.
**Assembly.** `.github/workflows/iron-proxy-image-mirror.yml` parsed as YAML: `on` keys, `workflow_dispatch.inputs` keys, every job's `if`, `permissions` and `environment`, and every step whose `run` calls `scripts/iron-proxy-image-mirror.sh` (its `continue-on-error`, `if` and `|| true`); the whole file text for D's hex and `ironsh/`.

**Mutation matrix.**

| Mutation | Expected |
|---|---|
| `continue-on-error: true` on an engine step | RED |
| `|| true` appended to an engine call | RED |
| `schedule:` or `push:` trigger added | RED |
| a second dispatch input `digest` | RED |
| D's hex or `ironsh/` inlined anywhere | RED |
| mirror job loses the `event_name == 'workflow_dispatch'` or main-ref condition | RED |
| verify job granted `packages: write` | RED |
| harness: workflow file renamed | RED (existence check) |
| must-PASS: the bridge's caller-side teardown step with its `|| true` | PASS |
| must-PASS: the crane SHA-256 pin and a zot image ref read from `zot-image.provenance.md` | PASS |

### Guard 3 — A-5 scope guard

> Superseded 2026-12-01 (review, 5c250d0471): the root-list scan below was replaced by a closed allowlist over every tracked file. See `knowledge-base/project/learnings/2026-12-01-a-no-reference-guard-must-be-a-closed-allowlist-not-a-root-list.md` and Guard 3 in the test file.

**Property.** No production configuration or restore path references the iron-proxy image before PR-3.
**Assembly.** `apps/web-platform/server`, `apps/web-platform/lib`, `apps/web-platform/supabase`, `apps/web-platform/infra/*.tf`, `apps/web-platform/infra/cloud-init-*.yml`, `scripts/registry-pull-path-health.sh`, `scripts/registry-restore-from-ghcr.sh`; each root must exist and the scan must visit at least one file per root; match is case-insensitive `iron-?proxy`.

**Mutation matrix.**

| Mutation | Expected |
|---|---|
| `ironproxy` in a file under `apps/web-platform/server/` | RED |
| `iron-proxy` in a new `apps/web-platform/infra/x.tf` after a clean first file | RED |
| `IRON-PROXY` in `scripts/registry-pull-path-health.sh` | RED |
| harness: scanned root list emptied | RED (minimum root count and existence) |
| must-PASS: `iron-proxy` in `apps/web-platform/infra/iron-proxy-image.provenance.md` (not a scanned class) | PASS |

### Guard 4 — spike and production pin equality

**Property.** It catches drift between the spike-measured digest literal and the production pin literal; it does not by itself bind a bump to a new measurement (one diff can edit both, see Anchor) (PR-D6).
**Assembly.** The `| Image |` Pin row of `apps/web-platform/test/infra/egress-injector-spike/iron-proxy-image.provenance.md`, with the file holding exactly one occurrence of the backticked ref (the spike harness takes the first, `head -1`), and Guard 1's digest.

**Mutation matrix.**

| Mutation | Expected |
|---|---|
| spike digest changed by one char | RED |
| production digest bumped to 0.61.0's alone | RED |
| spike Pin row deleted while the pointer line holds the ref | RED |
| a second backticked ref added to the spike file | RED |
| must-PASS: spike row with an extra trailing note column | PASS |

**Anchor.** Guards 1 and 4 compare stored values one diff can edit together. What outside the commit must move: the B-2 re-measure (DPIA memo gate, re-armed by any version change) and the CLO re-screen owed under memo section 13 item 5.

## Open Code-Review Overlap

Checked open `code-review` issues for the planned paths (`.github/workflows/iron-proxy*`, `apps/web-platform/infra/iron-proxy*`, `nfr-register.md`, ADR-325, `model.c4`): recorded in tasks.md at work start; none known at plan time.

## Sharp Edges

- zot retention matching is unanchored (measured); a stricter anchored guard would pass a tag zot prunes or reject one zot keeps.
- `crane digest` green is not blob presence; always pair with `crane validate --remote`.
- The verify run must start >= 3 h after the mirror run (2 h deleteUntagged delay + 1 h gc), or it measures nothing about retention.
- A green dispatch run is not proof the copy ran; the `IRON_PROXY_MIRROR_DONE` count check is the proof.
- GHCR package visibility may follow the repo (public); mirror mode checks it right after the GHCR push and fails before the zot copy, so a public copy never propagates; the package must then be set private before a re-run.
- `crane validate --remote` over a whole index fails on in-toto attestation layers (#7378); validate platform children individually and check attestation blobs for presence.
- The bridge's doppler token reads the whole prd root; the verify job skips the push login and uses the ZOT_PULL_* read credential.
- Docker Hub anonymous pulls are IP-rate-limited; one run is far below the limit.
- Copying the crane install and bridge steps from `build-inngest-config-bundle.yml` copies only those steps: read what else reaches that job's process (earlier `$GITHUB_ENV` exports, Doppler loaders) and grant this job only `ZOT_PUSH_*` through the bridge and `GITHUB_TOKEN` for GHCR.
- A new workflow cannot be dispatched from a feature branch before it exists on main; pre-merge proof is the `pull_request` rehearsal job, not a dispatch.
- Workflow syntax is checked with `actionlint` plus `bash -n` on the engine script; never `bash -n` on the YAML.
- `discoverability_test.command` carries no `|`, `;`, `&`, `<`, `>`, `$` or backtick (preflight Check 10 reject).
- The GHCR visibility read needs `packages: read` on the org package endpoint; if `GITHUB_TOKEN` cannot read org package metadata, the verify job fails loudly (never treat an unreadable visibility as private).

## Operator ACTIONs (after merge; production writes)

1. ACTION: run the iron-proxy image mirror workflow on main in mirror mode.
2. ACTION: at least 3 hours later, run the same workflow on main in verify mode.

A-5's mirror limb is met only on a green verify run whose summary shows D at GHCR and zot with the package private. The agent posts both run ids, the observed digests and the visibility on #11637; PR-3 writes them into the sidecar.

## Test Scenarios

- (unit) Given the sidecar with D, upstream repo and `v0.56.0`, when the pin test runs, then Guards 1-4 pass and the engine's `--mode print-pin` output equals the test's parse.
- (unit) Given each mutation-matrix row applied alone, when the pin test runs, then it goes RED; given each must-PASS row, it stays green.
- (integration) Given a PR touching the workflow, when the rehearse job runs, then both hops land D in the throwaway zot, every child prints `children=ok`, the visibility self-test reads `private`, and the log ends `IRON_PROXY_MIRROR_DONE mode=rehearse targets=2`.
- (integration) Given the engine called with any argument other than `--mode mirror|verify|rehearse|print-pin`, then it exits non-zero before any network call.
- (integration) Given a target missing one attestation blob (simulated by deleting it from the throwaway zot), when the engine verifies, then it exits non-zero naming the child.

## Acceptance Criteria

### Pre-merge (PR)

- AC1: `apps/web-platform/infra/iron-proxy-image.provenance.md` holds one Pin row with digest `sha256:727da0cc35a6d73ed2913a38d56c4b9b4476c075149492e4fbf75552e83361ff`, upstream repo `docker.io/ironsh/iron-proxy`, mirror tag `v0.56.0`, plus source tag and commit and the licence at that commit.
- AC2: `apps/web-platform/test/infra/iron-proxy-image-pin.test.ts` implements Guards 1-4; each mutation-matrix row was applied once locally and turned it RED, each must-PASS row passes (recorded in the PR body).
- AC3: the suite is registered in `apps/web-platform/test/repo-wide-suites.ts` and runs in the `repo-wide` vitest project; `repo-wide-containment.test.ts` passes.
- AC4: the PR's `rehearse` job is green; its log shows two `IRON_PROXY_MIRROR target=… digest=sha256:727da0cc… children=ok` lines, `IRON_PROXY_MIRROR_DONE mode=rehearse targets=2`, and the visibility self-test reading `private` for `soleur-inngest-bootstrap` with `GITHUB_TOKEN`.
- AC5: `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` records bus factor, mitigations, dated measurements, re-review triggers, the single PR-3 obligations list, and the AP-012 section with the legal grep command and hit count actually run and Docker's terms URL with retrieval date.
- AC6: DPIA memo section 14 appended with the L4 wording and frontmatter key; `git diff` shows no other change to the memo; nothing under docs/legal or the published legal mirror changed.
- AC7: NFR-034 row, the ADR-325 pointer amendment and the C4 `dockerHub` element are present; the C4 lint/build passes.
- AC8: Guard 3 is green (no reference to the image in its assembly).
- AC9: the squid C4 follow-up issue is filed and linked in the PR body.
- AC10: `actionlint .github/workflows/iron-proxy-image-mirror.yml`, `bash -n scripts/iron-proxy-image-mirror.sh` and shellcheck on the engine exit 0.
- AC11: the PR body's first line answers the Merge Effect question, it names the two operator ACTIONs in plain words, and it uses `Ref #11637`.

### Post-merge (operator)

Operator-reserved by the standing constraint (a registry push to a production registry, and any workflow run against prod, needs the operator's explicit go-ahead); the agent dispatches and watches once the go is given.

- AC12: a mirror-mode run on main is green: both targets print `children=ok` with D, and the GHCR visibility check reads private before the zot copy.
- AC13: a verify-mode run, started at least 3 h after AC12, is green with D at both targets, `children=ok`, and GHCR visibility private; both run ids, the digests and the visibility are posted on #11637.

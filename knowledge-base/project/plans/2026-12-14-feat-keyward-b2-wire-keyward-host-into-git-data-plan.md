---
title: "keyward slice B-2: wire keyward-host into git-data (recipient, cloud-init, primary IP, C7 gate, reopen dual path) and the prd acts"
date: 2026-12-14
slug: feat-keyward-b2-wire-keyward-host-into-git-data
branch: feat-one-shot-keyward-b2-git-data-host-enroll-13890
issue: 13890
closes: [13762, 13890, 13942]
type: feat
priority: p1
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# keyward slice B-2: wire keyward-host into the git-data host

## Enhancement Summary

**Deepened on:** 2026-12-14
**Sections enhanced:** 14 (Research Insights, CTO Rulings, Proposed Solution §1-§8, Operator Handover, Files to Create/Edit, Scope Check, Observability, Task Design, Guard Contract, Downtime & Cutover (new), Encryption Posture, Domain Review > Legal, Test Scenarios, Acceptance Criteria)
**Agents used:** plan-review panel (soleur:engineering:review:code-simplicity-reviewer, soleur:engineering:review:architecture-strategist, soleur:engineering:review:typescript-reviewer, soleur:engineering:cto devex lens); deepen pass (general-purpose verify-the-negative and post-edit self-audit, general-purpose gdpr-gate, soleur:engineering:review:security-sentinel, soleur:engineering:review:observability-coverage-reviewer, web-fetch for provider docs); soleur:engineering:cto for 15 technical rulings (PR-C1..C10, DP-D1..D5). Context7 was unavailable (quota).

### Key Improvements
1. Simpler mechanism set (CTO PR-C1..C7): no `pin_ipv4` input (the job prints the live IP), birth-only key-bearing enroll with a no-secret per-boot reprint, reopen emits one row at the decision point, no reboot `remedy`/`force`, one shared release-publisher lib, `publish` reuses the reproducible `repro` artifacts.
2. Key-handling hardening (DP-D1): every `keyward-host` call runs under `env -i` because the reopen unit's environment carries `DOPPLER_TOKEN`; the binary is re-checked against its pin before every run (`binary_mismatch`).
3. Supply-chain and dispatch hardening (DP-D2..D4): publish jobs under the main-only `release-publish` environment with a `-g<N>` generation suffix for squat recovery; override audit that never silently drops; a recipient check in the window-line helper before every window; inputs only through `env:`, `build_sha` must be an ancestor of main.
4. Operability (CTO devex, PR-D1..D6): a read-only `keyward-window-line.ts` helper prints the exact window command; `mode=readback` re-runs the readback without a reboot; the O1 check derives the hash from the identity.
5. Correctness fixes from review: replace/create timeouts +30 min, preconditions before the anchor step and cheapest-first, readback after pin-load (no added user downtime), enroll label from `KEYWARD_LABEL`, 488,000 B ceiling with no split (C10), sibling Sentry op-contract test, heartbeat job, cron-monitor two-PR routing, Art. 30 register amendment (gdpr-gate).

### New Considerations Discovered
- `hcloud_primary_ip` requires `name`, `type`, `auto_delete`; `datacenter` is deprecated in the locked provider 1.63.0 (use `location`); whether a `public_net.ipv4` change forces replacement is undocumented and B-2 does not depend on it.
- GitHub immutable releases make a deleted tag name permanently unusable, so recovery from a squatted or broken release needs a reviewed generation bump.
- C4 reverses the recorded "emit last" choice in the reopen script; the ADR-341 amendment records it.
- A prd host that stays unenrolled now pages through `git-data-keyward-hygiene` (DP-D5).

## Overview

Increment B-2 of keyward slice B (parent #13620, ADR-341, requirements #13762). B-1a (the dark `keyward-host` Go client, PR #13884) and B-1b (`rotate-admin-keys` and the `ack-recovery --expect-*` flags, PR #13969) are merged; B-3 (the web app's git-data-unavailable state, PR #13975) is a separate increment. This plan wires the client into the git-data host: the recipient commit, the release publish job and per-arch pin, the cloud-init fetch and enroll unit, the reopen dual path, the primary IPv4, the window-gated replace dispatch, the boot-verify printout, the ledger rows and C4 edges, and the bump watcher. Operator acts are handed over as exact commands and never run by an agent.

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Stack Skills

- `soleur:typescript-node` (the Bun/TS tests and `keyward-admin.ts` references).
- `soleur:nextjs-react` (stack detector: nextjs, `apps/web-platform`; B-2 touches only `apps/web-platform/infra/` and `apps/web-platform/test/`, no app code).
- Go (`apps/keyward/host`): no built-in agent; see Community discovery.

## Research Insights

### Premise Validation

Checked 2026-12-14 against `origin/main` `e0f66ed7e3` and GitHub:

- **#13890** is OPEN, not closed by any PR. Collision pre-check: PR #14129 (this branch's draft) and PR #13975 (B-3, which only cites #13890 in an ordering note). No foreign gate process.
- **#13762** is OPEN; only requirement 6 (B-1b) is met on main. B-2 meets 1, 2, 3, 4, 5 and 7 in production terms, so the PR body may close it.
- **#13889 / PR #13969 (B-1b)** MERGED: `keyward-admin window` reads back `status` and exits 1 on any setting mismatch (D1); `ack-recovery --expect-r-sha256 --expect-age-r-sha256` with the identity on stdin.
- **PR #13884 (B-1a)** MERGED: `apps/keyward/host/` exists; `recipient.txt` is 0 bytes; no pin file; `keyward-host.yml` has no publish job.
- **#13891 / PR #13975 (B-3)** OPEN (behind main). It touches none of B-2's infra files except possibly `apps/web-platform/infra/sentry/issue-alerts.tf` and the 5274 runbook. No Sentry rule named `git-data-unavailable` exists on main yet.
- **#13942** OPEN: four P3s and CQA-V1/V2 deferred to "the next PR that edits `apps/keyward/host`", which is this one.
- **#13895** (KEK-lost label reset) OPEN, a slice C gate; out of scope.
- **The user_data budget moved.** `bash apps/web-platform/infra/git-data-userdata-budget.sh --json` → `{"raw":160720,"stripped":96346,"stored":31100,"cap":32768,"headroom":1668}`, not the 1,968 B the slice plan measured on 2026-12-10. A prototype of lean B-2 stanzas (fetch + verify + install, enroll wrapper and unit, a 12-line reopen dual path, three template vars), measured with the same script on a scratch copy, left **380 B**: B-2 alone costs about 1,288 B stored. The 512 B floor (B3, R4) cannot hold without moving something out of `user_data` first (measured savings: liveness trio 3,956 B, gc 2,032 B, pre-receive placeholder 1,432 B, transport wrapper 896 B).
- **No `hcloud_primary_ip` exists** in any root; every host uses a provider-assigned IPv4. The replace gate (`tests/scripts/lib/git-data-host-replace-gate.sh`) aborts on any create outside its scoped set, and `plugins/soleur/test/terraform-target-parity.test.ts` requires every new resource in the per-merge apply's `-target` allow-list, so the primary IP is created by the merge's own apply and attached at the later replace.
- **The rung-2 gate re-holds on any `cloud-init-git-data.yml` edit** (template hash vs `apps/web-platform/infra/git-data-rung2-boot-evidence.env`, absent today), so a rung-2 rehearsal with committed evidence is mechanically required before any prd replace after B-2.
- **`git-data-luks-reopen-failure.service` reads `GIT_DATA_LUKS_KEY` on purpose**: only so `git-data-emit`'s `_devalue` redactor can scrub the key from detail text. #13890's "the reporter stops reading `GIT_DATA_LUKS_KEY`" therefore trades redaction for exposure (CTO item T8).
- **`apply-web-platform-infra.yml` is 474,352 B** against its own 488,000 B ceiling (`APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES`, #8385) in `plugins/soleur/test/workflow-file-size.test.ts` (the generic gate is 490,000 B); headroom 13,648 B, and that constant's comment says the next PR adding caller bytes takes the split (ADR-231 §3) — no split in B-2 (C10: slice 3 #14027 discharged the duty; the #8385 counter re-arms at `wc -c` ≥ 485,000): B-2 adds an ADR-231 addendum with before/after `wc -c`, updates the stale comment above `APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES`, and takes slice 4 in this PR only if its own measurement reaches 485,000; B-2's additions there must be thin calls into committed scripts, with rationale in the runbook.

### Property List

1. P1 — A fresh git-data host enrolls with keyward on its first boot inside an operator-opened window, escrowing R before R enters a keyslot, without SSH.
2. P2 — Every later boot that finds the mapper closed asks keyward first and opens the volume with P over an `X25519MLKEM768`-only TLS 1.3 session; any non-zero exit or signal death falls back to Doppler at once and pages with the class and reason (phase 1, B11).
3. P3 — The binary the host runs is byte-identical to a reproducible CI build of the reviewed source with the operator's recipient, checked by a sha256 committed in the repo before it is executed.
4. P4 — The recipient the host encrypts R to entered the repo only through the operator's own commit, and the operator can compare its sha256 with their own record before merge.
5. P5 — The stored `user_data` keeps at least 512 B of headroom, and CI fails when it does not.
6. P6 — A git-data replace cannot be dispatched unless keyward reports an open prd window; a window with wrong settings still fails closed at enroll.
7. P7 — The operator can read, without SSH, the exact `ack-recovery` command with the host's `r_sha256` and `age_r_sha256` (from the `keyward_enroll` line only), the `host_key_fp` and the active keyslot count.
8. P8 — A CVE in, or a newer release of, the Go toolchain or `filippo.io/age`, and a live certificate chain that leaves the embedded root set, are noticed on a schedule and raised once, not per run.
9. P9 — The encryption-posture ledger and the C4 model describe the host's new connections the day they exist.
10. P10 — The host keeps one stable public IPv4 across replaces, so a window pinned to it stays valid.

### Cut List

- A Worker change for B-2 → P6 is served by the live unauthenticated `GET /v1/window-open` (boolean only, C7) plus the `window` verb's read-back (D1). Cut.
- A dispatch-side check of the window's `expect_kek`/`pinned_ipv4` → CI holds no admin key and must not (D1). Cut.
- A new Sentry project or a new emitter → `git-data-emit` already carries host stages to Sentry and Better Stack; new stage names and rules only. Cut.
- Dependabot for `gomod` as the bump watcher → it opens PRs per module, cannot run `govulncheck` reachability or batch bumps (R2: every bump is a replace). Not a substitute; the scheduled watcher stays. Cut as an alternative.
- A docs-version fix for prerelease crowding (`plugins/soleur/docs/_data/github.js` reads the newest 30 releases) → the repo cuts dozens of `v*`/`web-v*` releases a day (`gh release list -L 5`), and `github.js` filters `draft`/`prerelease` after fetching (#8714), so only a burst of more than 30 prereleases between two `v*` releases could crowd it. Cut.
- A `--reenroll` verb or an SSH repair path → D3: repair is a window plus a host replace. Cut.

### Relevant files (read on main)

- `apps/keyward/host/main.go` (usage, `--deadline` defaults 180 s unlock / 1,500 s enroll, max 1,800 s), `internal/wire/transport.go` (exit codes 0, 2, 10-19; stderr `keyward-host: class=… reason=… status=… op=…`), `internal/enroll/enroll.go` (D3 reprint before stdin, `keyward_escrow` then `keyward_enroll`), `internal/unlock/unlock.go` (`OpenGrace` 60 s, stdout `class=ok reason=opened|already_open`), `internal/state/state.go` (`/var/lib/keyward/enrolled.json`), `build.sh` (release mode implies `--verified-toolchain`; prints one `sha256sum` line per arch, then `recipient_sha256 <sha>`), `go.mod` (`go 1.27.5`, `filippo.io/age v1.4.0`), `internal/wire/roots.pem` (11 roots).
- `.github/workflows/keyward-host.yml` (`vuln`, `repro` ×2 runners, `repro-compare`, `luks`; `contents: read`); `.github/workflows/zot-image-mirror.yml` (the release contract) and `plugins/soleur/test/zot-image-mirror-publish.test.sh` (its stub-`gh` test).
- `apps/keyward/bin/keyward-admin.ts` (window flags and read-back `windowCore`; ack-recovery reads the identity from stdin, refuses a TTY); `apps/keyward/README.md` §Operating and §Host client; `apps/keyward/worker/src/index.js` (`/v1/window-open`).
- `apps/web-platform/infra/cloud-init-git-data.yml` (Doppler pin stanza `gitdata_doppler_dl`; `STAGE=luks_open` heredoc; `gitdata_luks_reopen_arm`; `git-data-emit` at `write_files` `/usr/local/bin/git-data-emit`), `modules/git-data-userdata/{main,variables,outputs}.tf` (render map, `local.git_data_arch`, `local.git_data_doppler_sha256`), `git-data.tf` (`hcloud_server.git_data`: `public_net { ipv4_enabled = true, ipv6_enabled = true }`, no `ignore_changes` on `user_data`), `rung2-rehearsal/rehearsal.tf` (second module caller), `git-data-luks-reopen.{sh,service,timer}`, `git-data-luks-reopen-failure.service`, `git-data-userdata-budget.sh` (hand-mirrored render; `git-data-render-strip-parity.test.sh` keeps it equal), `git-data-luks-reopen.test.sh` (static + runtime arms with stubs), `run-registered-suites.sh`.
- `.github/workflows/apply-web-platform-infra.yml` (`git_data_host_replace` job, `-target` set, boot poll step), `scripts/lib/git-data-boot-signal-poll.sh` (`git_data_boot_sql`, `GIT_DATA_BOOT_TERMINAL`), `tests/scripts/lib/git-data-host-replace-gate.sh`, `tests/scripts/lib/git-data-birth-readiness-gate.sh` (rung-2 gate), `.github/workflows/git-data-cutover.yml` (precondition `fail()` pattern), `.github/workflows/git-data-rung2-rehearsal.yml`.
- `scripts/encryption-posture-ledger.json` (`non_store_types`; `operator machine -> keyward…` connection row whose `does_not_defend` names slice B; the only `hybrid-mlkem` row is web-2 cloudflared), `scripts/lib/encryption_posture/` (sweep rules), `knowledge-base/legal/public-security-claim-ledger.md` (`[prod-unmeasured]` tag).
- `knowledge-base/engineering/architecture/diagrams/model.c4` (`gitDataStore` L476; the keyward comment L927-931; `gitDataStore -> doppler` L1191; the precedent `zotRegistry -> github` L1105), `views.c4` (containers view already includes `gitDataStore`, `github`, `cloudflare`), `plugins/soleur/test/c4-model-freshness.test.sh`, `c4-count-parity.test.sh`.
- `apps/web-platform/infra/sentry/issue-alerts.tf` (`git-data-boot-fatal`, `git-data-boot-warning`), `alert-reference.json` (must mirror every rule, `scripts/sentry-alert-reference-gate.sh`), `apps/web-platform/test/sentry-git-data-warning-stages-op-contract.test.ts`.
- `knowledge-base/operations/expenses.md` (stale "Hetzner Primary IPv4 (git-data)" row; vendor-limits row says primary IPs are "auto_delete with the host").

### Institutional learnings applied

- `2026-09-28-this-repos-releases-are-immutable-and-my-stub-could-not-know.md` — draft → upload → publish `--prerelease --latest=false`; a stub `gh` cannot reveal the 422.
- `best-practices/2026-07-07-cloud-init-user-data-cap-is-measured-on-the-gzipped-render.md`, `2026-07-26-cloud-init-comment-is-a-live-host-input-and-an-unreadable-vendor-limit-decays.md` — measure the real render; a comment in the template is a ForceNew input.
- `2026-07-06-cloud-init-user-data-cap-bake-bodies-and-set-e-scope-fix-ungates-security-checks.md` — every `sha256sum -c` must be explicitly fail-closed, not errexit-dependent.
- `2026-09-24-a-pinned-binary-guard-proved-the-file-and-the-gate-resolved-the-name.md` — units name `/usr/local/bin/keyward-host` absolutely; the guard checks the resolved name.
- `2026-03-20-checksum-verification-binary-downloads.md` — the sha256 lives in the repo, never fetched beside the asset.
- `2026-11-08-a-merge-that-edits-registry-cloud-init-auto-replaces-the-registry-host-and-the-plan-checked-only-the-apply-workflow.md`, `security-issues/2026-09-24-a-second-apply-workflow-could-perform-the-rotation-without-its-gate.md` — enumerate every workflow whose push paths match B-2's files and state what each does on merge.
- `2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md` — the window gate lives in the dispatch's own steps.
- `2026-09-19-a-sibling-merge-took-the-apply-workflow-over-githubs-byte-limit-and-nothing-in-repo-said-so.md` — apply workflow size gate.
- `2026-09-19-every-systemd-claim-i-reasoned-was-inverted-by-a-thirty-second-measurement.md`, `2026-09-28-a-retrying-unit-must-latch-only-full-success-and-undo-what-it-paused.md`, `bug-fixes/2026-10-11-conditioning-a-unit-also-conditions-every-detector-wired-to-its-failures.md` — measured systemd semantics (`OnFailure` under restarts, `RestartMode=direct`), latch only on full success, the reporter must not share the unit's dependency.
- `2026-12-10-keyward-host-review-converged-when-the-bad-state-became-unrepresentable.md` — #13942 is tied to this PR.
- `2026-12-07-keyward-review-every-fix-round-found-the-class-one-layer-out.md` — rebase not merge; `lint-infra-no-human-steps.py --changed` before the first push; Go packages `-p 1` under load.
- `2026-12-13-a-polluted-global-git-identity-failed-cla-and-the-after-cap-rule-fought-the-filing-gate.md` — check `git log --format='%an <%ae>' origin/main..HEAD` before pushing; tests isolate `HOME`.
- `security-issues/2026-12-09-two-correct-rulings-composed-into-a-laundering-path.md` — the boot-verify printout must carry only values from the passed `keyward_enroll` row.
- `bug-fixes/2026-06-30-cron-digest-double-file-stale-search-index-and-opposite-dedup-predicates.md` — dedupe filed issues through the LIST endpoint, never `--search`.
- `2026-06-02-sentry-cron-margin-must-absorb-gha-dispatch-jitter.md`, `2026-05-11-manual-dispatch-substitutes-for-scheduled-tick-when-external-dependency-resolves.md` — cron margins from observed lateness; verify the first run by dispatch, track the first tick.
- `2026-05-15-operator-only-step-canonical-list.md`, `2026-04-19-menu-option-ack-not-authorization-for-prod-writes.md` — operator acts are named and printed, never run.
- No learning covers `LimitMEMLOCK`, `hcloud_primary_ip` semantics or `git-data-emit` truncation; those are planned from the code and the B-1a review notes on #13890.

### External facts

- Context7 was unavailable (monthly quota). Deepen-plan read the provider docs at the locked version instead (`hetznercloud/hcloud` 1.63.0 in `apps/web-platform/infra/.terraform.lock.hcl`; `docs/resources/primary_ip.md` and `server.md` at tag v1.63.0): `hcloud_primary_ip` requires `name`, `type` and `auto_delete` ("Setting `auto_delete` to `false` is recommended"); `location` is optional and `datacenter` is deprecated ("use the `location` attribute instead"); `assignee_type`/`assignee_id` are optional and the docs' first example creates an unassigned IP linked from `hcloud_server.public_net.ipv4`. The server docs do not say whether a `public_net.ipv4` change forces replacement; B-2 does not depend on it (the `user_data` change already forces the O5 replace), and Guard 7's static rows (GD7-1, GD7-2) pin the configuration instead of a plan. `git-data.tf` today has `public_net { ipv4_enabled = true; ipv6_enabled = true }` (egress for apt and GitHub); B-2 adds `ipv4 = hcloud_primary_ip.git_data_v4.id` and keeps both `*_enabled` lines so IPv6 egress is unchanged.
- Hetzner primary IPv4 list price: about EUR 0.50/month (`2026-07-17-hetzner-cloud-api-catalog-not-billed-and-one-marker-per-row.md`, from `/v1/pricing`).

### Conventions

- `hr-all-infrastructure-provisioning-servers`, `hr-prod-host-config-change-immutable-redeploy`: host config through cloud-init plus an authorized replace, never SSH.
- `hr-menu-option-ack-not-prod-write-auth` and the binding brief: `keyward-admin window`/`ack-recovery`/`deploy`/`arm` and the prd replace authorization are operator acts.
- `hr-observability-as-plan-quality-gate`, `hr-no-ssh-fallback-in-runbooks`: every new failure mode reaches Sentry or Better Stack from the host.
- `cq-test-fixtures-synthesized-only`: every key and recipient in a test is generated per run; no test reads `$KEYWARD_HOME` or `~/.config/keyward`.
- `wg-architecture-decision-is-a-plan-deliverable`: the ADR-341 amendment and the C4 edges ship in this PR.

### Community discovery

Detected Go (`apps/keyward/host/go.mod`), not covered by a built-in agent. Registry search (report-only, headless; nothing installed): `gopls-lsp` (Anthropic), `go-review` (specterops), `go-release` (spf13), `golang-skills` (cxuu). Functional-overlap search found partial overlaps only (`go-release`, `compliance` with govulncheck, `dev-workflows`); none covers content-addressed pinned assets, the dual-path reopen or the window-gated dispatch. No install recommended.

## Research Reconciliation — Spec vs. Codebase

| Spec claim (slice-B plan, #13890 body) | Reality on `origin/main` 2026-12-14 | Plan response |
|---|---|---|
| `user_data` headroom 1,968 B; B-2 fits above 512 B or moves liveness out first | 1,668 B today; a lean prototype of B-2's stanzas leaves 380 B (the planned scripts are larger: re-measure in Phase 4; pre-chosen fallback C9 = move the gc set `git-data-gc.{sh,service,timer}` + `-failure.service` out as pinned assets, +2,444 B measured by the CTO, with a `gc_fetch` boot-fatal stage and rung-2 bound-set rows) | Room-making is mandatory (T1: the liveness trio becomes pinned release assets, headroom ~4,336 B); the 512 B floor is enforced on the real render (`--min-headroom 512`) |
| #13890 act 3: the primary IPv4 is created through the CI `-target` allow-list | Every other `hcloud_*` git-data resource is an exclusion in `terraform-target-parity.test.ts`; the replace gate aborts on out-of-scope creates | T4: created by the per-merge apply through a new `-target`, never referencing the server (no `assignee_id`), so the merge cannot pull `hcloud_server.git_data` in; `public_net.ipv4` lands with the later replace |
| "The reporter unit stops reading `GIT_DATA_LUKS_KEY`" | The reporter reads it only so `git-data-emit` can redact it | T8: keep the key in the reporter while the Doppler path exists; add a census on how the key may be named |
| "The rung-2 rehearsal waits for the rehearsal window" | `GET /v1/window-open` answers only `label=prd` (404 otherwise, C7) | T4(iv): no mechanical gate; the rehearsal's evidence must carry `keyward_enroll_ok` and a keyward reboot, and its replace arm prints the second-window command |
| "B-3 live in prd" checked by the dispatch (#13890 comment, PR #13975 review) | No `git-data-unavailable` rule exists on main; B-3 is open | T5: a permanent refusal keyed on `git-data-availability.ts` in the running `web-v<semver>` tag plus the live `git-data-unavailable` rule, no id from B-3 needed |
| `git-data-cutover.yml` reads rules via `scripts/sentry-alert-live-fidelity.sh` | The cutover's precondition step reads the rule live with its own `jq`, by id | Copy the cutover's in-step pattern, not the script |
| Expenses row "Hetzner Primary IPv4 (git-data) … PHANTOM, never born" | The git-data host was born 2026-09-14 and runs with a provider-assigned IPv4 | Rewrite the row when the primary IP becomes a managed resource |
| Bump watcher "first check whether repository-level Dependabot covers `gomod`" | No `.github/dependabot.yml` exists | The scheduled watcher is the mechanism (Cut List) |

## Binding Constraints (operator brief, verbatim)

- Never read `admin-full.key`, `admin-lock.key`, `age-identity.txt`; no secrets via `!` or chat.
- `deploy`/`window`/`arm`/`ack-recovery` are operator-typed only.
- No test reads `$KEYWARD_HOME` or `~/.config/keyward`; tests use per-run tmp keys.
- Run guards with `CLAUDE_PLUGIN_ROOT=<worktree>/plugins/soleur`.
- Local Go: `export PATH=/var/tmp/claude-go/go/bin:$PATH GOPATH=/var/tmp/claude-go/gopath GOCACHE=/var/tmp/claude-go/cache GOTOOLCHAIN=local GOFLAGS=`.
- The host is heavily loaded: rely on CI for the full battery; the local gate is the ratchet lane (`PREPUSH_LANE_CONDITIONAL_TIMEOUT=3000 PREPUSH_LANE_BUDGET=3500`).
- The first `keyward-admin window --label prd --pin-ipv4 …` and `keyward-admin ack-recovery --expect-r-sha256 … --expect-age-r-sha256 …` are printed for the operator, never run.
- Stop after B-2. B-1b (#13969) and B-3 (#13975) are not re-planned; slice C (#13895) is out of scope.

## Problem Statement

The git-data host opens its LUKS volume with a passphrase that Doppler serves to a token baked into the same host, so the provider that holds the disk also holds a path to the key. Slice B moves the release off-provider: keyward (Cloudflare Worker, ADR-341) releases P only to an enrolled host key over a post-quantum TLS session, and escrows a recovery secret R that only the operator's PQ age identity can decrypt. B-1a built the client and B-1b the admin verbs, but nothing runs the client on the host yet: the recipient slot is empty, no release asset exists, cloud-init does not fetch the binary, the reopen unit knows only Doppler, the host has no stable IPv4 for the window pin, and a replace can be dispatched without a window. #13762's requirements 1-5 and 7 stay unmet until B-2 lands and its operator acts run.

## CTO Rulings (binding, 2026-12-14)

Full text: `knowledge-base/project/specs/feat-one-shot-keyward-b2-git-data-host-enroll-13890/decision-challenges.md`. Summary:

| Item | Ruling (short) |
|---|---|
| T1 | Liveness trio leaves `user_data` as content-addressed prerelease assets (`git-data-asset-<sha256(file)[:16]>-g<N>`) from a new `publish-git-data-assets.yml`; module uses `filesha256()`; non-blocking fetch with a `liveness_fetch` fatal stage; replace preconditions check each asset URL and sha. |
| T2 | Pin file = `build.sh` release stdout minus `out`; one release, both arch assets, tag `keyward-host-<sha256(pin)[:16]>-g<N>`; module reads the pin with `file()`+`regex()`; filled-slot PR mode compares two-runner release builds to the pin byte for byte. |
| T3 | `publish` job inside `keyward-host.yml`, `needs` every verify job plus `chain-probe`; `contents: write` on that job only; idempotent on an existing tag. |
| T4 | (Amended by C1, plan-review 2026-12-14) No `pin_ipv4` input: inside the job, at the `polling window-open` line, a read-only Hetzner read prints the live `hcloud_primary_ip.git_data_v4` address with the exact `keyward-window-line.ts --label prd --pin-ipv4 <ip> --commit <github.sha>` command; `window-open` polled every 15 s for up to 20 min (S9); the Worker's IP check at enroll and the `window` verb's read-back (D1) enforce the pin; typed override `unpaired_replace` bypasses only `no_window`. |
| T5 | Permanent refusal unless the running `web-v<semver>` tag contains `apps/web-platform/server/git-data-availability.ts` and the `git-data-unavailable` rule is live and enabled; the override never bypasses it. |
| T6 | `--deadline 60s` inside `timeout -k 5 130`; reopen `TimeoutStartSec` raised 300 → 430 (A2: keeps today's fsck allowance; arithmetic test); re-read `cryptsetup status` after any non-ok exit; `reason=binary_absent` if the binary is missing. |
| T7 | (Amended by C3) Key-bearing enroll at birth only (runcmd); later boots run only the no-secret D3 reprint when `enrolled.json` exists, after the reopen unit, `Type=exec` + `RuntimeMaxSec=1700` (A4: never holds `multi-user.target`); stage `keyward_enroll_ok` with enroll fields and `keyslots`; replace job's readback prints the exact `ack-recovery` command and never fails the replace. |
| T8 | Reporter keeps `GIT_DATA_LUKS_KEY` for redaction while Doppler exists; census on the key's allowed form. |
| T9 | `scheduled-keyward-host-watch.yml` (gate-override marker), daily, jobs `watch` + `chain-probe`; LIST-endpoint dedupe; one Sentry cron monitor; rehearsal refuses without a green scheduled run ≤48 h old. |
| T10 | One reopen row per boot (`luks_reopen_ok` / `luks_reopen_fallback`); `keyward_enroll_ok` / `keyward_enroll`; `kw_warn=1` tag (swap present, keyslots ≥ 16, or prd exit 19 per D5); three rules `git-data-keyward` (50), `git-data-keyward-hygiene` (9), `git-data-keyward-unpaired` (8); see §7 and R2. |
| T11 | Fold in #13942 entirely; close it. |
| T12 | One PR; evidence PR after the rehearsal; `--key-slot` deferred to slice C; split only if review round 1 > 3 P1/P2. The CTO's "`Ref` not `Closes`" is a User-Challenge to the operator's stated scope: the plan keeps `Closes #13762`, `Closes #13890` per the brief and files a tracking issue for the post-merge acts (decision-challenges row T12a). |

**Amended 2026-12-14 (review, PR #14129).** These review rulings (full text in `decision-challenges.md` D-1 to D-10) supersede the sections below where they differ:

- **D-1:** only `luks_reopen_fallback` is sent at the decision point (its emit rc checked after `identity-mount`); both `luks_reopen_ok` rows are sent after `identity-mount`, so `luks_reopen_ok` means mounted. The rung-2 reboot arm reads both stages.
- **D-2:** a failed Sentry rule read is `b3_rule_unreadable`, bypassable by the typed override (audited, `b3_rule=unreadable`); the build-file arm, the `/health` arms and a missing, disabled or duplicated rule stay no-bypass. This PR merges only after B-3 (#13975) is merged and deployed (the holds section below).
- **D-4:** the override audit has two sinks, Sentry and Better Stack (D3a): one failing writes `::error UNAUDITED` and proceeds; both failing refuse `audit_unsent`. No GitHub-issue sink.
- **D-5:** the reboot interlock bound is 4,850 s, not 1,700 s (for the pass test and `retry_at`); below it only an enroll row for that server passes.
- **D-6:** a case in the required `test` check fails unless `recipient.txt` is non-empty and the pin file has exactly three well-formed lines with no all-zero hash, so the merge waits on O1 and the pin.
- **D-7:** an override run reads `window-open` once instead of polling 20 minutes; an open window still proceeds paired.
- **D-9:** the printed break-glass full-apply texts gain the abort clause for `hcloud_server.git_data`, `hcloud_volume.git_data_luks` and `hcloud_primary_ip.git_data_v4`.

## Proposed Solution

### 1. Recipient, pin and publish (`apps/keyward/host`, `keyward-host.yml`)

- **Recipient commit (pre-merge operator act O1).** The operator commits their `age1pq1…` recipient into `apps/keyward/host/recipient.txt` on this branch. No agent writes, derives or prints that value. Every later agent step reads only CI output (`recipient_sha256`).
- **Pin.** `apps/keyward/host/keyward-host.sha256` holds the three lines `build.sh` prints in release mode, minus `out`. After O1 lands, the filled-slot job (below) prints the expected pin in its summary; the agent copies that CI output into the pin file in a follow-up commit. A format test pins three lines, order, the two asset names, and 64-hex values.
- **Filled-slot PR mode.** On `pull_request`, the `repro` job builds in release mode when `recipient.txt` is non-empty, so `repro-compare` compares release bytes across ubuntu-24.04 and 22.04, and a new step requires byte equality with the committed pin and prints the expected pin to `$GITHUB_STEP_SUMMARY`. With an empty slot it keeps today's `--check` mode.
- **`chain-probe` job** runs `go test -tags liveprobe -run TestLiveChain ./internal/wire` (the D2 probe, T9).
- **`publish` job** (push to main and `workflow_dispatch` only, with `if: github.ref == 'refs/heads/main'`; `needs: [vuln, repro, repro-compare, luks, chain-probe]`; job-level `permissions: contents: write`; `environment: release-publish` (D2: main-only branch policy, no secrets, ADR-241 D2 precedent; `infra-privileged` rejected because it holds four Doppler tokens); `concurrency: keyward-host-publish-<tag>`): (C6) downloads the `repro` job's release-mode artifacts (on push to main `repro` runs in release mode with `cache: false`, explicit `GOPROXY`/`GOSUMDB` and the verified toolchain, D5) and runs `sha256sum -c` against `apps/keyward/host/keyward-host.sha256` from the checked-out commit (never a hash a prior job wrote); a mismatch fails before any release call; the D5 "release builds run only in the publish job" assumption in `build.sh` is updated in the same PR. Then (C5) `scripts/lib/publish-pinned-release.sh <tag> <expected-sha256-file> <file>...`: read tag, delete stale drafts, `create --draft --prerelease`, upload, `edit --draft=false --prerelease --latest=false`; an existing tag downloads and `sha256sum -c`, exit 0 on match, fail on mismatch. The workflow's top-level `permissions: contents: read` stays.
- **#13942 fold-in (T11):** `enroll.go` refuses at phase `enrolled` when `age_r` is empty or differs from the pending body's (kept-file reason, new test in `internal/enroll`); comment fixes in `build.test.sh`, `census_test.go`, `main_test.go`; README and ADR-341 wording; CQA-V1 (the `knowledge-base/marketing/content-strategy.md` #13672 row; that row was removed on main by #13979, so there is nothing left to edit) and CQA-V2 (2026-12-10 keyward-host learning count).

### 2. Liveness assets (T1)

- **Release generation (D2).** One-line files `apps/keyward/host/release-generation` and `apps/web-platform/infra/modules/git-data-userdata/asset-generation`, each starting at `1`, suffix every tag with `-g<N>`; the module (`trimspace(file(...))`) and the workflow (`cat`) read the same file and the parity tests assert they derive the same tag. Squat runbook: the publish job's mismatch branch fails naming the tag and the release author (`gh release view --json author`); the operator deletes the squatted release; a reviewed PR bumps N; the merge publishes under the new tag (deleted immutable release names are never reusable). Residual: any writer can still create a release directly with their own token (the `environment:` line, like the `if:`, lives in the dispatched ref's bytes); a tag ruleset with an App bypass is a deferred follow-up filed at ship.
- New `.github/workflows/publish-git-data-assets.yml`: push to main on `apps/web-platform/infra/git-data-liveness.{sh,service,timer}`, `apps/web-platform/infra/modules/git-data-userdata/main.tf` and the workflow file itself (so B-2's own merge publishes), plus `workflow_dispatch` guarded by `if: github.ref == 'refs/heads/main'`. Job runs under `environment: release-publish` (D2). For each file, tag `git-data-asset-<sha256(file)[:16]>-g<N>`, asset name = basename, published through the shared `scripts/lib/publish-pinned-release.sh` (C5; one stub-`gh` test covers the contract; `zot-image-mirror.yml` is not migrated in B-2). Job-level `contents: write` only.
- `modules/git-data-userdata/main.tf`: the three liveness render keys become `{url, sha256}` pairs from `filesha256("${path}/git-data-liveness.sh")` etc. (the module already resolves file paths the same way for its other inlined files); URL `https://github.com/jikig-ai/soleur/releases/download/git-data-asset-<id>-g<N>/<basename>`.
- `cloud-init-git-data.yml`: the three `write_files` entries are replaced by one runcmd stage `liveness_fetch` that fetches each file with the same bounded `curl` flags and `env -i` isolation (worst case 3 × 120 s added to the birth, inside the existing boot poll), checks `sha256sum -c` explicitly (`|| { emit; continue-boot }`, never errexit-dependent), installs with the same modes, then the existing `liveness_timer` enable step runs. A fetch failure emits `liveness_fetch` at fatal level (added to git-data-boot-fatal's stage list) and skips only the liveness enable; the boot continues.
- `git-data-userdata-budget.sh` mirrors the new keys (stub URL/sha values of the real length); `git-data-render-strip-parity.test.sh` keeps parity.
- The rung-2 bound-file set (`tests/scripts/lib/git-data-birth-readiness-gate.sh` `git_data_rung2_bound_files`) must still include the moved files; a test proves a liveness edit re-holds the gate (CTO risk 11).

### 3. Host wiring (`cloud-init-git-data.yml`, module, reopen)

- **Fetch at birth.** After the Doppler install stage, a `keyward_host_dl` stage fetches `${keyward_host_url}` (`curl -fsSL --connect-timeout 10 --max-time 60 --retry 3 --retry-max-time 120`, under `env -i` with a PATH/HOME allowlist so earlier runcmd exports never reach it), downloads into `d=$(mktemp -d)` (root, 0700), checks `${keyward_host_sha256}` with an explicit `sha256sum -c … || fail`, installs to `/usr/local/bin/keyward-host` with `install -m 0755` only when the check passes, deletes `$d` on every branch (test row: a failed fetch leaves no file at the final path; the liveness fetch follows the same shape), and creates `/var/lib/keyward` root 0700. Module: `local.keyward_host_sha256 = regex("([0-9a-f]{64})  keyward-host-linux-${local.git_data_arch}\n", file(<pin>))[0]`, tag from `filesha256(<pin>)`. A failed fetch emits the stage at fatal (git-data-boot-fatal list) and the boot continues on the Doppler path; the reopen script never needs the binary to open (C2 widened).
- **`keyward-enroll.sh` + `keyward-enroll@.service`** (new files, inlined through the module like the reopen files): `Type=exec`, `RuntimeMaxSec=1700`, `After=git-data-luks-reopen.service` (no `Requires`), `Restart=no` (A4: a oneshot in `activating` would hold `multi-user.target` up to ~28 min), the reopen unit's own `Environment=HOME=/root`, `Environment=KEYWARD_LABEL=${keyward_label}` and `EnvironmentFile=-/etc/default/git-data-doppler` lines (a static test diffs them against the reopen unit; a render test asserts the rehearsal render enrolls as `rehearsal`; both branches use `--label "$KEYWARD_LABEL"`), `LimitCORE=0`, `NoNewPrivileges=yes`, `PrivateTmp=yes`, `UMask=0077`, `RuntimeDirectory=keyward-enroll` 0700, no `LimitMEMLOCK`/`MemoryMax`/`User=`, `WantedBy=multi-user.target`. The wrapper reads the host id from `/var/lib/cloud/data/instance-id` (S4; precedent `git-data-wipe-assert.sh`) and tags every row `server_id=<id>`. The unit (`WantedBy=multi-user.target`) runs only the reprint: if `enrolled.json` exists, `keyward-host enroll --label "$KEYWARD_LABEL" --device <dev> </dev/null` (D3 reprint, no secret, sends nothing); otherwise it exits 0 silently (an unenrolled host on a later boot is signalled by the reopen's exit-19 `local_not_enrolled` row; C3). The key-bearing enroll runs only at birth, from a runcmd item invoking `keyward-enroll.sh --birth`, which runs under the reopen unit's exact Doppler argv (`doppler run --project soleur --config "$GIT_DATA_DOPPLER_CONFIG" --only-secrets GIT_DATA_LUKS_KEY --only-secrets BETTERSTACK_LOGS_TOKEN --no-fallback`), with the pipe inside the child shell so the key expands there and not in the caller (`doppler run … -- /bin/sh -c 'printf "%s" "$GIT_DATA_LUKS_KEY" | /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/nonexistent /usr/local/bin/keyward-host enroll --label <expanded> …'`, D1: the binary reads no env var, so a cleared environment strips `DOPPLER_TOKEN` too; accepted residual: the `doppler run` and `sh` processes, both root-owned, hold the key in their environment for up to the 1,500 s enroll deadline; a test row sets the key only inside `doppler run` and asserts the binary received non-empty stdin), taking rc from `doppler run`'s exit status, which is the exit code of the last command of the inner pipe (keyward-host) because the inner `sh` is dash without `pipefail` and has no `PIPESTATUS`, so an EPIPE (141) on the writer never changes it (CTO risk 5). The enroll call passes `--deadline 1500s` explicitly, with an arithmetic test: 1500 + 55 (Doppler) + 5 (luksDump) + 53 (one emission) + margin ≤ 1700 (`RuntimeMaxSec`). The wrapper sets `trap` on TERM to emit `keyward_enroll` error `class=signal reason=sigterm` (the `RuntimeMaxSec` stop is one SIGTERM source; the row cannot tell which) (the default `TimeoutStopSec` of 90 s covers the 53 s emission). Every failure row carries an `op` tag: `binary_absent` (wrapper checks `-x` before the call), `doppler` (Doppler's own exit 1 before the binary ran), `enroll` (keyward exit 2 or 10-19) or `parse` (no `"event":"keyward_enroll"` line), each with a test row. It parses only the `"event":"keyward_enroll"` line, reads `keyslots` from `cryptsetup luksDump --dump-json-metadata` (header only), and emits `keyward_enroll_ok` info with `label host_key_fp r_sha256 age_r_sha256 kek_version keyslots` as tags; on failure `keyward_enroll` error with `class reason status op rc` (rc ≥ 128 → `class=signal`). A `keyslots>=16` value adds `kw_warn=1` with the detail naming it (risk 6). The unit is a committed template `keyward-enroll@.service` (`ExecStart=/usr/local/bin/keyward-enroll.sh --%i`), so both paths share one hardened file and no property list is retyped (security review; census row: no `systemd-run`, `--setenv`, `-E` or `Environment=DOPPLER` anywhere in the template or the runcmd): `keyward-enroll@reprint.service` is enabled `WantedBy=multi-user.target`, and at birth the runcmd item runs `systemctl start --no-block keyward-enroll@birth.service || git-data-emit … keyward_enroll error reason=launch_failed` after `luks_open`; it never delays `boot_complete`.
- **Reopen dual path** (`git-data-luks-reopen.sh`, before the Doppler `luksOpen`, only when the mapper is closed): if `/usr/local/bin/keyward-host` is executable, run `rc=0; /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/nonexistent /usr/bin/timeout -k 5 130 /usr/local/bin/keyward-host unlock --label "$KEYWARD_LABEL" --device "$DEV" --name "$MAPPER_NAME" --deadline 60s 2>"$RUN_DIR/keyward.err" || rc=$?` (never a bare call under `set -e`; D1 supersedes A3: the reopen unit's `EnvironmentFile` carries `DOPPLER_TOKEN`, so a `-u` deny list leaked it; `env -i` leaves exactly `PATH` and `HOME`, and cryptsetup, which inherits the binary's environment, gets the same); take `class`/`reason` only from a line matching `^keyward-host: class=[a-z_]+ reason=[a-z0-9_]+` with `class` in the `transport.go` list, else `class=unparsed reason=no_class_line` (kept outside the producer's class set, so it never collides with a producer class; `unknown` is a reason, `class=terminal reason=unknown`; a Go panic also exits 2, and `timeout`'s kill leaves no line); exit 0 `reason=opened` → `unlock_path=keyward`; exit 0 `reason=already_open` → `unlock_path=keyward reason=already_open`; a mapper already active at the existing status check (keyward not called) keeps today's `noop`/`mounted` branches, with `mounted`'s existing row tagged `unlock_path=preopened` and `noop` silent; exit 19 → `unlock_path=doppler reason=local_not_enrolled`; any other exit or signal → re-read `cryptsetup status "$MAPPER_NAME"`; if now active → `unlock_path=keyward reason=late_open` (info, non-paging, keeps the class tag); else Doppler `luksOpen` with `unlock_path=doppler`, `fallback_class`, `fallback_reason`. A missing binary → `reason=binary_absent`. The reopen unit carries `Environment=KEYWARD_HOST_SHA256=<the regex-derived pin for the arch>` and the script checks the binary against it before each run; a mismatch falls back with `reason=binary_mismatch` (P3 then holds on every boot, not only at birth). Before the keyward call the script runs `phase keyward-unlock` (added to the PHASE TABLE), and when the Doppler `luksOpen` also fails it writes the final `$LOG` line as `doppler luksOpen rc=<n> after keyward class=<c> reason=<r> rc=<kw_rc>` so the OnFailure reporter's 180-byte tail carries keyward's class (runtime row: keyward exit 10 plus a Doppler failure gives a `luks_reopen` fatal row whose detail contains `class=`). (C4, supersedes A1/S5) The script emits its one row at the moment this run's unlock path is decided: after the mapper is active, before the mount and identity phases; failures after that go to the existing OnFailure reporter; a lost row on a transient emitter failure is the accepted convention (emitter contract unchanged: rc 0/1 tolerated, 2/126/127 exit 3). No `unlock` file, no `emitted` marker, no `RuntimeDirectoryPreserve` change. Rows: `luks_reopen_ok` (info) for `keyward` (incl. `late_open`/`already_open`) and exit 19; `luks_reopen_fallback` (error; message `git-data LUKS opened via Doppler after keyward class=<c> reason=<r>`) otherwise, both with `label server_id unlock_path reason unlock_ms swap action target restarts` tags (`label` lets `git-data-keyward` filter rehearsal rows out). `KEYWARD_LABEL` comes from a new `Environment=` line in the reopen unit (render var `keyward_label`, `prd` in production, `rehearsal` in the rung-2 root). The reopen unit's `TimeoutStartSec` rises from 300 to 430 (A2); an arithmetic test asserts 430 ≥ 55 (Doppler) + 30 (DEVICE_WAIT) + 2 + 135 (keyward bound) + 10 (fallback open) + 140 (the fsck allowance today's 300 s holds) + 53 (one emission), and the restart ladder 5 × (430 + 60) = 2,450 s stays under `StartLimitIntervalSec=1h`; the reboot and rehearsal poll windows are re-derived from it. Birth is unaffected (the store is already open there).
- **Reporter** (`git-data-luks-reopen-failure.service`): unchanged key read (T8). Census test: in the reopen script and enroll wrapper, `GIT_DATA_LUKS_KEY` is expanded only as `printf '%s' "$GIT_DATA_LUKS_KEY" |` or `printf "%s" "$GIT_DATA_LUKS_KEY" |` (inside the enroll wrapper's `sh -c`); the existing non-expanding presence tests `${GIT_DATA_LUKS_KEY:+x}` and `[ -n "${GIT_DATA_LUKS_KEY:-}" ]` stay allowed (they are the fail-loud empty-key guard).
- **Budget.** `git-data-userdata-budget.sh` gains `--min-headroom N` (exit non-zero, message naming the headroom, when `headroom < N`); the suite that already runs it calls it with `--min-headroom 512` on the real render. Expected stored headroom after B-2 ≈ 4.3 KB (measured on the prototype; re-measured in the work phase).

### 4. Network (`git-data.tf`, apply workflow)

- `hcloud_primary_ip.git_data_v4`: `name` (required), `type = "ipv4"`, `assignee_type = "server"`, `auto_delete = false` (required by the provider; `false` so a server replace never deletes the IP), `delete_protection = true`, `location = var.location` (not the deprecated `datacenter`; provider docs v1.63.0, the locked version), no `assignee_id`, `lifecycle { prevent_destroy = true; ignore_changes = [assignee_id] }` (CTO risk 3), no reference to the server.
- `hcloud_server.git_data.public_net { ipv4_enabled = true; ipv4 = hcloud_primary_ip.git_data_v4.id; ipv6_enabled = true }`. This diff lands only in a plan that also replaces the server (the server is an operator-applied exclusion; the merge apply never targets it); Guard 7 asserts it statically (GD7-1 live tree, GD7-2 mutation rows in `terraform-target-parity.test.ts`): the per-merge targets carry the IP and not the server, and the IP's reference closure reaches no `hcloud_server`. (A GD7-3 plan-shape row was removed in review: its helper checked only itself.)
- Per-merge apply: add `-target=hcloud_primary_ip.git_data_v4`; `terraform-target-parity.test.ts` passes with it in the allow-list; the replace gate's scoped set tolerates the IP's no-op/assignee-ignored state (gate fixture row).
- Ledger: `hcloud_primary_ip` into `non_store_types` in the same commit.
- `knowledge-base/operations/expenses.md`: rewrite the "Hetzner Primary IPv4 (git-data)" row (managed `hcloud_primary_ip`, billing from the merge apply, replaces the provider-assigned IP at the replace; net cost unchanged after the replace).

### 5. Replace dispatch gate and boot verify (apply workflow + one lib)

- New `scripts/lib/git-data-keyward-preconditions.sh` (sourced by one step, so the workflow grows by a few lines; CTO risk 8), run inside `git_data_host_replace` after the plan and destroy-guard steps and before the "Stamp boot-trail run anchor" step (so the anchor is not stale), for apply targets `git-data-host-replace`, `git-data-host-rotate` and the `git_data_host_create` job:
  Check order is cheapest first, window poll last: assets, B-3, pin printout, then window (a refusal never spends an opened single-use window). In `plan_only` the step stays unconditional (G5c census forbids `if:` on gate steps): the lib runs every static check, reads `window-open` once, prints what it would decide and exits 0 (Guard 3 rows). The poll adds up to 20 min, so `timeout-minutes` on `git_data_host_replace` and `git_data_host_create` rises to 105 (review: the 30-minute preconditions step cap, the about 11-minute readback, and the 20-minute pin-load step plus the 20 s server-id lookup that the first floor left out) and `tests/scripts/test-git-data-boot-signal-poll.sh` S19's `need` rises in the same commit; the job holds the workflow-wide `terraform-apply-web-platform-host` group for that long (stated in the runbook, which also documents the T5 deadlock exits per C8: `b3_unverifiable` → recover web first, then replace; `b3_absent` after a web rollback → roll web forward to a build containing `git-data-availability.ts`, then replace). The lib prints `polling window-open` when the poll starts; O5 opens the window only after that line (the job may sit queued first).
  1. **Assets:** GET each liveness asset URL and the keyward-host asset for the active arch, `sha256sum -c` against the module values. Refuse `verdict=asset_missing`.
  2. **T5 B-3 check:** `/health` returns `{"version":…,"build_sha":…}` (probed 2026-12-14) → `git fetch --depth=1 origin <build_sha>` → `git cat-file -e <build_sha>:apps/web-platform/server/git-data-availability.ts` (keyed on `build_sha`, not on a tag the checkout does not fetch); live Sentry rule named `git-data-unavailable` enabled (cutover pattern). Refuse with `verdict=b3_absent`; an unreachable `/health`, a missing `build_sha` or an unfetchable commit refuses with `verdict=b3_unverifiable`.
  3. **T4 pin (C1):** at the `polling window-open` line, read the live `hcloud_primary_ip.git_data_v4` address (read-only Hetzner API) and print it with the exact `bun apps/keyward/bin/keyward-window-line.ts --label prd --pin-ipv4 <ip> --commit <github.sha>` command; this printout is the operator's only source for the IP. If the read fails or returns no address, refuse `verdict=pin_unreadable`. No input, no `pin_mismatch` verdict.
  4. **T4 window:** poll `curl -sS --proto =https --max-redirs 0 --max-time 15 https://keyward.soleur-keyward.workers.dev/v1/window-open?label=prd` every 15 s for up to 20 minutes until HTTP 200 and `jq -e '.open == true'` (S9); apply starts within seconds of it. Timeout refuses `verdict=no_window`, unless `unpaired_replace=true` with non-empty `unpaired_reason` and the confirm word, which emits a paging Sentry error at stage `keyward_unpaired_replace` with tag `label=prd` plus a Better Stack row and continues. The emitter is one helper in the preconditions lib reading `SENTRY_DSN` and `BETTERSTACK_LOGS_TOKEN` from the `prd_terraform` Doppler config the replace job already loads; D3: before apply it sends the Sentry event and the Better Stack row, both carrying `github.actor`, `github.run_id`, the run URL and the cleaned `unpaired_reason`; if either returns non-2xx it also writes `::error title=keyward replace audit UNAUDITED::…` and files one `action-required` GitHub issue with the same fields through the App token; apply proceeds if at least one of the three sinks succeeded and refuses `verdict=audit_unsent` only when all three fail; no separate reviewer job; the override is an `Operator-reserved:` hold in the tracking issue, never a delegation Scope item; the op-contract test asserts the lib emits `stage=keyward_unpaired_replace` with `label=prd`. The override bypasses only `no_window`; `asset_missing`, `b3_absent`, `b3_unverifiable` and `pin_unreadable` still refuse (C8: no break-glass for B-3; runbook documents the exits). The confirm word is `UNPAIRED-REPLACE`. Input handling (security review): every dispatch input reaches `run:` only through `env:` (census row: no `${{ inputs.* }}` inside a `run:` body in the new steps); `unpaired_reason` is length-capped (200) and stripped of `\x00-\x1f`, `\x7f`, U+2028 and U+2029, and JSON is built with `jq -n --arg`; `build_sha` from `/health` must match `^[0-9a-f]{40}$`, is fetched with `git fetch --depth=1 origin --end-of-options "$sha"` and must satisfy `git merge-base --is-ancestor "$sha" origin/main` (else `b3_unverifiable`), so a lying `/health` cannot pass T5 with a fork commit; the window poll uses `curl --proto =https --max-redirs 0`.
  Not added as preconditions: the plan action (already enforced by `git_data_host_replace_gate`, which requires `server_replaced == 1` and refuses any out-of-scope `update`, and by the create job's birth gate; B-2 adds one fixture row to the existing replace-gate test: server `update` with a `public_net` diff → RED; plan-review F1) and the pin placeholder (blocked pre-merge by the required test; F3).
- New dispatch inputs, both `required: false` (inputs are shared by every `apply_target`; precedent `expected_inngest_server_id`): `unpaired_replace` (boolean, default false), `unpaired_reason` (string). Count today is 11, so 13 after (cap 25).
- **Boot verify:** after the "Load the rotated git-data pin" step and the post-replace readiness note (never between the boot poll and pin-load, which would add up to 10 min of all-users git downtime; a static test pins the order), call `scripts/lib/keyward-enroll-readback.sh <server_id> <apply_start_iso>` (`server_id` must match `^[0-9]+$` and the label is a `type: choice` of `prd|rehearsal` before either enters SQL; row integrity rests on the Better Stack ingest token, so a forged row can only cause a refusal, and `ack-recovery`'s `--expect-*` check against keyward's own record is the binding check): polls Better Stack for the newest `stage=keyward_enroll_ok` row carrying the new host's `server_id` (from the Hetzner API) after that time (≤10 min), and also for `stage=keyward_enroll` (error) rows for the same `server_id`: on one it stops early and prints `::error title=keyward enroll failed::class=… reason=… op=… rc=…` (an annotation; the step stays green per T7) and never puts that row's values into an `ack-recovery` line; on timeout it prints `::warning::` with the re-run line; it refuses to print if two such rows disagree on `r_sha256` or `age_r_sha256` or a value fails 64/64/16-hex validation; prints the exact `ack-recovery` command with `r_sha256`/`age_r_sha256`, plus `host_key_fp`, `kek_version`, `keyslots`; on timeout prints the re-run dispatch (`git-data-host-reboot.yml` with `mode=readback`, which only runs the readback lib) and exits 0. Next to the `ack-recovery` line it prints the ack deadline (enroll time + 24 h). Field-scoped SQL in `scripts/lib/git-data-boot-signal-poll.sh` style; `lint-betterstack-emitter-read.sh` ALLOW entry; `git-data-emit.test.sh` producer/consumer guard.

### 5b. No-SSH reboot route

- New `.github/workflows/git-data-host-reboot.yml` (modes `verify` and `readback` only, C2; `readback` reboots nothing, needs no confirm word and only runs the readback lib for a given label): `workflow_dispatch` from main only, confirm word `REBOOT-GIT-DATA`, environment `infra-privileged`, `concurrency: git-data-state`. It resolves the server id read-only, calls the Hetzner API `POST /v1/servers/<id>/actions/reboot`, then polls Better Stack (field-scoped, same lib as the readback) for `luks_reopen_ok` or `luks_reopen_fallback` rows from that server after the Hetzner action's `finished` time, and goes green only on `count >= 1` with a valid body shape and non-empty fields (in `verify` mode only when `unlock_path=keyward`); timeout is red. It prints `unlock_path`, `reason`, `unlock_ms`. Fixtures come from one captured real Better Stack response and one real `cryptsetup luksDump --dump-json-metadata`, plus a two-boots-same-server fixture.
- **Why a reboot and not a replace:** reopen-after-reboot is the property under test (the reopen unit runs only on a non-birth boot), so a replace cannot prove it. The route is gated on the rehearsal's measured reboot evidence (`unlock_ms`, `unlock_path=keyward` on the rehearsal host); if the host does not come back, the existing host-down monitors page and the remedy is the replace route. It is the verification reboot (O6); `readback` re-runs the readback lib (a lost birth row is recovered by a `verify` reboot, whose reprint re-emits the fields, plus `readback`). Repair of an enroll that missed its window is a window plus a replace (D3, Cut List; C2). It never opens a keyward window. It refuses while the birth enroll may still be running: the server's birth is under 1,700 s old and no `keyward_enroll_ok`/`keyward_enroll` row for that `server_id` exists (S10 as amended by C3).  There is no override: the refusal lifts once the boot is 1,700 s old and prints "retry after <UTC time>"; a wedged host goes to the replace route (CTO devex 5). Input `mode`: `verify` (red unless `unlock_path=keyward`) or `readback`.

### 6. Rung-2 rehearsal (`git-data-rung2-rehearsal.yml`, rehearsal root)

- Render with `keyward_label = "rehearsal"`.
- B10 (C7): refuse unless the newest completed `event=schedule` run of `scheduled-keyward-host-watch.yml` on main concluded `success` within 48 h (a bump finding is a successful run that files an issue).
- The second-window wait times out after 30 minutes, tears down and fails the rehearsal (S11).
- The rehearsal runs precondition 2 (assets present and matching) before apply. Evidence capture requires no `keyward_host_dl` or `liveness_fetch` fatal row, `keyward_enroll_ok` (label `rehearsal`) on payload boot #1 and `luks_reopen_ok unlock_path=keyward` on the reboot; the replace arm prints the second-window command and waits for its `keyward_enroll_ok`; `no_window` on boot #2 fails the rehearsal. Evidence also records `unlock_ms` (the `--key-slot` measurement, T12), the host's resolved IP and route for ORIGIN, and the PQ group from the host.

### 7. Sentry (`issue-alerts.tf`, `alert-reference.json`, contract test)

- Three new rules, each `logic_type = "all"` with `label eq prd` (CTO R1/R2; `match = "in"` with a comma-joined string, the `issue-alerts.tf` convention):
  - `git-data-keyward`: ActiveMembers, `frequency_minutes = 50`, all(`label eq prd`, `stage in "luks_reopen_fallback,keyward_enroll"`).
  - `git-data-keyward-hygiene`: ActiveMembers, `frequency_minutes = 9`, all(`label eq prd`, `kw_warn eq 1`); the emitters set `kw_warn=1`: the reopen row when swap is present or on the exit-19 `luks_reopen_ok unlock_path=doppler reason=local_not_enrolled` row with `label=prd` (D5; level stays info; op-contract rows: prd exit 19 carries `kw_warn=1`, rehearsal exit 19 does not), the `keyward_enroll_ok` row when swap is present or keyslots ≥ 16 (at birth there is no reopen row, so the enroll row carries the swap check too).
  - `git-data-keyward-unpaired`: ActiveMembers, `frequency_minutes = 8`, all(`stage eq keyward_unpaired_replace`, `label eq prd`) — a once-only audit event kept apart from per-boot signals.
  - Rehearsal error rows can still reach `git-data-boot-fatal` (birth stages) and the vendor-default high-priority workflow; the rehearsal runbook names both channels.
- `git-data-boot-fatal`: add stages `keyward_host_dl` and `liveness_fetch`.
- `alert-reference.json` rows; a new sibling `apps/web-platform/test/sentry-git-data-keyward-op-contract.test.ts` (the existing warning-stages test reads only `issue-alerts.tf` and the template, so it cannot see these emitters): reads `issue-alerts.tf`, `git-data-luks-reopen.sh`, `keyward-enroll.sh` and the preconditions lib, strips comments, slices one resource at a time, and asserts `logic_type = "all"`, `label eq prd`, stage set-equality between each rule and the emitters (each with a `label` tag), and each new rule's `frequency_minutes` (50, 9, 8) unused by any other rule in the root (taken-set check, as in `sentry-git-data-erasure-redrive-alert-op-contract.test.ts`; the root already has duplicates elsewhere). `keyward_host_dl` and `liveness_fetch` join the existing fatal-stage reconciliation instead.
- Sentry cron monitor for `scheduled-keyward-host-watch` in `cron-monitors.tf` plus `sentry-monitor-iac-parity.test.ts`. Per the two-PR rule (`apps/web-platform/infra/sentry/README.md` "Adding or removing a cron monitor", #8630) B-2 adds `scheduled_keyward_host_watch = "route after first apply (#<tracking issue>)"` to `local.cron_monitor_alert_unrouted` in `cron-monitor-alerts.tf`; the move into `sentry_alert.cron_monitor_failure.monitor_ids` plus the `alert-reference.json` regeneration ride the evidence PR (O4) and are a named row in the tracking issue.

### 8. Watcher and chain probe (T9)

- `apps/keyward/host/internal/wire/live_probe_test.go` (`//go:build liveprobe`): dials ORIGIN with the production client config and the embedded pool, asserts TLS 1.3, `CurveID == X25519MLKEM768`, chain verified against the embedded roots only, and fetches `/cdn-cgi/trace` (`kex=X25519MLKEM768`). Excluded from the default `go test` run by the build tag.
- `.github/workflows/scheduled-keyward-host-watch.yml` with `<!-- gate-override: new-scheduled-cron-prefer-inngest -->`: daily cron, `permissions: contents: read, issues: write`; jobs `watch` (govulncheck v1.10.0 symbol mode for linux/amd64 and linux/arm64; Go patch/support via `https://go.dev/dl/?mode=json`; `filippo.io/age` via `proxy.golang.org/filippo.io/age/@latest`) and `chain-probe`; filing via `gh issue list --state open --label keyward-host-bump --limit 200 --json number,title` plus an exact `jq` title match, then `gh issue create` only when absent; a filed finding is a green run (success plus an issue), while a probe failure or a tool error fails the run; a third job `heartbeat` (`needs: [watch, chain-probe]`, `if: always()`) whose `sentry-heartbeat` step has `if: always()` and `continue-on-error: true` and derives its status from `needs.watch.result` / `needs.chain-probe.result`; the monitor crontab equals the workflow cron string exactly (cohort parity test), lateness goes into the check-in margin.

## Operator Handover (printed for the operator; no agent runs these)

<!-- lint-infra-ignore start: operator-typed keyward custody acts (ADR-341, binding brief): the agent prints these exact commands and never runs them; production authorization is the operator's -->
Each command below is printed verbatim by the PR body and by the relevant workflow step. Values in `<…>` come only from the named CI output.

| # | When | Act | Exact command / authorization |
|---|---|---|---|
| O1 | Before merge, on this branch | Recipient commit | The operator writes their own `age1pq1…` recipient (from their act-1 record) into `apps/keyward/host/recipient.txt` and commits it. The GitHub web editor on this branch is enough. Then compares a hash derived from the identity, not from the file: `pass show keyward/age-identity \| age-keygen -y \| tr -d '\n' \| sha256sum` against the `recipient_sha256` the filled-slot CI job prints (catches a recipient from the wrong identity; whether `age-keygen -y` reads stdin is verified in the work phase, else the printed command uses a temporary file). |
| O2 | Merge | Merge authorization | Merging runs the per-merge apply, which creates `hcloud_primary_ip.git_data_v4` (about EUR 0.50/month) and nothing on the git-data server; `keyward-host.yml` publishes the binary; `publish-git-data-assets.yml` publishes the liveness assets. |
| O3 | After the watcher's first green scheduled run | Rung-2 rehearsal | `bun apps/keyward/bin/keyward-window-line.ts --label rehearsal --no-pin` and run the `window` line it prints (after the first rehearsal the label holds a KEK, so `--expect-kek` and possibly `--discard-unacked-recovery` are needed; the helper decides from signed `status`: no `.labels[]` entry means no KEK and no recovery, an `error` entry means stop), then dispatch `git-data-rung2-rehearsal.yml` (confirm `REHEARSE-GIT-DATA`, `dry_run=false`). At its replace arm the workflow prints `bun apps/keyward/bin/keyward-window-line.ts --label rehearsal --no-pin` and "then run the window line it prints" (D-3: the helper derives `--expect-kek` and `--discard-unacked-recovery` from keyward's status). Within 24 h of the last rehearsal enroll (keyward `/health` degrades for every label after 24 h unacked): `pass show keyward/age-identity \| bun apps/keyward/bin/keyward-admin.ts ack-recovery --label rehearsal --expect-r-sha256 <r_sha256> --expect-age-r-sha256 <age_r_sha256>`, values from the rehearsal's readback, which the rehearsal's evidence step prints with the ack deadline (S11). |
| O4 | After the rehearsal | Evidence PR | Merge the evidence PR the agent opens (the rung-2 evidence file and the ledger row's measured `pqc_evidence`). |
| O5 | After O4, with B-3 deployed (T5 refuses otherwise) and testers given the Variant 0 notice | First prd window and replace | Dispatch `git-data-host-replace` (no IP input). When the job log prints `polling window-open` (it polls up to 20 min), it also prints the live primary IPv4 and the exact helper command `bun apps/keyward/bin/keyward-window-line.ts --label prd --pin-ipv4 <ip> --commit <github.sha>` (C1). Run that helper (it refuses if the commit's pinned `recipient_sha256` does not match your own identity, D4): it calls signed `status` and prints the exact `window --label prd --minutes 30 [--expect-kek] [--discard-unacked-recovery] --pin-ipv4 <ip>` line and never runs it (PR-D1). Then run the printed `window` line. The `git_data_primary_ipv4` output in the merge apply summary (copied into the tracking issue's O5 row by the post-merge agent) is the same address, for reference. |
| O6 | Inside O5's maintenance slot | Verification reboot | Dispatch `git-data-host-reboot.yml` (new, §5b; confirm word `REBOOT-GIT-DATA`); it reboots through the Hetzner API and waits for `luks_reopen_ok unlock_path=keyward` from the host. |
| O7 | After O5's boot verify | Acknowledge R | `pass show keyward/age-identity \| bun apps/keyward/bin/keyward-admin.ts ack-recovery --label prd --expect-r-sha256 <r_sha256> --expect-age-r-sha256 <age_r_sha256>`, values copied from the replace job's readback printout (the `keyward_enroll_ok` row only, never `keyward_escrow`). |
| — | Only if keyward is unreachable and the host must be replaced | Unpaired replace | Dispatch `git-data-host-replace` with `unpaired_replace=true`, `unpaired_reason=<why>` and the confirm word; this pages and resets slice C's 14-day clock. |

O3-O7 go into an `action-required` tracking issue the ship phase files (`wg-block-pr-ready-on-undeferred-operator-steps`), linked from #13762 and #13890, and into `git-data-luks-cutover-5274.md`; the PR body links the issue only.
<!-- lint-infra-ignore end -->

## Implementation Phases

Local gate for every phase: the ratchet lane (`PREPUSH_LANE_CONDITIONAL_TIMEOUT=3000 PREPUSH_LANE_BUDGET=3500`) plus the affected suites named per phase; the full battery runs in CI's required `test` check on the pushed head. Go: `export PATH=/var/tmp/claude-go/go/bin:$PATH GOPATH=/var/tmp/claude-go/gopath GOCACHE=/var/tmp/claude-go/cache GOTOOLCHAIN=local GOFLAGS=`, packages `-p 1`. Guards run with `CLAUDE_PLUGIN_ROOT=<worktree>/plugins/soleur`. Before the first push: `python3 scripts/lint-infra-no-human-steps.py --changed` and `git log --format='%an <%ae>' origin/main..HEAD`.

0. **Phase 0 — surface probes.** One known-granted control call per credential the new steps use: Hetzner primary-IP read (and the write tier `git-data-host-reboot.yml` needs, checked with the privileged-tier census `tests/scripts/test-infra-privileged-tier-census.sh`), Sentry rule read by name from the replace job's token, Better Stack read in the replace job, a names-only Doppler listing confirming `BETTERSTACK_LOGS_TOKEN` and `GIT_DATA_LUKS_KEY` in the host config; `terraform validate` on the real `hcloud_primary_ip` argument set.
1. **Phase 1 — tests first (RED).** Write the Guard Contract matrices as failing tests: pin format; module pin regex; budget `--min-headroom`; reopen dual-path runtime rows (stubs for `keyward-host`, `cryptsetup`, `doppler`); enroll wrapper rows; preconditions lib rows; readback lib rows; watcher dedupe rows; `enroll.go` phase-enrolled `age_r` rows; liveness asset re-hold row.
2. **Phase 2 — keyward-host module.** The O1 recipient commit is requested at the start of the work phase, because the pin file gates every later phase's module code (sequencing per decision-challenges A5). #13942 code fix and comments; live probe test; `keyward-host.yml` filled-slot mode, `chain-probe`, `publish`. Suites: `bash apps/keyward/host/test.sh`, `bash apps/keyward/host/build.test.sh`.
3. **Phase 3 — liveness assets.** `publish-git-data-assets.yml` + the shared `publish-pinned-release.sh` and its stub-`gh` test (zot-publish test pattern; C5); module keys; cloud-init fetch stage; budget mirror; rung-2 bound-set test. Suites: `git-data-render-strip-parity.test.sh`, the liveness suite, `git-data-birth-readiness-gate` tests.
4. **Phase 4 — host wiring.** Fetch stage, enroll wrapper and unit, reopen dual path, units' `Environment=`, module vars in both callers (`git-data.tf`, `rung2-rehearsal/rehearsal.tf`), budget `--min-headroom 512`. Suites: `git-data-luks-reopen.test.sh`, `git-data-emit.test.sh`, the rung-2 suite's input-surface pin, the budget suite.
5. **Phase 5 — network and dispatch.** Primary IP, `public_net`, per-merge `-target`, ledger `non_store_types`, preconditions lib + step, inputs, readback lib + step, rung-2 workflow B10 check and evidence assertions. Suites: `terraform-target-parity.test.ts`, `workflow-file-size.test.ts`, replace-gate tests, `test-git-data-boot-signal-poll.sh`, `git-data-rung2-rehearsal.test.sh`, `lint-encryption-posture.py`.
6. **Phase 6 — Sentry and watcher.** Rules `git-data-keyward`, `git-data-keyward-hygiene`, `git-data-keyward-unpaired`, fatal list additions, `alert-reference.json`, contract test rows, cron monitor and parity; `scheduled-keyward-host-watch.yml` (gate-override marker) with its test. Suites: `sentry-alert-reference-gate.sh`, the op-contract test, `sentry-monitor-iac-parity.test.ts`.
7. **Phase 7 — records.** Ledger rows, C4 edges and regeneration, ADR-341 amendment, README §Host client and §Operating, runbooks (`git-data-rung2-rehearsal.md`, `git-data-luks-cutover-5274.md`, `apply-web-platform-infra-job-rationale.md`), expenses row, CQA-V1/V2. Suites: `c4-model-freshness.test.sh`, `c4-count-parity.test.sh`, `lint-encryption-posture.py`.
8. **Phase 8 — O1 and pin.** After the operator's recipient commit, copy the filled-slot job's printed pin into `keyward-host.sha256`; CI's filled-slot comparison must pass on the pushed head.

## Files to Create

- `apps/keyward/host/keyward-host.sha256` (after O1; content = CI output)
- `scripts/lib/publish-pinned-release.sh` + `tests/scripts/test-publish-pinned-release.sh` (stub `gh`; C5)
- `apps/keyward/host/internal/wire/live_probe_test.go`
- `apps/web-platform/infra/keyward-enroll.sh`, `apps/web-platform/infra/keyward-enroll@.service` (template; instances `birth` and `reprint`), `apps/web-platform/infra/keyward-enroll.test.sh`
- `scripts/lib/git-data-keyward-preconditions.sh`, `tests/scripts/test-git-data-keyward-preconditions.sh`
- `scripts/lib/keyward-enroll-readback.sh`, `tests/scripts/test-keyward-enroll-readback.sh`
- `apps/keyward/bin/keyward-window-line.ts` + test (read-only; signs `status`, prints the `window` line; D4: with `--commit <sha>` it confirms the commit is on `origin/main`, reads `recipient_sha256` from `git show <sha>:apps/keyward/host/keyward-host.sha256`, computes `pass show keyward/age-identity | age-keygen -y | tr -d '\n' | sha256sum` through a pipe (identity never on disk, argv or env), and refuses to print the window line on a mismatch or any failed read, printing only the two hashes; tests use per-run tmp identities)
- `git_data_primary_ipv4` output in `apps/web-platform/infra/outputs.tf` (or `git-data.tf`) and a summary line in the per-merge apply
- `.github/workflows/publish-git-data-assets.yml`
- `plugins/soleur/test/keyward-host-publish-workflow.test.sh` (workflow shape of the `keyward-host.yml` `publish` job and `publish-git-data-assets.yml`: triggers, `if:` main, job-level `contents: write` only, `needs`, calls the shared lib)
- `apps/web-platform/test/sentry-git-data-keyward-op-contract.test.ts`
- `.github/workflows/scheduled-keyward-host-watch.yml`, `plugins/soleur/test/scheduled-keyward-host-watch.test.sh`
- `.github/workflows/git-data-host-reboot.yml`, `plugins/soleur/test/git-data-host-reboot.test.sh`

## Files to Edit

- `apps/keyward/host/recipient.txt` (operator only, O1), `internal/enroll/enroll.go` + test, `build.test.sh`, `internal/census_test.go` (or the file holding `target()`), `main_test.go`, `apps/keyward/README.md`
- `.github/workflows/keyward-host.yml`
- `apps/web-platform/infra/cloud-init-git-data.yml`, `modules/git-data-userdata/{main,variables}.tf`, `git-data.tf`, `rung2-rehearsal/rehearsal.tf`, `git-data-luks-reopen.sh`, `git-data-luks-reopen.service`, `git-data-luks-reopen.test.sh`, `git-data-userdata-budget.sh`, `git-data-render-strip-parity.test.sh`, `git-data-emit.test.sh`, `run-registered-suites.sh` (new suites)
- `apps/web-platform/infra/sentry/issue-alerts.tf`, `alert-reference.json`, `cron-monitors.tf`; `apps/web-platform/test/sentry-git-data-warning-stages-op-contract.test.ts`; `apps/web-platform/test/server/inngest/sentry-monitor-iac-parity.test.ts`
- `.github/workflows/apply-web-platform-infra.yml` (per-merge `-target`, inputs, one preconditions step, one readback step), `.github/workflows/git-data-rung2-rehearsal.yml`, `apps/web-platform/infra/git-data-rung2-rehearsal.test.sh`
- `tests/scripts/lib/git-data-host-replace-gate.sh` test only (the gate gets no allow entry: with `ignore_changes = [assignee_id]` the IP is a no-op, which the gate already passes; fixture rows: no-op IP passes, `update` on it scores `out_of_scope`, server `update` with a `public_net` diff is RED); `tests/scripts/lib/git-data-birth-readiness-gate.sh` (bound set covers `filesha256()`)
- `.github/CODEOWNERS` (explicit lines for `apps/keyward/host/recipient.txt`, `apps/keyward/host/keyward-host.sha256`, `apps/keyward/host/**`; documentation only, since the `*` fallback already assigns them and no ruleset requires code-owner review; D4)
- `apps/keyward/host/release-generation`, `apps/web-platform/infra/modules/git-data-userdata/asset-generation` (new one-line files, D2)
- `knowledge-base/legal/article-30-register.md` (PA-36 (d), (g)(1) and the Cloudflare vendor row, amendment effective at O5) and `knowledge-base/legal/compliance-posture.md` (Keyward account DPA line); gdpr-gate finding
- `plugins/soleur/test/workflow-file-size.test.ts` (comment above `APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES` only, C10); `knowledge-base/engineering/architecture/decisions/ADR-231-workflow-files-are-byte-budgeted-and-rationale-relocates-to-a-runbook.md` (addendum)
- `plugins/soleur/test/terraform-target-parity.test.ts` (new describe block for the primary IP, Guard 7), `plugins/soleur/test/c4-count-parity.test.sh`
- Every hit of `git grep -ln 'hcloud_primary_ip\|public_net\|-target=\|git_data_host_replace\|git_data_host_create' -- tests plugins/soleur/test apps/web-platform/test scripts` (destroy/scope-guard suites, the privileged-tier census, suites pinning the `public_net` shape or the step before `terraform apply`); the new steps go immediately before each job's `terraform apply` step
- `scripts/lib/git-data-boot-signal-poll.sh` (projection if shared), `scripts/lint-betterstack-emitter-read.sh`
- `scripts/encryption-posture-ledger.json`
- `knowledge-base/engineering/architecture/diagrams/model.c4` (+ regenerated outputs), `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`
- `knowledge-base/engineering/operations/runbooks/git-data-rung2-rehearsal.md`, `git-data-luks-cutover-5274.md`, `apply-web-platform-infra-job-rationale.md`
- `knowledge-base/operations/expenses.md`, `knowledge-base/marketing/content-strategy.md` (CQA-V1; not edited: #13979 removed the row), `knowledge-base/project/learnings/2026-12-10-keyward-host-review-converged-when-the-bad-state-became-unrepresentable.md` (CQA-V2)

## Scope Check

Source of the asks: the one-shot brief (ARGUMENTS) for #13890, plus the #13890 issue body and comments (marked "#13890" in the quote column). Restructured into the Phase 2.4 schema by deepen-plan (Phase 4.12).

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "recipient commit" | §1, Operator Handover O1 (operator-typed) | mapped |
| 2 | "publish job" | §1 `publish` (T3, C5, C6) | mapped |
| 3 | "per-arch pin plus filled-slot mode" | §1 (T2) | mapped |
| 4 | "--min-headroom 512 on the real render" | §3 Budget, Guard 2 (fallback C9) | mapped |
| 5 | "a replace dispatch that refuses without an open expect_kek window pinned to the IPv4" | §5 preconditions (T4 as amended by C1; D1: the dispatch reads only `open`, the `window` verb checks `expect_kek`/pin by read-back, the Worker checks the IP at enroll) | mapped |
| 6 | "ledger rows plus C4 edges" | Encryption Posture, Architecture Decision | mapped |
| 7 | "hcloud_primary_ip into non_store_types" | §4 | mapped |
| 8 | "a bump watcher with one green scheduled run before the rehearsal" | §8, §6 B10 (T9, C7) | mapped |
| 9 | "a boot-verify printout of r_sha256/age_r_sha256/host_key_fp" | §5 Boot verify (T7, S11) | mapped |
| 10 | "the plan must print the exact commands for the operator and never run them" | Operator Handover O3, O5, O7 | mapped |
| 11 | "The PR body closes #13762 (and #13890)" | Acceptance Criteria; CTO dissent recorded (T12a, operator scope) | mapped |
| 12 | "Stop after B-2. Slice C (#13895) is out of scope." | Cut List; `--key-slot` and Doppler-unwrapping deferred to slice C | mapped |
| 13 | "do not re-plan them" (B-1b #13969, B-3 #13975) | B-3 consumed only as a precondition (T5); B-1b untouched | mapped |
| 14 | #13890: cloud-init fetch, enroll unit, reopen dual path, `unlock_path`/`reason` | §3 | mapped |
| 15 | #13890: reporter stops reading the key | §3 Reporter | descoped — justification: T8 keeps the reporter's key read because it redacts the key from its own output; recorded in Research Reconciliation |
| 16 | #13890: rehearsal waits for the rehearsal window | §6 rehearsal evidence gate | mapped (replaced by an evidence-content gate, T4 iv) |
| 17 | #13890 comments: B-3 live before the prd window (CPO C4) | §5 T5 (C8: no break-glass) | mapped |
| 18 | #13890 comment: D2 daily chain probe and before every release | §8, §1 `chain-probe` | mapped |
| 19 | #13890 comment: fallback stage, per-class messages, exit-19 info row, enroll field tags, `swap_present` | §3, §7 (T10, C4) | mapped |
| 20 | #13890 comment: `--key-slot N` | Cut List | descoped — justification: T12 defers it to slice C; the rehearsal measures `unlock_ms` so slice C has the number |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Recipient file, pin file, filled-slot job | "recipient commit, publish job, per-arch pin plus filled-slot mode" | asked |
| `publish` job + `publish-pinned-release.sh` | "publish job" | asked |
| Budget `--min-headroom 512` wiring | "--min-headroom 512 on the real render" | asked |
| Preconditions lib, window poll, primary-IP printout, override | "a replace dispatch that refuses without an open expect_kek window pinned to the IPv4" | asked |
| `hcloud_primary_ip.git_data_v4`, `public_net`, per-merge `-target` | "pinned to the IPv4"; "hcloud_primary_ip into non_store_types" | asked |
| Ledger rows, C4 edges, ADR-341 amendment | "ledger rows plus C4 edges" | asked |
| Watcher, chain probe, cron monitor, B10 check | "a bump watcher with one green scheduled run before the rehearsal" | asked |
| Readback lib and step | "a boot-verify printout of r_sha256/age_r_sha256/host_key_fp" | asked |
| Operator Handover table, `keyward-window-line.ts` helper | "print the exact commands for the operator and never run them" | asked |
| keyward-host download stage, enroll wrapper/unit, reopen dual path, Sentry rules | #13890 body: cloud-init fetch, enroll unit, reopen dual path | asked |
| #13942 fold-in (T11) | "" | inferred — justification: #13942's P3s were deferred to "the next PR touching `apps/keyward/host`", which this PR is; folding avoids a second edit cycle on the same files |
| Liveness assets publisher (T1) | "" | inferred — justification: required for ask 4; the measured lean prototype leaves 380 B, under the 512 B the operator asked for, so `user_data` bytes must move out |
| Expenses row rewrite | "" | inferred — justification: the merge creates a newly billed resource (primary IP) and the existing row is stale; the expense ledger must reflect billed resources |
| `git-data-host-reboot.yml` (`verify`, `readback`) | "" | inferred — justification: the O6 verification reboot and the PR-D3 readback re-run need a no-SSH route (hr-no-ssh-fallback-in-runbooks) and none exists; `remedy` was cut (C2) |
| ADR-231 addendum and ceiling comment | "" | inferred — justification: C10; the workflow-size duty must be recorded when caller bytes are added |

### Split Assessment

- Subsystems touched: 6 — `apps/keyward`, `apps/web-platform`, `.github/workflows`, `scripts`, `tests/scripts`, `plugins/soleur` (plus `knowledge-base` records)
- Planned files: 47 (Files to Create + Files to Edit) | Estimated changed lines: about 2,500
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines — exceeded
- Recommendation: split — the code PR (this branch, draft #14129) and a follow-up evidence PR (rehearsal evidence and filled pin, T12); a further B-2a (publishers, pin, watcher, probe; no `user_data`) / B-2b (host wiring) split only if review round 1 returns more than 3 P1/P2 findings. The code PR stays whole because the pin, the module and the `user_data` change must land together for the rung-2 gate to bind them (Guard 6).

## Open Code-Review Overlap

Three open `code-review` issues name files this plan edits:

- #13854 (pin graded apply lines for host-creating jobs in other workflows) — **Acknowledge**: it concerns host-creating jobs outside `apply-web-platform-infra.yml`'s replace job; B-2 adds steps to the replace job, which #13854 already covers.
- #7098 (audit `run:` bodies whose `set` omits `-e`) — **Acknowledge**: every new `run:` body B-2 writes starts with `set -euo pipefail`, so it adds nothing to that audit.
- #11825 (harden `extractTfMonitorNames()`) — **Acknowledge**: B-2 adds rules to `issue-alerts.tf` through the existing parse; the parser change is a different concern.

#13942 (not labelled `code-review`, deferred to this PR) — **Fold in** (T11): all four P3s plus CQA-V1/V2; the PR body carries `Closes #13942`.

## User-Brand Impact

<!-- lint-infra-ignore start: keyward custody design (ADR-341) and per-class user outcomes; operator acts named here are reserved to the operator by the binding brief -->
- **If this lands broken, the user experiences:** after the prd replace, or any later reboot, the git-data volume opens late or not at all, so every session, clone and push that needs git-data fails until the Doppler fallback opens it. Phase 1 keeps Doppler on every failure path, so the worst B-2 case is a boot delay bounded by the pinned unlock deadline, plus a second attended downtime window if the host comes up unenrolled and needs another replace. Before the operator's replace nothing reaches the live host: the merge itself does not replace `hcloud_server.git_data` (it is an operator-applied exclusion with no per-merge `-target`).
- **If this leaks, the user's data is exposed via:** R encrypted to a recipient the operator did not choose (blocked by the operator-only recipient commit and the `recipient_sha256` comparison); a substituted `keyward-host` binary (blocked by the in-repo sha256 checked before execution); P released over a classical TLS group (blocked by the PQ-only client); enroll fields or the passphrase in a Sentry/Better Stack row (only class, reason, status, op, rc and sha256/fingerprint values are emitted; the reporter keeps the key only to feed the redactor, T8).
- **Brand-survival threshold:** `single-user incident`.
- **Threshold reasoning:** one git-data volume holds every connected user's repositories; one exposed or permanently locked volume is every customer's code at once (carried from the slice-B plan and ADR-341).

Per-class impact once B-2 wires the client (CPO C1, updated for B-2's pinned deadline; phase 1 = Doppler path present):

| Failure | User sees in phase 1 | Remedy |
|---|---|---|
| success (`unlock_path=keyward`) | nothing | none |
| `network` / `upstream` transient | boot delay up to 60 s (`--deadline 60s`, T6; 135 s worst with `OpenGrace` and the kill grace), then Doppler opens the volume | none; paged per class |
| `pq_refused` / `tls_cert` | Doppler at once; no downtime | paged high; the D2 chain probe and the edge are investigated |
| terminal (`locked`, `counter`, `ip`, `signature`, `not_enrolled`, `kek_missing`, `unknown`) | Doppler at once; no downtime (B11) | paged; re-enroll is a window plus a replace |
| local `usage` (`harden`, `env`, `busy`) | Doppler at once (`busy` after waiting up to the deadline) | paged; unit fixed by a replace |
| `cryptsetup` exit 16 (`no_key`, `rc_<n>`, `timeout`) | Doppler; after `timeout` the fallback re-checks the mapper first | paged; `no_key` re-enroll via replace |
| `state` exit 18 | Doppler at once | paged; replace |
| `unenrolled` exit 19 | Doppler, info row, unpaged | the next window plus replace |
| signal death (rc ≥ 128) | Doppler at once, `class=signal` | paged |
| keyward-host binary missing or failed its sha256 at birth (GitHub down, bad asset) | the birth stage fails and pages; the reopen path never needs the binary to open via Doppler (CPO C2 widened) | next attended replace |
| liveness feeder missing (moved out of `user_data`, T1) | nothing at first; host-liveness monitoring blind | its fetch failure pages at birth; the `soleur-git-data-host-prd` heartbeat (born paused, `arming_pending`) catches absence once armed |
| prd window expired mid-replace (CPO N4) | nothing beyond the window; host unenrolled, Doppler opens | enroll waits up to 1,500 s, so a new window in that time completes it; after that, a new window plus a host replace (D3; the key-bearing enroll runs only at birth, and a later boot only reprints or signals `local_not_enrolled`, C3); `--minutes 30` always |
| keyward unreachable when the replace is dispatched (CPO N1) | a recovery replace is not blocked; the override run reads the window once, so it adds no 20-minute poll (D-7) | typed `unpaired_replace` override; its audit goes to two sinks before apply, Sentry (pages `git-data-keyward-unpaired`) and Better Stack: one failing writes `::error UNAUDITED` and proceeds, both failing refuse `audit_unsent` (D3a, D-4); resets slice C's clock (T4) |
| Sentry rule list unreadable when the replace is dispatched (D-2) | a recovery replace is not blocked by an instrument outage | the same typed override bypasses `b3_rule_unreadable` with its audit; B-3's build-file check still applies. In a Sentry outage the audit lands in Better Stack only (`::error UNAUDITED`, no page) and B-3's `git-data-unavailable` alert is dark too, so the tester notice is sent without that alert's prompt |
| Doppler down at a reboot | the store stays closed and git-data is unavailable (the B-3 notice) even with keyward healthy: the reopen unit runs under `doppler run`, so keyward is never asked | `luks_reopen` fatal (`action=unit`) pages; the restart ladder and the 15-minute timer reopen once Doppler is back; no replace. Slice C removes the dependency |
| `ack-recovery` never done | nothing in phase 1; the next replace needs `--discard-unacked-recovery` | `keyward_enroll_ok` re-emits the fields every boot and the readback script re-prints the command (T7) |
| keyslots accumulate (R1 add-only) | nothing until ~29 slots, then every boot falls back | `keyslots>=16` warns through `git-data-keyward-hygiene`; slice C `retire` |
| unplanned reboot while keyward is down | up to 60 s (135 s worst) of extra unavailability outside a window | accepted; the B-3 `git-data-unavailable` alert drives the tester message |
| enroll refused (`recipient`, `swap`, `stdin`, window settings wrong) | none at unlock (enroll never blocks the reopen path) | paged; window plus replace |

Handoff requirements carried from the slice-B plan and met here: state directories root-owned 0700; fallback re-checks `/dev/mapper/<name>` after `reason=timeout`; boot verify reads only the `keyward_enroll` line; any unit running `keyward-host` keeps root with `CAP_IPC_LOCK` and does not lower `LimitMEMLOCK`, and sets no `MemoryMax` below ~80 MiB locked plus cryptsetup's argon2id memory.
<!-- lint-infra-ignore end -->

Sign-off: `requires_cpo_signoff: true`. CPO approved with conditions on 2026-12-14 (C1-C4 carried, C1 updated as above; N1-N4 new, each mapped to a ruling in `decision-challenges.md`). `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: "Per boot: exactly one decision reopen row (a restarted run may add one unlock_path=preopened info row) (luks_reopen_ok with unlock_path=keyward|doppler, or luks_reopen_fallback) through /usr/local/bin/git-data-emit; at birth: keyward_enroll_ok or keyward_enroll; per later boot while enrolled: keyward_enroll_ok (no-secret reprint). Daily: scheduled-keyward-host-watch.yml check-in (watch + chain-probe). Per merge touching apps/keyward/host/**: keyward-host.yml publish job result."
  cadence: "per boot (host rows); daily (watcher, Sentry cron monitor margin sized from observed GHA lateness); per merge (publish)"
  alert_target: "Sentry rules (ActiveMembers, label=prd): git-data-keyward for fallback and enroll failure, git-data-keyward-hygiene for swap and keyslot warnings, git-data-keyward-unpaired for the unpaired-replace override; git-data-boot-fatal for keyward_host_dl and liveness_fetch; Sentry cron monitor scheduled-keyward-host-watch for a failed chain probe or a missed run; deduped GitHub issues labelled keyward-host-bump for bump findings"
  configured_in: "apps/web-platform/infra/cloud-init-git-data.yml, apps/web-platform/infra/git-data-luks-reopen.sh, apps/web-platform/infra/keyward-enroll.sh, apps/web-platform/infra/sentry/issue-alerts.tf, apps/web-platform/infra/sentry/cron-monitors.tf, .github/workflows/scheduled-keyward-host-watch.yml, .github/workflows/keyward-host.yml"
error_reporting:
  destination: "Host: git-data-emit (direct Sentry envelope plus Better Stack row; the git-data analogue of layers 1-3). CI: workflow-run logs and ::error:: verdict lines (layer 6). Dispatch refusals: ::error title=... verdict=<b3_absent|b3_unverifiable|asset_missing|pin_unreadable|no_window|audit_unsent> in the replace job."
  fail_loud: "every non-zero keyward-host exit or signal produces luks_reopen_fallback at error with class and reason in the message; a missing binary is reason=binary_absent; exit 19 is an info row so every boot has one row; the dispatch refuses rather than proceeding without a window, unless the typed override pages."
failure_modes:
  - mode: "keyward unlock fails and Doppler opens the volume (any class)"
    detection: "luks_reopen_fallback row with fallback_class/fallback_reason tags"
    alert_route: "git-data-emit (git-data-emit direct envelope, the git-data analogue of layers 1-3) -> Sentry rule git-data-keyward (one issue per (class, reason) message) and Better Stack"
  - mode: "keyward-host or a liveness asset missing or failing its sha256 at birth"
    detection: "stages keyward_host_dl / liveness_fetch at fatal"
    alert_route: "git-data-emit (git-data-emit direct envelope, the git-data analogue of layers 1-3) -> Sentry git-data-boot-fatal; liveness absence also caught by the soleur-git-data-host-prd heartbeat once armed"
  - mode: "enroll refused or timed out (no window, wrong pin, recipient, swap, recovery_unacked)"
    detection: "keyward_enroll row at error with class and reason; the replace job's readback prints no ack command and its re-run line"
    alert_route: "git-data-emit (git-data-emit direct envelope, the git-data analogue of layers 1-3) -> Sentry git-data-keyward; readback ::error:: annotation in the workflow-run log (layer 6)"
  - mode: "birth enroll never emits (unit killed by RuntimeMaxSec, or host rebooted mid-enroll)"
    detection: "no keyward_enroll_ok or keyward_enroll row for the new server_id within 1,700 s; the readback prints no ack-recovery command and prints the re-run line; a later verify reboot's reopen row shows reason=local_not_enrolled"
    alert_route: "layer 6: the replace job's readback log and the tracking issue's O5 row; the local_not_enrolled reopen row in Better Stack; repair is a window plus a replace (D3)"
  - mode: "replace dispatched without an open prd window, with an unreadable primary IP, a missing asset, or B-3 absent or unverifiable"
    detection: "scripts/lib/git-data-keyward-preconditions.sh verdict lines"
    alert_route: "layer 6: red replace run with an ::error:: verdict; the override path emits keyward_unpaired_replace to Sentry git-data-keyward-unpaired"
  - mode: "live chain leaves the embedded roots, or the edge stops offering X25519MLKEM768"
    detection: "chain-probe job (daily and before every publish)"
    alert_route: "Sentry monitor (cron) error check-in for scheduled-keyward-host-watch (unrouted until the follow-up routing PR per the two-PR cron-monitor rule; the B10 rehearsal gate covers the gap); red keyward-host.yml publish run (layer 6)"
  - mode: "a reachable CVE or an outdated Go patch or filippo.io/age"
    detection: "watch job"
    alert_route: "workflow run log (layer 6) plus one deduped GitHub issue per finding (LIST endpoint, exact title)"
  - mode: "keyslots accumulate toward the OpenGrace limit"
    detection: "keyslots tag on keyward_enroll_ok; kw_warn=1 at 16 or more"
    alert_route: "git-data-emit (git-data-emit direct envelope, the git-data analogue of layers 1-3) -> Sentry git-data-keyward-hygiene"
  - mode: "a publish fails on main (keyward-host.yml publish or publish-git-data-assets.yml red)"
    detection: "the red push run; caught synchronously at the next replace, create or rehearsal by precondition asset_missing"
    alert_route: "layer 6: red workflow run on main and the asset_missing ::error:: verdict"
  - mode: "readback times out or finds a keyward_enroll error row"
    detection: "no keyward_enroll_ok for the new server_id within 10 min, or a keyward_enroll row for it"
    alert_route: "layer 6: ::error title=keyward enroll failed:: (class, reason, op, rc) or ::warning:: with the mode=readback re-run line; the run stays green (T7)"
  - mode: "prd host stays unenrolled after birth (birth failure resolved, or a row lost)"
    detection: "reopen exit-19 rows luks_reopen_ok unlock_path=doppler reason=local_not_enrolled with label=prd"
    alert_route: "git-data-emit (direct envelope, the git-data analogue of layers 1-3) -> Sentry git-data-keyward-hygiene via kw_warn=1 on prd exit-19 rows (D5); also O6 verify red in the maintenance slot"
  - mode: "swap present on the host"
    detection: "kw_warn=1 tag on the reopen row (detail names swap)"
    alert_route: "git-data-emit (git-data-emit direct envelope, the git-data analogue of layers 1-3) -> Sentry git-data-keyward-hygiene"
logs:
  where: "Better Stack rows from git-data-emit (fields: stage, level, host_name, server id, unlock_path, reason, fallback_class, unlock_ms, enroll hashes and fingerprint; never P, R or the key); Sentry events; GitHub Actions logs for publish, watcher, preconditions, readback and reboot"
  retention: "Better Stack and Sentry per the existing git-data retention; GitHub Actions 90 days"
discoverability_test:
  command: "curl -sS --max-time 10 'https://keyward.soleur-keyward.workers.dev/v1/window-open?label=prd'"
  expected_output: "\"open\":"
```

The probe reads the exact input the replace gate reads (C7, unauthenticated). The host-side rows are read with `bash scripts/lib/keyward-enroll-readback.sh` (Better Stack read token from Doppler `prd`), which is too slow and credentialed for preflight's 15 s sandbox, so it is the runbook's command, not this field's.

## Task Design

Two new scheduled or triggered workflows run unattended:

- `scheduled-keyward-host-watch.yml`: daily; idempotent (LIST-endpoint dedupe with exact titles, never `--search`); bounded (govulncheck plus one TLS dial, timeout 15 min); fails loud through the Sentry cron monitor; first run verified by `workflow_dispatch` right after merge (a new workflow cannot be dispatched before it is on main) and the first scheduled tick tracked in the tracking issue; the cron monitor margin and the 48 h B10 window are derived from a measured `started_at − created_at` lateness query over existing scheduled workflows in the work phase. It uses no LLM and spends no API budget.
- `publish-git-data-assets.yml` and the `publish` job: triggered by main pushes on their paths; idempotent on existing tags; refuse on content mismatch; never delete a published release.

Schema per `plugins/soleur/skills/plan/references/task-design-gate.md` (added by deepen-plan, Phase 4.13):

```yaml
tasks:
  - task: scheduled-keyward-host-watch
    trigger: daily cron on main (gate-override marker new-scheduled-cron-prefer-inngest; repo-scoped work, no app context) plus workflow_dispatch
    services: reads go.dev/dl JSON, proxy.golang.org (filippo.io/age), govulncheck over apps/keyward/host, one X25519MLKEM768 TLS dial to keyward.soleur-keyward.workers.dev; writes GitHub issues labelled keyward-host-bump and a Sentry cron check-in
    next: nothing automatic; a filed keyward-host-bump issue is picked up by a human or the normal drain; the rehearsal's B10 check reads this workflow's newest scheduled conclusion
    human_reentry: close or edit the filed issue; disable the workflow from the Actions tab; the cron monitor pages on a missed or failed run
    dedupe: LIST-endpoint dedupe before filing (gh issue list --state open --label keyward-host-bump --limit 200, exact jq title match), so one finding is one open issue regardless of how many runs see it
    source_dedupe: the exact sanitized title is the immutable ticket key; open-issue LIST match blocks a second filing
  - task: publish-git-data-assets
    trigger: push to main on the liveness files, the git-data-userdata module and the workflow itself; workflow_dispatch from main
    services: reads the committed liveness files; writes GitHub prereleases git-data-asset-<sha256[:16]>-g<N> through scripts/lib/publish-pinned-release.sh
    next: nothing automatic; the replace preconditions and the host birth fetch read the published assets
    human_reentry: re-dispatch from main; a mismatching existing tag fails the run red for a human; published releases are never deleted
    dedupe: content-addressed tag (sha256 of the file) plus an idempotency precheck: an existing tag is downloaded and sha256sum -c compared, exit 0 on match without republishing
    source_dedupe: not a ticket source
  - task: keyward-host-publish (new job in keyward-host.yml)
    trigger: push to main on apps/keyward/host/** and workflow_dispatch from main, after every verify job and chain-probe succeed
    services: reads the repro job's release-mode artifacts and the committed pin; writes the keyward-host-<sha256(pin)[:16]>-g<N> prerelease
    next: nothing automatic; the host birth download and the replace preconditions read the published assets
    human_reentry: re-dispatch from main; a mismatch fails red before any release call
    dedupe: tag derived from the committed pin plus the shared lib's existing-tag sha256sum -c precheck (exit 0 on match, fail on mismatch)
    source_dedupe: not a ticket source
  - task: git-data-host-reboot
    trigger: workflow_dispatch from main only (modes verify and readback; verify needs the confirm word REBOOT-GIT-DATA)
    services: reads the Hetzner server id and Better Stack reopen/enroll rows; writes one Hetzner reboot action (verify only)
    next: nothing automatic; prints unlock_path, reason, unlock_ms or the ack-recovery line
    human_reentry: operator-dispatched only; cancel the run; a refused run prints retry-after time
    dedupe: concurrency group git-data-state serializes with replaces, plus a refusal precheck (birth under 4,850 s with no enroll row, D-5) and an action-finished-time filter so a poll never counts rows from an earlier boot
    source_dedupe: not a ticket source
```

## Guard Contract

### Guard 1 — pin equals the reviewed build

**Property.** The sha256 the host checks before executing `keyward-host` equals a release-mode build of the merged source and recipient on two runner images.
**Assembly.** Chokepoint: `apps/keyward/host/keyward-host.sha256`, read by (a) the filled-slot step in `keyward-host.yml`, (b) the `publish` job's `sha256sum -c`, (c) the module's `regex()` read that feeds `user_data`. Three consumers, one file; no hand copy exists.
**Mutation matrix.**

| Edit | Expected |
|---|---|
| Change one byte of a source file without updating the pin | filled-slot step RED |
| Edit only the arm64 line of the pin (amd64 still matches) | filled-slot step RED (both arches compared) |
| Make the filled-slot step compare zero lines (empty pin read) | RED: the step requires exactly three parsed lines (own dispatch) |
| Add a third asset line after two compliant ones | format test RED |
| Module regex for an arch with no pin line | `terraform plan` fails |

**Harness rows.** Replace the suite's fixture pin with one built from a different recipient: suite RED. Must-PASS: a pin with the lines in the same order but a different (valid) recipient hash built from a fixture recipient passes the format test.
**Anchor.** The recipient and pin can change in one diff; integrity rests on the operator's own `recipient_sha256` comparison (O1) and the two-runner reproducibility, both outside the commit.

### Guard 2 — `user_data` headroom floor

**Property.** The stored (base64-gzip) render of the real git-data template stays at least 512 B under 32,768 B.
**Assembly.** `git-data-userdata-budget.sh` renders through the hand-mirrored module map; `git-data-render-strip-parity.test.sh` pins the mirror to the module (every render key, both callers).
**Mutation matrix.**

| Edit | Expected |
|---|---|
| Add 1 KB to an inlined script | budget RED at `--min-headroom 512` |
| Add a render key to the module but not to the mirror | parity test RED |
| Make the budget script measure an empty render (stored 0) | RED: the script refuses a render under a floor size (own dispatch) |
| Inline the liveness script back in addition to the asset keys | budget RED |

**Harness rows.** Run the suite with `--min-headroom 0`: the test asserting the flag is passed goes RED. Must-PASS: a render 600 B under the cap passes.
**Anchor.** The cap 32,768 is Hetzner's; the floor 512 comes from ruling B3, reviewed outside this diff.

### Guard 3 — replace refuses without a window, pin, assets and B-3

**Property.** No apply that renders git-data `user_data` for prd runs unless keyward reports an open prd window, every pinned asset matches, and B-3 is live, or the typed override paged.
**Assembly.** Chokepoint: `scripts/lib/git-data-keyward-preconditions.sh`, called by one step in `git_data_host_replace` (targets replace and rotate) and one in `git_data_host_create`, each immediately before `terraform apply`. A census test asserts every job in any workflow whose `-target` or `-replace` set names `hcloud_server.git_data`, or that runs an untargeted apply on this root (including `apply-deploy-pipeline-fix.yml` and `git-data-rung2-rehearsal.yml`), either calls it before the anchor/apply step or is listed in an explicit, commented exemption set (the rehearsal uses label `rehearsal` and its own gates). `git_data_host_replace` runs under `infra-privileged` with no reviewer, so the poll starts at dispatch, not after an approval.
**Mutation matrix.**

| Edit | Expected |
|---|---|
| Window read returns `{"open":false}` | refuse `no_window` |
| Window read returns HTTP 503 or times out | refuse `no_window` (never treated as open) |
| Hetzner primary-IP read fails | refuse `verdict=pin_unreadable` (no IP to print) |
| Remove the call from the create job while the replace job keeps it (second member) | census RED |
| Lib exits 0 having checked zero assets | RED: the lib asserts the asset count equals the module's (own dispatch) |
| Override set without `unpaired_reason` | refuse |
| Override set while B-3 absent | refuse `b3_absent` |
| Override set while the Sentry rule read fails (D-2) | proceed past `b3_rule_unreadable` after the audit, tagged `b3_rule=unreadable` |
| Override set and both audit sinks (Sentry, Better Stack) fail | refuse `audit_unsent` |
| Override set and only Sentry fails | proceed with the UNAUDITED annotation (D3a: no issue sink) |
| `build_sha` from `/health` is not an ancestor of `origin/main`, or fails `^[0-9a-f]{40}$` | refuse `b3_unverifiable` |
| A new step inlines `${{ inputs.* }}` inside a `run:` body | census RED |

**Harness rows.** Stub `curl` that ignores its URL and always returns `{"open":true}`: the suite's URL assertion goes RED. Must-PASS: `{"open":true}` with extra whitespace and a trailing newline passes.
**Anchor.** `window-open` is the Worker's live state, set only by the operator's signed `window` verb, outside the commit.

### Guard 4 — one reopen row, Doppler on every keyward failure

**Property.** Every reopen run that opens the volume emits exactly one decision row naming `unlock_path` (a later restart that finds the volume open may add one `unlock_path=preopened` info row, which the harness asserts separately), and any keyward exit other than 0 reaches Doppler after re-reading the mapper.
**Assembly.** `git-data-luks-reopen.sh` is the only caller of `keyward-host unlock`; emissions flow through `git-data-emit`. The runtime suite drives it with stubs over the full exit-code set (0, 2, 10-19, 124, 137, missing binary).
**Mutation matrix.**

| Edit | Expected |
|---|---|
| Drop the `cryptsetup status` re-read after `timeout` | RED (stub leaves the mapper active; double-open fails) |
| Emit both `luks_reopen_fallback` and `luks_reopen_ok` on a fallback | RED (exactly one row) |
| Treat exit 19 as fallback (error) | RED |
| Handle exit 10 correctly but not exit 11 (second member) | RED (every code row runs) |
| Runtime suite runs zero exit-code rows | RED: row count asserted (own dispatch) |
| Raise `--deadline` to 90s | static arm RED (T6 arithmetic pinned) |

**Harness rows.** A stub `keyward-host` that ignores its arguments: the argv assertion goes RED. Must-PASS: stderr with extra leading lines before the class line still parses.
**Anchor.** The exit-code table lives in `apps/keyward/host/internal/wire/transport.go`; a census compares the suite's code list to it.

### Guard 5 — the key's only allowed form

**Property.** In the reopen script and the enroll wrapper, `GIT_DATA_LUKS_KEY` is expanded only as `printf '%s' "$GIT_DATA_LUKS_KEY" |` or `printf "%s" "$GIT_DATA_LUKS_KEY" |` (presence tests `${GIT_DATA_LUKS_KEY:+x}` / `-n "${GIT_DATA_LUKS_KEY:-}"` allowed), and every `keyward-host` invocation (reopen script, enroll wrapper, cloud-init runcmd) starts with `env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/nonexistent` (D1); a stub `keyward-host` records its starting `/proc/$$/environ` and the test requires exactly `{PATH, HOME}` with `DOPPLER_TOKEN`, `GIT_DATA_LUKS_KEY` and `BETTERSTACK_LOGS_TOKEN` set in the caller.
**Assembly.** Both files, plus any new file under `apps/web-platform/infra/` that names `keyward-host`.
**Mutation matrix.**

| Edit | Expected |
|---|---|
| `echo "$GIT_DATA_LUKS_KEY"` | RED |
| Key passed as an argv element | RED |
| A `keyward-host` call without the `env -i` prefix, or with `env -u` only | RED |
| `DOPPLER_TOKEN` set in the caller reaches the stub's environment | RED (runtime row) |
| `set -x`, `xtrace`, `BASH_XTRACEFD` or `bash -x` in either file or its unit's `ExecStart` | RED (xtrace would print the expanded key to journald) |
| A compliant first use and a non-compliant second use (second member) | RED |
| Census scans zero files | RED (file count asserted) |
| `${GIT_DATA_LUKS_KEY:+x}` and `[ -n "${GIT_DATA_LUKS_KEY:-}" ] \|\| die` (existing guard) | PASS |
| `printf "%s" "$GIT_DATA_LUKS_KEY" \|` inside `sh -c` | PASS |

**Harness rows.** Point the census at an empty directory: RED. Must-PASS: the compliant form with different spacing inside `printf '%s'` passes.
**Anchor.** None stored. Threat model: this guards accidental leaks by a later edit, not a hostile editor; residuals (`printenv`, `/proc/self/environ`) are closed by `--only-secrets` and the `env -i` prefix (runtime stub row), not by the static census.

### Guard 6 — a liveness edit still re-holds the rung-2 gate

**Property.** Changing any moved liveness file, the keyward-host pin or the enroll files changes the rung-2 bound hash, so a replace re-holds until new evidence.
**Assembly.** `git_data_rung2_bound_files` in `tests/scripts/lib/git-data-birth-readiness-gate.sh` and every `file`-family binding (`file`, `filesha256`) in the module.
**Mutation matrix.**

| Edit | Expected |
|---|---|
| Edit `git-data-liveness.sh` | gate HOLD |
| Edit `git-data-liveness.timer` after a compliant `.sh` binding (second member) | gate HOLD |
| Bound-set derivation returns zero files | RED (own dispatch) |
| Edit `apps/keyward/host/keyward-host.sha256` (bound through a strict single-line `filesha256("${path.module}/…")` / `file(...)` literal) | gate HOLD |
| Edit `keyward-enroll.sh` or `keyward-enroll@.service` | gate HOLD |
| Pin read through a non-literal form (`file(local.p)`) | ABORT (non-strict call reported) |

**Harness rows.** A fixture module with a `filesha256()` binding not in the set: RED. Must-PASS: a whitespace-only change to a file outside the module's bindings leaves the gate released.
**Anchor.** The evidence file records the hash from a real rehearsal run id.

### Guard 7 — the merge apply never touches the git-data server

**Property.** The per-merge apply's plan creates `hcloud_primary_ip.git_data_v4` and contains no action on `hcloud_server.git_data`.
**Assembly.** The per-merge `-target` list in `apply-web-platform-infra.yml` and `OPERATOR_APPLIED_EXCLUSIONS` in `terraform-target-parity.test.ts`; GD7-1 (live tree) and GD7-2 (mutation rows) in its Guard 7 describe block. There is no plan-shape fixture (GD7-3 was removed in review).
**Mutation matrix.**

| Edit | Expected |
|---|---|
| Add `assignee_id = hcloud_server.git_data.id` to the IP | GD7-2 RED (the IP's reference closure reaches an `hcloud_server`) |
| Add `-target=hcloud_server.git_data` | RED in a new `terraform-target-parity.test.ts` describe block (precedent: the heartbeat / proxy-TLS blocks): the IP is in the per-merge targets and not in `OPERATOR_APPLIED_EXCLUSIONS` or dispatch targets, `hcloud_server.git_data` is not a per-merge target, and `refClosure([ip])` contains no `hcloud_server.*` (covers the `assignee_id` mutation statically) |
| Drop `-target=hcloud_primary_ip.git_data_v4` | parity test RED |

**Harness rows.** A fixture plan JSON with the server under `no-op` only must PASS; one with `update` must go RED.
**Anchor.** Hetzner's live state, read back by the replace job's T4 step. The plan fixture is produced by `terraform show -json` with the locked provider (not hand-written); Guard 3's census and Guard 6's binding scan parse YAML/HCL with a parser (`python3 -I` + `yaml.safe_load`; `terraform graph` or the module's own binding list), and the parity test renders both `keyward_label` arms.

### Guard 8 — `keyward-host-bump` issue lifecycle

**Property.** The watcher files at most one open issue per finding title, only from a completed `watch` step, with a sanitized title, under a label that exists.
**Assembly.** The single filing step in `scheduled-keyward-host-watch.yml`; its title builder takes text from go.dev JSON, the module proxy and govulncheck output (external text), and builds titles only from a fixed template plus tokens that pass a regex (`^go1\.[0-9]+\.[0-9]+$`, `^v[0-9]+\.[0-9]+\.[0-9]+$`, `^GO-[0-9]{4}-[0-9]{4,}$`), dropping anything else; values pass through `env:`, the body is written with `--body-file`, tool output sits in a code block (no @-mentions) and is length-capped. Transition table: `step | verdict | if: | reachable when producer skipped/crashed/cancelled | title predicate | test` — filing only on `watch` success with findings; no close path (operator closes).
**Mutation matrix.**

| Edit | Expected |
|---|---|
| Filing step reachable when `watch` was skipped or cancelled | RED |
| Title containing a control character or U+2028/U+2029 not stripped | RED |
| Second finding with a title differing only in a stripped character from an open one | dedupe RED if it files twice |
| Filing step runs with zero findings parsed from a non-empty report | RED (own dispatch) |
| Label `keyward-host-bump` absent | the workflow creates it (`gh label create --force`) before filing; test RED if the step is missing |

**Harness rows.** A stub `gh issue list` returning 31 issues with the match at position 31: RED unless `--limit 200` is passed. Must-PASS: the same title with different trailing whitespace dedupes.
**Anchor.** Existing open issues on GitHub, outside the commit.

## Infrastructure (IaC)

- New resource `hcloud_primary_ip.git_data_v4` in `apps/web-platform/infra/git-data.tf` (existing root; state, backend and drift detection unchanged). Created by the per-merge apply (`-target`), `delete_protection = true`, `auto_delete = false`, `prevent_destroy`, `ignore_changes = [assignee_id]`.
- `hcloud_server.git_data.public_net.ipv4` set to it; applies only through the authorized replace.
- No new root, no new provider, no new secret. The Hetzner read in the preconditions lib uses the job's existing read-capable token.
- `scheduled-terraform-drift.yml` will show the pending `hcloud_server.git_data` diff (user_data and public_net) from merge until the replace; this is the same expected-pending state every git-data template edit already produces (verify the drift job's git-data handling in the work phase).

## Downtime & Cutover

<!-- lint-infra-ignore start: describes the CI-dispatched replace and reboot routes and their downtime bounds; no human-run infra step -->
Added by deepen-plan (Phase 4.55). Three operations in B-2 touch the serving git-data surface; each is named with its cutover mechanism.

| Operation | Surface | Offline? | Mechanism and why |
|---|---|---|---|
| Merge (per-merge apply) | none | No | Creates only `hcloud_primary_ip.git_data_v4` (`assignee_type = "server"`, `ignore_changes = [assignee_id]`, unassigned until the next replace). `hcloud_server.git_data` stays in `OPERATOR_APPLIED_EXCLUSIONS`, so the per-merge plan cannot touch the server; Guard 7 and the new parity describe block reject any per-merge `hcloud_server.git_data` change. Zero-downtime by construction, no reboot. |
| O5 first prd replace | git-data host (every user's repos, via web sessions) | Yes, bounded | The `public_net` change to the primary IP, the new `user_data` (keyward-host, enroll, dual-path reopen) and the asset fetches all need a new host: `hcloud_server` `user_data` changes force a replace (no `ignore_changes` on git-data `user_data`). A zero-downtime path was evaluated and is not available: the git-data LUKS volume is a single Hetzner volume that attaches to one server at a time, so blue-green (provision new, drain, cut over) cannot hold the data on two hosts, and rolling or expand-contract does not apply to a singleton host. Residual downtime is accepted under these bounds: (1) it runs only in the announced maintenance slot after the Variant 0 tester notice (CPO); (2) it runs only with B-3 live (T5), so during the gap the web app shows the git-data-unavailable state and saves never overwrite newer work; (3) the window is the existing replace route's: delete, create, boot-completion poll, pin-load (the readback runs after pin-load so it adds no user downtime); `git_data_host_replace` `timeout-minutes` rises from 50 to 105 to cover the preconditions step (its 30-minute step cap holds the window poll, which runs before the delete), the bounded readback (about 11 minutes, after pin-load) and the pin-load step (20 minutes), which the earlier floor left out; none of the three adds downtime: the poll and the readback sit outside the window and pin-load was already part of it; (4) per-stage verification: plan-shape gate (`server_replaced == 1`), boot-completion signal, pin-load, then `luks_reopen_ok`/`keyward_enroll_ok` readback; (5) rollback is the Rollback section's revert-and-replace, and keyward failure at boot falls back to Doppler inside the same boot (no extra downtime, B11). Operator sign-off: the O5 dispatch itself (operator-typed, production-mutating authorization). |
| Merge until O4 (rung-2 gap) | git-data replace route | No outage, but no replace | The merge changes the template hash, so the rung-2 interlock refuses every git-data replace until O4's evidence PR merges. If the host is lost in that gap, the recovery is a revert of B-2: the reverted template matches the committed evidence again (B-2 does not touch the evidence file), so the replace route opens on the Doppler-only template (cutover runbook, Rollback). Keep the gap short: the rehearsal runs right after merge. |
| Unplanned reboots after O5 (phase 1) | git-data host | Yes, as today, plus the unlock | Every non-birth boot runs `keyward-host unlock` before the Doppler fallback. Healthy keyward adds the row's `unlock_ms` (one release plus the argon2id open). Unreachable keyward adds up to 135 s (60 s deadline, 60 s `OpenGrace`, kill grace) before Doppler opens the volume. A Doppler outage fails the reopen whatever keyward does (see User-Brand Impact). No zero-downtime alternative exists for a reboot of a singleton host. |
| O6 verification reboot | git-data host | Yes, short | A Hetzner reboot is the property under test (reopen after a non-birth boot) and cannot be replaced by a zero-downtime operation. Bounded by bundling it inside O5's maintenance slot (CPO), refused while the birth enroll may still run, gated on the rehearsal's measured reboot evidence (`unlock_ms`); if the host does not return, host-down monitors page and the remedy is the replace route. |
<!-- lint-infra-ignore end -->

## Encryption Posture

<!-- lint-infra-ignore start: ledger and claim-ledger rows describing connection posture (ADR-341); no operator steps -->
New connections and resource types this PR creates (`scripts/encryption-posture-ledger.json`, linted by `scripts/lint-encryption-posture.py`):

| Ledger entry | Kind | Posture | `enforced_at` (must resolve, non-test) |
|---|---|---|---|
| `git-data host -> keyward.soleur-keyward.workers.dev (key release and enroll)` | connection | `pqc_kex: hybrid-mlkem`, `min_tls_version: "1.3"`, `cert_verification: on`, `tls: "TLS 1.3, X25519MLKEM768 only for every keyward-host call (refuses any other group before the first request byte), embedded roots only; the unauthenticated window-open read by the CI precondition poll is classical TLS and carries no key material"`, `disclosed_as: not-publicly-claimed`; `does_not_defend` names Cloudflare terminating TLS at its edge (disclosed processor), a compromised git-data host, and a mis-issued certificate from an embedded root (the D2 chain probe narrows detection, slice C adds CT monitoring); `pqc_evidence` states the transport tests plus "not yet measured from the git-data image" until the rung-2 rehearsal's PQ probe lands in the evidence PR | `apps/keyward/host/internal/wire/transport.go`; `apps/web-platform/infra/cloud-init-git-data.yml` (pinned fetch); `apps/web-platform/infra/git-data-luks-reopen.sh` |
| `git-data host -> github.com (keyward-host and liveness release-asset fetch)` | connection | classical TLS by GitHub's edge (vendor-blocked: GitHub serves no PQ group the client can require); integrity rests on the sha256 committed in the repo and checked with `sha256sum -c` before execution, so a hostile edge can deny but not substitute; `min_tls_version: "1.2"` (curl default), `cert_verification: on` (system CA store), `disclosed_as: not-publicly-claimed`; `does_not_defend` names a harvest-now-decrypt-later observer of the (public, non-secret) asset bytes, a GitHub-side denial of service that delays birth (the fetch is non-blocking and the boot-fatal stage pages), and a compromised repo commit that changes both the file and its pin (code review and the rung-2 re-hold gate are the controls); `pqc_exception` reason `vendor-blocked`, tracking #13620, `expires_on` set to the slice-C review date in the ledger row | `apps/web-platform/infra/modules/git-data-userdata/main.tf`; `apps/web-platform/infra/cloud-init-git-data.yml` |
| `hcloud_primary_ip` | `non_store_types` | an IP address holds no user data | n/a |
| Existing `operator machine -> keyward…` row | unchanged | its `does_not_defend` names "slice B (#13762)" as the open item for the host side; rewrite to point at the new host row | n/a |
| Existing `gitDataStore` Doppler read rows | amended | describe the Doppler read as the phase-1 fallback (B11), kept until slice C | n/a |

The `[prod-unmeasured]` tag lives in `knowledge-base/legal/public-security-claim-ledger.md`, not in the JSON ledger. B-2 adds no public claim, so no claim-ledger row is added; the JSON row's `pqc_evidence` carries the "not yet measured on the git-data image" wording, and the post-rehearsal evidence PR rewrites it with the measured run id (operator act 2's output). The prd window is not opened until that PR merges (handover step 4 precondition).
<!-- lint-infra-ignore end -->

## Architecture Decision (ADR / C4)

- **ADR-341 amendment** (`knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`): add `## Amendment 2026-12-14: slice B-2 host wiring (#13890)` and an `amended_by` entry. It records: the release-asset distribution and pin (T2/T3), the liveness assets moved out of `user_data` (T1), the primary IPv4 and its placement (T4), the dual-path reopen with the pinned `--deadline` (T6) and the move of the reopen row's emission from after mount/identity to the decision point (C4; this reverses the recorded "emit last so a restart cannot land in the silent `noop` branch" choice and accepts a lost row on a transient emitter failure), the window gate and its override (T4), the reporter decision (T8), the watcher and chain probe (T9), and the new Sentry stages (T10). It also fixes the "damaged" wording at the harden-failure path (#13942 item 2).
- **C4** (`knowledge-base/engineering/architecture/diagrams/model.c4`; `views.c4` and `spec.c4` read, no edit expected because `gitDataStore`, `github` and `cloudflare` are already in `view containers of platform`):
  - add `gitDataStore -> cloudflare "Releases its LUKS passphrase from keyward at boot and enrolls inside an operator window (keyward-host, X25519MLKEM768-only TLS 1.3, ADR-341)"`;
  - add `gitDataStore -> github "Fetches the sha256-pinned keyward-host release asset at first boot (prerelease keyward-host-<id>)"` following the `zotRegistry -> github` precedent;
  - rewrite `gitDataStore -> doppler` to say the boot read is the phase-1 fallback after keyward, kept until slice C;
  - rewrite the keyward comment ("Slice B adds the git-data host's boot-time release edge") to name the edge now present;
  - `scheduled-keyward-host-watch.yml` is a scheduled GitHub workflow with a Sentry heartbeat: add its edges per the scheduled-workflow convention (`github -> cloudflare` chain probe, `github -> sentry` heartbeat if the convention requires it) and update `plugins/soleur/test/c4-count-parity.test.sh` counts.
  - Regenerate with `scripts/regenerate-c4-model.sh`; `plugins/soleur/test/c4-model-freshness.test.sh` and the canonical tests gate it. The renderer warning in the keyward comment (`cloudflare -> sentry` plus `founder -> cloudflare` drops the containers view) is respected: B-2 adds no `cloudflare -> sentry` edge.

## Operator Holds

- Hold: merge #14129 after B-3 is merged and deployed
  Gate: pr-merged 13975

## Class R Checks

Checked: prod /health build_sha contains apps/web-platform/server/git-data-availability.ts — https://app.soleur.ai/health served build_sha 6cf89f6342 (supabase connected); `git cat-file -e 6cf89f6342:apps/web-platform/server/git-data-availability.ts` succeeds and B-3's merge bf4a6fbd88 is its ancestor, 2026-12-14T13:50Z (re-read immediately before merge)

## Acceptance Criteria

### Pre-merge

- [ ] The merge waits on O1 and the pin, enforced by the D-6 test in the required `test` check (fails unless `recipient.txt` is non-empty and `keyward-host.sha256` has exactly three well-formed lines with no all-zero hash): `apps/keyward/host/recipient.txt` holds the operator's recipient, committed by the operator (O1); no agent commit touches it.
- [ ] No all-zero placeholder pin remains (the same D-6 test, A5); `apps/keyward/host/keyward-host.sha256` equals the filled-slot job's printed pin; CI's filled-slot comparison is green on both runner images (`keyward-host.yml` repro-compare + filled-slot step).
- [ ] `keyward-host.yml` has `chain-probe` and `publish` jobs; `publish` `needs` every verify job, is the only job with `contents: write`, and runs only on push to main or dispatch (workflow test).
- [ ] `scripts/lib/publish-pinned-release.sh` and its stub-`gh` test cover create, matching existing tag, mismatching existing tag, stale draft; both `publish-git-data-assets.yml` and the `keyward-host.yml` `publish` job call it (C5); `publish` checks the `repro` artifacts against the committed pin before any release call (C6).
- [ ] `bash apps/web-platform/infra/git-data-userdata-budget.sh --json --min-headroom 512` exits 0 on the real render; a padded render exits non-zero (budget suite).
- [ ] The module reads the keyward-host sha from the pin file by `regex()` and the liveness pins by `filesha256()`; no hand-copied hash exists (static test).
- [ ] `git-data-luks-reopen.test.sh` runtime arm covers exit codes 0, 2, 10-19, 124, 137 and a missing binary, each with exactly one emission (Guard 4); the static arm pins `--deadline 60s`, `timeout -k 5 130`, `TimeoutStartSec=430` with the A2 arithmetic, the D-1 emit points (`luks_reopen_fallback` at the decision point with its rc checked after `identity-mount`, `luks_reopen_ok` after `identity-mount`; a restart takes the `mounted`/`noop` branch with no duplicate row), and the `late_open`/`already_open`/`preopened` tags (C4).
- [ ] `keyward-enroll.test.sh` covers the enrolled (`</dev/null`) and unenrolled paths, EPIPE tolerance, field tags and the `kw_warn` threshold; the per-boot unit runs only the reprint and exits 0 silently without `enrolled.json` (no key read; C3), the birth path runs only with `--birth`, `server_id` tags; the unit has `Type=exec`, `RuntimeMaxSec=1700`, `After=git-data-luks-reopen.service`, no `TimeoutStartSec`/`LimitMEMLOCK`/`MemoryMax`/`User=`.
- [ ] The key-form census (Guard 5) passes; `git-data-luks-reopen-failure.service` still reads `GIT_DATA_LUKS_KEY` (T8).
- [ ] `scripts/lib/git-data-keyward-preconditions.sh` rows (Guard 3) pass, including the census that every job whose `-target`/`-replace` set names `hcloud_server.git_data` (or that applies the root untargeted) calls it after the plan and destroy-guard steps and immediately before the anchor/apply step, or is listed in the commented exemption set (the rehearsal).
- [ ] `scripts/lib/keyward-enroll-readback.sh` rows pass (server-id and time filter; exact `ack-recovery` line; exit 0 on timeout).
- [ ] `hcloud_primary_ip.git_data_v4` exists with delete protection, `prevent_destroy`, `ignore_changes = [assignee_id]`, no server reference; per-merge `-target` added; plan-shape test (Guard 7) and `terraform-target-parity.test.ts` pass.
- [ ] `hcloud_primary_ip` in `non_store_types`; the two new connection rows pass `python3 scripts/lint-encryption-posture.py`.
- [ ] Sentry: rules `git-data-keyward`, `git-data-keyward-hygiene` and `git-data-keyward-unpaired`, `keyward_host_dl` and `liveness_fetch` in git-data-boot-fatal, `alert-reference.json` rows, op-contract test rows, cron monitor plus parity test.
- [ ] `scheduled-keyward-host-watch.yml` carries the gate-override marker, LIST-endpoint dedupe and a heartbeat step with `continue-on-error: true`; its test passes.
- [ ] `git-data-rung2-rehearsal.yml` refuses without a green scheduled watcher run within 48 h and requires `keyward_enroll_ok` plus a keyward reboot in its evidence; Guard 6 passes.
- [ ] `git-data-host-reboot.yml` and its test pass.
- [ ] #13942 items 1-4 and CQA-V2 fixed; `enroll.go` test rows pass. CQA-V1 cannot be fixed here: its target row (#13672 in `content-strategy.md`) was removed on main by #13979, so ship records CQA-V1 as void against #13942 when it closes that issue.
- [ ] ADR-341 amendment, C4 edges (regenerated; freshness and count-parity green), README, runbooks (incl. the breach-triage routing and the T5 deadlock exits) and expenses row updated; `article-30-register.md` PA-36 amendment (effective at O5) and the `compliance-posture.md` Keyward DPA line added (gdpr-gate).
- [ ] `workflow-file-size.test.ts` green for `apply-web-platform-infra.yml` (488,000 B ceiling); ADR-231 addendum records before/after `wc -c`; the comment above `APPLY_WEB_PLATFORM_INFRA_CEILING_BYTES` updated (counter re-armed at 485,000 after slice 3); slice 4 taken here only if the file reaches 485,000 (C10).
- [ ] `python3 scripts/lint-infra-no-human-steps.py --changed` clean; ratchet lane green locally; CI's required `test` check green on the pushed head.
- [ ] PR body: `Closes #13762`, `Closes #13890`, `Closes #13942` (operator's stated scope; CTO and sharp-edges dissent in decision-challenges T12a), a link to the `action-required` tracking issue that holds the Operator Handover (the table lives in that issue and in `git-data-luks-cutover-5274.md`, not in the PR body), and `## Changelog`; `.claude/hooks/ship-operator-step-gate.sh` passes on the draft body.

### Post-merge (operator; tracked in the issue the ship phase files)

- [ ] Per-merge apply created `hcloud_primary_ip.git_data_v4` and left `hcloud_server.git_data` untouched (apply log).
- [ ] `keyward-host-<id>` and the three `git-data-asset-<id>-g<N>` prereleases exist with assets matching the pins.
- [ ] One green scheduled `scheduled-keyward-host-watch.yml` run before O3.
- [ ] O3 rehearsal passed with `keyward_enroll_ok` and `unlock_path=keyward`; O4 evidence PR merged (ledger `pqc_evidence` measured).
- [ ] O5 replace passed T4/T5 and printed the readback; O6 reboot shows `luks_reopen_ok unlock_path=keyward`; O7 `ack-recovery` exits 0.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering

**Status:** reviewed
**Assessment:** CTO ruled T1-T12 (decision-challenges.md). Key risks carried into Dependencies & Risks: state-lock ordering, single-use windows, primary-IP gate interaction, stale readback values, SIGPIPE in the wrapper, keyslot accumulation, Doppler wrapping the reopen script, workflow size, window expiry during approval, rehearsal paging, rung-2 bound set.

### Legal (sweep)

**Status:** reviewed (sweep, no CLO spawn)
**Assessment:** `knowledge-base/legal/` mentions keyward only in `article-30-register.md` and `compliance-posture.md` as the separate Cloudflare account; B-2 adds no processor (GitHub, Cloudflare and Hetzner are already recipients), no new data category, and no public claim (`public-security-claim-ledger.md` has no keyward row). The ADR-341 amendment flips no legal record. `gdpr-gate` (Phase 2.7, triggered by the `single-user incident` threshold) runs in deepen-plan.

**gdpr-gate (deepen-plan, 2026-12-14):** no Critical; the five mandatory checks have no hits (no schema, no new personal-data category; host IPv4, host key fingerprint and key material are not personal data; new Better Stack/Sentry fields fit PA-36 (d) "boot stage, mount facts and host identity only"). One Important gap, applied: the Art. 30 register does not record keyward for activity 36. B-2 therefore edits `knowledge-base/legal/article-30-register.md` with a dated amendment effective at O5 (first prd keyward unlock), not at merge:
- PA-36 (g)(1): a second release path (keyward, ADR-341) is added; the Doppler token stays on the host in phase 1, so the residual risk is unchanged; re-evaluate when slice C removes the Doppler path (the trigger the 2026-12-06 amendment names, "re-evaluated if #13620 lands").
- PA-36 (d): a "NOT a recipient" line in PA-7's form: Cloudflare's `Soleur Keyward` account holds wrapped volume-key material and receives the host IPv4 and host key fingerprint; it receives no repository content and no personal data of this activity.
- Cloudflare vendor row: state the key-custody role for activity 36 (not a recipient of its personal data).
Suggestions applied: `compliance-posture.md` gains one line that the `Soleur Keyward` account sits under the same Cloudflare Self-Serve DPA (marked unverified until checked); no `docs/legal/*` change in B-2 because the Data Protection Disclosure's host-held-passphrase qualification (sections 4.2 and 6.4) stays accurate while the Doppler fallback exists, and revisiting it is a slice-C acceptance criterion; the runbook routes `tls_cert`, a chain-probe certificate outside the embedded roots, a recipient mismatch and `keyward_unpaired_replace` to breach triage in `knowledge-base/legal/breach-register.md` via `soleur:incident`, with the 72-hour clock starting at the Sentry first-seen time. This is heuristic, not legal review; the CLO and legal-compliance-auditor review it at ship.

### Product/UX Gate

**Tier:** none (no UI surface in Files to Create or Edit; the user-visible effect is downtime, covered under User-Brand Impact)
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

CPO sign-off 2026-12-14: approved with conditions C1-C4 (carried; C1 table updated for the 60 s deadline) and N1-N4 (override for a keyward outage, merge apply never replaces the server, non-blocking birth fetches with an absence backstop, window sized to the worst case). Tester notice: Variant 0 before O5 (bundling O6 inside the same maintenance slot); rehearsal, merge and IP creation need none. Pick-list M3 for replace windows.

## Test Scenarios

1. Reopen with keyward success → one `luks_reopen_ok unlock_path=keyward` row, volume mounted, Doppler `luksOpen` not called.
2. Reopen with each exit 2, 10-18, 124 (timeout wrapper), 137 (signal), missing binary → Doppler opens, one `luks_reopen_fallback` row with the right class, message names the class.
3. Exit 16 `timeout` with the stub leaving the mapper active → open-mapper branch, no second open, identity checks run.
4. Exit 19 → one `luks_reopen_ok unlock_path=doppler reason=local_not_enrolled` info row.
5. Enroll wrapper with `enrolled.json` present → binary called with `</dev/null`, no Doppler read, `keyward_enroll_ok` row with all fields.
6. Enroll wrapper `--birth`, binary exits before reading stdin → wrapper reports the binary's result, not a pipe failure.
7. Preconditions: window closed, 503, timeout, primary-IP read fails (`pin_unreadable`), missing asset, B-3 file absent, rule disabled, `/health` unreachable (`b3_unverifiable`), override with and without reason, override with B-3 absent still refuses, override past `b3_rule_unreadable` sends the audit first (D-2), an override run reads the window once (D-7), `plan_only` runs the static checks once and exits 0.
8. Readback: rows from an old server id or before apply start are ignored; a fresh row prints the exact `ack-recovery` command; no row → exit 0 with the re-run line.
9. Publish: new tag publishes; existing matching tag exits 0; existing mismatching tag fails; stale draft deleted first.
10. Watcher: an existing open issue with the same title → no new issue; a different finding → one new issue; chain-probe failure → error check-in.
11. Budget: `--min-headroom 512` passes on the real render, fails on a render padded past the floor.
12. Rung-2: liveness edit re-holds; rehearsal dispatch refuses without a green scheduled watcher run within 48 h; evidence without `keyward_enroll_ok` fails.
13. `enroll.go`: phase `enrolled` with empty `age_r` or a mismatched `age_r` refuses and keeps the file.
14. Per-boot enroll unit without `enrolled.json` exits 0 silently with no Doppler or key read; with it, runs the reprint with `</dev/null`.
15. Reopen tags: `late_open`, `already_open`, and `preopened` on the `mounted` branch.
16. Reopen (D-1): `luks_reopen_fallback` is sent at the decision point, `luks_reopen_ok` only after `identity-mount`; a restart after a post-decision mount failure produces no second keyward or fallback row (at most one `unlock_path=preopened` info row).
17. Reboot workflow: refuses while the birth is under 4,850 s old with no enroll row (D-5; a conservative bound that assumes the reopen arm runs within the 610 s birth poll) (prints retry-after); green only on a positive row count after the Hetzner action's finished time; `readback` mode reboots nothing.
18. Primary IP (Guard 7, GD7-1/GD7-2): the IP is a per-merge target and the server is not; the parity describe block reds on a per-merge `hcloud_server.git_data` target or an IP that references the server.

## Dependencies & Risks

- **B-3 (PR #13975)** must merge and deploy before O5; T5 enforces it. Its Sentry rule name `git-data-unavailable` and file `apps/web-platform/server/git-data-availability.ts` are the keys; if B-3 renames either before merge, update T5's keys.
- **Operator O1** blocks Phase 8 and the merge (the D-6 test fails until O1 and the pin land).
- **State lock ordering** (enroll holds the flock up to 1,500 s): enroll runs `After=` the reopen unit; a test pins it.
- **Single-use windows / unacked recovery:** the rehearsal's replace arm and any second prd replace before ack need `--discard-unacked-recovery` (printed by the workflow).
- **Primary IP vs the replace gate:** `ignore_changes = [assignee_id]` plus a gate fixture row; verify against a real plan in the work phase.
- **Doppler wraps the reopen script:** a Doppler outage still fails the reopen in phase 1; slice C restructures it.
- **Workflow size:** all new logic in sourced libs; `workflow-file-size.test.ts` gates it.
- **Window expiry:** in `git_data_host_replace` (no reviewer) the poll starts at dispatch; in `git_data_host_create` (reviewer-gated) it starts after approval, right before apply.
- **Unverified (Context7 quota):** `hcloud_primary_ip` argument set and `public_net` replace semantics on provider `~> 1.49`; verified with `terraform validate` and a plan in the work phase.
- **Unverified by the CTO:** the boot-poll shape (20 × 30 s), argon2id ~2 s per slot on cpx22. The rehearsal's `unlock_ms` is the stand-in: the wall time of the whole `keyward-host unlock` run (lock, one release round trip, `cryptsetup open` over the slots it tries) on a cpx22 like prd, so an upper bound rather than a per-slot figure; argon2id memory (OOM risk) is not measured.
- **Expenses:** EUR ~0.50/month from the merge apply until the replace releases the auto-assigned IP; the row is already approved (`approved-not-billing`).

### What the merge does to production (every workflow whose push paths match B-2's files)

| Workflow | Matched files | On merge |
|---|---|---|
| `apply-web-platform-infra.yml` | `apps/web-platform/infra/**` | per-merge apply creates `hcloud_primary_ip.git_data_v4` (Guard 7: nothing on `hcloud_server.git_data`) |
| `apply-sentry-infra.yml` | `apps/web-platform/infra/sentry/**` | creates rules `git-data-keyward`, `git-data-keyward-hygiene`, `git-data-keyward-unpaired`, the fatal-list edit and the watcher cron monitor in production |
| `web-platform-release.yml` | `apps/web-platform/**` (infra and test edits) | a web release and deploy (no app code change) |
| `keyward-host.yml` | `apps/keyward/host/**` | publishes the `keyward-host-<id>` prerelease |
| `version-bump-and-release.yml` | `plugins/soleur/test/**` (and other plugin paths) | cuts a plugin release on merge, as for any plugin-test edit |
| `publish-git-data-assets.yml` | its own path, liveness files, module | publishes three `git-data-asset-<id>-g<N>` prereleases |
| `infra-validation.yml`, `scheduled-terraform-drift.yml`, `workspaces-luks-verify` references | validation and drift only | no mutation; drift shows the pending git-data server diff until O5 |

The PR body's first line states this: merge creates the IP, applies the Sentry rules and monitor, runs a web release, and publishes four prereleases; the git-data server is untouched.

## Rollback

Recipes to be run once in a scratch worktree (`git revert --no-commit <merge>`) through the gates they must pass, in the work phase, and copied into `git-data-luks-cutover-5274.md`:

- **Before O5 (no host runs the new template):** revert the code; the per-merge apply would then plan a destroy of `hcloud_primary_ip.git_data_v4`, which `prevent_destroy` and `delete_protection` refuse. The revert therefore keeps the resource and drops it from state with a `removed { from = hcloud_primary_ip.git_data_v4; lifecycle { destroy = false } }` block (released later, deliberately), or keeps the resource unattached. Published prereleases stay (immutable, harmless).
- **After O5 (host runs keyward):** a revert changes the template hash, so the rung-2 gate re-holds and blocks the replace that would return to Doppler-only. Rolling back is therefore a forward fix: Doppler already opens the volume on every keyward failure (phase 1), so the fast lever is to leave the host as is and fix forward; a full return to the old template needs a rehearsal of the reverted template plus its evidence PR, then a replace. The add-only keyslot from enrollment stays in the header (no revert removes it; slice C `retire` does).
- **Untargeted local applies:** no workflow can gate one, so the runbook records that this root is CI-only infrastructure and an untargeted local apply is out of bounds.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.
- Never write the recipient value anywhere an agent produced; the agent reads only `recipient_sha256` from CI output.
- `sha256sum -c` in cloud-init must be fail-closed explicitly, not errexit-dependent (2026-07-06 learning).
- A comment in `cloud-init-git-data.yml` is a live, ForceNew input: every comment edit there re-holds the rung-2 gate.
- The readback must never print values from a `keyward_escrow` line or from another server id.
- `gh release` against an existing published tag cannot upload: compare, never re-upload.
- The watcher's dedupe uses `gh issue list` (LIST endpoint) with an exact title match, never `--search`.

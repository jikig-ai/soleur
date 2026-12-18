---
title: "infra: no Doppler fallback file on host root disks: --no-fallback (and --only-secrets) on every doppler run in git-data, inngest and registry cloud-init"
date: 2026-12-17
slug: fix-doppler-no-fallback-host-cloud-init
branch: feat-one-shot-13634-doppler-no-fallback
issue: 13634
closes: 13634
type: fix
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# fix: no Doppler fallback file on host root disks (git-data, inngest, registry cloud-init)

## Enhancement Summary

**Deepened on:** 2026-12-18 (after plan review). **Gates:** 4.6 User-Brand pass; 4.7 Observability —
the suite-shaped discoverability command was replaced by a single `grep` (verified to print `2` on a
patched copy); 4.8 PAT sweep — one false positive (a Better Stack Terraform variable name) reworded;
4.9 n/a; 4.10 Encryption Posture pass; 4.11 `lint-guard-contract.py` green, assembly structural (tracked
tree + one chokepoint); 4.12 Scope Check present, no unmapped row; 4.13 n/a (no new scheduled task);
4.55 Downtime & Cutover section added. **Research used:** verify-the-negative + post-edit self-audit pass
(7/7 negatives confirmed), live `gh` checks of every cited issue and label, DopplerHQ/cli source for
`secrets download`, budget measurements on a mirrored tree. The full all-agents fan-out was not
repeated: a five-reviewer plan-review panel, a sharp-edges pass and three CTO rulings ran on this
plan in the same session.

### Key Improvements

1. git-data bound narrowed to `GIT_DATA_LUKS_KEY` (CTO G1): removes a log-token-rename failure path and
   lifts the budget margin from 12 B to ≈36 B.
2. Guard 1 matcher hardened against eight measured bypasses (global flags, `--command`, two calls per
   line, cross-line variables, comment-then-backslash, `=false`, unclassified file types,
   `secrets download`); ack integrity follows the sibling suite (CTO G2).
3. Missed test pin (`cloud-init-inngest-provision-unit.test.sh` `ISO_OPEN`) and a missed fallback writer
   (the inngest redactor's `doppler secrets download`) added.

### New Considerations Discovered

- `/etc/default/inngest-luks` holds `INNGEST_REDIS_LUKS_KEY` in plaintext by design; disclosed (#8620).
- A `break-glass-apply.sh` full apply after this merge would plan an inngest replace, and
  `apply_target=inngest-host` refuses until the inngest replace runs; both recorded on follow-up 2.
- gzip is non-monotonic on the git-data render; only the budget script's measurement counts.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

The Doppler CLI's `run` subcommand writes an encrypted fallback copy of the whole config to disk
unless told not to, and that copy's passphrase is derivable from values already on the same disk.
Several first-boot and cron invocations in the three dedicated-host cloud-init templates omit the
flag that suppresses it. This plan adds that flag (and a bounded secret list where the needed set is
provably known) to each such invocation, adds a regression guard over the whole population, and
updates the encryption-posture ledger rows that currently disclose the gap.

## Research Insights

### Premise Validation (Phase 0.6)

- #13634 is OPEN; no merged PR closes it. The only PR naming it is this branch's own draft (#14358).
  `collision-precheck.sh 13634` exit 10 listed #14358 (self) and three `test-all.sh` processes owned by
  other worktrees (unrelated suites). No colliding work.
- Related issues, all OPEN: #13620 (network-bound unlock), #14171 (keyward B-2 operator acts O3-O7),
  #14249 (O1 Worker deploy + rehearsal drill), #7775 (four web-host `doppler run` root units inject
  their whole config), #6167 (Doppler branch-config non-isolation), #8620 (host root disks plaintext),
  #12386 (registry host-kernel emitter, the precedent for keeping registry user_data out of a PR).
- The issue's per-host counts ("git-data 12 / 1 fixed, inngest 16 / 0, registry 34 / 3") were a
  comment-inclusive grep. Measured executable call sites in the three templates: **git-data 2 unfixed**
  (`cloud-init-git-data.yml` LUKS heredoc `<<'LUKSEOF'` and the `git-data-bootstrap.sh` runcmd);
  **inngest 3 unfixed** (boot isolation self-check `<<'CHKEOF'`, the `inngest-config-refresh` unit
  ExecStart, the LUKS heredoc `<<'LUKSEOF'`); **registry 8 unfixed** (cron `zot-disk-heartbeat.sh`,
  `<<'REGOPENEOF'`, cron `soleur-private-nic-guard.sh`, `<<'REGLUKSEOF'`, `<<'ZOTEOF'`, the two boot
  runcmd kicks of the heartbeat and NIC guard, `<<'ZLSBOOTEOF'`) and **3 already fixed** (zot-log-shipper
  cron, escrow cron, escrow `nohup` boot kick). Two more registry matches are `echo` log strings, not
  calls. Every git-data `file()`-bound payload (`git-data-gc.service`, `git-data-gc-failure.service`,
  `git-data-luks-reopen.service`, `git-data-luks-reopen-failure.service`, `keyward-enroll.sh`,
  `git-data-liveness.sh`) already carries `--no-fallback` — that is the issue's "1 already fixed" class.
- The `"$D" run` spelling (#7775's units) does not occur in any of the three templates. It occurs in
  web-host units (`cron-egress-*.service`, `container-restart-monitor.service`, the vector unit in
  `soleur-host-bootstrap.sh`).
- Rung-2 gate today: `bash scripts/git-data-rung2-gate-verdict.sh` prints
  `git_data_rung2_rehearsal_gate: HOLD — the git-data birth route is INTERLOCKED and will not apply.`
  (rc 1). O3 has not run (#14171 checklist), so a template change landing now costs no rehearsal redo.

### Mechanism Minimality (Phase 0.6b)

**Property List**

- P1. No `doppler run` on a git-data, inngest or registry host writes (or reads) a Doppler fallback file
  on that host's disk.
- P2. Where a call's secret read set is provably known, the child process receives only those names.
- P3. A future `doppler run` added to host-delivered infra without `--no-fallback` fails CI.
- P4. The encryption-posture ledger rows that disclose the fallback vector describe the post-change truth
  (render fixed, current host not yet replaced).
- P5. No production host replace happens as a side effect of merging this change.

**Cut List**

- "Rotate GIT_DATA_LUKS_KEY / registry / inngest LUKS keys" (named in the issue's Effect paragraph) →
  P1 does not need it; the residual (a pre-existing image or snapshot holding an old fallback file) is
  the owner-accepted residual already recorded in `hcloud_volume.git_data_luks` `does_not_defend`
  (#8620 comment 7455216936). Not re-litigated here; carried forward in the ledger text.
- "`doppler run clean --all` on the running hosts" → needs host access; every host here is
  cloud-init-only with no SSH edit path (ADR-096 for registry; `hr-no-ssh-fallback-in-runbooks`). The
  replace that delivers P1 deletes the old root disk, which covers the same property.
- A new standalone scanner duplicating `doppler_run_offset()` → the brief requires reusing the
  `doppler-injection-bound.test.sh` matcher/ack pattern; see the CTO ruling on guard home below.

### Call-site evidence (repo research, line numbers measured 2026-12-17)

| Site | Names the child provably reads | Nested doppler / needs every name | Byte-exact test pins an edit breaks |
|---|---|---|---|
| git-data LUKS heredoc (`cloud-init-git-data.yml`, `<<'LUKSEOF'`) | `GIT_DATA_LUKS_KEY` (required); `git-data-emit` also reads `BETTERSTACK_LOGS_TOKEN` but falls back to the baked 0600 `/etc/default/git-data-betterstack` copy when env lacks it ("ENV WINS" block, `BS_TOKEN_SOURCE=baked`), so that name is optional | no | `git-data-luks.test.sh` A20 census anchors the prefix `doppler run --project soleur --config \${doppler_config_name}` followed by a space — new flags must follow that prefix |
| git-data bootstrap runcmd (`-- /usr/bin/env -u … git-data-bootstrap.sh`) | same: `GIT_DATA_LUKS_KEY` required, `BETTERSTACK_LOGS_TOKEN` optional (only `git-data-emit` children read it; `git-data-bootstrap.sh` never does) | no | same A20 anchor; `git-data-store-device-census.test.sh` (tolerant) |
| inngest self-check (`<<'CHKEOF'`) | none by name; lists ALL names with nested `doppler secrets --only-names` | **yes** (whole-config listing is the control) | **`cloud-init-inngest-provision-unit.test.sh` `ISO_OPEN`** exact-line (`l.strip() == stripped`) plus its `rep_line(ISO_OPEN, …)` replacement row |
| inngest redactor (`inngest-redact.sh` in the template, `doppler secrets download --no-file --format json`) | the whole config by design (it redacts every value) | **yes** | none byte-exact (`git grep -F` of the line finds only the template) |
| inngest `inngest-config-refresh` ExecStart | `INNGEST_CONFIG_DIGEST` (already bounded, `--no-exit-on-missing-only-secrets`) | no | `inngest-config-refresh.test.sh` regexes (tolerant) |
| inngest LUKS heredoc (`<<'LUKSEOF'`) | `INNGEST_REDIS_LUKS_KEY`; `INNGEST_LUKS_ACTIVE_VOLUME_ID` (read with `:-` default, not Terraform-managed) | no | **`inngest-redis-luks.test.sh` whole-line `grep -cxF`** (RED on any edit); awk start patterns in `inngest-redis-luks.test.sh` and `inngest-redis-luks-loopback.test.sh` key on `} -- bash -s` |
| registry 8 sites | per site: `REGISTRY_LUKS_KEY`, `ZOT_PULL_TOKEN`, `ZOT_PUSH_TOKEN`, `BETTERSTACK_LOGS_TOKEN` (the heartbeat child receives `REGISTRY_LUKS_KEY` today without reading it) | `<<'ZOTEOF'` nests `doppler secrets --only-names` | `ghcr-blocked-alert.test.sh` whole-line pin on the heartbeat cron; `registry-boot-guard.test.sh` contiguous `--config prd -- /usr/local/bin/zot-disk-heartbeat.sh`; `htpasswd-stdin.test.sh` contiguous `--config prd -- bash -s <<.ZOTEOF.` |

Terraform-managed names: `GIT_DATA_LUKS_KEY` exists as `doppler_secret` in `prd_git_data`
(`git-data-luks.tf`) and in the rung-2 rehearsal config (`rung2-rehearsal/rehearsal.tf`), so a
fail-closed `--only-secrets GIT_DATA_LUKS_KEY` cannot strand a boot on a missing name.
`BETTERSTACK_LOGS_TOKEN` is applied by a separate apply target, not by the replace, and is optional to
the child, so it is deliberately NOT listed (CTO G1). `INNGEST_REDIS_LUKS_KEY` is `doppler_secret` in `inngest-redis-luks.tf`;
`INNGEST_LUKS_ACTIVE_VOLUME_ID` is not Terraform-managed.

### Doppler CLI facts (verified)

- Hosts pin `DOPPLER_VERSION="3.75.3"` in all three templates (sha256 per arch from
  `modules/git-data-userdata/main.tf`, `inngest-host.tf`, `zot-registry.tf`). `--no-fallback`,
  `--only-secrets` and `--no-exit-on-missing-only-secrets` are already used on that pin in tree
  (`git-data-luks-reopen.service`, registry escrow cron, `inngest-cutover-flip.test.sh` records the
  3.75.3 floor). Local `doppler run --help` (v3.77.1) reads:
  `--no-fallback  disable reading and writing the fallback file (implies --no-cache)`;
  `--only-secrets strings  only include the specified secrets`;
  `--no-exit-on-missing-only-secrets  do not exit on missing secrets via --only-secrets`.
  <!-- verified: 2026-12-17 source: doppler run --help (CLI v3.77.1) -->
- `--no-fallback` disables READING as well as writing, so a Doppler API unavailability at call time fails the
  call instead of serving cached secrets.
- None of the bounded children reads `DOPPLER_PROJECT`, `DOPPLER_CONFIG` or `DOPPLER_ENVIRONMENT`
  (grep of the git-data LUKS heredoc, `git-data-bootstrap.sh`, the `git-data-emit` block and the inngest
  LUKS heredoc returned nothing), so `--only-secrets` filtering those out cannot change behaviour.
- `doppler secrets get` writes no fallback. `doppler secrets download` DOES: its `--no-file` only
  redirects the response to stdout, while the fallback is controlled separately (`enableFallback :=
  !utils.GetBoolFlag(cmd, "no-fallback")` is passed to `FetchSecrets` before the `!saveFile` print;
  DopplerHQ/cli `pkg/cmd/secrets.go`, read 2026-12-18). One executable `secrets download` sits in the
  inngest template (the `inngest-redact.sh` redactor), so it is fixed here and the guard covers
  `secrets download` as well as `run`. Two more sit on the web host (`ci-deploy.sh`,
  `soleur-doppler-fetch.sh`) and are acked under #7775. Both use `--format docker`, which writes no
  fallback at 3.75.3 (`pkg/cmd/secrets.go:540-542`); their ack reason says so and the flag is added
  only for uniformity (Ruled by CTO agent, 2026-12-18).
  <!-- verified: 2026-12-18 source: github.com/DopplerHQ/cli pkg/cmd/secrets.go downloadSecrets -->
- No live behaviour probe (control arm writes `fallback/*`, treatment arm writes nothing) is run at
  plan or work time: the brief forbids running doppler against real configs. The flag semantics rest on
  the CLI help text and source above; the first live proof is O3 booting this render.

### Byte budgets (measured with the repo's own render scripts on a scratch copy)

| Host | Headroom today | CI floor | `--no-fallback` only | With proposed `--only-secrets` |
|---|---|---|---|---|
| git-data (`git-data-userdata-budget.sh`) | 532 B | 512 (`infra-validation.yml` `--min-headroom 512`, plus 3 suites) | 524-528 B | **chosen, `--only-secrets GIT_DATA_LUKS_KEY --no-fallback`: +16 B vs baseline on the mirror (520 → 536), so ≈ 548 B on the tree (36 B margin)**; rejected G1 option `GIT_DATA_LUKS_KEY,BETTERSTACK_LOGS_TOKEN` comma form: 524 B; two flags: 520 B; comma + `--no-exit-on-missing-only-secrets`: **492 B — fails the floor**. gzip is non-monotonic here (a longer line measured MORE headroom), so re-measure on the real tree |
| inngest (`inngest-userdata-budget.sh`) | 488 B | 384 | 464 B | LUKS heredoc comma list + `--no-exit-on-missing-only-secrets`: 460 B |
| registry (`registry-userdata-budget.sh`) | 11,184 B | — | unchanged | ample |

### Delivery model per host (verified against workflows)

What the merge itself triggers (every workflow whose push `paths` match the planned files):

| Workflow | Fires? | Effect |
|---|---|---|
| `apply-web-platform-infra.yml` (push, `apps/web-platform/infra/**`) | yes | targeted apply; its targets' dependency closure reaches `hcloud_server.web` / `bastion` but never `hcloud_server.git_data`, `hcloud_server.inngest` or their user_data locals (architecture review traced it; `hcloud_firewall_attachment.inngest` is targeted but does not exist, so it pulls nothing in) |
| `mint-inngest-bootstrap-tag.yml` (`apps/web-platform/infra/inngest*`) | yes (the two `inngest-redis-luks*.test.sh` edits match) | inert: it compares only the files the image build copies, the pins and the recipe |
| `web-platform-release.yml` (`apps/web-platform/**`) | yes | ordinary web release + deploy of the web container; no host replace |
| `registry-host-replace-dispatch.yml`, `zot-image-mirror.yml` | no | no edited file is a registry render input |

Non-merge routes that WOULD deliver the new renders, listed so none is mistaken for inert:
`git-data-host-replace` and `git-data-host-rotate` (same job, both behind the rung-2 interlock);
`inngest-host-replace`; `inngest-provision-rehearsal.yml` (boots the inngest template in a rehearsal
project, not production); and `apps/web-platform/infra/scripts/break-glass-apply.sh`, a full apply that
gates git-data but only prints "also verify inngest" — after this merge a break-glass full apply would
plan an inngest server replace. Until the inngest replace runs, `apply_target=inngest-host` also hits
its `server_touched` refusal (its targets pull in `hcloud_server.inngest`, whose user_data now differs).

- **git-data:** `hcloud_server.git_data` has no `ignore_changes=[user_data]`; no merge-time apply targets
  it. It reaches the host only via `git-data-host-replace` (O5 on #14171), gated by the rung-2 evidence
  hash over the render.
- **inngest:** no `ignore_changes=[user_data]`; the merge push apply's target closure does not reach
  `hcloud_server.inngest` (table above); the `inngest-host` path refuses when the server would be replaced
  (`apply-web-platform-infra.yml` "server_touched" refusal). Delivery only via operator-dispatched
  `apply_target=inngest-host-replace` (environment `infra-privileged`, confirm `REPLACE-INNGEST-HOST`,
  id-pin `expected_inngest_server_id`). `rule-audit.yml` already describes inngest pin merges as
  "host-inert; the live flip is the operator-gated `apply_target=inngest-host-replace` window".
- **registry:** `.github/workflows/registry-host-replace-dispatch.yml` fires on any push to main touching
  `cloud-init-registry.yml`, re-renders at watermark and head, and on a byte change dispatches
  `apply_target=registry-host-replace` with no reviewer and no confirm (ADR-190: "the merge IS the intent
  to deliver"). `scheduled-zot-restart-loop.yml` can also dispatch that replace as remediation. **Editing
  the registry template in this PR would therefore replace the production registry host unattended.**

### Existing guard to reuse

`apps/web-platform/infra/doppler-injection-bound.test.sh` (Guard 2, #7761): python3-in-bash, 68
assertions, recorded 26 s (`suite-durations.tsv`), 71 s measured locally under load; auto-registered by
the `run-registered-suites.sh` glob (ADR-252) with rows in `suite-durations.tsv` and
`suite-shard-legs.tsv`. Population is UNITS only (.service files, `cat > <<EOF` heredocs, cloud-init
`content:` unit blocks); decision 3 structurally excludes runcmd and cron lines (must-PASS row H4), so
none of the 13 unfixed sites is in it today. Reusable parts: `doppler_run_offset()` (literal and
resolved-variable spellings), `SEP_RE`, the anchored `ONLY_SECRETS_RE`, the `ACK_REASONS` dict with a
pinned cardinality plus identity pin (`_pin_seen` / `_pin_fp`), the instrument self-test, and the
`expect_red` / `expect_green` sandbox harness.

### Institutional learnings applied

- `learnings/test-failures/2026-10-06-which-files-feed-user-data-with-no-ignore-changes-decides-whether-a-mechanical-edit-is-a-host-replace.md` — any edit to the three templates is a host replace at the next full apply of that host.
- `learnings/2026-11-08-a-merge-that-edits-registry-cloud-init-auto-replaces-the-registry-host-and-the-plan-checked-only-the-apply-workflow.md` — check every workflow whose `on.push.paths` matches the changed files, not only the apply workflow; the precedent kept registry out and keyed an exemption ratchet to #12386.
- `learnings/2026-12-14-parallel-fix-groups-share-one-byte-budget-and-sibling-prs-share-one-counter.md` and `learnings/best-practices/2026-07-07-cloud-init-user-data-cap-is-measured-on-the-gzipped-render.md` — measure the stored base64gzip render, re-measure after every rebase (siblings consume the same 512 B floor).
- `learnings/2026-07-29-every-guard-i-fixed-this-session-was-narrower-than-the-claim-it-carried.md` — the rung-2 evidence is a hash-of-hashes over the template and every `file()` payload; any git-data render edit invalidates prior evidence.
- `learnings/bug-fixes/2026-05-20-inngest-heartbeat-doppler-env-injection.md`, `learnings/2026-12-08-a-wiring-test-that-reads-text-is-beaten-by-every-spelling-the-parser-accepts.md`, `learnings/2026-11-11-a-census-keyed-on-the-client-name-missed-every-call-split-across-lines.md` — the guard must match `"$D" run` / `${DOPPLER_BIN} run` and backslash-continued calls, and must be demonstrated red per spelling.
- `learnings/security-issues/2026-12-12-jq-floor-float-serialization-doppler-only-secrets-and-heredoc-scanners.md` — `--only-secrets` exits 1 on a listed-but-absent name unless `--no-exit-on-missing-only-secrets`.
- `learnings/integration-issues/2026-04-03-doppler-not-installed-env-fallback-outage.md` — repo stance: no silent secret fallback; fail loud.
- `learnings/2026-12-04-a-precondition-that-lives-in-a-comment-does-not-gate-a-dispatch.md` — a ledger edit can trip unrelated ratchets (`web-hosts-generic.test.sh`); run it and `lint-encryption-posture.py` locally.

### Conventions

- `hr-prod-host-config-change-immutable-redeploy`, `hr-no-ssh-fallback-in-runbooks`,
  `hr-menu-option-ack-not-prod-write-auth`: host config changes land via replace; no SSH; an agent never
  dispatches a production replace.
- `cq-cite-content-anchor-not-line-number`: the plan cites heredoc tags and unit names, not line numbers,
  as implementation anchors (the table's line numbers are measurement-time only).
- Infra suites are copied, never sourced (ADR-177 §A3).

### Community / stack

- Functional-discovery: no community artifact covers `--no-fallback` hardening or a cloud-init
  `doppler run` lint (closest: a general Doppler usage skill). Nothing installed.

## Research Reconciliation — Spec vs. Codebase

| Claim (issue / brief) | Reality (measured 2026-12-17) | Plan response |
|---|---|---|
| git-data "12 calls, 1 already fixed" | 2 executable calls unfixed in the template; every `file()`-bound payload already fixed; the rest are comments | Fix the 2 calls; the guard proves the payloads stay fixed |
| inngest "16 calls, 0 fixed" | 3 executable calls in the template; 6 more in image-staged files (`inngest-bootstrap.sh` 4, `inngest-redis.service`, `inngest-cutover-flip.service`) that only change with an image rebuild + digest pin bump | Fix the 3 template calls; ack the image-staged 6 to a follow-up |
| registry "34 calls, 3 fixed" | 11 executable calls (8 unfixed, 3 fixed) + 2 `echo` strings | Registry template not edited here (CTO F1): merging it auto-replaces the production host |
| "registry: about seven calls, including cron entries that rewrite the file every 5 minutes" | Two `*/5` crons (heartbeat, NIC guard) lack the flag; the zot-log-shipper `*/5` cron already has it | Carried by the registry follow-up issue |
| "inngest: two `doppler run` calls" | three (the config-refresh unit ExecStart is the third) | Fix all three |
| Brief: reuse or extend `doppler-injection-bound.test.sh` | Its population is units only and decision 3 excludes runcmd by design (must-PASS row H4) — the opposite of the population this guard needs | New sibling suite that COPIES the matcher (ADR-177 §A3), plus a pointer comment at decision 3 (CTO F3) |
| `--only-secrets` "wherever the set is known" | git-data: one required name (`GIT_DATA_LUKS_KEY`) and one optional (`BETTERSTACK_LOGS_TOKEN`, baked fallback); inngest LUKS set known with one optional name | Bound git-data (both calls) to `GIT_DATA_LUKS_KEY` only (CTO G1) and the inngest LUKS heredoc; leave the self-check and the redactor unbounded (they need every name by design) |
| Issue scope "no Doppler fallback file on host root disks" (title) vs brief "every `doppler run`" | the inngest template's redactor uses `doppler secrets download`, which also writes the fallback file | `--no-fallback` added there too; the guard covers `secrets download` |

## Problem Statement

`doppler run` writes `fallback` under `DOPPLER_CONFIG_DIR` (here `/tmp/.doppler`) after every successful
fetch unless `--no-fallback` is passed. The file holds every secret in the config, encrypted under a
passphrase derived from token, project and config, all present on the same root disk
(`/etc/default/git-data-doppler`, `/etc/default/inngest-doppler`, `/etc/default/registry-doppler`). A
root-disk image or snapshot therefore yields the secrets offline, and revoking the token does not lock
them. On git-data that includes `GIT_DATA_LUKS_KEY`, the passphrase for the volume that stores every
connected user's repositories; on inngest `INNGEST_REDIS_LUKS_KEY`; on registry `REGISTRY_LUKS_KEY`.
Nobody has measured whether the running hosts hold such a file.

## Proposed Solution

1. **git-data template** (`cloud-init-git-data.yml`): on the LUKS heredoc call (`<<'LUKSEOF'`) and the
   bootstrap runcmd call (`-- /usr/bin/env -u … git-data-bootstrap.sh`), insert
   `--only-secrets GIT_DATA_LUKS_KEY --no-fallback` immediately after
   `--config ${doppler_config_name}` (keeps the `git-data-luks.test.sh` A20 anchor prefix intact).
   Only the LUKS key is listed (CTO G1, revising F4): `BETTERSTACK_LOGS_TOKEN` is optional to the child
   (`git-data-emit` falls back to the baked 0600 copy, which the same replace writes from
   the Better Stack logs-token Terraform variable in `git-data.tf`), so listing it fail-closed would let a renamed or missing
   log token abort the LUKS open and make every user's repositories unreachable. Known cost, recorded:
   after a Better Stack token rotation the emitter keeps using the baked copy until the next replace,
   and because that token is what ships logs, `BS_TOKEN_SOURCE=baked` may not reach Better Stack to
   flag it.
2. **inngest template** (`cloud-init-inngest.yml`):
   - boot isolation self-check (`<<'CHKEOF'`): `--no-fallback` only (it must list every name).
   - `inngest-redact.sh` redactor: `doppler secrets download --no-file --no-fallback --format json …`
     (it must read every value to redact it).
   - `inngest-config-refresh` unit ExecStart: append `--no-fallback` to the existing bounded flags.
   - LUKS heredoc (`<<'LUKSEOF'`):
     `--only-secrets INNGEST_REDIS_LUKS_KEY,INNGEST_LUKS_ACTIVE_VOLUME_ID --no-exit-on-missing-only-secrets --no-fallback`.
     The optional pointer name is read with a `:-` default; a missing LUKS key stays fatal through the
     heredoc's own `[ -n "$${INNGEST_REDIS_LUKS_KEY:-}" ] || { … exit 1; }` check (CTO F5). A one-line
     presence assertion for that check goes into `inngest-redis-luks.test.sh`, which owns the heredoc
     (if no existing assertion already covers it).
3. **Registry template: not edited** (CTO F1). The work phase files a follow-up issue listing the exact
   per-site flags (table in `## Follow-up Issues`), linked to #13634 and #8620, carrying an
   `Operator-authorizes:` hold because its merge IS the production registry replace. No draft PR.
4. **New guard suite** `apps/web-platform/infra/doppler-no-fallback.test.sh` (Guard Contract below):
   every host-delivered `doppler run` / `doppler secrets download` under `apps/web-platform/infra/`
   carries `--no-fallback` as a Doppler flag, or is acknowledged. Ack table for the deferred groups
   (registry follow-up, web-host units on #7775, image-staged inngest files follow-up) and for
   non-invocation text, keyed by stable site id. Plus a git-data-only exact-bound and read-set
   check on the two git-data calls.
5. **Test pins that the edits break**, updated in the same commit: `inngest-redis-luks.test.sh`
   (whole-line `grep -cxF` of the LUKS `doppler run` line; awk block-start patterns keyed on
   `} -- bash -s`), `inngest-redis-luks-loopback.test.sh` (same awk start pattern) and
   `cloud-init-inngest-provision-unit.test.sh` (`ISO_OPEN` exact line and the `rep_line(ISO_OPEN, …)`
   replacement: both gain `--no-fallback`, exact-line form kept). Re-anchor the awk starts on
   `-- bash -s <<'LUKSEOF'` so they stay independent of the flag set. Before finalizing, re-run
   `git grep -nE 'soleur-inngest --config (prd|\$\{inngest_doppler_config\})' -- '*.test.*'` and
   `git grep -nF 'doppler run --project soleur --config' -- '*.test.*'` to catch any other pin.
6. **Ledger** (`scripts/encryption-posture-ledger.json`): update `hcloud_volume.git_data_luks`
   (`does_not_defend`), `git_data.baked_credentials_on_host` (`evidence`, and the exception's
   `reevaluate_when`, which names "a PR closing … #13634 merges (that PR updates this row)"),
   `hcloud_volume.inngest_redis_luks` and `hcloud_volume.registry` (both currently say nothing about
   the fallback vector). Only `does_not_defend`, `evidence` and `reevaluate_when` text changes;
   `live_verification` keeps its existing ledger value on every row (`registry-luks-live-8386.sh` reads
   the registry one). Wording is merge-conditioned and states the exposure ends at each host's
   replace, not at merge (CPO condition 3, CLO). For inngest the end condition is the replace AND
   follow-up 2's delivery: the image-staged inngest units keep writing a fallback file on a replaced
   host until then (advisor finding); for registry it is the follow-up 1 merge.
7. **Art. 30 register** (`knowledge-base/legal/article-30-register.md`, row "(g) TOMs (Art. 32)"):
   insert the CLO-worded merge-conditioned Superseded marker verbatim (see `## Legal text`).
8. **One pointer comment** in `doppler-injection-bound.test.sh` decision 3 naming the sibling suite.
9. **Suite registration rows**: a measured row in `apps/web-platform/infra/suite-durations.tsv`, and
   `apps/web-platform/infra/suite-shard-legs.tsv` regenerated (never hand-edited) with
   `python3 scripts/regenerate-shard-manifest.py --group infra --incremental --write` (ADR-252 §4).
10. **Issue edits** (no production effect): sequencing comment on #14171 (CTO F7, CPO condition 1;
    content in `## Follow-up Issues` 5) and a checklist item added to #7775's body naming the 12 #7775
    ack keys its fix must remove from `doppler-no-fallback.test.sh` (a comment alone would let a PR
    close #7775 and leave acks citing a closed issue).

## Technical Considerations

### Alternatives considered

| Alternative | Verdict |
|---|---|
| Match `doppler run` only at command position (after `ExecStart=`, `exec`, `;`, `&&`, `$(`, …) so text lines need no ack | Rejected: real calls sit behind wrappers (`timeout 240`, `flock -n <lock>`, `nohup sh -c '…; exec`, `if d=$(…`) — a command-position grammar is a wrapper allow-list, the fail-OPEN class the sibling suite's `_CMD_PREFIX` history records. A loose matcher plus explicit text acks fails closed (CTO F2). |
| Preflight in the replace workflows asserting the listed names exist in prd before destroy | Rejected for this PR: the only fail-closed names are `GIT_DATA_LUKS_KEY` and `INNGEST_REDIS_LUKS_KEY`, both Terraform `doppler_secret` resources the LUKS volumes already depend on (the optional inngest name is covered by `--no-exit-on-missing-only-secrets`), and editing production replace workflows widens scope. O3 exercises the git-data render on a real boot. The registry follow-up, whose lists include non-Terraform-critical names, carries a names-only existence check instead. |
| Merge-base ack anchor (ACK-BASE: fail on any ack key absent at `git merge-base`) | Rejected (CTO G2): suites run as copied single files (ADR-177), so merge-base is unreliable in CI, and a key-set comparison traps re-keying an edited acked line. Sibling-style in-file cardinality + identity pins plus review are the anchor. |
| `--only-secrets GIT_DATA_LUKS_KEY,BETTERSTACK_LOGS_TOKEN` (fail-closed, earlier F4) | Rejected (CTO G1): the log token is optional to the child; listing it turns a log-token rename into a failed git-data unlock. |
| Per-template invocation floors, an inngest exact-bound pin and a Doppler version-floor pin in the new suite | Cut at plan review (simplicity): a dropped template trips the global floor and STALE-ACK; `inngest-redis-luks.test.sh` T1.16m already pins the inngest line byte for byte; `inngest-cutover-flip.test.sh` already pins the 3.75.3 floor. |
| Extend `doppler-injection-bound.test.sh` with a new stage | Rejected (CTO F3): its population excludes runcmd by design. |
| `--fallback-readonly` on cron/refresh calls | Rejected (CTO F6): still reads a whole-config copy from the root disk. |
| Edit the registry template here | Rejected (CTO F1): merge auto-replaces the production registry host. |

- **Delivery and the ForceNew constraint.** No `hcloud_server` is replaced at merge: the merge-time
  workflows are enumerated in Research Insights (the release deploys the web container; the targeted
  apply's closure never reaches `hcloud_server.git_data` / `.inngest`; mint is inert; the registry
  dispatcher does not wake). No `ignore_changes` is added or removed. See `## Infrastructure (IaC)`.
- **Availability trade (CTO F6, accepted).** `--no-fallback` disables reading the cache too, so a
  Doppler API unavailability at call time fails the call. First-boot calls on a fresh disk have no cache to
  lose. The inngest config-refresh unit (every 60 s) is the exception: with `--no-fallback` a Doppler
  API blip fails the unit before its script runs, so the script's `logger` lines never fire and the
  unit has no `OnFailure=`; that is recorded as a known silent mode on follow-up 2 (its
  `ProtectSystem=strict` + `PrivateTmp` likely already blocked the fallback write, so the change there
  is mainly the loss of the fallback read). `--fallback-readonly` is rejected: it still reads a
  whole-config copy from the root disk, which is the risk being removed.
- **Byte budgets.** git-data lands at ≈548 B against the 512 B CI floor (≈36 B spare, CTO G1).
  Any sibling PR that grows the git-data render first eats that margin; re-measure after every rebase
  AND on the head actually enqueued for merge
  (`bash apps/web-platform/infra/git-data-userdata-budget.sh --min-headroom 512`). inngest lands at
  ~460 B against 384.
- **Sequencing (CTO F7).** Must merge before O3 (#14171). After O3 the rung-2 evidence hash would no
  longer match and O3/O4 would have to be redone. O3 then exercises the bounded fail-closed flag on a
  real boot before O5 — the only end-to-end proof available (CPO condition 1). If O3–O5 complete
  BEFORE this merges, the production host is born from the old render: the work phase then files a
  "second git-data-host-replace" issue and the Art. 30 marker names that issue instead of O5 (AC).
  Any other git-data template change (including follow-up 3) lands before O3 or after O5, never between.
  If O3 fails at `STAGE=doppler_run`, fix forward with a PR (list or flag change, budget re-measured)
  and repeat O3; O5 never runs on that render.
- **No ADR.** This hardens existing call sites under the existing Doppler-injection model; the
  invariant is stated and enforced by the new suite's header and the ledger. C4 unaffected (no new
  actor, system, container or relationship; the Doppler CLI edge to each host is already modeled).
  The C4 count-parity test is unaffected because no `.c4` file or counted surface changes.

### Attack Surface Enumeration

Every way a Doppler secret copy can reach a host root disk via the CLI:

| Path | Covered by this PR? |
|---|---|
| `doppler run` in the three cloud-init templates (runcmd, heredocs, `write_files` scripts, cron lines, unit content) | git-data + inngest fixed; registry acked → follow-up (operator-authorized merge) |
| `doppler run` in `file()`-bound payloads rendered into git-data user_data | already compliant; guard pins them |
| `doppler run` in image-staged inngest files | acked → inngest follow-up |
| `doppler run` in web-host units (SSH-provisioned / baked by `soleur-host-bootstrap.sh`) | acked → #7775 scope note |
| `doppler secrets download` (writes the fallback unless `--no-fallback`; `--no-file` does not stop it) | inngest redactor fixed; web-host `ci-deploy.sh` and `soleur-doppler-fetch.sh` (`--format docker`, no fallback written at 3.75.3) acked → #7775 for uniformity; covered by the guard |
| Plaintext `INNGEST_REDIS_LUKS_KEY` in `/etc/default/inngest-luks` (0600, staged by the `<<'LUKSEOF'` heredoc for the boot-reopen unit) | **not covered**: a root-disk image still yields the key in plaintext after the replace; this PR removes only the encrypted fallback copy. Tracked by #8620 (plaintext root disks) |
| `doppler secrets get` / `secrets --only-names` | write no fallback file |
| Fallback files already on running hosts | removed only by each host's replace (O5; inngest replace; registry follow-up merge). Key rotation is the owner-accepted residual (#8620) |

## User-Brand Impact

- **If this lands broken, the user experiences:** at the git-data replace (O5) a fresh host that fails
  to unlock `/mnt/git-data` at first boot (for example a listed secret missing), so every connected
  user's repositories are unreachable (workspace clones, pushes and the overlay fetch fail) until
  recovery; on inngest, a replaced scheduler host whose Redis volume does not mount, stalling every
  user's scheduled agent runs.
- **If this leaks, the user's data is exposed via:** today, a root-disk image or snapshot of the git-data
  host yields `GIT_DATA_LUKS_KEY` offline from the Doppler fallback file, which with a volume image
  opens every user's stored source code. This PR removes that vector for hosts born from the new
  render; the running host keeps it until O5.
- **Availability trade (review 2026-12-18):** `--no-fallback` removes Doppler's cached copy, so a
  Doppler API unavailability now fails the calls that used to fall back. First boot is unchanged (no cache
  exists yet); the git-data reopen already ran with the flag; the inngest reopen reads a disk file.
  The new hard-fails are on inngest only: the provision isolation check (loud, retried) and the
  config-refresh unit (silent; an alert is a #14370 item). While Doppler is unreachable the inngest log
  redactor masks no Doppler secret by value, only its file-sourced values and regex backstops; a
  degraded marker for that case is a #14370 item, shipped with the same inngest replace.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** the store is every user's source code and the failure mode
  is a total loss of git-data access at the replace, so one incident is brand-level; matches the LUKS sibling
  plans (e.g. `2026-07-17-fix-6588-luks-encrypt-workspaces-volume-plan.md`).

CPO sign-off obtained at plan time (approved-with-conditions, 2026-12-17; conditions folded into
Acceptance Criteria and Follow-up Issues). `soleur:engineering:review:user-impact-reviewer` runs at
review time.

## Observability

```yaml
liveness_signal:
  what: "CI suite apps/web-platform/infra/doppler-no-fallback.test.sh (census line + guard verdict) on every infra PR; on host, the existing git-data runcmd stage discriminator (STAGE=doppler_run vs luks_open, emitted by git-data-emit) and the inngest LUKS detail file shipped by the boot phone-home"
  cadence: "per PR / per push (CI); per boot (host stages)"
  alert_target: "failed required CI check on the PR; host stage failures reach Better Stack Logs + Sentry via git-data-emit and the inngest boot phone-home"
  configured_in: "apps/web-platform/infra/doppler-no-fallback.test.sh; apps/web-platform/infra/cloud-init-git-data.yml (STAGE=doppler_run block); apps/web-platform/infra/cloud-init-inngest.yml (INNGEST_LUKS_DETAIL)"
error_reporting:
  destination: "Sentry (git-data-emit, inngest boot phone-home) and Better Stack Logs; CI job log for the guard"
  fail_loud: "guard prints 'FINDING:' lines naming file + anchor and exits 1; on host a fail-closed --only-secrets miss surfaces as STAGE=doppler_run with the CLI's 'missing secrets' text in the runcmd detail"
failure_modes:
  - mode: "GIT_DATA_LUKS_KEY is absent in prd_git_data or the rehearsal config at first boot"
    detection: "git-data runcmd STAGE=doppler_run event (Better Stack + Sentry) during the O3 rehearsal, before O5"
    alert_route: "rehearsal workflow evidence step fails; Sentry issue"
  - mode: "a new host-delivered doppler run lands without --no-fallback"
    detection: "doppler-no-fallback.test.sh FINDING line in CI"
    alert_route: "red required check on the PR"
  - mode: "an acked deferred site is fixed or deleted but its ack is not removed, or the ack table grows"
    detection: "STALE-ACK / ACK-CARDINALITY FINDING in the suite"
    alert_route: "red required check on the PR"
  - mode: "a bounded git-data child starts reading a Doppler name the --only-secrets list omits"
    detection: "Guard 2 read-set FINDING in the suite"
    alert_route: "red required check on the PR"
  - mode: "git-data user_data headroom falls under 512 B after a rebase"
    detection: "infra-validation.yml budget step (git-data-userdata-budget.sh --min-headroom 512)"
    alert_route: "red required check on the PR"
logs:
  where: "GitHub Actions job logs (CI); Better Stack Logs source for git-data / inngest boot events"
  retention: "GitHub Actions default 90 days; Better Stack per source plan"
discoverability_test:
  command: "grep -cE 'doppler run --project soleur --config [$][{]doppler_config_name[}] --only-secrets GIT_DATA_LUKS_KEY --no-fallback -- ' apps/web-platform/infra/cloud-init-git-data.yml"
  expected_output: "2"
```

The discoverability probe is a single `grep` (Check 10's 15 s cap rejects a suite-shaped command); it
prints the count of bounded, no-fallback git-data first-boot calls. The suite's `--census` mode is the
full-tree equivalent for humans and CI. The `--census` mode runs only the scan stage (no mutation harness) and prints one line
`doppler-no-fallback census: files=<n> invocations=<n> compliant=<n> acked=<n> findings=<n>`, so it
finishes well inside preflight Check 10's 15 s cap. On-host proof that no fallback file exists is not
added in user_data: the git-data render has ≈36 B of budget left. Follow-up 3 tracks an on-host
`fallback-absent` probe; its preferred form reads the boot trail from the O4 evidence or rehearsal
workflow (no user_data bytes), falling back to an in-surface boot field only if that is impossible.

## Downtime & Cutover

- **Offline-inducing operation.** `user_data` is ForceNew on `hcloud_server.git_data` and
  `hcloud_server.inngest`, so the edited renders reach a host only by replacing it: git-data (every
  user's repository store, unavailable while the singleton host is replaced) and inngest (scheduled
  agent runs stall while Redis is down).
- **Zero-downtime path evaluated.** Blue-green is not available for either singleton: each stores its
  state on one LUKS volume that attaches to one server at a time, and the git-data birth route is the
  rung-2-gated replace. `ignore_changes = [user_data]` would avoid the replace only by never delivering
  the fix. Expand-contract and state-only re-address do not apply (no schema or address change).
- **Default chosen: add zero new downtime.** This PR triggers no replace (merge-time workflows
  enumerated in Research Insights). The renders ride replace windows that already exist and are
  already operator-authorized acts: O5 on #14171 for git-data (its own maintenance slot), and the next
  `inngest-host-replace` for inngest, coalesced with follow-up 2's image pin bump so one window
  delivers both. Bounded window and sign-off: those acts' own; per-stage verification: O3 before O5
  (rehearsal boot of this render), `inngest-provision-rehearsal.yml` before the inngest replace;
  rollback: the existing replace workflows re-run from the prior render.
- **Registry:** no replace from this PR; the follow-up's merge is its own operator-authorized window.

## Encryption Posture

No new store or connection. Detection fires on the `cloud-init*.yml` edits; this section records the
posture change of the existing stores the edits touch (rows in `scripts/encryption-posture-ledger.json`).

```yaml
at_rest:
  - store: hcloud_volume.git_data_luks
    mechanism: luks
    evidence: "device_binding hcloud_volume.git_data_luks -> hcloud_volume_attachment.git_data_luks -> mapper git-data (ledger row)"
    defends_against: "a seized or RMA'd git-data volume or a raw volume snapshot; after this PR's render reaches a host (O5), also a root-disk image of that host no longer yields GIT_DATA_LUKS_KEY from a Doppler fallback file"
    does_not_defend: "root on the running host; a joint seizure while the Doppler token is valid; a root-disk image or snapshot of the host born BEFORE O5, which may hold a fallback file (owner-accepted residual, #8620); key rotation is not performed"
    disclosed_as: "docs/legal/privacy-policy.md (existing ledger anchor, unchanged)"
    live_verification: "unchanged (existing ledger value); no on-host fallback-absent probe is added (follow-up 3)"
  - store: hcloud_volume.inngest_redis_luks
    mechanism: luks
    evidence: "device_binding per ledger row (unchanged)"
    defends_against: "a seized volume or raw snapshot; the three template calls stop writing a fallback file on a host born from the new render"
    does_not_defend: "the image-staged inngest-bootstrap.sh / inngest-redis.service / inngest-cutover-flip.service calls, which still write a fallback file holding the whole soleur-inngest/prd config (INNGEST_REDIS_LUKS_KEY included) even on a replaced host, until follow-up 2 ships AND a later inngest-host-replace delivers it; a root-disk image still yields INNGEST_REDIS_LUKS_KEY in plaintext from /etc/default/inngest-luks (staged for the boot-reopen unit; #8620) — this change removes only the encrypted fallback copy; the running inngest host's existing file; root on the running host; leaked credentials"
    disclosed_as: not-publicly-claimed
    live_verification: "unchanged (existing ledger value)"
  - store: hcloud_volume.registry
    mechanism: luks
    evidence: "device_binding per ledger row (unchanged)"
    defends_against: "unchanged by this PR"
    does_not_defend: "ADDED: the registry host's boot and */5 cron doppler run calls still write a fallback file holding REGISTRY_LUKS_KEY to the root disk until the registry follow-up's operator-authorized merge replaces the host"
    disclosed_as: not-publicly-claimed
    live_verification: "unchanged (existing value: available)"
  - store: git_data.baked_credentials_on_host
    mechanism: plaintext-exception
    evidence: "unchanged; the fallback-file clause becomes merge-conditioned (render fixed; current host until O5)"
    defends_against: "unchanged"
    does_not_defend: "unchanged; Doppler token reach stays the hcloud_volume.git_data_luks residual"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable:existing ledger reason (unchanged)"
in_transit: []
exception:
  justification: "existing ledger exception on git_data.baked_credentials_on_host (user_data credentials are plaintext by construction, ADR-198 capability test); this PR only re-records its #13634 re-evaluation trigger"
  tracking_issue: "#8620"
  reevaluate_when: "existing ledger text; this PR's merge fires its '#13634 merges (that PR updates this row)' clause and the row records that; O5 fires the replace clause"
  expires_on: "2027-03-06"
```

## Infrastructure (IaC)

### Terraform changes

None. No `.tf` file changes; no provider, variable or resource added. The two templates are inputs to
existing `templatefile()` renders (`modules/git-data-userdata/main.tf`, `inngest-host.tf`).

### Apply path

(b) Replace-class delivery, each through an existing `workflow_dispatch` route of
`apply-web-platform-infra.yml` (or the registry dispatcher); the agent dispatches none of them:

| Host | How the render reaches it | Who runs it | Downtime / blast radius |
|---|---|---|---|
| git-data | `apply_target=git-data-host-replace` = O5 on #14171, after O3 (rung-2 rehearsal) and O4 (evidence PR) | operator (attended, keyward window) | O5's own maintenance slot; unchanged by this PR |
| inngest | next `apply_target=inngest-host-replace` (environment `infra-privileged`, confirm `REPLACE-INNGEST-HOST`, `expected_inngest_server_id` id-pin) | operator; tracked on the inngest follow-up issue | the existing inngest replace window |
| registry | not delivered by this PR; the registry follow-up PR's merge fires `registry-host-replace-dispatch.yml` | operator authorizes that merge | registry replace window (sole pull path) |

Operator acts O1 (#14249) and O3 (#14171) are untouched; the work phase only comments on #14171.

### Host fan-out

Not applicable: no `terraform_data` SSH provisioner, web-host unit or provisioned file is edited. The
web-host units that lack `--no-fallback` are acknowledged, not changed.

### Distinctness / drift safeguards

No `lifecycle.ignore_changes` added or removed. The git-data rung-2 gate keeps binding evidence to the
render hash (HOLD today), so O5 cannot run on evidence from a pre-merge render. The registry
template's absence from the diff is asserted (AC) so the dispatcher cannot fire.

### Vendor-tier reality check

Not applicable: no new vendor resource.

## Guard Contract

### Guard 1 — host `doppler run` never uses the fallback file

**Property.** Every `doppler run` and `doppler secrets download` invocation in a host-delivered file
under `apps/web-platform/infra/` passes `--no-fallback` as a Doppler flag (in the flag prefix, before
the child command), with no later `--no-fallback=false`, or is named in the suite's `ACK_REASONS` with
a reason and a tracking issue number.

**Assembly.** One chokepoint, three stages, each named in the suite:

1. `enumerate_files()` = `git ls-files apps/web-platform/infra` (tracked tree; no walk), minus
   `*.test.sh`, then split by extension into ADMITTED (`.yml .yaml .sh .service .timer .tf .tmpl .conf
   .toml .sudoers .py .awk`, plus extensionless files with a shebang) and EXCLUDED, each excluded
   extension carrying a one-line reason (`.md` docs, `.golden` / `.json` / `.tsv` fixtures and data,
   `.pub` keys, `.lock`, …). A Doppler-invocation match in a file whose extension is in NEITHER list is
   a FINDING ("unclassified extension") — the census fails closed on a new file type.
2. `logical_lines()` drops lines whose first non-blank character is `#` BEFORE joining backslash
   continuations (a comment ending in `\` does not continue in shell), then joins continuations and
   un-escapes terraform `$$` to `$` (only in `.yml .yaml .tf .tmpl`, the `templatefile()` inputs).
3. `doppler_invocations()` (adapted from the sibling's `doppler_run_offset()`) returns EVERY match on a
   logical line, not the first: literal `doppler`, `/usr/bin/doppler`, and variable spellings
   (`"$D"`, `${DOPPLER_BIN}`), optionally followed by Doppler global flags (`--no-check-version`,
   `--config-dir X`, `--debug`, …), then `run` or `secrets download`. A variable spelling counts when
   the variable is assigned to a doppler path anywhere in the same file, when its name contains
   `DOPPLER`, or — fail closed — when the call is followed by `--project` / `--config`. Each match's
   flag prefix ends at its own first standalone `--`, `--command`, or first token that is not a Doppler
   flag (so a `--no-fallback` inside the child's argument string does not count). The prefix must
   contain the anchored token `(?<![-\w])--no-fallback(?:=true)?(?![-\w=])` and no later
   `--no-fallback=false`.

Every surface — cloud-init runcmd entries, heredoc bodies, `write_files` content (scripts, units,
cron.d lines), tracked `file()`-bound payloads, SSH-provisioned units, `.tf` heredocs — reaches the
check only through stage 2, so there is exactly one path. Floors (real-tree scan only, reported
directly, never through `fail()`): files scanned and invocations found each >= about half the measured
value, with the message "lower this floor if you removed call sites; it exists to catch an enumeration
that scans nothing".

**Ack table.** `ACK_REASONS` is keyed by a stable site id — `<relpath>::<unit, heredoc tag or script
name>[#ordinal]` (ordinal disambiguates the four `inngest-bootstrap.sh` sites) — with a separately
checked content anchor and a reason naming an issue number (issue state is not checked offline).
Sibling-style pinned cardinality plus identity pin (`_pin_seen` / `_pin_fp`). STALE-ACK fires when a
key's site is not found OR is now compliant. Every FINDING prints both remedies — "real call: add
`--no-fallback` before the child command; text that merely mentions the command: reword it (e.g. 'the
Doppler CLI run step'); new acks are for deferred calls with a tracking issue, reviewed like any guard
change" — and the suite header carries the same "how to fix a red" block.

**Mutation matrix** (each `expect_red` matches the specific reason AND the file + anchor; matcher-level
rows run in-process on synthetic lines, dispatch rows run in a sandbox copy of the tracked tree):

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `--no-fallback` from the git-data `<<'LUKSEOF'` call | RED (FINDING, git-data, LUKSEOF) |
| 2 | Move `--no-fallback` after the separator (`-- --no-fallback bash -s`) on the inngest `<<'LUKSEOF'` call | RED |
| 3 | Append a second, unflagged `doppler run … -- true` runcmd entry to `cloud-init-inngest.yml` | RED |
| 4 | Unit ExecStart `/bin/sh -c 'D="$(command -v doppler)"; exec "$D" run --project p --config c -- /bin/true'` | RED |
| 5 | `${DOPPLER_BIN} run --project p --config c -- /bin/true` in a `.sh` file | RED |
| 6 | Backslash-continued call with no flag | RED |
| 7 | `--no-fallback … --no-fallback=false` on one call | RED |
| 8 | Two calls on one line, first flagged, second not | RED |
| 9 | `D=$(command -v doppler)` on one line, `"$D" run --project p -- x` on a later line of a `.sh` | RED |
| 10 | `doppler --no-check-version run --project p -- x` | RED |
| 11 | `doppler run --command "x --no-fallback"` | RED |
| 12 | A `#` comment ending in `\` followed by an unflagged call | RED |
| 13 | Remove `--no-fallback` from the inngest redactor's `secrets download` | RED |
| 14 | An extensionless file with a shebang and an unflagged call; and a `.newext` file with one | RED (FINDING; unclassified extension) |
| 15 | Empty the admitted-extension tuple | RED (floor) |
| 16 | Make `logical_lines()` drop every line | RED (floor) |
| 17 | Add one entry to `ACK_REASONS` | RED (cardinality) |
| 18 | Fix one acked registry call without removing its ack | RED (STALE-ACK, now compliant) |
| 19 | Delete one acked site | RED (STALE-ACK, not found) |

**Harness rows:**

| # | Mutation | Expected |
|---|---|---|
| H1 | Neuter `fail()` | RED (instrument self-test, copied from the sibling) |
| H2 | Must-PASS: flags reordered (`--no-fallback --only-secrets X --project p --config c -- x`) | GREEN |
| H3 | Must-PASS: a `#`-comment line containing `doppler run --project p -- x` | GREEN |
| H4 | Must-PASS: the flag on a continuation line | GREEN |
| H5 | Must-PASS: `--no-fallback=true` | GREEN |
| H6 | Must-PASS: re-anchor an existing ack in place after an unrelated edit of its line (key unchanged, anchor updated) | GREEN |

**Anchor.** `ACK_REASONS` and its pins live in the same file, so one diff can widen both; the guard
proves consistency, and review is the outside anchor — the same stance as the sibling suite. Stated,
not hidden. A merge-base comparison was considered and rejected (CTO G2).

### Guard 2 — the git-data bound is exact and sufficient

**Property.** The two git-data calls inject exactly `{GIT_DATA_LUKS_KEY}`, and every Doppler-managed
name the bounded children read is either listed or in a named optional set with a stated fallback
(`BETTERSTACK_LOGS_TOKEN`: baked `/etc/default/git-data-betterstack` copy). The inngest LUKS line is
already pinned byte for byte by `inngest-redis-luks.test.sh` T1.16m, and the fatal empty-key check
gets a presence assertion there (Proposed Solution 2), so Guard 2 does not duplicate either.

**Assembly.** The same stage-2 logical lines, selected by content anchor (the `LUKSEOF` heredoc in
`cloud-init-git-data.yml` and the `git-data-bootstrap.sh` target), parsed by `bound_of()` over the
call's flag prefix (comma and repeated-flag forms both read; review 2026-12-18 removed an unused
`ONLY_SECRETS_RE`). The read set is the `$NAME` / `${NAME…}`
references in the heredoc body, `git-data-bootstrap.sh` and the `git-data-emit` script, intersected with
the `doppler_secret` names Terraform assigns to the git-data config (`git-data*.tf`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `BETTERSTACK_LOGS_TOKEN` to the bootstrap call's list | RED (exact bound) |
| 2 | Drop `--only-secrets` from the LUKS heredoc call | RED |
| 3 | Make the bootstrap script read an unlisted `doppler_secret` name of the git-data config (the work phase picks one from `git-data*.tf`, e.g. a liveness URL if it lives in that config) | RED (read set not covered) |
| 4 | Split the list into repeated `--only-secrets` flags with the same name set | GREEN (must-PASS) |

## Follow-up Issues (filed by the work phase)

1. **Registry: `--no-fallback` on the 8 registry `doppler run` sites** — links #13634 and #8620
   (#13620, which the brief names as the epic, is the git-data tang/clevis issue; mention it as
   related only); states the registry host keeps writing its fallback file (incl. `REGISTRY_LUKS_KEY`)
   until the merge. Its merge IS a production registry replace (`registry-host-replace-dispatch.yml`),
   so: the body carries `Operator-authorizes:` and says the implementing plan's `## Operator Holds`
   must carry it verbatim (holds are evaluated from the plan file, not the issue,
   `plugins/soleur/skills/ship/references/operator-holds.md`); the issue carries `action-required`
   and the PR `no-auto-ship` (both labels verified to exist 2026-12-18; `git grep` finds `no-auto-ship`
   enforced only in `scripts/lib/tweet-eligibility.sh`, so the hold in the plan file, not the label, is
   the load-bearing control); the PR is never armed for auto-merge. Its ACs include a names-only existence
   check of every listed name in `soleur-registry/prd`, `--no-exit-on-missing-only-secrets` on the
   non-critical heartbeat / NIC-guard names, the rollback (a revert PR is itself a replace), the
   availability trade of `--no-fallback` on `<<'REGOPENEOF'` (runs on reboot / reopen, not only first
   boot — needs CTO acceptance there), an `--only-secrets` miss added as a cause in the silent
   `SOLEUR_ZOT_DISK` / `SOLEUR_PRIVATE_NIC` alarm texts in `scheduled-zot-restart-loop.yml`, and a
   stub-level test before bounding `<<'ZOTEOF'`. Per-site flags (CTO-approved, from the read-set table):

   | Site (content anchor) | Flags to add before `--` |
   |---|---|
   | `*/5` cron `-- /usr/local/bin/zot-disk-heartbeat.sh` | `--only-secrets ZOT_PULL_TOKEN,ZOT_PUSH_TOKEN,BETTERSTACK_LOGS_TOKEN --no-fallback` |
   | `registry-luks-open.sh` `<<'REGOPENEOF'` | `--only-secrets REGISTRY_LUKS_KEY --no-fallback` |
   | `*/5` cron `soleur-private-nic-guard.sh` | `--only-secrets BETTERSTACK_LOGS_TOKEN --no-fallback` |
   | runcmd `<<'REGLUKSEOF'` | `--only-secrets REGISTRY_LUKS_KEY --no-fallback` |
   | runcmd `<<'ZOTEOF'` | `--no-fallback` (+ `--only-secrets ZOT_PULL_TOKEN,ZOT_PUSH_TOKEN` only after verifying the nested `doppler secrets --only-names` survives) |
   | runcmd boot kick `bash /usr/local/bin/zot-disk-heartbeat.sh \|\| true` | same as the heartbeat cron |
   | runcmd boot kick `bash /usr/local/bin/soleur-private-nic-guard.sh \|\| true` | same as the NIC cron |
   | runcmd `<<'ZLSBOOTEOF'` | `--only-secrets BETTERSTACK_LOGS_TOKEN --no-fallback` |

   Test pins that PR must update: `ghcr-blocked-alert.test.sh` (whole-line heartbeat cron),
   `registry-boot-guard.test.sh` (contiguous `--config prd -- /usr/local/bin/zot-disk-heartbeat.sh`),
   `htpasswd-stdin.test.sh` (contiguous `--config prd -- bash -s <<.ZOTEOF.`); and it removes the 8
   acks from `doppler-no-fallback.test.sh`.
2. **inngest: image-staged `doppler run` sites + one replace delivering both** —
   `inngest-bootstrap.sh` (4), `inngest-redis.service`, `inngest-cutover-flip.service` need an image
   rebuild and digest pin bump (itself a user_data change). Order: the image/pin PR merges first, then
   ONE operator-dispatched `inngest-host-replace` delivers it and this PR's render (listed, not run),
   unless a replace is needed sooner for another reason. Close criterion: that replace ran. Lists the 6
   ack keys its PR removes. Also records: run `inngest-provision-rehearsal.yml` on the new render before
   the production replace; until the replace, `apply_target=inngest-host` refuses (`server_touched`)
   and a `break-glass-apply.sh` full apply would plan an inngest server replace (it must exclude
   `hcloud_server.inngest`); the config-refresh unit's silent failure mode under `--no-fallback`
   (no `OnFailure=`; confirm a Vector source + alert for unit failure, or add one).
3. **git-data on-host `fallback-absent` probe** (tracks the deferred `live_verification`) — preferred
   form reads the boot trail for `/tmp/.doppler/fallback` and `/root/.doppler` from the O4 evidence or
   rehearsal workflow (no user_data bytes). Milestoned; lands before O3 or after O5, never between
   (CPO condition 5 ordering kept). The git-data margin after this PR is ≈36 B.
4. **#7775 body checklist item** (not a new issue): the web-host units and web probe units it tracks,
   plus `ci-deploy.sh` and `soleur-doppler-fetch.sh` (`secrets download --format docker`, which writes no
   fallback at 3.75.3; the flag is for uniformity only), lack `--no-fallback`; its
   fix removes those 12 ack keys from `doppler-no-fallback.test.sh` and lowers the cardinality in the
   same PR.
5. **Comment on #14171** (not a new issue): merge-before-O3 sequencing; O3 must boot this exact render
   and show `luks_open` passing with the bounded list before O5 (CPO conditions 1-2); if O3 fails at
   `STAGE=doppler_run`, fix forward and repeat O3, never O5 on that render; any other git-data template
   change lands before O3 or after O5; when O5 runs, flip the `hcloud_volume.git_data_luks` /
   `git_data.baked_credentials_on_host` ledger text and the Art. 30 marker to "replaced".

## Legal text

Insert verbatim (CLO ruling 2026-12-17) in `knowledge-base/legal/article-30-register.md`, row
"(g) TOMs (Art. 32)", immediately after the sentence ending "Whether that file exists on the current
host is not measured (tracked #13634)." and before "Residual risk accepted by the owner on
2026-12-06 …" (find by text, not line number); replace `<N>` with this PR's number:

> **[Superseded 2026-12-17 (#13634), as to "the first-boot `doppler run` calls in `cloud-init-git-data.yml` run without `--no-fallback`" and "(tracked #13634)" — fires on the merge of PR #\<N\>: from that merge, the two first-boot runcmd `doppler run` calls in `cloud-init-git-data.yml` carry `--no-fallback`, so on a host born from that render those calls do not write the fallback file. The git-data host running at that merge was born from the earlier render. For that host, and for any copy of its system disk whenever taken, the rest of this amendment stands unchanged: the file may exist there, and whether it does is still not measured (now tracked as operator act O5 on #14171, the replace from the new render). The merge does not fire the "#13634 reaches a replaced host" re-evaluation trigger below; that replace does, and the owner's 2026-12-06 acceptance stands unchanged until then.]**

## Files to Edit

- `apps/web-platform/infra/cloud-init-git-data.yml` — two `doppler run` calls (LUKS heredoc, bootstrap runcmd).
- `apps/web-platform/infra/cloud-init-inngest.yml` — three `doppler run` calls (self-check, config-refresh ExecStart, LUKS heredoc) and the redactor's `doppler secrets download`.
- `apps/web-platform/infra/inngest-redis-luks.test.sh` — whole-line pin (T1.16m), awk block-start anchors, and a presence assertion for the fatal empty-key check.
- `apps/web-platform/infra/cloud-init-inngest-provision-unit.test.sh` — `ISO_OPEN` and its `rep_line(ISO_OPEN, …)` replacement gain `--no-fallback`.
- `apps/web-platform/infra/inngest-redis-luks-loopback.test.sh` — awk block-start anchor.
- `apps/web-platform/infra/doppler-injection-bound.test.sh` — one pointer comment at decision 3.
- `apps/web-platform/infra/suite-durations.tsv` (measured row) and `apps/web-platform/infra/suite-shard-legs.tsv` (regenerated by `scripts/regenerate-shard-manifest.py`).
- `scripts/encryption-posture-ledger.json` — four rows.
- `knowledge-base/legal/article-30-register.md` — the Superseded marker.
- Conditional: `plugins/soleur/test/cloud-init-user-data-size.test.ts`. First run it on the merge-base and record the result (if already red on main, file that separately). Edit only if it turns red with this change: raise the budget from the CI failure line (local gzip runs ~32 B low), add a dated rebaseline comment in the file's style, and update the literal pin `expect(INNGEST_GZIP_BUDGET).toBe(32_300)` in the same edit.

## Files to Create

- `apps/web-platform/infra/doppler-no-fallback.test.sh` — Guards 1 and 2, `--census` mode, matcher-level rows in-process, dispatch rows in a sandbox copy of the tracked tree.

## Open Code-Review Overlap

3 open code-review issues touch these files: #10243 (nft comment on `cloud-init-inngest.yml`), #11171
(inner-c stage grammar in `doppler-injection-bound.test.sh`), #8881 (shard rebalance mentioning
`suite-shard-legs.tsv`). Disposition: **Acknowledge** all three — different concerns (an nft comment, a
`bash -c` expansion grammar in the sibling guard, a past shard rebalance); this PR adds only flags, one
pointer comment, and one TSV row each, and does not change the code those issues name.

## Stack Skills

- soleur:typescript-node (repo carries tsconfig; not applicable to this diff, which is shell/YAML/JSON/Markdown)
- soleur:nextjs-react (detector: `stack=nextjs app_dirs=apps/web-platform`; no file in the app's Next.js source is touched)

## Domain Review

**Domains relevant:** Engineering, Legal, Product (sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** CTO rulings F1-F7 and G1-G2 (see `decision-challenges.md`): registry out of this PR;
guard over all host-delivered files with an ack table; new sibling suite; git-data bound to
`GIT_DATA_LUKS_KEY` only (G1 revises F4); inngest bounds approved; availability trade accepted; merge
before O3; no merge-base ack anchor (G2).

### Legal

**Status:** reviewed
**Assessment:** CLO: edit the Art. 30 register now with a merge-conditioned Superseded marker (verbatim
in `## Legal text`); ledger rows must be merge-conditioned and repoint tracking to #14171 O5; no public
legal page mentions `--no-fallback`, so no mirror edit.

### Product/UX Gate

Not applicable (no UI surface). CPO consulted only for the `single-user incident` sign-off:
approved-with-conditions (rehearsal before replace recorded on #14171; rehearsal config must carry
`GIT_DATA_LUKS_KEY`; ledger/register wording says exposure ends at replace; registry follow-up mentions
#13620 as related and is visible in the ack table; condition 5 reshaped: follow-up 3, the
fallback-absent probe, is milestoned and lands before O3 or after O5, never between — see
`decision-challenges.md`).

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "add --no-fallback (and --only-secrets where the needed secret set is known) to every `doppler run` in host cloud-init" [brief] | Proposed Solution 1-2; `cloud-init-git-data.yml`, `cloud-init-inngest.yml` | mapped (git-data, inngest) |
| 2 | "cloud-init-registry.yml (34, 3 fixed), including cron entries" [brief] | Follow-up Issue 1 + Guard 1 acks | descoped — justification: merging any registry template edit auto-dispatches an unattended production registry replace (`registry-host-replace-dispatch.yml`), which the brief forbids; CTO F1 moves it to an operator-authorized follow-up |
| 3 | "add a regression test that fails on any host cloud-init `doppler run` lacking --no-fallback" [brief] | Guard 1, `doppler-no-fallback.test.sh` | mapped |
| 4 | "update the compliance rows the issue names" [brief] / "update these rows in `scripts/encryption-posture-ledger.json`" [issue #13634] | Proposed Solution 6; `scripts/encryption-posture-ledger.json` | mapped |
| 5 | "the git-data change must land before that window and needs no separate replace" [brief] | Technical Considerations (sequencing), Follow-up 5, AC | mapped |
| 6 | "the plan must establish how a user_data change reaches those hosts ... and must never trigger an unattended production replace" [brief] | `## Infrastructure (IaC)` Apply path; AC (registry absent from diff) | mapped |
| 7 | "any replace is an operator-authorized act, listed and not run" [brief] | Apply path table; Follow-ups 1-2 | mapped |
| 8 | "Operator acts O1 (#14249) and O3 (#14171) are operator-attended only: do not run them." [brief] | Apply path note; AC | mapped |
| 9 | "The new regression test should reuse or extend that scanner/ack pattern rather than duplicate it, and must catch the `\"$D\" run` spelling too." [brief] | Guard 1 (copied matcher, ack pattern, mutation rows 4-5) | mapped — matcher copied per ADR-177 §A3 rather than extending the file (CTO F3) |
| 10 | "Decide whether #7775's units are in scope (CTO ruling if it's a fork)." [brief] | CTO F2; Guard 1 acks; Follow-up 4 | mapped (not fixed here; covered by the guard) |
| 11 | "Note the counts above were a rough grep (comments included); measure precisely." [brief] | Research Insights, Reconciliation table | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `cloud-init-git-data.yml`, `cloud-init-inngest.yml` edits | asks 1, 5 | asked |
| `doppler-no-fallback.test.sh` | asks 3, 9 | asked |
| `scripts/encryption-posture-ledger.json` | ask 4 | asked |
| `inngest-redis-luks.test.sh`, `inngest-redis-luks-loopback.test.sh`, `cloud-init-inngest-provision-unit.test.sh` | — | inferred — justification: byte-exact pins of the edited lines go red otherwise (the edit cannot land without them) |
| inngest redactor `secrets download --no-fallback` | ask 1 + issue title "no Doppler fallback file on host root disks" | asked — the brief says `doppler run`; the issue's stated property covers every fallback writer on these hosts |
| `doppler-injection-bound.test.sh` pointer comment | — | inferred — justification: discoverability between the two sibling guards; the copied matcher (not this comment) is what answers ask 9 |
| `suite-durations.tsv`, `suite-shard-legs.tsv` rows | — | inferred — justification: registration contract for a new infra suite (ADR-252 runner) |
| `knowledge-base/legal/article-30-register.md` marker | — | inferred — justification: CLO ruling; the register sentence becomes false on merge |
| Guard 2 (git-data exact bound + read set) | ask 1 ("--only-secrets where the needed secret set is known") | asked |
| `--census` mode | — | inferred — justification: preflight Check 10 needs a sub-15 s discoverability command |
| Follow-up issues 1-3, comments 4-5 | asks 2, 6, 7, 10 | asked |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 12 (11 edits incl. the conditional, 1 create) | Estimated changed lines: ~650 (new suite ~500, others ~150)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (the registry split is already taken for a safety reason, not size)

## Acceptance Criteria

### Pre-merge (PR)

- [ ] `grep -cE '^ *doppler run --project soleur --config \$\{doppler_config_name\} --only-secrets GIT_DATA_LUKS_KEY --no-fallback -- ' apps/web-platform/infra/cloud-init-git-data.yml` prints `2`; `git-data-luks.test.sh` (A20 census) stays green.
- [ ] The three inngest `doppler run` calls and the redactor's `secrets download` carry the flags in `## Proposed Solution` 2; `inngest-redis-luks.test.sh`, `inngest-redis-luks-loopback.test.sh` and `cloud-init-inngest-provision-unit.test.sh` updated and green, the awk block extraction still non-empty (each suite asserts its extracted block's line count > 0 — verify the existing floor or add one).
- [ ] The registry dispatcher's own trigger set does not intersect the diff: `python3 -c "import yaml;print('\n'.join(yaml.safe_load(open('.github/workflows/registry-host-replace-dispatch.yml'))[True]['push']['paths']))"` intersected with `git diff --name-only origin/main...HEAD` is empty.
- [ ] `bash apps/web-platform/infra/doppler-no-fallback.test.sh` exits 0; every Guard 1/2 mutation and harness row reports its expected verdict with its specific reason; `--census` prints `findings=0` in under 15 s.
- [ ] Ack table pinned to the total the implemented suite measures, each with a reason and issue number. Expected groups (prototype census 2026-12-17, to be re-measured under the final population rules): registry 8 → follow-up 1; image-staged inngest 6 (`inngest-bootstrap.sh` ×4, `inngest-redis.service`, `inngest-cutover-flip.service`) → follow-up 2; web host 12 (`container-restart-monitor.service`, `cron-egress-alarm@.service`, `cron-egress-firewall.service`, `cron-egress-resolve.service`, the vector unit in `soleur-host-bootstrap.sh`, `web-bash-synthetic.service`, `web-git-data-probe.service`, `web-private-nic-guard.service`, `web-zot-consumer-probe.service`, `inngest-consumer-probe.service`, `ci-deploy.sh` and `soleur-doppler-fetch.sh` `secrets download`) → #7775; non-invocation text ~10 (2 registry `echo` WARN strings, the `git-data-luks-reopen-failure.service` detail message, `cutover-verify.sh` printf, `infra-config-gate.sh` echo, `resend-inbound-bootstrap.sh` echo, `web-private-nic-guard.sh` and `web-zot-consumer-probe.sh` echoes, 2 `modules/git-data-userdata/variables.tf` descriptions) plus whatever the widened file population adds. A total far from ~36 is investigated, not pinned blindly.
- [ ] `bash apps/web-platform/infra/git-data-userdata-budget.sh --min-headroom 512` exits 0 after the final rebase and again on the head enqueued for merge; `bash apps/web-platform/infra/inngest-userdata-budget.sh` exits 0 at >= its 384 B floor; `plugins/soleur/test/cloud-init-user-data-size.test.ts` green (baseline recorded on the merge-base first).
- [ ] Affected suites green locally: `git-data-luks.test.sh`, `git-data-store-device-census.test.sh`, `git-data-runcmd-rehearsal.test.sh`, `git-data-template-strip.test.sh`, `git-data-render-strip-parity.test.sh`, `git-data-emit.test.sh`, `inngest-redis-luks.test.sh`, `inngest-redis-luks-loopback.test.sh`, `cloud-init-inngest-provision-unit.test.sh`, `inngest-config-refresh.test.sh`, `cloud-init-inngest-bootstrap.test.sh`, `inngest-replace-preflight.test.sh`, `inngest.test.sh`, `doppler-injection-bound.test.sh` (last measured 26 s recorded / 71 s under load), `scripts/guard-vacuity-floor.test.sh`; `bash scripts/lint-orphan-test-suites.sh` passes with the new suite tracked; then CI's required `test` check on the pushed head.
- [ ] Ledger: the four rows' `does_not_defend` / `evidence` / `reevaluate_when` text updated, merge-conditioned, stating exposure ends at each host's replace (inngest: replace AND follow-up 2); `live_verification` values unchanged (`git diff` shows no change to that key); `git_data.baked_credentials_on_host` records that its "#13634 merges" clause fired; registry row names follow-up 1; inngest row discloses the plaintext `/etc/default/inngest-luks` copy (#8620); `python3 scripts/lint-encryption-posture.py` and `bash apps/web-platform/infra/web-hosts-generic.test.sh` (or its current path) green.
- [ ] `grep -cF 'fires on the merge of PR #' knowledge-base/legal/article-30-register.md` prints `1` and the marker's PR number is this PR's.
- [ ] Fake-API probe of the sha256-verified Doppler 3.75.3 binary (Ruled by CTO agent, 2026-12-18): a local HTTPS stub serving `/v3/configs/config/secrets/download`, `--api-host https://127.0.0.1:<port> --no-verify-tls`, a dummy token, a scratch `--config-dir`, version check off; arms: `run` with and without `--no-fallback`, `secrets download --format json` with and without `--no-fallback` (fallback file present only without the flag), and `--only-secrets` with one listed name missing, with and without `--no-exit-on-missing-only-secrets` (exit code recorded). Results recorded in the PR body. If the stub cannot be made to work with bounded effort, record `unverified - other: <reason>` and rely on the 3.75.3 source plus O3. Never contacts Doppler.
- [ ] At merge time #14171's O3 checkbox is still unchecked (`gh issue view 14171 --json body`). If it is checked, file a "second git-data-host-replace" issue and change the Art. 30 marker and ledger text to name it instead of O5 before merging.
- [ ] Follow-up issues 1-3 filed (1 carries `Operator-authorizes:`, the skip label and the hold-in-plan instruction; 3 milestoned); the #7775 checklist item and the #14171 comment posted. PR body's first lines state what each merge-triggered workflow does (Research Insights table), then `Closes #13634` and the three follow-ups.

### Post-merge (operator; listed, not run by the agent)

Automation: not feasible for any item below because each is a production replace or a merge that
causes one, which only the operator authorizes (`hr-menu-option-ack-not-prod-write-auth`; the brief
forbids the agent from dispatching them).

- [ ] O3 on #14171 boots this render and its evidence shows the LUKS open passing with the bounded list (operator).
- [ ] O5 delivers the render to the production git-data host (operator).
- [ ] One operator-dispatched `inngest-host-replace` delivers the inngest render, preferably after follow-up 2's image pin bump (operator; tracked on follow-up 2).
- [ ] The registry follow-up merge is authorized by the operator (tracked on follow-up 1).

## Test Scenarios

- unit: given the tree after this PR, when the suite runs, then census `findings=0` and every acked site is present and non-compliant.
- unit: each Guard 1 mutation row 1-19 → RED with its specific reason; harness rows H2-H6 → GREEN; H1 → instrument self-test RED.
- unit: Guard 2 rows 1-3 → RED, row 4 → GREEN.
- integration: `git-data-runcmd-rehearsal.test.sh` stays green. It runs only the Doppler download block, not the `doppler run` lines, so it says nothing about the new flags; O3 is the only live proof.
- integration: `inngest-redis-luks.test.sh` extracts the LUKS block via the re-anchored awk start and asserts on it (non-empty).
- regression (#13634): restoring the pre-PR git-data LUKS line makes Guard 1 RED with a FINDING naming `cloud-init-git-data.yml` and `LUKSEOF`.

## Dependencies & Risks

- **Budget race (git-data, ≈36 B):** a sibling PR growing the render first eats the margin. Mitigation: re-measure after every rebase and on the enqueued head; `main-health-monitor` budget step catches a post-merge breach.
- **Fail-closed bound at O5:** only `GIT_DATA_LUKS_KEY` is listed, the Terraform-managed name the LUKS volume already depends on; O3 exercises the same render first.
- **Better Stack token rotation after a git-data birth:** the emitter keeps the baked copy until the next replace (CTO G1 known cost).
- **O3 ordering:** if O3 runs before merge, O3/O4 redo is required (gate binds the render hash); if O5 also ran, a second replace is needed (AC).
- **Doppler unreachable at first boot:** the call fails instead of using a cache — no cache exists on a fresh disk, so no regression. The inngest config-refresh unit loses its fallback read (follow-up 2).
- **Ack table abuse:** consistency-only anchor plus review (see Guard 1 Anchor), same as the sibling.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- Do not touch any path in `registry-host-replace-dispatch.yml`'s `on.push.paths` in this PR, even for a comment: the dispatcher's gate decides on the stripped render, but the path filter still wakes it and a stray byte change replaces the production registry host.
- gzip is non-monotonic on the git-data render (a longer line measured more headroom on the mirror); never infer headroom from raw byte deltas — run the budget script on the real tree.
- The new suite's `.py` / extensionless admission will surface `doppler run` text in helper scripts; classify each (fix, ack with issue, or reword), never widen EXCLUDED to make a finding disappear.
- Insert git-data flags AFTER `--config ${doppler_config_name}`; the A20 census anchors on that exact prefix.
- `--no-fallback` after the `--` separator is passed to the child, not to Doppler; the guard treats it as absent.
- The suite must not source the sibling suite (ADR-177 §A3: the runner sandboxes a single-file copy).
- `scripts/guard-vacuity-floor.test.sh` sweeps every tracked `*.test.sh` recursively: the new suite's
  anti-vacuity floors must not report through `fail()`, and it needs the accounting-conservation shape
  the sibling uses (instrument self-test + call-site case counter). Run that meta-guard before pushing.
- A literal heredoc opener (`<<'LUKSEOF'`) inside the new suite's needles can open a span in
  guard-vacuity-floor's heredoc blanker and hide the suite's tail floor (`inngest-redis-luks-loopback.test.sh`
  records this from #10228). Build such needles without a literal `<<'TAG'` opener.
- `inngest-redis-luks.test.sh` T1.16m pins the LUKS invocation "byte-identical … no `env -u`, nothing
  inserted". Update its literal to the new line and keep its purpose (refuse an `env -u` strip and a
  doubled invocation); do not weaken it to a regex.
- Never dispatch `git-data-host-replace`, `inngest-host-replace`, `registry-host-replace`, the rung-2 rehearsal, or any keyward command; comment on issues only.

## References

- Issue #13634; #13620 (named "Epic" in the brief; its title is the git-data tang/clevis unlock); #8620; ADR-341; ADR-190 (registry dispatch); ADR-198; ADR-177 §A3; ADR-252.
- `apps/web-platform/infra/doppler-injection-bound.test.sh` (matcher and ack pattern source).
- `.github/workflows/registry-host-replace-dispatch.yml`, `.github/workflows/apply-web-platform-infra.yml` (`inngest_host`, `inngest_host_replace`, `git_data_host_replace` jobs).
- `knowledge-base/project/specs/feat-one-shot-13634-doppler-no-fallback/decision-challenges.md` (rulings).

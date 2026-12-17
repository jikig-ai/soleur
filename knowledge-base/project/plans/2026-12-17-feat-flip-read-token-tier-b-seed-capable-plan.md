---
title: "feat(infra): D2-3 PR 1 — make the inngest flip-read token seed-capable in Tier B, withheld by default (Ref #12158)"
date: 2026-12-17
slug: feat-flip-read-token-tier-b-seed-capable
branch: feat-one-shot-12158-flip-read-tier-b
issue: 12158
closes: none
type: feat
priority: p1-high
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

<!-- iac-routing-ack: plan-phase-2-8-reviewed -->
<!-- Phase 2.8 review: soleur:engineering:infra:terraform-architect, 2026-12-17 — the one Doppler write
     (the Tier-B seed) must NOT be a Terraform doppler_secret: infra-privileged-environment.tf header and
     ADR-241 D3 forbid Terraform-held values in the Tier-B carrier. The token stays Terraform-minted; an
     owner-gated staged relay copies it. See ## Infrastructure (IaC). -->

## Enhancement Summary

**Deepened on:** 2026-12-17
**Sections enhanced:** 9 (Research Reconciliation, Phase 1, Phase 2, Phase 4 test spec, Phase 5 ADR entry, Encryption Posture, Guard Contract 1-4, Test Scenarios, Dependencies & Risks)
**Agents used:** code-claim verifier and citation/negative verifier (general-purpose), security-sentinel, test-design-reviewer, CTO (rulings E1, E2)

### Key Improvements
1. Seed-order check (D1) now covers every non-finished run status (`pending`/`waiting`/`requested` included), across all workflows, with ancestry checked by `git merge-base --is-ancestor` from a derivable PR 1 merge commit, and a list at its `-L` limit is inconclusive.
2. Relay secret handling is specified: `secrets download --no-file` piped into one process, sanitized names, Terraform read with `TF_LOG*`/`TF_CLI_ARGS*` unset, `DOPPLER_*` environ refusal and api-host/verify-tls check, set stderr to a 0600 temp file.
3. D12 amended (E2): value change between plan and apply is detected by a ledger `plan_value_hash` record, because the library's plan digest never hashes a value; the test pin is value-derived.
4. Alias refusal reference set widened to every stem-named key's value (E1), closing the homoglyph / split-stem rename gap without a loader-wide key-name refusal.
5. Test design: real-git fixture origin per row, strict G1b-shape stubs, `ifr.3` converted from a text pin to behaviour, Guard 1/2/3/4 rows split or added so each mutation reddens exactly one named row.

### New Considerations Discovered
- `dtf_refuse_input` is DTF-specific; there is no shared validator, so the new input gets its own `ifr_refuse_input`.
- The DTF state field is computed only on the `tier_b` notice; the deploy-channel notice and the legacy warning carry a fixed `withheld`.
- #14248 and #14284 also edit the suite-registration files, not only the C4 files.
- GitHub's 30-day re-run window plus the reviewer-less `infra-privileged` environment means an old Tier-B run can be re-run after the seed; recorded in ADR-241 and flagged by verify.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Checklist item 2 of #12158 (design step **D2-3**, epic #10390, Ref #9927): move delivery of the
read-only Doppler service token `doppler_service_token.inngest_flip_read` (Doppler token name
`inngest-ci-flip-read`, `access = "read"` on `soleur-inngest/prd`) from the repo-scoped secret
`DOPPLER_TOKEN_INNGEST_FLIP_READ` to Tier B: a key of the same name in the Doppler project
`soleur-infra-privileged/prd`, read only through the main-only `infra-privileged` environment by the
shared loader `.github/actions/infra-credentials`.

The token reads every key of `soleur-inngest/prd` (the Redis LUKS passphrase, the TLS key, the
Inngest signing and event keys), and any workflow on any pushed branch can resolve it today. ADR-241
D2 was accepted on 2026-12-17, which unblocks the move. D2-3 removes the **repo-wide secret delivery
path**; it does not remove the separate **Tier-A-readable Terraform state path** to the same token
(and to four sibling tokens on the same config, three of them write-capable), which planning found
and filed as #14331 (ADR-320 decision 3; CTO ruling G1).

**This plan delivers PR 1 only — the seed-capable state, with no change to what any job receives:**

1. **Loader withhold (the safety precondition for the seed).** `.github/actions/infra-credentials`
   withholds every key whose name contains the stem `INNGEST_FLIP_READ` (any case) from both export
   loops, and delivers the exact name `DOPPLER_TOKEN_INNGEST_FLIP_READ` only to a job that sets the new
   input `inngest-flip-read-token: true`. No job opts in in PR 1.
2. **A Terraform sensitive output** `inngest_flip_read_token` on the existing token resource.
3. **A durable owner-gated relay script** `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`
   (SOLEUR-GENERATED-OPERATOR-SCRIPT v2) that copies the output over stdin into
   `soleur-infra-privileged/prd`, and refuses to write until `main` and every live Tier-B run carry the
   withhold.
4. Tests, census rows, ADR-241 / ADR-282 / ADR-228 records, runbook sections, one C4 edge-prose fix.

**After merge**, the owner authorizes the seed (a production write — commands named below, never run
without the owner's explicit in-session go). **PR 2** (not in this change) opts
`inngest_host_replace` in, removes the two step-level `secrets.` bindings, and deletes
`github_actions_secret.doppler_token_inngest_flip_read`. PR 2 cannot be folded in: the seed must sit
between the two merges (CTO ruling R5).

## Research Reconciliation — Spec vs. Codebase

| Claim (source) | Reality on `origin/main` (0f011b2b1b) | Plan response |
|---|---|---|
| The consumer can read the seeded key from the loader's whole-project export with no loader change (stale 2026-11-17 run, ruling N2) | PR #14045 (closing #13696, merged 2026-12-13) added `/proc/self/environ` refusals of any non-empty `DOPPLER_*` name in **three** actions: the loader itself (exact-case allow-list `DOPPLER_TOKEN_TF_OPT_IN`/`DOPPLER_TOKEN_TF`), `mint-infra-app-token`, and `cf-tunnel-ssh-bridge`. The broad arm generic-exports every project key except GAR, `*CF_API_TOKEN_R2*`, `DOPPLER_TOKEN_TF`. Seeding under N2 would (a) hand a LUKS-key reader to every Tier-B job and (b) turn red every job that runs a refuser after the broad loader: `apply-github-infra.yml::apply` (mint), `cutover-inngest.yml::cutover` op=backup (narrow loader), and through the bridge `apply-web-platform-infra.yml::apply` (the per-merge apply), `::vector_redeliver`, `git-data-cutover.yml::cutover`, `apply-deploy-pipeline-fix.yml::apply` | N2 reversed (CTO R1): withheld by default + opt-in, landed in PR 1 **before** the seed; the relay refuses to seed until main and every live Tier-B run carry the withhold (R4, D1) |
| "PR 1 = Terraform publishes/seeds + loader change in the consuming workflow" (task brief) | The consumer (`inngest_host_replace`, at the `Preflight - inherited-done check` and `Pre-destroy interlocks` steps) reads `${{ secrets.DOPPLER_TOKEN_INNGEST_FLIP_READ }}` at step level and never reads through the loader | The loader change lands in PR 1; the consuming-workflow change (opt-in, dropping the two step bindings) is PR 2 (R2, R5) |
| "After the arm revoke the flip-read secret is the only repo-wide read path to the LUKS, TLS and signing keys" (#12158 item 2) | All five `doppler_service_token` resources on `soleur-inngest/prd` keep `.key` in `web-platform/terraform.tfstate` (bucket `soleur-terraform-state`), readable by the Tier-A pair in `prd_terraform`; `infra-validation.yml` job `plan` (pull_request, no environment) uses that pair and runs `terraform init` on the root | Premise corrected on #12158 (comment 2026-12-17) and in the ADR-241 entry; eviction tracked in #14331 (G1, G2) |
| Post-cutover `-replace` rotation burns the previously branch-reachable value (ruling N5) | A `-replace` writes the new key into the same Tier-A-readable state (ADR-320 Consequences) | N5 revised: folded into #14331, rotate and evict together; no standalone `-replace` (G1) |
| "D3 is not engaged" for inngest tokens (ADR-241 2026-11-13 entry; ADR-282 addendum) | ADR-241 D3 keeps web-platform-minted values out of the Tier-B carrier; the seed puts one there | The ADR-241 entry records a **D3 deviation, accepted until #14331 closes**; ADR-282 gets the same sentence (G3 amended by D13) |
| The relay lives in the spec dir (stale run; ADR-228 "one location") | D2-2's relay was moved by the ship-time KB archive and broke five test legs; `runbooks/inngest-server.md` (D2-2 dated note) still names the dead live path | Durable path beside the root (R4, F3), G1b precedent; ADR-228 deviation entry; fix the dead D2-2 pointer |
| `inngest-flip-read-token.tf` header: Tier-B delivery "rejected for now" | D2 accepted 2026-12-17 (ADR-241 Statuses table, D2 row) | Rewrite the header rationale in PR 1 |
| Landing D2-3 silences the 2027-01-08 alarm (implicit) | `scripts/followthroughs/arm-token-revisit-12229.sh` is notify-only and measures only the **arm** token's three members; 2027-01-08 is the date half of an owner revisit, not a hard deadline | D2-3 is the predecessor of D2-4 (revoke, owner-reserved), which silences it (devex F1) |

## Research Insights

**Premise validation (Phase 0.6).** #12158 OPEN; its 2026-11-17 comment records the two-PR shape and
"keep, pending D2-4". #12229 open; its probe goes loud daily from 2027-01-08. ADR-241 D2/D10
`accepted` 2026-12-17 (#14314, `0f011b2b1b`). D2-2 landed (866b08fd51, PR #12735). #13790
(DOPPLER_TOKEN_TF isolation) OPEN, blocked on Doppler's 10/10 project slots, so a dedicated narrow
project for this token is not available. New this session: #14331 (filed 2026-12-17, the ADR-320
state path), #14335 (filed 2026-12-17, withheld-name table refactor, CTO D15), and a correction
comment on #12158. Collision pre-check: #12158 → only this branch's draft PR #14328; #9927 → PR #9051
(codex web lifecycle, unrelated, acknowledged); #12229, #10390 → none. In-flight PRs: #14248 touches
`scripts/followthroughs/*`, `fresh-host-boot-trail.sh` and the suite-registration files
`scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`
(and `scripts/test-all.sh`); #14284 edits the same three registration files plus
`model.c4`/`model.likec4.json`; #14293 edits `model.c4`/`model.likec4.json` on other edges. Expect
rebase conflicts on the registration files and regenerate the C4 JSON after a rebase.

**Property List (Phase 0.6b).**
- P1. After PR 2, no repo-scoped secret delivers a credential that reads `soleur-inngest/prd`; its
  secret delivery path is main-only (D2). (The state path is #14331, out of scope.)
- P2. In CI, a copy of the token in `soleur-infra-privileged/prd` (under any key whose name carries
  the stem) reaches no Tier-B job except one that opted in by name. (Owner-side whole-config
  `doppler run` processes are a recorded residual, D14.)
- P3. Seeding the key changes nothing in any job until PR 2 opts the consumer in (no
  `doppler_cli_env_refused`, no new env name, no alias refusal).
- P4. The seed cannot happen before the withhold is on `main` and in every queued or running Tier-B run.
- P5. The Tier-B copy's equality with the live Terraform key is checkable without printing it, and
  its staleness after a key change has a named repair (re-run the relay).
- P6. The key is never printed, put on argv, or traced.
- P7. No Terraform resource writes into the Tier-B carrier project.

**Cut List (Phase 0.6b and plan review).**
- A separate narrow Doppler project for the token → P2 → covered by the opt-in withhold in the
  existing project; also blocked by #13790's slot limit.
- A Terraform `doppler_secret` writing the Tier-B copy → P3/P4 → forbidden by
  `infra-privileged-environment.tf` and ADR-241 D3 (T1).
- A CI sha256 staleness gate like D2-2's `write_token_stale` → P5 → covered by the relay's verify
  stage plus the consumer's existing fail-closed `check_names` (R8).
- An empty pre-split export of the name in every job (GAR shape) → no property (F2).
- An allow-list entry for the name in any of the three refusers → switches off the tripwire (R3, F1).
- Re-minting only this token outside Terraform in PR 1 → closes no path while siblings stay in state (G1) → #14331.
- Per-arm opt-in verdicts → no stand-in exists, an empty value fails closed (D5).
- A second-refuser simulation row and a row-count anti-vacuity row → implied by ifr.1/ifr.2 and by the
  suite's `MIN_ASSERTIONS` floor (D6, D7).
- Lockstep comments in the mint and bridge actions → both already carry one (D8).
- A Doppler write-access probe in preflight → a names-only read proves read only; the set fails loud (D3).
- A green-push-apply check in verify → can skip the bridge; replaced by the state-field check (D2).
- An `unseed` relay stage → a revert deletes the relay too; the removal command lives in ADR-241 (D10).
- A new census guard for "no Terraform write into Tier B" → the existing G6c matcher is widened instead (D4).

**Value-proposition measurement (0.6c):** not applicable — the justification is exposure reduction,
not cost.

**Relevant files (content anchors):**
- `apps/web-platform/infra/inngest-flip-read-token.tf` — `resource "doppler_service_token" "inngest_flip_read"`, `resource "github_actions_secret" "doppler_token_inngest_flip_read"`.
- `apps/web-platform/infra/inngest-arm-write-token.tf` — `output "inngest_cutover_write_token"` (sensitive output precedent).
- `apps/web-platform/infra/infra-privileged-environment.tf` — header: "A `doppler_secret` or a `doppler_service_token` resource in this file would silently undo #8209".
- `.github/actions/infra-credentials/action.yml` — env refusal (`case "$_k" in DOPPLER_TOKEN_TF_OPT_IN|DOPPLER_TOKEN_TF`), `readonly GAR_NAME`, `export_pair()`, `readonly DTF_NAME`, `unknown_doppler_keys()`, the two export-loop skips (`[[ "${k^^}" == "$DTF_NAME" ]] && continue` and the R2 stem skip), `dtf_refuse_input`, the `dtf_aliased` block, `doppler_token_tf_absent`, the three notice lines (`tier_b`, `tier_b_deploy_channel`, legacy warning) carrying the DTF state field.
- `.github/actions/infra-credentials/infra-credentials.test.sh` — `dtf.*`, `dc3`/`dc4`, `8.*`, `an.5`/`an.6` rows; `MIN_ASSERTIONS=552`.
- `tests/scripts/test-infra-privileged-tier-census.sh` — `DTF_OPTIN_EXPECTED` (G8c), G8d derivation, `G8_OPTIN_KEYS`, `g8b_want = set(R2_OPTIN_EXPECTED) | set(G6_OPTIN_EXPECTED) | set(DTF_OPTIN_EXPECTED)`, G6c matcher (`G6_PROJECT_LIT`/`G6_PROJECT_ADDR`), `CENSUS_ROWS=65`, `MUTANT_FLOOR=349`, `FLOOR=893`.
- `.github/workflows/apply-web-platform-infra.yml` — job `inngest_host_replace` (PR 2 only); `concurrency` with `cancel-in-progress: false`; `-target=doppler_service_token.inngest_flip_read` in job `apply` (unchanged in PR 1); bridge step gated by `steps.ssh_token_gate.outputs.ssh_apply_skip`.
- `.github/workflows/scheduled-terraform-drift.yml` — runs in `environment: infra-privileged` and calls the loader; dispatched twice daily (`cron-terraform-drift.ts`, `0 6,18`). The post-PR-1 and post-seed evidence source (D1, D2).
- `scripts/lib/doppler-read.sh` `tfapply` (`doppler run --preserve-env -p soleur-infra-privileged -c prd --name-transformer tf-var`, used by `break-glass-apply.sh`), `apps/web-platform/scripts/bootstrap-live-verify.sh`, recipes in `infra/github/README.md` — owner-side whole-config exports (D14 residual).
- `tests/scripts/lib/break-glass-git-data-gate.sh` — classifies `output_changes`; a targeted break-glass plan omits outputs whose dependencies are untargeted, and after the merge apply this output is a no-op.
- `knowledge-base/project/specs/archive/20261113-090857-feat-one-shot-9927-d2-2-new-write-path/relay-inngest-write-token.sh` — v2 relay precedent.
- `apps/web-platform/infra/scripts/g1b-ssh-trio-bootstrap.sh` + `.test.sh` — durable v2 script precedent (test listed in `scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES`; library resolved as `${REPO_ROOT}/plugins/soleur/scripts/lib/operator-script.sh`).
- `plugins/soleur/scripts/lib/operator-script.sh` — v2 library: `--list` prints only `SOLEUR_BOOTSTRAP_STAGE_DECL` lines; a write stage run without `--apply` prints a `SOLEUR_BOOTSTRAP_PLAN … digest=` line and the exact apply command.
- Stale run (read-only reference): `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9927-d2-3-flip-read-tier-b` — `relay-inngest-flip-read-token.sh` (581 lines), `tests/scripts/test-relay-inngest-flip-read-token-12158.sh` (text pins), TF header rewrite. Port it; its library path, spec-dir references and `read_verify` digest-prefix print are wrong.

**Seed command shape (runbook `infra-credential-tiers-8209.md`, O2 and R2 rows):** value on stdin only,
`printf '%s' "$v" | doppler secrets set "$k" -p soleur-infra-privileged -c prd --silent >/dev/null`,
verified by a separate names-only read. A PreToolUse hook blocks any Doppler set or delete without
`>/dev/null`.

**Institutional learnings applied:**
- `2026-10-01-an-operator-script-that-needs-a-terminal-cannot-serve-a-user-without-one.md` — staged, individually addressable stages; each stage re-proves its own preconditions.
- `2026-10-01-a-bootstrap-stage-trusted-its-own-marker-…md` — a done-marker only after the store and its listing check succeed; an unreadable list is INCONCLUSIVE and stops the stage.
- `2026-12-14-composite-environ-allowlist-must-permit-prior-loader-exports.md` — the same refusal class, hit by DTF; why this plan withholds rather than allow-lists.
- `2026-12-01-a-narrower-credential-load-inherited-a-gate-that-needed-the-broad-one.md` — a new load mode inherits every fail-closed gate on the shared loader.
- `workflow-patterns/2026-11-07-a-cleanup-pr-owes-its-counts-to-the-merged-tree-…md`, `integration-issues/2026-09-27-a-retirement-census-by-name-missed-…md` — PR 2 keeps the `-target` leg + `INTENDED_DESTROYS` through exactly one apply (N3).
- `workflow-patterns/2026-12-15-subprocessors-parity-guard-and-shard-registration.md`, `2026-11-09-testall-run-suite-registration-window.md` (learnings root) — new-suite registration.
- `2026-11-06-a-green-push-run-is-not-guard-1-evidence-and-a-probe-regex-must-meet-the-real-file-shapes.md` — guard regexes must meet the real file shapes; a green run is not evidence (D2).
- `security-issues/2026-05-25-terraform-show-json-leaks-sensitive-variables-into-fixtures.md` — never capture `terraform output`/`show -json` into fixtures; tests synthesize token-shaped values.

**Conventions engaged:** `hr-menu-option-ack-not-prod-write-auth` (the seed needs the owner's
explicit go), `hr-all-infrastructure-provisioning-servers` (Terraform mints; the relay only copies,
Phase 2.8 reviewed), `hr-dispatch-async-must-arm-watch` (post-merge watch), `cq-write-failing-tests-before`,
`cq-test-fixtures-synthesized-only`, `cq-cite-content-anchor-not-line-number`,
`hr-technical-fork-is-not-an-operator-question` (every fork ruled by the CTO agent;
`decision-challenges.md`), `wg-when-deferring-a-capability-create-a` (#14331, #14335).

## Technical Approach

### Phase 0 — Preconditions (read-only, at work start)

- `git fetch origin main`; on `origin/main` re-confirm the generic-loop skip set is still GAR / R2
  stem / DTF, and that `inngest_host_replace` still calls the loader once and no bridge or mint step.
- Refuser census, keyed on the verdict, repo-wide: `git grep -n 'doppler_cli_env_refused' -- ':!knowledge-base'`
  must list exactly the three known refusers (plus their tests); a fourth means re-plan.
- Output-inventory check: `git grep -n 'output_changes' -- ':!*.json' ':!knowledge-base'` and classify
  each hit against a new root output (known today: `break-glass-git-data-gate.sh` and its test
  fixtures; a targeted break-glass plan omits this output, and after the merge apply it is a no-op).

### Phase 1 — Failing tests first (`cq-write-failing-tests-before`)

1. `.github/actions/infra-credentials/infra-credentials.test.sh` — new `ifr.*` rows mirroring `dtf.*`
   (synthesized `dp.st.`-shaped values only):
   - `ifr.0` input validation via the new sibling `ifr_refuse_input` (same `case` shape as `dtf_refuse_input`): anything but exactly `true`/`false` → `verdict=inngest_flip_read_token_input_invalid`, nothing read.
   - `ifr.1` not opted, Tier-B payload holds `DOPPLER_TOKEN_INNGEST_FLIP_READ`: `$GITHUB_ENV` has **no** line for the name, **no** `TF_VAR_doppler_token_inngest_flip_read`; the generic export count excludes it; the `exporting DOPPLER_-prefixed keys` notice is **present** (the fixture carries a non-meta control key such as `DOPPLER_TOKEN_SYNTH_OTHER`, because the notice is only emitted for a non-empty list), lists the control and does not list the flip-read name; unrelated keys ARE exported (non-vacuity); the state field reads `inngest_flip_read_token=withheld`.
   - `ifr.2` stem and case: lower-case, mixed-case, `…_NEXT` and `…_OLD` spellings with **different** values, in the broad loop and in the narrow deploy-channel loop — none exported (D9); plus a case where the canonical key is absent and only `…_NEXT` is present (the stem skip works without the canonical name).
   - `ifr.3` skip-set parity **as behaviour**, not a text pin (D15): one payload carrying all four withheld families (GAR, the R2 stem, DTF, flip-read), each in canonical, lower-case and `_NEXT` spellings with distinct values, plus a control key, run through both the broad and the narrow arm; the set of withheld names is identical on both arms and the control is exported on both.
   - `ifr.4` opted in, Tier-B arm, key present: exactly one plain-name line, no `TF_VAR_` twin, the `::add-mask::` line for the value appears on stdout **before** the `$GITHUB_ENV` write; state field `delivered`.
   - `ifr.4b` opted in, value multi-line or not `_bearer_ok`-shaped → `verdict=inngest_flip_read_token_malformed`, zero lines written for the name.
   - `ifr.5` opted in, key absent: `verdict=inngest_flip_read_token_absent`, exit 1, and `$GITHUB_ENV` holds none of the fixture's own project key names (refusal sits before the generic export; the fixture carries at least one unrelated project key, and the stand-in pairs written before the arm split are not counted).
   - `ifr.6` opted in on the legacy arm: the same not-delivered refusal (D5).
   - `ifr.6b` opted in on the narrow deploy-channel arm: the same refusal (the analogue of `dtf.6`).
   - `ifr.7` alias: another Tier-B key holds the same value (also with a trailing newline) → `verdict=inngest_flip_read_token_aliased`, opted or not, with none of the fixture's project key names written. The reference set is the value of **every** key whose upper-cased name contains `IFR_STEM`, trailing newlines stripped and empty values dropped, built like the existing `r2_aliased` block (E1).
   - `ifr.7b` canonical key absent, a `…_NEXT` key's value copied under a non-stem name (for example `INNGEST_FLIPREAD`) → aliased.
   - `ifr.8` environ tripwire: `DOPPLER_TOKEN_INNGEST_FLIP_READ` (and a lower-case spelling) in the loader's own environment → `verdict=doppler_cli_env_refused`, so a later widening of the exact-case allow-list reddens.
   - State field: computed `absent` (key not in payload) / `withheld` / `delivered` on the `tier_b` notice; the fixed `withheld` on the `tier_b_deploy_channel` notice and the legacy `::warning` line (mirrors `doppler_token_tf=`).
   - The opt-in environment variable is `INNGEST_FLIP_READ_OPT_IN` (never `DOPPLER_`-prefixed), pinned so the loader's own environ refusal cannot fire on it.
   - Raise `MIN_ASSERTIONS` by the exact count of new assertions, with a dated provenance comment (D7).
2. `tests/scripts/test-infra-privileged-tier-census.sh`:
   - Opt-in map as a data change reusing the DTF derivation: `IFR_OPTIN_EXPECTED` (**empty** in PR 1),
     the key added to `G8_OPTIN_KEYS`, and `IFR_OPTIN_EXPECTED` added to `g8b_want`; a non-literal value is RED.
   - Widen the G6c matcher (D4) with an infra-privileged literal/address pair — `"soleur-infra-privileged"`,
     `doppler_project.infra_privileged`, `doppler_environment.infra_privileged_prd` — so a
     `doppler_secret` or `doppler_service_token` targeting the Tier-B project in any root is RED.
   - Set `CENSUS_ROWS` to the exact measured count, and bump `MUTANT_FLOOR` and `FLOOR` to their exact
     measured values, each with a dated provenance clause; add the matching mutant blocks.
3. `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh` — port of the stale run's
   pins, re-pathed, plus:
   - library resolved from the repo root (G1b shape), never spec-relative;
   - **fixtures:** each case builds a real `git init --bare origin.git` plus a clone, with real `git`
     (no stub) under `GIT_CONFIG_GLOBAL=/dev/null`; the SUT and its library are copied into the clone
     at the same relative path (no env var redirects the repo — an operator could set it and skip the
     check); the clone's worktree `action.yml` always carries both skips while the fixture origin's
     `main` varies per row; run head SHAs are real commits in the fixture repo;
   - **stubs** follow the strict G1b shape (`g1b-ssh-trio-bootstrap.test.sh` stub block): exact argv
     per modelled call, `exit 64` plus a refusal log for anything else, and a final "zero unmodelled
     stub calls" assertion. `gh` models `run list` (`--branch main`, one `--status` per call, `-L`,
     `--json headSha,…`) and the per-job log read; `doppler run` checks `-p soleur -c prd_terraform`
     then runs its `--` tail; `terraform` models only `version`, the init probe and
     `output -no-color -raw inngest_flip_read_token` (`-json` refused); `doppler secrets set` records
     stdin, and the synthesized value never appears in the argv log, stdout or stderr;
   - seed-order check (D1), run in preflight, in the write stage's plan run and again in its `--apply`
     run: after `git fetch origin main` (failure → INCONCLUSIVE → refuse),
     `git show origin/main:.github/actions/infra-credentials/action.yml` has the IFR stem skip exactly
     twice, the `IFR_NAME` literal and the `unknown_doppler_keys` exclusion (code lines, not comments —
     a text pin that fails safe after a refactor but proves no behaviour; the loader suite owns the
     behaviour). The PR 1 merge commit is the first commit on `origin/main` adding the
     `readonly IFR_STEM=` line (`git log --reverse -S 'readonly IFR_STEM=' --format=%H origin/main --
     .github/actions/infra-credentials/action.yml`, first line); none → refuse. Then, for each status in
     `queued`, `in_progress`, `pending`, `waiting`, `requested` (queried separately, across **all**
     workflows, `--branch main`), every run's `headSha` must descend from that commit
     (`git merge-base --is-ancestor`); a `headSha` the clone does not hold, a `gh` failure or a list at
     its `-L` limit is INCONCLUSIVE → refuse. Finally the newest finished run of a loader-calling
     workflow on `main` logged the anchored `::notice title=infra-privileged::` line carrying
     `inngest_flip_read_token=`;
   - each refusal sentence names the next action (for example "PR 1 is not on main yet: merge it, wait
     for the next Tier-B run, then re-run preflight");
   - preflight verdicts, each with a one-line fix: terraform missing or wrong version; root not
     initialised; Doppler identity cannot read `soleur/prd_terraform`; output empty ("the merge apply has
     not recorded the output: check the latest push apply of `apply-web-platform-infra.yml`"); value
     not matching `^dp\.st\.`. `terraform output -json` is never used;
   - write stage: the alias read is `doppler secrets download --no-file --format json -p
     soleur-infra-privileged -c prd 2>/dev/null` piped straight into one comparison process (never
     `jq --arg` or argv with a value, never `export`, no variable outliving the pipe, `ulimit -c 0`,
     the shape check first with jq's stderr discarded); normalised exactly as the loader's alias block
     (`sub("\n+$";"")`), excluding only the exact target key; a match refuses and prints alias key names
     only, sanitized through `tr -c 'A-Za-z0-9_\n' '?'` (D11). The same read prints, as a notice that
     refuses nothing, the sanitized names failing `^[A-Za-z0-9_]+$` (input for #14335, E1).
     present+equal → no-op done; present+unequal → overwrite; INCONCLUSIVE listing after the write →
     prints the exact re-run command; a failed set (stderr to a mode-0600 temp file, never echoed) maps
     to a named refusal sentence (D3);
   - **value-change detection (D12 as amended by E2):** the plan run writes
     `{event:"plan_value_hash", plan_digest, sha256}` to `bootstrap-runs.jsonl` through the library's
     `soleur_approval_sha256`, reads it back and refuses to print a plan if the record is missing (the
     library's ledger write does not fail the run); `--apply` takes the newest record for its plan digest,
     recomputes, and refuses on a missing record or a mismatch. IMPACT / ROLLBACK stay the static
     `# SOLEUR-STAGE` text. Test pin: with a synthesized value, stdout and stderr contain no 12-character
     window of its sha256, sha1 or md5 nor of the value itself, and every 12+ hex run sits in one of the
     library's `digest=`, `approval_digest=` or `--plan-digest` fields;
   - verify prints only `equal`/`unequal` (never a digest). Evidence comes from the loader step's log
     only (`gh run view <id> --log --job <loader-job-id>` into a mode-0600 `mktemp` file removed by the
     trap) of the first finished run on `main` started after the key appeared (the ledger's done-marker
     time). `confirmed` needs all four: the anchored `::notice title=infra-privileged::` line carrying
     `inngest_flip_read_token=withheld`; the exporting-keys notice line present and lacking the stem; a
     `headSha` descending from the PR 1 merge; a start after the done-marker. Any line missing →
     INCONCLUSIVE, never `confirmed`; no such run → `pending`; a post-seed run with `run_attempt > 1` on a
     pre-PR-1 head, or a confirmed-negative log → the key-removal sentence (D2). Verdicts only, never log
     lines;
   - environment hygiene: the relay refuses any non-empty `DOPPLER_*` variable and requires the scoped
     `doppler configure get api-host --plain` to be `https://api.doppler.com` and `verify-tls` not false
     (rows: `DOPPLER_API_HOST` or `DOPPLER_VERIFY_TLS` set → refused before any Doppler call); the
     output read is `doppler run -p soleur -c prd_terraform -- env -u TF_LOG -u TF_LOG_CORE -u
     TF_LOG_PROVIDER -u TF_LOG_PATH -u TF_CLI_ARGS -u TF_CLI_ARGS_output terraform output -no-color -raw
     inngest_flip_read_token 2>/dev/null`, captured in a `local` and unset after hashing (whether
     `doppler run` should also take `--no-fallback` is checked against `doppler run --help` at work time);
   - delivery `| doppler secrets set "$TIERB_SECRET" -p "$TIERB_PROJECT" -c "$TIERB_CONFIG" --silent >/dev/null` (stderr per the D3 bullet above);
   - xtrace refusal (exit 78); `--list` static, three `SOLEUR_BOOTSTRAP_STAGE_DECL` lines in order `preflight,relay-tierb-secret,verify`.

### Phase 2 — Loader change (`.github/actions/infra-credentials/action.yml`)

- New input `inngest-flip-read-token` (default `"false"`), described in the `doppler-token-tf` voice;
  bound into the load step as `INNGEST_FLIP_READ_OPT_IN` and validated by a new sibling refuse function
  `ifr_refuse_input` in the same `case "${INNGEST_FLIP_READ_OPT_IN:-}" in true|false) ;; *) ifr_refuse_input ;; esac`
  shape as `dtf_refuse_input` / `r2_refuse_input` / `gar_refuse_input` (there is no shared validator).
- `readonly IFR_NAME="DOPPLER_TOKEN_INNGEST_FLIP_READ"` and `readonly IFR_STEM="INNGEST_FLIP_READ"`
  beside `DTF_NAME`.
- `[[ "${k^^}" == *"$IFR_STEM"* ]] && continue` in **both** export loops (broad and narrow), and the
  same stem in the `unknown_doppler_keys` exclusion (D9).
- Alias refusal for the new name built like the existing `r2_aliased` block (E1): the reference set is
  the value of every key whose upper-cased name contains `IFR_STEM` (trailing newlines stripped, empty
  dropped), and any non-stem key holding one of them is refused with
  `verdict=inngest_flip_read_token_aliased` and its name sanitized. `dtf_aliased` keeps its exact-name
  reference; share the jq helper between them rather than copying it. Key-name character refusal is
  not added to the loader (E1; deferred to #14335 with the relay's names notice as input).
- Opt-in delivery on the Tier-B arm only, with a single-name heredoc writer, **not** `export_pair`
  (which also writes a `TF_VAR_` twin) (F2). The writer sits after the Tier-B `::add-mask::` loop,
  reads `.[$IFR_NAME]` by the literal name only, refuses unless `_bearer_ok` passes
  (`verdict=inngest_flip_read_token_malformed`, nothing written), and uses a delimiter
  `SOLEUR_EOF_$(openssl rand -hex 12)` with a length check. Absent → refuse; opted in on any other arm →
  the same not-delivered refusal (D5). Both refusals and the alias refusal sit **before** the generic
  export.
- State field mirroring DTF: `inngest_flip_read_token=absent|withheld|delivered` (computed) on the
  `tier_b` notice; a fixed `inngest_flip_read_token=withheld` on the `tier_b_deploy_channel` notice and
  on the legacy-arm `::warning` line.
- Update the PR #14045 coupling comment to name the three refusers and the choice: the name is
  deliberately **not** allow-listed; a broken withhold must turn the per-merge apply red. The mint and
  bridge actions are not edited (D8).
- PR 1 does not edit any workflow (no ADR-231 byte-budget engagement).

### Phase 3 — Terraform (`apps/web-platform/infra/inngest-flip-read-token.tf`)

- Add `output "inngest_flip_read_token"` with `value = doppler_service_token.inngest_flip_read.key` and
  `sensitive = true`; comment: read only by the relay; the value already sits in state as `.key`, so
  the output adds no new state exposure (that exposure is #14331); outputs are not `-target`able and
  the existing `-target=doppler_service_token.inngest_flip_read` lets the targeted merge plan record it.
- Rewrite the header paragraph that calls Tier-B delivery "rejected for now": D2 accepted 2026-12-17,
  D2-3 makes it the delivery path, the repo secret stays live until PR 2.
- Rotation paragraph: after the seed, a key change leaves the Tier-B copy stale — re-run the relay;
  between the seed and PR 2 a stale copy breaks nothing (the consumer still reads the repo secret), so
  PR 2's entry gate re-checks equality (D16); rotation itself waits for #14331 (G1).
- The two resources are untouched (the `inngest-host-replace-preflight.test.sh` `tf_viol` pins hold
  them).

### Phase 4 — Relay script (`apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`)

SOLEUR-GENERATED-OPERATOR-SCRIPT v2, three stages:

| Stage | Class | Does |
|---|---|---|
| `preflight` | read | xtrace refusal; tool and init checks with named verdicts; the D1 seed-order check; `terraform output -raw inngest_flip_read_token` under `doppler run -p soleur -c prd_terraform` is non-empty and `dp.st.`-shaped (hash in-process only); names-only read of `soleur-infra-privileged/prd` (present/absent) |
| `relay-tierb-secret` | write | re-runs the D1 check and the output read; alias comparison (D11); idempotency states (D12); pipes the value on stdin into `DOPPLER_TOKEN_INNGEST_FLIP_READ` with `--silent >/dev/null`; done-marker only after a names-only listing shows the key |
| `verify` | read | sha256(Tier-B value) vs sha256(Terraform output), in-process, prints `equal`/`unequal`; post-seed evidence from the first finished Tier-B run on `main` (D2): `confirmed`, `pending`, or the key-removal sentence |

The ledger `bootstrap-runs.jsonl` and `.env` beside the script must be `.gitignore`-covered (checked
with `git check-ignore`). Registration is decided by running each owning guard, not by analogy: the
infra runner glob for `apps/web-platform/infra/scripts/*.test.sh`; `scripts/lint-orphan-test-suites.sh`;
`scripts/guard-vacuity-floor.test.sh` `PROMOTED_FILES` (G1b's test is listed);
`scripts/suite-durations.tsv` / `scripts/suite-shard-legs.tsv`; `scripts/lib/test-affected-paths.sh`
edges; `.claude/hooks/grep-q-pipe-guard.test.sh` per-script Doppler-set ratchet;
`operator-agent-runnable.test.sh` (finds v2 scripts repo-wide).

### Phase 5 — Records (ADR / runbook / C4 / issues)

- **ADR-241** Amendment log entry `### 2026-12-17 (#12158, #9927 step D2-3 PR 1): the inngest flip-read token is withheld by default and seed-capable in Tier B` — no status change. Contents:
  - the fourth withheld name (stem match) and its verdicts; the seed order (withhold → seed → PR 2);
  - **D3 deviation, accepted until #14331 closes** (appended; earlier text untouched) (D13);
  - **after the seed, forward-fix only**: before any revert of PR 1, delete the Tier-B key with the
    non-interactive Doppler delete (`--yes`, output to `/dev/null`), then confirm with a names-only
    read (D10) — this entry is the record a revert does not remove;
  - the one-hop residual (once seeded, `DOPPLER_TOKEN_INFRA_PRIVILEGED` reaches `soleur-inngest/prd`
    in one hop, today two via DTF — #13790 must move this key too) (R9);
  - the owner-side residual: whole-config `doppler run --name-transformer tf-var` processes
    (`scripts/lib/doppler-read.sh` `tfapply`, `bootstrap-live-verify.sh`, `infra/github/README.md`
    recipes) carry a `TF_VAR_` copy that no Terraform variable consumes (D14);
  - the state-path correction (residual R2 still covers this token; #14331) (G1); N5 revised (G1);
  - the rename residual: a privileged Doppler writer who renames the token and leaves no stem-named
    original defeats the value-level alias check; that writer already holds every Tier-B value (E1);
  - the re-run horizon: GitHub re-runs a run for 30 days and `infra-privileged` has no reviewers, so a
    pre-PR-1 run must not be re-run for 30 days after the seed; verify flags one.
- **ADR-282** addendum dated note: the LUKS-passphrase reader set grows at the seed (Tier-B holders)
  and shrinks at PR 2; the same D3-deviation sentence; the consumer and "not engaged" rows are edited
  in PR 2.
- **ADR-228** start an `## Amendment log`: a standing relay re-run on every rotation lives beside the
  root it serves (`apps/<app>/infra/scripts/`); cites G1b as the earlier unrecorded instance (F3). A
  one-line pointer under "Where the artifact lives" in `plugins/soleur/skills/operator-bootstrap/SKILL.md`
  (body only, not `description:`).
- **Runbook `infra-credential-tiers-8209.md`**: section "Inngest flip-read token: withheld by default
  (#12158)": verdicts, opt-in map, seed and re-seed via the relay, the never-re-run-a-pre-PR-1-run rule
  (D1), the revert rule and key-removal command (D10), and the removal order if a post-seed run is red
  (remove the key → dispatch a fresh run → fix forward → re-seed → verify). Consumer-inventory row.
- **Runbook `inngest-server.md`**: fix the dead D2-2 relay pointer (point at the archived path); dated
  note on the Tier-B copy and the relay re-run after any key change; no standalone rotation (#14331).
- **C4**: the `github -> doppler "Tier-B Terraform credentials …"` edge enumerates the loader's withheld
  names, which PR 1 falsifies — add the flip-read withhold; regenerate `model.likec4.json` (R7b). The
  `github -> doppler "CI credentials into the ISOLATED soleur-inngest/prd project …"` edge changes in
  PR 2 (R7).
- Comment on #13790 (DTF isolation must move this key too). #12158's premise correction, #14331 and
  #14335 were posted or filed during planning (2026-12-17).

### What the PR 1 merge does to production

Derived from every workflow whose `on.push.paths` matches the diff:

| Workflow | Fires on | Effect |
|---|---|---|
| `apply-web-platform-infra.yml` | `apps/web-platform/infra/**` | Targeted plan/apply; records the new root output; no resource change |
| `infra-validation.yml` | `apps/*/infra/**` | Validation only |
| `mint-inngest-bootstrap-tag.yml` | `apps/web-platform/infra/inngest*` | Its decide step re-runs; the `.tf` is not a `cp`-staged image carrier, so it is expected to report no mint (confirm from the decide script at work time) |
| `web-platform-release.yml` | `apps/web-platform/**`, `plugins/soleur/**` | Cuts a Web Platform release and redeploys an app image with no runtime code change |
| `version-bump-and-release.yml`, `codex-marketplace.yml`, `deploy-docs.yml` | `plugins/soleur/**` (the SKILL.md pointer) | Routine plugin version bump, marketplace and docs publish |

No job receives a new credential. The PR body's first line states this.

### Post-merge — the owner seed (production write, owner-gated)

Not executed by this PR. After PR 1 merges, the agent arms a watch on the merge's push apply
(`gh run watch <run-id> --exit-status` on the `apply-web-platform-infra.yml` push run for the merge
commit), and posts the commands below as a #12158 comment. It runs `--list`, `preflight` and the write
stage's plan run, relays the printed IMPACT and ROLLBACK lines, and runs the printed apply command
**only on the owner's explicit in-session go**. The owner's decision is one sentence: "Copy the
flip-read key into the privileged vault; no job changes until PR 2."

```bash
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --list
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage preflight
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage relay-tierb-secret
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage relay-tierb-secret --apply --plan-digest <digest printed by the previous command>
bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --stage verify
```

The relay test pins that these lines match what the v2 library emits. Preconditions: a fresh `main`
checkout with the web-platform root initialised (preflight names the fix if not). `verify` is re-run
after the next Tier-B run on `main` (the twice-daily drift run) to turn `pending` into `confirmed`.
Seed timing relative to PR 2 is the owner's call (S3: the CPO recommends seeding when PR 2 is ready
and recording the window on #12158).

### PR 2 scope (recorded, built later; tracked by #12158 item 2)

Entry gate (D16): a verify `equal` plus an observed `withheld` state, both recorded on #12158. Then:
opt `inngest_host_replace` in (`inngest-flip-read-token: true`; `IFR_OPTIN_EXPECTED` gains that one
job); remove both step-level `DOPPLER_TOKEN_INNGEST_FLIP_READ: ${{ secrets.… }}` bindings; delete
`github_actions_secret.doppler_token_inngest_flip_read`, keeping its `-target` leg through the destroy
apply plus an `INTENDED_DESTROYS["apps/web-platform/infra"]` entry (N3), with a fast-follow dropping
the leg; re-point the `inngest-host-replace-preflight.test.sh` reader pins and the
`terraform-target-parity.test.ts` I1 env pin; census N4 comment; ADR-282 rows; `inngest-server.md`
repair lines; the ISOLATED-project C4 edge; the empty-token message says "re-run the relay". Then D2-4
(arm revoke, owner-reserved). Rotation of this token goes with #14331, not before.

## Files to Edit

- `apps/web-platform/infra/inngest-flip-read-token.tf`
- `.github/actions/infra-credentials/action.yml`
- `.github/actions/infra-credentials/infra-credentials.test.sh`
- `tests/scripts/test-infra-privileged-tier-census.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-241-terraform-credentials-are-tiered-main-only-environment-secrets.md`
- `knowledge-base/engineering/architecture/decisions/ADR-282-sole-copy-luks-volume-protection-set.md`
- `knowledge-base/engineering/architecture/decisions/ADR-228-generated-operator-scripts-are-non-interactive-by-default.md`
- `plugins/soleur/skills/operator-bootstrap/SKILL.md` (body pointer only)
- `knowledge-base/engineering/operations/runbooks/infra-credential-tiers-8209.md`
- `knowledge-base/engineering/operations/runbooks/inngest-server.md`
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated)
- Registration files as their owning guards demand: `scripts/guard-vacuity-floor.test.sh`,
  `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `scripts/lib/test-affected-paths.sh`,
  `.claude/hooks/grep-q-pipe-guard.test.sh`

## Files to Create

- `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` (mode 0755)
- `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`

## Open Code-Review Overlap

None — 106 open `code-review` issues checked against every path above; no body names any of them.

## Alternative Approaches Considered

| Alternative | Verdict |
|---|---|
| Whole-project generic export (N2) | Rejected (R1): the leak itself, and it reddens every job with a later refuser |
| Permanent skip + a targeted `doppler secrets get` in the consumer step with `DOPPLER_TOKEN_INFRA_PRIVILEGED` | Rejected (R1): puts the whole-project token in a consumer step |
| An `infra-privileged` **environment** secret via `gh secret set --env` (D2-2 shape) | Not chosen: the recorded design and the ask name `soleur-infra-privileged/prd`; one Tier-B carrier |
| A dedicated narrow Doppler project | Blocked by the 10/10 project slots (#13790) |
| A Terraform `doppler_secret` for the Tier-B copy | Rejected (T1): forbidden by `infra-privileged-environment.tf` and ADR-241 D3 |
| A non-`DOPPLER_` key name, or an allow-list entry | Rejected (R3, F1): loses the fail-loud tripwire |
| Re-mint this token outside Terraform now (ADR-320 2a) | Deferred to #14331 (G1): closes nothing while four siblings stay in state |
| Fold PR 2 into this change | Rejected (R5): the seed must sit between the merges |
| A withheld-name table refactor in the loader | Deferred to #14335 (D15) |

## User-Brand Impact

- **If this lands broken, the user experiences:** a broken loader turns every Tier-B job red,
  including the per-merge infrastructure apply, so infrastructure fixes for a live user outage are
  blocked until the key is removed or the change is fixed forward; after PR 2, a broken host-replace
  preflight would block the Inngest-host recovery path while users' scheduled agent work is down.
- **If this leaks, the user's workflow data is exposed via:** a leaked flip-read token reads the
  Inngest Redis LUKS passphrase, TLS key and signing/event keys. With the passphrase and any copy of
  the Redis volume (snapshot, backup, detached disk), a holder decrypts users' queued event payloads at
  rest; the signing key lets a holder forge Inngest calls into functions that act on users'
  workspaces; the event key lets a holder inject events. Leak vectors this change adds or guards: the
  relay echoing or tracing the key; a `TF_VAR_` twin or generic export handing it to every Tier-B job;
  the seed landing before the withhold reaches every running job; a revert of PR 1 after the seed; a
  re-run, after the seed, of a Tier-B run whose head predates PR 1 (GitHub allows re-runs for 30 days and
  `infra-privileged` has no reviewers, and the re-run uses its own commit's loader, which exports the key
  generically to every later step of the job).
- **Re-run vector mitigations:** the relay's verify stage detects such a re-run of a pre-PR-1 run; the
  runbook rule "Never re-run a pre-PR-1 Tier-B run after the seed" (`infra-credential-tiers-8209.md`)
  forbids it; and the job the re-run lands in already receives `DOPPLER_TOKEN_INFRA_PRIVILEGED` as its
  loader input, which reads the key in one hop (the accepted residual, #13790). The re-run is not
  refused in code. What it adds beyond that residual is reach for the job's later steps, third-party
  actions included, which do not hold the Tier-B token themselves.
- **Partial reduction:** until #14331 lands, the Tier-A-readable state path still reaches this token
  and four siblings (three write-capable) from any pushed branch, so D2-3's brand-risk reduction is
  partial. Its priority and date are an owner decision (P1).
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one forged signed call against one user's workspace, or one
  decrypted queue, is a brand-level incident, so this is not an aggregate-only risk.

CPO sign-off obtained at plan time (2026-12-17, with conditions: the partial-reduction sentence and
the two leak consequences above, now in this section; #14331 priority and seed timing recorded as
owner decisions P1 and S3). `soleur:engineering:review:user-impact-reviewer` runs at review time.

## Observability

```yaml
liveness_signal:
  what: "the loader's state field inngest_flip_read_token=absent|withheld|delivered on the tier_b notice (fixed withheld on the deploy-channel notice and the legacy warning) of every Tier-B job, and the relay verify verdict (equal/unequal; confirmed/pending)"
  cadence: "per Tier-B job run, including the twice-daily scheduled-terraform-drift run; per relay run"
  alert_target: "GitHub Actions failed-run notification to the repo owner (the existing route for a red Tier-B run); relay verdict printed in the owner's session"
  configured_in: ".github/actions/infra-credentials/action.yml (load step notices); apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh (verify stage)"
error_reporting:
  destination: "GitHub Actions job log + ::error annotation with a named verdict; no Sentry route (the loader is CI-only, the existing posture for every loader verdict)"
  fail_loud: "::error title=infra-privileged::verdict=inngest_flip_read_token_absent | _aliased | _input_invalid | _malformed (including cause=delimiter), or verdict=doppler_cli_env_refused naming the key in a later refuser"
failure_modes:
  # Layer citations (hr-observability-layer-citation). The loader is CI-only: layer 6, the workflow run log
  # plus its ::error:: annotation. The relay is an owner-run local script: no server-side layer (1-6) applies
  # and layer 7 (customer CLI) does not either, so its signal is the synchronous stdout marker family in the
  # owner's session (SOLEUR_RELAY_VERDICT / SOLEUR_RELAY_VERIFY) plus the gitignored hash-only ledger.
  - mode: "seed attempted before the withhold is on main or in every queued/running Tier-B run"
    detection: "relay preflight and write stage both refuse on the D1 check (owner-run, local: stdout marker SOLEUR_RELAY_VERDICT stage=<s> verdict=<code>; no server-side layer applies)"
    alert_route: "relay exits non-zero with a refusal sentence naming the next action, in the owner's session"
  - mode: "withhold broken after the seed (generic export resumes, e.g. a revert)"
    detection: "layer 6 workflow run log + ::error:: annotation (verdict=doppler_cli_env_refused naming the key at the next refuser); relay verify (stdout marker SOLEUR_RELAY_VERIFY, owner-run, local) sees a post-seed run without the withheld state"
    alert_route: "layer 6: GitHub Actions failed-run notification; runbook key-removal order"
  - mode: "an alias key in Tier B holds the token value"
    detection: "relay write stage refuses before the set (stdout marker SOLEUR_RELAY_VERDICT, owner-run, local); if one appears later, layer 6 workflow run log + ::error:: annotation verdict=inngest_flip_read_token_aliased on every Tier-B job"
    alert_route: "relay session output; layer 6: GitHub Actions failed-run notification"
  - mode: "Tier-B copy stale after a key change"
    detection: "relay verify prints SOLEUR_RELAY_VERIFY tierb_copy=unequal (owner-run, local; no server-side layer applies); PR 2 entry gate; after PR 2, layer 6 workflow run log ::error:: from the consumer's check_names, which fails closed"
    alert_route: "relay session output; layer 6: host-replace job ::error:: annotation and failed-run notification"
logs:
  where: "GitHub Actions run logs (loader notices and verdicts); relay ledger bootstrap-runs.jsonl beside the script (gitignored, hashes only)"
  retention: "GitHub Actions log retention (90 days); the ledger stays on the owner's checkout"
discoverability_test:
  command: "bash apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh --list"
  expected_output: "SOLEUR_BOOTSTRAP_STAGE_DECL"
```

## Encryption Posture

```yaml
at_rest:
  - store: "Doppler soleur-infra-privileged/prd key DOPPLER_TOKEN_INNGEST_FLIP_READ (owner-seeded copy of doppler_service_token.inngest_flip_read.key)"
    mechanism: "provider-managed:Doppler-SOC2-AES-256-GCM"
    evidence: "Doppler security page (https://www.doppler.com/security), as cited by the 2026-09-25 GHCR-minter rotation plan's posture block (retrieved_on 2026-09-25): SOC 2 certified, AES-256-GCM encryption of stored secrets"
    defends_against: "a copy of Doppler's storage media or database leaving Doppler's control"
    does_not_defend: "any holder of DOPPLER_TOKEN_INFRA_PRIVILEGED (every main-only Tier-B job) or of DOPPLER_TOKEN_TF reading the value through the API; a Doppler-side compromise"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: provider-side encryption has no customer-readable probe; the relay verify stage checks value equality, not encryption"
  - store: "Terraform state web-platform/terraform.tfstate (output inngest_flip_read_token duplicates the resource's existing .key)"
    mechanism: "provider-managed:Cloudflare-R2-AES-256-GCM"
    evidence: "scripts/encryption-posture-ledger.json R2 rows (Cloudflare R2 AES-256-GCM at rest; SOC 2 Type II per the Cloudflare Trust Hub); the key already sits in this state as doppler_service_token.inngest_flip_read.key"
    defends_against: "a copy of R2 storage media leaving Cloudflare's control"
    does_not_defend: "any holder of the state bucket's read credential, including the Tier-A pair in soleur/prd_terraform that a pull-request job can use (#14331, ADR-241 residual R2)"
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: provider-side encryption has no customer-readable probe"
in_transit:
  - connection: "owner checkout (relay) -> api.doppler.com (terraform output read under doppler run; the Tier-B write)"
    enforced_at: "apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh (refuses any non-empty DOPPLER_* environment variable, deny-by-default like the loader; requires the scoped `doppler configure get api-host --plain` to equal https://api.doppler.com and verify-tls not false; never runs bare `doppler configure` or `--json`)"
    tls: "HTTPS, TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a compromised owner machine; SSL_CERT_FILE or HTTPS_PROXY pointing at an interceptor"
    disclosed_as: not-publicly-claimed
  - connection: "GitHub Actions runner (loader; the opted-in job only, after PR 2) -> api.doppler.com"
    enforced_at: ".github/actions/infra-credentials/action.yml (fresh HOME, pinned CLI, DOPPLER_* steering refused)"
    tls: "HTTPS, TLS 1.2+"
    cert_verification: "on"
    does_not_defend: "a compromised runner or a malicious later step in the opted-in job"
    disclosed_as: not-publicly-claimed
```

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/inngest-flip-read-token.tf`: one `sensitive = true` output on the existing
`doppler_service_token.inngest_flip_read`; no new resource, provider or variable. The Tier-B copy is
deliberately not Terraform: `infra-privileged-environment.tf` ("the operator fills the container ->
the values never touch state") and ADR-241 D3 ("deliberately declares no `doppler_secret`") forbid it;
the token itself stays Terraform-minted (T1). The widened G6c census matcher (D4) makes that rule
mechanical.

### Apply path

Merge apply, output-only, no new `-target` line (outputs are not targetable). The output depends only
on `doppler_service_token.inngest_flip_read`, already in the default `-target` list of
`apply-web-platform-infra.yml` job `apply`; a targeted plan includes root outputs whose dependencies
are all targeted, so the push apply records it (the D2-2 output had the same shape). No resource
changes, no destroy-guard counters, no downtime. The relay runs after that apply and names the cause
if the output is still empty.

### Host fan-out

None — no `terraform_data` SSH provisioner is touched.

### Distinctness / drift safeguards

The Tier-B copy is outside Terraform: drift between it and the live key is caught by the relay's
`verify` stage, by PR 2's entry gate, and after PR 2 by the consumer's fail-closed read. No
`lifecycle.ignore_changes`. `sensitive = true` only redacts display; the relay never uses
`terraform output -json` and suppresses stderr on the raw read. `dev != prd` is not engaged (single
`soleur-inngest/prd` config).

### Vendor-tier reality check

Doppler free plan: 10/10 project slots used (#13790); this plan adds no project. A key in an existing
project costs no slot.

## Architecture Decision (ADR/C4)

### ADR

- Amend ADR-241 (amendment-log entry, no status change: fourth withheld name; seed order; D3 deviation
  until #14331; forward-fix-only and key removal before any revert; one-hop residual → #13790;
  owner-side residual; state-path correction → #14331; N5 revised).
- Amend ADR-282 (dated addendum note: reader set at seed and PR 2; D3 deviation).
- Amend ADR-228 (start its amendment log: durable home for a standing relay; G1b precedent).

### C4 views

Container view, edge `github -> doppler "Tier-B Terraform credentials …"`: add the flip-read withhold
to its enumerated withheld names (PR 1 falsifies it otherwise). Checked against all three files
(`model.c4`, `views.c4`, `spec.c4`): human actors — the owner who authorizes the relay is the existing
founder actor; external systems — Doppler and GitHub Actions are modeled; containers/stores — no new
one (a key in an existing Doppler project); access relationships — the ISOLATED-project delivery edge
changes only at PR 2. No new element or `view include`. Run `apps/web-platform/test/c4-code-syntax.test.ts`,
`apps/web-platform/test/c4-render.test.ts` and `plugins/soleur/test/c4-count-parity.test.sh` after the
edit.

### Sequencing

PR 1 records the withhold and seed-capable state as built; PR 2 amends the same ADRs at cutover;
D2-4 and #14331 amend them again.

## Guard Contract

### Guard 1 — Loader withhold of the INNGEST_FLIP_READ stem

**Property.** No loader run that did not opt in leaves a non-empty variable whose name carries the
stem `INNGEST_FLIP_READ` (any case), or any `TF_VAR_` twin of one, in `$GITHUB_ENV`, whatever the
loaded project holds.

**Assembly.** Every `$GITHUB_ENV` writer in `.github/actions/infra-credentials/action.yml` (found by
`grep -n 'GITHUB_ENV'` over the file, not by this list). Members that write project-derived names: the
broad arm's generic export loop (plain and `TF_VAR_` writes) and the narrow deploy-channel loop (plain
and `TF_VAR_` writes), plus the new single-name opt-in writer. Non-members, each writing only fixed
names that cannot carry the stem: `export_pair()` (called only with the fixed GAR / DTF stand-in
names), both `TF_VAR_github_app_runtime_token_delivered` writes, the legacy-arm `HCLOUD_TOKEN` write and
the `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` block. A new writer is classified before merge.
`unknown_doppler_keys()` is a reader (row 6).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete the IFR skip from the broad export loop | RED (ifr.1, ifr.3) |
| 2 | Delete the skip from the narrow loop only, broad intact | RED (ifr.2, ifr.3) |
| 3a | Make the skip exact-name (`== "$IFR_NAME"`) | RED (ifr.2 `_NEXT`/`_OLD` spellings) |
| 3b | Make the skip case-sensitive (`$k` instead of `${k^^}`) | RED (ifr.2 lower-case spelling) |
| 4 | Switch the opt-in writer to `export_pair` (adds a `TF_VAR_` twin) | RED (ifr.4) |
| 5a | Narrow the IFR alias reference set to the exact `$IFR_NAME` | RED (ifr.7b) |
| 5b | Break the shared jq helper's DTF call (refactor regression) | RED (existing `dtf.*` alias row) |
| 5c | Run the alias check only when opted in | RED (ifr.7 not-opted half) |
| 6 | Drop the stem exclusion from `unknown_doppler_keys` | RED (ifr.1 notice assertion, with the control key present) |
| 7 | Move the absent refusal after the generic export | RED (ifr.5 no-project-lines assertion over the fixture's own key names) |
| 8 | Harness: ifr.1 asserts against a fresh empty file instead of the loader's `$GITHUB_ENV` | RED (ifr.1 also requires the unrelated keys present) |
| 9 | Must-PASS: payload with only unrelated keys, not opted in | GREEN; state field `absent` |

**Anchor.** The expected opt-in set lives in the census (`IFR_OPTIN_EXPECTED`), a separately reviewed
file; widening delivery needs a census diff as well as a loader diff. Own-dispatch floor: the suite's
`MIN_ASSERTIONS`.

### Guard 2 — Relay seed-order precondition

**Property.** The relay never writes into `soleur-infra-privileged/prd` unless `main`'s loader carries
the withhold in both export loops and no queued or running Tier-B run on `main` predates PR 1,
measured inside the write stage.

**Assembly.** The `preflight` and `relay-tierb-secret` stages of
`apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`; the chokepoint is the one Doppler
set line, which the write stage's own check must dominate.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove the check from the write stage's `--apply` path (preflight and plan run keep it); fixture: plan run passes, then a commit deleting the broad skip is pushed to the fixture origin's `main`, then `--apply` with a valid digest | RED (D1 refusal sentence asserted, zero set calls) |
| 2 | The check reads the local worktree `action.yml` instead of `origin/main` (worktree copy always has both skips) | RED |
| 3 | Fixture origin `main` with the broad skip deleted and the narrow skip kept | RED |
| 4 | The check matches a comment mentioning the stem instead of the skip code lines | RED |
| 5 | Run list with one pre-PR-1 run on a second workflow, in each status `queued`, `in_progress`, `pending`, `waiting`, `requested` | RED |
| 6 | Drop `git fetch` (stale `refs/remotes/origin/main` carries the skips; the fixture remote's `main` does not) | RED |
| 7 | A fetch failure (origin URL to a nonexistent path), a `gh` failure, or a run list at its `-L` limit treated as pass | RED |
| 8 | Own dispatch: `--list` declares fewer than three stages | RED |
| 9 | Must-PASS: fixture origin `main` with both skips, reordered whitespace, and only post-PR-1 runs | GREEN |

### Guard 3 — Census opt-in map for inngest-flip-read-token

**Property.** The set of `workflow::job` passing `inngest-flip-read-token:` with a true value equals
`IFR_OPTIN_EXPECTED` exactly, with literal values only.

**Assembly.** Every `uses: ./.github/actions/infra-credentials` step in every workflow (the census's
existing loader-step population, G1j) plus any composite wrapping the loader (none today; G8b refuses
one, and `g8b_want` includes the new map).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `inngest-flip-read-token: true` to any job (expected set empty) | RED |
| 1b | Same with the quoted spellings `"true"` and `'true'` | RED |
| 2 | Value `${{ inputs.x }}` instead of a literal | RED |
| 3 | Second member: two jobs opt in where the map names one (PR 2-shaped fixture) | RED |
| 4 | Census code: drop the key from `G8_OPTIN_KEYS`, or `IFR_OPTIN_EXPECTED` from `g8b_want` | RED |
| 5 | Must-PASS: `inngest-flip-read-token: false` on a job | GREEN |

(Own-dispatch: the existing G1j zero-loader-steps floor.)

### Guard 4 — No Terraform write into the Tier-B carrier (G6c widening)

**Property.** No Terraform resource or data block in any root targets the project
`soleur-infra-privileged` with a `doppler_secret` or `doppler_service_token`.

**Assembly.** The existing G6c population (`block_bodies(t, RES_OPEN) + block_bodies(t, DATA_OPEN)`
over every root's `.tf` files) and its `.tf.json` sibling G6c3. The existing `G6_PROJECT_LIT` /
`G6_PROJECT_ADDR` pair matches the `soleur-github-app` project; a second pair matches
`"soleur-infra-privileged"`, `doppler_project.infra_privileged.*`,
`doppler_environment.infra_privileged_prd.*` (and `doppler_config.infra_privileged_*` if one exists).
The new check emits its own row prefix (`G6c-ifp:`) so a mutant cannot be reddened by the
github-app matcher instead.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `doppler_secret` with `project = "soleur-infra-privileged"` | RED (`G6c-ifp:`) |
| 2 | Same with `project = doppler_environment.infra_privileged_prd.project` | RED |
| 3 | Same with `project = doppler_project.infra_privileged.name` | RED |
| 4 | A `doppler_service_token` on the Tier-B project | RED |
| 5 | Must-PASS: a `doppler_secret` targeting `soleur-inngest` | GREEN |

(Own-dispatch: the existing G6g2 zero-files row.)

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "move delivery of the inngest flip-read Doppler token … to Tier B — soleur-infra-privileged/prd read through the main-only infra-privileged environment" | Phases 2-4; PR 2 scope | mapped |
| 2 | "PR 1 = seed-capable state (Terraform publishes/seeds the token into soleur-infra-privileged/prd + loader change in the consuming workflow)" | Phases 2-4 (loader change in PR 1; consumer wiring in PR 2 per R2) | mapped |
| 3 | "the owner seed step (production write — operator-authorizes, name the exact command in-session, never run without the owner's go)" | Post-merge section | mapped |
| 4 | "This session delivers PR 1 only unless PR 2 is safe in the same change" | R5: not safe → PR 1 only | mapped |
| 5 | "Do NOT reuse the stale worktree … you may READ its diff … as reference only" | Research Insights (port, re-path) | mapped |
| 6 | "Avoid overlapping in-flight PRs" | Premise validation; C4 JSON regeneration note | mapped |
| 7 | "The arm-token revoke (#12158 step 1) stays owner-reserved and out of scope" | Non-Goals | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Loader withhold + opt-in input | "loader change in the consuming workflow" | asked (shaped by R1) |
| Terraform sensitive output | "Terraform publishes/seeds the token" | asked |
| Relay script (durable path) | "the owner seed step … name the exact command" | asked |
| ADR-241/282/228 entries, C4 edge fix | inferred — plan Phase 2.10 ADR/C4 gate (migrated rule `wg-architecture-decision-is-a-plan-deliverable`, listed in `scripts/migrated-rule-ids.txt`) and the C4 completeness mandate | inferred |
| G6c widening (no Terraform write into Tier B) | inferred — ADR-241 D3 promises a census row that does not exist, and this plan's Cut List depends on the rule (D4) | inferred |
| Fix the dead D2-2 relay pointer in `inngest-server.md` | inferred — CTO R9; same runbook section this plan edits | inferred |
| operator-bootstrap SKILL.md pointer | inferred — CTO F3 | inferred |

### Split Assessment

- Subsystems touched: 7 roots — `.github/actions`, `apps/web-platform/infra`, `tests/scripts`,
  `knowledge-base`, `plugins/soleur` (one pointer line), `scripts` and `.claude/hooks` (registration only)
- Planned files: up to 19 (12 edited including the regenerated C4 JSON, 2 created, and up to 5 registration files, each only if its owning guard demands it)
- Estimated changed lines: ~650 (loader ~110, loader tests ~170, census ~60, relay ~450 ported, docs ~150, less the review cuts)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the loader withhold, the output and the relay are one safety unit (the
  seed is unsafe without all three); the extra roots are mandatory records and suite registration.

## Non-Goals

- PR 2 (consumer opt-in, repo-secret deletion) — #12158 item 2 stays unchecked until it merges.
- The seed itself (owner-gated production write after merge).
- Rotation of the token and the eviction of the five inngest tokens from Tier-A-readable state (#14331).
- The D2-4 arm-token revoke (#12158 step 1, owner-reserved).
- Isolating DTF or this key into a narrow project (#13790).
- The withheld-name table refactor (#14335).
- Changing owner-side whole-config `doppler run` recipes (D14 residual).

## Acceptance Criteria

### Functional Requirements

- [ ] AC1 `ifr.0`–`ifr.7` and the state-field rows exist in `.github/actions/infra-credentials/infra-credentials.test.sh` and pass; `MIN_ASSERTIONS` is raised with provenance; each Guard 1 mutation row reddens the suite when applied locally (the PR body records each command and the red row id).
- [ ] AC2 The census opt-in row passes with `IFR_OPTIN_EXPECTED` empty, and Guard 3 row 1 (a `true` opt-in added to any job) reddens it.
- [ ] AC3 The G6c widening exists, `CENSUS_ROWS`, `MUTANT_FLOOR` and `FLOOR` equal their measured values with provenance, and `bash tests/scripts/test-infra-privileged-tier-census.sh` passes; Guard 3 rows 1-3 and Guard 4 rows 1-2 redden it.
- [ ] AC4 `apps/web-platform/infra/inngest-flip-read-token.tf` declares `output "inngest_flip_read_token"` with `sensitive = true`; its header no longer calls the Tier-B route rejected; `terraform validate` in the root is green; `git diff --quiet origin/main...HEAD -- apps/web-platform/infra/inngest-host-replace-preflight.test.sh .github/workflows/` exits 0 and that test passes.
- [ ] AC5 The relay exists at `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh`, executable, header `SOLEUR-GENERATED-OPERATOR-SCRIPT v2`; `--list` prints three stage declarations in order `preflight,relay-tierb-secret,verify` without credentials; its test passes and Guard 2 rows 1-8 redden it; `scripts/lint-orphan-test-suites.sh` passes.
- [ ] AC6 `ifr.4` asserts no `TF_VAR_` twin for the delivered name, and Guard 1 mutation 4 reddens it.
- [ ] AC7 `git diff --quiet origin/main...HEAD -- .github/actions/mint-infra-app-token .github/actions/cf-tunnel-ssh-bridge` exits 0 (no refuser allow-list change).
- [ ] AC8 ADR-241 has the dated D2-3 PR 1 entry with the D3 deviation, the forward-fix-only rule and key-removal command, the #13790 one-hop residual, the owner-side residual, the #14331 state-path correction and the N5 revision; ADR-282 has the dated note; ADR-228 has an `## Amendment log` with the durable-relay entry.
- [ ] AC9 `infra-credential-tiers-8209.md` has the "withheld by default (#12158)" section with the re-run and revert rules; `inngest-server.md` no longer contains `knowledge-base/project/specs/feat-one-shot-9927-d2-2-new-write-path/`.
- [ ] AC10 The `model.c4` Tier-B loader edge names the flip-read withhold; `model.likec4.json` is regenerated; the C4 syntax and render tests and `plugins/soleur/test/c4-count-parity.test.sh` are green.
- [ ] AC11 CI's required `test` check is green on the pushed head.

### Non-Functional Requirements

- [ ] No real token value appears in any fixture, log line or test (`cq-test-fixtures-synthesized-only`).
- [ ] The PR body's first line states what the merge does to production (table above); the seed commands are in a #12158 comment and the runbook section, and the PR body links them.
- [ ] CPO sign-off recorded (done at plan time, 2026-12-17, with conditions met in `## User-Brand Impact`).

### Post-merge (owner-gated production write; not a PR-ready blocker)

- [ ] On the owner's go, the relay runs `preflight` → write plan → write apply → `verify` (`equal`), and a later `verify` reports `confirmed`; both are recorded on #12158 as PR 2's entry gate.

## Test Scenarios

1. Loader, not opted, payload with the key → no line, no `TF_VAR_` twin; count excludes it; state `withheld`.
2. Loader, `…_NEXT` key with a different value, either loop → not exported.
3. Loader, opted, key present → one plain line, masked; state `delivered`.
4. Loader, opted, key absent, or opted on the legacy arm → refusal, no project-key lines.
5. Alias key → `_aliased`.
6. Relay `--list` under `env -i` → three decls; under `bash -x` → exit 78.
7. Relay write stage with a fixture `main` lacking the broad skip, or a queued pre-PR-1 run → refuses before any Doppler call (a stub `doppler` records zero set invocations).
8. Relay write stage with a **differently named** Tier-B key holding the same value (or the value plus a trailing newline) → alias refusal naming that key, zero set calls, value absent from all output. (The canonical name with the same value is the D12 no-op path.)
9. Relay with an empty Terraform-output stub → refuses with the push-apply check sentence.
10. Census: a fixture workflow opting a job in → RED; a fixture `doppler_secret` targeting `soleur-infra-privileged` → RED.

## Domain Review

**Domains relevant:** Engineering, Product (sign-off only)

### Engineering

**Status:** reviewed
**Assessment:** CTO agent rulings R1-R9, F1-F3, G1-G3 and D1-D17 (2026-12-17), the terraform-architect
Phase 2.8 review, and a five-seat plan review (architecture, simplicity, spec-flow, devex CTO, CPO)
plus a sharp-edges pass are recorded in
`knowledge-base/project/specs/feat-one-shot-12158-flip-read-tier-b/decision-challenges.md`. Key
reversal: N2 (whole-project export) → stem-withheld opt-in landed before the seed. Key findings: the
Tier-A-readable state path (#14331) narrows D2-3's claim to delivery; a queued pre-PR-1 run can carry
the old loader past the seed (D1); a green push apply is not post-seed evidence (D2).

### Product

**Status:** reviewed (CPO sign-off with conditions, 2026-12-17). No UI surface in either file list;
Legal not engaged (no change to what data is processed or where; the change narrows a credential's
delivery).

### GDPR gate (plan Phase 2.7, trigger (b))

Ran 2026-12-17: no regulated-data path; all five v1 checks (Art. 6, 5(1)(e), 17, Chapter V, Art. 9)
no match; one Suggestion (Art. 32(1)(b): the change narrows access to a key protecting personal data
at rest; the residual state path stays tracked in #14331). Advisory only; not legal review.

## Dependencies & Risks

- **Per-merge apply red if the withhold regresses after the seed.** Intentional tripwire (F1); the
  runbook names the key removal and order.
- **Revert after the seed.** Forward-fix only; key removal first (D10, ADR-241 entry).
- **Pre-PR-1 run re-run after the seed.** The runbook forbids it; the relay refuses while one is queued (D1).
- **Targeted apply and root outputs.** The D2-2 output has the same shape and its relay ran; the relay
  names the cause if the output is empty.
- **Rebase conflicts with #14248/#14284/#14293.** Registration files (`test-affected-paths.sh`,
  `suite-durations.tsv`, `suite-shard-legs.tsv`) and the C4 files; regenerate `model.likec4.json` and
  re-run the owning registration guards after a rebase.
- **Re-run horizon.** GitHub allows re-running a run for 30 days and `infra-privileged` has no
  reviewers, so the never-re-run-a-pre-PR-1-run rule holds for 30 days after the seed; verify flags a
  post-seed `run_attempt > 1` on a pre-PR-1 head.
- **Schedule.** 2027-01-08 is the date the notify-only arm-token probe turns loud, not a hard
  deadline. Target: PR 1 merged and seeded before the holidays; PR 2 best effort; the D2-4 revoke is
  owner-reserved and outside the agent's control. On 2027-01-08 the owner records a revisit citing
  D2-3 status.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold fails `deepen-plan` Phase 4.6.
- Run no relay stage, Doppler write or delete, GitHub secret write, Terraform apply or workflow
  dispatch during work; the seed is post-merge and owner-gated.
- Do not copy the stale run's relay verbatim: its `SCRIPT_DIR}/../../../../plugins/...` library path,
  every `specs/archive/20261117-…` reference, and its `read_verify` digest-prefix print are wrong.
- Every Doppler set or delete line ends `>/dev/null` (PreToolUse hook); the set takes the value on stdin.
- The IFR skip line is byte-identical in both loops; a single-occurrence check cannot tell which one
  survived (Guard 2 row 3).
- No standalone `-replace` of `doppler_service_token.inngest_flip_read` before #14331 lands.
- The opt-in environment variable must not start with `DOPPLER_`, or the loader's own environ refusal
  fires on it.

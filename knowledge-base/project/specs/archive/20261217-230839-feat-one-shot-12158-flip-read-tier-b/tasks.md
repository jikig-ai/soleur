---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-17-feat-flip-read-token-tier-b-seed-capable-plan.md
issue: 12158
---

# Tasks — D2-3 PR 1: inngest flip-read token seed-capable in Tier B (Ref #12158)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Rulings: `knowledge-base/project/specs/feat-one-shot-12158-flip-read-tier-b/decision-challenges.md`
(R1-R9, F1-F3, G1-G3, D1-D17). Nothing in this list writes to production. The seed is post-merge and
happens only on the owner's go.

## 1. Setup

- 1.1 `git fetch origin main`; re-confirm on `origin/main`: the loop skip set is still GAR / R2 stem / DTF; `inngest_host_replace` calls the loader once and no bridge or mint step.
- 1.2 Refuser census: `git grep -n 'doppler_cli_env_refused' -- ':!knowledge-base'` lists only the three known refusers and their tests.
- 1.3 Output-inventory check: `git grep -n 'output_changes' -- ':!*.json' ':!knowledge-base'`; classify every hit against a new root output.
- 1.4 Read the stale run (read-only): `git -C /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9927-d2-3-flip-read-tier-b diff`, its relay and its relay test. Port from them; do not copy.

## 2. Failing tests first

- 2.1 Loader suite `.github/actions/infra-credentials/infra-credentials.test.sh`:
  - 2.1.1 Rows `ifr.0`–`ifr.8` (fixture requirements per the plan's Phase 1 item 1):
    - input validation via a new `ifr_refuse_input`
    - not opted in (with a `DOPPLER_` control key so the notice is present)
    - stem and case (including `_NEXT` with the canonical key absent)
    - skip-set parity as behaviour across both arms, not a text pin
    - opted in and delivered (mask before the write); `ifr.4b` malformed value refused
    - absent (no fixture project key names written)
    - legacy arm; `ifr.6b` narrow deploy-channel arm
    - alias with the stem-wide reference set; `ifr.7b` split-stem copy
    - `ifr.8` environ tripwire (`doppler_cli_env_refused`)
  - 2.1.2 State-field rows: computed on the `tier_b` notice, fixed `withheld` on the deploy-channel notice and the legacy warning.
  - 2.1.3 Pin that the opt-in env var is not `DOPPLER_`-prefixed.
  - 2.1.4 Raise `MIN_ASSERTIONS` with dated provenance.
- 2.2 Census `tests/scripts/test-infra-privileged-tier-census.sh`:
  - 2.2.1 `IFR_OPTIN_EXPECTED` (empty); add the key to `G8_OPTIN_KEYS` and the map to `g8b_want`.
  - 2.2.2 G6c widening: an infra-privileged literal/address pair with its own `G6c-ifp:` row prefix; Guard 4 rows 1-5 (four RED, one must-PASS). `.tf.json` is covered by the existing G6c3 sibling.
  - 2.2.4 Census-code mutants: dropping the key from `G8_OPTIN_KEYS` or the map from `g8b_want` reddens; quoted `"true"`/`'true'` opt-ins redden.
  - 2.2.3 `CENSUS_ROWS`, `MUTANT_FLOOR` and `FLOOR` set to their exact measured values, each with provenance.
- 2.3 Relay test `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`:
  - real-git fixture origin per row and strict G1b-shape stubs (zero unmodelled calls)
  - D1 seed-order check (all three parts, every non-finished status, ancestry via `git merge-base`), in preflight, the plan run and the `--apply` run
  - preflight verdicts and environment hygiene (`DOPPLER_*` refusal, api-host/verify-tls, `TF_LOG*` unset)
  - D11 alias refusal (`--no-file` pipe, sanitized names, trailing-newline variant)
  - D12 idempotency states and the E2 ledger `plan_value_hash` check; value-derived no-leak pin
  - D3 refusal when the set fails
  - D2 verify outcomes: `confirmed`, `pending`, key-removal sentence
  - stdin delivery with `--silent >/dev/null`
  - xtrace refusal
  - `--list` declarations
  - the post-merge command lines match what the v2 library emits
- 2.4 Confirm the new rows fail before the implementation lands.

## 3. Core implementation

- 3.1 Loader `.github/actions/infra-credentials/action.yml`:
  - input `inngest-flip-read-token`
  - `IFR_NAME` and `IFR_STEM`
  - stem skip in both loops and in `unknown_doppler_keys`
  - a stem-wide alias block built like `r2_aliased` (E1), sharing the jq helper
  - a single-name opt-in writer
  - refusals placed before the generic export
  - the state field
  - the coupling comment, citing PR #14045
- 3.2 Terraform `apps/web-platform/infra/inngest-flip-read-token.tf`: sensitive output `inngest_flip_read_token`, header rewrite and rotation paragraph. Then run `terraform validate`.
- 3.3 Relay `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.sh` (v2, mode 0755). Stages: `preflight`, `relay-tierb-secret`, `verify`. Check the ledger and `.env` with `git check-ignore`.
- 3.4 Registration: run each owning guard and add only what it demands:
  - `scripts/lint-orphan-test-suites.sh`
  - `scripts/guard-vacuity-floor.test.sh`
  - `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`
  - `scripts/lib/test-affected-paths.sh`
  - `.claude/hooks/grep-q-pipe-guard.test.sh`
  - `operator-agent-runnable.test.sh`

## 4. Records

- 4.1 ADR-241 amendment entry. It must state:
  - the D3 deviation, accepted until #14331 closes
  - forward-fix only after the seed, and removing the key before any revert
  - the one-hop residual (#13790)
  - the owner-side residual
  - the state-path correction
  - the N5 revision
- 4.2 ADR-282 dated note. ADR-228 `## Amendment log`, plus the `operator-bootstrap/SKILL.md` body pointer.
- 4.3 Runbook `infra-credential-tiers-8209.md` section:
  - the re-run rule
  - the revert rule
  - the removal order
- 4.4 Runbook `inngest-server.md`: fix the dead D2-2 pointer and add a dated note.
- 4.5 C4 `model.c4`: Tier-B loader edge. Regenerate `model.likec4.json`; rebase over #14293 and #14284 first if they have merged.
- 4.6 Comment on #13790 about the one-hop residual.

## 5. Testing and verification

- 5.1 Run the Guard 1–4 mutation matrices locally. Record each command and the row id that turns red; these go in the PR body.
- 5.2 `git diff --quiet origin/main...HEAD` on:
  - `.github/workflows/`
  - `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`
  - `.github/actions/mint-infra-app-token`
  - `.github/actions/cf-tunnel-ssh-bridge`
- 5.3 Run the C4 syntax and render tests and `plugins/soleur/test/c4-count-parity.test.sh`.
- 5.4 The affected gates (work Phase 2 exit), then CI's required `test` check on the pushed head.
- 5.5 PR body:
  - First line: what the merge does to production.
  - Link to the seed commands, which are posted on #12158 and in the runbook.
  - `## Changelog` section.

## 6. Post-merge (owner-gated; not a PR-ready blocker)

- 6.1 Watch the merge's push apply with `gh run watch <run-id> --exit-status`.
- 6.2 Post the relay commands on #12158. Then run `--list`, `preflight` and the write-stage plan run, and relay the IMPACT and ROLLBACK lines to the owner.
- 6.3 Only on the owner's explicit go: run the printed apply command, then `verify` (`equal`).
- 6.4 Re-run `verify` after the next Tier-B run on main (the drift run) until it reports `confirmed`. Record the result on #12158 as PR 2's entry gate.

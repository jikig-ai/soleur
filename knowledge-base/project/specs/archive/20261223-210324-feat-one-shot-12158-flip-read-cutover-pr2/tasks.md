---
lane: cross-domain
plan: knowledge-base/project/plans/archive/20261223-210324-2026-12-22-feat-flip-read-token-tier-b-cutover-pr2-plan.md
issue: 12158
---

# Tasks: #12158 D2-3 PR 2, flip-read token cutover to Tier B

Ref #12158, Ref #9927, Ref #10390. Never `Closes`. The plan holds the detail; phase and gate names match it.
Every task marked **OWNER GO** waits for a typed message quoting the exact command. No standing delegation is in force.

## 0. Preconditions
- [x] 0.1 Merge `origin/main`. Confirm no open PR adds or deletes a resource in `apps/web-platform/infra/`.
- [x] 0.2 Confirm the loader input `inngest-flip-read-token` exists. Run the reference grep in plan Phase 0; its output is the work list.

## 1. Failing tests first (each seen red for the named reason)
- [x] 1.1 `apps/web-platform/infra/inngest-host-replace-preflight.test.sh`: step keys `name,run`; no `env:` names the token; overwrite pin; loader wiring pin; `scan_viol` zero readers; `tf_viol` single reference to the token resource, recursive, `.tf.json` unstripped, plus no remote-state read of the output; retire five and invert three existing pins named in plan Phase 1a
- [x] 1.2 Same suite: re-aim the seven named mutants; add every Guard 1 row, including `INNGEST_RO`, `jsonencode`, `$GITHUB_ENV`, `yes`, subdirectory, `.tf.json` and remote state; extend the fixture copy; write the residual in the header; set floors to measured counts
- [x] 1.3 `plugins/soleur/test/terraform-target-parity.test.ts`, test I1
- [x] 1.4 `tests/scripts/test-infra-privileged-tier-census.sh`: live and fixture split of `IFR_OPTIN_EXPECTED`; `INTENDED_DESTROYS` entry; G8b undeclared-input check (add the six fixture loader inputs first); U+212A, typo and empty-list mutants; `ci_key()` unchanged; floors
- [x] 1.5 `apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh`: `delivered` over `withheld`; four-state preflight; blocked wording on v.3 and v.4; `tierb_copy=absent` case; w.19 rollback pin replaced; v.9 and v.15 reworded; `MIN_CASES`

## 2. Cutover workflow
- [x] 2.1 Add `inngest-flip-read-token: true` to the loader step of `inngest_host_replace`
- [x] 2.2 Remove both step-level bindings; rewrite the empty-token repair and keep its first phrase; obey the four text limits in plan Phase 2
- [x] 2.3 Keep both `-target` lines. Put the note in the comment block ABOVE the step, never inside the `-target` list
- [x] 2.4 Loader `action.yml`: input description only

## 3. Terraform
- [x] 3.1 Remove `github_actions_secret.doppler_token_inngest_flip_read`; keep the token resource and the output; rewrite the header

- [x] 3.2 See Guard 2 rows 4, 5 and 6 red by reverting one line each for a moment; record the output

## 4. Records
- [x] 4.1 Relay script: only the sentences the cutover makes false; no `doppler run` string changes
- [x] 4.2 Runbooks: `infra-credential-tiers-8209.md`, `inngest-server.md`, `apply-web-platform-infra-job-rationale.md`
- [x] 4.3 Append to ADR-241 and ADR-282, no status change
- [x] 4.4 Two edges in `model.c4`; run `bash scripts/regenerate-c4-model.sh`
- [x] 4.5 The four edited suites, the loader suite and `inngest-replace-preflight.test.sh` pass; simulate the revert in a scratch worktree
- [x] 4.6 Issue comments: P3 table on #12158, one line each on #14335 and #14331

## 5. Pre-merge gates
- [ ] 5.1 G1: a Tier-B run after the seed (met by 51172828583 unless G2 is voided)
- [ ] 5.2 G2: `verify` not expired (2026-12-23T21:24:45Z) and not void at landing. A re-run is **OWNER GO**
- [x] 5.3 G3: A6 reader set from code and GitHub names, recorded on #12158
- [ ] 5.4 G3: names-only Doppler listing over every config. **OWNER GO**; a decline does not block
- [ ] 5.5 G4: archive, merge `main`, plan evidence, then the empty commit with `[ack-destroy]` alone on a body line; green checks; record the SHA
- [ ] 5.6 G6: queue, concurrency and loader-change check, before the command and again after enqueueing
- [ ] 5.7 G5: merge with `--match-head-commit`. **OWNER GO**. Ask about #14331's priority and date in the same message

## 6. Post-merge
- [ ] 6.1 Merge apply logs `0 to add, 0 to change, 1 to destroy` and `1 destroyed`; the secret name is gone
- [ ] 6.2 Record the seed window's length on #12158 (#14356)
- [ ] 6.3 G7 rehearsal. **OWNER GO**, or record the decline

## 7. Follow-up PR (separate)
- [ ] 7.1 Drop the secret's `-target` line, its note and the `INTENDED_DESTROYS` entry
- [ ] 7.2 Leave #12158, #9927 and #10390 open

---
title: "Tasks: #13782 PR 2 — deploy webhook TLS tunnel cutover (PR 2a precursor + PR 2b cutover)"
plan: knowledge-base/project/plans/2026-12-13-feat-13782-webhook-tls-tunnel-cutover-plan.md
branch: feat-one-shot-13782-webhook-tls-cutover
lane: cross-domain
---

# Tasks

Spec lacks valid `lane:` (no spec.md), so it defaulted to `cross-domain` (TR2 fail-closed).

The rulings live in `decision-challenges.md` (D1-D16, CPO, user-challenges). Run NO production-mutating commands outside the merge's own CI apply.

## Phase 0: Preconditions

- [x] 0.1 HARD GATE. The parent files the `:9000` peer fan-out follow-up issue, with the scope widened per the plan. Record `#N`.
- [x] 0.2 Read-only Better Stack raw-SQL replay: (a) split count, `host_name`, and `message` JSON type; (b) the scalar over the last 4 windows = 0; (c) the scalar with an impossible conjunct = 1. Record the results in the spec dir.
- [x] 0.3 Re-check that #14048, #14049 and #13944 are still open. Rebase if any merged.
- [x] 0.4 Classify every `:9000` hit (must-change / must-stay / unclassified) as a working step.
- [x] 0.5 Read the web-host replace job and `fresh-host-boot-trail.sh`. Record the keep-old-host behaviour in Risk 4, or file an issue.
- [x] 0.6 Confirm the bastion-host-create plan gate ignores no-op TLS entries. If it does not, add a gate test.

## Phase P: Precursor PR 2a (sibling branch from origin/main, Ref #13782)

- [x] P.1 RED: Guard 5 rows in `apps/web-platform/infra/webhook-tls.test.sh` (peer_sessions / self_sessions matrix, run under the script's real `set` options).
- [x] P.2 GREEN: `apps/web-platform/infra/soleur-webhook-tls.sh` emits `peer_sessions=` and `self_sessions=`.
  - It counts a session per stunnel `LOG5[<id>]` that has both an `accepted connection from <peer>` line and a `Connection <closed|reset|reset/closed|closed/reset>: N … sent to (TLS|SSL), M … sent to socket` line with N>0 and M>0.
  - It resets the id map at a stunnel restart.
  - It renders `err` on a journal failure.
  - Guard 5 rows 2b and 2c cover the reset-status and restart cases.
- [x] P.3 `apps/web-platform/infra/server.tf`: `webhook_tls_install.triggers_replace` gains `reinstall_generation = "1"`.
- [x] P.4 Runbook rows in `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`: the `reinstall_generation` bump as the no-SSH reinstall, restarting stunnel, so bump only while deploy. is idle.
- [x] P.5 Run `webhook-tls.test.sh` and `terraform validate`, then ship PR 2a.
- [x] P.6 (PR #14086 merged 1c60db1657; apply 49147136746 green; readback PASS in `pr2a-baseline-readback.md`; merged into this branch at 371ba77846) After merge: apply green, and a raw-SQL readback shows `self_sessions>0` with `tls13_ok=1` and `peer_sessions=none`. Record it. Rebase PR 2b.

## Phase 1: PR 2b RED (tests first)

- [x] 1.1 Guard 1 rows in `verify-tunnel-ingress-origin-infradir.test.sh`, including the jq `has($k)` cases and the 200-then-502 D13 row.
- [x] 1.2 `tunnel-origin-request-types.test.sh` and `tunnel-origin-relative-ingress.test.sh`.
- [x] 1.3 `webhook-tls.test.sh`: the T3n rewrite (Guard 3), alert rows (Guard 2) and bastion CA rows.
- [x] 1.4 `bastion-connector.test.sh`: the Guard 4 matrix, plus one real-openssl case (ephemeral port, EXIT trap).
- [x] 1.5 Confirm `bastion-jump-locals.tftest.hcl` `run "accept_web2_and_bastion"` reds before the precondition edit.

## Phase 2: PR 2b GREEN, cutover and gate

- [x] 2.1 `scripts/lib/tunnel-config-read.sh`: add `tunnel_config_route_origin_request`.
- [x] 2.2 `verify-tunnel-ingress-origin.sh`: `https://…:9443`, the caPool / noTLSVerify / originServerName / httpHostHeader checks, the D13 60s wait plus 3 consecutive 200s, and the failure text.
- [x] 2.3 `tunnel.tf`: the origin, `origin_request` (`ca_pool`, `no_tls_verify = false`, `connect_timeout = "5s"`, `keep_alive_timeout = "1m30s"`), the `trimprefix("https://")` precondition, and the comments.
- [x] 2.4 Fixtures: argv-bearer-sweep `01`, the infradir `cfg()`, the holder-swap sed (keep `:9001`), and `origin-moved.tftest.hcl`.
- [x] 2.5 Run the local battery (plan Phase 5.5 split).

## Phase 3: PR 2b GREEN, bastion parity

- [x] 3.1 `bastion.tf` (origin row `:9443`, `bastion_webhook_tls_ca_b64`), the `bastion-cloud-init.yml` CA entry, and `bastion-connector-origins.lock`.
- [x] 3.2 `bastion-connector.sh probe`: D4(a) CA checks, plus D4(b) `s_client -tls1_3 -partial_chain -verify_ip` per `:9443` row.
- [x] 3.3 `bastion.test.sh` (template inputs, the merge-base off-render `cmp`, BUDGET), `BASTION_TPL_KEYS`, and the `cloud-init-user-data-size.test.ts` high-entropy CA `modeledValue`.

## Phase 4: PR 2b GREEN, alert, workflow and boot

- [x] 4.1 `betterstack-logs-alerts.tf`: the `webhook_tls_probe_silent` SQL, exploration and alert (`host_name` from 0.2).
- [x] 4.2 `apply-web-platform-infra.yml`: the 2 Leg-1 `-target` lines after `relay_peer_probe_failed`, `id: leg1_apply`, the `tunnel_verify` `always()` condition (D14), and the origin-not-serving email text. Re-measure the 488,000 B ceiling.
- [x] 4.3 Count pins: `EXPECT_BLOCKS` 24, `MIN_PASSES` (measured), the census floors 24, `GUARD_CENSUS_FLOOR` (measured), M17 `== 24`, and `BASELINE_DECLARED_PROBES` (measured).
- [x] 4.4 `soleur-host-bootstrap.sh` `STAGE=webhook_tls_ca`: delete the `WTLS_ABSENT` latch, and add the `[ -s ]` + `checkend` post-condition.
- [x] 4.5 Runbook row for `webhook_tls_probe_silent`.

## Phase 5: PR 2b records and hygiene

- [x] 5.1 Edit the `model.c4` prose, regenerate `model.likec4.json`, then run `c4-count-parity.test.sh` and vitest `c4-canonical-mirror.test.ts`.
- [x] 5.2 ADR-346 → `accepted` (rollback recipe, run 49059146124, `#N`), plus the ADR-343 addendum pointer.
- [x] 5.3 Ledger: rename the primary row and flip it (D6, literal `#N`), redraft the sibling row's `does_not_defend`, then run `lint-encryption-posture.py --repo-sweep`.
- [x] 5.4 Run `web-hosts-generic.test.sh` (zero delta), the shell-trace lint, the infra-no-human-steps lint, and shellcheck on the five scripts.
- [x] 5.5 Rollback rehearsal: in a scratch worktree, partially revert the cutover, then run the infradir test and `betterstack-alert-structure.test.sh`. Push a ready revert branch.

## Phase 6: Ship PR 2b and verify post-merge

- [ ] 6.1 PR body:
  - `Closes #13782` (default; the user-challenge offers `Ref`);
  - run 49059146124 as evidence;
  - the 0.2 readback;
  - `#N`;
  - a first line naming both production mutations;
  - no tweet, no highlight labels;
  - no `[skip-web-platform-apply]`;
  - BLOCKING before ready: re-cut `revert-13782-cutover-partial` as one commit on the final head (re-run the §5.5
    battery), push with `--force-with-lease`, and record its SHA, parent and results in the PR body (ADR-346 Rollback
    says the body carries them).
- [ ] 6.1b Wording P3s from the round-7 verification seat (deferred per the capped-round contract; fold into the
  next PR that touches ADR-346):
  - ADR-346 Rollback tree check fails safe on a retry after main moves past the squash; note "if
    `git merge-base --is-ancestor <squash-sha> revert-13782-cutover-partial~1` holds, the branch is already moved:
    skip to the push".
  - ADR-346 Rollback: merge the two back-to-back brackets after the fetch command.
- [ ] 6.2 Post-merge, automatic:
  - the verify-step `ok:` lines (AC10);
  - release witness AC10a;
  - the scalar replay = 0;
  - a raw-SQL `peer_sessions` readback showing every holder IP with n > 0 within 15 min.
  - A holder missing or at 0 means a partial revert, and #13782 is reopened.

## Deferred from PR 2a escalated review round 5 (land at rebase, in the runbook section PR 2b edits)

PR 2a round 5 (11 seats, d544276849) found 0 P1 and 0 P2 against PR 2a, plus these runbook
wording P3s. All of them fail closed: a valid pair is refused, or the baseline fails loudly.

- [x] 7.1 The two-row rule: add a hard gap bound. The rows must be at most 10 minutes apart by
  `dt`. A wider gap means the host or shipping was down: take the next pair.
- [x] 7.2 The anchor run search: use `--created '<anchor date minus 7 days>..<anchor date plus 1 day>'`
  and add `status` to `--json`. A run that has not `completed` has no log yet: re-check it once it
  finishes.
- [x] 7.3 The line-cap sentence: only the routine NOTICE/INFO accept and close lines are dropped.
  stunnel warning and error rows (PRIORITY 3-4) do ship. Tell the reader to count web-1 stunnel
  error rows in the 16 minutes before each health row, since a burst points at the cap. Replace
  "the parser is the likely cause" with "the parser or the line cap". (A flood logged only at
  NOTICE stays invisible; the host's level for a zero-byte connection is unmeasured.)
- [x] 7.4 `webhook-tls.test.sh`: reword the `g5_selfcheck` comment. It mirrors the runbook's
  single-row condition; the two-consecutive-rows verdict is applied by the reader and is not
  modelled here.
- [x] 7.5 Session-state note: the PR 2b tally was overcounted by `incr seats 12` run here by
  mistake during PR 2a's review.

## Deferred from PR 2a targeted review round 2 on its compound commit (wording P3s)

- [x] 7.6 `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`, bullet "A prose fix that
  states a bound": change "the one exception to SKILL.md §5's fix-inline default" to "an exception (alongside
  §5's scope-out criteria)"; replace "the interval between consecutive rows" with "consecutive timer firings";
  split the bold lead into two bullets (slack bound; sibling-PR P3 deferral).
- [x] 7.7 `knowledge-base/project/learnings/2026-12-13-each-prose-fix-set-a-new-bound-and-the-next-round-graded-its-edge.md`:
  "a bare `escalated` value never counts" holds for the `Reviewed-Fix-Round:` key only; the emitter's
  `Reviewed-Fix-Panel: escalated` line (written when at least one seat ran) is counted.

# Tasks — feat-one-shot-13327-iron-proxy-mirror-guard-p3s

Plan: `knowledge-base/project/plans/2026-12-04-test-image-mirror-guard-p3s-bearer-curl-routing-plan.md`
Rulings: `decision-challenges.md` (F1-F9, CTO agent 2026-12-04).

## 1. Setup
- 1.1 Re-read the plan's Guard Contract; write the mutation rows before the guards (RED first).

## 2. Engine routing (Phase 1)
- 2.1 Pin test Guard 2c: harness lifts the engine's `source` line; new/changed rows (marker reason, trailing newline, SSLKEYLOGFILE via a new extra-env parameter on run(), Accept in argv). Confirm RED on main's engine.
- 2.2 Engine: source `scripts/lib/bearer-curl.sh` after `ROOT=`; `bc_ok_var` + `bc_refuse … || true` + `fail visibility`; `bc_curl` call; drop the inline `case` and curl.
- 2.3 Workflow `pull_request.paths` + pin test Guard 2 list: add `scripts/lib/bearer-curl.sh`.
- 2.4 ~~`scripts/lib/test-affected-paths.sh`: library edge for the pin test~~ — dropped (CTO R2, decision-challenges.md).
- 2.5 Check `scripts/pr-fanout-ledger.txt` row wording; update only if pinned or false.

## 3. Pin test guards (Phase 2)
- 3.1 Guard 2b crane allowlist over the normalised engine text + negative tool list; executed mutants (Guard 1 matrix).
- 3.2 copy call exact set (Guard 2 matrix).
- 3.3 Nits: é comment reword; move xtrace describe.

## 4. gh_glob (Phase 3)
- 4.1 Fail closed on `?`, `+`, `[`, `]`; leading `**/` optional.
- 4.2 `glob_selftest` check + synthetic `callers_paths` row; raise `MIN_ASSERTIONS` to the measured count.

## 5. Census (Phase 4)
- 5.1 Drop the `f >= 1` liveness conjunct; keep `f=` reported.
- 5.2 Depth-tracked, comment-stripped arm f window.
- 5.3 Fixture: nested-case file; `_GHS_FX_HEAD_WANT` n_f 7, seen 14; expected rows.
- 5.4 Guard 3 header: arm F text, residuals 2-4.

## 6. Verify
- 6.1 AC7 A-5 spelling check on the diff.
- 6.2 Push; rely on CI (known flakes #13305, #13380, #13461); rehearse job green.
- 6.3 If guard-vacuity-floor names a touched suite: `PROMOTED_FILES` entry, never `MAX_DEFERRED`.
- 6.4 PR body: `Closes #13327`, ADR-280 inline-wrapper clause, no production dispatch run.

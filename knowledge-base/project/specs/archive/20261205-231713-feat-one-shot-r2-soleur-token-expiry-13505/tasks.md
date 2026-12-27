# Tasks: feat-one-shot-r2-soleur-token-expiry-13505

Plan: `knowledge-base/project/plans/2026-12-05-chore-r2-soleur-token-expiry-followthrough-plan.md`. Ref #13505 (never a closing keyword).

## 1. Setup

- [x] 1.1 Re-read `scripts/followthroughs/arm-token-revisit-12229.sh` (header shape) and `scripts/followthroughs/legacy-cf-final-charge-13198.{sh,test.sh}` (body and suite shape).

## 2. Core Implementation

- [x] 2.1 Write `scripts/followthroughs/r2-soleur-token-expiry-13505.test.sh` as a copy of `legacy-cf-final-charge-13198.test.sh`: adapt name, `SOLEUR_FT_EARLIEST=2027-02-01T00:00:00Z`, pinned text and word-matching mutants; launch `verdict()` with the launcher PATH `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin` and require empty stderr; full mutant table from the plan's Guard Contract (incl. `latetrace`, `stray`, `expiry`, `credread`); floor = 1 + mutant count. (RED was not recorded separately: the probe and the suite landed in one commit, e295909ea5.)
- [x] 2.2 Write `scripts/followthroughs/r2-soleur-token-expiry-13505.sh` (header: NOTIFY-ONLY, exit 5 always / 78 xtrace / never 0 or 1, credential posture none, re-mint trigger, RETIREMENT census; body: fixed message naming the variable, its Doppler location, 2027-03-02, what fails, the re-mint follow-up PR and the daily repeat; `exit 5`); `chmod 755`.
- [x] 2.3 Run the suite until green.
- [x] 2.4 Add the `run_suite "scripts/r2-soleur-token-expiry-13505" ...` line + comment in `scripts/test-all.sh` beside the 13198 entry.
- [x] 2.5 `python3 scripts/regenerate-shard-manifest.py --incremental --write`; confirm one added row in each of `scripts/suite-shard-legs.tsv` and `scripts/suite-durations.tsv`.

## 3. Testing

- [x] 3.1 `bash scripts/followthrough-exec-bit.test.sh`, `bash scripts/lint-followthrough-varq-ban.sh`, the xtrace-refusal lint (`scripts/lint-shell-trace-credential-refusal.py` / its `.test.sh`).
- [x] 3.2 Do not run the full `scripts/test-all.sh` while another worktree's run is live.

## 4. Ship and enroll

- [ ] 4.1 PR body: `Ref #13505`, `Ref #13199`; zero closing keywords next to `#13505`.
- [x] 4.2 After PR creation: `gh issue edit 13505 --add-label follow-through`.
- [x] 4.3 Append the single directive line `<!-- soleur:followthrough script=scripts/followthroughs/r2-soleur-token-expiry-13505.sh earliest=2027-02-01T00:00:00Z -->` to the #13505 body outside any fence (`gh issue view --json body` -> edit -> `gh issue edit --body-file`).
- [x] 4.4 Verify `gh issue view 13505 --json labels,body`: label present, directive exactly once.

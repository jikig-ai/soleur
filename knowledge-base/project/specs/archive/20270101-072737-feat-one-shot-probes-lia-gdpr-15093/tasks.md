# Tasks — feat-one-shot-probes-lia-gdpr-15093

Derived from `knowledge-base/project/plans/2026-12-31-feat-linkedin-followthrough-probes-lia-audit-plan.md`.
Branch: `feat-one-shot-probes-lia-gdpr-15093` · Draft PR: #15103 · Issues: Ref #15093, Ref #15094, Ref #15095 (no auto-close keywords).

## Phase 0 — Setup

- [x] 0.1 Confirm worktree CWD and branch: `cd /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-probes-lia-gdpr-15093 && git branch --show-current` = `feat-one-shot-probes-lia-gdpr-15093`. Never touch the main checkout.
- [x] 0.2 Re-verify premises: `gh issue view 15093/15094/15095 --json state` all OPEN; draft PR #15103 OPEN.

## Phase 1 — Probe scripts + mutation suites (Part A)

- [x] 1.1 Create `scripts/followthroughs/linkedin-escape-little-text-15094.sh` (mode 100755): header contract (STATUS, close criteria, exit contract 0/5/3 never 1 never vacuous-0, credential posture none, RETIREMENT line); single read of `plugins/soleur/skills/community/scripts/linkedin-community.sh` (repo-root resolved, env-overridable for fixtures); signatures D1 (escaper still escapes `[` `]` `(` `)`) + D2 (`cmd_post_content` routes commentary through it); stable first line `FOLLOWTHROUGH-PROBE linkedin-escape-little-text-15094 verdict=<WORD>`; no `${VAR:?}` gating; missing file → exit 3.
- [x] 1.2 Create `scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh` (mode 100755): signatures S1 (unconditional success print, no result check/read-back in `cmd_post_content`) + S2 (unqualified "no inbound filter needed" claim in `cmd_fetch_activity` with no filter; honest re-documentation or implemented filter both count absent); exit 0 only when BOTH absent; stable first line `FOLLOWTHROUGH-PROBE linkedin-silent-2xx-fetch-filter-15095 verdict=<WORD>`.
- [x] 1.3 Create both `.test.sh` siblings: fixture mutation suites per convention sharp edges (#12698/#13308) — draining stubs, SIGPIPE ignored, exit code AND full stdout judged, `-eq` counters, one write site per expectation, fail loud on unregistered keys, grade-the-grader rows; rows: HEAD fixture → 5, fixed fixture → 0, missing file → 3, renamed functions → 3, partial fix → 5 (never 0), second-member row, honest-reword must-PASS row (#15095), harness RED row.
- [x] 1.4 Register both suites in `scripts/test-all.sh` via `run_suite` lines (existing pattern).
- [x] 1.5 Verify: both suites green; `bash scripts/followthrough-exec-bit.test.sh`; `bash scripts/followthrough-predicate-parity.test.sh`; `scripts/lint-followthrough-varq-ban.sh` clean; `git ls-files -s` shows 100755 for both probes.
- [x] 1.6 Confirm `git diff --stat` shows zero changes to `plugins/soleur/skills/community/scripts/linkedin-community.sh` (AC4).

## Phase 2 — LIA §(vi) mirror audit (#15093 item 2)

- [x] 2.1 Audit each remaining §(vi) bullet of `knowledge-base/legal/legitimate-interest-assessments/2026-05-19-linkedin-org-page-lia.md` against PA15 row (g) clauses (1)-(7) in `knowledge-base/legal/article-30-register.md` (line 335) using the plan's Research Insights anchors; no-@mention bullet verify-only.
- [x] 2.2 Correct inaccuracies in cell (dated bracketed style per the PR #15084 predecessor note): narrow the header mirror sentence; annotate the four LIA-local bullets (aggregate-only Insights consumption; no follower-list extraction; Privacy Policy + DPD disclosure; Art. 17 carve-out) as not mirrored from row (g); record register-side clauses (g)(5)/(g)(7) with no dedicated bullet.
- [x] 2.3 Append dated in-cell audit note with per-bullet verdicts; Conclusion and balancing outcome byte-unchanged (AC5).

## Phase 3 — gdpr-policy.md PA15 entry (#15093 item 3)

- [x] 3.1 Re-attempt the compliance-auditor consult (`soleur:legal-clo`) on whether PA15 requires a LinkedIn balancing entry in `docs/legal/gdpr-policy.md`; if unavailable, proceed on the recorded assumed default (entry required) and keep the decision-challenges row pending.
- [x] 3.2 If required (assumed default): add Section 3.22 to `docs/legal/gdpr-policy.md` mirroring the LIA (Art. 6(1)(f) + LIA pointer, purposes, recipients LinkedIn Ireland + Microsoft Ireland, aggregate-only boundary, Art. 17 carve-out cross-ref), marked draft-pending-counsel; update `Last Updated`/`Amended` header lines. If ruled not-required: add nothing, cite the ruling on #15093.
- [x] 3.3 Re-check collision pre-merge: open PRs naming `docs/legal/gdpr-policy.md` / `knowledge-base/legal/article-30-register.md` (drafts #14811/#8626/#15098 at planning time) — confirm no textual overlap.

## Phase 4 — PR hygiene

- [ ] 4.1 PR #15103 title/body use "Ref #15093", "Ref #15094", "Ref #15095"; grep body for auto-close keywords directed at these issues → none (AC7).
- [ ] 4.2 PR description names both probe script paths (greppable early-close condition) and states `linkedin-community.sh` is deliberately untouched.
- [ ] 4.3 Push branch; mark PR #15103 ready per pipeline (merge queue per operator direction).

## Phase 5 — Post-merge sweeper enrollment (same session)

- [ ] 5.1 Verify both probe scripts on main: `git fetch -c http.version=HTTP/1.1 origin main` + `git show origin/main:scripts/followthroughs/<name>.sh`.
- [ ] 5.2 Verify no prior directive in either issue body; add UNFENCED column-0 directives: #15094 → `<!-- soleur:followthrough script=scripts/followthroughs/linkedin-escape-little-text-15094.sh earliest=2027-03-31T00:00:00Z -->`; #15095 → `<!-- soleur:followthrough script=scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh earliest=2027-01-31T00:00:00Z -->`.
- [ ] 5.3 `gh issue edit 15094 --add-label follow-through` and same for 15095 (sweeper enumerates by label; label verified to exist in the repo label set via `gh label list` on 2026-12-31 — no label creation needed).
- [ ] 5.4 Dry-run verify: `gh workflow run scheduled-followthrough-sweeper.yml -f dry_run=true`; read run log — directives parsed, earliest gate recognized, no "no directive", no fence error (AC8).
- [ ] 5.5 Enrollment-time live probe run (added 2027-01-01 per review-panel finding, architecture seat; mirrors plan 5.5): after merge, run each probe once from the main checkout with `LINKEDIN_COMMUNITY_SCRIPT` unset; assert exit 5 + the expected `FOLLOWTHROUGH-PROBE ... verdict=ACTION_REQUIRED` first line at enrollment time (defect live at merge); record the result as a comment on each tracker. The standing CI live-binding row asserts only the contract-valid verdict (rc in {0,3,5}, never 1).

## Phase 6 — CI

- [ ] 6.1 CI green on the pushed head, including the `test-scripts` shard running the two new `run_suite` legs and the standing followthrough gates (exec-bit, predicate-parity, varq-ban).

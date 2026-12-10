---
status: review-done
head: c65f23eadc
---

# Session state: J-b1 (#12867), PR #13763

- 2026-12-10: work phase done (tasks 1.x and 2.x ticked). `origin/main` merged into the
  branch at 02aae9be79; the only conflict was the generated `model.likec4.json`, resolved by
  taking main's copy and regenerating with `scripts/regenerate-c4-model.sh`. Pushed.
- `soleur:review` stopped at its scan gate: `SOLEUR_REVIEW_SCAN_GATE refuse engine=mixed
  files=12 ... scanned=0`. semgrep 1.188.0 exits 2 with `semgrep-core exited with -11!` on
  every file, including a one-line `echo hi` script with only the custom rules. So the crash
  comes from the host's semgrep install or memory pressure (load ~45 on 16 cores, 3 GB free),
  not from this diff. No review seat has been spawned (seats=0).

- 2026-12-10: the semgrep-core `-11` is not a broken install. semgrep-core (OCaml 5) cannot
  spawn its domain threads when the soft stack limit is finite and the hard one is unlimited
  (measured: soft 16384 or 8192 with hard unlimited fails; soft unlimited, or any finite hard
  limit, passes). The gate already raises the soft limit, and under it the gate gets past the
  crash. It then refuses deterministically on #13241: `Rule parse error ...
  soleur.tls-cert-verification-defeated: Invalid pattern for Bash`, which zeroes the whole
  custom config. No reinstall needed.
- Ruled by CTO agent, 2026-12-10: fix #13241 in its own PR rather than waive the gate a fourth
  time or widen J-b1. Draft PR #13888 splits the rule; with it the gate prints `ok ... rules=219`.
  J-b1 review is held until #13888 merges (owner's typed go).
- Compensating scan already run on this range (not a substitute for the gate): the gate's five
  configs minus the broken rule, 260 rules on 13 files, 14 findings, all
  `generic.nginx.security.request-host-used` on write-ssh-config.test.sh (nginx rule matching
  `$host` in a shell test; no nginx here). Errors: semgrep timeouts on 4 files and a syntax
  error on scripts/test-all.sh (the #13781 class).

- 2026-12-10 (resume): #13888 merged as ae0fb4d057; `origin/main` (22cb0b735a) merged into the
  branch at 9462c7528d with no conflicts and pushed (pre-push secret scan CLEAN). The scan gate now
  parses the custom rules (`rules=220`) but still refuses, for two reasons outside this diff:
  worktree copy `refuse files=12 rules=220 findings=90 scanned=10 unscannable=1` on
  `scripts/test-all.sh:0 unscannable-timeout-high-load` (twice; #13681, also on main), and the same
  run minus test-all.sh is `ok files=11 rules=220 findings=90 unscannable=0`; plugin-root copy
  `refuse rules=0` because the root checkout is detached at ae1bb0f433, before #13888. Sent to the
  CTO agent for a ruling.

- Ruled by CTO agent, 2026-12-10: proceed to the review panel. The test-all.sh refusal is #13681
  (pre-existing; the hunk is a 3-line `run_suite` registration; compensating check `bash -n
  scripts/test-all.sh` rc=0), so the range is NOT SAST-clean. The plugin-root receipt is replaced by a
  trusted copy from a detached `origin/main` scratch worktree, because the root is stale (#13904).
  Not to be done: advancing the shared root checkout. Trusted copy at 22cb0b735a: full range `refuse
  files=12 rules=220 findings=90 scanned=10 unscannable=1` (test-all.sh only); 27 paths `ok files=11
  rules=220 findings=90 scanned=10 unscannable=0`, with finding rows identical to the checked-out
  copy. Comments posted on #13681 and #13904. Every fix round repeats both receipts on that round's
  path list; if the two copies ever differ, hold.

## Resume

1. After #13888 merges: merge `origin/main` into this branch, re-run the scan gate on
   `.soleur-runs/review-paths.txt` and record the `ok` receipt.
2. Run the review panel. The class is `code` and the design-risk is yes: the
   preflight acts and the JB_ARM_RUN grammar are new mechanisms. Keep the fan-out small.
3. Then: `soleur:compound`; rebuild the revert branch at the final head (phase0-evidence.md,
   "J-b1 revert rehearsal"); `soleur:ship` with the PR still a draft.

- 2026-12-10 (review): #13888 merged; origin/main merged; scan gate on both copies (27 paths ok, findings=90 all
  shellcheck style/FP; full range refuses only on test-all.sh high-load timeout, #13681). Panel ran: design pass
  (simplicity, architecture) + security, test-design, structural enumeration, SAST receipt; coverage consult done.
  Findings ledger and the ten CTO rulings (D1-D10, ruled by CTO agent 2026-12-10) are in the worktree git dir:
  `$(git rev-parse --git-dir)/review-findings.md` and `review-rulings.md`. PANEL_SHA d39ed5bde5.
- Fixed and pushed: 5d1a153e1c (guard 2 back to its allow-listed count; stale prose).
- Fixed, uncommitted at this write: preflight log-token anchoring and single-holder jump_up, run conclusions,
  newest-run/no-verdict handling, --verbatim patch-id, base==main, f7 statuses, D3 draft/test/ci-head-verdict,
  D6 per-host UF-b, D8 r11 via deploy-script-tests, D9 (uf_c hosts, per-day cap, 90-day live read), D10 window
  provenance, line timestamps for JU_T/UFD_T, clock-skew guard; probe banner under pipefail (RH13b); guard 8
  hardened (D7) with G8-1..3 mutation rows; new suite rows X*/N*/D*.
- Remaining: D5 (read evidence files from main's tip), D1+D2 (durable evidence path, --record-arm, re-derive),
  plan/doc updates (D1 paths, D3 holds, D4 lines, D8 U8 wording, D10 assumed line), D7 comment on #13764 (G1),
  floors, full suite runs (host load ~64: use long caps), fix-round scan gate (both copies), review trailer and
  evidence comment, compound, revert-branch rebuild, ship (draft).
- 2026-12-10 (review done): fixes pushed as a2acadb383 (CTO D1-D10 implemented; preflight 383/383, mutants of
  byte-equality, C2-from-main, lock-from-main and every-window key check each red; probe 98/98; tofu guard PASS;
  tofu mutation 63/63; write-ssh-config 96/96; teardown 29/29). User-impact seat (tier single-user incident) ran
  late: one P2 and three P3, all docs, fixed in 1f5f1f9f8b. Fix-range scan gate ok on both copies (shellcheck,
  files=7, findings=93 style/info). Trailer c65f23eadc (full 7/7, single-user incident); Review-Evidence comment
  7601683603 (format ok). D7 comment on #13764 posted (7600487525).
- Remaining: soleur:compound; rebuild the J-b1 revert branch at the final head per phase0-evidence.md
  "J-b1 revert rehearsal"; soleur:ship with #13763 left a draft (Ref #12867, never Closes).

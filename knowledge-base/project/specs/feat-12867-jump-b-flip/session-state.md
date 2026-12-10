---
status: review-blocked
blocked-by: review-scan-gate refuse (semgrep-core segfault)
head: 02aae9be79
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

## Resume

1. Run `semgrep --version` and scan a trivial file. If it still exits -11, reinstall
   semgrep or wait for host memory to free up, then re-run the scan gate on
   `.soleur-runs/review-paths.txt` (27 paths, 12 of them source or shell).
2. On `ok`, run the review panel. The class is `code` and the design-risk is yes: the
   preflight acts and the JB_ARM_RUN grammar are new mechanisms. Keep the fan-out small.
3. Then: `soleur:compound`; rebuild the revert branch at the final head (phase0-evidence.md,
   "J-b1 revert rehearsal"); `soleur:ship` with the PR still a draft.

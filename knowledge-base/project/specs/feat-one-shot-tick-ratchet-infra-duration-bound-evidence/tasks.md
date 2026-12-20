# Tasks — tick PR #14407's evidence-pending checkboxes

Plan: `knowledge-base/project/plans/2026-12-20-docs-tick-ratchet-infra-duration-bound-evidence-plan.md`. PR
#14453. Ref #14399 (closed by #14407; this PR closes nothing).

## Phase 1 — Re-verify evidence (read-only)

- [x] 1.1 `gh pr view 14407` prints `MERGED 91e308e3ce61e9e4c549fc7ecc78f392f7666830` (gates all three boxes).
- [x] 1.2 `test` check-runs on 91e308e3ce include a `success` row for `/runs/50643037946/job/156278020716` (gates
      2.1, 2.2).
- [x] 1.3 Comment 7889127493 begins `Review-Evidence: head=91e308e3ce61e9e4c549fc7ecc78f392f7666830` (gates 2.1, 2.3).
- [x] 1.4 `git show 91e308e3ce:<f> > "$TMP"; bash -n "$TMP"` rc=0 for `scripts/pre-push-ratchet-lane.sh` and
      `scripts/pre-push-ratchet-lane.test.sh` (gates 2.1, 2.2).

## Phase 2 — Tick (one box at a time, original wording unchanged)

- [x] 2.1 Archived plan AC "The complete lane suite, changed-file syntax checks…": `[x]` + the plan's Phase 2 step 1
      parenthetical on the same line.
- [x] 2.2 Archived tasks.md "`bash -n` on changed shell files…": `[x]` + the Phase 2 step 2 continuation lines.
- [x] 2.3 Archived tasks.md "Review (seat-guard preflight + canary first)…": `[x]` + the Phase 2 step 3 continuation
      lines.

## Phase 3 — Verify and ship

- [x] 3.1 `git fetch origin main`; AC2–AC5 checks from the plan.
- [x] 3.2 No local suite run (no code changes); CI's required `test` check on the pushed head is the merge gate.
- [x] 3.3 Review (seat-guard preflight + canary first; seats never read prd credentials or run gh/doppler/ssh), compound,
      ship with this PR's own Review-Evidence posted against the final head; ship archives this branch's artifacts.
      Later run-health upserts omit `--prompt-file`.
      (Review: 5-seat panel at 7038b4d6, then fix rounds through the one covering this tick, canary denied each time;
      compound: `2026-12-20-i-cited-the-suites-tally-line-as-its-pass-verdict.md`; upserts ran without `--prompt-file`;
      ship: completed by this PR's own ship, whose arm check refuses the merge until a Review-Evidence comment on
      #14453 covers the head, carried to the archive commit by archive-kb's archive-commit route.)

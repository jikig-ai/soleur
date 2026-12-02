# Tasks: close the eleven P3 gaps in the Inngest Doppler install pin (#13315)

Plan: `knowledge-base/project/plans/2026-12-02-test-inngest-doppler-pin-p3-gaps-plan.md`.
Rulings A to Q: `decision-challenges.md` in this directory.
HOLD: never run `inngest-host-replace` or `op=resume`. Another session owns that replace, and either act needs the operator's explicit go.

## Phase 1: RED (test first)

- [ ] 1.1 Change the NIC-G1 tail row to the exact compare `== 'head=ok tail=none'`, and make its diagnostic print the whole `$NG1_DD` (ruling C1).
- [ ] 1.2 Rename the two DD-R0 rows to DD-R0a (exists) and DD-R0b (completion) (ruling E1).
- [ ] 1.3 Append `DD_SURFACE="$(dd_fact surface)"` to the `dd_fact` read line. Add DD-R7 after DD-R6, asserting `tee:hit` (rulings B and L).
- [ ] 1.4 Relabel DD-R2 with the copy-into-UNIT routing text (ruling L).
- [ ] 1.5 Raise the floor from 223 to 224 and add a floor-history line.
- [ ] 1.6 Run the suite and record the RED: DD-R7 reports `got: missing`.

## Phase 2: GREEN (helper)

- [ ] 2.1 Add one module-level `SURFACE` (plain `/usr/bin/doppler\b`, no exemption), with the no-local-shadow comment (rulings A and G).
- [ ] 2.2 Delete the two local SURFACE copies and the duplicate local `re` and `sys` imports.
- [ ] 2.3 In ng1, change both `sys.exit(0)` to `return` (ruling D2).
- [ ] 2.4 Add the `UNIT` pin and its comment, copied from template line 2305 with a tool. Extract `outside()`, and add the `surface=tee:<hit|clear>` fact (rulings B and L).
- [ ] 2.5 Trim the docstring and add the output-literal comment above ng1's final print.
- [ ] 2.6 Leave the MODES guard unchanged (ruling G1).
- [ ] 2.7 Run `chmod 644` on the helper only (ruling H).

## Phase 3: Test-file wiring and comments

- [ ] 3.1 Set `NG1_BOUND=60` and `DD_BOUND=240` under `DOPPLER_CHECKS=`, with a comment on the 360 s budget (ruling M).
- [ ] 3.2 NG1 call: `timeout -k 5 "$NG1_BOUND" python3 -I`, with no `2>/dev/null` (rulings F1 and M).
- [ ] 3.3 DD call: `timeout -k 5 "$DD_BOUND" python3 -I`.
- [ ] 3.4 Update the NG1 call-site comment.
- [ ] 3.5 Rewrite the DD contract comment: helper constants, the DD-R7 bullet, the DD-R2 pin note, the two-file lockstep residual, and the reworded `timeout` sentence. Keep it census-safe.

## Phase 4: Documentation

- [ ] 4.1 In the archived plan, update the Test Scenarios pointer and the Residuals bullet, and add the postscript without numbers (rulings J2 and O).
- [ ] 4.2 Add the learning section `## Second instance: real data, not a mutant (PR #13292, 2026-12-02)`, and leave the frontmatter unchanged (ruling I1).

## Phase 5: Verify

- [ ] 5.1 Run the suite. It must end with `BOOTSTRAP_SUITE_OK unconditional=224 floor=224 total=310 rendered=ran`.
- [ ] 5.2 The trio census ends with `0 failed` and the privileged-tier census is green. A new row in either reverts ruling A.
- [ ] 5.3 The ruff ratchet reports `OK`, and `guard-vacuity-floor` reports `0 failed`.
- [ ] 5.4 `grep-q-pipe-guard` and `web-hosts-generic` are green, or red identically on `origin/main`.
- [ ] 5.5 The merge-base diff scope and the single `mode change` line both hold.
- [ ] 5.6 Run the Guard Contract's 8 runs plus 1 control (ruling N), including the K probe, and restore after each.
- [ ] 5.7 Run the anchored AC greps, and check that the discoverability test prints `1`. That test is the dd mode piped to
  `grep -c "^surface=tee:hit$"` (ruling R).

## Phase 6: Ship and merge gate

- [ ] 6.1 The PR body's first line answers the production question. Include `Closes #13315` and no closing keyword for #12742.
- [ ] 6.2 Before merge, no `apply-web-platform-infra.yml` run is in progress or queued.
- [ ] 6.3 After merge, read every apply and release run for the merge SHA. Dispatch nothing.

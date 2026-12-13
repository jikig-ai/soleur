# Tasks: J-b1 / J-b2 / J-c jump-holder flip (Ref #12867)

Plan: `knowledge-base/project/plans/archive/20261210-232415-2026-12-08-feat-jump-holder-flip-j-b-and-drain-j-c-plan.md`.
Ref #12867, never Closes. No merge, dispatch, apply or replace without the owner's typed go naming the exact command.

## 0. Plan update at J-a merge (done 2026-12-10; #13684 merged as 5071817a34; evidence `phase0-evidence.md`)

- [x] 0.1 Confirm `apps/web-platform/infra/bastion-ssh-host-key.pub` on main carries the key line (J-a T2); stop if not.
- [x] 0.2 Resolve every [at J-a merge] item: rehearsal input name, alias names, probe function and reason words, tftest run names, the `User` of the web-2 hop.
- [x] 0.3 (12 members per CTO U4; the count is pinned by 2.3's preflight test) Derive the F7 set from `on:` triggers (bridge callers ∪ `terraform` on `apps/web-platform/infra`), map `workflow_call`-only files to callers, pin the count in a test.
- [x] 0.4 Measure the per-PR merge-trigger table (push workflows' `paths` vs each PR's files).
- [x] 0.5 (the archived table had no commands or delay; CTO U5 set them) Copy UF-a/UF-b/UF-c commands and the "after" delay from the archived plan's UF table.
- [x] 0.6 (C2 cited; J-b2 still adds the freeze row, U7) Cite J-a's C2 refusal of a CI-key rotation while the holder is `bastion` (R11), or note J-b2 adds it.
- [x] 0.7 (M1-M3 RED, M4 survives until J-b2, U6) Run Guard 2's mutations against `terraform-target-parity.test.ts` and `web-hosts-generic.test.sh`.
- [x] 0.8 Record a dated plan update; any moved Rulings premise goes back to the CTO.

## 1. J-b1 RED

- [x] 1.1 Guard 1 rows in `write-ssh-config.test.sh` (`ssh -G` resolved values per hop; rehearsal-off golden; mutation rows).
- [x] 1.2 Census row in `tests/scripts/test-no-tofu-ssh.sh`: only `jump-dial-probe.yml` passes `--rehearsal-via`.
- [x] 1.3 Probe rows: each `SOLEUR_JUMP_REHEARSAL` terminal state; `holder_not_web_1` refusal; `config_refused`; `hops=3 targets=3`; the nine reason words (U2); `SOLEUR_JUMP_DIAL` lines byte-unchanged.
- [x] 1.4 `scripts/jump-flip-preflight.test.sh` rows per act over fixtures; unreadable is `unverified`; the F7 set derived and pinned at 12 (U4).

## 2. J-b1 GREEN

- [x] 2.1 Generator `--rehearsal-via web-2` (only with `--holder bastion`; `jump` via `via-web-2` and `via-entry`); `teardown.sh` siblings (U2).
- [x] 2.2 Probe `arm` input and the `via-web-2` arm writing `$BRIDGE_SSH_CONFIG.rehearsal`; header text updated.
- [x] 2.3 `scripts/jump-flip-preflight.sh`, registered by `run_suite` in `scripts/test-all.sh` (U3).
- [x] 2.4 Docs: ledger rehearsal row and `/13` fix; C4 `hetzner -> bastion` edge (regenerate `model.likec4.json`); one ADR-327 line; `bastion-host.md` and `breach-access-log-investigation.md` (rehearsal windows; "merge J-c" line).
- [x] 2.5 (2026-12-10, load 64 on 16 cores: no local battery; the diff's own suites ran green locally) Local `scripts/test-all.sh --affected` skipped. The full battery is CI's `ready_for_review` run (ci.yml draft-light on drafts; J-a retro: a local full run took 9.5 h after CI had finished).

## 3. J-b1 revert

- [ ] 3.1 Inverse-diff branch on J-b1's head, rehearsed against every gate in a scratch worktree, opened as a draft, marked ready on the owner's go before `--act jb1-merge` (review D3).

## 4. J-b1 ship

- [x] 4.1 Draft PR body: first line answers "does merging this alone change production?"; Ref #12867.
- [x] 4.2 File the removal issue for the arm and the rehearsal input, triggered by #12871 (filed as #13947).
- [ ] 4.3 Ready only after `jump-flip-preflight.sh --act jb1-merge` is all `ok`.

## 5. J-b1 merge and dispatch (one typed go naming both commands)

- [ ] 5.1 Post-merge push-apply prints `jump_up ... reason=ok holder=web-1` (red: merge the revert).
- [ ] 5.2 Rebuild the revert as `git revert <squash>` on main, patch-id check, green.
- [ ] 5.3 `--act jb1-dispatch`, then the dispatch; print each run's line with `jump-flip-preflight.sh --record-arm <run_id>` (read-only) for J-b2 to append to `knowledge-base/engineering/operations/jump-flip-evidence.md` (review D1/D2).
- [ ] 5.4 J-log read at least one `alive` interval later: `outcome=jump-use reason=none`, every event inside the window.

## 6. J-b2 and J-c

- [ ] 6.1 J-b2 from main: tftest RED→GREEN; Guard 2 assertions; docs worded against the variable (ADR-220 sweep, ADR-114, ADR-327, ledger, C4, breach runbook); legal sweep recorded.
- [ ] 6.2 J-b2: the R13 keeper workflow and its tests; the R11 `bastion.test.sh` JUMP lock row; file the R12 follow-up issue.
- [ ] 6.3 J-c from J-b2's head: `variables.tf`, two tftest rows, one ADR-327 sentence; draft, marked ready on the owner's go before `--act jb2-merge` (review D3), green.
- [ ] 6.4 Rehearse J-c's `rebase --onto` rebuild in a scratch worktree; record CI wall-clock.
- [ ] 6.5 Copy `## Holds carried to J-b2 and J-c` into J-b2's plan.

## 7. J-b2 merge and UF-d (one typed go naming both commands)

- [ ] 7.1 `--act jb2-merge` all `ok`; ask once whether the J-c go is given in advance.
- [ ] 7.2 "During" read; J-c rebuilt on the squash and green; `--act post-flip`; UF-d within 1 h.
- [ ] 7.3 `--act post-flip-after` in the U5 window (UF-d, UF-b "during", UF-a/UF-b/UF-c "after"; U9); close J-b1's revert PR; the stop rule decides J-c.

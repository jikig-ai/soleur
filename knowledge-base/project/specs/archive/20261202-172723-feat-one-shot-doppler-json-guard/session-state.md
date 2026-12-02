# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-02-chore-keep-doppler-cli-config-files-out-of-git-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-doppler-json-guard-20261202T072452Z

### Errors
- plan-sharp-edges.md too large to read whole; searched instead.
- Phase 1.5b functional-discovery not run.
- Commit-scan hook blocked a scratch-repo test commit; planning probes used dir mode only (T9 covers commit range in work).

### Decisions
- No tracked doppler.json fixture; tests synthesize it at runtime in a temp folder (CTO F1).
- Path-only rule, case-insensitive, anchor (?:^|[/!])doppler\.json$, no allowlist (CTO F2/G3/R1).
- Tests: T12/T12b/T13 in gitleaks-rules.test.sh, T9 in gitleaks-merge-commit.test.sh.
- Guard Contract mutations run in a sandbox copy after a green control.
- Diff-scan limits documented; name-check follow-up issue filed at ship in generic wording (CTO R2).

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan, soleur:engineering:cto (x4), learnings-researcher, review panel agents.

## Operator Constraints
- No production apply, workflow dispatch or credential change without the owner's typed go.
- Never read or print a secret; never open any doppler.json on disk.
- Public text (PR, commits, comments, issues) describes this only as generic hardening; never state a hypothesis about the file.
- Leave other sessions' worktrees alone. Technical forks go to soleur:engineering:cto.
run_health_dir: .soleur/runs/feat-one-shot-doppler-json-guard-20261202T072452Z
cto_spawns=1
## Review dedup ledger (PANEL_SHA 6f92c80828, 8 seats, tier none)
| # | Sev | Seats | Where | Defect | Disposition |
|---|---|---|---|---|---|
| R1 | P2 | cqa,pat,simp,struct,tdr | gitleaks-rules.test.sh T12b awk | blind to legacy [rules.allowlist], inline allowlists=, keys before id, `[` in multiline string (R1-R3/M3/M4 survived) | fix inline (CTO F-B) |
| R2 | P2 | pat,simp,cqa | T13 _t13_check ignored arm | root-only source requirement false-reds a harmless nested `*.json` | fix inline (CTO F-C) |
| R3 | P2 | tdr,struct | T13 probe population | no depth-1 row; nested sweep probes own dir only; root `!*/doppler.json` survives | fix inline (CTO F-C) |
| R4 | P2 | arch,sec,simp | secret-scanning.md add-then-remove claim + T9 fixture | claim false (PR-diff scan catches it); T9 duplicates tree-scan coverage | fix inline (CTO F-E) |
| R5 | P2 | sec | .gitignore/.gitleaks.toml scope | sibling CLI default output `doppler.env` uncovered | CTO F-A |
| R6 | P2 pre-existing | struct | lefthook/secret-scan.yml | no push-time guard; renames bypass diff scans; admin merge-commit bypass | CTO F-D (follow-up issue) |
| R7 | P3 | sec,arch,tdr | rule comment/doc | default-pack allowlist (node_modules/, bower_components/ …) exempts rule; "no allowlist" untrue | doc + comment + pinned known-miss row |
| R8 | P3 | sec | rule description | remediation omits already-pushed case | fix inline |
| R9 | P3 | arch | doc | "push" diff-scan blind spot ambiguous vs local prepush (--text) | fix inline |
| R10 | P3 | pat | T12b .gitleaksignore grep | unanchored, comment could satisfy | fix inline |
| R11 | P3 | tdr | T12 negatives | no must-not-fire for prefix widening (my-doppler.json); add DOPPLER.JSON | fix inline |
| R12 | P3 | tdr | T12/T13 | no verdict-count floor | fix inline |
| R13 | P3 | cqa,pat | T9 | sed without -n/p; fixture-error misses d_base==d_head; duplicated T3 extractor | fix inline |
| R14 | P3 | cqa,pat,simp,arch,tdr,struct | test-affected-paths.sh | hand-listed nested .gitignore edges drift | fix inline (globs) |
| R15 | P3 | cqa | T13 not-ignored arm | blames unrelated future patterns | fix inline |
| R16 | P3 | cqa,pat,hist | comments/doc | T13 "CONFIG-TEXT" mislabel; pin comment omits merge-commit T9; tags order; rule-pack-maintenance lacks path-only branch; doc bullet length; stale intro count (pre-existing) | fix inline |
| R17 | P3 | pat | learnings append | out-of-scope content | no change — brief-mandated; disclosed in PR body |
| R18 | P3 | simp | `[/!]` archive anchor | speculative | no change — sec seat: matters after archive scanning enabled; documented |

Follow-ups filed: #13356 (name-only check: PR range + pre-push; closes tasks.md 4.5), #13357 (ruleset admin bypass + merge commits).

## Fix round 1 (2d1a75ffac) panel: 4 seats -> FR1 P1 guard-vacuity-floor red; FR2/FR3/FR7 P2; FR4-6,FR8-11 P3. Round-2 spec: scratchpad/doppler-fix-spec-2.md

## Round 2 (96cf9f9682) panel: 2 read-only seats -> 7 TDR survivors (derived/pinned floors) + 5 CQA P3s. Round-3 spec: scratchpad/doppler-fix-spec-3.md. test-all-affected run stopped (stale under round 3); round 3 runs it once at the end.

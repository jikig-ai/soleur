# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/archive/20261129-161534-2026-11-27-fix-shellcheck-timeout-argv-sweep-split-plan.md
- Status: complete
- cto_spawns=1

### Errors
None blocking. During review-fix validation an attempted source-override execution hook changed `declare` scope inside fragments and red the suite; it was reverted under the later CTO ruling rather than shipped. One hook cwd/path-resolution false positive was encountered by the planning subagent; the manual guard passed and the commit succeeded with an explicit `git -C` path.

### Decisions
- CTO ruling addendum: static contiguous set/order plus exact runtime count is sufficient; no source override, parser, or sentinel machinery.
- Keep full default ShellCheck analysis; do not silently use `--extended-analysis=false`.
- Retain the 30s/5s timeout. The 512 KiB prefilter was dropped by the CTO ruling of 2026-11-28 and did not ship.
- Use a stable argv-bearer driver plus ten sourced fragments, with a driver-embedded structural set/order guard and directory-prefix affected-test edge.
- Expand receipt-contract propagation to `SKILL.md`, `semgrep-sast.md`, and `security-sentinel.md`, and make shell-involving `ok` receipts explicitly carry `scanned=`/`unscannable=`.
- Fold in the adjacent double-`mktemp`/`TMP` repair because the scan-loop rewrite owns that tempdir lifecycle.

### Components Invoked
- `soleur:plan` and `soleur:deepen-plan`, executed inline by the planning subagent under sequential-fallback disclosure.
- Validation commands: `python3 scripts/lint-guard-contract.py`, `bash plugins/soleur/skills/review/scripts/review-scan-gate.sh --probe`, `git diff --check`.

## Operator Constraints

- constraint: #13098, #13099 in one PR

## Review ledger (2026-11-29)

- Panel at 8707325f29 (pre-rebase; 6ef468a4ec in this history) (tier none, 9 seats): git-history, pattern-recognition, architecture, security, code-quality, agent-native, test-design, code-simplicity, structural-enumeration. Four P1 (two red guards, the kb-consumers baseline, and a parse stop certified as scanned); all fixed.
- Fix round at ff7919bc08 (pre-rebase; 4dca7de104 in this history) (10 seats; data-integrity stalled and was respawned), verifier at 4803365e62 and again on the last fix commit: no unresolved P1 or P2.
- Scan at 4803365e62: `SOLEUR_REVIEW_SCAN_GATE ok engine=mixed files=25 rules=491 findings=771 scanned=23 unscannable=0`.
- #13006 interaction: its content after the split needs tier-a rows in fragment 01 that hold no `@allow`; whichever lands second de-shapes the `doppler run --preserve-env` literal there or adds the reservation.

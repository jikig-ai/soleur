# Tasks — apply the 2026-12-09 CLO ruling (Q-3 markers, zot owner confirmation)

Plan: `knowledge-base/project/plans/2026-12-09-docs-apply-clo-q3-and-zot-owner-confirmation-markers-plan.md`.
Source of every inserted string: `clo-ruling.md` in this directory (fenced blocks `[0]`-`[9]`). Copy them; do not
retype or paraphrase.

## 1. Setup

- 1.1 Confirm the six targets are still byte-identical to `origin/main`
  (`git fetch origin main && git diff --quiet origin/main HEAD -- <six files>`), and that each anchor in the plan's
  Anchor table still occurs exactly once.

## 2. Core implementation

- 2.1 `2026-11-counsel-review-10479.md`: A1 Q-3 bracket (block `[0]`), A2 `addenda` entry (block `[1]`), A3 body
  marker (block `[2]`, ruled joiner, no blank line).
- 2.2 `2026-11-13-a7-leg2-owner-extension-inngest-sdk-url-poll.md`: B1 `status: record`, B2 `addenda` entry, B3 H1
  marker (block `[3]`), B4 Owner's-words marker (block `[4]`). Separate B3 and B4 with a blank line (CTO ruling).
- 2.3 `2026-11-17-a7-leg2-owner-renewal-inngest-sdk-url-poll.md`: C1 marker (block `[5]`) under the first "Owner
  items" bullet, with a blank line before and after.
- 2.4 `2026-12-counsel-review-12742.md`: D1 F-4 bracket (block `[6]`) before the closing quote.
- 2.5 `2026-11-05-zot-private-network-accepted-risk-10136.md`: E1 `related`, E2 `addenda` after `related`, E3
  `## Owner confirmation` section = block `[8]` (lines 57-65 kept as they are), E4 marker (block `[9]`) after
  `  merges.`.
- 2.6 `scripts/encryption-posture-ledger.json`: F1-F3 raw substring replacements, each asserting count 1, with no
  JSON re-serialization. `expires_on` stays unchanged.

## 3. Testing

- 3.1 Run the T1 fidelity script from the plan's Phase 4 and expect `fidelity OK`.
- 3.2 `python3 scripts/lint-encryption-posture.py --repo-sweep` should report 0 failing checks. The ledger should
  parse as JSON, with exactly 3 ledger lines changed and `expires_on` 2027-01-31 on rows 1 and 4.
- 3.3 `bash scripts/markdown-lint.sh <five records>` and `bash scripts/lint-legal-registers.sh`.
- 3.4 Parse the frontmatter YAML of the five records (T4).
- 3.5 Run the affected suites (T5): `bash scripts/lint-encryption-posture.test.sh`,
  `bash scripts/lint-legal-registers.test.sh`, `bash scripts/lint-legal-registers.sh` and
  `bash tests/scripts/test-argv-bearer-sweep.sh`. Read the verdicts of finished suites before relying on CI.
- 3.6a Before the first edit, and again for the AC1 check, run
  `git fetch origin main && git diff --name-only origin/main -- ':!knowledge-base/project'`. Use two-dot form,
  never three-dot, which passes vacuously before a commit.
- 3.6 Write the PR body with `Closes #13688` and `Ref #10538`, and no closing keyword for #10538.

## 4. Post-merge (parent pipeline)

- 4.1 Close #10538 as "not planned" with block `[7]`, filled with the PR number and merge sha.
- 4.2 Comment on #13688 citing the merge commit and #10136 comment 7544706876, using "confirmed in the A7 form".
- 4.3 In epic #10205, re-read the body, tick the #13688 line, and remove #10538 from the Parked line. Change only
  those two lines.

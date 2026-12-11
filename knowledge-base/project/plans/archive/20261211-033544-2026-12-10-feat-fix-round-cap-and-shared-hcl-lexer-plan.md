---
title: "review: cap ADR-267 fix-round re-escalation; test(parity): one shared HCL lexer and shell logical-line reader"
date: 2026-12-10
slug: feat-fix-round-cap-and-shared-hcl-lexer
branch: feat-one-shot-13922-13917-fix-round-cap-hcl-lexer
issue: 13922
closes: [13922, 13917]
type: feat
lane: cross-domain
brand_survival_threshold: none
---

## Enhancement Summary

**Deepened on:** 2026-12-10
**Sections enhanced:** Proposed Solution (Half A items 1-2), Guard 1 (renumbered 1-12), Guard 2 (row 7, H1), Files to Edit, Phases 2-3, Risks, Sharp Edges, AC3, AC8.
**Research agents used:** precedent-diff + test-compat audit (general-purpose, standard tier); verify-the-negative + post-edit self-audit (general-purpose, standard tier). Plan review before it: typescript-reviewer, code-simplicity-reviewer, CTO devex lens, sharp-edges pass. Fan-out kept to two passes deliberately (operator review-cost constraint).

### Key Improvements
1. `fix-round-cap.sh` now has a concrete precedent recipe from `ci-red-reduced-eligible.sh` (setup, merge-base, one `git log --first-parent` trailer scan, closed-reason emitter) and a fixture-builder recipe for its test.
2. `emit-review-trailer.sh` changes pinned to the real code: `capped` joins the mode enum, is excluded from the full/degraded derivation (else it reads as coverage), `MODE_REQ` is captured before derivation, the Panel line sits beside `$RISK_TIER_LINE`.
3. Corrected claims: a hand-written `capped=escalations` makes the ledger unreadable (not "cleared"); `write-budget-marker.sh` refusal is an amended exception to its exit-0 contract; the 82 sites are 81 calls + one bare reference; test-fix-loop only feeds an explicit `--max N` to the tally.

### New Considerations Discovered
- No existing test pins a full ledger, the `--max-<dim>` set, or a closed `Reviewed-Fix-Round` enum beyond the emitter's own, so Half A breaks no current suite.
- A `capped` commit is uncovered for `ci-red-reduced-eligible.sh`, so later CI-red fixes take the cap/escalation path (fail-closed, intended).
- The new suite needs a shard-manifest regeneration.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Two follow-ups from the registry-dispatch watermark review (PR #13826), shipped together in one PR at the operator's request.

The first bounds how many times a review fix round can re-escalate to a full class panel under ADR-267, records that bound in the pipeline tally, and adds two authoring disciplines (a plan-time red flag for regex static checkers of a language, and an old-vs-new equivalence sweep before pushing a shared-lexer fix).

The second consolidates the several disagreeing HCL and shell readers inside the Terraform target-parity test suite into one shared HCL text module and one shell logical-line reader, then tightens four readers that currently give false REDs.

## Research Insights

### Premise Validation (Phase 0.6)

- #13922 and #13917: both OPEN (`gh issue view`). Predecessor PR #13826: MERGED 2026-12-10T18:43Z (cited predecessor, not a collision).
- `collision-precheck.sh 13922` / `13917`: the only open PR naming either issue is #13935, this branch's own draft PR. The foreign `test-all.sh` processes it lists belong to other worktrees (`feat-one-shot-12885-wallclock-parity` and a prepush lane scratch dir) and touch neither issue.
- Open draft PR #13894 (bastion tunnel) also edits `plugins/soleur/test/terraform-target-parity.test.ts`: a rebase-conflict risk (see Risks), not duplicate work.
- Open issue #13488 (one-shot default caps) overlaps #13922 item 1. Its premise is wrong for review: no review path increments `fix_rounds`; the only `incr`/`gate fix_rounds` caller is `plugins/soleur/skills/test-fix-loop/SKILL.md` (Phase 1 "Pipeline tally" paragraph). Disposition below.
- Symbols the issue names that do not exist as named (from the repo research map, HEAD b543334cb9): `bound(a)` is a violation-label string inside `bridgeApplyViolations`, not a function; the "bridge walk" is an inline worklist in the same function; `hclBlockEnd`, `shellLogicalLines`, `plugins/soleur/test/lib/hcl-text.ts` do not exist yet (build, not fix). `stripHclComments` already exists as an export of a DIFFERENT module, `apps/web-platform/test/lib/terraform-hcl-blocks.ts`.
- The issue says the luks/relay deny-scans run HCL `stripComments` over shell text. Reality: they run `joinContinuations(stripComments(...))` over YAML job/workflow text; the shell-correct `applyCode` (built with `stripShellLineComments`) feeds `luksHaltViolations` / `relayHelloHaltViolations`.
- The issue says `stripComments` is HCL-only but run over YAML and shell. Confirmed and larger than stated: 82 sites (measured: `grep -c '\bstripComments('` prints 82 lines; one is the definition, which moves, and the bare `.map(stripComments)` reference makes up the 82nd site), most over HCL or workflow YAML, a few over shell, 1 mixed (`otherFlagWriters`); Phase 5 produces the exact per-kind table, which must sum to 82.
- The issue names four brace loops. The file has five more (`resourceBody`, `refClosure`'s `bodyOf`, `hcloudServerWebBody`, the `github_repository_environment` loop, `hclBlocks`), none string- or template-aware, all on pre-stripped text.

### Property List (Phase 0.6b)

1. P1: after two escalated full class panels on one PR, a further review fix costs one seat, not a class panel.
2. P2: the cap value is recorded on the per-branch ledger when the pipeline starts and is visible to the operator.
3. P3: only an operator decision (argv) moves the cap; no domain ruling or plan text can.
4. P4: a P1 found after the cap still blocks the merge; P2/P3 after the cap are filed, not fixed in the PR.
5. P5: a test fails if the class-panel to single-seat downgrade regresses.
6. P6: a plan that hand-writes a regex checker of a language states why the tool's own oracle is not used and bounds the threat model before code.
7. P7: a fix touching a shared lexer is checked old-vs-new over every real input plus the previous panel's mutants before push.
8. P8: the parity suite has one HCL lexer and one shell logical-line reader; a fix to one reader is made in one place.
9. P9: the four false-RED readers (bound(a), isSshProvisioned, prevent_destroy, the null-body arm without a row) are fixed or pinned.
10. P10: the memo caches are bounded by memory actually held, not entry count.
11. P11: the three stale wording sites and the two verification-seat P3s from #13826 are corrected.

### Cut List (Phase 0.6b)

- `cap:fix_rounds` as the literal ledger key (issue item 1) -> P2 -> the existing `fix_rounds` dimension already means test-fix-loop iterations with STOP semantics; reusing it would let test-fix-loop's explicit `--max N` init raise the review cap to N (its default 5 is never fed to the tally) and let a cap of 2 STOP test-fix-loop. Replaced by a cap-only key `cap_escalations` (CTO ruling F1). The ADR amendment records that this is the issue's `cap:fix_rounds`.
- A tally counter for escalations -> P1 -> git trailers already record escalations and survive the tally's 24h stale-reset (CTO ruling F2).
- A mechanical plan-time detector for "regex checker of a language" -> P6 -> a detector would itself be a fragile regex heuristic; one sharp-edge entry plus one clause in plan Phase 0.6b covers it (CTO ruling F7).

### Relevant files (content anchors; line numbers drift)

- ADR: `knowledge-base/engineering/architecture/decisions/ADR-267-review-panel-scales-to-risk-tier-targeted-fix-rounds.md` (Decision 3; addendum 2026-12-08 "CI-red reduced round").
- Normative contract: `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` item 4 ("Cap two targeted rounds."), item 5 ("One verification pass"), item 6 ("Invocation:").
- `plugins/soleur/skills/review/scripts/ci-red-reduced-eligible.sh` (template for a pure, trailer-reading eligibility script: one stdout line, rc 0 only on the permissive verdict, `COVER_ROUND_RE` / `ESCALATED_ROUND_RE`).
- `plugins/soleur/skills/review/scripts/emit-review-trailer.sh` (`--mode` enum; "`escalated` DOES derive from the counts, except that N/N keeps `escalated`").
- `plugins/soleur/scripts/pipeline-tally.sh` (`_tally_cap_tokens`, `_tally_merge_cap` ratchet, `_tally_ledger_ok` key whitelist, `_tally_load` key list, `cmd_show`); `plugins/soleur/scripts/pipeline-tally.test.sh`.
- `plugins/soleur/hooks/stop-hook.sh` (the `cap:[a-z_]*` loop: a cap token whose dim is absent from the `tally:` line yields an empty count and is skipped).
- `plugins/soleur/skills/one-shot/SKILL.md` ("**Tally.** Parse `--max-<dim> N`", "**Step 0d: Initialize the tally.**", Step 5 "Then run the fix-commit targeted round (ADR-267)").
- `plugins/soleur/skills/review/SKILL.md` (read-only context, NOT edited: its `--fix-round` checklist line already links `risk-tier-and-fix-rounds.md`; the file is 5 bytes under its ceiling).
- `plugins/soleur/test/review-tier-parity.test.ts` (Guard 3 three-way pin; "CI-red reduced round parity (D5)" pins 1-5).
- `plugins/soleur/scripts/write-budget-marker.sh` and `plugins/soleur/skills/one-shot/references/retry-budget-ruling.md` step 1 ("The last line whose dimension `show` still reports capped selects the dimension").
- Parity suite: `plugins/soleur/test/terraform-target-parity.test.ts` (14,608 lines, 549 `test(` rows, `TEST_FLOOR = 549`). Lexer core: `function hclLine(line: string, st`, `function memoText<T>(cache`, `const hclLexText`, `function heredocAware`; G2e reader: `g2eStrip`, `g2eClose`, `g2eSplit`; shell readers: `stripShellLineComments`, `joinContinuations`, `function logicalRunLines`, `const g2Code`; bridge: `function bridgeApplyViolations`, `bound(a): no -target of`, `is walked but no resource block for it was found`, `BRIDGE_REACHED`; `function isSshProvisioned`; prevent_destroy regex `lifecycle\s*\{[^}]*\bprevent_destroy`.
- Existing lib modules the suite imports: `plugins/soleur/test/lib/git-clean-env.ts`, `plugins/soleur/test/lib/pinned-step.ts`.
- P3 wording targets: `plugins/soleur/test/ship-battery-refusal-wait.test.sh` (`for lit in 'apps/web-platform/infra/' '.github/workflows/apply-web-platform-infra.yml'; do`; exact-count floor `print_results 226`), `plugins/soleur/skills/ship/references/battery-refusal-wait.md` (the "has no required CI check (#6480), so a diff touching it" sentence), `plugins/soleur/test/ship-battery-owed.test.sh` (`# The authority: the two literals test-all.sh's _infra_in_diff block greps for.`). Authority: `scripts/test-all.sh` `_infra_in_diff` greps three literals, the third `tests/scripts/lib/apply-refusals.sh`; `plugins/soleur/skills/ship/scripts/battery-refusal-wait.sh` lists all three.

### Measurements

- Real HCL input: 91 `.tf` files under `apps/web-platform/infra/` (`git ls-files apps/web-platform/infra/ | grep -cE '\.tf$'`), 1,528,656 characters; 68 of them top-level (1,163,016 characters); largest `server.tf` 221,012. Workflow YAML: 4,353,721 characters (`cat .github/workflows/*.yml | wc -c`).
- C4 count parity baseline: `bash plugins/soleur/test/c4-count-parity.test.sh` -> `Passed: 13 Failed: 0`.

### Institutional learnings applied

- `knowledge-base/project/learnings/2026-12-03-eight-review-rounds-and-the-loop-had-no-total-cap.md`: the exit condition is unresolved P1/P2 = 0; P3s should not open rounds. Motivates F6's "P2/P3 after the cap are filed".
- `knowledge-base/project/learnings/2026-10-30-a-read-only-verifier-refused-the-store-its-producer-writes-and-its-census-was-a-lexer-arms-race.md` and `knowledge-base/project/learnings/2026-10-26-a-fail-open-fallback-regex-was-rewritten-three-times-and-each-rewrite-shipped-a-new-flaw.md`: after the second bypass in a hand-written heuristic, re-scope or use the real parser. Basis for item 3's red flag.
- `knowledge-base/project/learnings/2026-12-01-i-pinned-the-template-source-and-each-round-found-a-new-escape-until-i-pinned-the-parsed-render.md`: pin the parser's output, keep source rows as a floor.
- `knowledge-base/project/learnings/2026-12-03-i-copied-the-runners-hit-step-and-called-it-parity.md`: a differential must call the real extracted functions. Shapes the equivalence sweep.
- `knowledge-base/project/learnings/best-practices/2026-07-07-refactoring-a-shape-a-drift-guard-greps-breaks-the-guard.md`: moving code a literal-match guard greps breaks the guard; the parity suite self-reads its own source (`readFileSync(resolve(import.meta.dir, "terraform-target-parity.test.ts"))`), so any self-pin on moved text must be re-anchored.
- `knowledge-base/project/learnings/test-failures/2026-10-14-a-mutation-row-is-vacuous-until-a-fixture-distinguishes-the-mutant.md`: a revert-must-go-red row is vacuous unless a fixture distinguishes the mutant.
- `knowledge-base/project/learnings/test-failures/2026-10-09-a-memo-that-replays-output-but-not-recorded-inputs-and-a-counter-line-on-a-compared-stream.md`: memoize on the full input; relevant to the memo-cap change.
- Contract paragraphs already in `risk-tier-and-fix-rounds.md` item 4 that this PR extends: "When the sibling shapes are desyncs between a hand-written lexer and the language it reads", "When a round's findings are disagreements between several readers of the same bytes, the class fix is one function every reader calls", "When a test checks a config with a STAND-IN for the tool that reads it".

### Stack and community

- Stack detectors: `detect-nextjs-react.sh` -> `stack=nextjs app_dirs=apps/web-platform` (this plan edits nothing under `apps/web-platform/`, so `soleur:nextjs-react` does not apply); `detect-mastra.sh` -> `stack=none`. TypeScript present -> `soleur:typescript-node` (named exports only, no `@ts-ignore`; project conventions win).
- Functional-overlap discovery (3 registries): no meaningful overlap.

### CLAUDE.md / AGENTS.md conventions applied

- `cq-write-failing-tests-before` (RED rows before code), `cq-test-fixtures-synthesized-only`, `cq-cite-content-anchor-not-line-number`, `cq-assert-anchor-not-bare-token`, `hr-technical-fork-is-not-an-operator-question` (all forks ruled by CTO), `wg-when-deferring-a-capability-create-a` (every descope gets an issue).

## Research Reconciliation — Spec vs. Codebase

| Spec claim | Reality | Plan response |
|---|---|---|
| #13922: record the cap as `cap:fix_rounds` | `fix_rounds` is an existing STOP-cap dimension owned by test-fix-loop (`init --max-fix-rounds <max>` only when `--max` is explicit; default 5 iterations, not fed to the tally; `gate fix_rounds` per iteration). ship Phase 7 runs test-fix-loop on the same branch ledger | New cap-only key `cap_escalations` (`--max-escalations N`, rendered `cap:escalations=N`); ADR-267 amendment names it as the issue's `cap:fix_rounds` (ruling F1) |
| #13922: "after 2 escalated full class panels" | Escalations are attested by `emit-review-trailer.sh --fix-round --mode escalated`, but a short escalation derives to `degraded` and loses the label | `--mode escalated` additionally writes `Reviewed-Fix-Panel: escalated`; the count reads that key or a `Reviewed-Fix-Round: escalated…` value (ruling F2) |
| #13488 (adjacent): one-shot default `fix_rounds=4` caps review | No review path increments `fix_rounds` | #13488 acknowledged, not folded; comment posted re-scoping it (ruling F8) |
| #13917: luks/relay deny-scans run HCL `stripComments` over shell | They run `joinContinuations(stripComments(...))` over YAML job/workflow text; the shell `applyCode` uses `stripShellLineComments` | Ruling G4: only `g2Code` is routed through `shellLogicalLines`; the six YAML sites and the shell-only sites stay, cut to #13940 (slice 4) |
| #13917: `stripComments` is "HCL-only, but also run over YAML and shell" | Confirmed: 82 sites (81 `stripComments(` calls + one bare `.map(stripComments)` reference; measured); exact per-kind table in Phase 5 | Ruling G3: HCL callers -> `stripHclComments`; YAML/shell/mixed callers -> byte-identical `stripYamlViaHclRules` (slice 2); a YAML-correct reader is cut to #13940 |
| #13917: four brace loops (`extractTerraformDataResources`, `tfResourceBody`, `localExprs`, `g2eClose`) | Nine char-level and two line-level loops in the file; five more (`resourceBody`, `bodyOf`, `hcloudServerWebBody`, the `github_repository_environment` loop, `hclBlocks`) are neither string- nor template-aware | Ruling G1: `extractTerraformDataResources` + `tfResourceBody` route through `hclBlockEnd` (slice 3), `isSshProvisioned` + the bridge `prevent_destroy` check move to blank-text brace counting (slice 6); the five string-unaware loops and `g2eClose` are cut to #13940 |
| #13917: `bound(a)` "is one hop" | Confirmed: it reads `tfResourceBody(stripped, a)` WITHOUT `raw` on heredoc-blanked text, so heredoc interpolations are also invisible | Cut to #13940 (ruling G6): the bridge walk over-approximates (raw text, literals kept), which is fail-OPEN for a must-reach property and would break rows P5h/P5o; the follow-up is bound to an injected under-approximating reader |
| #13917: "Rename stripComments to stripHclComments" | `apps/web-platform/test/lib/terraform-hcl-blocks.ts` already exports a different `stripHclComments` | Ruling G3: the clash is acceptable (separate packages, no import between them) |
| #13917: memo caches capped by entry count | `memoText` clears at `cache.size > 400` before insert; an oversized text is always admitted | Per-cache 8,000,000-character budget, clear-all, oversized text computed uncached (ruling G5, slice 8) |

## Problem Statement

**#13922.** ADR-267 escalates any fix made after a verification pass to the full class panel, with no total bound. When each fix rewrites shared logic, each panel finds edge cases the previous fix introduced and the loop does not converge. PR #13826 ran seven full panels (about 100 seats, 9+ fix rounds); panels 4, 5 and 6 each found real P1s in the previous round's fix, and the operator stopped it as too costly. The threat model of that PR's regex HCL checker was bounded only at fix round 8 (CTO ruling C), and no rule asked the author to compare the old and new lexer before pushing.

**#13917.** `plugins/soleur/test/terraform-target-parity.test.ts` carries several HCL and shell readers that disagree: the template-aware `hclLine`/`hclLexText` lexer, the HCL `stripComments` run over YAML and shell, the G2e reader (`g2eStrip`/`g2eClose`, not template-aware, heredoc regex `[A-Za-z0-9_]*`) and the G2 census reader `g2Code` (drops comments before joining continuations, the order #13826 removed from `logicalRunLines`). A fix to one reader must be repeated by hand in the others, which is exactly the "several readers of the same bytes" class item 4 of `risk-tier-and-fix-rounds.md` already names.

## Proposed Solution

Two independent halves in one PR, ordered so the cheap, mechanical, behaviour-neutral work lands first and every behaviour change is isolated in its own commit with its own RED rows.

**Half A (#13922) — the review machinery.**

1. `pipeline-tally.sh` learns one cap-only key, `cap_escalations` (`init --max-escalations N`), loaded, written and rendered (`armed:` / `show` `cap:escalations=N`) like the other caps and ratcheted like them, but never a counted or gated dimension: it is not on the `tally:` line, never `capped=`, and `gate`/`incr escalations` are refused. `--max-escalations` does not set `caps_given`, so arming the default never triggers the `capped-reset` path of an already-capped ledger (see Sharp Edges). The cap-only set is ONE named list, `_TALLY_CAP_ONLY="escalations"`, read by load, write and `_tally_cap_tokens`, explained in the CAP SEMANTICS header; `_tally_ledger_ok`'s `capped=` whitelist stays the five counted dims, so a hand-written `capped=escalations` makes the ledger unreadable (`show` prints `UNKNOWN`, the same fail-closed arm as `capped=nosuchdim`), and no `warned_escalations` key is ever written. `cmd_init` passes the new value to `_tally_init_locked` as an eighth positional (`n_esc`). `write-budget-marker.sh` refuses the `escalations` dim (its unanchored `grep -o "${dim}=[0-9]*"` would match inside `cap:escalations=2`); a comment at the stop-hook `cap:` loop records that cap-only keys rely on an empty count to be skipped.
2. `emit-review-trailer.sh` gains `--mode capped` (added to the mode enum and usage; requires `--fix-round`, guarded like `reduced`; writes `Reviewed-Fix-Round: capped 1/1 agents`; never `Reviewed-Coverage:`). Derivation: `capped` is excluded from the degraded/full derivation like `reduced` (an N/N `capped` must never become `full 1/1`, which `COVER_ROUND_RE` reads as coverage), except that `--agents-ran 0` still becomes `inline-fallback 0/1` (no seat ran). `--mode escalated` additionally writes `Reviewed-Fix-Panel: escalated` whenever `--agents-ran` ≥ 1, whatever the counts derive: the requested mode is captured as `MODE_REQ` before derivation, and the line is appended beside `$RISK_TIER_LINE` in the final trailer paragraph (no blank line, or git stops parsing the block); a round where no seat ran never counts as an escalation. The counter flags are `--agents-ran` / `--agents-expected`.
3. A new pure script `plugins/soleur/skills/review/scripts/fix-round-cap.sh` decides the downgrade. Inputs: argv (`--cap N`, operator only), `pipeline-tally.sh show` (`cap:escalations=N`), built-in default 2. Count: distinct first-parent commits in `merge-base(origin/main, HEAD)..HEAD` carrying `Reviewed-Fix-Panel: escalated` or a `Reviewed-Fix-Round:` value starting `escalated`. Count is by `%(trailers:key=…)`, one per commit (never trailer lines, never body text). Output, exactly one line: `fix-round-cap: escalate escalations=<n> cap=<c> source=<argv|tally|default> shas=<short,…>` (rc 1), `fix-round-cap: capped escalations=<n> cap=<c> source=<...> shas=<short,…>` (rc 0), or `fix-round-cap: unknown <reason>` (rc 2). Only `capped` with rc 0 allows the single seat. The script is read-only, so the plain call is also the display (ship's render and the discoverability probe); there is no separate show mode. It never reads `decision-challenges.md`, plans, or `Ruled by` lines (a header comment says so); `--cap 0` is rejected. Residual (ruling F3, recorded in the ADR addendum): an unreadable or absent tally falls back to the built-in default 2 (`source=default`), even when the operator had raised the cap on the ledger.
4. `risk-tier-and-fix-rounds.md` item 4 gains the cap paragraph with the precedence **cap check -> CI-red reduced check -> escalation**, the post-cap loop (one verification seat per fix; stop at 0 P1 and no red required check; after 2 post-cap rounds still finding a P1, halt with the PR left draft, `budget-capped: escalations=<n>/<cap> post_cap_rounds=2` in session-state.md written by the review skill from `fix-round-cap.sh`'s own verdict values (never via `write-budget-marker.sh`), one `resume:` line naming the single recovery step — re-run with `--max-escalations <cap+1>` for one more full panel, or fix the P1 by hand and re-run review — one `domain/engineering` issue naming that same step, no DONE; `retry-budget-ruling.md` gains one rule: an `escalations=` marker is a terminal halt with no ruling spawn), "P2/P3 after the cap are filed, never fixed in this PR; a P2 the severity rubric grades as data loss or security exposure is a P1", and "a domain ruling never changes the cap". Item 5 gains the author-side equivalence-sweep sentence; the item-4 lexer paragraph gains a pointer to it.
5. `one-shot/SKILL.md`: the **Tally** paragraph adds `escalations` to the parsed `--max-<dim>` set and says one flag both raises and lowers the cap; Step 0d passes `--max-escalations 2` only when `show` carries no `cap:escalations=` token and the operator named no value (so a resumed run after a raise prints no `cap-kept:` noise); Step 5 passes an operator-typed `--max-escalations N` to `fix-round-cap.sh --cap N` (argv beats the tally, so this also lowers it) and quotes the `fix-round-cap:` verdict line word for word in each post-verification round's summary. `review/SKILL.md` is NOT edited: it is 5 bytes under its `skill-body-budget.json` ceiling, and its line pointing to `risk-tier-and-fix-rounds.md` already reaches the script.
5a. `ship/references/ci-run-diagnosis.md`: the "After the push: the review fix round" sentence runs `fix-round-cap.sh` first — `capped` rc 0 → one verification seat attested `--mode capped`; otherwise the CI-red check, then escalation — so ship Phase 7 fix rounds cannot bypass the cap.
6. `ship/references/pipeline-tally-render.md`: a `cap:escalations=N` token is never rendered as a tally fraction (no count on the `tally:` line); instead the render runs `fix-round-cap.sh` and prints `review escalations: <n> of cap <c> (<source>); change with --max-escalations N`, or `review escalations: unknown (<reason>)` on rc 2.
7. ADR-267 addendum 2026-12-10; `plan-sharp-edges.md` entry, inserted beside the "hand-writes a parser for attacker-written text" entry (not at the end of the file), + one clause of at most 300 bytes in plan SKILL.md Phase 0.6b step 2 for the oracle red flag (#13922 item 3; plan SKILL.md is 119,650 of 120,000 bytes — re-measure before ship).

**Half B (#13917) — the parity suite readers.** Scope per CTO rulings G1-G8 (`decision-challenges.md`); every cut item is in ONE follow-up, #13940.

1. Slice 1 — a byte-identical pure move of the lexer core (`hclLine`, `memoText`, `hclLexText`, `hclBlankText`, `hclExprText`, `heredocAware`, `heredocOpen`, `stripComments`, `stripCommentsKeepHeredoc`, `stripCommentsBlankHeredoc`, `stripLineComment` and their memo maps) into `plugins/soleur/test/lib/hcl-text.ts`: byte-identical modulo `export`, explicit return-type annotations and TSDoc (arrow consts become `export function` declarations, matching the sibling `test/lib/*.ts` modules); only functions are exported, the memo Maps stay unexported. Self-pins on moved text re-anchored.
2. Slice 2 — rename: the HCL callers of `stripComments` call `stripHclComments`; the YAML, shell and mixed callers call `stripYamlViaHclRules` (byte-identical body, doc comment naming the mismatch).
3. Slice 3 — `hclBlockEnd(blank, open): number` (depth over `hclBlankText`; -1 when `blank[open] !== "{"` or the block never closes; never throws; TSDoc states both); `extractTerraformDataResources` and `tfResourceBody` call it and map -1 to their existing throw / `null` arms. Behaviour-neutral.
4. Slice 4 — `function shellLogicalLines(text: string): string { return logicalRunLines(text.replace(/\r\n/g, "\n")).join("\n"); }` in the suite (a hoisted function declaration, next to `logicalRunLines`, so `g2Code`, a `const` earlier in the file, never hits a temporal dead zone); `g2Code` routes through it (bash order: a comment line inside a continuation ends the command). Expected verdict-neutral on real inputs.
5. Slice 6 — `isSshProvisioned` and the bridge `prevent_destroy` check find EVERY `connection { … }` / `lifecycle { … }` block (all `/\bconnection\s*\{/g` matches on `blank = hclBlankText(body)`) with `hclBlockEnd`, instead of `[^}]*` on raw text. The `"ssh"` value is read in the same coordinates: match `/\btype\s*=\s*"/` on `blank` within the block, take the index `q` of its `"`, require `body.slice(q, q + 5) === '"ssh"'` (never the file text or the `raw` form). The suite header's PARSER ASSUMPTIONS item (3) is reworded in the same slice. The only verdict-relevant change in Half B: a `}` inside a quoted string in a `connection` block no longer ends it.
6. Slice 7 — a RED row for the null-body arm (`reach(d): <addr> is walked but no resource block for it was found`).
7. Slice 8 — `memoText(cache, text, f, budget = MEMO_BUDGET_CHARS)` bounded per cache by `const MEMO_HELD = new WeakMap<Map<string, unknown>, number>()` (key characters held), clear-all (and reset) before an over-budget insert, a single text over budget computed and returned uncached. Budget 8,000,000 (ruling G5); the slice records each cache's peak key-character total from an instrumented full suite run, and the budget must be ≥ 1.25× the largest (the real working set is about 5.9M: 1,528,656 infra `.tf` + 4,353,721 workflow YAML characters).
8. Kept out (ruling G2, G6, G1, G3, G4): G2e untouched (the #9927 independent anchor); bound(a) stays one hop; five string-unaware brace loops, the YAML-correct reader and the remaining shell routing — all #13940.

Before each push of slices 1-6 and 8 (slice 7 changes no reader), the old-vs-new equivalence sweep of ruling G7 runs: call-capture replay plus `git ls-files apps/web-platform/infra/ | grep -E '\.tf$'` (91 files at plan time; `apps/web-platform/infra/**/*.tf` as a pathspec drops the 68 top-level files) and `ls .github/workflows/*.yml` (114), the sweep printing both counts and failing below those floors. It is written once in Phase 4 as a parameterized script (`--reader <name> --base <sha>`) at `knowledge-base/project/specs/feat-one-shot-13922-13917-fix-round-cap-hcl-lexer/equivalence-sweep.ts` (code, not frozen data, so within G7). Its record per slice — invocation, inputs compared, differing outputs with explanation, slice 1 = 0 — goes to `equivalence-sweep.md` in the same directory (ship rebuilds the PR body, so the record lives in the spec dir and the PR body links it).

**Half C — wording and rows (slice 9).** The three stale "two literals/triggers" sites become three, and the two verification-seat P3s from the #13917 comments get their rows: (a) heredoc text after a line ending in `word.` (reproduce from the comment; if the bridge walk no longer over-approximates there, RED row then the minimal fix in the walk's cross-line join, which only widens reach and so stays fail-closed; if it does not reproduce, record the probe in `equivalence-sweep.md`); (b) a row that reds when `hclLexText` stops passing `hclText = true` to `hclLine`.

## Open Code-Review Overlap

1 open scope-out touches these files: #13854 (Pin every graded apply line and workflow-level keys for host-creating jobs in other workflows — #13826 verification P3s).

- **#13854 — Acknowledge.** It pins workflow apply-line words and a census in `web-host-escrow-preflight-census.test.ts`; it touches no reader this PR consolidates, and folding it in would widen a PR whose review cost the operator asked to keep bounded. It stays open.

(Also checked, no match: `plugins/soleur/test/lib/hcl-text.ts`, `pipeline-tally.sh`, `risk-tier-and-fix-rounds.md`, `one-shot/SKILL.md`, `emit-review-trailer.sh`, `ci-red-reduced-eligible.sh`, `fix-round-seats`, `stop-hook.sh`, `test-fix-loop`, the three wording files, `plan-sharp-edges.md`. `#8881` and `#8859` matched `review/SKILL.md` / `emit-review-trailer.sh` only as historical review-summary bodies, not scope-outs on the lines this plan edits.)

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| Reuse `cap_fix_rounds` literally (the issue's wording) | test-fix-loop owns that dim with STOP semantics: its explicit `--max N` init would raise the review cap to N, and a cap of 2 would STOP test-fix-loop after two iterations and latch `capped` for every dim (ruling F1) |
| Count escalations in a tally counter | The tally stale-resets after 24h idle and default-branch-resets; a counter could re-open full panels. Trailers survive (ruling F2) |
| Reuse `--mode reduced` for the post-cap round | Blurs the attestation ci-red-reduced-eligible.sh A4/A6 rely on (ruling F4) |
| Lower the cap through `init --reset` | `--reset` zeroes seats and ci_cycles, silently refunding the other budgets (ruling F5) |
| A mechanical deepen-plan detector for "regex checker of a language" | The detector would itself be a fragile regex heuristic (ruling F7) |
| Fold #13488 (default seats=120, fix_rounds=4) in | Its `fix_rounds` default would throttle test-fix-loop, not review; the seats cap is an operator money decision (ruling F8). Acknowledged, comment posted |
| Replace the parity suite's regex HCL reading with `terraform show -json` / `terraform graph` | Out of scope for #13917 (a consolidation of existing readers, every item a P3 false RED under CTO ruling C); this plan records the oracle question for any NEW checker via the sharp-edge entry it adds. The parity-suite oracle question is tracked in #13940 item 6 |

## Architecture Decision (ADR/C4)

### ADR

Amend **ADR-267** (`knowledge-base/engineering/architecture/decisions/ADR-267-review-panel-scales-to-risk-tier-targeted-fix-rounds.md`) with `## Addendum 2026-12-10: escalation cap` via `soleur:architecture`. It states: the default cap of 2 escalated class panels per PR; that the issue's `cap:fix_rounds` is recorded as the cap-only key `cap_escalations` and why; the count source (trailers, `Reviewed-Fix-Panel: escalated`); the precedence cap -> CI-red reduced -> escalation; the post-cap loop and its halt; that `capped` is not branch coverage (ship's merge gate reads only `Reviewed-Coverage`); that only operator argv moves the cap and a domain ruling cannot; the residual (the same identity could run `init` itself — inside ADR-267's trusted single-operator threat model); and the alternatives above. No new ADR: this extends Decision 3.

### C4 views

No C4 impact. Checked against all three model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`): (a) external human actors — none added (the operator is already modeled; this changes no actor's access); (b) external systems/vendors — none (GitHub trailers and the local tally file are internal); (c) containers/data stores — the plugin container's review component (`review = component "review skill"`, description "panel scales to the declared risk tier and fix commits get targeted seats (ADR-267)") stays accurate; the per-branch tally ledger is not modeled as a store and gains only a key; (d) access relationships — unchanged. Derived cardinalities: `bash plugins/soleur/test/c4-count-parity.test.sh` -> `Passed: 13 Failed: 0` at plan time; re-run at work time (AC).

### Sequencing

The amendment is true at merge; no soak. Note: the cap governs this PR's OWN review only via the review skill's copy on this branch once Phase 1 lands; see Risks for how this PR's review is kept bounded.

## User-Brand Impact

- **If this lands broken, the user experiences:** a founder running `soleur:one-shot` either pays for unbounded full review panels again (the cap never fires), or a real defect merges because the downgrade fires early (the cap fires on a miscount and a P1 slips past a single seat). For #13917, a broken shared lexer makes the parity suite report false GREEN on an SSH-provisioned resource that no apply path reaches, so infra drift ships silently.
- **If this leaks, the user's workflow is exposed via:** nothing new is exposed: no credentials, network calls or user data are added. The tally ledger stays under the git common dir; trailers are already public in the repo.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** plugin-internal review machinery and a test suite refactor with no user-facing surface; a defect costs review spend or a test false-RED/GREEN that the parity suite and CI surface, not a user-visible breach.
- `threshold: none, reason: the diff touches only plugin-internal scripts, skills, tests and an ADR; no sensitive-path file (auth, payments, migrations, secrets, infra .tf) is edited.`

## Observability

```yaml
liveness_signal:
  what: "fix-round-cap.sh prints one `fix-round-cap:` verdict line per post-verification fix round; `pipeline-tally.sh init` prints `armed: cap:escalations=N` at every one-shot start"
  cadence: "per review fix round / per one-shot run"
  alert_target: "operator terminal and the PR body `## Pipeline Tally` section (ship render)"
  configured_in: "plugins/soleur/skills/review/scripts/fix-round-cap.sh; plugins/soleur/scripts/pipeline-tally.sh; plugins/soleur/skills/ship/references/pipeline-tally-render.md"

error_reporting:
  destination: "stderr marker lines (`SOLEUR_TALLY_ERROR reason=<k>` from the tally; `fix-round-cap: unknown <reason>` rc 2 from the script); no Sentry surface — plugin-local CLI tooling on the operator's machine (observability layer 7)"
  fail_loud: "`fix-round-cap: unknown <reason>` (rc 2) — the caller treats it as the full class panel, never as the downgrade"

failure_modes:
  - mode: "git error or missing origin/main while counting escalations"
    detection: "script prints `fix-round-cap: unknown git-error` rc 2"
    alert_route: "review skill falls back to the full class panel and reports the line in the review summary"
  - mode: "tally absent, UNKNOWN or cap unset"
    detection: "verdict line carries `source=default`"
    alert_route: "visible in the review summary line (quoted word for word) and the PR-body tally render; behaviour uses the built-in default 2 (residual: a raised ledger cap is not read; ADR addendum)"
  - mode: "post-cap loop still finds a P1 after 2 single-seat rounds"
    detection: "session-state.md gains `status: budget-capped` + `budget-capped: escalations=<n>/<cap> post_cap_rounds=2` + a `resume:` line"
    alert_route: "one `domain/engineering` GitHub issue naming the one recovery step; one-shot emits no DONE; PR stays draft"
  - mode: "parity suite lexer regression after the refactor"
    detection: "`bun test plugins/soleur/test/terraform-target-parity.test.ts` RED in the plugins/soleur bun leg of CI"
    alert_route: "required CI check on the PR"

logs:
  where: "operator terminal; commit trailers (`Reviewed-Fix-Round:`, `Reviewed-Fix-Panel:`) on the branch; `knowledge-base/project/specs/<branch>/session-state.md`"
  retention: "trailers: git history (squash merge drops them from main; the PR body Review-Evidence comment keeps the record); tally ledger: until 30-day sweep"

discoverability_test:
  command: bash plugins/soleur/skills/review/scripts/fix-round-cap.sh
  expected_output: "fix-round-cap:"
```

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** The CTO agent ruled every technical fork (F1-F8 for #13922, G1-G8 for #13917; `decision-challenges.md`). Key architectural points: keep the escalation cap off the `fix_rounds` dimension (test-fix-loop collision); derive the count from trailers; a pure script owns the downgrade so a test can pin it; only operator argv moves the cap; ADR-267 amended in this PR.

Marketing, Operations, Product, Legal, Sales, Finance, Support: not relevant — plugin-internal review machinery and a test refactor, no user-facing surface, vendor, money, legal document or customer workflow. Product/UX Gate: NONE (no UI-surface file in Files to Create/Edit).

## Guard Contract

### Guard 1 — fix-round-cap.sh downgrade verdict

**Property.** A post-verification fix round takes the single verification seat if and only if the count of escalated class panels on the branch is at least the effective cap; every unmeasurable escalation COUNT resolves to `unknown` (the full class panel); an unreadable or absent tally resolves to the built-in default 2 (`source=default`, ruling F3), a residual recorded in the ADR addendum.

**Assembly.** One chokepoint, `plugins/soleur/skills/review/scripts/fix-round-cap.sh`, reached from the two prose sites that route a post-verification fix: item 4 of `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` and the "After the push: the review fix round" sentence of `plugins/soleur/skills/ship/references/ci-run-diagnosis.md`, which `review/SKILL.md`, `one-shot/SKILL.md` Step 5 and ship Phase 7 defer to. Inputs: argv `--cap`, `pipeline-tally.sh show` `cap:escalations=` token, built-in default; the count reads first-parent commits in `merge-base(refs/remotes/origin/main, HEAD)..HEAD`, both trailer spellings (`Reviewed-Fix-Panel: escalated`, `Reviewed-Fix-Round: escalated…`). `review.workflow.js` refuses `--fix-round`, so it is not a second route (pinned by review-tier-parity pin 1).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Change the comparison `>=` to `>` (2 escalations, cap 2 prints `escalate`) | RED (row: 2 escalations -> `capped`) |
| 2 | Make the script exit 0 with `capped` when git fails (its own dispatch: an unreadable range counts as 0 and the default compares) — or print nothing | RED (row: git error -> `unknown`, rc 2; row: no stdout line is a failure) |
| 3 | Count only the FIRST escalated commit found (stop at first member) | RED (row: two separate escalated commits -> `capped`) |
| 4 | Count only `Reviewed-Fix-Round: escalated` (drop the `Reviewed-Fix-Panel` spelling) | RED (row: a short escalation whose round derived `degraded` but carries `Reviewed-Fix-Panel: escalated` counts) |
| 5 | Count a `reduced` or `capped` round as an escalation | RED (row: 1 escalated + 1 reduced + 1 capped -> `escalate`) |
| 6 | Accept `--cap 0` | RED (row: `--cap 0` -> usage rc 2) |
| 7 | Prefer the tally over argv | RED (row: tally cap 3, `--cap 1`, 1 escalation -> `capped source=argv`) |
| 8 | Count merges' second-parent history (drop `--first-parent`) | RED (row: an escalated trailer reachable only through a merged side branch is not counted) |
| 9 | Read a persisted ledger cap when the tally prints UNKNOWN | RED (row: tally UNKNOWN with a persisted cap 5 -> verdict carries `cap=2 source=default`, pinning the residual) |
| 10 | Count trailer LINES instead of commits (second member on one commit) | RED (row: one commit carrying both `Reviewed-Fix-Panel: escalated` and `Reviewed-Fix-Round: escalated 3/3 agents`, cap 2 -> `escalate escalations=1`) |
| 11 | Match message text instead of `%(trailers:key=…)` | RED (row: a commit whose body paragraph, not its trailer block, quotes `Reviewed-Fix-Panel: escalated` counts 0) |
| 12 | `emit-review-trailer.sh --mode escalated` writes the panel key when no seat ran | RED (row in `emit-review-trailer.test.sh`: `--agents-ran 0` -> no `Reviewed-Fix-Panel:` line) |

**Harness rows.** H1: replace the suite's fixture-repo builder with one that commits no trailers at all — every escalate/capped pair row must go RED (the capped rows need real trailers). H2: a must-PASS input that is not the canonical: 3 escalations under `--cap 5` -> `escalate`, and 2 escalations with the trailer value carrying extra text (`escalated 10/10 agents (missing: none)`) -> `capped`. H3: the suite ends with an exact assertion-count floor (`print_results <N>`, the `ship-battery-refusal-wait.test.sh` H1b pattern) so a deleted row reds the run. Fixture repos use `gitFixtureEnv`/`git-fixture-env.sh` (no inherited `GIT_DIR`).

**Anchor.** None stored: the guard compares live trailers against argv/tally, so no hash or floor can be edited alongside the script.

### Guard 2 — cap_escalations is a cap, never a budget dimension

**Property.** `cap_escalations` is persisted, ratcheted and displayed like a cap, but no tally path ever counts it, gates on it, latches `capped=escalations`, or lets a defaulted `--max-escalations` clear an existing `capped` latch.

**Assembly.** `plugins/soleur/scripts/pipeline-tally.sh`: `_tally_load` key list, `_tally_write` heredoc, `_tally_ledger_ok` (already whitelists `cap_[a-z_]+`), `_tally_cap_tokens`, `_tally_merge_cap`, `cmd_init` flag parsing and the `caps_given` computation, `_tally_dim` (dim canonicalizer used by `incr`/`gate`), `cmd_show`. The `capped=` vocabulary in `_tally_ledger_ok` and `_tally_load` is deliberately NOT widened (row 7). Consumers: `plugins/soleur/hooks/stop-hook.sh` cap loop, `plugins/soleur/scripts/write-budget-marker.sh`, ship's render reference.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Drop `cap_escalations` from `_tally_write` (cap lost on next write) | RED (row: init `--max-escalations 2` then `incr seats` then `show` still prints `cap:escalations=2`) |
| 2 | Let `_tally_dim` accept `escalations` (gate/incr become possible) | RED (row: `gate escalations` and `incr escalations` print `SOLEUR_TALLY_ERROR reason=bad-flag`/refusal and the ledger is unchanged) |
| 3 | Set `caps_given=1` for `--max-escalations` | RED (row: a ledger `capped=seats` + bare `init --max-escalations 2` reports `continued capped=seats`, not `capped-reset`) |
| 4 | Remove the ratchet for `cap_escalations` (a lower `--max-escalations` overwrites) | RED (row: cap 3 persisted, `init --max-escalations 2` prints `cap-kept: escalations=3`) |
| 5 | Render `escalations=` on the `tally:` line | RED (row: `tally:` line exact-match unchanged: `tally: seats=N ci_cycles=N fix_rounds=N agent_rounds=N ci_wall_s=W`) |
| 6 | Second cap token after a compliant first: `--max-seats 10 --max-escalations 2` renders only one token | RED (row: `armed: cap:seats=10 cap:escalations=2`) |
| 7 | `_tally_ledger_ok` accepts a hand-written `capped=escalations` (whitelist widened) | RED (row: ledger edited to `capped=escalations` -> `show` prints `UNKNOWN`, exactly as for `capped=nosuchdim`) |
| 8 | A `warned_escalations` key is written | RED (row: the ledger after `init --max-escalations 2` and 3 `incr seats` has no `warned_escalations` line) |
| 9 | `write-budget-marker.sh escalations` writes a marker | RED (row: it refuses the dim and writes nothing; `budget-capped: escalations=` is written only by the review skill from the verdict values) |

**Harness rows.** H1: the ledger `_tally_write` produces after `init --max-escalations 2` contains exactly one `cap_escalations=2` line (`grep -c` = 1), so a write path that drops or duplicates the key reds; existing hand-written ledgers need no edit (`_tally_load` defaults a missing key to 0). H2: must-PASS — `init --max-escalations 3` after a persisted 2 raises it (`show` prints `cap:escalations=3`). The stop-hook needs no new row: rows 2 and 5 keep `escalations` off the `tally:` line, which is the only thing its `cap:` loop reads (an existing `ralph-loop.test.sh` row already pins that a real cap still budget-caps).

**Anchor.** None stored.

### Guard 3 — both routing sites name the cap check first

**Property.** Every prose site that routes a post-verification fix names `fix-round-cap.sh` and its `capped` verdict, and checks the cap before the CI-red reduced round.

**Assembly.** One test inside the existing "CI-red reduced round parity (D5)" describe of `plugins/soleur/test/review-tier-parity.test.ts`, reading (comment-stripped) item 4 of `risk-tier-and-fix-rounds.md` and the "After the push: the review fix round" sentence of `ship/references/ci-run-diagnosis.md`; the token list is literal (`fix-round-cap: capped`, `fix-round-cap: escalate`, `fix-round-cap: unknown`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Item 4 names `fix-round-cap: downgraded` instead of `fix-round-cap: capped` | RED |
| 2 | Item 4 checks the CI-red script before the cap script (reordered) | RED (ordinal check of the two script links within item 4) |
| 3 | `ci-run-diagnosis.md`'s fix-round sentence drops `fix-round-cap.sh` (the second site after a compliant first) | RED |
| 4 | `ci-run-diagnosis.md` names the cap after `ci-red-reduced-eligible` (reordered) | RED |
| 5 | Item 4 links the script by a `<plugin-root>` path instead of `](../../scripts/fix-round-cap.sh)` | RED |

**Harness rows.** H1: comment-stripped reads only (a commented-out token must not satisfy it). H2: the test asserts it read two non-empty sites, so a section-scoping regex that matches nothing reds it.

**Anchor.** None stored.

### Guard 4 — one block-end reader for the two routed HCL loops

**Property.** For every HCL brace loop routed through `hclBlockEnd`, a `{` or `}` inside a quoted string or a `${…}` template never opens or closes a block, and an unterminated block resolves to the caller's existing fail-closed arm.

**Assembly.** One chokepoint, `hclBlockEnd(blank, open)` in `plugins/soleur/test/lib/hcl-text.ts`, reading `hclBlankText` (the same lexer state `hclLexText` carries across lines). Routed callers in this PR: `extractTerraformDataResources` (unterminated -> its existing throw) and `tfResourceBody` (unterminated -> `null`), slice 3; `isSshProvisioned` and the bridge `prevent_destroy` check, slice 6. Callers NOT routed, by ruling (G1, G2): `g2eClose`, `resourceBody`, refClosure `bodyOf`, `hcloudServerWebBody`, the `github_repository_environment` loop, `hclBlocks` — #13940.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `hclBlockEnd` counts braces on the raw text instead of the blank text | RED (row: `"}"` inside a string in a terraform_data body keeps the body whole) |
| 2 | `hclBlockEnd` returns the last index scanned instead of -1 when the block never closes (its own dispatch) | RED (row: unterminated block -> `tfResourceBody` returns `null` and `extractTerraformDataResources` throws `Unbalanced braces`) |
| 3 | `tfResourceBody` keeps its own inline loop (the second caller not routed after a compliant first) | RED (row: each function body, sliced from `function <name>(` to its closing `\n}\n`, contains `hclBlockEnd(` and does not contain `sb[i] === "{"`) |
| 4 | `hclBlockEnd` stops at the first `}` at any depth (nesting dropped) | RED (row: a nested `connection { … }` inside a body does not end the body) |
| 5 | `hclBlockEnd` starts counting when `blank[open]` is not `{` | RED (row: `hclBlockEnd(blank, i)` on a non-`{` index returns -1) |

**Harness rows.** H1: a must-PASS input that is not canonical — a body whose string holds `${jsonencode({a = "}"})}` reads as one block. H2: the new describe block asserts it ran ≥ 1 case per caller (`expectNonEmptyDispatch`), so emptying its case table reds it.

**Anchor.** None stored.

### Guard 5 — SSH-provisioned and prevent_destroy read whole blocks

**Property.** `isSshProvisioned` sees `type = "ssh"` anywhere in the resource's `connection` block, and the bridge `prevent_destroy` check sees `prevent_destroy = true` anywhere in its `lifecycle` block, whatever braces sit in strings before it in that block.

**Assembly.** `isSshProvisioned(body)` (called by `collectSshProvisioned` and `bridgeApplyViolations`) and the `prevent-destroy` arm at the end of `bridgeApplyViolations`; both iterate EVERY keyword match on `blank = hclBlankText(body)` and find each block's end with `hclBlockEnd`, then test the attribute on the blank slice (attribute names and `=` survive blanking); the `"ssh"` value is read as `body.slice(q, q + 5) === '"ssh"'` at the index `q` of the `"` that `/\btype\s*=\s*"/` finds on `blank` — `body` and `blank` share coordinates; the file text and the `raw` form never do.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore `connection\s*\{[^}]*type\s*=\s*"ssh"` on the raw body | RED (row: a `connection` block whose `host = "${x["}"]}"` precedes `type = "ssh"` is SSH-provisioned) |
| 2 | Restore `lifecycle\s*\{[^}]*\bprevent_destroy` | RED (row: `lifecycle { ignore_changes = [tags["}"]] \n prevent_destroy = true }` passes `bound(<addr>)`) |
| 3 | Read `type = "ssh"` from the blank text (where the value is spaces) | RED (row: the live tree's SSH set still has ≥ `MIN_SSH_PROVISIONED` members) |
| 4 | Accept the attribute outside the block (`connection {}` then a `provisioner { type = "ssh" }`) | RED (row: `type = "ssh"` outside any connection block does not make it SSH-provisioned) |
| 5 | Read only the FIRST `connection` block (second member after a compliant first) | RED (row: `provisioner "a" { connection { type = "winrm" } }` then `provisioner "b" { connection { type = "ssh" } }` is SSH-provisioned) |

**Harness rows.** H1: the live-tree row (`MIN_SSH_PROVISIONED` and `BRIDGE_REACHED`) must stay green — a must-PASS over real input; plus must-PASS `lifecycle { precondition { … } prevent_destroy = true }` (the real `workspaces-luks.tf` shape, which the old `[^}]*` false-REDs). H2: a commented-out `# type = "ssh"` inside the block is not SSH (the body is already comment-stripped; the row fails if a caller passes raw text).

**Anchor.** None stored.

### Guard 6 — memo caches are bounded by characters held

**Property.** No memo cache in `lib/hcl-text.ts` (or `HCL_UNREADABLE`) ever holds more than its character budget, and a memo never changes a verdict.

**Assembly.** `memoText(cache, text, f, budget = MEMO_BUDGET_CHARS)` is the only writer of `HCL_LEX`, `STRIP_COMMENTS`, `HD_KEEP`, `HD_BLANK` (in `lib/hcl-text.ts`) and `HCL_UNREADABLE` (in the suite); `MEMO_BUDGET_CHARS = 8_000_000` and `const MEMO_HELD = new WeakMap<Map<string, unknown>, number>()` (key characters held, per cache) live beside it. Guard rows use a fresh local Map, a small `budget` and a counting `f`, never the shared caches and never multi-megabyte strings.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Restore the entry-count cap (`cache.size > 400`) | RED (row: budget 10, keys `aaaa`,`bbbb`,`cccc`; re-calling `aaaa` runs `f` again) |
| 2 | Admit a single text larger than the budget | RED (row: budget 10, an 11-char key is returned correctly and re-calling it runs `f` again) |
| 3 | Forget to reset the held total on clear (its own dispatch: every later insert clears) | RED (row: budget 10, fill past the budget to force a clear, then insert `ab` and `cd`, then re-call both: `f` ran exactly twice for them) |
| 4 | Count value length instead of key length | RED (row: `f` returns `"x"`, budget 10, two 6-char keys: the first is evicted, so re-calling it runs `f` again) |

**Harness rows.** H1: must-PASS — the whole suite's verdicts are unchanged with the cap (the G7 sweep records this). H2: the counting `f` makes a memo that never caches anything red row 3 as well.

**Anchor.** None stored.

## Files to Create

- `plugins/soleur/skills/review/scripts/fix-round-cap.sh` — the downgrade verdict (Guard 1).
- `plugins/soleur/skills/review/test/fix-round-cap.test.sh` — Guard 1 matrix + harness rows, exact `print_results <N>` floor.
- `plugins/soleur/test/lib/hcl-text.ts` — the moved lexer core, `hclBlockEnd`, the memo budget.
- `knowledge-base/project/specs/feat-one-shot-13922-13917-fix-round-cap-hcl-lexer/equivalence-sweep.ts` and `equivalence-sweep.md` — the G7 sweep script and its per-slice record.

## Files to Edit

Half A (#13922):

- `plugins/soleur/scripts/pipeline-tally.sh` — `cap_escalations` key via `_TALLY_CAP_ONLY`, `--max-escalations`, render, refusal as a dim (Guard 2).
- `plugins/soleur/scripts/write-budget-marker.sh` — refuses the `escalations` dim with rc 2, writing nothing (Guard 2 row 9); its header contract is amended from "exits 0 always" to "exits 0 except for a cap-only dim" (both callers already use `|| true`).
- `scripts/suite-shard-legs.tsv`, `scripts/suite-durations.tsv` — regenerated with `python3 scripts/regenerate-shard-manifest.py --incremental --write` for the new `fix-round-cap.test.sh`.
- `plugins/soleur/hooks/stop-hook.sh` — one comment at the `cap:` loop (cap-only keys skipped by an empty count).
- `plugins/soleur/scripts/pipeline-tally.test.sh` — Guard 2 rows; existing exact-ledger heredocs gain `cap_escalations=0`.
- `plugins/soleur/skills/review/scripts/emit-review-trailer.sh` — `--mode capped`; `--mode escalated` always writes `Reviewed-Fix-Panel: escalated`.
- `plugins/soleur/skills/review/test/emit-review-trailer.test.sh` — rows for both.
- `plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` — item 4 cap paragraph and precedence; item 5 equivalence-sweep sentence; pointer from the item-4 lexer paragraph.
- `plugins/soleur/test/review-tier-parity.test.ts` — Guard 3 describe.
- `plugins/soleur/skills/one-shot/SKILL.md` — Tally paragraph (`escalations`, one flag raises and lowers), Step 0d arms `--max-escalations 2` only when absent, Step 5 passes `--cap N` and quotes the verdict line.
- `plugins/soleur/skills/one-shot/references/retry-budget-ruling.md` — an `escalations=` marker is a terminal halt with no ruling spawn.
- `plugins/soleur/skills/ship/references/ci-run-diagnosis.md` — the post-push fix-round sentence runs `fix-round-cap.sh` first (Guard 3 rows 3-4).
- `plugins/soleur/skills/ship/references/pipeline-tally-render.md` — renders `review escalations: <n> of cap <c> (<source>); change with --max-escalations N` from `fix-round-cap.sh`.
- `plugins/soleur/skills/plan/references/plan-sharp-edges.md` — oracle red-flag entry (#13922 item 3).
- `plugins/soleur/skills/plan/SKILL.md` — one clause in Phase 0.6b step 2 (no `description:` edit, so the skill-description budget is untouched).
- `knowledge-base/engineering/architecture/decisions/ADR-267-review-panel-scales-to-risk-tier-targeted-fix-rounds.md` — addendum 2026-12-10.

Half B (#13917):

- `plugins/soleur/test/terraform-target-parity.test.ts` — import from `./lib/hcl-text`; rename; route the two loops; `shellLogicalLines`; slice 6 and 7 rows; PARSER ASSUMPTIONS (3) reworded in slice 6; `TEST_FLOOR` bumped in the slice that adds each row.

Half C (wording):

- `plugins/soleur/test/ship-battery-refusal-wait.test.sh` — the per-literal F loop covers all three literals (`tests/scripts/lib/apply-refusals.sh` added); `print_results` floor bumped to the new count.
- `plugins/soleur/skills/ship/references/battery-refusal-wait.md` — the infra-trigger sentence names all three triggers.
- `plugins/soleur/test/ship-battery-owed.test.sh` — the T11 comment says three literals.

## Implementation Phases

Each phase is one or more commits; every behaviour change lands RED row first (`cq-write-failing-tests-before`). Half B slices follow ruling G8's order, and the G7 sweep runs before each Half B push.

### Phase 1 — Half A: tally key (Guard 2)

1. RED rows in `pipeline-tally.test.sh` (Guard 2 matrix + H1/H2, including the `write-budget-marker.sh` refusal row).
2. `pipeline-tally.sh`: `_TALLY_CAP_ONLY="escalations"` read by `_tally_load` / `_tally_write` / `_tally_cap_tokens`; `--max-escalations N` in `cmd_init` (not in `caps_given`); `_tally_merge_cap` ratchet; `_tally_dim` refuses `escalations`; `_tally_ledger_ok`'s `capped=` whitelist is NOT widened; `n_esc` is the eighth positional of `_tally_init_locked`. `write-budget-marker.sh` refuses `escalations`; the stop-hook comment.

### Phase 2 — Half A: trailers and the verdict script (Guard 1)

1. RED rows in `emit-review-trailer.test.sh` for `--mode capped` and the `Reviewed-Fix-Panel: escalated` key.
2. `emit-review-trailer.sh` changes.
3. RED rows in `fix-round-cap.test.sh` (Guard 1 matrix + H1-H3), fixture repos via `git-fixture-env.sh`.
4. `fix-round-cap.sh` with `--cap`, the `shas=` field, the rc contract, and a header comment that it never reads rulings or plans. Precedent: `ci-red-reduced-eligible.sh` — copy `set -uo pipefail`, the `git rev-parse --git-dir` / `refs/remotes/origin/main` / `git merge-base` sequence, the closed-reason emitter that coerces an unknown reason, and the single `git log --first-parent --format='%x1e%H%n%(trailers:key=Reviewed-Fix-Panel,valueonly)%n%(trailers:key=Reviewed-Fix-Round,valueonly)'` + `RS="\036"` awk scan (one count per record). Change: a `while` arg loop (`--cap` must match `^[1-9][0-9]{0,9}$`, as `_tally_norm_cap`; leading zeros rejected), a git error is `unknown` rc 2 (not rc 1 as in the precedent), and the tally is read with `bash "$ROOT/scripts/pipeline-tally.sh" show` resolved from `BASH_SOURCE` as `write-budget-marker.sh` does. The test copies `ci-red-reduced-eligible.test.sh`'s `gx` / `ecommit` / `new_repo` fixture builder (with `update-ref refs/remotes/origin/main`) over `test-helpers.sh` + `git_fixture_env`, ending in `print_results <N>`.

### Phase 3 — Half A: contract prose and parity (Guard 3)

1. RED describe in `review-tier-parity.test.ts`.
2. `risk-tier-and-fix-rounds.md` item 4 and item 5; `ci-run-diagnosis.md`; `one-shot/SKILL.md`; `retry-budget-ruling.md`; `pipeline-tally-render.md`. `review/SKILL.md` stays untouched (`skill-body-budget.json` headroom is 5 bytes).
3. ADR-267 addendum via `soleur:architecture` (including the `source=default` residual); `plan-sharp-edges.md` entry beside the "hand-writes a parser for attacker-written text" entry; plan SKILL.md Phase 0.6b clause (≤ 300 bytes; run `lint-skill-body-budget.py`).
4. Regenerate the shard manifests for `fix-round-cap.test.sh` (`python3 scripts/regenerate-shard-manifest.py --incremental --write`).
5. Comment on #13488 that its `fix_rounds=4` default caps test-fix-loop, not review (ruling F8) — done at plan time.

### Phase 4 — Half B slice 1: pure move

1. Write `equivalence-sweep.ts` (parameterized `--reader <name> --base <sha>`), then move the lexer core into `plugins/soleur/test/lib/hcl-text.ts` (byte-identical modulo `export`, return types, TSDoc), import it in the suite, re-anchor any self-pin on moved text (grep the suite for each moved name first).
2. G7 sweep: zero differences, recorded in `equivalence-sweep.md`. Full parity suite green, `TEST_FLOOR` unchanged.

### Phase 5 — Half B slice 2: rename

1. Classify each of the 82 sites (81 `stripComments(` calls + the bare `.map(stripComments)` reference) as HCL or non-HCL by the text it reads (the per-kind table, summing to 82, goes in `equivalence-sweep.md`); HCL -> `stripHclComments`, others -> `stripYamlViaHclRules` (byte-identical).
2. G7 sweep: zero differences.

### Phase 6 — Half B slice 3: `hclBlockEnd`

1. RED rows for Guard 4 (including the source pin).
2. `hclBlockEnd` in `lib/hcl-text.ts`; route `extractTerraformDataResources` and `tfResourceBody`. G7 sweep: zero verdict differences.

### Phase 7 — Half B slice 4: `shellLogicalLines`

1. RED row: `g2Code` of `terraform plan \` + `# note` + `-target=x` does not read `-target=x` as part of the plan line (bash order).
2. `function shellLogicalLines` (hoisted) + `g2Code` routing. G7 sweep: zero verdict differences on real inputs (expected per ruling G4).

### Phase 8 — Half B slices 6, 7, 8

1. Slice 6: Guard 5 RED rows, then the blank-text block reads; reword PARSER ASSUMPTIONS (3). G7 sweep records any verdict difference (expected none on the live tree; the rows are synthetic).
2. Slice 7: the null-body RED row (a `-target` whose resource block is deleted from the fixture tree -> `reach(d): … is walked but no resource block for it was found`).
3. Slice 8: Guard 6 RED rows, then the budget in `memoText`; record each cache's peak key-character total from an instrumented full suite run (budget ≥ 1.25× the largest). G7 sweep: zero differences.

### Phase 9 — Half C: wording and rows (slice 9)

1. The three wording sites; the F loop extended and its `print_results` floor bumped.
2. The `hclText = true` row; the `word.` heredoc row per Half C (a).

## Test Scenarios

- `bash plugins/soleur/scripts/pipeline-tally.test.sh`, `bash plugins/soleur/test/ralph-loop.test.sh` (unchanged, must stay green), `bash plugins/soleur/skills/review/test/emit-review-trailer.test.sh`, `bash plugins/soleur/skills/review/test/fix-round-cap.test.sh`, `bash plugins/soleur/skills/review/test/ci-red-reduced-eligible.test.sh` (unchanged, must stay green: `capped` is not taught to it), `bun test plugins/soleur/test/review-tier-parity.test.ts`.
- `bun test plugins/soleur/test/terraform-target-parity.test.ts` after every Half B slice; declared `test(` count ≥ `TEST_FLOOR`, floor bumped exactly by the rows each slice adds.
- `bash plugins/soleur/test/ship-battery-refusal-wait.test.sh`, `bash plugins/soleur/test/ship-battery-owed.test.sh`.
- `bash plugins/soleur/test/c4-count-parity.test.sh` -> `Passed: 13 Failed: 0`.
- Revert check (#13917 Done-when): for slices 4, 6, 8, revert the production line locally and confirm the slice's RED rows fail, then restore; for slice 3 the revert check is Guard 4 row 3 only (both loops already count on blank text, so rows 1, 2, 4, 5 are checked by applying each listed mutation to `hclBlockEnd`); record in `equivalence-sweep.md`.
- G7 sweep record per Half B slice in `equivalence-sweep.md`.
- `python3 scripts/lint-skill-body-budget.py --base origin/main` passes.
- Discoverability: `bash plugins/soleur/skills/review/scripts/fix-round-cap.sh` prints a `fix-round-cap:` line.

## Risks

- **Rebase conflict with #13894**, which edits `terraform-target-parity.test.ts` by +7 -2. The move is about 100 lines of lexer core (ruling G8), so a conflict is unlikely; if it lands first, rebase before slice 1 and re-run the slice-1 sweep.
- **Self-pins on moved text.** The suite reads its own source (skip/only scan, `test(` count). Moving the lexer must not drop a `test(` row or move code a text pin anchors on; slice 1 re-runs the full suite and the sweep.
- **Escalation miscount.** A squash or rebase that drops trailers makes the count low (more panels, safe direction). A forged `Reviewed-Fix-Panel: escalated` trailer lowers review cost — inside ADR-267's trusted single-operator model; recorded in the ADR residual.
- **This PR's own review cost.** The cap lands with this PR, so its own review runs under the old contract until Phase 3 lands on the branch; the review skill on this branch reads the branch copy. Slices are kept small and behaviour-neutral where possible so each fix round stays narrow.
- **`stripComments` classification errors (slice 2).** A site classified wrongly is still byte-identical, so no verdict moves (verdict-neutral by construction); the follow-up's YAML-correct reader (#13940) is where a misclassification would matter.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold fails `deepen-plan` Phase 4.6.
- `hclBlankText` blanks string VALUES, so `type = "ssh"` reads as `type = "   "` there: test the attribute name on blank text and read the value from the same span of the raw text (Guard 5 row 3).
- `--max-escalations` must not set `caps_given`: a ledger already latched `capped=<dim>` plus a bare one-shot init would otherwise take the `capped-reset` path and refund the other budgets.
- `stop-hook.sh` skips a `cap:` token whose dim is absent from the `tally:` line; `cap:escalations` relies on that and must never be added to the `tally:` line (Guard 2 row 5).
- `fix-round-cap.sh` reads `refs/remotes/origin/main`; a stale ref widens the range. The caller refreshes `origin/main` first, as for `ci-red-reduced-eligible.sh`.
- `review/SKILL.md` is 5 bytes under its `skill-body-budget.json` ceiling: do not edit it; the ceiling can only move in a separate PR.
- `emit-review-trailer.sh` dedups on `Reviewed-Fix-Range` and exits 0 "already exists — skipping" when the same range was attested before. Each fix round attests a new fix range, so the cap count is unaffected; never re-attest one range under a second mode.
- After a `capped` round, `ci-red-reduced-eligible.sh` reads the `capped` commit as uncovered (`COVER_ROUND_RE` is `^(full|escalated)( |$)`), so a later CI-red fix is `ineligible:uncovered-commit` and takes the cap/escalation path. That is fail-closed and intended; its test stays unchanged.
- Item 4 of `risk-tier-and-fix-rounds.md` must link the script relatively (`](../../scripts/fix-round-cap.sh)`) — `review-tier-parity.test.ts` pin 5 forbids `${CLAUDE_PLUGIN_ROOT}/` there — and must not write an `ineligible:` string for a cap verdict (pin 3 requires every `ineligible:<reason>` in item 4 to be one of the 16 REASONS).
- `apps/web-platform/infra/**/*.tf` as a git pathspec drops the 68 top-level files; enumerate with `git ls-files apps/web-platform/infra/ | grep -E '\.tf$'`.
- `write-budget-marker.sh <dim>` greps `${dim}=` unanchored; for `escalations` it would match inside `cap:escalations=N`, which is why it refuses that dim.
- Moving code a literal-match pin greps breaks the pin (`2026-07-07-refactoring-a-shape-a-drift-guard-greps-breaks-the-guard.md`); grep the suite for each moved name before slice 1.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "do both in the same PR" [brief] | single PR, Phases 1-9 | mapped |
| 2 | "After 2 escalated full panels on the same PR, any further fix gets ONE verification seat over the fix diff, not another class panel." [issue #13922] | Phase 2 `fix-round-cap.sh`; Phase 3 item 4 | mapped |
| 3 | "Remaining honest-edit P1s still block. P2 and P3 findings are filed." [issue #13922] | Phase 3 item 4 post-cap loop (ruling F6) | mapped |
| 4 | "The cap is recorded in `pipeline-tally.sh` as `cap:fix_rounds` at pipeline init, and shown to the operator." [issue #13922] | Phase 1 (`cap_escalations`, ruling F1); one-shot Step 0d `armed:` line | mapped |
| 5 | "An operator decision can lift or lower the cap. A domain ruling still cannot waive escalation" [issue #13922] | Phase 2 `--cap` argv, Phase 1 ratchet (ruling F5) | mapped |
| 6 | "the plan must say why the tool's own oracle cannot be used instead" [issue #13922] | Phase 3 `plan-sharp-edges.md` + plan SKILL.md clause | mapped |
| 7 | "the author runs an old-vs-new equivalence sweep over every real input, plus the mutants from the previous panel." [issue #13922] | Phase 3 item 5 sentence | mapped |
| 8 | "ADR-267 has the cap amendment." [issue #13922] | Phase 3 ADR addendum | mapped |
| 9 | "`one-shot` and `review` read `cap:fix_rounds` from the tally." [issue #13922] | Phase 3 one-shot/review edits; `fix-round-cap.sh` reads `show` | mapped |
| 10 | "A test pins the downgrade from a class panel to a single verification seat." [issue #13922] | `fix-round-cap.test.sh`, Guard 3 | mapped |
| 11 | "Extract the HCL lexer (`hclLine`, `hclLexText`, the heredoc helpers, `memoText`) into `plugins/soleur/test/lib/hcl-text.ts`." [issue #13917] | Phase 4 | mapped |
| 12 | "Route `g2eStrip` / `g2eClose` and the brace-matching loops … through it, as a single `hclBlockEnd`." [issue #13917] | Phase 6 for two loops | descoped — justification: ruling G2 (G2e is the #9927 independent anchor) and G1 (five other loops); tracked #13940 |
| 13 | "Add one `shellLogicalLines(text)`, built on `logicalRunLines`. Route `g2Code`, the luks/relay deny-scans … and the sites that use only `stripShellLineComments` through it." [issue #13917] | Phase 7 for `g2Code` | descoped — justification: ruling G4 (deny-scans read YAML; shell-only sites already correct); tracked #13940 |
| 14 | "Rename `stripComments` to `stripHclComments`." [issue #13917] | Phase 5 | mapped |
| 15 | "Make bound(a) a transitive walk from the main plan's parsed `-target` args, reusing the bridge walk." [issue #13917] | — | descoped — justification: ruling G6 (the bridge walk over-approximates, fail-open for a must-reach property); tracked #13940 |
| 16 | "Make `isSshProvisioned` and the prevent_destroy check count braces on `hclBlankText`" [issue #13917] | Phase 8 slice 6 | mapped |
| 17 | "Add a row for the null-body arm" [issue #13917] | Phase 8 slice 7 | mapped |
| 18 | "Cap the memo caches by total characters, not by entry count." [issue #13917] | Phase 8 slice 8 | mapped |
| 19 | "Two more P3s from the #13826 verification seat" [issue #13917 comment] | Phase 9 | mapped |
| 20 | "Three wording P3s from the #13826 drift-fix seat" [issue #13917 comment] | Phase 9 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Files to Create/Edit, Half A | asks 2-10 | asked |
| Files to Create/Edit, Half B | asks 11-18 | asked |
| Files to Edit, Half C | asks 19-20 | asked |
| `emit-review-trailer.sh` `--mode capped` / `Reviewed-Fix-Panel` | — | inferred — justification: the count of escalations (ask 2) needs a label that survives count derivation, and the post-cap round needs an attestation that is not branch coverage (rulings F2, F4) |
| `stripYamlViaHclRules` | — | inferred — justification: the rename (ask 14) would otherwise give ~40 YAML callers a false name (ruling G3) |
| `ci-run-diagnosis.md` cap check | asks 2, 9 | asked — the second site that routes a post-verification fix (ship Phase 7) |
| `retry-budget-ruling.md`, `write-budget-marker.sh` refusal | — | inferred — justification: the post-cap halt (ask 3) would otherwise be recorded as `not-capped` or with a wrong count |
| `equivalence-sweep.ts` / `.md` | ask 7 ("the author runs an old-vs-new equivalence sweep") | asked |
| Follow-up issue #13940 | — | inferred — justification: `wg-when-deferring-a-capability-create-a` for the descoped asks 12, 13, 15 |

### Split Assessment

- Subsystems touched: 5 — `plugins/soleur/scripts/`, `plugins/soleur/skills/review/`, `plugins/soleur/skills/{one-shot,plan,ship}/`, `plugins/soleur/test/`, `knowledge-base/engineering/architecture/`
- Planned files: 24 | Estimated changed lines: about 1,000 (Half A about 560, Half B about 350 excluding the moved block, Half C about 30, sweep script about 80)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the threshold fires, but the operator's instruction "do both in the same PR" decides it; the halves share no file, and the commit slicing keeps each review fix round narrow.

## Acceptance Criteria

- [ ] AC1: `bash plugins/soleur/skills/review/test/fix-round-cap.test.sh` passes, with rows for every Guard 1 mutation (2 escalations + cap 2 -> `fix-round-cap: capped escalations=2 cap=2 source=default shas=…` rc 0; git error -> `fix-round-cap: unknown` rc 2; `--cap 0` rc 2; argv beats tally; one commit with two escalated trailers counts 1).
- [ ] AC2: `bash plugins/soleur/scripts/pipeline-tally.test.sh` passes; `init --max-escalations 2` prints `armed:` containing `cap:escalations=2`; `show` keeps it after `incr seats`; the `tally:` line is unchanged; `gate escalations` is refused.
- [ ] AC3: `bash plugins/soleur/test/ralph-loop.test.sh` passes unchanged (`git diff --quiet origin/main...HEAD -- plugins/soleur/test/ralph-loop.test.sh`), and `write-budget-marker.sh escalations` exits 2 writing nothing (row in `pipeline-tally.test.sh`), and its header says "exits 0 except for a cap-only dim".
- [ ] AC4: `bash plugins/soleur/skills/review/test/emit-review-trailer.test.sh` passes with `--mode capped` -> `Reviewed-Fix-Round: capped 1/1 agents`, `--mode escalated --agents-ran ≥1` writing `Reviewed-Fix-Panel: escalated`, and `--agents-ran 0` writing none; `ci-red-reduced-eligible.test.sh` unchanged and green.
- [ ] AC5: `bun test plugins/soleur/test/review-tier-parity.test.ts` passes, with the Guard 3 test pinning `fix-round-cap.sh` before `ci-red-reduced-eligible.sh` in both item 4 and `ci-run-diagnosis.md`.
- [ ] AC6: ADR-267 carries `## Addendum 2026-12-10: escalation cap` naming `cap_escalations` as the issue's `cap:fix_rounds` and the `source=default` residual; `one-shot/SKILL.md` Step 0d names `--max-escalations 2` and Step 5 names `fix-round-cap.sh --cap`; `review/SKILL.md` is unchanged (`git diff --quiet origin/main...HEAD -- plugins/soleur/skills/review/SKILL.md`); `python3 scripts/lint-skill-body-budget.py --base origin/main` exits 0.
- [ ] AC7: `grep -c "tool's own oracle" plugins/soleur/skills/plan/references/plan-sharp-edges.md` ≥ 1 and `grep -c 'equivalence sweep' plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md` ≥ 1.
- [ ] AC8: `grep -nE '\bstripComments\b' plugins/soleur/test/terraform-target-parity.test.ts | grep -vE '^[0-9]+:\s*(//|\*|/\*)'` prints nothing (no call, no bare reference; stale comment mentions at the old lines 320-331, 1213, 5228, 10149 are reworded) AND `grep -cE '^export function hclLine\b' plugins/soleur/test/lib/hcl-text.ts` -> 1 AND `grep -cE 'from "\./lib/hcl-text"' plugins/soleur/test/terraform-target-parity.test.ts` ≥ 1 AND the `equivalence-sweep.md` per-kind table sums to 82.
- [ ] AC9: `bun test plugins/soleur/test/terraform-target-parity.test.ts` passes, and `[[ $(grep -cE '^\s*test\(' plugins/soleur/test/terraform-target-parity.test.ts) -eq $(sed -n 's/^const TEST_FLOOR = \([0-9]*\);$/\1/p' plugins/soleur/test/terraform-target-parity.test.ts) ]]` (549 = 549 at plan time).
- [ ] AC10: `knowledge-base/project/specs/feat-one-shot-13922-13917-fix-round-cap-hcl-lexer/equivalence-sweep.md` exists with one section per Half B slice 1-6 and 8 (inputs compared with the 91/114 file counts, differing outputs with explanation, slice 1 = 0), the 82-site per-kind table, the revert checks, the cache peaks, and the Half C (a) probe; the PR body links it.
- [ ] AC11: `bash plugins/soleur/test/ship-battery-refusal-wait.test.sh` and `bash plugins/soleur/test/ship-battery-owed.test.sh` pass; the F loop names three literals; `battery-refusal-wait.md` names three triggers.
- [ ] AC12: `bash plugins/soleur/test/c4-count-parity.test.sh` -> `Passed: 13 Failed: 0`.
- [ ] AC13: the PR body carries `Closes #13922` and `Closes #13917`, and links #13940 for the descoped items.

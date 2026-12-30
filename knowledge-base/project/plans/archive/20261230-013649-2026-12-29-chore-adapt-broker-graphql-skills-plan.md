---
title: "chore: adapt skills that read broker-refused GraphQL linked fields"
type: fix
date: 2026-12-29
slug: adapt-broker-graphql-skills
branch: feat-one-shot-14942-adapt-broker-graphql-skills
issue: 14942
closes: 14942
priority: p2-medium
domain: engineering
brand_survival_threshold: aggregate pattern
---

# chore: adapt skills that read broker-refused GraphQL linked fields

## Enhancement Summary

**Deepened on:** 2026-12-29
**Sections enhanced:** Observability, Guard Contract, Proposed Solution (§1–§3), Technical Considerations, Acceptance Criteria, Test Scenarios (and propagated to `tasks.md`)
**Research/review passes used:** Verify-the-Negative + Security Sentinel Pass, Test Design + Guard Contract + Pattern Recognition Pass, Skill Prose + Byte-Budget + Cross-Guard Compatibility Pass (plus prior CTO Ruling T1/T2, CPO Advisory Assessment, SpecFlow Edge-Case Analysis, Repo Research, Learnings Research, Functional Overlap Check)

### Key Improvements
1. **Preflight Check 10 + `.mjs` coverage on `discoverability_test`:** Replaced the shell-active-token `python3 -c` command (which Check 10's `SUBST_REJECT_RE` rejected on `;`, `|`, `` ` `` and which missed `feature-orchestrator.mjs:1194`'s JS array syntax `"--json", "..."`) with a YAML folded-scalar single-expression `python3 -c` verified live against `parse-form-a.awk`, `probe-verb-gate.sh`, and `discoverability-test-parser.ts` (catches all 4 bundled files on HEAD, zero shell-active tokens).
2. **Closed security & shape holes in `feature-orchestrator.mjs`:** Hardened `queryExternalPrClosingIssues` to reject non-plain-object elements (`[null]` -> `gh-pr-closing-issues-shape` -> `pr-closing-issues-unverified`), replaced permissive `Number(issue.number)` coercion (`Number(true) === 1`) with `Number.isSafeInteger(issue.number)`, and required canonical URL / same-repo matching when `issue.url` is present to prevent cross-repo closing-link spoofing.
3. **Anti-vacuity & corpus-scoping fixes for Guard 1 (`components.test.ts`):** Scoped Guard 1 to `execSurfaceFiles().filter((f) => f.file.startsWith("plugins/soleur/"))` plus `plugins/soleur/{skills,scripts,hooks}/**/*.mjs` (preventing false failure on out-of-scope ops runbook `git-data-luks-cutover-5274.md:1655`), widened bundling regexes to all 5 shell `--json` spellings + JS array argv, and narrowed `findUndisclosedClosingFieldDocs` from vacuous whole-file matching to per-invocation local windows (9/9 live invocations RED on current HEAD; catches two-invocation laundering and HTML-comment laundering).
4. **Byte-verified wording budgets (>=77 B headroom on all 4 lifecycle `SKILL.md` files):** Verified concrete before/after edits yielding 103 B (`brainstorm`), 146 B (`plan`), 77 B (`ship`), and 131 B (`review`) headroom with zero directive/condition/test-pin loss, plus exact `T77` blueprint (mirroring `T66`) for `feature-orchestrator-graph.test.sh`.

### New Considerations Discovered
- `brainstorm/SKILL.md:228` must distinguish valid `[]` (`CLOSED (no linked closing PR recorded)`) from broker refusal (`CLOSED (closing PR link unverified — can't be read in this session)`).
- `collision-gate.md:20` interactive `AskUserQuestion` option labels on unverified MERGED hits must use `.number`/`.url` only (never `.title`) to preserve attacker-authored-title quarantine.
- `epic-close-sweep.md` must place the concise refusal disclosure inside numbered item `1.` (before `2.`) and `closing-field-assert.md` inside paragraph `5` so per-invocation Guard 1 windows bind directly to each live invocation.

## Overview

In a web session with the credential broker enabled (`#14892`, PR `#14894`, merged as `ef0d25d514`), `gh` GraphQL reads are checked and rewritten against the closed field table in `apps/web-platform/server/credential-broker/graphql-fields.ts`. Two `--json` fields read by Soleur's own skills are refused with subreason `graphql-field` because neither has been measured with a hidden private linked item:

- `closedByPullRequestsReferences` (read alongside `state` in `one-shot/references/collision-gate.md`, `plan/SKILL.md`, and `brainstorm/SKILL.md`)
- `closingIssuesReferences` (read in `one-shot/references/collision-gate.md`, `ship/SKILL.md`, `ship/references/closing-field-assert.md`, `ship/references/epic-close-sweep.md`, `review/SKILL.md`, and `feature-orchestrator/scripts/feature-orchestrator.mjs`)

Because `gh` fails the entire command when any requested `--json` field is refused, bundling `state` or core PR metadata with either field drops `state` completely — causing `one-shot`'s collision gate to warn-and-skip on already-closed issues, breaking premise validation, and blinding `feature-orchestrator.mjs` even on nodes with no child issue. Issue `#14942` blocks turning `FLAG_CREDENTIAL_BROKER` on (CPO ruling, 2026-12-29).

Per CTO rulings T1 and T2 (2026-12-29, recorded in `knowledge-base/project/specs/feat-one-shot-14942-adapt-broker-graphql-skills/decision-challenges.md`), both fields stay refused in `graphql-fields.ts` (`FLAG_CREDENTIAL_BROKER` remains `0` in dev and prd), and all seven skill/reference files plus `feature-orchestrator.mjs` are adapted so that:

1. `state` (and `title` / core PR metadata) is always fetched in its own broker-allowed `gh` command, never bundled with `closedByPullRequestsReferences` or `closingIssuesReferences`.
2. Any refusal or non-zero exit when querying `closedByPullRequestsReferences` or `closingIssuesReferences` is explicitly reported as unverified ("could not be checked in this session") and never interpreted as "no linked pull request", "closes nothing" (`[]`), or "citation, continue".
3. `feature-orchestrator.mjs` queries `closingIssuesReferences` in a separate `gh pr view` call only when `merged && normalizeIssueNumber(node.issue)` is truthy, validates element shape and same-repo identity strictly, and fails closed with `pr-closing-issues-unverified` + `transportOk: false` on refusal or malformed JSON shape (without blinding `verifyScopeContainment` or breaking `negative-state` recording on unmerged PRs).
4. Automated regression tests in `plugins/soleur/test/components.test.ts` and `plugins/soleur/test/feature-orchestrator-graph.test.sh` guard every adapted surface, while all four budgeted lifecycle `SKILL.md` files stay strictly within their `origin/main` byte ceilings with >=77 bytes of headroom.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; dirs=apps/web-platform — note: this PR edits `plugins/soleur/` only, not `apps/web-platform/`)

## Research Insights

### Premise Validation (Phase 0.6)

- `#14942`: verified `OPEN` (`priority/p2-medium`, `type/chore`, `domain/engineering`), Draft PR `#14963` is this branch's own draft PR (`collision-precheck.sh` returned only `#14963`).
- `#14892`: verified `CLOSED`, resolved by PR `#14894` (`MERGED` at `ef0d25d514a50b8125902d83951946c3be681d2e`).
- Broker state verified in `apps/web-platform/server/credential-broker/graphql-fields.ts:102-145`, `graphql-read.ts:126-127`, `vend-agent-text.ts:127,366`, and `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md:411-412,428`: neither `closedByPullRequestsReferences` nor `closingIssuesReferences` is in `GRAPHQL_KINDS`; both return `graphql-field`; `vend-agent-text.ts:366` explicitly tells agents never to report them as empty.
- Prior rulings verified in `knowledge-base/project/specs/archive/20261229-201346-feat-broker-graphql-repo-check/plan-rulings.md`: CLO part 3 point c (`:545-546`) & condition 4 (`:557-558`, "Any further rewrite, omission or added field comes back to the CLO first"); CPO 2026-12-29 item 4 (`:592-594`, "`#14942`, to adapt these skills, blocks turning the flag on, not this merge").
- Empirical GitHub REST check on `jikig-ai/soleur` issue `#14892` / PR `#14894`: `GET /repos/jikig-ai/soleur/issues/14892/timeline` mixes PR `#14894` with 10 other `cross-referenced` items and emits `closed` with `commit_id: null`; `GET /repos/jikig-ai/soleur/pulls/14894` has no closing-issues field. GitHub REST does not expose authoritative closing links.
- Repo-wide grep confirmed all 8 non-test plugin files (`one-shot/references/collision-gate.md`, `plan/SKILL.md`, `brainstorm/SKILL.md`, `ship/SKILL.md`, `ship/references/closing-field-assert.md`, `ship/references/epic-close-sweep.md`, `review/SKILL.md`, `feature-orchestrator/scripts/feature-orchestrator.mjs`). Three non-plugin files outside `plugins/soleur/` (`scripts/board/set-board-status.sh:140`, `scripts/jump-flip-preflight.sh:1554`, and ops runbook `knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md:1655`) run in GitHub Actions (`board-status-sync.yml` with `INSTALL_TOKEN`) or operator-local ops — outside brokered web sessions and out of scope.
- Pre-existing bug caught during SpecFlow verification: `plugins/soleur/skills/plan/SKILL.md:130` writes `gh pr view <N> --json state,merged`, which is invalid in `gh` CLI (`merged` is not a valid `--json` field; `state,mergedAt` is the valid pair, matching `brainstorm/SKILL.md:68`).

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. Every skill/reference doc and script that reads `state` (or core PR metadata) alongside `closedByPullRequestsReferences` or `closingIssuesReferences` fetches `state` / core metadata in a separate `gh` command so a `graphql-field` refusal never drops `state`.
2. Whenever a `closedByPullRequestsReferences` or `closingIssuesReferences` query fails or is refused, the skill/script explicitly reports that the linked-item check could not be made (unverified) — never treating refusal as "no linked pull request", "closes nothing" (`[]`), silent "not triggered", or "citation, continue".
3. `feature-orchestrator.mjs` never requests `closingIssuesReferences` in its primary `queryExternalPr` call, queries it separately only when `merged && normalizeIssueNumber(node.issue)` is truthy, rejects malformed/non-object shapes and cross-repo URL spoofing, and fails closed with `pr-closing-issues-unverified` + `transportOk: false` on refusal or malformed JSON shape while keeping `verifyScopeContainment` active and leaving unmerged negative-receipt recording intact.
4. All four budgeted lifecycle `SKILL.md` files (`brainstorm`, `plan`, `ship`, `review`) finish >=50 bytes (measured target: >=77 B) below their `origin/main` ceilings in `plugins/soleur/test/skill-body-budget.json` without touching `skill-body-budget.json`, dropping existing conditions, or violating `plugin-root-anchoring.test.ts` (W4), `components.test.ts`, `changed-path-readers.test.sh`, or `pr-merge-poll.test.ts`.
5. Automated regression tests catch accidental re-bundling of `state` + closing fields across `plugins/soleur/` (markdown + `.mjs`) and per-invocation missing refusal disclosures, and verify every `feature-orchestrator.mjs` closing-field permutation.

**Cut List:**

- Widening `apps/web-platform/server/credential-broker/graphql-fields.ts` to allow the two fields -> cut per CTO ruling T1 (Option A): unmeasured with hidden private linked item under App token (`ADR-325:411-412`), legally owned by `soleur:legal:clo` (`plan-rulings.md` CLO part 3 condition 4), and does not fix skill-side `state` bundling.
- Replacing closing-link reads with GitHub REST API (`issues/{n}/timeline` / `pulls/{n}`) or PR body regex -> cut per CTO ruling T1 & T2: empirical REST probe proved REST cannot distinguish closing links from cross-references, and `closing-field-assert.md:5` already proves body regex fails on sidebar links and negated prose.
- Creating a shared wrapper script under `plugins/soleur/scripts/` or a new top-level `plugins/soleur/references/` directory -> cut: Functional Overlap Check confirmed no such shared wrapper/directory exists; existing per-skill `references/` files (`collision-gate.md`, `closing-field-assert.md`, `epic-close-sweep.md`) and `components.test.ts` already cover the surface cleanly.
- Editing `scripts/board/set-board-status.sh`, `scripts/jump-flip-preflight.sh`, and `knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md` -> cut: verified non-plugin ops files running outside brokered web sessions.
- Rewriting `gh pr list --search` (`graphql-search`) probes in `collision-gate.md` -> cut from `#14942` scope (CPO noted as adjacent follow-up; we only add the missing non-zero exit warning on Bullet 1's `linked:issue` probe so refusal is never silently read as "no linked PRs").

### Byte-Ceiling Baseline & Test Constraints

Measured on current HEAD (`scripts/lint-skill-body-budget.py --base origin/main` checks whole-file `st_size <= ceiling`):

| File | Current bytes | Ceiling (`skill-body-budget.json`) | Current headroom | Deepen-verified target | Resulting headroom |
|---|---:|---:|---:|---:|---:|
| `plugins/soleur/skills/brainstorm/SKILL.md` | 140,969 | 141,000 | 31 B | <= 140,900 B (sketch: 140,897 B) | >= 100 B |
| `plugins/soleur/skills/plan/SKILL.md` | 119,940 | 120,000 | 60 B | <= 119,860 B (sketch: 119,854 B) | >= 140 B |
| `plugins/soleur/skills/ship/SKILL.md` | 273,904 | 273,955 | 51 B | <= 273,885 B (sketch: 273,878 B) | >= 70 B |
| `plugins/soleur/skills/review/SKILL.md` | 475,865 | 475,921 | 56 B | <= 475,800 B (sketch: 475,790 B) | >= 121 B |

- **Skill Description Budget (Phase 1.8):** Zero YAML frontmatter `description:` edits — skipped silently.
- **Do-Not-Touch Test Pins (verified by Deepen Pass 3 across all 93 referencing test/script files):**
  - `plan/SKILL.md:122` (`^### 0\.6\.` — `plan-skeleton-checkpoint.test.ts:116`) and `:137` (`collision-precheck.sh` / `gh pr list --state open --search` — `collision-precheck.test.sh:181-182`).
  - `ship/SKILL.md:1720` (`./scripts/auto-close-scan.sh` — `apps/web-platform/test/fixtures/plugin-root-skills-ratchet.tsv:65`; do NOT add another `./scripts/auto-close-scan.sh` path in code context on `:1718`; keep markdown link `[closing-field-assert.md](../references/closing-field-assert.md)` per `components.test.ts:240,298`).
  - `collision-gate.md:1-3` (W4a plugin-root notice — `plugin-root-anchoring.test.ts:2071`), `:27` (`gh pr diff <M> --name-only` — `changed-path-readers.test.sh:1912`), `:42` (`ONESHOT_BLOCK` — `pr-overlap-preflight.test.sh:53,1318`), `:44` (`ONE_SHOT_CLAUSE` — `go-hold-routing.test.sh:776-780`).
- **Applicable Institutional Learnings:**
  - `2026-11-17-merge-queue-ate-byte-headroom-and-cla-startup-failure-needs-reopen.md`: Leave >=50 B headroom on any edited budgeted `SKILL.md` so concurrent merges in the merge queue do not push the file over ceiling.
  - `2026-09-23-compressing-prose-to-fit-a-byte-ceiling-dropped-the-conditions-that-made-it-correct.md` & `2026-05-29-agents-byte-budget-trim-from-rationale-not-directive.md`: Trim only verbose `**Why:**` historical narrative (preserving all directives, conditions, regexes, and learning paths) and diff clause-by-clause; NEVER raise `skill-body-budget.json` in a feature PR (`2026-11-03`).
  - `2026-11-27-extending-read-surface-references-across-lifecycle-skills-hits-w4-and-byte-ceilings.md`: Do NOT insert `${CLAUDE_PLUGIN_ROOT}/` into `closing-field-assert.md` or `epic-close-sweep.md` (neither is a W4 Read-surface doc today; verified against `plugin-root-anchoring.test.ts:1901-1940` that `[closing-field-assert.md](../../ship/references/closing-field-assert.md)` in `review/SKILL.md:1420` is W4/W2-compliant).
  - `2026-11-28-a-cli-hint-on-stderr-switched-off-every-open-arm-of-the-merge-poll.md`: NEVER merge stderr into stdout (`2>&1`, `|&`, `&>`, `2>/dev/stdout`) on `gh` commands (`pr-merge-poll.test.ts:553-606,732-834` fails CI on stderr merges in `plugins/`).
  - `2026-09-17-the-sentence-i-wrote-to-prevent-the-close-is-what-assigned-it.md`: Never certify clean from PR body prose or `auto-close-scan.sh` alone (text-only, blind to sidebar links); never write unbroken closing keywords next to `#<N>` in prose examples.
  - `2026-12-29-my-probe-took-a-missing-field-for-a-hidden-one.md` & `2026-12-29-the-runbook-check-read-an-error-body-as-zero-rows.md`: Never let a missing/null field or error body collapse to `0`/`[]` (`jq` `null | length` is `0`).
  - `2026-06-15`, `2026-07-18`, `2026-08-06`, `2026-09-17` collision-gate learnings: Preserve explicit `--state` on every `gh pr|issue list --search` (`components.test.ts`), preserve `gh pr diff <M> --name-only` verbatim (`changed-path-readers.test.sh:1912`), preserve post-planning re-probe over ALL refs, and never treat a refused `closingIssuesReferences` discriminator as "citation, continue".

## Problem Statement / Motivation

When `FLAG_CREDENTIAL_BROKER=1`, the broker's GraphQL rewriter (`apps/web-platform/server/credential-broker/graphql-read.ts:126-127`) refuses any query requesting `closedByPullRequestsReferences` or `closingIssuesReferences` with `graphql-field`. Seven skill/reference files and one orchestrator script currently either:

1. Bundle `state` / core PR metadata with `closedByPullRequestsReferences` or `closingIssuesReferences` in one `gh` call — causing the entire read to fail and silently losing `state` or `files` (`collision-gate.md:11`, `plan/SKILL.md:130`, `brainstorm/SKILL.md:68,228`, `feature-orchestrator.mjs:1194`).
2. Lack explicit refusal/unverified handling when `closingIssuesReferences` or `closedByPullRequestsReferences` fails — risking silent fail-open ("no linked PR", "citation, continue", "closes nothing" `[]`, silent epic-close skip) or misleading error codes (`pr-does-not-close-child-issue` on refusal in `feature-orchestrator.mjs:1430-1431`).

## Proposed Solution

### 1. Skill & Reference Adaptations (CTO Ruling T1 + CPO Wording Contracts + SpecFlow & Deepen Refinements)

Every adapted skill follows three shared rules matching `vend-agent-text.ts:127,366`:
- **Split `state` / core fields** into a broker-allowed `gh` command run FIRST.
- **Query the linked field only in a separate command** (and only when needed — e.g., when `state == "CLOSED"` or on a PR closing check); never retry unchanged on refusal.
- **Disclose unverified explicitly in plain language** — never equate refusal, non-zero exit, or non-array/`null` JSON with empty (`[]`, "no linked PR", "closes nothing", "citation, continue", or silent "not triggered"), and never expose raw internal subreason tokens like `graphql-field` in user-facing text.

Per-file changes:

1. **`plugins/soleur/skills/one-shot/references/collision-gate.md`** (lines 11–28):
   - **Step 1 (`:11`):** Run `gh issue view <N> --json state --jq '.state'` first. If it exits non-zero or prints empty, emit `WARNING: gh issue view #<N> failed; skipping collision check for this ref` and continue (fail-open on transport flake).
   - **Step 2 (`:13-17`):**
     - `state == "CLOSED"` + `FILE_PATH_TARGET=false`: **ABORT unconditionally.** Run `gh issue view <N> --json closedByPullRequestsReferences --jq '[(.closedByPullRequestsReferences // [])[] | select(.isCrossRepository | not) | .number]'` ONLY as best-effort enrichment for the abort message: if it returns a PR number, show `(closed by PR #<closed_by[0]>)`; if it returns `[]`, omit the PR number; if it exits non-zero (e.g., broker refusal), **still ABORT** and state `(closing PR link could not be checked in this session)` — never retry unchanged, never fall through to Step 1's fail-open continue, and never claim "no closing PR".
     - `state == "CLOSED"` + `FILE_PATH_TARGET=true`: skip `closedByPullRequestsReferences` entirely; emit advisory warning and continue.
     - `state == "MERGED"`: skip `closedByPullRequestsReferences` entirely; emit existing unconditional advisory warning and continue.
   - **Step 3 (`:19-28`, `state == "OPEN"`):**
     - On `linked:issue` probe (`gh pr list --search "linked:issue #<N>" --state all ...`): keep `--state all` intact (`components.test.ts`), and add explicit non-zero exit handling (`WARNING: linked:issue probe for #<N> failed; collision check incomplete`) so broker refusal or transport failure is never read as "no linked PRs".
     - On the `closingIssuesReferences` cited-predecessor discriminator (`:20`): require exit 0 AND a JSON array before treating `#N` absent as a citation; if `gh pr view <surfaced-PR> --json closingIssuesReferences` exits non-zero (broker refusal/transport error) or returns malformed/non-array/`null` JSON, **fail closed to the MERGED-linked collision disposition** — never retry unchanged and never classify refusal as `#N` absent / citation! Interactive mode pauses via `AskUserQuestion` (building option labels/descriptions from `.number` and `.url` ONLY — never `.title`, preserving the attacker-authored-title quarantine on lines 22–26) stating the closing-link check can't be read in this session so whether PR `#<M>` closed `#<N>` or only cited it is unverified; headless logs a prominent unverified-collision warning naming `#<M>`. Preserve `gh pr diff <M> --name-only` verbatim (`:27`, `changed-path-readers.test.sh:1912`), lines `1-3` (W4a notice), and lines `42` & `44` verbatim (`pr-overlap-preflight.test.sh`, `go-hold-routing.test.sh`).

2. **`plugins/soleur/skills/plan/SKILL.md`** (lines 130, 133, 135; target `<= 119,860 B`, >=140 B headroom):
   - **Line 130:** Split `gh issue view <N> --json state,title` from `gh issue view <N> --json closedByPullRequestsReferences` and fix invalid `gh pr view <N> --json state,merged` -> `gh pr view <N> --json state,mergedAt`. Query `closedByPullRequestsReferences` only when issue `state == "CLOSED"`. If that second call fails/is refused, **still treat `state == "CLOSED"` as a stale premise**, never retry unchanged or claim "no closing PR", surface via `AskUserQuestion` (`"Issue #N is already CLOSED (the closing PR can't be read from this session). Re-scope, or close as done?"`), and note `closing PR link unverified` in `Premise Validation` (naming PR `#M` when readable). If `state,title` itself fails, record `#N` state as unverified.
   - **Lines 133 & 135:** Trim ~340 bytes of verbose historical `**Why:**` prose in Phase 0.6 items 4–5 (keeping every directive, corollary, issue ref `#5087`/`#5096`/`#8076`, and learning path verbatim; clause-by-clause diff verified) so net delta is ~`-86 B` (`119,854 B`, **146 B headroom**). Do NOT touch lines `122` or `137`.

3. **`plugins/soleur/skills/brainstorm/SKILL.md`** (lines 68 and 228; target `<= 140,900 B`, >=100 B headroom):
   - **Line 68 (Pre-worktree premise probe):** Fall back from `gh pr view <ref> --json state,mergedAt` to `gh issue view <ref> --json state` FIRST (if that fails, treat `#<ref>` as unverified, never stale). Only when `state == "CLOSED"`, optionally run `gh issue view <ref> --json closedByPullRequestsReferences` for re-framing context; if refused/failed, keep `state == "CLOSED"` for stale-premise evaluation and note `closing PR link unverified` (never retry unchanged or claim "no closing PR"). Trim ~252 B of verbose `**Why:**` narrative prose in line 68 (`#3987`/`#4078`/`#4319`/`#5754` anecdotes) while preserving EVERY directive, regex, `--state all -L 200`, `git show origin/main:<named-artifact>`, issue number, filename, and all 5 learning paths verbatim.
   - **Line 228 (Dependency-chain target states):** Run `gh issue view <N> --json state` FIRST. Only when `state == "CLOSED"`, run `gh issue view <N> --json closedByPullRequestsReferences` separately: if closed by a PR outside this brainstorm's scope, record in `## Session Errors`; if **refused/failed**, still record `#N` in `## Session Errors` as `CLOSED (closing PR link unverified — can't be read in this session)`; if valid **`[]`**, record `#N` in `## Session Errors` as `CLOSED (no linked closing PR recorded)` (distinct from refusal, never conflating empty with unverified and never skipping silently). Net delta ~`-72 B` (`140,897 B`, **103 B headroom**).

4. **`plugins/soleur/skills/ship/SKILL.md`** (line 1718; target `<= 273,885 B`, >=70 B headroom) & **`plugins/soleur/skills/ship/references/closing-field-assert.md`** (lines 1, 5):
   - Keep `closing-field-assert.md` free of `${CLAUDE_PLUGIN_ROOT}/` (preserves non-W4 relative linking).
   - **`closing-field-assert.md`:** Place concise refusal/unverified disclosure inside paragraph 5 (immediately attached to the live `gh pr view <N> --json closingIssuesReferences` invocation so Guard 1's per-invocation window matches) plus explicit **Direction A** and **Direction B** sections:
     - **Direction A ("must NOT close"):** Never treat refusal, non-zero exit, or non-array/`null` output as `[]`; never retry unchanged; never certify clean from `auto-close-scan.sh` or PR body prose (explicitly noting `auto-close-scan.sh` scans text only and is blind to GitHub sidebar links). Still run `auto-close-scan.sh` on title, body, and commits as a partial check (any text hit remains a hard fix). Disclose `closingIssuesReferences: UNVERIFIED` telling the user GitHub's live closing-issue links can't be read in this session and must be verified in the PR's Development sidebar on GitHub before merge (interactive: pause via `AskUserQuestion` for confirmation; headless: emit prominent `UNVERIFIED` warning in PR/run report while keeping `auto-close-scan.sh` as a hard gate on text traps).
     - **Direction B (sibling PR monitor):** Never treat refusal, non-zero exit, or non-array/`null` output as confirmed linked OR confirmed missing; mark sibling closing-link status `UNVERIFIED`, keep the self-owned fallback armed, and after the sibling PR merges check `gh issue view <target> --json state` (broker-allowed) to verify whether the target actually closed.
   - **`ship/SKILL.md:1718`:** Update inline summary concisely: run `gh pr view <N> --json closingIssuesReferences` and require `[]` after EVERY body edit (`gh pr edit` is not re-gated); if refused/failed, never retry unchanged, read refusal as `[]`, or certify from prose/`auto-close-scan.sh` — report `closingIssuesReferences: UNVERIFIED` for GitHub verification. On a sibling hand-off, monitor its field (not a gate) with a self-owned fallback. Follow `[closing-field-assert.md](../references/closing-field-assert.md)`. (Do NOT add `./scripts/auto-close-scan.sh` in code context on `:1718` so `:1720`'s ratchet row stays at 1.) Net delta ~`-26 B` (`273,878 B`, **77 B headroom**).

5. **`plugins/soleur/skills/ship/references/epic-close-sweep.md`** (lines 20, 30–31, 52–54):
   - Keep free of `${CLAUDE_PLUGIN_ROOT}/`.
   - Place concise refusal/unverified handling **directly inside numbered item `1.`** (before `2.`, so Guard 1's per-invocation window binds to item `1.` rather than relying on line 30's unrelated Step 3 inconclusive text): on `gh pr view <PR> --json closingIssuesReferences` refusal, non-zero exit, or non-array output, never retry unchanged and never fall through to `## If not triggered: Skip to Step 4 silently`.
   - Best-effort body hint + mandatory inconclusive disclosure: inspect `gh pr view <PR> --json body` (broker-allowed) as an incomplete, non-authoritative hint for `Closes`/`Fixes`/`Resolves #<N>` (verifying `gh issue view <N> --json state` == `CLOSED` and running Steps 2–3). If an epic completion is confirmed, fire the sweep AND append a disclosure that `closingIssuesReferences` could not be read in this session so sidebar-linked closes were unverified. If no body-hinted epic completed — OR if the body read itself fails — explicitly report `epic-close sweep inconclusive for PR #<PR>: closing issue links can't be read in this session (sidebar-linked closes unverified)`.
   - Narrow `## If not triggered` (lines 52–54) so silent skip applies ONLY when Step 1 succeeded and confirmed no epic was completed.

6. **`plugins/soleur/skills/review/SKILL.md`** (line 1420; target `<= 475,800 B`, >=121 B headroom):
   - Add explicit refusal/unverified branch directly in bullet `:1420`: if `gh pr view <N> --json closingIssuesReferences` is refused/fails, never retry unchanged or certify clean from prose or `auto-close-scan.sh` (blind to sidebar links); record an explicit **unverified closing-field check** telling the user to verify closing links on GitHub before merge (`[closing-field-assert.md](../../ship/references/closing-field-assert.md)` — verified W4/W2-compliant), while still reporting visible body/commit keyword traps as blocking defects.
   - Trim redundant narrative repetition of PR `#8242`'s anecdote inside line `1420` (already captured in `closing-field-assert.md`) while keeping every condition and `cq-assert-anchor-not-bare-token` intact so net delta is ~`-75 B` (`475,790 B`, **131 B headroom**).

### 2. `feature-orchestrator.mjs` Adaptation (CTO Ruling T2 + SpecFlow & Deepen Security Fixes)

In `plugins/soleur/skills/feature-orchestrator/scripts/feature-orchestrator.mjs`:

1. **`queryExternalPr(prNumber)` (lines 1193–1203):** Remove `closingIssuesReferences` from `--json`:
   ```js
   const result = spawnSync(ghBin(), ["pr", "view", String(prNumber), "--json", "number,url,state,mergedAt,mergeCommit,headRefName,headRefOid,baseRefName,body,changedFiles,isCrossRepository,files"], { encoding: "utf8", timeout: 10000 });
   ```
   All 12 remaining fields are verified broker-allowed in `graphql-fields.ts:121-143,194-198` and `gh-queries.json`.
2. **New helpers `queryExternalPrClosingIssues(prNumber)` and `closingIssueMatchesTarget(issue, targetIssueUrl, targetIssueNumber)` (placed right after `queryExternalPr`):**
   ```js
   function queryExternalPrClosingIssues(prNumber) {
     const result = spawnSync(ghBin(), ["pr", "view", String(prNumber), "--json", "closingIssuesReferences"], { encoding: "utf8", timeout: 10000 });
     if (result.error || result.status !== 0) {
       return { ok: false, transportIncomplete: true, error: (result.stderr || result.stdout || result.error?.message || "gh pr view closingIssuesReferences failed").trim(), closing: null };
     }
     try {
       const parsed = JSON.parse(result.stdout);
       if (
         !parsed || typeof parsed !== "object" || Array.isArray(parsed) ||
         !Array.isArray(parsed.closingIssuesReferences) ||
         parsed.closingIssuesReferences.some((item) => !item || typeof item !== "object" || Array.isArray(item))
       ) {
         return { ok: false, transportIncomplete: true, error: "gh-pr-closing-issues-shape", closing: null };
       }
       return { ok: true, transportIncomplete: false, error: null, closing: parsed.closingIssuesReferences };
     } catch {
       return { ok: false, transportIncomplete: true, error: "gh-pr-closing-issues-json", closing: null };
     }
   }

   function normalizeGithubIssueRef(value) {
     const match = String(value ?? "").match(/^https:\/\/github\.com\/([A-Za-z0-9][A-Za-z0-9-]{0,38}\/[A-Za-z0-9._-]{1,100})\/issues\/([1-9][0-9]*)(?:[/?#]|$)/);
     return match ? { repo: match[1].toLowerCase(), number: Number(match[2]) } : null;
   }

   function closingIssueMatchesTarget(issue, targetIssueUrl, targetIssueNumber) {
     if (typeof issue.url === "string" && issue.url.length > 0) {
       const targetRef = normalizeGithubIssueRef(targetIssueUrl);
       const candidateRef = normalizeGithubIssueRef(issue.url);
       if (targetRef && candidateRef) return candidateRef.repo === targetRef.repo && candidateRef.number === targetRef.number;
       return normalizeIssueNumber(issue.url) === targetIssueNumber;
     }
     return Number.isSafeInteger(issue.number) && issue.number === targetIssueNumber;
   }
   ```
   - Rejects non-plain-object elements (`[null]`, primitives, nested arrays) as `gh-pr-closing-issues-shape` -> `pr-closing-issues-unverified` (no `TypeError`, no false `pr-does-not-close-child-issue`).
   - Blocks `Number(true) === 1` / `Number([555]) === 555` coercion via `Number.isSafeInteger(issue.number)`.
   - Blocks cross-repo spoofing (`Closes https://github.com/attacker/other-repo/issues/555` against `https://github.com/example/repo/issues/555`) whenever `issue.url` and `node.issue` are canonical GitHub URLs.
3. **`verifyExternalPrEvidence(node, receipt, postmerge, args, journal, prefetchedQuery = null, prefetchedClosingQuery = null)` (lines 1401–1445):**
   - Gate the closing-issues check on `if (merged && issueNumber)` (matching `queryCommitChecks` at lines `1423–1424` so unmerged negative receipts `paused-budget-capped` / `failed-permanent` are never corrupted into `transport-failure`!).
   - Track `let closingTransportIncomplete = false;`.
   - When `merged && issueNumber`:
     ```js
     const closingQuery = prefetchedClosingQuery ?? queryExternalPrClosingIssues(prNumber);
     if (!closingQuery.ok) {
       closingTransportIncomplete = true;
       problems.push("pr-closing-issues-unverified");
     } else if (!closingQuery.closing.some((issue) => closingIssueMatchesTarget(issue, node.issue, issueNumber))) {
       problems.push("pr-does-not-close-child-issue");
     }
     ```
   - Return `transportOk: !(checkQuery?.transportIncomplete) && !closingTransportIncomplete`.
   - Result: primary PR metadata and `external.changedPaths` still reach `verifyScopeContainment` (out-of-scope diffs still escalate to `failed-permanent` with `evidence.class = "negative-state"` and `scope-containment-violation` at lines `2892–2896`), in-scope diffs with refused closing links stay `unaccounted` with `evidence.class = "transport-failure"` and `pr-closing-issues-unverified` (recoverable once reconciled outside the broker), and valid empty `[]` (or wrong-repo link) reports `pr-does-not-close-child-issue` (`malformed-evidence`).

### 3. Regression Tests & Drift Guard (Deepen-Hardened)

1. **`plugins/soleur/test/components.test.ts`:** Add `describe("broker-refused GraphQL closing fields are isolated from state and disclose refusal", ...)` with synthesized fixtures (`cq-test-fixtures-synthesized-only`) implementing Guard 1:
   - **Corpus:** `execSurfaceFiles().filter((f) => f.file.startsWith("plugins/soleur/"))` (excludes out-of-scope `knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md:1655` and `scripts/*.sh`) PLUS `new Glob("plugins/soleur/{skills,scripts,hooks}/**/*.mjs")` excluding `*.test.mjs` tagged `surface: "js"` (asserting `feature-orchestrator.mjs` is present in the matched `.mjs` list).
   - **`findBundledClosingFieldProbes(files)`:**
     - On markdown/shell (`surface !== "js"`): fixpoint HTML-comment strip -> `ghStatements()` -> bounded `GH_VIEW_OR_LIST_CMD` (`gh issue|pr view|list`) -> extract ALL `--json` values across all 5 spellings (`--json a,b`, `--json=a,b`, `--json "a,b"`, `--json 'a,b'`, repeated `--json`, `\`-continuations) -> flag when closing field appears alongside any other field (`fields.length > 1`).
     - On JS/MJS (`surface === "js"`): strip `//` and `/* ... */` comments -> match JS argv `(["'\`])--json\1\s*,\s*(["'\`])([^"'\`\n]+)\2` AND `(["'\`])--json=([^"'\`\n]+)\4` (single-line and multi-line) -> flag when closing field appears with `fields.length > 1`.
   - **`findUndisclosedClosingFieldDocs(files)`:**
     - Triggers ONLY on live `gh issue|pr view|list ... --json ...` invocations requesting `closedByPullRequestsReferences` or `closingIssuesReferences` (ignoring rationale-only mentions like `collision-gate.md:17,21,27,34` and headings like `closing-field-assert.md:1`).
     - Evaluates **per invocation** in a bounded local window after the invocation (or closing fence), stopping at the earliest of: next live closing-field invocation (`invs[i + 1].start`), blank line `\n\n` (first non-empty paragraph after a fence), heading `\n#{1,6} `, numbered list item `\n\d+\.\s`, or 1,200 chars.
     - Checks `REFUSAL_DISCLOSURE_RE = /\b(?:unverified|could not be (?:checked|read|verified)|can(?:'|’)?t be (?:checked|read|verified)|cannot be (?:checked|read|verified)|refus(?:ed|al)|inconclusive)\b/i` (deliberately excluding bare `non-zero`).
   - **Anti-vacuity & negative controls:** Vacuity floor asserts `liveClosingProbes.length >= 9`, distinct files `>= 7`, and `jsClosingProbes.length >= 1`. Synthesized tests cover all 5 shell `--json` spellings, JS argv single/multi-line, reversed field order, two-invocation second-member in BOTH orders (disclosed-first + undisclosed-second AND undisclosed-first + disclosed-second), HTML-comment laundering negative control, rationale-only must-PASS control, and non-canonical compliant must-PASS control.
2. **`plugins/soleur/test/feature-orchestrator-graph.test.sh`:** Add **`T77`** right before line `3495` (`Passed: $PASS, Failed: $FAIL`), mirroring `T66`'s self-contained `python3 - <<'PY77'` harness with per-case `T77_CONFIG`, unique `run-t77-*` ids & PRs `7700+`, deterministic timestamps, `setup_case()` + `journal["nodes"]["a"]["issue"]` mutation, and a custom `mock-gh-t77` that logs `--json` fields and fails loudly if any single `gh pr view` bundles `closingIssuesReferences` with another field. Covers Scenarios 6–13 including `"not-json"` + `{}` + `null` + `[null]` + cross-repo URL spoofing.

## Files to Edit

- `plugins/soleur/skills/one-shot/references/collision-gate.md` (~35 lines changed)
- `plugins/soleur/skills/plan/SKILL.md` (~16 lines changed; net bytes ~`-86 B`, target `<= 119,860 B` / >=140 B headroom)
- `plugins/soleur/skills/brainstorm/SKILL.md` (~16 lines changed; net bytes ~`-72 B`, target `<= 140,900 B` / >=100 B headroom)
- `plugins/soleur/skills/ship/SKILL.md` (~4 lines changed; net bytes ~`-26 B`, target `<= 273,885 B` / >=70 B headroom)
- `plugins/soleur/skills/ship/references/closing-field-assert.md` (~28 lines changed)
- `plugins/soleur/skills/ship/references/epic-close-sweep.md` (~24 lines changed)
- `plugins/soleur/skills/review/SKILL.md` (~6 lines changed; net bytes ~`-75 B`, target `<= 475,800 B` / >=121 B headroom)
- `plugins/soleur/skills/feature-orchestrator/scripts/feature-orchestrator.mjs` (~42 lines changed)
- `plugins/soleur/test/components.test.ts` (~135 lines added)
- `plugins/soleur/test/feature-orchestrator-graph.test.sh` (~160 lines added)

## Files to Create

None.

## Open Code-Review Overlap

- `#4133` (`follow-through(#4116): Schema parity test for ## Observability block`) references `plugins/soleur/skills/plan/SKILL.md`. **Disposition: Acknowledge** — unrelated concern (Observability schema parity vs Phase 0.6 GraphQL closing-field split); remains open for its own cycle.
- All other 7 edited skill/script files: no matching open `code-review` issues.

## Technical Considerations

- **Architecture impacts:** None — keeps ADR-325 (2026-12-29 amendment) and `apps/web-platform/server/credential-broker/graphql-fields.ts` unchanged; adapts plugin skill consumers only.
- **Performance implications:** Negligible — one extra `gh` invocation only on `CLOSED` issues or merged child-issue PRs (zero extra calls on `OPEN`/`MERGED` issues or no-issue orchestrator runs).
- **Security considerations:** Preserves the credential broker's closed GraphQL field table (`graphql-fields.ts`); zero exposure of unmeasured private linked items; fail-closed verification preserved in `collision-gate.md`, `closing-field-assert.md`, `review/SKILL.md`, and `feature-orchestrator.mjs` (including strict integer + same-repo URL verification against cross-repo closing-link spoofing and `.number`/`.url`-only `AskUserQuestion` labels against title prompt injection).
- **NFR impacts:** Aligns with AP-020 (fail-closed handling of unverified external API responses) and NFR-024 (keeps credential broker GraphQL attack surface closed without unmeasured field expansion).
- **CI / Guard compatibility:**
  - `scripts/lint-skill-body-budget.py --base origin/main` must pass with >=50 B (target >=70 B) headroom on every edited lifecycle `SKILL.md` (`brainstorm`, `plan`, `ship`, `review`); `plugins/soleur/test/skill-body-budget.json` is NOT edited.
  - `apps/web-platform/test/plugin-root-anchoring.test.ts` (W4): never introduce `${CLAUDE_PLUGIN_ROOT}/` into `closing-field-assert.md` or `epic-close-sweep.md`; keep W4a notice intact in `collision-gate.md:1-3`; `[closing-field-assert.md](../../ship/references/closing-field-assert.md)` in `review/SKILL.md:1420` verified W4/W2-compliant.
  - `plugins/soleur/test/pr-merge-poll.test.ts`: never add `2>&1` / `|&` / `&>` / `2>/dev/stdout` to any `gh` command in `plugins/`.
  - `plugins/soleur/test/changed-path-readers.test.sh:1912`: keep `gh pr diff <M> --name-only` verbatim in `collision-gate.md:27`.
  - `plugins/soleur/test/pr-overlap-preflight.test.sh` & `go-hold-routing.test.sh`: keep `collision-gate.md` lines `42` and `44` untouched.
  - `.markdownlint.json`: no bare URLs (`MD034`), no trailing whitespace (`MD009`), no heading-level jumps (`MD001`), single trailing newline (`MD047`).

## User-Brand Impact

- **If this lands broken, the user experiences:**
  - Duplicate engineering runs and wasted compute when `/soleur:one-shot`, `/soleur:plan`, or `/soleur:brainstorm` loses issue `state` in a brokered web session and runs on already-closed issues or misclassifies a refused `closingIssuesReferences` check as a citation.
  - Unintended GitHub issue auto-close (including via sidebar links) when `/soleur:ship` or `/soleur:review` misreads a refused `closingIssuesReferences` check as `[]` or certifies clean from body prose alone, or silent omission of epic-close sweeps.
  - Dishonest "no linked pull requests" / "closes nothing" reporting that contradicts the broker's own agent instructions (`vend-agent-text.ts:127,366`).
- **If this leaks, the user's data is exposed via:** None — `apps/web-platform/server/credential-broker/graphql-fields.ts` is untouched and both `closedByPullRequestsReferences` and `closingIssuesReferences` remain refused (`graphql-field`), so zero private repository or cross-repository linked-item data can leak.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** A single broken check is recoverable operational friction (duplicate run or reversible issue close) with zero credential or private-data exposure, whereas repeated dishonest "no links" reporting or silently skipped checks across brokered web sessions erodes founder trust as an aggregate pattern (confirmed by CPO advisory assessment, 2026-12-29).

## Observability

```yaml
liveness_signal:
  what: "CI skill-surface drift guard in components.test.ts (no bundled state + closing-field gh commands and every live closing-field invocation carries per-invocation refusal disclosure) plus feature-orchestrator-graph.test.sh T77 closing-field verification cases"
  cadence: "per pull request and push to main (required CI checks)"
  alert_target: "GitHub pull request required check status and CI failure notifications"
  configured_in: "plugins/soleur/test/components.test.ts and plugins/soleur/test/feature-orchestrator-graph.test.sh (executed via scripts/test-all.sh)"

error_reporting:
  destination: "stderr warnings in skill runs (collision-gate.md, plan, brainstorm, ship, review) and structured JSON evidence.reasons (pr-closing-issues-unverified) in feature-orchestrator.mjs journal/stdout"
  fail_loud: "Non-zero exit, refusal, or malformed JSON on closedByPullRequestsReferences / closingIssuesReferences emits an explicit unverified/incomplete warning or pr-closing-issues-unverified (transportOk: false -> state unaccounted) and never silently degrades to [] or no linked PR"

failure_modes:
  - mode: "A skill or orchestrator edit re-bundles --json state,closedByPullRequestsReferences or --json ...,closingIssuesReferences in one gh command"
    detection: "components.test.ts findBundledClosingFieldProbes fails CI on any bundled --json invocation in plugins/soleur/ (markdown, shell, or .mjs)"
    alert_route: "GitHub PR required check failure (engineering)"
  - mode: "feature-orchestrator.mjs runs in a brokered session on a merged child-issue PR where closingIssuesReferences is refused"
    detection: "verifyExternalPrEvidence sets transportOk: false and pushes pr-closing-issues-unverified, placing node in unaccounted with evidence.class = transport-failure while still running verifyScopeContainment"
    alert_route: "feature-orchestrator status/record-receipt JSON output and journal reconciliation_events"
  - mode: "Lifecycle SKILL.md edit exceeds merge-base byte ceiling in skill-body-budget.json"
    detection: "scripts/lint-skill-body-budget.py --base origin/main exits non-zero in CI"
    alert_route: "GitHub PR required check failure (guards-ruleset)"

logs:
  where: "feature-orchestrator run journal (<git-common-dir>/soleur-session-state/feature-orchestrator/<run-id>/journal.json) and skill session stderr/transcript output"
  retention: "Journal persists until run cleanup; session transcripts follow workspace conversation retention; credential-broker graphql-field refusals log via existing vend-audit (90 days in Better Stack)"

discoverability_test:
  command: >-
    python3 -c '(lambda p, re, sys: (lambda bad: (print("ok") if not bad else (print("BUNDLED:" + ",".join(bad)), sys.exit(1))))([str(f) for f in sorted(p.rglob("*.md")) + sorted(p.rglob("*.mjs")) if any(len(s) != 1 and bool(set(s).intersection({"closedByPullRequestsReferences", "closingIssuesReferences"})) for m in re.findall(r"--json[\s=\x22\x27,]+([A-Za-z0-9_,]+)", f.read_text()) for s in [[x for x in m.split(",") if x]])]))(__import__("pathlib").Path("plugins/soleur/skills"), __import__("re"), __import__("sys"))'
  expected_output: "ok"
```

## Guard Contract

### Guard 1 — Broker-refused GraphQL closing-field isolation and refusal disclosure

**Property.** No `gh` command under `plugins/soleur/` (markdown, shell, or `.mjs`) bundles `closedByPullRequestsReferences` or `closingIssuesReferences` with another `--json` field, and every live markdown invocation of either field carries an adjacent refusal/unverified disclosure in its local window.

**Assembly.** Two structural chokepoints cover the entire plugin execution surface without hand-listing members:
1. `execSurfaceFiles().filter((f) => f.file.startsWith("plugins/soleur/"))` in `plugins/soleur/test/components.test.ts` (walks every `plugins/soleur/skills/**/*.md`, `commands/**/*.md`, `agents/**/*.md`, `scripts/**/*.sh`, and `hooks/**/*.sh`, across both inline backticks and fenced code blocks) — scanned by `findBundledClosingFieldProbes` and per-invocation `findUndisclosedClosingFieldDocs` (after fixpoint HTML-comment stripping).
2. `new Glob("plugins/soleur/{skills,scripts,hooks}/**/*.mjs")` (excluding `*.test.mjs`, with an explicit presence assertion for `feature-orchestrator.mjs`) — scanned by `findBundledClosingFieldProbes` for JS array argv (`["--json", "..."]` and `["--json=..."]`) AND exercised behaviorally by `plugins/soleur/test/feature-orchestrator-graph.test.sh` (`T77`, which inspects the actual `--json` argv passed to `mock-gh-t77`).

**Threat model.** `accidental drift` — future skill or script edits copying an old `gh issue view <N> --json state,closedByPullRequestsReferences` snippet or adding a new `closingIssuesReferences` invocation without a local broker-refusal disclosure. Accepted residuals under accidental drift: (a) deliberate obfuscation (constructing `--json` field names dynamically via string concatenation or shell variables) is not defended by static regex; (b) non-plugin files outside `plugins/soleur/` (`scripts/board/set-board-status.sh`, `scripts/jump-flip-preflight.sh`, and ops runbook `knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md:1655`) run outside brokered web sessions.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Bundle `state` with `closedByPullRequestsReferences` in any `plugins/soleur/` markdown doc using any shell spelling (`--json a,b`, `--json=a,b`, `--json "a,b"`, `--json 'a,b'`, repeated `--json`, or `\`-continuation) | RED (`findBundledClosingFieldProbes` flags the file) |
| 2 | Bundle `closingIssuesReferences` with another field in `feature-orchestrator.mjs` `queryExternalPr` JS argv (`["--json", "...,closingIssuesReferences"]` or `["--json=closingIssuesReferences,..."]`, single- or multi-line) | RED (`findBundledClosingFieldProbes` AND `feature-orchestrator-graph.test.sh` `T77` fail) |
| 3 | Dispatch-vacuity mutant: pass an empty file list `[]`, drop `.mjs` glob matching `feature-orchestrator.mjs`, or drop the live-corpus floors (`>= 9` live markdown invocations across `>= 7` distinct files and `>= 1` `.mjs` invocation) | RED (vacuity floor assertions fail) |
| 4 | Second-member mutant: (a) two `gh issue view` commands in one markdown doc/fence where the first is compliant `--json state` and the second bundles `--json state,closedByPullRequestsReferences`; (b) two live `closingIssuesReferences` invocations in one doc where only one carries a local refusal disclosure (tested in both orders: disclosed-first and disclosed-second) | RED (both detectors check every invocation independently, with per-invocation window ending at the next invocation) |
| 5 | Precondition-met-property-failed mutant: a skill doc queries `gh pr view <N> --json closingIssuesReferences` cleanly (unbundled) while deleting its local refusal/unverified disclosure (or hiding it inside an HTML comment `<!-- if refused, mark unverified -->`, or putting an unrelated `"inconclusive"` in a later numbered step) | RED (`findUndisclosedClosingFieldDocs` flags the missing local disclosure) |
| 6 | Harness-vacuity mutant (suite edit): invert either detector helper to always return `[]` | RED (synthesized negative-control unit tests fail) |
| 7 | Non-canonical must-PASS inputs: (a) standalone `gh issue view <N> --json closedByPullRequestsReferences` followed by plain-language unverified clause ("if refused, report that the closing PR can't be read here — never assume none") plus separate `gh issue view <N> --json state,title`; (b) rationale-only prose naming both fields without a live `gh` command | PASS (must-PASS controls prevent an over-broad reject-all detector) |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Ask for `state` in a command of its own, so it is never lost." | Proposed Solution §1 (`collision-gate.md`, `plan/SKILL.md`, `brainstorm/SKILL.md`), §2 (`feature-orchestrator.mjs` `queryExternalPr` split), AC-1, AC-2, AC-3, AC-7 | mapped |
| 2 | "When a linked field is refused, say that the check could not be made. Never read the refusal as \"no linked pull request\" or \"closes nothing\"." | Proposed Solution §1 (all 7 skill/reference files), §2 (`pr-closing-issues-unverified` in `feature-orchestrator.mjs`), AC-1–AC-7 | mapped |
| 3 | "Decide whether to measure the two fields with a hidden item and allow them, or to use another source." | CTO Technical Ruling T1 (2026-12-29, `decision-challenges.md`: Option A — keep both fields refused in broker, do not use REST, adapt skills) | mapped |
| 4 | "Check how the `feature-orchestrator` script uses the field." | Research Insights + CTO Technical Ruling T2 + Proposed Solution §2 (`feature-orchestrator.mjs` split + `merged && issueNumber` gate + strict shape/same-repo validation + `pr-closing-issues-unverified`) + AC-7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/skills/one-shot/references/collision-gate.md` | asks 1–2 (`one-shot` (`references/collision-gate.md`)) | asked |
| `plugins/soleur/skills/plan/SKILL.md` | asks 1–2 (`plan` asks for `closedByPullRequestsReferences` with `state`) | asked |
| `plugins/soleur/skills/brainstorm/SKILL.md` | asks 1–2 (`brainstorm` asks for `closedByPullRequestsReferences` with `state`) | asked |
| `plugins/soleur/skills/ship/SKILL.md` | ask 2 (`ship` (`SKILL.md`, `references/closing-field-assert.md`, `references/epic-close-sweep.md`)) | asked |
| `plugins/soleur/skills/ship/references/closing-field-assert.md` | ask 2 (`references/closing-field-assert.md`) | asked |
| `plugins/soleur/skills/ship/references/epic-close-sweep.md` | ask 2 (`references/epic-close-sweep.md`) | asked |
| `plugins/soleur/skills/review/SKILL.md` | ask 2 (`review` uses `closingIssuesReferences`) | asked |
| `plugins/soleur/skills/feature-orchestrator/scripts/feature-orchestrator.mjs` | asks 1–2, 4 ("A `feature-orchestrator` script names it too; its use is not checked yet." / "Check how the `feature-orchestrator` script uses the field.") | asked |
| `plugins/soleur/test/components.test.ts` (Guard 1 drift guard) | — | inferred — justification: prevents future skill/script edits from re-bundling `state` with broker-refused GraphQL fields or dropping local refusal disclosures (`cq-write-failing-tests-before`) |
| `plugins/soleur/test/feature-orchestrator-graph.test.sh` (`T77` unit tests for `queryExternalPrClosingIssues` + broker refusal) | — | inferred — justification: `feature-orchestrator.mjs` currently has zero test coverage for non-null `node.issue` closing-field verification; TDD requires tests covering the split, shape/spoofing checks, and `pr-closing-issues-unverified` contract |
| Fix `plan/SKILL.md:130` `state,merged` -> `state,mergedAt` | — | inferred — justification: on the exact line edited by ask 1, `merged` is an invalid `gh pr view --json` field that causes the PR lookup fallback to fail even without the broker |

### Split Assessment

- Subsystems touched: 1 — `plugins/soleur`
- Planned files: 10 | Estimated changed lines: ~470
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

<!-- founder-stated check: all asks from #14942 are concrete engineering adaptations settled by CTO T1/T2 and CPO 2026-12-29 -->

- [ ] **AC-1 (`collision-gate.md`):** Step 1 runs `gh issue view <N> --json state --jq '.state'` separately from `closedByPullRequestsReferences`; `closedByPullRequestsReferences` runs ONLY when `state == "CLOSED"` and `FILE_PATH_TARGET=false` as best-effort enrichment (refusal still aborts with `(closing PR link could not be checked in this session)` — never retry unchanged, never fall through to fail-open continue, never say "no closing PR"); `MERGED` and `OPEN` skip it; Step 3 Bullet 1 warns on non-zero exit of `linked:issue` (`WARNING: linked:issue probe for #<N> failed; collision check incomplete`); Step 3's `closingIssuesReferences` discriminator fails closed (keeps MERGED-linked collision disposition with plain-language unverified notice, using `.number`/`.url` only in `AskUserQuestion` labels) on refusal/non-zero/non-array/`null` response; lines `1-3`, `27` (`gh pr diff <M> --name-only`), `42`, and `44` remain untouched.
- [ ] **AC-2 (`plan/SKILL.md`):** Line `130` runs `gh issue view <N> --json state,title` separately from `closedByPullRequestsReferences` (queried only when `state == "CLOSED"`), fixes `gh pr view <N> --json state,merged` -> `gh pr view <N> --json state,mergedAt`, still surfaces `CLOSED` as a stale premise via `AskUserQuestion` when `closedByPullRequestsReferences` is refused (noting the closing PR can't be read from this session, never claiming "no closing PR"), leaves lines `122` and `137` untouched, and keeps `plan/SKILL.md <= 119,860` bytes (>=140 B headroom).
- [ ] **AC-3 (`brainstorm/SKILL.md`):** Both line `68` and line `228` run `gh issue view <ref> --json state` separately from `closedByPullRequestsReferences`; line `68` keeps `state == "CLOSED"` for stale-premise re-framing on refusal (noting closing PR unverified); line `228` records `CLOSED (closing PR link unverified — can't be read in this session)` on refusal and `CLOSED (no linked closing PR recorded)` on valid `[]` in `## Session Errors` rather than silently skipping; and `brainstorm/SKILL.md <= 140,900` bytes (>=100 B headroom).
- [ ] **AC-4 (`ship/SKILL.md:1718` & `closing-field-assert.md`):** Both files specify refusal handling for Direction A ("must NOT close") and Direction B (sibling PR monitor): never retry unchanged, never read refusal/non-array/`null` as `[]` or non-empty, never certify clean from `auto-close-scan.sh` or body prose (explicitly noting sidebar blindness), report `closingIssuesReferences: UNVERIFIED` for operator GitHub verification, note `gh issue view <target> --json state` post-merge check for Direction B, keep concise refusal disclosure in paragraph `5` of `closing-field-assert.md`, keep `closing-field-assert.md` free of `${CLAUDE_PLUGIN_ROOT}/`, do not add `./scripts/auto-close-scan.sh` on `ship/SKILL.md:1718`, and keep `ship/SKILL.md <= 273,885` bytes (>=70 B headroom).
- [ ] **AC-5 (`epic-close-sweep.md`):** Step 1 (`1.`) itself carries the refusal/non-zero/non-array handling (before `2.`) and never hits `Skip to Step 4 silently`; uses `gh pr view <PR> --json body` only as an incomplete hint and ALWAYS discloses `epic-close sweep inconclusive for PR #<PR>: closing issue links can't be read in this session` when no body-hinted epic completes OR when the body read fails (and appends unverified sidebar-link disclosure if a body-hinted epic completes); `## If not triggered` (`:52-54`) applies only when Step 1 succeeded; stays free of `${CLAUDE_PLUGIN_ROOT}/`.
- [ ] **AC-6 (`review/SKILL.md:1420`):** Explicitly forbids certifying a non-closing PR clean from prose or `auto-close-scan.sh` when `closingIssuesReferences` is refused, requires recording an unverified closing-field gap for operator verification on GitHub before merge (linking `../ship/references/closing-field-assert.md`), keeps visible body/commit keyword traps as blocking defects, preserves `cq-assert-anchor-not-bare-token` and all existing conditions, and keeps `review/SKILL.md <= 475,800` bytes (>=121 B headroom).
- [ ] **AC-7 (`feature-orchestrator.mjs` & `feature-orchestrator-graph.test.sh`):** `queryExternalPr` omits `closingIssuesReferences`; new `queryExternalPrClosingIssues(prNumber)` runs `gh pr view <prNumber> --json closingIssuesReferences` ONLY when `merged && normalizeIssueNumber(node.issue)` is truthy (with optional `prefetchedClosingQuery` 7th param on `verifyExternalPrEvidence`); non-zero exit, invalid JSON, non-array `closingIssuesReferences`, or any non-plain-object element (`[null]`) sets `transportOk: false` and pushes `pr-closing-issues-unverified` (never `pr-does-not-close-child-issue` and never throwing `TypeError`), keeping `verifyScopeContainment` active; `closingIssueMatchesTarget` uses strict `Number.isSafeInteger(issue.number)` and same-repo URL matching when `issue.url` is present (blocking cross-repo spoofing); unmerged negative receipts skip the closing query and keep `negative-state`; all `T77` test scenarios in `feature-orchestrator-graph.test.sh` pass.
- [ ] **AC-8 (Guards & CI hygiene):** New `components.test.ts` Guard 1 suite passes all 7 mutation-matrix cases (including >=9 live invocations across >=7 files + >=1 `.mjs` invocation); `scripts/lint-skill-body-budget.py --base origin/main` passes without modifying `plugins/soleur/test/skill-body-budget.json`; `apps/web-platform/test/plugin-root-anchoring.test.ts`, `plugins/soleur/test/changed-path-readers.test.sh`, `plugins/soleur/test/pr-overlap-preflight.test.sh`, `plugins/soleur/test/go-hold-routing.test.sh`, and `plugins/soleur/test/pr-merge-poll.test.ts` all pass; the plan's `discoverability_test` command prints `ok` with exit 0; `apps/web-platform/server/credential-broker/` has zero diff; `FLAG_CREDENTIAL_BROKER` remains `0` in dev and prd.

## Domain Review

**Domains relevant:** Engineering, Product

### Engineering (CTO)

**Status:** reviewed (binding rulings T1 and T2, 2026-12-29)
**Assessment:**
- **T1 (Option A):** Keep `closingIssuesReferences` and `closedByPullRequestsReferences` refused (`graphql-field`) in `graphql-fields.ts` and adapt all 7 skill/reference files + `feature-orchestrator.mjs`. Neither field is measured with a hidden private linked item under the App token (`ADR-325:411-412`), `soleur:legal:clo` owns any field-table widening (`plan-rulings.md` CLO part 3 condition 4), GitHub REST does not expose authoritative closing links (verified empirically on `#14892` / PR `#14894`), and isolating `state` eliminates the skill bundling defect permanently.
- **T2 (Option A):** Remove `closingIssuesReferences` from `queryExternalPr`'s primary `gh pr view --json ...` call, query it separately only when `merged && issueNumber`, and fail closed on refusal/malformed shape with `pr-closing-issues-unverified` + `transportOk: false` while keeping `verifyScopeContainment` active.

### Product (CPO)

**Status:** reviewed (advisory assessment, 2026-12-29)
**Assessment:**
- Confirmed that shipping this plan with the five honest-reporting wording contracts (plain language matching `vend-agent-text.ts:127,366`, no raw internal subreason tokens in user-facing text, never equating refusal with `[]` / "no linked PR" / silent skip) satisfies the CPO 2026-12-29 condition so `#14942` no longer blocks `FLAG_CREDENTIAL_BROKER`.
- Confirmed `Brand-survival threshold: aggregate pattern` (`requires_cpo_signoff: true` not required).
- Product/UX Gate tier: **NONE** (no UI surface files touched; CLI skill/reference docs and orchestrator script only).
- Adjacent observation logged as out-of-scope follow-up: `gh pr list --search` (`graphql-search`) probes in `collision-gate.md` (beyond adding the missing non-zero exit warning on `linked:issue`).

## Test Scenarios

### Unit Tests (`plugins/soleur/test/components.test.ts` — `unit`)

1. **Given** synthesized skill docs with bundled `gh issue view` / `gh pr view` / `gh pr list` commands across all 5 shell `--json` spellings (`--json a,b`, `--json=a,b`, `--json "a,b"`, `--json 'a,b'`, repeated `--json`, `\`-continuation, reversed field order) and a JS/MJS fixture with `spawnSync(ghBin(), ["pr", "view", n, "--json", "state,closingIssuesReferences"])` (single- and multi-line), **when** `findBundledClosingFieldProbes` runs, **then** every bundled form is flagged.
2. **Given** a synthesized skill doc with two `gh issue view` commands (first compliant `--json state`, second bundled `--json title,closedByPullRequestsReferences`), **when** `findBundledClosingFieldProbes` runs, **then** it reports 1 violation (second-member coverage).
3. **Given** synthesized skill docs where (a) a standalone `gh pr view <N> --json closingIssuesReferences` has NO refusal disclosure, (b) its disclosure is hidden in an HTML comment `<!-- if refused, mark unverified -->`, (c) an unrelated `"inconclusive"` appears only in a later numbered step `2.`, or (d) two live invocations appear in one doc and only one is disclosed (both orders tested), **when** `findUndisclosedClosingFieldDocs` runs, **then** each reports 1 violation.
4. **Given** non-canonical compliant docs with (a) standalone `gh issue view <N> --json closedByPullRequestsReferences` + plain-language unverified clause + separate `gh issue view <N> --json state,title`, and (b) rationale-only prose mentioning both field names with no live `gh` command, **when** both detectors run, **then** both report 0 violations (must-PASS controls).
5. **Given** the live plugin corpus (`execSurfaceFiles().filter((f) => f.file.startsWith("plugins/soleur/"))` + `plugins/soleur/{skills,scripts,hooks}/**/*.mjs`), **when** both detectors run with vacuity floors (`liveClosingProbes.length >= 9`, distinct files `>= 7`, `jsClosingProbes.length >= 1`, `feature-orchestrator.mjs` in matched `.mjs` list), **then** 0 violations and all floors pass.

### Integration Tests (`plugins/soleur/test/feature-orchestrator-graph.test.sh` `T77` — `integration`)

6. **Given** an orchestrated node with `node.issue == null` and `mock-gh-t77` (which fails loudly on any bundled `--json` containing `closingIssuesReferences` and refuses standalone `closingIssuesReferences`), **when** `record-receipt` runs on a merged in-scope PR, **then** `pr_view_log` has length 1 with no `closingIssuesReferences` and the node transitions to `complete` (`evidence.class == "success"`).
7. **Given** a node with `node.issue == "https://github.com/example/repo/issues/555"` and a merged PR whose separate `gh pr view --json closingIssuesReferences` returns `{"closingIssuesReferences":[{"number":555,"url":"https://github.com/example/repo/issues/555"}]}`, **when** `record-receipt` runs, **then** the node transitions to `complete`.
8. **Given** the same child-issue node where `gh pr view --json closingIssuesReferences` returns (a) `{"closingIssuesReferences":[]}` OR (b) a cross-repo spoofed ref `{"closingIssuesReferences":[{"number":555,"url":"https://github.com/attacker/other-repo/issues/555"}]}`, **when** `record-receipt` runs, **then** `transportOk` is `true`, `evidence.reasons` contains `pr-does-not-close-child-issue`, `evidence.class == "malformed-evidence"`, and `node.state == "unaccounted"`.
9. **Given** the same child-issue node where `gh pr view --json closingIssuesReferences` exits 1 with broker refusal text on stderr (and diff is in-scope), **when** `record-receipt` runs, **then** `evidence.class == "transport-failure"`, `evidence.reasons` contains `pr-closing-issues-unverified` (NOT `pr-does-not-close-child-issue`), and `node.state == "unaccounted"`.
10. **Given** the same child-issue broker-refusal scenario EXCEPT the PR modifies an out-of-scope file (`plugins/soleur/skills/unrelated/SKILL.md`), **when** `record-receipt` runs, **then** `verifyScopeContainment` still runs on `external.changedPaths` and escalates `node.state` to `failed-permanent` (`scope_containment.ok == false`, `"scope-containment-violation"` in `evidence.reasons`, `evidence.class == "negative-state"` per `feature-orchestrator.mjs:2892-2896`).
11. **Given** the same child-issue node where `gh pr view --json closingIssuesReferences` exits 0 with (a) `not-json`, (b) `{}`, (c) `{"closingIssuesReferences":null}`, or (d) `{"closingIssuesReferences":[null]}`, **when** `record-receipt` runs, **then** no unhandled `TypeError` occurs and ALL four emit `pr-closing-issues-unverified` (`evidence.class == "transport-failure"`, `node.state == "unaccounted"`).
12. **Given** the same child-issue node with an OPEN (unmerged) PR (in-scope `files`), a correlated `paused-budget-capped` receipt (no `--postmerge-artifact`), and a broker-refusing `mock-gh-t77`, **when** `record-receipt` runs, **then** `pr_view_log` has length 1 (closing query skipped), `evidence.class == "negative-state"`, and `paused-budget-capped` is preserved.
13. **Given** the `unaccounted` node from scenario 9, **when** `record-receipt` is re-run against `mock-gh-t77` returning the matching closing ref `#555` (`closing_mode = "ok"`), **then** the node promotes cleanly from `unaccounted` to `complete` (`evidence.class == "success"`).

### Verification Commands (local small tests; full suite runs in CI)

```bash
bun test plugins/soleur/test/components.test.ts
bash plugins/soleur/test/feature-orchestrator-graph.test.sh
python3 scripts/lint-skill-body-budget.py --base origin/main
bun test apps/web-platform/test/plugin-root-anchoring.test.ts
bash plugins/soleur/test/changed-path-readers.test.sh
bash plugins/soleur/test/pr-overlap-preflight.test.sh
bash plugins/soleur/test/go-hold-routing.test.sh
bun test plugins/soleur/test/pr-merge-poll.test.ts
```

## Dependencies & Risks

- **Tight lifecycle `SKILL.md` byte ceilings:** `brainstorm` (31 B), `plan` (60 B), `ship` (51 B), and `review` (56 B) sit near their ceilings. Mitigation: use the deepen-verified wording sketches targeting >=77 B headroom on all four (trimming only verbose historical `**Why:**` rationale, never directives or conditions), verify clause-by-clause diff, and run `python3 scripts/lint-skill-body-budget.py --base origin/main` after every commit and review fix.
- **W4 Read-surface promotion trap:** Putting `${CLAUDE_PLUGIN_ROOT}/` in `closing-field-assert.md` or `epic-close-sweep.md` would fail `plugin-root-anchoring.test.ts`. Mitigation: keep both files free of `${CLAUDE_PLUGIN_ROOT}/` and run `plugin-root-anchoring.test.ts` locally.
- **Stderr-merge lint:** `pr-merge-poll.test.ts` forbids `2>&1` / `|&` / `&>` / `2>/dev/stdout` on `gh` commands in `plugins/`. Mitigation: keep all `gh` commands in prose/scripts free of stderr-to-stdout merges and run `pr-merge-poll.test.ts` locally.
- **Broker flag remains OFF:** This PR does not modify `apps/web-platform/server/credential-broker/` or `FLAG_CREDENTIAL_BROKER` (stays `0` in dev and prd); remaining flag-on items stay tracked on `#13946`.

## References & Research

- Issue `#14942` (Draft PR `#14963`)
- Predecessor: `#14892`, PR `#14894` (`ef0d25d514`)
- Flag-on tracker: `#13946` (comment of 2026-12-29)
- Prior rulings: `knowledge-base/project/specs/archive/20261229-201346-feat-broker-graphql-repo-check/plan-rulings.md`
- Architecture decision: `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`
- Broker code (read-only reference): `apps/web-platform/server/credential-broker/graphql-fields.ts`, `graphql-read.ts`, `vend-agent-text.ts`
- Decision challenges for this branch: `knowledge-base/project/specs/feat-one-shot-14942-adapt-broker-graphql-skills/decision-challenges.md`

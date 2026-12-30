# Tasks — `feat-one-shot-14942-adapt-broker-graphql-skills`

Plan: `knowledge-base/project/plans/2026-12-29-chore-adapt-broker-graphql-skills-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-14942-adapt-broker-graphql-skills/decision-challenges.md`
Issue: `#14942` (Draft PR `#14963`)

## Phase 1: Failing Tests First (RED — `cq-write-failing-tests-before`)

- [x] **T1.1** Add Guard 1 tests (`findBundledClosingFieldProbes` + per-invocation `findUndisclosedClosingFieldDocs`) to `plugins/soleur/test/components.test.ts`:
  - Scope corpus to `execSurfaceFiles().filter((f) => f.file.startsWith("plugins/soleur/"))` + `new Glob("plugins/soleur/{skills,scripts,hooks}/**/*.mjs")` (excluding `*.test.mjs`, asserting `feature-orchestrator.mjs` is present).
  - Cover all 5 shell `--json` spellings, JS array argv (single- and multi-line), per-invocation local window ending at next invocation / blank line / heading / numbered item / 1200 chars, fixpoint HTML-comment stripping, vacuity floors (`>= 9` live markdown invocations across `>= 7` distinct files + `>= 1` `.mjs` invocation), two-invocation second-member (both orders), HTML-comment laundering negative control, rationale-only must-PASS control, and non-canonical must-PASS control.
  - Verify RED on current HEAD (all 4 bundled files + 9/9 undisclosed live invocations fail).
- [x] **T1.2** Add `T77` (mirroring `T66`'s `python3 - <<'PY77'` harness) to `plugins/soleur/test/feature-orchestrator-graph.test.sh` right before `Passed: $PASS, Failed: $FAIL` covering Scenarios 6–13 (`node.issue == null`, child-issue match, child-issue empty `[]` + cross-repo URL spoofing, child-issue broker refusal in-scope + out-of-scope `verifyScopeContainment` escalation to `failed-permanent`, malformed `"not-json"` / `{}` / `null` / `[null]` -> `pr-closing-issues-unverified`, unmerged `paused-budget-capped` skipping closing query, and retry recovery `unaccounted` -> `complete`) and verify RED on current HEAD.

## Phase 2: Skill & Reference Adaptations (CTO T1 + CPO Wording Contracts)

- [x] **T2.1** Adapt `plugins/soleur/skills/one-shot/references/collision-gate.md`:
  - Split Step 1 `gh issue view <N> --json state --jq '.state'` from `closedByPullRequestsReferences` (queried only when `state == "CLOSED"` and `FILE_PATH_TARGET=false` as best-effort enrichment; refusal still aborts with `(closing PR link could not be checked in this session)`).
  - Skip `closedByPullRequestsReferences` on `OPEN`, `MERGED`, and `CLOSED` + `FILE_PATH_TARGET=true`.
  - Add non-zero exit warning to Step 3 Bullet 1 (`linked:issue` probe), keeping `--state all` intact.
  - Make Step 3 Bullet 1's `closingIssuesReferences` cited-predecessor discriminator fail closed to the MERGED-linked collision disposition with plain-language unverified notice (using `.number`/`.url` only in `AskUserQuestion` labels — never `.title`) on refusal/non-zero/non-array/`null` response.
  - Keep lines `1-3` (W4a notice), line `27` (`gh pr diff <M> --name-only`), and lines `42` & `44` untouched.
- [x] **T2.2** Adapt `plugins/soleur/skills/plan/SKILL.md` (lines `130`, `133`, `135`):
  - Split `gh issue view <N> --json state,title` from `closedByPullRequestsReferences` (queried only on `CLOSED`), fix `gh pr view <N> --json state,merged` -> `gh pr view <N> --json state,mergedAt`, preserve stale-premise `AskUserQuestion` with plain-language unverified closing-PR wording on refusal.
  - Trim only verbose `**Why:**` rationale in lines `133` and `135` (leaving lines `122` and `137` untouched; zero directive/condition/path loss) so `wc -c <= 119,860` (>=140 B headroom).
- [x] **T2.3** Adapt `plugins/soleur/skills/brainstorm/SKILL.md` (lines `68` & `228`):
  - Split `gh issue view <ref> --json state` from `closedByPullRequestsReferences` at both sites; preserve `CLOSED` stale-premise evaluation on line `68`; on line `228` distinguish refusal (`CLOSED (closing PR link unverified — can't be read in this session)`) from valid `[]` (`CLOSED (no linked closing PR recorded)`) in `## Session Errors`.
  - Trim only verbose `**Why:**` historical anecdotes in line `68` (preserving every directive, regex, condition, issue ref, and all 5 learning paths) so `wc -c <= 140,900` (>=100 B headroom).
- [x] **T2.4** Adapt `plugins/soleur/skills/ship/references/closing-field-assert.md` and `plugins/soleur/skills/ship/SKILL.md` (line `1718`):
  - Add concise refusal/unverified disclosure in paragraph `5` + full Direction A & Direction B refusal/unverified rules to `closing-field-assert.md` (never retry unchanged, never read refusal/non-array/`null` as `[]`/non-empty, never certify clean from `auto-close-scan.sh`/prose due to sidebar blindness, report `UNVERIFIED`, keep fallback armed, use `gh issue view <target> --json state` post-merge for Direction B); keep file free of `${CLAUDE_PLUGIN_ROOT}/`.
  - Update `ship/SKILL.md:1718` concisely pointing to `[closing-field-assert.md](./references/closing-field-assert.md)` (do NOT add `./scripts/auto-close-scan.sh` in code context on `:1718`) and keep `wc -c <= 273,885` (>=70 B headroom).
- [x] **T2.5** Adapt `plugins/soleur/skills/ship/references/epic-close-sweep.md` (lines `20`, `30–31`, `52–54`):
  - Place refusal/non-zero/non-array handling inside numbered item `1.` (before `2.`): incomplete body hint + mandatory `epic-close sweep inconclusive for PR #<PR>: closing issue links can't be read in this session` disclosure (including when the body read fails); narrow `## If not triggered` (`:52–54`) so refusal never skips silently; keep file free of `${CLAUDE_PLUGIN_ROOT}/`.
- [x] **T2.6** Adapt `plugins/soleur/skills/review/SKILL.md` (line `1420`):
  - Add explicit refusal/unverified closing-field branch linking `[closing-field-assert.md](../../ship/references/closing-field-assert.md)` (forbid certifying clean from prose or `auto-close-scan.sh`, require explicit unverified disclosure for operator verification on GitHub before merge, keep blocking defect for visible body/commit traps).
  - Trim redundant PR `#8242` anecdote repetition on line `1420` while keeping every condition and `cq-assert-anchor-not-bare-token` intact so `wc -c <= 475,800` (>=121 B headroom).

## Phase 3: `feature-orchestrator.mjs` Adaptation (CTO T2 + SpecFlow & Deepen Security Fixes)

- [x] **T3.1** In `plugins/soleur/skills/feature-orchestrator/scripts/feature-orchestrator.mjs`:
  - Remove `closingIssuesReferences` from `queryExternalPr`'s `--json` list (line `1194`).
  - Add `queryExternalPrClosingIssues(prNumber)` validating `result.error`, `result.status !== 0`, JSON parse, `Array.isArray(parsed?.closingIssuesReferences)`, and rejecting any non-plain-object element (`[null]`, primitives, arrays) with `gh-pr-closing-issues-shape`.
  - Add `normalizeGithubIssueRef` + `closingIssueMatchesTarget(issue, targetIssueUrl, targetIssueNumber)` using same-repo URL matching when `issue.url` is present (blocking cross-repo spoofing) and strict `Number.isSafeInteger(issue.number)` when `issue.url` is absent.
  - Update `verifyExternalPrEvidence` (add optional 7th param `prefetchedClosingQuery = null`) to gate closing-issues verification on `if (merged && issueNumber)`, emit `pr-closing-issues-unverified` + `closingTransportIncomplete = true` on refusal/malformed shape, emit `pr-does-not-close-child-issue` on valid non-matching array, and return `transportOk: !(checkQuery?.transportIncomplete) && !closingTransportIncomplete`.

## Phase 4: Local Verification (GREEN — Small Targeted Suites; Full Suite Runs in CI)

- [x] **T4.1** Run targeted test suites and guards:
  - `bun test plugins/soleur/test/components.test.ts`
  - `bash plugins/soleur/test/feature-orchestrator-graph.test.sh` (T77 standalone verified GREEN; full suite runs in CI per operator constraint)
  - `python3 scripts/lint-skill-body-budget.py --base origin/main` (verify >=70 B headroom on `brainstorm`, `plan`, `ship`, `review`, and zero diff on `skill-body-budget.json`)
  - `bun test apps/web-platform/test/plugin-root-anchoring.test.ts`
  - `bash plugins/soleur/test/changed-path-readers.test.sh`
  - `bash plugins/soleur/test/pr-overlap-preflight.test.sh`
  - `bash plugins/soleur/test/go-hold-routing.test.sh`
  - `bun test plugins/soleur/test/pr-merge-poll.test.ts`
- [x] **T4.2** Run the plan's `discoverability_test` command and confirm it prints `ok` with exit 0.
- [x] **T4.3** Confirm `git diff -- apps/web-platform/server/credential-broker/ plugins/soleur/test/skill-body-budget.json` is empty and run clause-by-clause diff check on every compressed `SKILL.md` paragraph.

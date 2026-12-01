---
title: "test: shrink-only guard on the legacy R2 state endpoint (#13199 P1)"
type: test
date: 2026-12-01
slug: test-r2-legacy-endpoint-shrink-guard
branch: feat-one-shot-13199-r2-shrink-guard
issue: 13199
closes: []
lane: single-domain
priority: p2
domain: engineering
brand_survival_threshold: none
---

# test: shrink-only guard on the legacy R2 state endpoint (#13199 P1)

## Enhancement Summary

**Deepened on:** 2026-12-01. **Agents:** one CTO agent (rulings and review). Fan-out scaled down on purpose: a small
test-only change; measured commands replaced the research agents. Every deepen-plan halt gate was run.

1. The merge-base anchor was dropped for a frozen baseline (it would break the prescribed rollback).
2. The no-endpoint check reads the block body: all nine blocks were parsed, each closes and holds an endpoint setting.
3. The arm-check paragraph was applied to a scratch copy and `arm-check-sites.test.sh --root` was run on it (see Research
   Insights).

## Overview

Phase P1 of #13199 (ruling: issue comment 7279117255, item 6). One test pins the tracked Terraform backends and
generators that name the legacy Cloudflare account's R2 endpoint to a list that can only get shorter: nine roots and
three generators. A tenth root or a fourth generator is red. An entry whose file no longer names the endpoint is red
until the entry is removed. The same PR carries the learning owed by PR #13254 and two short skill-reference edits.

The PR uses `Ref #13199` and `Ref #13201`, never a closing keyword. No state bucket, key, backend, Doppler value or
Terraform file is touched. P2 and later wait for #12931 Phase 5.

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing directly; a red required `test` check would stop merges until
  the test is fixed, and a vacuous test would let a new root start on an endpoint that is going away.
- **If this leaks, the user's data is exposed via:** no vector; the account id is already public in the tracked `.tf`
  files, and the test reads no secret.
- **Brand-survival threshold:** `none`
- `threshold: none, reason: test-only change plus documentation; no runtime, infrastructure or data path is touched.`
- **Threshold decision (challengeable):** the guard protects a migration order, not a user surface.

## Research Insights

**Premise validation.** #13199, #13201 and #12931 are open. Comment 7279117255 item 6 was read in full and matches the
brief. Step 6 of #12931 was recorded green on 2026-11-30T19:37Z and its merge freeze ended; the newest comments hold no
freeze. The paths are kept outside its lists anyway, as the ruling says.

**Scale.** Small, test-only. Research fan-out replaced by measured commands; one CTO agent is both the ruling and the
independent review. No external research. Functional-overlap and community discovery skipped (repo-internal guard).

**Census of the current tree** (6f22d7956f, 107 tracked `.tf`, 8 tracked symlinks, 0 tracked `.tofu`, `.tf.json` or
`.tfbackend`):

```text
$ git grep -lazi -e <legacy id> -e 'r2\.cloudflarestorage\.com' -- . ':(exclude)knowledge-base/'   -> 41 candidates, 0.4 s
candidates AND an s3-backend opener (full-line # and // comments dropped in Terraform files):  exactly 12
  root  apps/cla-evidence/infra                              (main.tf)
  root  apps/web-platform/infra                              (main.tf)
  root  apps/web-platform/infra/git-data-root-key            (main.tf)
  root  apps/web-platform/infra/inngest-provision-rehearsal  (main.tf)
  root  apps/web-platform/infra/lb-staging                   (main.tf)
  root  apps/web-platform/infra/rung2-rehearsal              (main.tf)
  root  apps/web-platform/infra/sentry                       (main.tf)
  root  infra/github                                         (main.tf)
  root  infra/rundevoo-run                                   (main.tf)
  gen   plugins/soleur/skills/provision-cloudflare/scripts/provision-cloudflare.sh
  gen   plugins/soleur/skills/provision-doppler/scripts/provision-doppler.sh
  gen   plugins/soleur/skills/provision-github/scripts/provision-github.sh
tracked .tf with an s3 backend and no endpoints token: 0     AWS_ENDPOINT_URL outside knowledge-base: 0
```

The three generators use the literal id inside a heredoc; none uses a variable or split form today.

**Terraform text that names the id or an R2 host but is not a backend** (not matched, with the reason):

| File | What it holds | Why it is out of P1 |
|---|---|---|
| `apps/cla-evidence/infra/variables.tf` | endpoint default for a variable | no backend opener; its root is listed through `main.tf`; moves in P6 |
| `apps/web-platform/infra/variables.tf` | two validations on the account id | no opener, no endpoint; P7 |
| `apps/web-platform/infra/workspaces-luks-header.tf` | local with a variable host; opener only in a comment | comment lines are dropped; P5 |
| `infra/rundevoo-run/zone.tf` | a shortened id in a comment | comment |
| `apps/web-platform/infra/tests/web-hosts-eu-pin.tftest.hcl` | the id as a test variable | no opener, no endpoint; P7 |

**Trigger proof.** Every `on.push.paths` and `on.pull_request.paths` filter of `.github/workflows` (33) was evaluated
against the PR's paths with a glob translator that honours `!` exclusions:

```text
apply-deploy-pipeline-fix 0   apply-github-infra 0   apply-inngest-rls 0   apply-rundevoo-infra 0
apply-sentry-infra 0   apply-web-platform-infra 0   cutover-inngest 0   infra-validation 0
step 6 list (apps/web-platform/infra, apply-web-platform-infra.yml, .github/actions, tests/scripts/lib, scripts/lib,
             scripts/check-cloudflare-token-drift.sh, scripts/tunnel-connector-census.sh): 0
version-bump-and-release (push)  the test and fixture (plugins/soleur/**) and both skill references
deploy-docs (push)               both skill references (plugins/soleur/skills/**)
web-platform-release (push)      both skill references; the test and fixture are excluded by !plugins/soleur/test/**
```

`apply-web-platform-infra.yml` push globs, in full: `apps/web-platform/infra/**` minus the four sub-roots
(`rung2-rehearsal`, `inngest-provision-rehearsal`, `git-data-root-key`, `lb-staging`), its own workflow file, and
`tests/scripts/lib/destroy-guard-filter-web-platform.jq`. No PR path is under any of them. `apply-rundevoo-infra.yml`
and `apply-sentry-infra.yml` also run on every pull request with no path filter; that is their plan job, not an apply,
and it is the same for every PR.

**CI wiring.** `ci.yml` job `test-bun` runs `bash scripts/test-all.sh bun`, which runs `bun test plugins/soleur/`; the
job has no path filter and `fetch-depth: 0`, and it is part of the required `test` context. A new
`plugins/soleur/test/*.test.ts` file is picked up with no registration edit. A shell suite that walks the tree would be
refused by the corpus-walker arm of `scripts/lint-orphan-test-suites.sh` unless it is classified in
`scripts/lib/test-affected-paths.sh`, and `scripts/lib` is on the step 6 list: that is the trap of learning
`2026-11-30-the-lint-fix-put-my-pr-on-a-freeze-list-its-body-said-it-avoided.md`. `test-bun` is skipped only by the
oracle lane, whose surface holds no `.tf` and no skill script.

**Prototype.** A 45-line bun script of the census below ran on this tree in 0.45 s: the same twelve, 0 no-endpoint
blocks, 41 candidates. On throwaway fixture repos it matched a literal, an uppercase and a jurisdiction-host backend, a
variable-host generator, an escaped-quote generator, a JSON backend and a backend-config flag; it did not match another
account's literal host, a commented backend or a variable default; it threw outside a repository.

**Learnings applied.** `2026-08-04-a-count-framed-ratchet-cannot-see-a-rename.md` (pin the set, not the count);
`2026-08-13-i-wrote-two-guards-against-vacuity-and-both-guards-were-vacuous.md` and
`2026-08-10-a-guard-that-cannot-be-driven-red-is-vacuous-four-rounds-four-instances.md` (floor outside the guard's own
path); `2026-10-04-a-new-suite-is-invisible-to-repo-ratchets-until-tracked-...md` (stage the file before running
ratchets); `best-practices/2026-09-14-a-registry-that-carries-its-own-hash-certifies-itself.md` (anchor; see Guard 1).

**Skill text facts, measured in this worktree.** `ship/SKILL.md` has 121 bytes below its ceiling, `plan/SKILL.md` 11,
`review/SKILL.md` 10. The arm text has one copy, `review/references/review-evidence-comment.md` `## Arm check`; its
fence is pinned by `plugins/soleur/test/arm-check-sites.test.sh`. The planned paragraph leaves that suite's ledger green on a scratch copy. `.claude/hooks/ship-kb-archive-gate.sh` was run on
four arm shapes: the documented block passes; a quoted or variable `cd` is refused; text after the first `gh pr merge`
line's operand is refused. Corrected at review: an absolute `cd` passes only with no check in the call. Before the
check it is refused, because the check's `$(…)` puts a `)` between the `cd` and the merge. No skill `description:` changes, so no budget check.

**Property list.** P-a: no tracked root beyond the nine names the legacy endpoint in a backend. P-b: no tracked
generator beyond the three emits one. P-c: the list never holds an entry that no longer applies. P-d: the list never
grows or swaps. P-e: the test cannot pass by reading nothing. P-f: the check runs on every PR.

**Cut list.** A `scripts/test-all.sh` registration and an ALWAYS_ON entry (P-f is already bought by `test-bun`); an HCL
parser (the file-level conjunction is exact on this tree); a pinned list of non-backend mentions (not asked); a separate
CI job (same property, adds a required context); a data file compared at the merge base (CTO ruling B).

## Design

New file `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts`. Two exported-in-file pure functions and two inline
lists; no data file.

- `P1_BASELINE`: the twelve paths, split nine `roots` and three `generators`, frozen. Its comment: it may only lose
  members; growth needs a CTO ruling cited on that line; P7 empties both lists.
- `LIVE`: the current list; equal to the baseline in this PR. Phases P4 and later delete lines from it. A rollback that
  restores a deleted line is legal, because the line is still in the baseline.
- `census(repo)`: candidates are tracked files matching the legacy id (any case) or an R2 host, through
  `git grep -lazi` with the bare `knowledge-base/` root excluded (records and runbooks, never executed; six of them
  would match). Exit status above 1 throws. Each candidate is read (an unreadable file throws), full-line `#` and `//`
  comments are dropped in Terraform files, and it counts when it has an s3 backend opener (HCL, escaped-quote, JSON or
  `terraform_remote_state` form, or a backend-config flag, or it is a `.tfbackend` file) AND names the legacy endpoint.
  Naming means the legacy id anywhere, or an R2 host left over after removing hosts whose account label is another
  literal 32-hex id. So a variable host fails closed, and P4's generators must write the literal new host.
- Every entry is a full file path, so a second matching file in a listed root is also red.
- One extra red: a tracked `.tf` or `.tofu` whose comment-stripped `backend "s3"` block body has no endpoint setting
  (the endpoint would come from outside the file), or whose block does not close. The check reads the block body only.
- `problems(census, live, baseline)`: returns messages; the test expects none. It checks census equals `LIVE` both
  ways, `LIVE` is a subset of `P1_BASELINE`, no duplicates, and the baseline sizes are exactly 9 and 3 (the cap).
  A new-entry message names #13199, "waits for P4 or needs a CTO ruling", and the file.
- Needles are joined from parts at run time, so the test does not match itself; it is not exempted. The file holds no
  literal `knowledge-base/` sub-path (`scripts/test-affected-kb-consumers.test.sh` reads `*.test.ts`); citations are
  issue numbers.
- Fixtures: temporary git repositories through `gitFixtureEnv`, files synthesized, removed after each test.

**Declared residuals** (in the file header): a generator that keeps the opener and the endpoint in two files; an id
built from string pieces; an endpoint passed only through an environment variable to a generator; a file not yet
tracked; the local `--affected` run does not select this suite for a diff that only adds a root elsewhere (CI does).
One diff can edit both lists and the test: it is a visible review item, not a security boundary (accepted in ruling B).

## Guard Contract

### Guard 1 — legacy R2 endpoint shrink list

**Property.** Every tracked file outside the bare `knowledge-base/` root that both opens an s3 backend and names the
legacy R2 endpoint is in `LIVE`, every `LIVE` entry is such a file, and `LIVE` is a subset of the frozen twelve.

**Assembly.** The single chokepoint is `census(repo)` over `git grep` of the whole tracked tree (any extension), joined
to `problems(...)`. The live assertion and every mutation row call the same two functions; there is no second path. The
second input is the pair of inline lists. The runner path is `ci.yml` `test-bun` to `scripts/test-all.sh bun` to
`bun test plugins/soleur/`.

**Anchor.** The frozen baseline, whose own comment demands a cited ruling. A merge-base comparison was ruled out: the
rollback prescribed in ruling item 3 re-adds list lines and would make a required check red.

**Mutation matrix.**

| # | Mutation (fixture repo unless said) | Must be |
|---|---|---|
| M1 | add a tenth root with the literal endpoint, after nine compliant ones | RED, names the file |
| M2 | add a fourth generator with the literal endpoint | RED, names the file |
| M3 | a listed root's file stops naming the endpoint; a listed file is deleted | RED, stale entry |
| M4 | the tree has no match at all, list unchanged | RED with twelve stale entries, never a pass |
| M5 | swap: remove one root, add another, edit `LIVE` to match | RED, not in baseline |
| M6 | add a root plus its `LIVE` line plus its baseline line | RED, baseline size is not 9 |
| M7 | second matching file inside a listed root | RED |
| M8 | uppercase id; jurisdiction host; variable host; escaped-quote opener; JSON backend; backend-config flag | RED each |
| M9 | `backend "s3" {}`; endpoint token only outside the block; unclosed block | RED each |
| M10 | dispatch: `census` pointed at a directory that is not a repository; an unreadable candidate | throws, never an empty result |
| M11 | harness: `problems` given an empty census with the real lists; duplicate line in `LIVE` | RED each |
| C1 | control: the canonical twelve | PASS |
| C2 | control: a backend on another account's literal host; a commented-out backend; a variable default with the legacy endpoint and no opener | PASS |
| C3 | control: P4-style shrink (files moved off the endpoint and their `LIVE` lines deleted), then a rollback restoring both | PASS |

Harness rows: deleting any one of the predicate's clauses in a scratch copy must make at least one named row fail
(run at work time, recorded in the PR body); the row count is asserted outside `problems`, so an emptied table is red.

## Files to Create

- `plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` - the guard and its mutation proof.
- `knowledge-base/project/learnings/2026-12-01-a-green-gate-on-a-commit-review-was-about-to-replace.md` (date at
  authoring) - the carried learning.

## Files to Edit

- `plugins/soleur/skills/ship/references/decision-challenges-render.md` - one bullet in `## Render`:

```text
- **Paraphrase a quoted record sentence.** The follow-through enrollment hook (`.claude/hooks/ship-soak-followthrough-gate.sh`
  owns the patterns) reads the PR body and the plan the body links. A ruling, plan row or record that quotes an ADR's
  status sentence word for word reads as a time-gated close criterion, and the gate then demands enrollment for every
  `Ref #N`. Name the sentence ("the ADR's status paragraph") instead of quoting it; do not use the override for this.
```

- `plugins/soleur/skills/review/references/review-evidence-comment.md` `## Arm check` - one paragraph directly after the
  fence; the fence itself is unchanged:

```text
Run the call from the checkout's cwd and start it with the check: no `cd` is needed, and `ship-kb-archive-gate.sh`
refuses one whose operand it cannot resolve (quoted, a variable, `~`, `-`, missing). End every `gh pr merge` line at
its `--match-head-commit` operand: text after the first copy in the lock block (`; echo ...`) is refused.
```

No SKILL.md body is edited (byte ceilings), and no `.tf`, workflow, provision script, `scripts/lib` or `model.c4` file.

## The learning

One file, sections Problem, Solution, Key Insight, Session Errors, with one prevention per error:

1. A gate ran on a commit that review was about to replace. Run the long gate once, on the post-review head.
2. `grep -c '^-[^-]'` cannot see deleted list items (the removed line starts `--`). Count with `git diff --numstat`.
3. A remote rejection printed `(failed)` and a plain retry cleared it. Retry once before diagnosing.
4. The pencil suite timed out (three tests at load 20 or more). Read `/proc/loadavg` first; tracked in #12853.
5. A `ps` filter matched its own command line. Use a pid or `pgrep` with a bracketed pattern; hook-enforced already.
6. A record quoted an ADR's status sentence and tripped ship's enrollment gate. Edit (a) above.
7. The arm call was refused for a leading `cd` and for text after the operand. Edit (b) above.

Plus the planning-time insight: a corpus-walking shell suite would have forced an edit on a step 6 path; the test's
location avoided it.

## Implementation Phases

1. **RED first.** Write the fixture rows and the live assertion with `census` returning nothing; see M1 to M11 and the
   live assertion fail. Then implement `census` and `problems` until all rows hold.
2. **Skill references and learning.** Apply the two edits; write the learning.
3. **Verify.** Stage everything, then run the checks in Acceptance Criteria. Re-run the trigger proof against
   `git diff --name-only origin/main...HEAD` after every fix.

## Open Code-Review Overlap

None (open `code-review` issues were searched for the three file names).

## Domain Review

**Domains relevant:** engineering

### Engineering

**Status:** reviewed
**Assessment:** CTO agent, 2026-12-01: location, census scope and skill files accepted; the merge-base anchor rejected in
favour of a frozen baseline; full-path keys, block-scoped endpoint check and no self-exemption added. Rulings are rows in
`decision-challenges.md`.

No user-facing surface, so no Product gate. No regulated data, infrastructure, persistent store or new connection; no
architectural decision (the decision is the ADR-329 amendment already on main).

## Observability

```yaml
liveness_signal:
  what: the bun suite r2-legacy-endpoint-shrink inside the required test context
  cadence: every pull request, merge-queue entry and main push
  alert_target: red required check on the pull request; main-health monitor on main
  configured_in: .github/workflows/ci.yml job test-bun, scripts/test-all.sh run_suite "plugins/soleur"
error_reporting:
  destination: CI job log of test-bun
  fail_loud: the failing message names the file, #13199 and the waits-for-P4 rule
failure_modes:
  - mode: a new root or generator names the legacy endpoint
    detection: live assertion
    alert_route: red required check
  - mode: the census reads nothing
    detection: twelve stale-entry messages, or a throw when git fails
    alert_route: red required check
logs:
  where: GitHub Actions run log
  retention: repository default
discoverability_test:
  command: git grep -l P1_BASELINE -- plugins/soleur/test
  expected_output: "r2-legacy-endpoint-shrink.test.ts"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "a test pins the tracked .tf backends and generators that name the legacy endpoint to a shrink-only list (nine roots, three scripts), with a mutation proof" | Design, Guard 1 | mapped |
| 2 | "Wire the test into CI so that a PR adding a new .tf root or a new generator that names the legacy endpoint actually runs it and goes red" | CI wiring | mapped |
| 3 | "prove that the test's own location matches none of them" | Trigger proof, AC4 | mapped |
| 4 | "a stale list entry goes red, (d) a scan that returns zero matches does not pass vacuously" | M3, M4, M10, M11 | mapped |
| 5 | "Decide .tf scope carefully" | Terraform text table, Design | mapped |
| 6 | "the learning carried from the ADR-329 R2 amendment PR" "and its skill edit" | The learning, Files to Edit | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| test file | asks 1-5 | asked |
| learning | ask 6 | asked |
| two skill references | "The plan must name which skill file(s) get which short edit" | asked |
| no-endpoint block red | "any variable/obfuscated forms that the generators use" | asked |

### Split Assessment

- Subsystems touched: 2 - `plugins/soleur`, `knowledge-base`
- Planned files: 4 plus plan records | Estimated changed lines: 450
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] AC1: `bun test plugins/soleur/test/r2-legacy-endpoint-shrink.test.ts` passes, and the live census prints 9 roots and
  3 generators with the list committed in the file.
- [x] AC2: rows M1 to M11 and C1 to C3 exist and pass, each asserting the named file or message, through the same two
  functions as the live assertion.
- [x] AC3: a scratch copy of the tree with a tenth root, and one with a fourth generator, fails the live assertion
  (written into the PR body at ship). A mutation battery over the predicate clauses goes in the PR body too, with each
  survivor named. Measured after the review's verification pass: 79 of 82 mutants killed. The survivors are a loosened row
  verdict (an instrument edit; no code under test changes) and two edits to the live assertion, which no row in the
  same file can see.
- [x] AC4: the paths in `git diff --name-only origin/main...HEAD` match zero push globs of any `apply-*` or cutover
  workflow, zero `infra-validation.yml` globs, and zero step 6 paths; the PR body states which workflows do fire
  (plugin release, docs deploy, web release) and why that is not an apply.
- [x] AC5: `plugins/soleur/test/arm-check-sites.test.sh`, `plugins/soleur/test/cto-interface-selector.test.sh`,
  `plugins/soleur/test/components.test.ts`, `scripts/test-affected-kb-consumers.test.sh` and
  `scripts/lint-orphan-test-suites.sh` pass with the new file staged, and no file under `scripts/` changed.
- [ ] AC6: `python3 scripts/lint-guard-contract.py` passes on this plan, and the enrollment detector finds nothing in this
  plan or the PR body.
- [ ] AC7: the PR body has `Ref #13199` and `Ref #13201` and no closing keyword for either.
- [x] AC8: the learning records the seven errors, each with a prevention.

Added at review (two rounds of the panel's findings): rows M3c, M8j to M8n, M9f, M12, C3b as a row, C4 and C5, a
linear-time row, and a check that every row ran. The rows run on their own fixture lists. Census changes: the openers
accept every label spelling HCL accepts (comments in any slot, written so they cannot backtrack exponentially), unquoted
keys, YAML lists, member paths and backend-named partial files. The no-endpoint check requires a literal https endpoint
on its own line and reads remote-state blocks in any spelling (comments in the labels and in `backend = "s3"`)
and in `.tf.json`; a span that holds another block fails closed. Symlinked Terraform or backend files,
symlinks into the knowledge base or out of the repository, and submodules are reported. The messages name the remedy,
including the rollback and baseline edits.

Before arming (main session): #12931 is re-read for a new freeze, the latest web release on main is green, and the merge is
announced on #12931. After the merge: the plugin release, docs deploy and web release runs for the merge commit are read,
and one line with the merge SHA is posted on #12931. No skip token is needed, because no apply push path matches.

## Test Scenarios

The mutation table in Guard 1 is the scenario list.

## Non-Goals

Moving any backend, editing any generator, the Terraform-root rule text and the non-backend mentions: phases P4 to P7 of
#13199, already tracked there. Splitting the list or the test per phase is not needed.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6.
- Stage the test file before running repository ratchets: they read tracked files.
- The opener pattern must not match its own source, and the fixture strings must not hold a literal opener and id pair; the
  live assertion is what shows it.
- Any edit that adds a file re-opens the path claim: re-run AC4 at each push.
- The main worktree's checkout is stale; read skill text from this worktree.

---
title: "feat: ratchet-lane pipe-guard member and a command-derived, registry-checked Review-Evidence seats= token"
type: feat
date: 2026-12-10
slug: ratchet-lane-pipe-guard-member-and-review-seats-derivation
branch: feat-one-shot-13751-ratchet-lane-pipe-guard-and-seats-derivation
issue: 9294
closes: []
priority: p3
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# feat: ratchet-lane pipe-guard member and a command-derived, registry-checked Review-Evidence `seats=` token

## Enhancement Summary

**Deepened on:** 2026-12-10 (deepen-plan; fan-out kept minimal on an internal-tooling plan, all subagents on sonnet).
**Gates run (all pass):** 4.6 User-Brand Impact (threshold `none`, no sensitive path in Files to Edit/Create), 4.7 Observability
(5 fields present; the probe verb `bash` is allowlisted, the command `bash scripts/pre-push-ratchet-lane.sh --print-members` is not
suite-shaped and `--print-members` exits before any fetch, `expected_output` is the literal `grep-q-pipe-guard`; no ssh), 4.8 PAT (no
hits), 4.9 UI and 4.10 encryption and 4.13 task-design (not triggered), 4.11 Guard Contract (`scripts/lint-guard-contract.py`: 2
entries, green; both Assemblies name the structure, not today's members), 4.12 Scope Check (one unfenced section, all three sub-sections,
`Recommendation:` present, no `unmapped`/empty-justification rows).
**Verified live this pass:** cited issues/PRs resolve (#9294, #13919, #13883, #13826, #8859 OPEN; #13707, #13751 MERGED; #13099 CLOSED and
cited only as the origin of the existing `tests/scripts/argv-bearer-sweep/*.sh` kb-arm condition at `scripts/pre-push-ratchet-lane.sh`);
no AGENTS rule ids are cited in the plan body; `conditional_reason` is currently called WITHOUT a name inside a capture subshell
(`_reason="$(conditional_reason)"`, dispatch block), which is exactly the call site this plan changes to `conditional_reason "$name"`;
`MEMBER_FILES` (branch-tier dedup) and `BRANCH_ALL` exist as the plan describes; `SEAT_REGISTRY` is the 21-leaf literal in
`fix-round-seats.sh` (single source for `--print-registry`); the trailer read shape (`git log -1 --format=...valueonly` -> `<mode> N/M agents`
plus a blank line) was measured on a real commit.
**Sharp-edges pass (subagent read all 419 lines of `plan-sharp-edges.md`):** 12 findings, all applied: technical-ruling-gate shape fix
(`decision-challenges.md` now passes), generator self-check and `|| exit 1` / `${SEATS:?}` fail-fast, anchored single-occurrence `seats=`
extraction with `unread` for any non-`ok count=`/`bad:` checker output, real trailer shapes pinned in the stub git, ADR-179 A20 root
provenance in the `unread` text, positive-control twins for every lane miss row, argv-bearer fragment parity in the lane predicate, dated
sibling-PR claims, four new acceptance criteria (positive `{40}` pin, untouched-paths, scope subset, ruling gate), the 7-39 hex transition
note, and an anti-vacuity floor for `fix-round-seats.test.sh`.
**Plan-review (simplicity, sonnet):** mechanical findings applied (contradictory reconciliation cell, a non-mutation matrix row and a
no-op lane row removed, ACs given runnable commands, Arm 26 fallback trigger named); three taste findings (drop `--artifact-dir`, drop
`--print-registry`, shrink the Guard Contract matrices) recorded in `decision-challenges.md` as kept, with reasons.

**New considerations discovered:** (1) the lane's capture-subshell call site means a name-keyed `conditional_reason` must read the name
from its argument, not from loop state; (2) an open PR whose latest evidence head is 7-39 hex stops matching the arm check after the
`{40}` change (documented transition re-post); (3) `performance-oracle` is a real main-panel leaf, so "fix-round-only" is enforced
structurally (clause + disjointness + count), not by a registry subset.

Spec lacks a `spec.md` for this branch, so `lane:` defaulted to `cross-domain` (TR2 fail-closed); the change is
single-domain internal tooling and the value only affects the Phase 2.5 fan-out, which resolved to no domains.

## Overview

Two operator-approved retrospective proposals from PR #13751 (Ref #9294) become one small tooling PR:

1. **13751-02** — the pre-push ratchet lane (`scripts/pre-push-ratchet-lane.sh`) already runs two of the three
   registry ratchets a NEW test file trips (corpus weight budget, `fixture-relative-assert`) but not the third
   (`.claude/hooks/grep-q-pipe-guard.test.sh`: PRODUCER_JOIN row + `PJ_TRIPLES`). Add it as a **conditional-tier** member
   and prove it with lane-suite rows.
2. **13751-04** — `seats=` is the one `Review-Evidence:` field no command prints, so it was typed from memory and had
   to be superseded. Add a command that prints the token, make the template paste it, and extend the post-time
   format check to validate it.

No product code, no runtime surface. Source of truth for both: the proposal bodies under
`.soleur/retrospective-proposals/` and the learning
`knowledge-base/project/learnings/workflow-issues/2026-12-09-a-runner-edit-makes-the-local-battery-a-four-hour-gate-and-the-new-file-ratchets-fire-only-in-ci.md`.

## Research Insights

**Premise Validation.** Checked: #9294 is OPEN (cited as `Ref`, not closed by this PR); both proposals exist with
`status: approved`; `LANE_MEMBERS` on this branch carries `fixture-relative-assert` and
`test-all-corpus-weight-budget` and no `grep-q-pipe-guard` row (grep of the table); `.claude/hooks/*.test.sh` is in
`bash scripts/test-all.sh --print-suite-globs`, so the registration anchor is the `glob:` class; the #13707 format
self-check (head 40 hex, `coverage=` once, `unresolved-P1-P2=` once) is in `review-evidence-comment.md`, and the arm
check there still captures `{7,40}`. Collision pre-check for #9294: no open PR names it; two foreign `test-all.sh`
processes belong to other worktrees (not duplicates). Open PRs touching nearby files (`gh pr diff --name-only`, 2026-12-10; re-read at each re-sync): #13883 adds two NEW scripts
under `review/scripts/` and edits review/ship `SKILL.md` and `risk-tier-and-fix-rounds.md` (no planned-file overlap), #13826 edits
`grep-q-pipe-guard.test.sh` and `scripts/lib/test-affected-paths.sh` (see Risks: `PJ_TRIPLES` is recomputed on the merged tree
as a delta against the merge base, never summed). ADR corpus: ADR-127 (trailer is a boolean), ADR-242 (local gate), ADR-267 (tiered
review, fix rounds) — none rejects the mechanisms here. **Stale premises in the proposal text, corrected:**
(a) `--agents-ran` is a COUNT, not a list; (b) `performance-oracle` is a legitimate main-panel seat for class `code`
and `SEAT_REGISTRY` is pinned equal to the workflow's seat set, so there is no registry subset that is
"fix-round-only"; (c) `observability-coverage-reviewer` is not in the registry at all (an unknown token); (d) the
transcript's artifact stems (`simplicity`, `structural`, `security`, ...) are workflow dimension keys, not registry
leaves; (e) "the 11413 comment" in this plan means transcript line 11413 of the #13751 session quoted in the proposal (not an issue or PR number); its seat line is replayed as a SYNTHESIZED fixture built from the proposal's quoted text; (f) the `+ fix rounds (...)` clause appears in no current document — it is new text this PR must document.

**Property List.**
- P1. A diff that adds a test suite is checked locally against the pipe-guard ratchet before its first push.
- P2. The 17-75 s pipe-guard member does not run on pushes that cannot trip it.
- P3. One lane run reports the weight, P1b and pipe-guard ratchets together.
- P4. The `seats=` value is printed by a command that normalizes and validates names, not typed from memory.
- P5. A posted comment whose `seats=` names a non-registry leaf, repeats or double-lists a seat, or whose main count
  differs from the trailer's count prints `EVIDENCE_FORMAT bad`; an honest generated one prints `ok`.
- P6. The arm check and the post-time check agree on what a valid `head=` is (40 hex).

**Cut List** (mechanism -> property -> what already covers it, or why cut):
- A registry subset of "fix-round-only seats" -> P5 -> cannot exist (parity-pinned single set); the structural clause
  plus count/duplicate checks cover it (CTO ruling).
- Embedding the seat count in the comment (`seats=N:`) -> P5 -> the HEAD trailer's `Reviewed-Coverage: <mode> N/M agents`
  already carries N independently (CTO ruling).
- A new `*.test.sh` for the generator -> P5 -> rows in `fix-round-seats.test.sh` (registry owner) and
  `arm-check-sites.test.sh` (owner of the format-parse harness) buy the same property without tripping the four
  new-file ratchets this PR exists to move left.
- An unmodified-seed control run of the real pipe-guard suite -> P3 -> proven through lane plumbing with stub members;
  the real RED run carries the probe-specific message (CTO ruling).
- Editing `scripts/suite-durations.tsv`, `scripts/lib/test-affected-paths.sh`, or review `SKILL.md` -> none of the
  properties; durations are CI-generated, a non-registration hunk in `test-affected-paths.sh` forces the FULL
  affected fallback, and review `SKILL.md` sits at its body ceiling.
- Adding `observability-coverage-reviewer` / `nextjs-react` to the registry -> deferred, tracked in #13919.

**Institutional learnings applied.** Run no wrapper `timeout` around the lane (outer timeout produced
`reason=unguarded-exit`); raise `MIN_ASSERTED` in lockstep with every row; each lane arm needs a hit row AND a miss
row; never `producer | grep -q` under pipefail; pin gate text as whole blocks (the arm-check fence is byte-pinned in
`arm-check-sites.test.sh`); keep reference edits out of `ship/SKILL.md`; recompute `PJ_TRIPLES` from the
`PJ-DERIVE-BEGIN/END` block, never by hand; `emit-review-trailer.sh --agents-ran` takes counts.

## Research Reconciliation — Spec vs. Codebase

| Proposal claim | Reality | Plan response |
|---|---|---|
| `emit-review-trailer.sh` "already receives the seat list through `--agents-ran`" | it is an integer count (`AGENTS_RAN`, script lines ~199-251) | new sibling script takes the seat names; `--agents-ran <n>` is a cross-check |
| the check "must fail on `performance-oracle` in the main list" (replay of the 11413 comment) | `performance-oracle` is in `SEAT_REGISTRY` and in `CLASS_DIMENSIONS.code`; the count matched in the transcript (so it cannot catch it); only `unknown-seat` catches a wrong list | replay row asserts the failure on a made-up name (unknown); main-list/clause rules are structural |
| "fix-round seats are only accepted inside `+ fix rounds (...)`" | no such clause exists; no registry subset is fix-round-only | define the clause (documented in the reference), enforce disjointness + count |
| "reads the review artifact directory" | no standard artifact dir; seat files are named by dimension key | `--seats` is the only input (no artifact-stem input) |
| lane "parity arm asserts argv equals the `test-all.sh` registration" | registration is the SUITE_GLOB `.claude/hooks/*.test.sh` (glob-class anchor, like `context-sanitize`) | EXPECTED row `grep-q-pipe-guard|conditional|bash .claude/hooks/grep-q-pipe-guard.test.sh|glob:.claude/hooks/` |
| "replay on pre-fix head 0e44755e89" | commit not reachable from this checkout (unverified) | not an acceptance criterion; the synthesized RED/GREEN rows replace it |

## Open Code-Review Overlap

One open code-review issue names a planned file: #8859 (`review: PR #8858 deferred Laya/Jev debt-ledger entry`,
names `emit-review-trailer.sh`). **Acknowledge:** unrelated concern (a ledger entry), this PR edits
`emit-review-trailer.sh` only for the count predicate (review fix round 2), not the ledger concern; it stays open.

## Proposed Solution

### Workstream A — pipe-guard conditional lane member (13751-02)

`scripts/pre-push-ratchet-lane.sh`
- Add `"grep-q-pipe-guard|conditional|bash .claude/hooks/grep-q-pipe-guard.test.sh"` to `LANE_MEMBERS` after the
  kb-consumers row; update the header comment (members list, "conditional" paragraph).
- `conditional_reason` takes the member name: `test-affected-kb-consumers` (and any other conditional name, preserving
  the seam rows, which use the production name) keeps the existing kb trigger unchanged; `grep-q-pipe-guard` uses a new
  predicate. The dispatch block calls `conditional_reason "$name"`. The function stays defined above
  `__DISPATCH_BLOCK_BEGIN__` (the reorder mutant splices that region).
- New predicate, file-operand reads only (never `producer | grep -q`):
  1. `git diff -z --no-renames --diff-filter=A --name-only "$BASE" HEAD` into `$PARENT/branch-added.txt`; any path
     that is `*.test.sh`, satisfies `is_suite_file`, or is a `tests/scripts/argv-bearer-sweep/*.sh` fragment (the
     two-part condition the kb arm already uses, #13099) fires `new-test-suite:<path>`; a diff failure fires
     `added-diff-error` (fail toward coverage, as the baseline arm does).
  2. For each modified suite in `$BRANCH_ALL` (not already added): `git diff -U0` to a file, keep `^+` lines minus
     `^+++` (the existing `{ grep ... || true; }` file-operand form), and fire `stubbed-verb:<path>` when an added line DEFINES a stub of doppler/ssh/gh/terraform:
     `<verb>() {`, `function <verb>`, or a heredoc/redirect/`stub`-helper writing a path ending in `/<verb>`.
     Comment-only mentions and removed lines do not fire. Known blind spot (loop-built shims) is documented by a row.
- The branch tier already skips a branch-touched suite that is in the member table (`MEMBER_FILES`), so
  `grep-q-pipe-guard.test.sh` is not run twice.

`scripts/pre-push-ratchet-lane.test.sh` (new `Arm 26`; floor `MIN_ASSERTED` raised in lockstep)
- Parity: add the EXPECTED row; the existing both-direction parity and glob-anchor loops cover it. Arm 1 asserts
  `--print-members` names `grep-q-pipe-guard`.
- Trigger rows (stub members through the seam): fires on an added suite; fires on a modified suite adding
  `doppler() {`; does NOT fire on an unrelated branch, a comment-only `# gh` line, a deletion-only edit, or a
  non-suite added file; the kb-consumers member and the pipe-guard member are isolated (each fires without the
  other); two added/modified files where only the SECOND qualifies still fires; every miss row is built on the SAME
  fixture as a positive-control twin whose one defining line is made live (which must fire), and asserts
  `verdict=SKIP reason=no-trigger` positively, never a negated grep; documented blind-spot row (loop-built
  shim) asserts SKIP.
- "All three together": one lane run on a branch that adds a `*.test.sh`, with stub members named exactly
  `test-all-corpus-weight-budget`, `fixture-relative-assert` (both fast) and `grep-q-pipe-guard` (conditional), each
  failing with its own line: assert `rc=1`, three `member=<name> ... verdict=RED` receipt lines, `members=3 red=3`,
  and that the SHIPPED table (`$LANE_TABLE`) names all three with `grep-q-pipe-guard` in the conditional tier.
- Real RED row (CTO option C): seed `git archive HEAD -- . ':(exclude)knowledge-base'` (141 MB, 8452 files; the scoped
  Arm 25 seed aborts the suite with `UNRESOLVED: no swept file under tests/`), stage it through the shared
  `git_fixture_env` builder, add a probe suite `plugins/soleur/test/zz-lane-probe-doppler.test.sh` that stubs
  `doppler` and names a workflow file that pipes into doppler only as text, run the member argv READ FROM `$LANE_TABLE`
  once, assert rc not in {0,8,9} and the line `unlisted pair: plugins/soleur/test/zz-lane-probe-doppler.test.sh stubs 'doppler'`.
  Measured on this host: control run 75 s wall (CI 17.4 s); only the RED run is executed, so the arm adds ~17-45 s
  on CI. No GREEN real run; GREEN is the plumbing rows above.

### Workstream B — `seats=` derivation (13751-04)

`plugins/soleur/skills/review/scripts/fix-round-seats.sh` (registry owner; read-only additions)
- `--print-registry`: one leaf per line from `SEAT_REGISTRY` (single source of truth, no copied list).
- `--resolve-seat <tok>`: normalizes (`soleur:...:leaf` prefix strip, `dim_to_leaf`, plus new aliases `simplicity` ->
  `code-simplicity-reviewer`, `structural` -> `structural-enumeration`); prints the leaf and exits 0 when it is a
  registry leaf; prints nothing and exits 1 otherwise (never echoes the raw token).

`plugins/soleur/skills/review/scripts/review-seats-token.sh` (new, pure bash, no pipe into git/gh)
- `--seats <csv>`, optional
  `--fix-round-seats <csv>`, optional `--agents-ran <n>`. Every name goes through `fix-round-seats.sh --resolve-seat`;
  unknown -> exit 2 naming a sanitized token.
  `--agents-ran <n>` must equal the main-list count (exit 2 otherwise; `0` prints `seats=none`). Output, one line:
  `seats=a, b, c` or `seats=a, b, c + fix rounds (x, y)`, registry order, deduped; a seat resolved into both lists
  is exit 2. Value grammar (pinned, strict): seats separated by exactly `, `; the only other forms are `none` and the
  single ` + fix rounds (<list>)` suffix; a bare `,` without the space is `malformed`. Before printing, the generator runs
  its own composed value through the same `--check` code path and exits 2 unless it is `ok` (printed only when every
  check passed).
- `--check '<value>' [--expect-count <n>]`: the post-time validator (an empty value is `bad: malformed`). Prints `ok count=<k>` (exit 0) or
  `bad: <reason>` (exit 1): `malformed`, `unknown-seat:<sanitized>`, `duplicate-seat`, `seat-in-both`,
  `count=<k> expected=<n>`. Quantifies over EVERY token of the main list AND the clause.

`plugins/soleur/skills/review/references/review-evidence-comment.md`
- Template paragraph: replace "`seats=`, the one value no command prints, from this session's own spawn records"
  with: derive `SEATS=$(bash "${CLAUDE_PLUGIN_ROOT}/skills/review/scripts/review-seats-token.sh" --seats '<csv>'
  [--fix-round-seats '<csv>'] --agents-ran <n>) || exit 1` in the same call and paste
  `"${SEATS:?}"` (a generator exit 2 must stop the call, never post `seats=;`); the
  `+ fix rounds (...)` clause is documented here (new text). Seats that returned nothing still go in `missing=`.
- Format-parse fence (between the `review-evidence-format-parse` markers): after the head/coverage/unresolved checks,
  extract the `seats=` value from line 1 with an anchored expression
  (`^Review-Evidence: head=[0-9a-f]{40}; .*; seats=([^;]*); missing=`, same family as the existing `head=` extraction),
  require `seats=` to appear exactly once (`grep -o 'seats=' | wc -l`, the idiom the other two fields use; an empty
  extraction is `bad: seats: malformed`), resolve the checker through `${CLAUDE_PLUGIN_ROOT}` (unset, unreadable, or
  any `--check` output that does not start `ok count=` or `bad:` — empty, rc 127, missing script — is
  `EVIDENCE_FORMAT unread` exit 2, never `ok`, never repost; the `unread` text carries the ADR-179 A20 provenance:
  the root is only the loader-printed path or a Skill `Base directory` line cut at its last `/skills/`, never a
  repo, PR or tool-text path, never guessed), read N from
  `git log -1 --format='%(trailers:key=Reviewed-Coverage,valueonly)'` (single git call, no pipe into git), run
  `--check ... [--expect-count N]`; the seats result joins the existing `&&` chain with ONE terminal print; failure -> `EVIDENCE_FORMAT bad: seats: <reason>` exit 1; success ->
  `EVIDENCE_FORMAT ok: comment <id>; seat-count=<N|unchecked>` (`unchecked` is printed whenever HEAD carries no
  count: idempotent skip, `unknown`, fix-round commit).
- Arm-check capture `(?<h>[0-9a-f]{7,40})` -> `(?<h>[0-9a-f]{40})`; update the "On `EVIDENCE_FORMAT bad`" prose for the
  seats remedy (regenerate the token, repost once); add one transition sentence: an open PR whose latest
  `Review-Evidence:` head is 7-39 hex now makes the arm check select nothing (`ARM_CHECK refused ... evidence=none`):
  re-post the comment with `git rev-parse HEAD`.

`plugins/soleur/test/arm-check-sites.test.sh`
- CANON_FENCE and CANON_BODY (the byte-pinned copies) take the `{40}` capture in the same commit.
- Stub `git` gains one allowed call (`log -1 --format=%(trailers:key=Reviewed-Coverage,valueonly)` answered from
  `$SC_DIR/trailer`, synthesized from the REAL captured shape: no trailer -> a single empty line; a trailer ->
  `<mode> N/M agents` plus a blank terminator line; the fence takes the first non-empty line and extracts `N`); the harness sets `CLAUDE_PLUGIN_ROOT` to the real plugin root. `sc_line` takes real registry
  leaves (the `seats=a,b` fixture would now be an unknown token) and a generator-produced value (the harness calls the
  real generator, never a typed string). New rows SC16.. (see Test Scenarios); `MIN_CASES` raised in lockstep.

`plugins/soleur/skills/review/test/fix-round-seats.test.sh` (its anti-vacuity floor `FIXSEATS_MIN_ASSERTIONS`, 63 today, is raised in lockstep)
- Rows for `--print-registry` (equals the script's `SEAT_REGISTRY` literal), `--resolve-seat` (leaf, dimension key,
  `soleur:..:leaf` id, alias stems, unknown, forged whitespace/metachar token never echoed), and the generator/check
  rows (unknown, duplicate, both-lists, count mismatch, `none`, `--agents-ran` mismatch, clause ordering).

## Files to Edit

- `scripts/pre-push-ratchet-lane.sh`
- `scripts/pre-push-ratchet-lane.test.sh`
- `plugins/soleur/skills/review/scripts/fix-round-seats.sh`
- `plugins/soleur/skills/review/test/fix-round-seats.test.sh`
- `plugins/soleur/skills/review/references/review-evidence-comment.md`
- `plugins/soleur/test/arm-check-sites.test.sh`
- `plugins/soleur/skills/review/scripts/emit-review-trailer.sh` and `plugins/soleur/skills/review/test/emit-review-trailer.test.sh` (review fix round 2: count predicate `0|[1-9][0-9]{0,5}`)

## Files to Create

- `plugins/soleur/skills/review/scripts/review-seats-token.sh`

Verified: `scripts/pre-push-ratchet-lane.sh`, `.claude/hooks/grep-q-pipe-guard.test.sh` and the review scripts exist
on this branch (`git ls-files`); `.claude/hooks/*.test.sh` is a registered SUITE_GLOB; `plugins/soleur/skills/*/test/*.test.sh`
registers the two existing review suites.

## Technical Considerations

- **New-file ratchet avoidance.** The one new file is a script, not a suite: no weight row, shard leg, P1b baseline or
  fixture-env-adoption row. It must not pipe into a stubbed verb: `arm-check-sites.test.sh` stubs `gh` and `git` and names
  `review-evidence-comment.md` (a producer file for the PRODUCER_JOIN derivation), so a `| git` or `| gh` in the fence
  or the script would mint an unlisted pair and move `PJ_TRIPLES` (445 on this tree). The design uses a single
  `git log` call and a here-string/`sed`, no pipe into git/gh.
- **Plugin-root anchor.** The fence uses `${CLAUDE_PLUGIN_ROOT}` exactly as `review/SKILL.md` step 3 does for
  `emit-review-trailer.sh`; the `plugin-root-anchor-debt` lane member is run to confirm no new debt.
- **`review/SKILL.md` untouched** (at its body ceiling; ADR-229 loader budget); the reference file carries the text.
- **Lane cost.** The new member is conditional (900 s bound); CI measures the suite at 17.4 s, this loaded host ~75 s.
  `scripts/suite-durations.tsv` is not edited (CI-generated; the lane suite's committed 10.8 s will drift upward — a
  generated value, not a gate).
- **NFR / architecture.** No architectural decision (no ownership boundary, substrate, trust boundary or ADR
  divergence); the C4 model is unaffected (no actor, system or store changes; `c4-count-parity` is unaffected because no
  derived cardinality in `model.c4` changes). No ADR deliverable.
- **Honest limits recorded in the reference:** the seat list is agent-supplied; the check proves
  well-formedness and count, not that a seat truly ran (self-attestation, as the file already states).

## User-Brand Impact

- **If this lands broken, the user experiences:** nothing — both changes run only on the developer's machine and in
  agent sessions (a pre-push lane and a Review-Evidence comment check); no product page, API or data path is touched.
  Worst case is a spurious RED on a push or a refused evidence comment, both fixable by re-running.
- **If this leaks, the user's data is exposed via:** no vector — no secret, credential, user data or network call is
  read or written; the lane's `env -i` scrub is unchanged and the new member runs under it.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** internal developer tooling with no user-facing artifact or data path; the
  next tier up (`aggregate pattern`) needs a user-visible failure, which neither a lane member nor a comment-format
  check can produce. The diff touches no sensitive path (no `apps/*/infra/`, doppler or workflow-secret path).

## Observability

```yaml
liveness_signal:
  what: "RATCHET_LANE member=grep-q-pipe-guard tier=conditional verdict=PASS|RED|SKIP receipt line on every pre-push lane run"
  cadence: every git push through scripts/hooks/pre-push
  alert_target: the pusher's terminal (exit 1 on RED, retained log under .git/ratchet-lane/)
  configured_in: scripts/pre-push-ratchet-lane.sh (LANE_MEMBERS row + conditional_reason)
error_reporting:
  destination: lane stdout receipt (RATCHET_LANE verdict=RED) and the retained member log
  fail_loud: yes — a RED member exits 1; an unevaluable trigger fires the member (fail toward coverage)
failure_modes:
  - mode: trigger never fires (predicate regex drifts)
    detection: lane suite trigger rows (hit AND miss) plus the real RED row
    alert_route: CI red on scripts/pre-push-ratchet-lane.test.sh
  - mode: member fires on most pushes (over-broad stub regex)
    detection: miss rows (comment-only, deletion-only, non-suite) in the lane suite
    alert_route: CI red on the same suite
  - mode: seats= check refuses an honest comment (registry drift)
    detection: generated-comment ok row; parity test pins registry to the workflow seat set
    alert_route: CI red on arm-check-sites.test.sh / review-tier-parity.test.ts
  - mode: check silently passes a wrong seat list
    detection: EVIDENCE_FORMAT bad rows (unknown, both-lists, count, 7-hex head) and the replay row
    alert_route: CI red on arm-check-sites.test.sh
logs:
  where: lane stdout; retained member logs in the repo's shared gitdir under ratchet-lane/
  retention: until the developer deletes them (local files)
discoverability_test:
  command: bash scripts/pre-push-ratchet-lane.sh --print-members
  expected_output: grep-q-pipe-guard
```

## Guard Contract

### Guard 1 — pipe-guard conditional lane member

**Property.** A branch that adds a `*.test.sh`, or adds a stub definition of doppler, ssh, gh or terraform to a
modified `*.test.sh`, makes the lane run the real pipe-guard suite and go RED when that suite reds; a branch with
neither does not run it.

**Assembly.** The property quantifies over: the `LANE_MEMBERS` row (and its tier), the name-keyed `conditional_reason`
dispatch (two triggers must stay isolated), the trigger predicate over TWO inputs (the added-file list and the added
lines of EVERY modified suite — not the first), the `--print-members` print, the parity EXPECTED table plus its
registration anchor (`--print-suite-globs`), and the branch-tier dedup (`MEMBER_FILES`). Members drift; the chokepoint
is the single `conditional_reason "$name"` call in the dispatch block.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | delete the `grep-q-pipe-guard` row from `LANE_MEMBERS` | RED: parity "expected member missing", `--print-members` row, and the "three together" shipped-table check |
| 2 | `conditional_reason` ignores its name argument (kb trigger for every conditional member) | RED: the added-suite and added-stub trigger rows (no kb read in the fixture, so the member SKIPs) |
| 3 | pipe-guard trigger made unconditional | RED: the no-trigger control, comment-only, deletion-only and non-suite rows |
| 4 | predicate stops after the first added file / first modified suite | RED: the two-file rows where only the second qualifies |
| 5 | the pipe-guard trigger also fires the kb-consumers member (or the reverse) | RED: the isolation rows |
| 6 | the member's argv replaced by `true` (dispatched, never measures) | RED: the real RED row (no `unlisted pair:` line) |

Harness rows: (a) suite-side edit — the stub `grep-q-pipe-guard` member exits 0 instead of 1: the "three together" row
must go RED (`red=2`); (b) must-PASS non-canonical inputs: a stub defined as `function ssh {` and via a
`stub "$d/terraform"` helper line fire, though the canonical fixture is `doppler() {`; (c) a floor: `MIN_ASSERTED`
raised in lockstep, so deleting the new rows reds the suite.

**Anchor.** The EXPECTED table and the shipped table live in one diff, so the stored value alone proves consistency, not
integrity. The independent anchor is the runner's own registration: the row's argv must be the file the SUITE_GLOB
`.claude/hooks/*.test.sh` registers (`bash scripts/test-all.sh --print-suite-globs`) and that file must exist; neither
moves with a lane-only edit. The real RED row re-derives the verdict from the live suite, not from a stored count.

### Guard 2 — the `seats=` post-time check

**Property.** A posted `Review-Evidence:` first line whose `seats=` value contains a token that is not a
`fix-round-seats.sh` registry leaf, repeats a seat, lists a seat in both the main list and the `+ fix rounds (...)`
clause, or whose main-list count differs from the HEAD trailer's N prints `EVIDENCE_FORMAT bad`; a comment built from
the generator's output prints `EVIDENCE_FORMAT ok`; a `head=` that is not 40 hex fails both the post-time check and
the arm check.

**Assembly.** The value reaches the fence through two producers (the generator, hand-typed text)
and is consumed at one chokepoint (the fence's `--check` call). The check quantifies over every token of the main list
AND the clause; N has two sources (the HEAD trailer, or none); `head=` is validated at two sites (the format fence and
the arm-check capture) plus two byte-pinned copies in `arm-check-sites.test.sh`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | an unknown token (`observability-coverage-reviewer`) in the main list | RED: `EVIDENCE_FORMAT bad: seats: unknown-seat` |
| 2 | an unknown token only in the `+ fix rounds (...)` clause | RED: the same (a check scoped to the main list is the defect) |
| 3 | a valid first token followed by an unknown LAST token | RED: the check does not stop at the first member |
| 4 | a fix-round seat hand-moved into the main list while N is present | RED: `count=<k> expected=<n>` |
| 5 | the same seat in both lists / twice in one list | RED: `seat-in-both` / `duplicate-seat` |
| 6 | `head=` as 7 hex (also the arm-check filter over a 7-hex line) | RED: `EVIDENCE_FORMAT bad`; arm check selects nothing |
| 7 | fence with `CLAUDE_PLUGIN_ROOT` unset (own dispatch) | `unread` exit 2, never `ok` |
| 8 | the fence skips the `--check` call | RED: rows 1-5 print `ok` |
| 9 | N absent but the disclosure dropped (plain `ok`) | RED: the `seat-count=unchecked` row |

Harness rows: (a) suite-side edit — replace the generator call in the row setup with a hardcoded string: the
"generated comment ok" row must still equal the real generator's stdout for the same inputs (derived, never typed);
(b) must-PASS non-canonical inputs: a comment with a `+ fix rounds (...)` clause and N present; a different valid leaf
set than the canonical one; `seats=none` with N=0; (c) replay row:
the 11413 seat line (eleven names including `observability-coverage-reviewer`) must be `bad`.

**Anchor.** The registry is read from `fix-round-seats.sh` at check time (one copy), and its set is pinned to the
review workflow's seats by `plugins/soleur/test/review-tier-parity.test.ts`, which a seats-only diff cannot move. N comes
from the commit trailer written by `emit-review-trailer.sh`, a different artifact from the comment.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "add `.claude/hooks/grep-q-pipe-guard.test.sh` as a conditional-tier member of `scripts/pre-push-ratchet-lane.sh` LANE_MEMBERS (trigger: diff adds a *.test.sh or modifies one that stubs doppler/ssh/gh/terraform; argv parity with its test-all.sh registration)" [brief] | Workstream A: lane script edits; parity EXPECTED row | mapped |
| 2 | "lane-suite rows in scripts/pre-push-ratchet-lane.test.sh: RED on a new suite stubbing doppler with an unlisted PRODUCER_JOIN pair, GREEN control, and one lane run reporting all three new-file ratchets together" [brief] | Workstream A: Arm 26 real RED row, plumbing GREEN rows, "all three together" row | mapped |
| 3 | "emit-review-trailer.sh (or a sibling command under plugins/soleur/skills/review/scripts/) prints the seats= token from the --agents-ran list / review artifact dir as registry leaf names" [brief] | Workstream B: `review-seats-token.sh` (+ `--print-registry`/`--resolve-seat` in `fix-round-seats.sh`) | mapped |
| 4 | "review-evidence-comment.md says to paste that output" [brief] | Workstream B: template paragraph rewrite | mapped |
| 5 | "the post-time format check validates every seats= token is a fix-round-seats.sh registry leaf, count == --agents-ran, fix-round-only seats only inside `+ fix rounds (...)`" [brief] | Workstream B: fence extension + `--check` | mapped |
| 6 | "align the arm-check head capture to 40 hex only" [brief] | Workstream B: `{40}` in the reference and both pinned copies | mapped |
| 7 | "tests for unknown token / fix-round seat in main list / 7-hex head → EVIDENCE_FORMAT bad, generated comment → ok" [brief] | Test Scenarios (SC16-SC26 id family); `fix-round-seats.test.sh` rows | mapped |
| 8 | "host is memory-contended so CI is the gate (no full local battery; plan only targeted single suites if cheap)" [brief] | Acceptance Criteria: targeted local runs only | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/pre-push-ratchet-lane.sh` edits | "add `.claude/hooks/grep-q-pipe-guard.test.sh` as a conditional-tier member" (ask 1) | asked |
| `scripts/pre-push-ratchet-lane.test.sh` edits | asks 1-2 | asked |
| name-keyed `conditional_reason "$name"` | "conditional-tier member ... (trigger: diff adds a *.test.sh or modifies one that stubs ...)" (ask 1) | asked (a second trigger cannot share the kb trigger) |
| `fix-round-seats.sh` `--print-registry` / `--resolve-seat` | "registry leaf names" (ask 3) | asked (single registry source; a copied list would drift) |
| `review-seats-token.sh` | "a sibling command under plugins/soleur/skills/review/scripts/" (ask 3) | asked |
| `review-evidence-comment.md` edits | asks 4-6 | asked |
| `arm-check-sites.test.sh` edits | asks 6-7 (the harness that runs the fence and pins the arm-check copies) | asked |
| `fix-round-seats.test.sh` rows | ask 7 | asked |
| real RED row on a 141 MB seed | "RED on a new suite stubbing doppler with an unlisted PRODUCER_JOIN pair" (ask 2) | asked |
| `seat-count=unchecked` disclosure | — | inferred — justification: CTO ruling; a count-less HEAD must neither fail an honest comment nor pass silently |

### Split Assessment

- Subsystems touched: 2 — `scripts`, `plugins/soleur`
- Planned files: 7 | Estimated changed lines: ~650
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Pre-merge (PR)

- [ ] `bash scripts/pre-push-ratchet-lane.sh --print-members` prints a `grep-q-pipe-guard|conditional|bash .claude/hooks/grep-q-pipe-guard.test.sh` row.
- [ ] `bash scripts/pre-push-ratchet-lane.test.sh` (CI; heavy on this host): the parity arm lists the new EXPECTED row and every shipped row is matched in both directions; `MIN_ASSERTED` (literal at the end of the file) is raised to the exact dynamic count of asserted rows in the green run (its derivation is written above the literal) and the suite passes.
- [ ] Same suite (CI): trigger rows: hit rows (added suite, added stub, second-of-two, deleted suite, NUL-bearing suite) and miss rows (comment-only, deletion-only, non-suite, near-miss verb names) all pass; the documented blind-spot rows (loop-built shim, sourced non-suite helper, bare pipe into a quiet grep) assert SKIP. The no-diff case is the existing Arm 14 early-exit row, not an Arm 26 trigger row.
- [ ] Same suite (CI): one stub-member lane run reports `member=test-all-corpus-weight-budget`, `member=fixture-relative-assert` and `member=grep-q-pipe-guard` RED together with `members=3 red=3`.
- [ ] Same suite (CI): the real RED row prints the `unlisted pair: plugins/soleur/test/zz-lane-probe-doppler.test.sh stubs 'doppler'` line from the member argv read from the shipped table.
- [ ] `fix-round-seats.sh --print-registry` output equals the `SEAT_REGISTRY` literal; `--resolve-seat` never echoes an unknown token.
- [ ] `review-seats-token.sh` rows: generated line for leaf, dimension-key, `soleur:..:leaf` inputs and the closed lens-only allow-list (per the latest CTO rulings); exit 2 on unknown / both-lists / `--agents-ran` mismatch; `--check` reasons as listed. There is no `--artifact-dir` and no artifact-stem input (dropped in the design pass); `--seats` is the only input.
- [ ] `arm-check-sites.test.sh`: the SC16-SC26 id family (with its letter variants) and TW1/TW1b pass (unknown token, clause-only unknown, last-token unknown, fix-round seat in main list, both-lists, 7-hex head, unresolved plugin root `unread`, generated ok, clause ok, `none` ok, unchecked disclosed, replay of the 11413 line); CANON_FENCE/CANON_BODY carry `{40}`; `MIN_CASES` is raised to the green-run count in lockstep (the suite's own literal and comment carry the number).
- [ ] `grep -n '7,40' plugins/soleur/skills/review/references/review-evidence-comment.md plugins/soleur/test/arm-check-sites.test.sh` returns nothing.
- [ ] The arm-check line that `plugins/soleur/skills/archive-kb/test/archive-kb-partial-run.test.sh` extracts (`EV=$(gh pr view PR_NUMBER ...) \`) keeps its shape; that suite (run it once locally, it extracts exactly that line) and the `delegation-verify` suite are green in CI.
- [ ] `PJ_TRIPLES` unchanged (445) when recomputed with the `PJ-DERIVE-BEGIN/END` block (`PJ_ALL="$(git ls-files)"; . <(sed -n '/^# PJ-DERIVE-BEGIN/,/^# PJ-DERIVE-END/p' .claude/hooks/grep-q-pipe-guard.test.sh); pj_join_pairs | LC_ALL=C sort -u | wc -l`; a few seconds, whole-tree read) on the merged tree; `grep -nE '[|] *(git|gh)\b' plugins/soleur/skills/review/scripts/review-seats-token.sh plugins/soleur/skills/review/references/review-evidence-comment.md` finds no pipe into git/gh and no new `grep -q` pipe.
- [ ] Targeted local runs only (cheap): `bash plugins/soleur/skills/review/test/fix-round-seats.test.sh`, `bash plugins/soleur/test/arm-check-sites.test.sh`, `bash scripts/plugin-root-anchor-debt.sh`, `bash scripts/test-all-corpus-weight-budget.test.sh`. Everything else (lane suite, pipe-guard suite, archive-kb, delegation-verify) is CI-gated; no full battery.

- [ ] Positive pin of the capture: `capture("^Review-Evidence: head=(?<h>[0-9a-f]{40})[; ]")` appears exactly once in the reference and once each in CANON_FENCE and CANON_BODY (`grep -c`); a 7-hex evidence line makes the arm-check filter select nothing (`evidence=none`).
- [ ] Untouched: `git diff --quiet origin/main...HEAD -- plugins/soleur/skills/review/SKILL.md plugins/soleur/skills/ship/SKILL.md scripts/suite-durations.tsv scripts/lib/test-affected-paths.sh` exits 0 (`emit-review-trailer.sh` dropped from this list: fixed in review fix round 2, same octal class; its count predicate and suite rows changed).
- [ ] Scope: `git diff --name-only origin/main...HEAD` is a subset of the planned files (the 6 listed plus the two `emit-review-trailer` files added in fix round 2) plus the pipeline-written plan, tasks.md, decision-challenges.md and session-state.md.
- [ ] `bash plugins/soleur/skills/ship/scripts/technical-ruling-gate.sh --branch` exits 0 (every technical row carries a `Ruled by CTO agent` ruling).

### Post-merge (operator)

- [ ] `proposal-queue.sh apply` records proposal ids `13751-02-test-ratchet-lane-new-file-members` and `13751-04-skill-review-evidence-seats-derivation` (a post-merge step, not part of the diff).

## Test Scenarios

Lane (Arm 26): L1 added suite fires; L2 modified suite adds `doppler() {` fires; L3 `function ssh {` fires; L4 `stub "$d/terraform"` helper fires; L5 comment-only `# gh` does not; L6 deletion-only does not; L7 non-suite added file does not; L8 two added files, only the second a suite, fires; L9 isolation both ways; L10 loop-built shim blind spot SKIPs (documented); L11 three-together run; L12 real RED on seed. (L3/L4 are the must-PASS non-canonical stub shapes of Guard 1 harness row b.) Added in review: L13 dispatch registration (PASS twin, no-trigger miss, RED member), L14 unknown name / empty base / shipped names, L15 helper-list parity, L17 deleted suite fires and a deleted non-suite path does not, L18 unanchored prefixed-helper shapes fire and four near-miss verb names do not, L19 stub in a sourced non-suite helper (documented blind spot), L20 NUL-bearing suite fires, L21 `-diff` attribute fires, L22 bare pipe into a quiet grep (documented blind spot).

Evidence (arm-check-sites): SC16 generated ok (N present, equal); SC17 generated ok with clause; SC18 `none`/N=0; SC19 N absent -> ok with `seat-count=unchecked`; SC20 unknown token main list; SC21 unknown token clause only; SC22 valid first + unknown last; SC23 fix-round seat hand-moved into main list (count); SC24 seat in both; SC25 `CLAUDE_PLUGIN_ROOT` unset or checker script absent/empty -> `unread` exit 2 with the A20 provenance text; two `seats=` fields -> bad; no `seats=` -> `bad: seats: malformed`; trailer shapes (none, multi-value, `sequential-fallback`) -> `unchecked`; SC26 replay of the 11413 comment text (the live id family is SC16-SC26 plus letter variants and TW1/TW1b; there is no SC27 row, and the 7-hex `head=` case stays the existing SC5 short-sha row). Arm-check: a 7-hex evidence line selects no head (the `{40}` capture).

Registry/generator (fix-round-seats.test.sh): R1-R4 `--print-registry` and `--resolve-seat`; G1-G9 generator and `--check` rows.

## Risks and Dependencies

- **#13826** edits `grep-q-pipe-guard.test.sh` (PJ rows / `PJ_TRIPLES`): if it lands first, recompute the count on the merged tree with the sourced derive block; this PR adds no PJ row.
- **Seed cost** of the real RED row (141 MB extract; ~17-45 s CI, an unvalidated estimate). Trigger: if the Arm 26 real row adds more than 60 s to the lane suite's CI shard, fall back to CTO option B for that one row and record it in the PR; the plumbing rows still carry P3.
- **Over-fire / under-fire** of the stub regex: bounded cost either way (CI measures the suite on every PR); the blind-spot row makes the gap explicit.
- Deferred, tracked: #13919 (register `nextjs-react` and `observability-coverage-reviewer`).

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or omits the threshold fails `deepen-plan` Phase 4.6; this one declares `none` with the reason above.
- Never edit `scripts/lib/test-affected-paths.sh` for a path-only convenience: any non-registration hunk there forces the FULL affected fallback (the learning's six-cause chain).
- The fence's `git log` call is the only new git call; the harness's stub git must answer it and refuse everything else.

## Addendum — 2026-12-10 (review)

Appended after the review panel; earlier sections keep their original ruling text, and the Acceptance Criteria and Test Scenarios above were refreshed in place for stale ids only.

- **`--artifact-dir` is gone.** The design pass (commit 2eee1be0bc) shipped `--seats` only: no artifact-stem input, no `simplicity`/`structural` aliases, no set-equality rule. Every earlier mention of `--artifact-dir`, artifact stems or "the only independent ground truth" is superseded.
- **Lens-only allow-list.** Per the CTO rulings of 2026-12-10 (review), `review-seats-token.sh` accepts a closed lens-only allow-list (`nextjs-react`, then amended to add `observability-coverage-reviewer` and `legal-compliance-auditor`) alongside registry leaves. #13919 narrows to registering those leaves and the listed follow-ups.
- **Test-id and floor wording.** The arm-check ids are the SC16-SC26 family with letter variants plus TW1/TW1b (no SC27). `MIN_CASES` and `MIN_ASSERTED` are set to the green-run count; their derivation lives beside each literal, so this plan carries no number.
- **Lane trigger, review panel rulings (structural G1-1/G1-2/G1-4/G1-5, security S1/S4).**
  - Widened: an unanchored `*stub <verb>` pattern (G1-1, the guard's HELPRE shape) and a `--diff-filter=D` arm that fires `deleted-suite:<path>` on a deleted suite-shaped path (G1-4). Every added-line read is `--text --no-ext-diff --no-textconv` with `--literal-pathspecs` and `grep -a`, so a NUL byte or a `-diff` attribute cannot blind the trigger (S1/S4).
  - Out of scope by ruling, documented in the lane header with blind-spot rows (L19, L22): a stub in a sourced non-suite helper (G1-2), deleted producers, a bare `| grep -q` added anywhere (G1-5; the lane does not claim the sweep verdict, CI runs the guard), `ci-deploy-test-NN-*.sh` fragments and one-hop sourced libs. Follow-up folded into #13919.
  - The kb trigger no longer names the suite seam: the lane suite's seam rows use the production name `test-affected-kb-consumers`. With no merge base the kb member still SKIPs (its own ruling) but the receipt says `reason=no-merge-base`.
- **Citations.** `#13751` is an unrelated merged PR (an Inngest host-dispatch fix) whose retrospective surfaced the proposals; code comments cite "proposal 13751-02", not the number alone.
- **Review fix round 2 (rows added to the Acceptance Criteria above).**
  - `emit-review-trailer.sh`: `--agents-ran` / `--agents-expected` take `0|[1-9][0-9]{0,5}` (suite rows: `08`, `007`, a 20-digit value, `2^64+5`).
  - `--missing` (fix-round-seats suite G11 rows, arm-check SC22d-SC22g): a seat is named when it appears as a whole word anywhere in the field, case-insensitive, `none` in any case is empty, an empty word never matches; the refusal is `seat-in-missing:<seat>` with a drop-it-from hint on stderr.
  - Lens seats by agent id (suite G10 id rows, arm-check SC20c): `soleur:...:<lens>` is accepted as the lens in generate and `--check`; a lens name and its id together are `duplicate-seat`.
  - `escalated` is not a `Reviewed-Coverage:` mode (`emit-review-trailer.sh` writes it to `Reviewed-Fix-Round:` only): dropped from the fence regex; SC21a/b now assert it is read as no trailer (`seat-count=unchecked`).
  - Lane Arm 26 table: L17b (deleted `lib/x.test.sh`, fires through the `plain` term), L23-L25 (documented blind spots: `ci-deploy-test-NN-*.sh` fragment, `lib/test-*.sh`, a `/test/` helper `gh-stub.sh`); `tr` failures in the added and deleted arms fire `added-diff-error` / `deleted-diff-error`.
  - Floors: `fix-round-seats.test.sh` 185, `arm-check-sites.test.sh` 140, lane `MIN_ASSERTED` 166 (82 + 3 x 16 + 2 + 34), `emit-review-trailer.test.sh` 46.
- **Verification state.** The lane suite, the guard suite and the seats suites are CI-verified; the lane edits were exercised locally only by hand probes of the real lane script in a throwaway fixture (NUL-byte stub, prefixed helper, near misses, deleted suite).

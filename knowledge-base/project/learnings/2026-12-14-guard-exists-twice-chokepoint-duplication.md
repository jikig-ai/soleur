---
module: OpenCode sandbox engine (web-platform agent engines)
date: 2026-12-14
problem_type: security_issue
component: service_object
symptoms:
  - "Eligibility resolver implemented fully but with zero production callers; factory re-checked a weaker subset"
  - "Direct-call census stayed green against planted multiline bypass call sites"
  - "Structural Dockerfile test reddened on the PR's own new pinned install (allowlist enumerates installs)"
root_cause: logic_error
resolution_type: code_fix
severity: high
tags: [guard-contract, chokepoint, default-deny, census, branded-verdict, pin-agreement]
synced_to: [review]
---

# Learning: a guard implemented beside its resolver is not a guard

## Problem

PR #14165 added OpenCode as a web-platform sandbox `EngineAdapter` behind a
route-config eligibility resolver (`resolveOpencodeRoute`: subscription denial,
register cell, residency, founder cap, billing/credential-shape). The 13-seat
review found the advertised chokepoint was not one:

- The resolver had **zero production callers** (tests only). The web-runtime
  factory re-implemented a subset (subscription + register + authMode) over a
  caller-fabricable route object, dropping residency, cap, and
  billingModel↔authMode match. A third copy (`enumerateResolvableOpencodeRoutes`)
  re-checked another subset. Grep evidence: `resolveOpencodeRoute` appeared
  only in its defining file and tests.
- Composition registered the factory on a caller-supplied plain boolean.
- The census that was supposed to forbid direct adapter construction was a
  single-line regex over a non-recursive scan — a planted multiline call site
  (`createOpencodeCodeAdapter\n(...)`) left it green (proven by probe, rc=0).
- The subscription enumeration test looped the denial list **imported from the
  code under test** — deleting an id from the SUT list shrank the loop and
  stayed green.
- Side-lesson from the same PR: `c4-likec4-version-pin.test.ts` enumerates the
  exact installs allowed in the Dockerfile `cli-tools` stage; adding a fourth
  pinned install (opencode) reddened it until the allowlist grew an
  exactly-one-counted pattern for the new pin.

## Solution

One mechanism, proven by callers rather than copies:

1. The factory resolves **by ids** against the production route table and
   consumes exactly one resolver verdict; composition and transport take a
   **WeakSet-branded verdict** (minted only inside the resolver) instead of a
   route object or a boolean. Forged verdicts fail typed at spawn.
2. Every other consumer (enumerator, eligibility description) is re-expressed
   **on** the resolver, so predicates cannot drift apart.
3. The census became an **AST walk** (TypeScript compiler API): identifier
   callees, import aliases, assignment-alias fixpoint, namespace member
   callees; allowed modules matched by exact `server/<file>` path, never
   basename anywhere. Each new bypass shape (multiline, comment-between-callee,
   assignment alias in a subdirectory, namespace member, allowed-basename in a
   subdirectory) got a must-RED planted row, each proven by an actual planted
   probe run (rc=1 planted / rc=0 clean), not trusted from reading.
4. Enumeration tests define their expected sets **independently of the SUT**
   (hardcoded denial list), so shrinking the SUT list reddens the test.
5. Structural allowlists that enumerate a set (Dockerfile installs) gained an
   exactly-one-counted pattern for the new member in the same change that
   added the member.

## Key Insight

Count **callers of the mechanism**, not copies of the predicate. Three partial
copies of one predicate set is how a future deny check lands in two of three
places — the defect class is duplication of the *check*, and the fix is a
single derivation point every consumer calls, plus a census whose bypass
shapes are proven with planted probes. A test that imports its expected set
from the code under test proves nothing about that set. And any structural
test that enumerates a closed set (allowed installs, allowed files) must be
extended in the same commit that adds a member, with an exactly-one count —
otherwise the enumerating test becomes the red suite nobody reads.

## Session Errors

1. **OpenCode `CLAUDE_PLUGIN_ROOT` unset at `go` gates** — recovered via the INSTRUCTIONS.md resolved root and by executing the extracted gate fences. **Prevention:** on OpenCode, set `CLAUDE_PLUGIN_ROOT` from INSTRUCTIONS §Paths before running any canonical fence; a `source=none` RESOLVE line is the expected state, not a defect.
2. **`#14165` probes resolved a PR where an issue was expected** — `gh issue view` returns PRs too; the collision disposition was settled by probing the PR explicitly and asking the operator. **Prevention:** confirm issue-vs-PR type (`gh pr view` succeeds) before running issue-shaped probes on a `#N` ref.
3. **`gh --jq --arg` misuse in an anchor probe** — probes returned usage errors; retried with inline-interpolated jq filters. **Prevention:** `gh --jq` takes a filter string only; interpolate per-file filters instead of `--arg`.
4. **Technical-ruling gate rc read through a pipe (`| head`)** — reported rc=0 while FAIL lines were present; recaptured with redirect-then-read. **Prevention:** never pipe a command whose exit code is the result; redirect to a file, capture `$?` immediately (already in work-skill prose — recurred because the first run was ad-hoc).
5. **Rebase conflict in generated `model.likec4.json`** — resolved by regenerating from the rebased `.c4` sources, never by hand-merging generated JSON. **Prevention:** generated artifacts are regenerated after rebase, before CONTINUE.
6. **Own-PR structural test reddened by the new Dockerfile pin** (`c4-likec4-version-pin`: "may hold only the three pinned global installs") — lead extended the allowlist with an exactly-one opencode pattern + fixture lines. **Prevention:** when a change adds a member to a set a structural test enumerates (installs, stages, allowed files), extend that test's allowlist in the same commit and run it before pushing.
7. **Planted-probe clean run failed on a shell CWD quirk** ("No test files found") — re-ran from the correct directory, rc=0. **Prevention:** verify `pwd` after `cd`-chained probe sequences before reading a verdict from rc.
8. **Lead affected-gate budget-deferred (rc=6, runner OOM-killed)** after all completed suites passed (81+ suites rc=0, no failures) — recorded as deferred-to-CI per the gate contract, not a pass. **Prevention:** none local; CI is the authoritative gate (already the contract).
9. **`typescript-reviewer` agent not registered on the OpenCode harness** — spawn failed `Unknown agent`; fell back to a general seat briefed with the agent definition file. **Prevention:** file-tracked (#14188-adjacent harness gap recorded in session-state; fix belongs to the OpenCode adapter generation, not this PR).
10. **Planner premise contradicted by code (Codex binary claim)** — the planning subagent's own reconciliation caught it and corrected the plan before implementation. **Prevention:** already worked as designed (premise-validation gate); no change.

---
title: The local gate defaults to the affected set plus always-on ratchets; the full battery is CI or explicit --full
status: active
date: 2026-09-18
amends: ADR-181, ADR-183, ADR-196, ADR-133
related_adrs: [ADR-181, ADR-183, ADR-196, ADR-133, ADR-177, ADR-312]
amended_by:
  - "#14480 (2026-12-31) — a named `floor` row of the light table may become `measured` through a script-built seed that `--incremental --write` writes; supersedes the `floor` clause of #12780's \"What stays absolute\" and the `floor` half of its last Alternatives row; see ## Amendment — 2026-12-31 (#14480)"
  - "#14651 (2026-12-27) — decision 3 gains the reason `extraction-failed`: a tool that dies or fails while a file is read selects the full battery; decision 10 names what the staged scope covers; decision 21 says how a record is written and when none is; decision 16 gains a third way to certify, for a change whose whole effect on selection is listed beforehand; #13221's limit 4 is closed and its limit 3 gets its method; see ## Amendment — 2026-12-27 (#14651)"
  - "#13221 (2026-12-24) — the derive's lookups are indexed and its probe recording is append-only; decision 16 gains a second way to certify an identity-preserving change without the full bench (four conditions); decision 18 points at it; decision 21 keeps the per-worktree cache, rejects a shared tier, and has two claims corrected (a memo slice under-recorded, so a cached record could narrow); see ## Amendment — 2026-12-24 (#13221)"
  - "#14462 (2026-12-21) — a measured branch-tier TIMEOUT at overloaded=no is compared against origin/main under the same bound (main=timeout|unchecked soft, host_slow= on UNMEASURED; pass|red|absent|unavailable hard); non-default runs lift the derived bound to 3x measured; the ready path prints host-slow and spends the ladder on a host-slow retry; see ## Amendment — 2026-12-21 (#14462)"
  - "#14437 (2026-12-21) — window-peak load1 sampling across each ratchet-lane member run (`PREPUSH_LANE_LOAD_SAMPLE_INTERVAL`, default 5 s), shared tree-keyed `--print-selection --paths=<P>` snapshot cache under `<git-common-dir>/soleur-cache/selection/v1/` (`scripts/lib/test-selection-cache.sh`), `_ENUM_WD_PID` deadline watchdog extended to `_PRINT_SELECTION == 1`, and signal-exiting traps in `test-affected-kb-consumers.test.sh`; see ## Amendment — 2026-12-21 (#14437)"
  - "#14399 (2026-12-20) — the branch-tier bound lookup reads every declared suite-durations table (scripts, infra, heavy) in declared order, an exact path row in any table winning over every label row; see ## Amendment — 2026-12-20 (#14399)"
  - "#14319 (2026-12-17) — derived per-member branch bounds from measured durations, the lane hint split, and the ready-path load wait plus one load-gated run, with the ladder state kept per head; see ## Amendment — 2026-12-17 (#14319)"
  - "#14136 (2026-12-14) — the workflow-consumers selector runs its selection in a bounded pool (fixed width 4, chain/free/star over test-suite-lanes.sh tokens, least-loaded in selection order); named rows pass a static cost admission (reason=cost); census-check adds census-wall beside the unchanged 450000 ms work sum; --jobs 1 is the byte-identical serial reference; the lane retains the member log on PASS; see ## Amendment — 2026-12-14 (#14136)"
  - "#12728 (2026-12-12) — delegated runner budget expiry emits AFFECTED_GATE_BUDGET_EXPIRED on stdout for armed rc=124 (including failed-before-budget), prints a stdout deadline explanation on failed-before-budget, and scopes rc=137 'deferral still applies' strictly to budget-deferred; see ## Amendment — 2026-12-12 (#12728)"
  - "#13762 (2026-12-11) — the ratchet lane gains the `workflow-consumers` conditional member (selector, census registry, cap 12 over name-matched suites only, the branch-side change list) and the `UNMEASURED` verdict (exit 3: every non-PASS member a TIMEOUT sampled at load1 > cores; one retry with raised bounds); ready still requires PASS; the required `test` context stays the merge gate; see ## Amendment — 2026-12-11 (#13762)"
  - "#13707 (2026-12-08) — the pre-push ratchet lane now gates ship's `gh pr ready` (a `RATCHET_LANE verdict=PASS` on the pushed head), never merge; the required `test` context stays the merge gate; a lane RED that main's own CI also shows routes to red-on-main-quarantine.md; see ## Amendment — 2026-12-08 (#13707)"
  - "#13467 (2026-12-03) — the operator's own mid-session rely-on-CI directive may be transcribed as the ci-is-the-gate token by the agent (operator-constraints.md item 5); supersedes #12246's no-self-authoring rule for operator-typed text only; see ## Addendum — 2026-12-03 (#13467)"
  - "#12780 (2026-11-26) — a one-row re-seat of a src=measured row to its merge_group median is a sanctioned hand edit when the drift gate accepts it; narrows ADR-312's hand-edit hole; corrects the ADR-240 citation; see ## Amendment — 2026-11-26 (#12780)"
  - "#12247 (2026-11-07) — the ci-is-the-gate token is also honoured at work Phase 2, review's lead gate and the Grok pre-push gate through `battery-owed.sh --token-only` (wrapper `gate-or-skip.sh` for work and review, inline for Grok); see ## Amendment — 2026-11-07 (#12247)"
  - "#12246 (2026-11-06) — exit 42 of battery-owed.sh also means the operator declared CI the gate (session-state.md token); reconciled with ADR-196; see ## Amendment — 2026-11-06 (#12246)"
  - "#9552 (2026-10-05) — decision 20: a registration-only runner diff takes the bounded selection under branch scope (closed grammar, fail closed); the 2026-09-29 option-d rejection is reversed in part; see ## Amendment — 2026-10-05 (#9552)"
  - "ADR-262 (2026-09-30, #9323) — decision 1's \"CI keeps the full battery\" and the merge-gate statements are narrowed for five self-test mutation batteries on a pull_request run; four labels leave ALWAYS_ON; see ## Amendment — 2026-09-30"
  - "#9173 (2026-09-29) — the diff-source scope axis (`--affected-scope=staged`) and the scope-aware `runner-changed` arm; see ## Amendment — 2026-09-29"
  - "#9307 (2026-09-30) — anchored edge matching, the runner-subcommand skip, `--print-selection` / `--paths`, and the evidence-based always-on audit; see ## Amendment — 2026-09-30"
  - "#9400 (2026-10-01) — the affected-ratchets pre-push lane moves the cheap ratchet net earlier than the local gate (push time, merged tree); the required `test` context remains the merge gate; see ## Amendment — 2026-10-01 (#9400)"
  - "#9813 (2026-10-10) — decision 22: the `glob:<literal-head>/<glob-tail>` declared-edge kind for corpus walkers, the five-site malformed-shape doctrine, and the per-suite dispositions; see ## Amendment — 2026-10-10 (#9813)"
  - "#9814 (2026-10-11) — the local weight-drift detector: TEST_TIMING_LOG defaults on affected-shaped local runs and the epilogue emits advisory WEIGHT_DRIFT lines against committed weights; see ## Amendment — 2026-10-11 (#9814)"
  - "#10117 (2026-10-13) — decision 27: the root-anchored `glob:` grammar residual is detected, not extended; the extension triggers only on a live dir-less corpus file (#10198); see ## Amendment — 2026-10-13 (#10117)"
  - "#10198 (2026-10-23) — decision 28: the root-anchored `glob:` grammar lands — a `/`-free head mints a real narrow edge over dir-less diff lines, the bash classifier is shared (`_affected_glob_split`), and the th8 row becomes a per-member coverage census; see ## Amendment — 2026-10-23 (#10198)"
  - "#12013 (2026-11-06) — decision 29: the three replay arms register first so they start with the pool; measured pool phase 2703 s -> 1882 s on one pinned diff, cold gate 2134 s, the 600 s bar is not met; see ## Amendment — 2026-11-06 (#12013)"
---

# ADR-242: `test-all.sh` — the local gate defaults to the affected set plus always-on ratchets (#8322)

## Context

The local `test-all.sh` invocation ran the full battery unconditionally — ~46
minutes serial, measured. Three observations made the cost wrong, not merely
high:

- **The full battery finds nothing that the affected surface misses.** The
  #8270/#8231 review session produced 24 findings, 8 of them P1 — every one
  from affected suites, the always-on ratchets, review agents, or direct
  probes. The full battery produced zero findings.
- **The full battery is the contended resource.** Over roughly three hours the
  #8270 gate was refused twice (`rc=4`, `CAPACITY_CONTENDED
  reason=sibling_runs`) and expired once at its watcher cap, because five
  sibling worktrees were each attempting their own full gate on the same
  host. The affected set still carries the ~130 always-on ratchets (~22.5
  minutes on the measured `feat-one-shot-8231` serial baseline; the 2026-09-30
  amendment re-measured it as 145 entries and 39.3 minutes), so the win
  is roughly half the wall time plus exemption from the contention refusals —
  it is the narrow gate, not an opportunistic second battery.
- **Selection machinery already existed.** `scripts/lib/test-affected-paths.sh`
  did not; but the runner already computed the diff (`_diff_names`,
  `_diff_detect_ok`), already relevance-gated five suites via
  `test-relevance-paths.sh`'s `*_PATHS` arrays, and already had decline
  accounting (ADR-181). What was missing was the inverse: *positive selection*
  of what the diff can move, plus a ratchet floor that never narrows.

The merge gate is unchanged: CI's required `test` context runs the full
battery, sharded, on the PR head (ADR-183 — no local run is the merge gate).
What changes is the local default, which was the same battery paid at every
commit hook.

## Decision

1. **Local `test-all.sh` defaults to `--affected`.** A local non-CI invocation
   with no mode flag runs the suites the diff can move — classified
   `edge:consumed`, `edge:declared`, `edge:derived` through argv self-edges,
   source/import closure, name-stem resolution, and the declared edges in
   `scripts/lib/test-affected-paths.sh` — plus every `ALWAYS_ON_SUITES`
   repo-global ratchet (`*-live` scanners, runner-SUT suites, corpus linters).
   `edge:declared`/`edge:consumed` UNION with derivation rather than shadow
   it: a declared array records only what derivation could not reach at write
   time, so a dependency a suite gains afterwards widens its edge set instead
   of being declined behind a stale declaration.
   CI (`CI` set) and explicit `TEST_GROUP` group runs are unaffected; CI keeps
   the full battery.

2. **`--full` is the only spelling of the local full battery.** It arms the
   legacy force-all semantics (`_diff_touches` always true, the infra-arm
   conjunct) explicitly. `SOLEUR_TEST_FORCE_ALL=1` keeps its narrower
   relevance-only meaning and does NOT arm the infra conjunct — under affected
   mode it degrades the selection to full via the fallback ladder instead.

3. **Selection uncertainty fails toward coverage.** `AFFECTED_FALLBACK
   reason=undecidable-diff` (diff flags disagree), `reason=index-missing`
   (declarations lib absent), `reason=runner-changed` (the diff touches
   `test-all.sh` or the index itself), and `reason=force-all` each degrade the
   run to the full battery with a printed banner — never silently narrow. A
   gutted declarations file (`|ALWAYS_ON|` below the runner's
   `_MIN_ALWAYS_ON_DECLARED` floor — the *live-derived* `*-live` floor lives in
   the orphan linter's census) or an empty effective selection refuses `rc=4`
   (`AFFECTED_UNRESOLVED`) before anything runs.

4. **Affected mode is exempt from BOTH full-gate refusal arms.** ADR-196's
   subagent arm and sibling-contention arm now check the resolved mode: pure
   `--affected` runs proceed (they are the narrow gate the refusal exists to
   steer toward), `--full` runs refuse as before, and a run that DEGRADED to
   full re-checks both arms post-derivation — a degraded run IS a full battery,
   the thing the sibling guard exists to serialize. This is a deliberate
   deviation from the plan's "refusals unchanged" note, recorded so the
   reasoning is not re-derived: without it, every `git commit` on a branch that
   touches the runner or index (this one, permanently) would refuse while any
   sibling held a gate.

5. **Enumerate is never affected-filtered.** `--enumerate` and
   `--enumerate-commands` answer "what is registered" — they emit the full
   stream regardless of mode flags, and the affected classifier's own pre-pass
   is a nested `--enumerate-commands` self-call. This resolves the spec's
   ambiguity ("composes with `--enumerate`") in favour of the enumerate
   contract's consumers, which invoke it repeatedly to count registrations.

6. **`TEST_GROUP=<g>` is an explicit cross-cut, not the selection mechanism.**
   A non-`all` group ask force-selects that group's registrations rather than
   intersecting them away — an explicit ask must produce an executed suite, not
   a counted `not-affected` decline that sets `_infra_ran` on a suite that
   never ran (the Phase 0-reproduced false-coverage seam ADR-181's accounting
   would otherwise admit).

7. **Declines stay counted; the numerator subtracts them.** The ADR-181 decline
   machinery is preserved — `not-affected` is a fourth decline class with a
   distinct counter, included in the denominator and excluded from `passed`.
   The epilogue prints the `--full` recovery lever once, so a run with
   declines names its re-run.

8. **Token-level diff edges are deferred.** Spec FR2 listed diff-content token
   edges; both review panels converged on cutting them — they are a
   narrowing-only win that requires a second diff-content channel, and the
   unclassified→always-run rule already covers the gap at battery-cost, not
   correctness-cost.

## Consequences

- The local gate is minutes-scale by default. The serial battery still runs —
  on CI, and locally under `--full` or any fallback arm.
- **ADR-181's premise is narrowed, not reversed.** Relevance declines still
  exist for the five consumed-edge suites; what changes is that the *default*
  local run positively selects instead of running-everything-and-declining.
- **ADR-183's ship default moves.** `/ship` Phase 4 dispatches
  `battery-owed.sh` first; OWED (or any non-42 verdict) runs `--affected`,
  and `--full` is an explicit operator opt-in that outranks even a SKIPPABLE
  verdict — the operator who typed `--full` asked for the battery itself, not
  a dedup decision. The operator token also applies at work, review and the
  Grok gate (see Amendment 2026-11-07).
- **ADR-196's Decision 6 is stale in one direction.** It asserted the two
  git-hook invokers "invoke the full gate deliberately and both set
  `SOLEUR_ALLOW_FULL_GATE=1`". Post-#8322 both invoke `--affected` with no
  hatch — the exemption is structural, not a grant. The refusal arms still
  exist and still bind to full-shaped invocations; `fanout-suite-scope.test.sh`
  Arm 11 pins the matrix.
- **ADR-133's contention machinery is demoted to the rare full path.** The
  flock, the sibling census, and the preamble still gate full batteries; the
  common local run no longer pays the census's measured-full cost.
- A healthy affected run reports `N-k/N` with a `not-affected` breakdown —
  `N/N` is now the exception, and a reader must not read the smaller numerator
  as incompleteness.
- **Accepted niche: a diff that ONLY deletes a derivable SUT.** Edge
  registration filters on `[[ -e ]]`, so a pure deletion diff never matches an
  edge that no longer exists — a suite whose SUT vanishes in the same commit
  declines. This is bounded (deleting a SUT while keeping its test is rare,
  and always-on ratchets still run) and fixing it would mint dead edges for
  argv tokens that merely look like paths — the `[[ -e ]]` test is the garbage
  filter that keeps the edge set honest. Fail-safe via `unclassified` already
  covers the common case (the deletion removes the suite's only edge).

## Alternatives considered

| Alternative | Why not |
|---|---|
| Keep the full battery as the local default, `--affected` as opt-in | Inverts the measured value: the full battery produced zero of the 24 motivating findings while being refused three times for contention. The expensive default should be the opt-in. |
| Refusal arms still bind affected runs (plan's original FR8) | Would refuse every commit on runner/index-touching branches whenever a sibling holds a gate — the self-edge makes degraded-full the *common* case there, and the refusal would gate commits, not batteries. |
| Refuse affected runs that degrade under contention | That IS the design — degradation re-checks the arms. What changed is the *pure*-affected exemption. |
| Token-level diff edges | Narrowing-only win; needs a second diff-content channel; unclassified→always-run already fails safe. Deferred, not rejected. |
| Let enumerate filter by mode | Breaks every enumerate consumer that counts registrations; the classifier itself depends on the unfiltered stream. |

## Amendment — 2026-09-29

**#9173 — the diff-source scope axis (`--affected-scope=staged`).** The
fallback ladder in Decision 3 is a correct fail-safe pointed at the wrong unit
of work at a pre-commit gate: a hook's diff under test is the *commit*, but
`_diff_names` answered with the *branch*. A branch touching `test-all.sh` or
`test-affected-paths.sh` — which every suite-registration PR does — degraded
each ts-staging commit to the ~4 h full battery inside the hook, past
`TC_RUNTIME_CEILING_S` and behind the test-all advisory lock (measured on
#9136: three refused/killed/queued attempts; the commit landed only via
side-branch cherry-pick and `LEFTHOOK_EXCLUDE`, each of which bypasses *every*
hook including gitleaks).

Decisions added by this amendment:

9. **The affected gate gains a diff-source scope axis** —
   `--affected-scope=branch|staged`, default `branch`. Under `staged`,
   `_diff_names` derives from `git diff --cached` (name-only plus the
   `--name-status -M` rename-source form) and the branch window is dark: the
   `HEAD` diff, the `origin/main...HEAD` range, and all three untracked
   appends are skipped, because untracked content is definitionally not in
   the commit. A failed staged read arms the existing `undecidable-diff`
   fallback — the fail-toward-coverage direction is unchanged. The flag is
   valid only where an affected axis consumes `_diff_names` (`--affected`,
   the local default, or `TEST_GROUP=affected`); combined with `--full`, an
   unknown enum value, or a non-affected `TEST_GROUP` it exits 2. The
   `lefthook` `bun-test` hook invokes `--affected --affected-scope=staged`
   behind `TC_LOCK_TIMEOUT=300` — the ticket queue defaults to the lock
   timeout, so one knob bounds both of tc_acquire's wait stages and on expiry
   it proceeds with the `LOCK_CONTENDED_PROCEEDING` banner rather than
   aborting.
10. **`runner-changed` is scope-aware.** *(Closing sentence superseded in part, and its "unconditional always-on runner-SUT battery" premise corrected,
    by decision 20: a registration-only diff now takes the bounded selection under branch scope too.)* Under `staged` the ladder arm is
    gated off and the staged runner/index path is detected *inside* the
    bounded-selection walk — the paths are in the staged set by construction,
    so their declared self-edges plus the unconditional always-on runner-SUT
    battery (which includes `scripts/test-all-affected`, the classifier's own
    mutation suite) cover what the commit can move — announced as
    `AFFECTED_RUNNER_IN_SCOPE reason=runner-changed`, with `_aff_fallback`
    left empty so the degraded-full refusal re-check does not apply. Emitting
    the note inside the `else` (not a dedicated `elif` arm) is load-bearing:
    a dedicated arm consumed the chain, left `_aff_ready=0`, and the
    chokepoint read that as select-everything — a silent full battery (#9197
    review, caught by two independent seats). Keeping the staged path in the
    walk also preserves the below-floor `ALWAYS_ON_SUITES` refusal, which a
    consumed elif would shadow exactly when a gutted index needs it. Branch
    scope keeps the full-corpus fallback byte-identical. The accepted
    residual: a commit staging a *selector-corrupting* runner edit could
    narrow the selector it runs under — bounded by the runner-SUT battery's
    unconditional membership and by CI's full battery on the PR head, which
    remains the authoritative merge gate.
11. **Scope is flag-selected, never env-selected.** An exported `SOLEUR_*`
    variable would inherit into the runner's nested `--enumerate-commands`
    self-call and any later shell — presence is not ownership (measured in
    `knowledge-base/project/learnings/2026-09-28-an-exported-session-env-var-forked-nested-runner-behavior.md`).
    A flag on the one sanctioned call site carries provenance for free, is
    greppable, and cannot leak. The flag is forwarded into that nested
    enumerate call so the child's decline records evaluate the same diff the
    parent applies.

Alternatives added by this amendment:

| Alternative | Why not |
|---|---|
| `TEST_GROUP=commit-scope` + a `SOLEUR_ALLOW_*`-style provenance env (#9173 option b) | Duplicates the existing narrow selector with new `want_*` plumbing for the same property; an env var's presence is not ownership and it inherits into the nested enumerate self-call. A flag buys the property outright. |
| `runner-changed` → runner suites + staged set under branch scope (option c alone) | Still needs the staged plumbing; keeps branch-diff over-selection on every commit of a runner-touching branch; keeps the use-the-suspect-selector trust hole without the per-commit semantics that bound it. Its bounded-degradation half was adopted *inside* staged scope. |
| `runner-changed` distinguishes selection-logic vs registration-data edits (option d) | A pathname trigger cannot see edit kind without fragile diff-content inspection, and the dangerous narrowing edit is data-shaped — already covered by self-inclusion edges, the always-on census, and unclassified-selects-anyway. **Superseded in part by decision 20 (2026-10-05, #9552):** a CLOSED whole-line grammar over added lines, with zero tolerance for removed lines, is not the fragile inspection this row rejected, and the data-shaped narrowing edit is answered by the label-binding rule. |
| Pass lefthook `{staged_files}` argv to the runner | Space-separated argv fragility; the in-runner index derivation is authoritative and seam-testable. |
| `no_stash` on the hook (sibling symptom in #8045) | Out of scope for this amendment — `git diff --cached` is stash-agnostic, and the false-RED/stash question belongs to #8045. |

## Amendment — 2026-09-30

Context: a session reported the local gate "over-selected 229 mostly unrelated suites" (#9307). Measuring it
found that `--print-affected-set` prints each registration's CLASS and ignores the diff, that the
knowledge-base-only diff really selected the 145-entry always-on floor plus five suites pulled in by one false
edge, and that the always-on floor is 52% of light-group suite time. Four decisions follow; they extend
decisions 1-3 above and do not change the CI contract.

12. **Edge matching is anchored.** `_affected_add_edge` stores every edge it accepts with a `^` marker: a
    directory edge (`^dir/`) matches a diff line that STARTS with `dir/`, a file edge (`^file`) matches a line
    that EQUALS it. `_diff_touches` keeps the legacy substring match for unmarked edges, so the relevance
    arrays that reach it directly are untouched, and edges rooted at `.`/`..` stay unanchored (an anchored `^./`
    could never match, which would turn a select-everything edge into a select-nothing one). Evidence: over 30
    real diffs the new matcher selected 0 suites the old one did not and dropped 84 selections belonging to 7
    suites, every one a demonstrated false positive (a directory token matched inside a longer path); the
    record is `knowledge-base/project/specs/archive/20261013-062704-feat-affected-parallel-test-gate/edge-anchoring-corpus.md`.
    **The direction flips.** A substring over-matched toward RUNNING, the safe side decisions 3 and 8 rely on;
    an anchored edge errs toward NOT running whenever the diff text does not present a path as its own line.
    The diff blob therefore has to: `--name-status -M` rename rows (`R100<TAB>old<TAB>new`) are split on TABs
    so the OLD path matches (rows t8/t9/m7), and a git C-quoted name (`"dir/caf\303\251.md"`) is unwrapped so
    a directory prefix still matches (t10/m8). The corpus above used `--name-only` and could not see renames;
    that gap was found at review, not by it. An edge to a path that no longer exists is dropped when edges are
    minted (as before), so deleting a declared subject is caught by the census linter in the same run, not by
    selection. A path whose name holds a TAB, a newline or a `|` is not supported.
13. **A runner subcommand is not an operand.** The word `test` in `bun test <file>` resolved to the repo-root
    `test/` directory and minted an edge that selected every `bun test` suite for any diff under it. The
    derivation now skips `test` after `bun|npm|pnpm|yarn|go|cargo`. Removing it exposed three suites that had no
    real edge (the bogus one had been masking that, selecting them only when a diff path contained the word
    "test"); they now declare their subject.
14. **Selection is observable.** `--print-selection` runs the same pre-pass a real run applies and prints
    `AFFECTED_SELECTED<TAB>label<TAB>0|1<TAB>class<TAB>edges` per runnable suite plus one `AFFECTED_SUMMARY`
    line, running nothing; every real affected run prints the same summary on stdout, and a degraded run says
    `selected=all ... fallback=<reason>` instead of inventing a selection. `--paths=a,b`, valid only with
    `--print-selection` (and with `--enumerate-commands`, which the pre-pass uses to forward it to its
    enumerate child so the relevance-gated registrations are declined against the SAME named paths), selects
    against named paths instead of the real diff, so it cannot narrow a real run. `of=` counts runnable
    registrations only; a relevance-declined suite is in neither `selected` nor `of`. The row format is
    private to the Soleur runner and unversioned; PR 2's plugin gate must not parse it.
    `--print-affected-set` stays class-only and must not be quoted as a selection.
15. **The always-on floor is audited with evidence, and a ratchet guards the demotions.** *(Superseded in part by decisions 16 to 18: one-run evidence became a committed recorder, 20 of the 23 demotions were re-promoted, and the "one audited run" caveat no longer applies.)* Each always-on suite
    ran serially under an inotify open-event recorder (`strace` is not installed on the operator host) and its
    observed reads, not its name, decided whether it may leave the set. 23 suites moved to declared edges (24
    were audited as demotable; `scripts/domain-model-drift` was put back, see below);
    `_MIN_ALWAYS_ON_DECLARED` rose to 116. A `*-live` suite may carry a declared edge: the census linter
    demands a declaration but does not check the evidence, so the audit document is the only record that
    backs it. `scripts/test-affected-kb-consumers.test.sh` fails when a suite that reads a real
    `knowledge-base/` path is neither always-on nor covered by an edge, and when its committed baseline is
    stale. It covers literal `knowledge-base/` reads only, one hop deep; the `docs/legal/`, `AGENTS*.md` and
    migrations edges of the demoted suites rest on the one audited run alone. It is registered in
    `scripts/test-all.sh` (it was a never-run suite until the census said so) with a declared edge set, and
    costs one `--print-selection` walk (about 11 minutes of CPU today), so it runs on every CI battery and
    locally only when its own inputs change. **The measured limits:** the demoted suites are the fast ones,
    about 0.5 of 39.3 minutes of always-on time (1%); about 80% of the time is nine suites that walk the whole
    tree (about 62% is runner-SUT or census batteries; the rest are whole-corpus scanners) and stay always-on.
    The saving is suite count, not time. A demotion also moves a suite from a free always-on skip to a full
    source-closure derive in the pre-pass: about 2 s for the 23 together, but 82 s for
    `scripts/domain-model-drift` (its comments name `test-all.sh`) against 0.9 s of suite time, so that one
    stayed always-on. The pre-pass itself is about 11 minutes of CPU on every local `--affected` run, 73% of
    it in eight registrations; that, not the always-on count, is the dominant local cost and is tracked on
    #9307. Observed reads are evidence for the run that happened, not a proof for every input (inotify open
    events do not see `stat` calls or probes of missing files), which is why the disqualifiers are
    deliberately broad and CI's full battery stays authoritative.

Alternatives added by this amendment:

| Alternative | Why not |
|---|---|
| Drop the always-on class and trust derivation for every suite | Derivation attaches a self-edge to a corpus scanner, which then declines on the diffs that drift the corpus; the census linter exists to prevent exactly that |
| Anchor by rewriting every declared edge by hand | The edge set is derived; anchoring in the one minting function covers every source and cannot drift |
| Add an env seam to fake the diff for `--print-selection` | An exported `SOLEUR_*` variable could narrow a real run; a print-only flag cannot (decision 11) |
| Demote the nine heavy batteries in this change | Their reads span the tree; the evidence cannot bound them, so the decision is per-suite and follows separately |
| Observe reads with `strace` | Not installed on the operator host; inotify open events cover reads and directory listings, but not `stat`, probes of missing files or git-index access. The disqualifiers target git and clock use, not `stat`, so the compensation for that gap is unmeasured |
| Run the dropped-consumer ratchet over declared arrays only (seconds, not minutes) | Declared arrays are a subset of a demoted suite's effective edges (declared plus derived), so it would flag reads the derived closure already covers; the full walk is the only exact oracle until the closure derive is made cheap |

## Amendment — 2026-10-01

Context: the pre-pass cost recorded under decision 15 (about 11 minutes of CPU on every local `--affected` run) was
attributed to comment tokens and an O(n) edge scan. Profiling the walk found a different mix. Decisions are numbered
in landing order; the follow-on work is decision 17 onward.

16. **The derive is cheaper, bash-version independent, and changes to it are certified by a selection-identity
    bench.** Four changes, each its own commit:
    (a) `shopt -u patsub_replacement` as the second statement of the runner's derive section (after `_AC_CLASS=""`).
    On bash 5.2 and later an unescaped `&` in the replacement of `${v//pat/repl}` expands to the matched text, and
    the derive substitutes captured variable values into tokens, so a value carrying `&` resolved differently on 5.2
    and later than on 3.2. The option is a no-op before 5.2 and `BASH_COMPAT` does not disable it. It applies to the
    rest of the runner process; a review found no later `&`-in-replacement site in the runner or its libraries.
    Repo precedent quotes the replacement instead (`ci-deploy.sh`), which is unverified on old bash and would let a
    future site reintroduce the hazard.
    (b) `_affected_resolve_vars` stops starting new passes once the string has grown more than 4096 bytes over its
    input (counted in the C locale). A self-referential value multiplies the string every pass, and review measured
    that removing the cap takes the walk from about 90 s back to 220-260 s. **This one is not identity-preserving in
    general:** a trip stops resolution, so a later variable on the same line is left as `$VAR`, dies at the `-e`
    filter, and its edge is not minted (the 12-pass cap alone would have resolved it; a review reproduced it with a
    1100-byte value repeated five times before a second variable). Selection is identical on today's corpus, which the
    bench shows, and any later change to this function is gated by the same bench. Failing safe on a trip would change
    selection for the lines that trip today, so it is not done here.
    (c) Edge membership is a newline-bracketed shadow set (`_AC_ESET`) beside the ordered `_AC_EDGES` array, appended
    with `+=`; the closure's visited list is the same kind of set. Every site that assigns the array goes through
    `_affected_reset_edges` or `_affected_resolve_edges`, and a suite row counts the sites so a fourth fails.
    `_affected_resolve_edges` validates its `eval` operand as an identifier.
    `scripts/affected-prepass-bench.sh` is the acceptance contract for any later change to the pre-pass: it compares the
    `AFFECTED_SELECTED` rows of a base revision and a head byte for byte (registrations the change adds, and edges that
    exist only because the change added a file, are declared and counted), and times both sides interleaved. Its
    limits, stated: only registrations classified under the chosen probes are compared; each side derives over its own
    tree; identity is checked on one bash (head-on-5.3 versus base-on-3.2 is argued by the derive suite, not measured);
    and it is operator-run, so CI keeps `scripts/test-affected-derive.test.sh` and the dropped-consumer ratchet's full
    walk as regression coverage and does not prove identity against a merge base.

**Corrected figures for decision 15.** The 8 registrations that held 73% of the pre-pass were the first to scan the
files of a shared closure: `_affected_file_edges` memoises per file, so cost lands on whichever registration touches a
file first (`scripts/orphan-process-reaper` is registration 74 and carries 23.8 s because its closure reaches the runner
and about 465 files). Profile of the walk after (a), (b) and the first shadow set (one `--print-selection --paths=README.md`
run, instrumented copy, 80 s of classify time): 785 distinct files scanned for 45.5 s (57%), 8,076 memo replays for
5.5 s, 1,093 per-token `sed` forks in `_affected_normpath` for about 4.4 s, and the remainder in the closure loops. A
review prototyped three further identity-preserving changes (the memo index, which this change did not take, plus the
two taken here) at 5-7x on one registration's warm derive; the memo index is the open candidate and is measured only
by the bench, not here. Measured on the operator host (16 cores, bash 5.3.15, locale en_US.UTF-8) with the bench, base
and head interleaved, two base and three head runs per probe, median CPU (user+sys): the README probe went from 277 s to 69 s (4.0x) and
a multi-path probe that selects edge suites from 427 s to 98 s (4.4 (3.1 at the minimum, 280 s to 89 s, because the base side was noisy)x), load average 5 to 10 during the
runs, selection identical on both probes (537 and 538 base rows byte for byte, one declared added
registration). The earlier figure of about 11 minutes was taken at load average 30 to 64 and overstated the cost on a
quiet host. The route to a further order of magnitude is to stop following what the runner's text merely names (about
450 edges for 18 suites, measured at 61.9 s CPU by the plan); that narrows selection, so it is not
identity-preserving and is a separate decision (decision 18, with the `REPO_ROOT` idiom fix).

## Amendment — 2026-10-03 (PR-B and PR-C of #9307)

Context: decision 15's evidence was one run of session-scratch scripts, and decision 16 named the further route to a cheaper pre-pass
(stop following what the runner's text merely names) as a separate decision. This amendment records both. Numbers follow landing order.
The measured figures live in `knowledge-base/project/specs/archive/20261013-062704-feat-affected-parallel-test-gate/always-on-audit.md` (Rounds 2 and 3); they are not restated here.

17. **The always-on evidence is a committed recorder with one verdict function, and a recording that is not complete is never evidence for a
    demotion.** `scripts/audit-suite-reads.sh` (with `scripts/lib/inotify-open-recorder.py`) re-issues decision 15's audit as "Round 2" and
    **supersedes its "one audited run" caveat.** A recording that overflowed the inotify queue, failed to watch a directory, exited non-zero
    or disagrees with its repeat, or skipped an arm of the suite (a `SKIP` line: its reads are unobserved), or moved or deleted a watched directory,
    or left a dirty checkout, is `unreliable` (retry; the classification is never changed on it); a probe the open-event stream cannot see
    (`[[ -e ]]`, `stat`, `ls`, `find`) whose operand the static scan cannot resolve **disqualifies**, and the audit doc states that the scan has
    low resolving power. The event source is a raw-inotify reader because `inotifywait` was measured to deliver exactly 16,384 events for 17,500
    opens and print no overflow record when the reader lags, so it cannot back that rule. Applied to the 23 existing demotions: 3 stay demoted and 20 return
    to `ALWAYS_ON_SUITES`: 18 on the first recording, and 2 more after review found that the two rows first recorded `unreliable` were an artifact of
    the recorder's own contamination probe (tracked-but-gitignored files made window 1 of every run look dirty; fixed) and re-recorded them `uncovered`.
    The rule is the plan's: an `unreliable` suite that is already demoted goes BACK, because the default is keep (the first write-up of this decision left
    them demoted, which is the unsafe direction). The isolation is "no IP network and a scrubbed environment", not a filesystem sandbox; only revisions
    that are ancestors of HEAD or `origin/main` are audited. Three smaller changes belong to the same decision: a runner subcommand
    (`deno test`, `make test`, `npm|bun|pnpm|yarn run test`) is not an operand in the argv walk or the `-c` payload walk (extends decision 13); the
    dropped-consumer ratchet gains a form table with one new form (a directory operand with no code file), classifies every non-literal baseline
    row, decides existence by git-tracked paths, and treats the declarations libs as data; and a declared edge to a deleted subject still being
    dropped (decision 12's clause) was **not** reversed: that change was cut for cost and is tracked in #9441.
18. **The runner and its index are closure leaves for text mentions, and the selection delta is certified by the bench's declared-delta mode plus
    the recorder, not by identity.** `CLOSURE_LEAF_FILES` (exactly the two files the `runner-changed` fallback greps for, pinned equal by a derive
    row) keep their real load edges (`source` and `.` lines, variables and `$(dirname "${BASH_SOURCE[0]}")` resolved) and lose the invocation words and
    `$VAR/path` tokens; the file itself stays an edge of every closure reaching it. This **amends decision 16's wording that the bench is the identity
    contract**: it stays so for every non-narrowing change, and this narrowing is the declared exception (`--leaf-files`: the head may only lose edges,
    no real source edge of a leaf may be lost, every row that reaches a leaf with outbound edges must lose exactly what the walker expects, a row that
    reaches none must lose nothing, a walker with no suite commands refuses, and two ceilings, `--max-unexplained` and `--max-kept`, both default 0).
    The oracle's walker is a second implementation of the derive's text rules and reproduces every edge-classified row of the stream (408 of 408 at the
    README probe), which is what lets the ceilings be 0; the first walker was not a model of the derive and needed a ceiling of 240, which the first
    write-up understated as 200 and described as "over-approximating". It still cannot see a read the derive never modelled, so the recorder's check
    mode on the suites that reached the runner is the behavioural cover, and it found runtime reads the incidental edges had covered, now declared per
    label. The `runner-changed` fallback is NOT part of that cover: it fires only on a diff to the two leaf files themselves (and not under
    `--affected-scope=staged`), never on a file the leaf stopped following. The recorder is operator-run, so a read added to a suite later is not
    re-validated automatically; CI's full battery is the cover for that. Where the recorder gave no evidence the suite is hedged to always-on when
    that costs under about 7 s (six suites after the re-check), and where hedging would cost 77 s to 134 s (`test-affected-kb-consumers`,
    `orphan-process-reaper-mutations`, `audit-suite-reads`) the suite stays on its derived or declared edges with the evidence gap stated in the audit. The first version of this rule dropped the runner's
    variable-sourced libs; the retained-edge floor, which had been vacuous when the list was empty, is what caught it. The `REPO_ROOT` idiom
    fix (D1) is a **widening** recorded here with its census and selection delta: `cd "<dir>[/..]" && pwd` resolves to its cd target when the target
    is fully resolved, and a token D1 leaves without an edge is re-run as before so it can only widen. Non-leaf files also resolve
    `$(dirname ...)/` on the whole line (the slash form only: the bare form mints a coarse directory edge on 241 rows), which restores the real
    source edges of the 11 hooks that lost them. Phase C: none of the six heavy always-on batteries narrows (no clean recording); `domain-model-drift` stays always-on on the
    recorder rule now that its 82 s derive cost is 0.2 s.

Alternatives added by this amendment:

| Alternative | Why not |
|---|---|
| Keep `inotifywait` as the event source | It drops queue overflow silently (measured), which defeats "never demotable from an incomplete recording" |
| Resolve `$VAR` probe operands in the recorder to keep more suites demoted | An unprovable operand is unproven; resolving it is the next increment of the scan, and always-on is the safe side meanwhile |
| Make the bench an exact-equality oracle for the leaf rule | An independent text walker cannot reproduce every dropped edge; equality would force the walker to become the derive |
| Treat the runner as a leaf by skipping passes 2 and 3 wholesale | Loses `source "$VAR"` loads (measured: five libs), which had reached suites only by being mentioned |
| Declare `.` as an edge for the five suites that open the checkout root | A directory open of the root is a read of no particular file; no pre-change cover held it either |

## References

- Issue: #8322; motivating review session: #8270/#8231; duplicate-full-run
  dedup: #8247 (`battery-owed.sh`); prior affected-test win: #8045.
- Plan: `knowledge-base/project/plans/archive/20260920-163321-feat-test-all-affected-gate-default-plan.md`
- Index: `scripts/lib/test-affected-paths.sh`; classifier + mode matrix:
  `scripts/test-all.sh`; mutation suite: `scripts/test-all-affected.test.sh`.

## Amendment — 2026-09-30 (#9323, ADR-262)

Narrowed, not reversed. Decision 1's "CI keeps the full battery", Context's "the merge gate is unchanged:
CI's required `test` context runs the full battery", the Consequences line "the serial battery still runs —
on CI" and the accepted-residual bound "CI's full battery on the PR head, which remains the authoritative
merge gate" are each **true except for five self-test mutation batteries on a `pull_request` event**, which
decline when the PR's diff touches none of their declared subject paths (ADR-262). The required `test`
context still reports on every PR and no job `if:` changed; on `push`, `merge_group`, `workflow_dispatch` and
the 6-hourly `main-health-monitor` the full battery runs, so an escape is caught on the push run or the
monitor, not on the PR.

**ALWAYS_ON rationale for four labels.** `scripts/test-all-affected`, `scripts/battery-tag-authorship-mutations`
and the two `--rows` halves of `scripts/lint-orphan-test-suites-mutations` were classified `ALWAYS_ON` as
"runner-SUT" suites whose verdict is a property of the whole registration set. That reasoning does not hold
for them: each is a mutation battery that scores a **sandbox copy of named files**, so its edge set is the
declared array (`LINT_ORPHAN_BATTERY_PATHS`, `TAG_AUTHORSHIP_BATTERY_PATHS`,
`TEST_ALL_AFFECTED_BATTERY_PATHS`), now read as `AFFECTED_CONSUMED_EDGES`. Their subjects
(`scripts/lint-orphan-test-suites`, `scripts/battery-tag-authorship`) stay `ALWAYS_ON`. The new guard suite
`scripts/test-all-pr-battery-gate` is `ALWAYS_ON`: its subject is the runner itself.

## Amendment — 2026-10-01 (#9400)

Added, not narrowed: a **third local gate tier** now exists below this ADR's `test-all.sh --affected`
dispatch. `scripts/pre-push-ratchet-lane.sh` runs at `pre-push` time (lefthook `ratchet-lane` command and
stage 1 of `scripts/hooks/pre-push`) and is scoped to the curated ratchet/lint members a push diff can trip:
the highwater family (`lint-trap-tempfile-ownership`, `lint-supabase-deprecated-endpoints`,
`lint-diagnosis-claims`, `alarm-issue-filing-guard`, `lint-workflow-step-env-refs`), the standalone
`plugin-root-anchor-debt` probe, the three fixture-scan suites, the merge-base byte/body lints
(`lint-skill-body-budget`, `lint-rule-bodies`), plus `test-affected-kb-consumers` under a conditional
trigger and a capped branch-touched suite tier run in the deps-free, disk-backed-TMPDIR scratch.

The load-bearing difference from every other local gate: the lane **evaluates the merged tree**, not the
branch tree. It fetches `origin/main`, materializes the branch in an ephemeral detached scratch worktree,
merges `origin/main` there, and runs every member with cwd inside that scratch — the shape that makes the
five #9339 CI-only failure classes visible locally without mutating the operator's branch or working tree
(a fetch failure degrades to `merge=skipped:fetch-failed` and members still run on the unmerged tree; a
merge conflict exits 2 with `verdict=MERGE_CONFLICT`; the receipt never reads `all green`/`tests verified`).

**ADR-183 reaffirmed.** This lane is not the merge gate and is never described as one. The required `test`
context on the PR head remains the only merge gate; the lane is the cheap local net in front of it, and its
receipt is a `RATCHET_LANE verdict=` line, not a battery verdict.

**The kb-consumers trigger covers declared inputs only (#13443).** The lane matches the declared
`AFFECTED_SCRIPTS_TEST_AFFECTED_KB_CONSUMERS_PATHS` entries the way the runner reads them
(`_affected_add_declared_edge` then `_diff_edge_hit`; parity pinned by a differential row in
`scripts/pre-push-ratchet-lane.test.sh` that calls both, extracted from `scripts/test-all.sh`). It skips
`knowledge-base/` by name: that entry moved in 102 of 109 `main` commits (UTC days 2026-11-26..12-02, at `9c4d5188f6`), so
matching it would run the 4–11 min member on nearly every push. It does not follow the runner's traced
source closure, its runner-changed fallback, or its no-merge-base fallback. CI runs the member on every run,
so each of these gaps narrows only the local net, never the merge gate.

## Amendment — 2026-10-04 (section 2 of #9307)

19. **The recorder runs suites as the invoking user, and a suite whose recorded read set no short declaration can bound is hedged, not declared.** The
    recorder probes `unshare -cn` (the caller's own uid), falls back to `unshare -rn` (namespace-root, stamped `idmap=root`), then bwrap, and carries
    `unshare` on its scratch PATH. The mapping is stamped in the header and written to the meta file; a `--mode demote` row is decided only for `idmap=current`:
    `idmap=root` (also a run started by uid 0) comes out `unreliable reason=idmap-root` and a meta with no IDMAP line (a pre-cell recording)
    `reason=idmap-unknown`, because a namespace-root run can skip arms that refuse a privileged caller without saying so. **This supersedes,
    for `scripts/test-affected-kb-consumers`, `scripts/orphan-process-reaper-mutations` and `scripts/audit-suite-reads` only, decision 18's sentence that
    keeps them on their derived or declared edges with the evidence gap stated, and decision 18's threshold of about 7 s under which a suite with no
    evidence is hedged.** The two suites with an instrument-side gap now have evidence; the third (`scripts/test-affected-kb-consumers`) is hedged into
    `ALWAYS_ON_SUITES` because no short declaration bounds its read set (the registration corpus, plus a `git ls-files` walk inotify cannot see). The
    criterion is "no short declaration bounds the set": a recorded read set spanning more than 20 directories, or any whole-tree `git ls-files` walk
    (measured 2026-10-04: 24 directories for the hedged suite, at most 4 for every other row of that table). Directory-listing residue may stay
    undeclared only where a cited assertion cannot depend on it (`scripts/audit-suite-reads` asserts only that the real runner enumerates at least
    400 registrations). **Both-state, deliberately:** that label is
    also kept in its declared array, solely because `scripts/pre-push-ratchet-lane.test.sh` arm 21 pins the lane's `KB_CONSUMERS_INPUTS` to it; the
    array is dead to selection (always-on wins). Removing the always-on entry trips row f2; deleting the array trips arm 21. **Demotions recorded
    before 2026-10-04 stand, as a deliberate exception to decision 17's keep-default** (they were recorded under `idmap=root`, where a skipped arm prints
    SKIP and rates its row unreliable; a silent skip is the residual risk). The re-record that would close the exception is section 3 of the #9307
    follow-up list (a scheduled recorder check); it does not exist yet and no separate issue tracks it, so the trigger is the next edit to any demoted
    suite's edge array: re-record that suite then, or put it back in `ALWAYS_ON_SUITES`. **Revisit** the hedge when always-on suite time passes 1,500 s or when the suite
    becomes incremental, so "keep" does not become permanent by default; row f1 holds the census slack at 5 and this change leaves it at 0, so the next
    always-on addition raises the floor (in `scripts/test-all.sh` and in f1's pin), which is the review point. The measurements, costs and final table live in the audit doc's 2026-10-04 addendum
    (`knowledge-base/project/specs/archive/20261013-062704-feat-affected-parallel-test-gate/always-on-audit.md`), not here.

## Amendment — 2026-10-05 (#9552)

20. **A registration-only runner diff takes the bounded selection under branch scope; every other runner edit keeps `runner-changed`.** Registering a
    new suite is itself an edit to `scripts/test-all.sh`, so every suite-adding PR paid the whole battery (a recent one was stopped after 2 h 13 m of
    contended run), and the run read as a hang. `_aff_classify_runner_diff` judges the diff `git merge-base origin/main HEAD` to the working tree for
    both runner-critical files against a closed grammar, and the pre-pass takes the bounded walk (`AFFECTED_RUNNER_IN_SCOPE reason=registration-only`,
    `AFFECTED_SUMMARY ... fallback=none`) only when EVERY changed line fits: **G0** headers only (a mode, rename, delete, binary or no-newline marker is
    semantic); **G1** zero removed lines (an edited line is a removal plus an addition); **G2** every line added to the runner is a blank line, a `#`
    comment, or one single-line `  run_suite "<label>" <argv0> <args>` in a closed charset (argv0 in `bash|python3|bun|node`; a plain repo-relative first <!-- markdownlint-disable-line MD038 -->
    path argument that is not option-shaped, has no leading `/` and no `..` segment; `python3 -m` only `unittest|pytest`; no quote, substitution, redirect,
    `;`, `&` or `|`), and an **anchor rule** binds every added line (the nearest preceding post-image line that is not blank or a comment must itself be a
    complete single-line registration, which keeps added lines out of continuations, heredocs and multi-line strings; every added line must also equal the
    working-tree line it claims to be); **G3** the only admitted additions to `scripts/lib/test-affected-paths.sh` are one contiguous
    `AFFECTED_<MAP(label)>_PATHS=( ... )` block per added suite (opener directly below another array's closing `)` or entry, entries in a closed charset,
    closer a lone `)`, all in one hunk) and entries of `ALWAYS_ON_SUITES`, each bound (**G5**) to a label ADDED in the same diff, with the array defined exactly once and not named by any
    `AFFECTED_CONSUMED_EDGES` pair, because the label-to-array map is not injective; **G4** `bash -n` passes on both post-images. The pre-pass then requires every
    added label to occur exactly once in the live `--enumerate-commands` stream, every anchor label at least once, no added label to inherit an
    already-declared array, and no OTHER live label to map to a declared array name, because loops and globs produce about half of the live registrations
    and their labels never appear as literals; any other count degrades to the full fallback through the same print block (never a new ladder arm, which
    repeated the #9197 defect). That check runs after the 70-80 s walk and against the `all`-group stream, an accepted cost of deciding on the live stream.
    Anything the classifier cannot decide (no merge-base, a git error, an empty diff text, a diff that registers nothing) is `undecidable` and behaves as
    semantic; under `--paths` the classifier is not computed at all. It is also not computed under `--affected-scope=staged`, which stays byte-identical.
    The verdict covers only the two trigger files: a registration that rides along with an edit to a third runner-sourced file
    (`scripts/lib/test-relevance-paths.sh`, `scripts/lib/test-contention.sh`, ...) gets that file's ordinary edge-based selection, exactly as editing it
    alone does today.
    The full-fallback banner states the cause, the manifest-weight cost (`about N min`, or "duration unknown"), the first offending `<file>:<line>
    [rule-code]` and a fixed sentence per code; it never prints diff text, because agents read this output (the only free-form token is an added label, restricted to
    the registration charset, with spaces shown as `_` and cut at 64 characters).
    **This SUPERSEDES decision 10's closing sentence** ("Branch scope keeps the full-corpus fallback byte-identical") for registration-only diffs, and
    **CORRECTS a stale premise in decision 10**: it cites an "unconditional always-on runner-SUT battery (which includes `scripts/test-all-affected`)", but
    ADR-262 withdrew that suite from `ALWAYS_ON_SUITES`; it still runs on every runner-touching diff because the runner is in its declared edge set and the
    diff names it, and the residual argument rests on that edge. **Why this reverses the 2026-09-29 option-d rejection in part:** that row feared "fragile
    diff-content inspection" and said the dangerous narrowing edit is data-shaped. A closed allowlist of whole-line shapes models none of bash's syntax and
    every miss falls toward the full battery, so it is not fragile in the way that matters; and the only data edit that can narrow (a new
    `AFFECTED_*_PATHS` array on an existing unclassified label turns "always runs" into "runs only when its edge is touched") is refused because every
    declaration must bind to a label the same diff registers. **Measured** (2026-10-05, over 226 non-merge commits touching either runner file since 2026-06-01; 230 on 2026-10-06): 152 (67%) fit the
    grammar including the anchor rule and 139 of those add a registration; the full battery is 91.4 min at manifest weights against 58.6 min for a bounded selection (a 36% saving, not minutes: 13.6 min of the
    43 edge suites are heavy batteries that are not runner-SUT, and narrowing those is a separate, deferred concept). **Accepted residual**, the same class
    as decision 10's with a larger window (the whole branch, not one commit's index): the classifier lives in the file it judges, so a PR that edits it is
    semantic by G1/G2 and goes full. The real residual is a latent gap in the already-merged grammar that wrongly admits a FUTURE diff (for example, the
    anchor check is by label, so it relies on every two-space `run_suite "` literal in the runner being a live call site). It is defended by the closed,
    default-deny grammar, the live-stream checks and `bash -n`, by the rows in `scripts/test-all-affected.test.sh` (selected by every runner-touching run), and
    by CI's full sharded battery on the PR head, which stays the merge gate. The `PR_GATE_MACHINERY_PATHS` arming of ADR-262 is unchanged: the name list a registration-only run reads still contains both paths.

    Alternatives considered: (b) registrations in a data file (about 560 registrations interleaved with relevance-gated blocks and ordinal-indexed shard
    selection; the data file would become a third runner-critical path needing its own grammar, which is mechanism (a) relocated); (c) banner only (does not
    deliver the narrowing; its banner half is kept for the fail-closed arm); a selection-equivalence oracle (sees selection metadata only, costs two walks);
    a classifier in a third file (an edit to it would not match the two-file trigger); admitting deletions or edits (a removed `run_suite` is a narrowing
    edit by definition); `SUITE_GLOBS` auto-discovery of root `scripts/*.test.sh` (162 explicit registrations make it a mass conversion, and "registration
    is a reviewed act" is a property worth keeping). Index declarations (G3/G5) ship in their own commit and are separable: dropping them changes no
    runner-only line. They serve about 3.5% of the measured demand (5 of the commits that fit the grammar touched the index at all: 4 array blocks, 1 entry) and
    were kept because the operator named "a new AFFECTED_*_PATHS array" as registration-only.

## Amendment — 2026-10-09 (#9812)

21. **The derive's per-registration classification is a cacheable pure function; verdicts are not.** The
    `_aff_stream` walk paid one fresh `_affected_classify` per registration on every local run (~150 s CPU
    measured on a contended host — the dominant cost of the local fast tier, #9763 arc). A classify is a pure
    function of (label, argv, the derive code, the environment channels that reach it, and the file contents +
    existence probes it consults), so `scripts/lib/test-affected-derive-cache.sh` caches its OUTPUT — class,
    ordered edge set, suite file — as one record per registration under
    `.soleur/cache/affected-derive/v<schema>/`, keyed on schema + derive-code hash (the EXTRACTED derive span,
    not the whole runner — an unrelated `test-all.sh` edit no longer flushes every record; both anchor legs
    must extract non-empty or the whole file hashes, a flush never a stale serve) + environment fingerprint
    (BASH_VERSION, the locale set, glob/case shell options, IFS — a record minted under one semantics cannot
    replay under another) + label + length-prefixed argv, and validates a hit by re-hashing every recorded read
    (`git hash-object --no-filters --stdin-paths`, one batched fork per record) and re-running every recorded
    `-e`/`-f`/`-d` probe. Any drift, a malformed or corrupted record (an `end` trailer plus a `sum` cksum over
    the body — a cut file can never serve a partial edge set and an in-body bit-flip cannot ride structure
    checks alone), a schema or worktree or cwd mismatch, an unwritable cache dir, or a missing git re-derives
    that record only — the cache is advisory and can never narrow a selection.
    `SOLEUR_AFFECTED_DERIVE_CACHE=0` is the kill switch. The runner instruments the derive span
    (`_affected_probe`, `_affected_rec_read`, inside the extraction anchors so the derive suite carries them)
    rather than duplicating the algorithm, so the recorded input set is the real one; the `[[ -d "$PWD" ]]`
    `_wt_missing_die` liveness probe is named-exempt, and the `-c` payload word-split is `set -f` so glob
    tokens can never pathname-expand into an unrecordable directory listing. The `_FE_FILES` memo carries a
    parallel `_FE_PROBESETS` slice so a memo consumer's record inherits the extractor's probes — without it a
    created-at-recorded-miss path inside a shared helper invalidated only the extractor (review P1). What is
    cached is selection METADATA only — `_diff_touches` still runs fresh per record and suite verdicts are
    never memoised (the twice-rejected suite-result shape, #7454 / #9804 Proposal 2). The walk emits
    `AFFECTED_DERIVE_CACHE state=/hits=/misses=/derived=` on stderr (stdout is the bench's machine-compared
    surface) so a dead cache is visible rather than silent. Identity gate: `affected-prepass-bench
    --added-edges` exits 0 with byte-identical `AFFECTED_SELECTED` cold AND warm (the bench's own second probe
    serves the warm arm); measured warm derive ~11–20 s CPU vs ~88–126 s base (6.3–7.8x) on probe 2, ~9 s wall
    vs ~2 min locally, cold arm ~27–71 s slower once per record per tree-state under contention. Per-record
    files (not one JSON) keep a single corrupt record's blast radius at one registration; `.soleur/`
    (gitignored, per-worktree) over XDG because a record is meaningless outside its worktree and the
    `worktree`+`cwd` fields refuse a moved checkout or a subdirectory invocation. The input-site census row in
    `scripts/test-affected-derive-cache.test.sh` fails on any future probe, file read, or out-of-span
    derive-family helper added to the derive span without recording — the standing guard against a silent
    invalidation weakening. Residual accepted and documented: a file edited mid-walk can mint a torn record
    (edges of content v1 keyed to hash v2, sticky until the next change) — hashing at read time would cost the
    per-file forks the design exists to avoid.

## Amendment — 2026-10-10 (#9813)

22. **The declared-edge grammar has a third kind, `glob:<literal-head>/<glob-tail>`, for corpus
    walkers whose read set is narrower than a directory.** Six `*.sh` corpus walkers declared
    `knowledge-base/` — honest at prefix granularity (generated operator scripts ship under
    `knowledge-base/project/specs/`) but over-broad in practice: a `.md`-only kb diff could never
    move their verdict yet selected all six for ~264 committed seconds (the issue's ~331 s figure
    counted `test-affected-kb-consumers` too, which still selects on any kb path by design; the
    five extension-bounded walkers that took the glob account for ~248 s of it). A
    `glob:` entry mints `^glob:<pattern>`; a diff line under the literal head matching the tail
    under bash `[[ == ]]` semantics (`*` crosses `/`, so `knowledge-base/**.sh` covers both `x.sh`
    and `a/b/c.sh`) selects the suite. The degrade ladder always fails toward coverage: a missing
    head dir mints `^<head>/` (the dir-prefix edge the entry replaced), a malformed entry mints
    `^glob:<entry verbatim>` — an always-match shape, since a bare `^` would evaluate `*\n\n*` and
    narrow — and a `glob:` with no metachar recurses as a literal path entry. `glob:` is
    declaration-array-only by intent: the token extractors never emit it on purpose (a
    `glob:`-spelled literal in scanned content still hits the same mint arm — widen-only), and the
    relevance arrays stay verbatim substring edges. The malformed-shape doctrine — a closed
    charset (`[-A-Za-z0-9_./]` plus `*` in the tail) and a repo-relative head (a `..`/`/`/`//`
    head can pass a `-d` probe while matching no diff line ever — review B1) — is pinned
    identical at five sites: the mint arm in `_affected_add_edge`, the in-flight revalidation in
    `_diff_edge_hit`, the census arm in `scripts/lint-orphan-test-suites.sh` (a static RED, since
    a bad entry widens every diff's selection), the `covers()` oracle in
    `scripts/test-affected-kb-consumers.test.sh`, and the `GLOBENT` shape in the
    registration-only classifier, which admits the shape as registration-only; every other added
    line stays semantic. The real `.md` read under kb the consumer ratchet surfaced —
    the provision-script `DPA_FILE` closure for `operator-ack-guard` — is a literal file edge:
    the issue's `.md`-only-decline contract holds for the corpus scan, not for reads a suite
    actually has. `lint-trap-tempfile-ownership` carries the wider seven-entry set its
    `ALL_EXT` corpus (.sh .bash .py .ts .mjs .js + bunfig.toml) reads, so an extension the
    issue's `*.sh` framing never named is not silently under-covered. Two suites keep
    `knowledge-base/` because their corpora are NOT extension-bounded:
    `scripts/test-affected-kb-consumers` (any kb file can be a consumer) and
    `plugins/soleur/test/operator-agent-runnable` — its Guard-1 discovery is `git grep
    --untracked` for the generated-script marker on ANY extension, a content-keyed read the
    review surfaced (a kb `.md` quoting the marker is in its corpus; `**.sh` would
    under-cover, ~16 committed seconds is the price of honesty).

Alternatives added by this amendment:

| Alternative | Why not |
|---|---|
| Per-suffix literal edges (one `^`-anchored file edge per corpus member) | A new `.sh` file under kb would silently under-cover until the arrays were re-edited — the exact drift class the glob tail exists to absorb. |
| Keep `knowledge-base/` and accept the over-selection | The measured cost is ~331 committed seconds per kb-markdown diff — the entire motivation for the ticket. |
| A regex edge kind instead of the bash-pattern glob | Bash `[[ == ]]` patterns are already the runner's grammar (`*.test.sh` glob registration, anchored edge matching); a second matcher family adds a semantics to keep consistent at the mint/hit/census sites for zero measured need. |
| Malformed `glob:` mints a bare `^` | A bare `^` evaluates `*\n\n*` against the normalized blob — it matches only diffs containing an EMPTY line, which narrows instead of widening. `^glob:<verbatim>` is the always-match shape the hit arm recognizes by rule. |

## Amendment — 2026-10-11 (#9814)

A local run reports local-vs-committed weight drift as an advisory line, never
a gate. `scripts/test-all.sh` defaults `TEST_TIMING_LOG` to
`$_durable_log_dir/suite-timings.tsv` on local affected-shaped runs
(`CI` unset, `TEST_TIMING_LOG` unset, `TEST_GROUP=affected` or
`_AFFECTED==1` on the all-group default — the two selectors stay disjoint by
design, and enumerate/print paths decline before paying a `mkdir`), guarded
by a `mkdir -p` + `[[ -w && -O ]]` probe — `-w` degrades an unwritable target
to "no timing log" instead of a `>>`-under-`set -e` mid-run abort, and `-O`
declines a co-tenant-owned pre-created leaf (the `basename-$$-EPOCHSECONDS`
name is predictable), followed by `: >` truncation so a bash-3.2 PID-reused
dir never serves stale rows, and an armed `[note]` naming the log path.
The assignment is IN-SHELL, never `export`: every consumer (`run_suite`'s
`>>`, `_emit_bytes_probe`, the epilogue emit) reads it in the runner's own
process, and an exported var would leak this run's log path into every
nested copy of the runner that runner-SUT suites spawn — phantom
`committed=unmeasured` lines on exactly the runner-touching diffs this
feature is for. (Corollary: every runner-SUT sandbox inherits the arm —
sibling fixtures opt out with `TEST_TIMING_LOG=/dev/null`.) The epilogue then calls
`weight_drift_report` (`scripts/lib/test-weight-drift.sh`, one `LC_ALL=C awk`
pass, bash-3.2-safe, always returns 0) over `"$_scriptdir"/suite-durations*.tsv`
— the glob, not two literals, so a future manifest joins the comparison
instead of mis-reporting `unmeasured`. The emit sits in the post-marker NOTE
region: `=== N/N suites passed ===` stays the last `===`-shaped line and a
monitor exiting on the marker never sees the lines, which is accepted — they
live in run output and the durable TSV. The predicate is strict
`local > 2*committed AND local > 10000` (`WEIGHT_DRIFT_FLOOR_MS`, value-pinned
beside `LOCAL_FAST_CAP_MS`'s convention); ran rows with no committed row emit
`committed=unmeasured` (absence is visible, never silent), `floor`-class
anchors add `basis=floor`, and a log whose ran rows all show `elapsed_ms=0`
emits `WEIGHT_DRIFT_UNAVAILABLE` once — the bash-3.2 vacuity is named, not
read as clean. Lines dual-emit to stdout and stderr: a line that only reaches
stderr is invisible to the invoking agent's stdout capture. The new suite
registers as `ALWAYS_ON_SUITES` + an `AFFECTED_*_PATHS` block whose manifest
edge is `glob:scripts/*.tsv` — not `suite-durations*`: the #9813 grammar
requires a /-terminated literal head, so a file-prefix glob cannot be declared
and covering the manifest class is the honest widening — and its committed
weight row is
written only by `regenerate-shard-manifest.py --incremental --write`
(ADR-240: generated, never hand-edited).

Alternatives added by this amendment:

| Alternative | Why not |
|---|---|
| Gate on drift (fail the run) | A contended host inflates every ratio (7.6x and 6.0x measured on the 2026-10-09 spot-check); a gate would flake every local run on a loaded machine. The issue's own posture is warn-only. |
| Opt-in only (no default; require TEST_TIMING_LOG set) | An opt-in instrument is invisible by default — the exact shape that let the 185s-vs-8.5s suite slip through #9763 unnoticed. |
| Local-median baseline file | Needs a local timing corpus that does not exist; committed rows are the only baseline, and they are what the fast-tier ratchet is charged against, so drift-from-committed is the meaningful signal. |
| Compare against `_suite_budget_ms` declared budgets | That predicate compares per-suite DECLARED budgets, not committed CI weights; a suite with no declared budget is invisible — the same unaccountability class this amendment closes. |

## Amendment — 2026-10-11 (#9815)

Context: decision 3's affected-selection doctrine ("the diff that makes a suite relevant is the diff that
selects it") stopped at suite granularity — the two webplat vitest legs always ran their whole projects on any
app diff (~82 s `unit`, ~80 s `repo-wide+component`, measured in #9763). This amendment extends the doctrine one
level down, to intra-suite narrowing, and records the mechanism and its bounds.

23. **Intra-suite narrowing follows the same eligibility doctrine as suite-level selection: narrow only inside
    a positively-armed affected-shaped local run, and every decline lands on the full shape.** When the local
    gate is armed (`TEST_GROUP=affected`, or the default `_AFFECTED` path with no `_aff_fallback` degradation),
    `CI` unset, `SOLEUR_TEST_FORCE_ALL != 1`, and the diff decidable (`_diff_detect_ok`/`_diff_head_ok`), the
    runner computes the diff's app-relative changed files and hands them to the suite command as
    `WEBPLAT_RELATED` — an `env` prefix on the registration, never exported, so a nested runner child cannot
    inherit a parent's list. The `repo-wide` project can never be narrowed (its subject is the repository) and
    runs full inside every shape; `unit` and `component` narrow-or-fall-back. Zero resolves are a coverage
    verdict, never a green: the wrapper greps vitest's own `No test files found` phrase — a version-pinned
    string, so a vitest bump that rewords it reds the suite's real-binary arm on the bump diff — and re-runs
    the full project. A nonzero `related` rc propagates WITHOUT a fallback re-run (a red is a verdict, not a
    coverage gap). CI legs are untouched by construction: the `CI` conjunct leaves `WEBPLAT_RELATED` empty and
    the empty path IS today's exact `npm run test:ci` invocation, shard forward included.

24. **The run-semantics set (`WEBPLAT_RELATED_META`) is a measured enumeration, not a heuristic.** Fourteen
    entries derived from the actual tree: every file that changes *what the run means* — both vitest configs,
    the project-membership file, the containment guard (the doctrine anchor), every `setupFiles:`/`globalSetup:`
    entry the config names (verified invisible to `related`'s import graph — a setup diff would otherwise
    narrow out the very tests that exercise it), the package manifest pair, `tsconfig.json`, `.npmrc`,
    `.nvmrc`, the wrapper itself (the narrowing mechanism never narrows its own diff), and the predicate lib.
    `test/helpers`, mocks and fixtures are deliberately NOT meta: they are ordinary import-graph members and
    `related` resolves their importers correctly — the issue's "shared helpers" prompt is satisfied by the
    graph, not the list. Every member must exist on disk (the suite's A9d arm pins the derivation).

25. **The degraded-full verdict is the boundary below which no narrowing may hide.** `_aff_fallback` non-empty
    (runner-changed, index-missing, undecidable-diff, force-all degradation) is the runner's own statement
    "this affected run degraded to the full battery" — a run carrying that verdict must not run a narrower
    shape inside itself, so the same flag gates the computation. Enumerate passes compute `""` deterministically
    (the command record is stable across enumerate and execute).

26. **The runner-side vocabulary is `vitest related <files> --run`, not `vitest run --related`** — the issue
    text's spelling does not exist at the pinned vitest (4.1.11): `related` is a distinct subcommand that takes
    the project flag. The wrapper keeps `--run` (the docs-prescribed non-watch form); the measured uncertainty —
    at 4.1.11 a `related` call over positional files exits clean without it — is recorded rather than asserted:
    the pin is static (the flag's presence is asserted, and removing it reds the pin), the behavioural necessity
    is not claimed. Dynamic `import(var)` is invisible to `related`'s static graph (3 sites in
    `cron-ux-audit.ts`; the meta set and the zero-resolution fail-safe bound the residual: a change that
    exercises behaviour ONLY through a dynamic import narrows to zero tests and falls back to full).

Alternatives added by this amendment:

| Alternative | Why not |
|---|---|
| Narrow at the registration edge instead of inside the suite | The registration's `if _diff_touches` gate already answers "app diff or not"; the narrowing question is WHICH test files inside an app diff — an argv-level answer the runner can compute but only the vitest import graph can resolve. Putting resolution inside the suite keeps the runner's job to eligibility + the file list. |
| `vitest run --related` (issue text's spelling) | Does not exist at vitest 4.1.11 — `CACError: Unknown option`. `vitest related <files> --run` is the real form. |
| Export `WEBPLAT_RELATED` | The #9814 learning's env-scrub class: an exported var leaks into every suite child (a nested runner would inherit the parent's list). `env` per registration is the bounded channel. |
| Meta-hit = subset of diff under the app | Two meta entries live outside the app (`scripts/lib/test-affected-paths.sh`'s sibling, `test-relevance-paths.sh`) — membership is checked against the whole diff, not only app paths. |
| Decline the whole feature because `related` misses dynamic imports | The residual is bounded: zero-resolution falls back to full, the meta set covers run-semantics files, and a dynamic-import-only change is already the class of diff a reviewer flags. Accepting a bounded coverage gap buys the measured ~40-60 s per app diff. |

## Amendment — 2026-10-13 (#10117)

Context: decision 22's `glob:<literal-head>/<glob-tail>` edge kind covered every corpus member
under a directory but stopped at the grammar boundary — a dir-less corpus file at the repository
root (`x.test.sh`, `x.sh`) has no `<dir>/` head to mint, so no declared edge can cover it and its
diff would select no corpus suite: a silent hole. The same fix round's review identified two
further residuals on different surfaces: `--paths` elements were diff-name stand-ins that never
matched a git path line (`./x` silently selected nothing — a misleading diagnostic), and the th6
root-coverage census certified a `glob:<root>/` edge by *suffix shape* rather than *matchability*
(a `sub/*.test.sh` tail ends in `.test.sh` yet reaches only that subtree — it under-covers the
root the corpus scan enumerates).

27. **The root-anchored `glob:` grammar stays unrepresentable; detection, not extension, is the
    durable posture.** *(Superseded in part by decision 28, 2026-10-23: the extension landed on
    the evidence the deferral was waiting for — the grammar now has a root-anchored form and the
    th8 row's question is coverage, not existence. The detect-first posture and the companion
    hardening stand as decided.)* A dir-less corpus file is detected loudly — the th8 row in
    `scripts/test-all-affected.test.sh` re-derives the single-component complement of
    `git ls-files` (`.test.sh` and `.sh`-but-not-`.test.sh` as disjoint classes, with a
    producer-liveness floor and `_TH_REPO` fixture confinement) and REDs the first battery run
    carrying one — while the grammar extension is deferred to #10198 and activates only when a
    live member exists. The row stays RED on existence alone: a literal edge or an ALWAYS_ON
    entry covers the file's *selection* in the interim but does not clear it — the durable exits
    are moving the file under a covered root or landing the #10198 extension (at which point the
    row's expectation revisits what the new grammar expresses). The decision is *detect now,
    extend on evidence* — the grammar grows for a member that exists, never for one that might.
    Companion hardening in the same change: `--paths` elements normalize a leading `./` run to
    fixpoint at the parse arm and refuse unclean spellings (empty elements, absolute, `..` or
    `/.` or `//` segments, a trailing `/`, control bytes) with a named rc-2 error — a print-only
    diagnostic that silently selects nothing is a lie; and the th6 census predicate now certifies
    a root only via the forms the mint arm can actually act on — a `<root>/` (or slash-less
    `<root>`) dir member whose target exists on disk, or a `glob:<root>/` edge whose tail is a
    bare `*<ext>` or `**<ext>` — so only an edge that can actually match the corpus class
    certifies it. Note for readers of
    `scripts/audit-suite-reads.sh`: its `UNCOVERED_AWK` compares an edge by literal equality or
    `<dir>/` prefix only, so a read covered solely by a `glob:` member reports as uncovered —
    over-report, the safe direction; those rows are not oracle disagreements.

## Amendment — 2026-10-23 (#10198)

Context: decision 27 deferred the root-anchored `glob:` grammar to #10198 on one trigger — a
live dir-less corpus file the grammar could not express. The deferral was posture, not
preference: extend on evidence, never for a member that might exist. This amendment lands the
extension on the terms the deferral set.

28. **The `glob:` grammar gains a root-anchored form, classified by a single shared helper.**
    `scripts/lib/affected-glob.sh`'s `_affected_glob_split <payload>` is the ONE bash classifier
    (literal | dir | root | malformed, `_AGS_WHY` reason tokens, `_AGS_HEAD`/`_AGS_TAIL` splits,
    always rc 0 — malformed is data, not a failure arm): a `/`-free metachar-free head — empty
    (`glob:*.test.sh`, `glob:**.test.sh`) or non-empty (`glob:x*.sh`) — is ROOT-ANCHORED and
    mints `^glob:<pattern>` with no `-d` probe (the repo root is always present); a `/`-bearing
    tail under that head is a new malformed shape (`root-tail-slash`) — a dir-less diff line
    can never match it. The hit arm's root branch requires a dir-less line AND `[[ == ]]` on
    the whole pattern — `*` crosses `/` in bash, so the `!= */*` conjunct is the load-bearing
    narrowing. Every `glob:` shape site classifies through it (mint `_affected_add_edge`, hit
    `_diff_edge_hit`, the lint-orphan census, the test-side `materialise()`); the Python
    `edge_hit()`/`covers()` mirrors and the GLOBENT awk superset hold the same verdicts —
    GLOBENT admits the root form and lets `glob:x*/y` stay semantic. Malformed shapes keep the
    doctrine: mint/hit fail toward coverage, the census REDs statically, registration-only
    admission can only widen. Missing-lib degrade is `_AFF_LIB_OK`-folded to `index-missing`
    (select-all), with the hit arm carrying its own `declare -F || return 0` fail-wide guard
    for the hand-placed `^glob:` channel outside the gate. The th8 dir-less corpus row becomes
    a per-member COVERAGE census (`_th8_corpus_covered`: literal member, metachar-free glob
    literal, or well-formed root glob under `[[ == ]]` with the dir-less conjunct) — a covered
    member clears; an uncovered one REDs per suite. Decision 27's detect-first posture is
    retained: the extension landed because the representable class exists, and the census keeps
    a root-level file from ever being unedgeable silently again.

## Amendment — 2026-11-03 (#12013)

Context: the ship-time affected gate took more than 30 minutes for 166 suites on 2026-11-03. The
runner's parallel pool (`--jobs` / `SOLEUR_TEST_JOBS`, #11282) has existed since 2026-10-27 and
defaults to serial; nothing in the ship path turned it on, so the measured run was serial by
configuration, not for want of a mechanism.

Decision:

1. **The delegated affected gate hands the runner a pool width of 4.** `plugins/soleur/scripts/affected-tests.sh`
   sets `SOLEUR_TEST_JOBS="${SOLEUR_TEST_JOBS:-4}"` on the runner call only, for `--affected` only, only
   when `CI` is unset, and only when the runner's source mentions `SOLEUR_TEST_JOBS` (a customer runner
   with no pool is left alone). `--full` is untouched, an operator-chosen width (including `1`, the serial
   override) wins, and the assignment prefixes the call rather than exporting, so the gate's later steps
   never see it. An `--affected` run that degrades to the full battery (undecidable diff, runner edited)
   still gets the width. The runner's own default stays serial; flipping it is a separate decision with no
   tracker yet (#7432 concerns the `JOBS: 1` stopgap in `main-health-monitor.yml`, not this default).
2. **Why in the gate script and not in the ship prose.** An env prefix on the ship Phase 4 command is a
   prose instruction an agent must copy correctly each time, reaches only ship, and leaves work section 9,
   review's gate, `grok-pre-push-gate.sh` and one-shot serial. (An earlier draft of this addendum said the
   prefix would break the dispatch pin in `plugins/soleur/test/fullsuite-merge-gate.test.ts`; that was
   wrong — the pin flags shard tokens and mode flags, not other env prefixes.) The consequence is that
   every caller of `affected-tests.sh` now gets the pool: ship Phase 4, work section 9, review's lead gate
   and the agents it spawns, `test-fix-loop`, `grok-pre-push-gate.sh` and one-shot. Each runs the same
   affected selection under the same advisory lock (ADR-133), which the pool preserves — it goes wide only
   while holding the lock and otherwise announces a serial fallback.
3. **The live `[run] <label> done` line is provisional.** It now carries the suite's wall time and,
   for a non-zero rc, a marker saying the drain's `[ok]`/`[FAIL]`/`[KILLED]` text and the exit code
   are authoritative (ADR-177: a signal-shaped rc is unresolved, not failed). The `[FAIL]` text
   that monitors and `battery-refusal-wait.sh` parse is unchanged. A red seen only under the pool should
   be re-run alone with `SOLEUR_TEST_JOBS=1` before it is treated as a diff regression.
4. **The pool width is demoted from the runner's environment** next to `export -n TEST_GROUP`
   (#11939), so a suite that runs a nested `test-all.sh` does not inherit a pool request.

Known limit, stated so the 10-minute goal is not over-read: the self-SUT batteries
(`scripts/test-all-affected.test.sh`, `ci-pr-affected-replay`, `test-all-infra-coverage-notice`, about
3,500 s of manifest weight) derive the `lock:test-all` token and therefore run one at a time at any width,
and the pool queue is strict FIFO, so a blocked head idles the other slots. A diff that edits the runner
or the affected index selects them, and cannot be brought under 10 minutes by the pool alone. The goal is
measured on a typical feature diff that does not (AC7 of the plan); the queue behaviour and the heavy
suites are tracked in #12025.

Not taken: pushing before the local battery (ADR-276 chose local-first as its cheaper policy, and a
draft `test` is red by design so `battery-owed.sh` returns OWED regardless); an unconditional
CI-only skip (ADR-196, ADR-183); a suite-result cache (rejected twice, see
`scripts/lib/test-affected-derive-cache.sh`). Re-evaluation trigger for the first: after the pool
lands, a typical single-feature gate is still over 10 minutes, or ADR-276 S3's push-count gate (a
post-policy mean of at least 2.75 pushes per draft PR is what lets S3 proceed) reads below it. Edge
re-pricing and measured weights for the slowest suites are tracked in #12025.

## Amendment — 2026-11-04 (#12013, #12025)

The pool and the live red line (previous amendment) are merged. This amendment records the measurement #12013 asked for and the re-pricing #12025 deferred. Raw rows live in `knowledge-base/project/specs/archive/20261105-094951-feat-one-shot-12013-12025-affected-gate-reprice/measurements/`; every number below carries the file it came from. The gate readings were taken on 2026-11-04; the selection rates were recomputed on 2026-11-05 (see the pricing ledger).

**Outcome.** The 10-minute bar of #12013 is not met (cold gate about 6522 s). A red reported live and per-suite timings are met. All eight priced suites (the seven named in #12025 plus `image-cve-verdict`) are priced-and-kept, no edge array changed, #12025 is closed by this PR and #12013 stays open. Terms used below: *cold derive* is the first selection derivation in a fresh worktree (no derive cache); *warm derive* is the same with the per-worktree cache populated; *pool width* is how many suites the runner runs at once; *attributable* is a non-empty, evaluable first-parent commit that touches neither the runner nor the affected index; *runner-changed* is one that touches either and degrades the gate to the full battery.

### Measurement: the local gate on a replayed single-feature diff

One reading, taken from a private local clone at the pinned base `8cc167c2e3` (its own git-common-dir, so its own advisory lock and a pool that engages), under eight CPU burners plus whatever the sibling sessions were running. The pick is the web-platform median of the 30 most recent attributable commits (`7af192071d`, 8 files); the pick is an ancestor of the base, so the replay puts each changed path back to its pre-change content, which keeps the path set, the index and the lib untouched.

| Field | Value | Source |
|---|---|---|
| Selected suites | 160 of 731 runnable registrations (the model said 159) | `gate-run-1.summary.txt` |
| Load | 8 burners; 5 sibling runs at start; load average 8.65 at start and 13.6 at the end of the final run (peaking at 34.6 in a reading taken during the earlier attempts; mid-run load was not sampled; session notes, no raw load log committed) | `gate-run-1.summary.txt` |
| Cold derive | 543 s | first attempt in the clone, `AFFECTED_SUMMARY` at +543 s |
| Warm derive | 108 s (727 of 731 labels cached) | warm run, `AFFECTED_SUMMARY` at +108 s |
| Queue wait | 36 ms in the private clone; in the shared worktree the run sat at ticket position 3 behind a sibling full run that had held the lock for 2 h 10 min | gate logs |
| Warm gate wall | 6087 s (pool width 4; includes the 108 s warm derive) | `gate-run-1.summary.txt` |
| Cold gate time | 543 + (6087 − 108) = 6522 s | derived |
| Result | 159 passed, 1 failed (the one red is the `apps/web-platform` vitest suite, explained under AC2), 0 killed | `gate-run-1.summary.txt` |

**Verdict: the 10-minute acceptance of #12013 is not met.** The cold gate took about 109 minutes under this load. Two deviations from the plan are recorded here rather than hidden. First, one reading, not three: the reading takes about 109 minutes and misses the bar by about 10.9x, and a lower bound for the cheapest possible diff under the same load is 543 s of cold derive plus 154 s for the 116 always-on suites (617 s summed, divided by the width of 4), which is 697 s (the bound assumes perfect width-4 parallelism, which finding 1 shows does not hold, and combines numbers from two runs). That floor is a property of this load, not a general one: a planning-time cold derive at load 10 to 19 took 366 s, which with the same 154 s gives at best about 520 s (the same perfect-parallelism floor), under the bar. This is one loaded reading, not a verdict on the goal; the other branch of #12013's acceptance, skipping the local gate with a recorded reason, is untouched. Second, the pool engages only while the run holds the advisory lock, so the reading uses a private lock; the shared-lock wait is a separate observation, above. The private clone and the 1-second lock timeouts used to get a pool reading are a measurement method only: they bypass the cross-worktree advisory lock of ADR-133 (Decision 3) and must not be used in a ship path. A serial run in the shared worktree (the lock gave up, the runner fell back to serial) was stopped at 30 minutes and is not a datum.

**Acceptance AC2 (a red is reported live): met.** The provisional line `[run] apps/web-platform [repo-wide+component] done (rc=1, 202605ms)` with its marker appeared 1271 s into the run; 97 suites had started before it and 64 finished after it; exactly one `[FAIL]` verdict followed at drain (6084 s) and the exit code was 1. The failing suite's log from the first attempt in the same clone shows the load-sensitive real-git push test #12013 recorded (`git-data-replication` F21) plus a roster test that clones a ledger branch the private clone does not have; the warm run's red is the same suite.

**Acceptance AC3 (per-suite timings for every suite): met.** The run's `suite-timings.tsv` holds 160 rows that are not `skip=` (162 less the two run-boundary markers), passing and failing alike (`gate-run-1.suite-timings.tsv`); `gate-run-1.tsv` adds start and end offsets from the live lines.

### What the measurement found

1. **The pool is effectively serial for most of the run.** 78 percent of the suite phase (4636 of 5960 s) had at most one suite running. The data (suite phase 5960 s from first start to last end; 5979 s as warm wall minus warm derive, which is the figure used in the cold-gate total) is consistent with the `lock:test-all` token (the known limit of the 2026-11-03 amendment) plus the strict FIFO queue (`_pj_fill`, read in source): while `ci-pr-affected-replay-a` ran for 1818 s, 46 suites had not started. The three replay arms (`-a`, `-b`, `-c`) took 1818, 835 and 627 s in the pool.
2. **Cold derive is paid again by every fresh worktree**: 543 s here, which is 8 percent of this cold gate but most of the cost of a diff that selects few edge suites. Not filed: below the 25 percent threshold of the plan; recorded as a lever on #12013.
3. **The budget includes the queue wait.** `budget_seconds` (2400 in `.soleur-test-gate.json`) counts from the gate's start, so a run queued behind a sibling's full run is deferred (rc 6) without a suite having run. The first attempt in the clone, with the repo's budget, ended deferred at 2400 s with 107 of 160 suites done.
4. **A budget kill hides a red that was already visible.** In the delegated arm of `plugins/soleur/scripts/affected-tests.sh`, runner rc 124 or 137 maps to rc 6 (deferred) whenever the budget is armed (it is, when a CI workflow is detected), even if a provisional `done (rc=1` line was already printed; the header's own contract says a failure seen before budget expiry wins over deferral. Recorded on #12013 for the next lever; not fixed here. Read rc 6 as **not a pass**: if a `done (rc=1` line was printed before the kill, treat the run as red and re-run the suite named on that line directly (its command is the `SUITE_COMMAND` row of `bash scripts/test-all.sh --enumerate-commands`; `SOLEUR_TEST_JOBS` only sets the pool width and selects nothing); CI's required `test` check remains the only merge gate, so this is a local fail-open and not a merge bypass; and do not raise `budget_seconds` to fit a queued run.
5. **Edge-selected suites are 93 percent of the suite time in this reading**: 44 edge-selected suites summed 8054 s of the 8671 s of suite time; the 116 always-on suites summed 617 s.

**Supersedes the 2026-11-03 scoping.** The previous amendment's known limit said the self-SUT batteries are selected only when a diff edits the runner or the affected index, and that the 10-minute goal is measured on a typical diff that avoids them. The data above shows the three replay arms are selected on 81 percent of attributable PRs, so a typical diff does not avoid them. The same amendment's re-evaluation trigger (a typical single-feature gate still over 10 minutes after the pool lands) has fired; the re-evaluation is tracked on #12013, which stays open. The previous amendment also says the queue behaviour and the heavy suites are tracked in #12025; since this PR closes #12025, that pointer moves to #12013. The two remedies proposed on #12025 during the #12014 review are carried here so they are not lost with the closed issue: let token-free suites launch behind a blocked queue head, and split the self-SUT batteries' `lock:test-all` token.

### Decision rule for re-pricing (#12025)

Cost of a suite per PR = its selection rate over the attributable commits of the last 100 first-parent commits (74 attributable, 25 runner-changed, 1 empty; the 25 runner-changed commits degrade the gate to the full battery and are reported separately, not counted in the rate) multiplied by its standalone wall time. A narrowing is attempted only when that cost is at least 5 s per PR and the suite's verdict-input set is nameable. `demoted` (moving a suite to CI-only) is not available: it would remove the suite from the set a diff touching its subject files selects, which #12025 forbids. Every disposition is therefore `narrowed` or `priced-and-kept`. A narrowing edits `scripts/lib/test-affected-paths.sh`, and any such edit makes this PR's own gate the full battery, so the edit runs only if the bar is missed and the summed saving of the eligible suites reaches the gap (median cold gate minus 600 s).

The gate did not fire. The eligible suites (`argv-bearer-sweep`, `test-affected-kb-consumers`, `scratch-residue`; eligible here means a cost of at least 5 s per PR has a declared edge array, and is not a `git ls-files` population; `test-affected-kb-consumers` counts as eligible because it reads `knowledge-base/` paths, not because its verdict inputs were shown nameable, which was not established because the upper bound misses the gap by a wide margin anyway) save at most 186 s per PR against a gap of 5922 s (6522 − 600); adding the three replay arms (1806 s per PR) gives 1992 s. The rule compares expected seconds per PR with one loaded reading's gap, so no narrowing alone could satisfy it for this miss; that is a statement about the rule's threshold, not a finding that narrowing is pointless. No edge array was changed in this PR.

### Pricing ledger

Rates are the `existing_hits` column of `glob-rate.tsv` over the 74 attributable units (`python3 -I scripts/ci-pr-affected-replay.py glob-rate --candidates glob-rate-candidates.tsv --commits 100 --base 8cc167c2e3 --spot-check 5 --out <dir>`, which writes `glob-rate.tsv` and `glob-rate.marker`; run in a checkout at the base so the selector's index is the one the rates describe; that index's lib blob sha is `e1cf919485f86d5c70be1f90332fe0502ed2ada8`, the spot-check agreed on 3650 comparisons; the candidates file is one `<suite><TAB>` line per priced suite, so the tool only reports each suite's existing rate, and the `verdict` and `reason` columns of `glob-rate.tsv` carry no meaning for these rows). Walls are standalone, lightly loaded machine (load 2.6 to 8.1, the 56.2 s `lint-orphan-test-suites` row being the 8.1 one; no sibling runs), from `standalone-weights-wave1.tsv` and `standalone-weights-wave2.tsv` (columns: suite, run, rc, wall in ms, load average at start). The committed CI weight is shown for comparison only; `suite-durations.tsv` is a CI-leg table and is not edited by hand.

| Suite | Disposition | Rate | Wall (source) | Cost per PR | Committed CI weight | Evidence |
|---|---|---|---|---|---|---|
| `tests/scripts/argv-bearer-sweep` | priced-and-kept | 44/74 (59.5%) | 145.1 s (1 run) | 86 s | 47.0 s | candidate; its subjects are the follow-through probes, but the arithmetic gate did not fire; the recorder could not read it (`audit-suite-reads-check.txt`: unreliable, rc 2 in the no-network sandbox) |
| `apps/web-platform/test/destroy-ask-mutation` | priced-and-kept | 36/74 (48.6%) | 125.9 s (median of 3: 123.2, 125.9, 139.1; `local-measured`) | 61 s | none (webplat shard has no durations table) | no declared edge array to narrow; derived edges only |
| `scripts/lint-shell-trace-credential-refusal` | priced-and-kept | 56/74 (75.7%) | 134.2 s (1 run) | 102 s | 108.6 s | whole-tree population: every `*.sh` |
| `scripts/test-affected-kb-consumers` | priced-and-kept | 67/74 (90.5%) | 85.0 s (1 run) | 77 s | 91.2 s | reads every registered suite's `knowledge-base/` use; whole-tree join; recorder contaminated by `.soleur/` |
| `scripts/lint-orphan-test-suites` | priced-and-kept | 56/74 (75.7%) | 56.2 s (1 run) | 43 s | 27.2 s | whole-tree population: `git ls-files '*.test.sh'` |
| `scripts/guard-vacuity-floor` | priced-and-kept | 57/74 (77.0%) | 88.4 s (1 run) | 68 s | 44.9 s | whole-tree population: `git ls-files '*.test.sh'` |
| `tests/scripts/scratch-residue` | priced-and-kept | 46/74 (62.2%) | 36.6 s (1 run) | 23 s | 26.3 s | candidate; leaves are the directly-run suites; the recorder failed in the sandbox (rc 1) |
| `scripts/image-cve-verdict` | priced-and-kept | 16/74 (21.6%) | 54.0 s (median of 3: 53.3, 54.0, 55.6; `local-measured`) | 12 s | 1.2 s (`floor`) | no declared edge array: its edges are derived, so there is nothing nameable to narrow |

Observed while pricing, outside the eight labels: the three `ci-pr-affected-replay` arms are the largest edge-selected cost.

| Suite | Rate | Wall (standalone, 1 run) | Cost per PR | Committed CI weight |
|---|---|---|---|---|
| `plugins/soleur/test/ci-pr-affected-replay-a` | 60/74 (81.1%) | 1301.3 s | 1055 s | 1033.1 s |
| `plugins/soleur/test/ci-pr-affected-replay-b` | 60/74 (81.1%) | 479.6 s | 389 s | 399.4 s |
| `plugins/soleur/test/ci-pr-affected-replay-c` | 60/74 (81.1%) | 446.0 s | 362 s | 326.2 s |

Their edge set (declared plus derived, as the selector prints it) includes the whole `^plugins/soleur/` prefix and `^knowledge-base/project/specs/` (the selector's printed row for `-a`, cut at 900 characters, is committed as `replay-a-edge-row.txt`), which is why they are selected on 81 percent of PRs, and they hold `lock:test-all`, so they also serialize (finding 1). Together they cost 1806 s per PR at an idle machine, four times the seven suites named in #12025 combined (459 s: every ledger row except `image-cve-verdict`). They are the first lever of the next re-pricing; they were not narrowed here because the arithmetic gate did not fire and a prefix this wide hides reads the audit has not enumerated.

**Correction to the brief.** Only `scripts/image-cve-verdict-consumers` is in `ALWAYS_ON_SUITES`. `scripts/image-cve-verdict` is edge-selected (21.6 percent), so no demotion was ever needed to price it; its 1223 ms `floor` row in `suite-durations.tsv` is a CI shard-balancing defect, tracked in #12106.

Next levers, in order (the decision rule above governs only the conditional lib edit of the #12025 re-pricing; these levers are not gated by it): (1) break the serial `lock:test-all` chain: narrow the replay arms' edge set (the first re-pricing target, 1806 s per PR) and, separately, let token-free suites launch behind a blocked head and split the self-SUT token; (2) seed or share the affected-derive cache for fresh worktrees (cold derive was 543 s here; it matters most for diffs that select few edge suites and is not the gate for (1)); (3) make a budget kill report an already-printed red as a failure (finding 4). Re-evaluation: after (1) lands, repeat the measurement; the lib edit is judged at a cold derive and a pool that runs more than one suite for most of the suite phase.

## Amendment — 2026-11-05 (#12013)

Raw rows: `knowledge-base/project/specs/archive/20261106-052833-feat-one-shot-12013-affected-gate-lock-chain/measurements/` (`summary.txt` holds the method and the derived figures; every number below comes from it). Rulings by the CTO agent on 2026-11-05 are in that spec's `decision-challenges.md` (F1 to F5 and two review dissents). This amendment supersedes by reference the previous amendment's "Known limit" paragraph on the serial `lock:test-all` chain and the budget-kill note; it does not rewrite them.

**Outcome.** The 10-minute bar of #12013 is still not met. Three cold readings of the same replayed diff (160 of 733 suites) at commit `3010ff00ca` took 3063 s and 3174 s with backfill and 3291 s for the strict-FIFO control, against 6522 s for the single earlier reading: the gate is about 52 percent faster and about 5.2 times over the bar. #12013 stays open at that measured gap. A budget kill after a red now exits 1 instead of 6.

### What changed

1. **Conservative backfill (`_pj_fill`), default on.** A queued suite launches only if a slot is free, its tokens conflict with no live suite, and they conflict with nothing still queued ahead of it, so suites that share a token keep registration order and a queued `*` still blocks everything after it. One pass over the queue, linear in its length. `SOLEUR_PJ_FIFO=1` restores the previous strict FIFO; it is the A/B control of the measurement, read once, and demoted from the environment of every suite. `_pj_drain` fills until empty so a torn reap cannot strand a queued suite. Unconditional skip-ahead was rejected (it breaks the `*` barrier), as was a default-off knob (no gain without it).
2. **The three `ci-pr-affected-replay-{a,b,c}` arms carry an explicit empty lane-token set** (their derived set is exactly `lock:test-all`), because each arm runs in its own `mktemp -d` sandbox, never calls the advisory lock and only reads the real tree. `_lane_derive` is split out of `lane_tokens_for` so a guard compares the override with the live classifier. Narrowing the derivation itself (so that other `lock:test-all` holders are freed) was rejected for now: 59 of the 160 selected suites hold the token and a false "mention only" call becomes a deadlock of up to 3600 s.
3. **The sidecar contract.** `affected-tests.sh` creates a fresh `mktemp` file per run, hands its path to the runner as `SOLEUR_PJ_PROVISIONAL_FILE`, and drops any inherited value before any arm runs. The runner appends `label<TAB>rc<TAB>epoch` for each red it reaps, only for its own `failed` class (`suite_exit_class`: rc 128, 193..255 and unnamed signals are reds; a named signal never is, ADR-177), never in an interrupted run, and demotes the variable from the environment of every suite. On a runner exit of 124 or 137 the gate exits 1 `failed-before-budget` if any record has rc 1..255 and an epoch strictly before the deadline; otherwise it keeps exit 6 `budget-deferred`. The CTO ruled the sidecar over a stderr tee (a tee parses display text that monitors also parse) and, on review, that the writer and the drain verdict share one classifier. Unchanged: a run is still never reported green by this path, and CI's required `test` check remains the only merge gate.

### Measurement

| Reading | Mode | Wall | Cold derive | Suite phase | At most one suite live | `replay-a` start / wall | Load average (start to end) |
|---|---|---|---|---|---|---|---|
| baseline (2026-11-04, one reading) | FIFO, replay arms serial | 6522 s | 543 s | 5979 s | 78 percent | late, behind `lock:test-all` | 8 burners plus siblings |
| r1 | backfill | 3063 s | 335 s | 2728 s | 34 percent | +1511 s / 1549 s | 13.7 to 8.8 |
| r2 (control) | `SOLEUR_PJ_FIFO=1`, replay arms parallel | 3291 s | 327 s | 2964 s | 55 percent | +1588 s / 1700 s | 8.8 to 9.7 |
| r3 | backfill | 3174 s | 232 s | 2942 s | 40 percent | +1207 s / 1956 s | 9.5 to 38.2 (a sibling spike at the end) |

What it shows, and its limits:

- **Most of the gain comes from freeing the replay arms and the pool, not from backfill alone.** The control (FIFO, but with the arms already free) is 3291 s; backfill gives 3063 s and 3174 s. The difference of 128 to 228 s (4 to 7 percent) is of the same order as the spread between the two backfill readings (111 s) and the load differences, so it is a direction, not a precise gain. The share of the pool phase with at most one suite live is the sturdier signal: 34 and 40 percent with backfill against 55 percent for the control and 78 percent at baseline.
- **The suite phase is now close to the packing floor.** The 160 suites' walls sum to 7294, 6437 and 7501 s; divided by the pool width 4 that is 1824, 1609 and 1875 s, against suite phases of 2728, 2964 and 2942 s.
- **The tail is one suite.** `replay-a` takes 1549 to 1956 s and starts 1207 to 1588 s into the run, because it is late in registration order, so the run ends when it ends. This is the next lever: start the longest suites first (longest-processing-time ordering, or a declared start priority for a small named set), recorded on #12013.
- **Pool-concurrent walls (not standalone weights).** `replay-a` / `-b` / `-c` took 1549 / 710 / 643 s (r1), 1700 / 697 / 661 s (r2) and 1956 / 790 / 748 s (r3) while sharing the machine with three other suites; the standalone weights of the previous amendment (1301.3 / 479.6 / 446.0 s) stay the pricing basis. No weight in `suite-durations*.tsv` changed.
- **Lever 3 (derive cache) stays unbuilt.** Cold derive was 10.9, 9.9 and 7.3 percent of the cold gate, under the 25 percent tracker line (the 2026-11-04 amendment's share was 8 percent). Re-measure after each lever lands.
- **Failures at the measured commit.** `lint-trap-tempfile-ownership` and `grep-q-pipe-guard` failed because of defects in this PR's own new tests at `3010ff00ca`; both were fixed in `34fcc5b27e` and verified standalone. `apps/web-platform [repo-wide+component]` is the known clone artifact. `scratch-residue` failed once (r2) on an unreproduced load flake (232/232 standalone). The gate's three-reading criterion "no new failures across readings" is met for the changed behaviour: the same four suites, or fewer, failed in every reading.
- **Not claimed:** the 600 s bar, a general speed-up on machines with different load, a result for diffs that select a different suite mix, or that the readings at `3010ff00ca` describe the later commits byte for byte (they changed tests, the sidecar predicate, the FIFO knob's demotion and a de-duplication of the token unions; launch decisions are unchanged).

### Known limits and next levers

- Finished workers are reaped only when the pool saturates or at drain, so a stale token holder can delay later suites until then (pre-existing under FIFO). Follow-up recorded on #12013 with its evidence bar.
- Edge narrowing for the replay arms (the `^plugins/soleur/` prefix) and narrowing the `lock:test-all` derivation are deferred as #12151 and #12152, blocked on #12110 and its fix.
- Longest-first ordering (above) and the 2400 s budget counting queue wait are not addressed here.
- A red that finished before a budget kill but was not yet reaped is not in the sidecar (lazy reap), so that case still reads rc 6, the fail-safe direction.

### Alternatives considered

Unconditional skip-ahead (breaks the `*` barrier); a stderr tee instead of a sidecar (parses display text, process-substitution status hazard); a suite-result memo (rejected twice before); narrowing the token derivation to exec-shaped references (a rough 32 versus 144 classification, deadlock cost); a default-off backfill knob (no measured gain without it); mirroring the signal-name predicate in the gate reader (two copies drift; the writer owns it).

## Amendment — 2026-11-06 (#12246)

Exit 42 of `battery-owed.sh` no longer means only "CI already verified this tree". It also means "the operator declared CI the gate": a `- ci-is-the-gate: <words>` bullet under `## Operator Constraints` in the current branch's `specs/<branch>/session-state.md`, written by `soleur:one-shot` when the brief says to rely on CI (writer contract: `skills/one-shot/references/operator-constraints.md`). Under the token, conditions 1 (dirty tree), 2 (behind main) and 4 (CI state) stand down. The following stay refused: an infra path in the committed diff, the tracked or staged working tree or the untracked files; an unmeasurable diff (UNDECIDABLE); a merge in progress or unmerged paths. `/ship --full` still outranks the token because the Phase 4 dispatch tests `FULL_BATTERY` first. The `## Consequences` description of exit 42 as a CI-evidence (dedup) verdict holds for the no-token path; with a token, 42 is an operator-intent skip that reads no CI state, and its verdict line says so ("operator declared CI the gate ... this script read no CI state"). A non-42 verdict still runs `--affected`, and `--full` still outranks even a SKIPPABLE verdict.

Reconciliation with ADR-196. ADR-196 Decision 1 requires a refusal antecedent to be a condition the runner can observe, and its 2026-10-28 addendum keeps declared inputs (the ambient `SOLEUR_SUBAGENT=1`, an operator-typed `--full`) out of the waitable class. The token runs the other direction, a waiver, so ADR-196 does not govern it directly and the analogy is imperfect: it is a declared antecedent, written by an LLM from the brief and committed on the PR branch. What bounds it is measured or outside the commit: it can only skip a local run whose duplicate gate (`merge_group`, ADR-183 and ADR-276) still runs; the infra surface (#6480), an unmeasurable diff and a merge in progress are measured by git and always refuse; the printed words stay visible in the transcript and the PR Test plan. The token never decides alone.

Skip channels that waive a local battery on the strength of CI or intent now include at least these four: `battery-owed.sh` 42 on CI evidence (the exact SHA is green); `battery-owed.sh` 42 on operator intent (new); `battery-refusal-wait.sh` 42 after a sibling-run refusal (ADR-183 amendment 2026-10-28); and `affected-tests.sh` rc 6 budget deferral.

ADR-276's consumer-record sentence (`battery-owed.sh` reads check conclusions and fails toward stall) holds for the no-token path only. "CI's required `test` is the gate" is read per the ADR-183 amendment 2026-10-14 and ADR-276: `merge_group` is the full-battery authority, and a `pull_request` green may be a reduced run. The token is a hint the same commit can write; what bounds a planted or wrong token is outside the commit (the live ruleset, the merge queue, the arm's infra refusal, the printed words). Rejected alternatives and the CTO rulings are recorded in PR #12246's `decision-challenges.md` (F1, F5, F10, F15-F19), which is archived with the branch under `knowledge-base/project/specs/archive/`. Work Phase 2, review's local gate and the Grok pre-push gate (`grok-pre-push-gate.sh`) do not read the token (#12247).

## Amendment — 2026-11-06 (#12013)

Raw rows: `knowledge-base/project/specs/archive/20261106-151254-feat-one-shot-12013-replay-a-start-priority/measurements/` (`summary.txt` holds the method and every derived figure below). Ruled by CTO agent, 2026-11-06: static start-first registration over a scheduler priority; the `*`-last lever is a separate change; cold readings of one pinned diff in a private clone decide the claim (full text in `decision-challenges.md` beside the measurements).

**Outcome.** The 10-minute bar of #12013 is still not met. One control and one treatment of the same replayed diff (162 of 740 runnable registrations) took 2992 s and 2134 s of wall; the pool phase fell from 2703 s to 1882 s (-821 s). This change is `Ref #12013`; the issue stays open.

### Decision 29: register the replay arms first

In a pooled run, registration order decides the start order of any suite that no token conflict or `*` holds back. `_pj_submit` queues a suite as the registration stream reaches it and `_pj_fill` only chooses among suites already queued; a queued `*` (drain barrier) suite blocks every later launch. The three `ci-pr-affected-replay-{a,b,c}` arms, the longest suites of the gate, were registered at rows 113 to 115 of the 160 suites one pinned diff selected, behind one `*` suite and a long `lock:test-all` chain, and started 1296 s into the pool phase. They now register first, in the first `if want_scripts` block of `scripts/test-all.sh`; labels, argv, gating and verdict order are unchanged and the scheduler is untouched. `scripts/lib/test-suite-lanes.test.sh` section 7 pins the position over the real raw registration stream: each arm exactly once, the whole battery never registered as a plain suite (by label, or by argv without `--rows`), each arm's row at most the pool width, and no `*` row before the last arm. Nothing is asserted about any other suite's order.

### Measurement

| Reading | Wall | Cold derive | Pool phase | `replay-a` start (pool offset) | At most one suite live | Load average (start to end) |
|---|---|---|---|---|---|---|
| control (before the edit) | 2992 s | 278 s | 2703 s | +1296 s | 1098 s | 8.4 to 5.7 |
| treatment (arms first) | 2134 s | 244 s | 1882 s | 0 s | 112 s | 5.7 to 8.7 |

Landed by the criteria recorded before the readings in `decision-challenges.md` (rows Q3 to Q5 and D2): `replay-a` started within 120 s of pool start (0 s); the pool phase is at least 300 s below the control (821 s); no failure the control does not share (both readings fail only `apps/web-platform [repo-wide+component]`, the known clone artifact). Per that protocol the second control was conditional (only if the gain was within 150 s of the bar or the readings looked disturbed) and was not run. Caveats one control cannot remove: the control ran first, so OS caches were warmer for the treatment (cold derive 278 s to 244 s with no code difference); the summed suite walls were 6593 s and 6183 s (about 100 s of pool phase from lower contention alone); the starting load averages were 8.4 and 5.7. The planning-time model predicted -480 to -600 s, and the measured -821 s is one reading above that. Read it as: at least the 300 s bar (the three earlier pool readings of a similar selection were 2728, 2942 and 2964 s), probably 500 to 800 s, not a point estimate. `replay-a` start offsets are from pool start; the end offsets quoted below are from run start. Per-suite start and end rows are in `control1.suites.tsv` and `treatment.suites.tsv`, derived by `derive.sh`, beside `summary.txt`.

### What this does not claim, and what it costs

- The cold gate is about 2.1 ks, still about 3.5 times the 600 s bar. Not claimed: a result for diffs that select a different suite mix, or a two-control confidence band. The model used at planning time predicted -516 to -653 s of pool phase; the measured -821 s is larger and the model-versus-measured start was not re-run for this control.
- The cold gate can still end in a budget kill: the 2400 s budget includes the derive and the queue wait, and these readings run `test-all.sh` directly, so they never exercised it. The kill now lands on suites queued behind the `*` barrier, and only reaped reds reach the sidecar. The treatment's 2134 s clears the 2400 s budget by 266 s on the lightest sum of suite walls of any reading; the control (2992 s) would have been killed, and applying the planning-time model to the earlier readings gives about 2260 to 2550 s, so a kill stays plausible. `budget_seconds` is not raised.
- A serial fallback (`lock-not-held`, width 1, `bash<5.1`) now spends the first part of the budget on the three arms (about 2.2 ks standalone) before the roughly 110 cheap suites, so a budget kill in a serial fallback leaves most cheap suites unrun. The hoist is not conditional on pool mode by choice: the enumerate walk resolves its mode silently to serial, so a dispatch-only conditional would put the two walks out of step (`AFFECTED_DIVERGENT`), and passing the mode to the child would add env coupling the CTO ruling avoided. CI shard legs run serially with one arm per leg and no budget, so their total is unchanged; no workflow invokes `--affected`.
- Serial and pooled runs print verdict blocks in registration order, so the arms' blocks and their `TEST_TIMING_LOG` rows now come first (no consumer is order-sensitive). In positional shard mode (manifest absent or mismatched, `SOLEUR_SHARD_MANIFEST=off`, a local `SCRIPTS_SHARD`) the registrations between the arms' new and old position shift by three ordinals; that affects balance only, and CI uses manifest mode.
- Every `*` suite now waits for the arms to drain (it runs alone either way). Running the `*` suites last is the next lever, modelled at about a further 300 s and tracked as #12231; it was kept out of this change so the measurement is not confounded.

### Alternatives considered

A scheduler-level priority or weight-ordered buffering (a priority cannot start a suite that is not registered yet; buffering changes streaming and lock-holder stamping, and the committed weights are CI-shard measurements, not pooled walls); a full reorder by measured wall (an oracle, modelled only 70 to 250 s better than hoisting the three arms); hoisting `replay-a` alone (the model shows `-b` and `-c` then start behind the barrier and the gain shrinks by 70 to 490 s); moving the `*` suites last in the same change (confounds the measurement, #12231).

### Known limits and next levers (unchanged by this decision)

Finished workers are reaped only when the pool saturates or at drain (evidence bar on #12013); edge narrowing for the replay arms is #12151 and narrowing the `lock:test-all` derivation is #12152. Both are still deferred. New from the treatment reading: `replay-a` ends at +1765 s but the run ends at +2134 s, and the last suites to finish (`operator-script`, `ship-phase-7-poll-fixtures`, `dev-ledger-parity`) register after the `*` barrier at `test-all-capacity-signal`, so the arms are no longer the tail and #12231 is now the larger lever. The arms are also unbalanced (pooled 1513 s, 570 s and 530 s for 193, 193 and 213 rows), so a pooled run cannot finish before about 252 + 1513 s; rebalancing the `--rows` split by weight is the next lever after that and needs a re-split and a manifest re-pin. The pool-phase floor (sum of walls / 4) is about 1546 s here, so the 600 s bar needs roughly 2.5 times less work, not only better ordering.

## Amendment — 2026-11-06 (#12231)

Measurements, method and the mutant outcomes live in `knowledge-base/project/specs/archive/20261107-113626-feat-one-shot-12231-star-suites-last/measurements/summary.txt`; this amendment records only the decision. Rulings by the CTO agent on 2026-11-06 are in that spec's `decision-challenges.md`.

### Decision 30: park the `*` (drain-barrier) suites until the drain

In the pooled backfill scheduler, a suite whose lane token set contains `*` is parked. The decision "is a star" is made once, at submit, by
`lane_tokens_has_star` in `scripts/lib/test-suite-lanes.sh` (the tokenizer `lane_tokens_conflict` uses, so the park and the conflict rule cannot
disagree). `_pj_fill` does not launch a parked job, add it to the skipped set, or let it hold anything back; `_pj_drain` sets a flag once, and from
then on a fill that finds the pool empty after its pass launches the head of the parked queue. The `*` suites therefore run alone, after every
non-`*` suite has been launched and reaped, in registration order among themselves. Suites that share a non-`*` token keep registration order as before.

What does not change: registration, the rendered order, the verdict lines, the `TEST_TIMING_LOG` rows, the terminal marker and the exit code (launch
timing is the only thing that moves), and `SOLEUR_PJ_FIFO=1` and the serial fallbacks, which keep the old registration-position behaviour. Parking is a
single-class launch deferral. It is not the scheduler-level priority or weight-ordered buffering that Decision 29 rejected: registration, streaming and
the lock-holder stamping (which fires at registration, so a waiter's `holder_progress_age` climbs through the serial star tail) are untouched.

Consequences, recorded:

- A budget kill before the drain leaves every `*` suite unrun, so a red `*` suite that has not yet launched can only defer to CI (it never reaches the
  provisional-red sidecar, so it cannot become `failed-before-budget`); a `*` that was released and reaped red before the kill is recorded like any suite.
  The `*` suites include an always-on ratchet (`scripts/test-all-capacity-signal`), which a late kill now guarantees is unevaluated locally.
- The runtime ceiling is checked at registration only, so a star registered before it lapses still starts at the end of the run.
- A reap fill that runs after the interrupt flag is set can release a parked star; `_pj_drain`'s signal branch then TERMs it, as for any suite. No
  `_pj_sig` conjunct was added (CTO ruling); a signal that lands before the drain releases no parked star.
- Evidence and open residuals: `knowledge-base/project/specs/archive/20261107-113626-feat-one-shot-12231-star-suites-last/measurements/summary.txt`. On the pinned diff (one selected `*`
  suite) the park moved the pool phase by 40 s against the clean control, inside the run-to-run spread, where the #12013 amendment modelled about 300 s; the
  gain is not resolved on that diff, and the property is carried by the scheduler fixtures and the mutant table. The sixth declared `*` suite,
  `apps/web-platform/infra/run-registered-suites.sh`, was never run on the parked order (declined in the full-battery run, and CI forces serial mode).

This supersedes, by name, sentences of earlier amendments, which stay as written: the 2026-11-05 amendment's "a queued `*` still blocks everything after it" and
its rejection of skip-ahead as one that "breaks the `*` barrier" (the park removes the conflict by keeping the `*` invisible to backfill); and, in the
2026-11-06 amendment (Decision 29), "a queued `*` (drain barrier) suite blocks every later launch" (Decision 29 text), "The kill now lands on suites queued
behind the `*` barrier" and "Every `*` suite now waits for the arms to drain" (its "What this does not claim" bullets).

## Amendment — 2026-11-07 (#12247)

Supersedes the closing sentence of the 2026-11-06 amendment ("Work Phase 2, review's local gate and the Grok pre-push gate ... do not read the token (#12247)"). The `ci-is-the-gate` token is now read at four moments of a run, all through the one reader and its exit contract (42 skips; 0, 2 and anything else run the gate). Ship Phase 4 still calls `battery-owed.sh` bare (token, then CI evidence). Work Phase 2 (step 9 and the fan-out lead's consolidation run) and review's lead gate call `plugins/soleur/scripts/gate-or-skip.sh`, which on a bare invocation runs `battery-owed.sh --token-only` and skips only on 42, printing `affected gate: SKIPPED (NOT run, NOT passed); CI test is the gate` and the machine line `AFFECTED_GATE_SKIPPED reason=operator-ci-is-the-gate`; any argument (`--full`, `--explain`, `--base`) bypasses the token. The Grok pre-push gate makes the same `--token-only` call inline and waives only its affected-tests step (fast jobs, build and grok-fidelity still run; a waive also makes grok-fidelity run the AGENTS rule-budget lint, which it skips only when the affected gate ran test-all; an affected step ending rc 6 or 7 can leave that lint unrun locally, a pre-existing residual with CI `test-scripts` as the backstop), ending in a distinct `PASS WITH SKIPPED GATE` banner instead of "safe to git push". `--token-only` returns OWED at once when no valid token exists, with no CI state read; with a token it runs the existing arm unchanged, so the infra surface, a merge in progress and an unmeasurable diff still refuse. The channels named on 2026-11-06 are unchanged in kind: the operator-intent channel (the token) now applies at four moments of a run, not one, and is still one channel with one reader.

Not consumers, on purpose: `soleur:test-fix-loop` (a fix loop reacting to red must run tests), `lefthook.yml`'s per-commit bun-test hook (deferred, tracked in #12297 with its re-evaluation criterion), and every gate after Phase 6.45 archival. Measured for the archival question: no gate needs the token afterwards except a Grok push made after archival (the archive push, a CI-fix push), which then runs the affected gate in full, the stricter outcome; the reader is not extended to `specs/archive/` because that would read an older run of the same branch name and widen the trust surface.

Residuals, stated once. With a valid token a commit that fails the local suites can reach `git push` with no local test run at three sites, bounded by the required `test` check and the merge queue. Review-time skipping trusts the branch under review (the token is a hint the same commit can write; the bound is the one named on 2026-11-06). The Grok skip note is log-only and ship deletes the log on green, while Phase 4 already printed the verdict for the same token; when `--full` outranked the token at Phase 4 the full battery already ran, so waiving the Grok step is coherent. The declaration is the operator's assertion that a CI test gate exists. The two lead-gate sentences in work and review changed command, not only wiring: the bare runner call became the plugin gate, which adds `.soleur-test-gate.json` budget and content-trigger semantics and the contract's rc mapping (rc 6 and 7 are never reported as passed).

Alternatives. Per-site inline branches (runner-up: no shared front door, but each SKILL.md would carry the branch and the byte ceilings forbid it). A token consult inside `affected-tests.sh` mapped to a new rc (rejected: it widens a contract `soleur:test-fix-loop` and ship's OWED arm consume and must stay token-blind). Bare reader calls with CI-evidence conditions at these sites (rejected: the head is usually unpushed there). Rulings: the plan's `decision-challenges.md` rows F1-F5 and F12 (archived with the branch). Issue #12251 (C-quoted paths in the no-token infra refusal) is tracked there and ships as its own PR.

## Amendment — 2026-11-07 (#12013, #12231)

Decision 30's "Evidence and open residuals" bullet left two residuals: the pool-phase gain of parking the `*` suites was not resolved on the pinned diff (inside the run-to-run spread, as Decision 30 records), and the sixth declared `*` suite, `apps/web-platform/infra/run-registered-suites.sh`, was never run on the parked order. This amendment closes the first by decision, not by a new reading, and leaves the second open. The structural change is the deliverable: after Decision 30 the `*` suites run alone, last, and are invisible to backfill, and the scheduler fixtures and the mutant table carry that property. No pool-phase figure is claimed for it, and none is owed: a cold pair occupies the host for the better part of an hour and cannot resolve a gain smaller than its own spread. A later claim of a gain from the park needs its own reading; a diff that selects several long `*` suites is the case in which one would be worth taking.

This supersedes, by name, five sentences that stay as written. "Running the `*` suites last is the next lever" (2026-11-06 #12013 amendment, Decision 29) is implemented by Decision 30. The others rank levers on premises the measurements cited below do not carry on the readings they cover (`replay-a` as the run's tail; and a re-split of the replay arms as a lever whose gain is robust, where the measured pole was the retired `row_ow_*` sites and the nominal-best re-splits failed the robustness check): "This is the next lever: start the longest suites first" (2026-11-05 amendment), "rebalancing the `--rows` split by weight is the next lever after that" and "The arms are also unbalanced (pooled 1513 s, 570 s and 530 s ...)" (2026-11-06 amendment, Known limits), and "#12231 is now the larger lever". On the t1 reading the pool ended on `approval-guard1-mutation`, 358 s after `replay-a`; on control2 the approval suite ended 293 s after `replay-a` and the run's last suite was `dev-ledger-parity` (1891 s), so whether #12263 is still a lever is read from `summary.txt` (about 300 s on one reading, not re-priced since the replay arms shrank), not from those sentences.

What this does not claim: that the cold local gate is anywhere near the 600 s bar of #12013. It was not re-measured cold here. On the two archived readings, the packing floor plus the cold derive was about 1.6 to 1.7 ks; ordering the long suites first recovered about 300 s of it on paper, and the nominal-best re-splits of the replay arms did not survive the robustness check (no search was made for a modest but robust split). Those figures, the per-site measurement they rest on and the verdict are in `measurements/summary.txt` of the spec `feat-one-shot-12013-site-cost-measurement`, archived under `knowledge-base/project/specs/archive/<timestamp>-feat-one-shot-12013-site-cost-measurement/`. They describe the 602-site tree the readings were taken on; the observation-window retirement has since removed 129 of those sites, and the replay arms on main were not re-measured. The work-reduction levers named in #12013 are the open path.

## Amendment — 2026-11-26 (#12780)

Supersedes, by name, two sentences that stay as written. The 2026-10-11 (#9814) amendment says
the drift detector's "committed weight row is written only by `regenerate-shard-manifest.py
--incremental --write` (ADR-240: generated, never hand-edited)". The 2026-11-04 (#12013, #12025)
pricing ledger says "`suite-durations.tsv` is a CI-leg table and is not edited by hand." Both now
carry one further exception, beside the `src=estimate` arm seed that ADR-313 already sanctions:
re-seating one existing `src=measured` row to its CI `merge_group` median is a sanctioned hand
edit when the drift gate accepts the edited table, outright or with a generator-stamped growth
ack whose violations name only that row (its per-suite line and/or the `total measured weight`
line when that row is the only change). The first sentence's citation is also corrected.
ADR-240 says a generated table is regenerated on conflict, never
hand-merged (decision 5; its Context restating ADR-235's artifact rule); it does not say "never
hand-edited". The 2026-11-04 sentence still holds for what it described: local standalone
walls are not CI-leg medians and never go into the table. ADR-312's Consequences sentence
"Hand-edited weights remain an accepted v1 hole" is narrowed the same way and also stays as
written: a re-seat this amendment sanctions is not that hole, because the row is committed only
after the generator's gated in-tree `--incremental --write` passes or records a scoped ack, so
the hand edit sets the value without bypassing ADR-312's G1.

What stays absolute. A merge conflict on a shard TSV is resolved by regeneration, never by
hand-merge (ADR-240 decision 5). A new row is written only by the generator: `--incremental
--write` tables a new label at the floor together with its shard placement. A `floor` row
becomes `measured` only through a real timings pass (ADR-240: `src=floor` is never laundered into
a measurement), and so does an `estimate` row (ADR-313, Consequences).

Why the exception exists. Every pricing mode of `regenerate-shard-manifest.py` re-aggregates the
whole table and repacks the legs. On scratch copies during #12778's planning (plan archive
20261115-233154), the seed path `--durations seed --write` rewrote 140 floor rows and the headers
and moved 45 manifest legs. Reproduced in scratch on 2026-11-26 against the current table, the
seed path re-derives 4 floor rows even with no edit; a one-row edit of
`.claude/hooks/git-commit-secret-scan.test.sh` (250950 → 83650 ms) also moved 14 manifest legs,
rewrote 2 header lines and dropped the `# growth-acked=` line. `--incremental` pins
incumbent rows verbatim and fetches no timings, so it cannot re-price a row. A stale price
therefore had no generator path that leaves the rest of the table alone. #12419 already took the
hand path for a `measured` row (replay-a, 1033094 → 160004 ms from three green merge_group runs;
it also added a provenance comment line to the table and dropped a weight-exemption row, and its
commit records no drift-gate run, which this amendment now requires).
#12778 hand-edited `cloudflare-readonly` from `floor` 1261 to `measured` 155229 ms; that
floor-to-measured flip is what this amendment now rules out.

The bar is the drift gate, run before the row is committed against the merge-base table
(`--baseline-durations`, writing to scratch only). The gate bounds growth only and never refuses
a decrease, so the recipe also requires the edited row to equal the generator's scratch row,
and that row to be `measured` from at least 3 timed runs. A re-seat that trips the gate may still go
ahead when every violation it prints names the re-seated row: the in-tree `--incremental
--allow-growth --write` then stamps a `# growth-acked=` header scoped to the digest of exactly
those violations, so the acknowledgement is recorded, visible in the diff, and cannot carry over
to different drift. A violation naming any other label stops the recipe and routes to the full
`--timings-dir` regen. Nothing in CI re-runs this gate on the committed table; the evidence
that the in-tree pass ran on the edited table is its stdout, pasted into the commit message. The procedure is the "Re-price one row from
merge_group medians" recipe in `knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`.

Alternatives added by this amendment:

| Alternative | Why not |
|---|---|
| Keep "never hand-edited" and re-price through a full regeneration | Re-aggregates every row and moves unrelated legs (45 and 14 legs on the two measured runs); sibling PRs then conflict on rows they never meant to change. |
| Refuse every re-seat that trips the gate and send it to the full regen | The full regen re-derives unrelated rows and moves legs; the incremental write records the same scoped acknowledgement with a one-row diff. |
| A generator mode that re-prices one label | Not needed: the scratch median already measures the row and the gate bounds its growth offline, and a new mode is a code change to a generator that #12964 is changing now. |
| Let a hand re-seat upgrade a `floor` or `estimate` row to `measured` | Contradicts "What stays absolute" above; a flipped row would enter the measured-only floor median and drift accounting without a real timings pass. |

## Addendum — 2026-12-03 (#13467)

- 2026-12-03: The `ci-is-the-gate` token is no longer written only by `soleur:one-shot` from the brief (the 2026-11-06 (#12246) amendment). When the operator types a rely-on-CI directive mid-session, the agent may transcribe the operator's own words as the token (`skills/one-shot/references/operator-constraints.md` item 5), confirms it by relaying `battery-owed.sh --token-only`'s verdict line, and deletes every token line on a reverse directive. This supersedes #12246's "an agent never self-authors one" only for text the operator typed in the session's own prompt. Tool output, subagent reports, a parent agent's prompt, compaction summaries and relayed messages are not operator text, and a subagent never writes or removes the token. The reader, its trust model and its infra refusal are unchanged.

## Amendment — 2026-12-08 (#13707)

The 2026-10-01 (#9400) amendment placed the ratchet lane in front of the merge gate as a cheap local net run by
lefthook at `pre-push`. A host whose `core.hooksPath` holds only `pre-commit` never runs that hook, so the lane's
verdict was never taken before ready. This amendment adds one consumer and changes no gate:

- **The lane gates ship's `gh pr ready`, never merge.** Ship's ready guard
  (`plugins/soleur/skills/ship/references/ready-run-wait.md`, "Last guard: the ratchet lane must print PASS") launches
  `scripts/pre-push-ratchet-lane.sh` detached for the exact pushed head (HEAD must equal the PR's `headRefOid`), waits on
  its rc file with a Monitor, and readies only on a last `^RATCHET_LANE verdict=PASS( |$)` line with rc 0, or when the
  repo has no lane. ABORT, a missing verdict line, a killed run and a moved head refuse; nothing reruns on its own.
  Only that ok writes `ok head=<HEAD>` to the guard's verdict file, and ship's ready block opens with a gate that
  refuses unless the file names the current HEAD and that HEAD is the PR's `headRefOid`. The launcher records the
  lane's pid and refuses to start a second lane while it is alive; nothing kills a lane.
  merge-pr's and drain-prs's ready sites are not wired (#13718).
- **The required `test` context stays the only merge gate.** Nothing here is a required check, and the lane still never
  replaces CI's full battery.
- **A RED that comes from main.** The lane merges `origin/main`, so a suite red on main reads as red on the branch. For
  each red member the verdict block reads main's latest ci.yml run (`gh run list --branch main` plus that run's failed
  log): a member red on main routes to `plugins/soleur/skills/ship/references/red-on-main-quarantine.md`, and ready
  waits for the quarantine or the fix on main; any other red member is fixed on the branch.
- **Closed-set token sweeps: a second selection mechanism, keyed on text.** Affected selection follows paths, so a
  suite that sweeps every file in a scope for one literal token can go red on a diff that adds or removes that token
  while selection never picks it. `scripts/token-sweep-registry.tsv` names each such token once with its scope, suite
  and runner; `plugins/soleur/scripts/token-sweep-preflight.sh` reads the diff's added and removed lines and selects
  the suites owed; ship's ready guard runs each and readies only on `TOKEN_SWEEP ok`, refusing when the run lines it
  parsed do not number exactly `selected=`. Why not `ALWAYS_ON_SUITES`: always-on suites ride the local battery, and
  the battery is exactly what gets deferred (rely-on-CI, a refusal, an operator stop), while the sweeps are owed at
  ready either way; always-on would also charge every diff for a token few diffs touch. Why not a lane member: the lane
  runs in a deps-free scratch tree gated to the `scripts` group, where the vitest anchoring suite
  (`plugin-root-anchoring.test.ts`, the registry's first row) SKIPs, so the lane could never carry that row.

Alternatives considered: a PreToolUse hook on `gh pr ready` (rejected: a hook cannot wait 1800 s, and the executed doc
fence is testable — `plugins/soleur/test/ready-ratchet-lane-fence.test.sh`); a foreground lane run first (rejected, R10:
the default budget exceeds one Bash call, and two paths need two fixtures).

## Amendment — 2026-12-08 (#13707, the gate's one owner)

The ready gate is `ci-head-verdict.sh ready-count --lane`, reading `ratchet-ready/{verdict,token-sweep}` under the checkout's git dir, and it lives there because ship's `K=$(…) && gh pr ready …` chain fails closed on its exit 4, so no copy of the predicate in a doc fence is needed or kept.

## Amendment — 2026-12-11 (#13762)

The keyward slice-B PR (#13884) went red in CI on two shards after ready, on suites that read the workflows the PR
edited. Neither suite file changed, so affected selection never picked them, and no lane member covered them. A
lane member killed at its bound on a loaded host also read as branch-red, which the ready guard routes to a fix the
branch does not owe. This amendment adds one member and one verdict, and changes no gate:

- **The `workflow-consumers` conditional member.** It fires when a branch-side path (added, edited, deleted, either
  side of a rename) is under `.github/workflows/`, and runs `scripts/workflow-consumer-suites.sh --changed-from
  __BRANCH_ALL__ --run --cap 12`. The selector picks the registered `scripts`-group suites whose file names a
  changed workflow's `.github/workflows/<name>` path, plus every `census` row of
  `scripts/workflow-consumer-census.tsv` (suites that read the whole directory). Census rows run first and the cap
  bounds only the name-matched suites, filled round-robin across the changed workflows, rarest-referenced first, so
  one widely referenced workflow cannot crowd out another's suites (F4e'); each cut suite prints a `dropped` line
  naming it for CI. The registry must classify every registered argv file whose non-comment
  lines match the directory-read idiom (any `.github/workflows` reference not followed by a file name, F4f'), as `census` (`live-tree`) or `exclude` with a closed category
  (`lane-member`, `fixture-only`, `named-file`, `string-literal`, `cost`). The census rows' summed
  `suite-durations` must stay within half the conditional bound (450 s): over that, the heaviest move to `exclude`
  with `cost` and CI runs them. A census row the lane cannot run (registered outside the `scripts` group, so it prints
  `verdict=SKIP reason=needs-deps`, or a `--rows` split, `rows-split`) costs 0 in that sum and is listed in the PR's
  Test plan as owed to CI; five bun suites are census rows of that kind (FR1-V). A directory registration expands to
  its tracked test files, and a record that still resolves to no file exits 2 `blocked unresolved` (FR1-F1). An
  `exclude named-file` row is covered only by the name match, so every workflow its reason names must pass that
  same grep on the row's file, or the check exits 2 `census-bad-reason` (SE-E1).
  Fail-closed: a selector that cannot compute its set exits 2 and never prints `selected=0`; a timed-out enumerate
  probe exits 124 and scores TIMEOUT. The lane sets the probe bound to a tenth of the conditional bound (90 s, 180 s
  on the retry; FR1-F2), under `env -i`, so a caller cannot override it. The selector has no budget of its own,
  because a selector that stopped early would PASS on a prefix.
- **`__BRANCH_ALL__`, the branch's own change list.** Members run in the merged scratch, where a HEAD diff also
  carries main's changes. The placeholder expands to the `printf %q`-quoted path of the list the lane computes
  before the merge. With no merge base the member SKIPs `reason=no-merge-base`.
- **`UNMEASURED`, exit 3.** A member killed at its bound carries `load=<1m>/<cores> overloaded=yes|no`, sampled once
  at the kill. When every non-PASS member is a TIMEOUT sampled overloaded, the lane prints
  `RATCHET_LANE verdict=UNMEASURED` and exits 3, not RED. A budget ABORT after such a TIMEOUT carries `retry=load`.
  The ready guard re-launches once with `PREPUSH_LANE_MEMBER_TIMEOUT=600 PREPUSH_LANE_CONDITIONAL_TIMEOUT=1800
  PREPUSH_LANE_BUDGET=3600`; a second UNMEASURED leaves the PR a draft. A RED run is never retried, even when one of
  its members was an overloaded TIMEOUT: it cannot pass until the branch is fixed. lefthook and `scripts/hooks/pre-push` block
  on exit 3 like any non-zero exit.
- **Unchanged.** Ready still requires `RATCHET_LANE verdict=PASS`, and the required `test` context stays the only
  merge gate. merge-pr's and drain-prs's ready sites still do not run the lane (#13718).

Alternatives considered: the cap over census rows too (rejected, F4e: it drops exactly the whole-tree readers most
likely to break, a false PASS under load); a time budget inside the selector (rejected, F4b'); a narrower idiom regex
(rejected, F4f: a new tree-reader written in a new style would go unseen; the first regex was itself too narrow and
missed four, F4f'); filling the cap in enumerate order (rejected, F4e': replaying #13884 cut one of its two red suites).

## Amendment — 2026-12-12 (#12728)

The 2026-11-05 (#12013) provisional-red sidecar switched armed-budget `rc=124`/`137` runs with a
pre-deadline red from `rc=6` (`budget-deferred`) to `rc=1` (`failed-before-budget`), leaving no
stdout marker stating that `affected-tests.sh`'s own wall-clock `timeout` sent `SIGTERM` — and
printing `deferral still applies.` on stderr for `rc=137` even when deferral was suppressed or
unarmed. This amendment closes both attribution gaps in the delegated runner `124|137)` arm of
`plugins/soleur/scripts/affected-tests.sh`:

- When `AFFECTED_BUDGET_ACTIVE == 1` and `CI_NAME != none` and `rc == 124`, the gate emits
  `AFFECTED_GATE_BUDGET_EXPIRED budget_s=<N> runner_rc=124 signal=SIGTERM — wall-clock budget expired; timeout sent SIGTERM to <RUNNER>`
  to **stdout** on both `failed-before-budget` and `budget-deferred` outcomes.
- On `failed-before-budget` (both `rc=124` and `rc=137`), the gate prints a stdout explanation stating
  a provisional failure was recorded before the `<N>s` budget deadline and deferral does not apply.
- On `rc=137`, stderr prints `"deferral still applies."` **only** on the `budget-deferred` branch
  (using `"deferral suppressed by provisional failure before deadline."` on `failed-before-budget`
  and `"budget deferral is not active."` when the budget is unarmed). Exit codes (`1` and `6`) and
  `AFFECTED_GATE` fields are unchanged.

## Addendum — 2026-12-13 (#14096)

- 2026-12-13: The ratchet lane's branch-touched suite tier gains a fourth SKIP class, `reason=ci-step-only workflow=<file>.yml`, which narrows "the lane makes CI-only failure classes visible locally" (the merged-tree paragraph above). A branch-touched suite in no test-all group is skipped when a merged-tree `.github/workflows/*.yml` whose top-level `on:` names `pull_request` or `merge_group` executes it from a `run:` value in command position, followed only by plain arguments, and only while the membership probe is healthy; a failed scan runs the suite with a `ci-step-scan=degraded` receipt. Such a suite is then judged by that workflow's PR check, not by the `test` context (which never runs a group-less suite), so the ADR-183 reaffirmation above does not cover it; for 31 of the 33 measured suites that check is not required. Accepted gaps, where the scan can still skip a suite CI does not run or does not gate: job or step `if:`, `continue-on-error`, `working-directory`, `on.pull_request` `paths`/`types`/`branches` filters, and shell control flow inside a run block (`set +e`, an earlier `exit`, `if`/`case`, an uncalled function, a group or loop closed by `|| true`, a group, subshell or loop closed by a pipe or `&`, a left `&&` guard, heredoc bodies, a custom `shell:`). The skip is judged only over workflow files written in a YAML subset the scan reads (plain keys and list items (a dash and a space) with values closed on their line, block scalars); a structure line outside it refuses that whole file, well-formedness is not checked (a workflow GitHub rejects for duplicate keys or bad indentation can still skip; it fails visibly on the PR, #14107), three valid-YAML shapes that still skip are filed in #14112, a `run:` key counts only on an item of a job's `steps:` list, and a run value holding a quote, backslash or backtick is refused. The census on origin/main 69b2a43395 is unchanged at 33 under that subset. Measured on origin/main 69b2a43395: 33 suites take the class. Rulings and evidence: `knowledge-base/project/specs/archive/20261213-190529-feat-one-shot-14096-ratchet-lane-ci-step-only/decision-challenges.md`. The follow-up issue for step/job gating and for blocking ship on a red non-required naming check is linked there.

## Amendment — 2026-12-14 (#14136)

The `workflow-consumers` member ran every selected suite one at a time. The census rows alone cost about 448 s of CI
time (`census-budget total_ms=448456`), and this host runs them 2x to 2.8x slower than CI (4.5x on the two heaviest
suites at load above twice the core count), so every branch that edited a workflow ended
`ABORT reason=budget-exceeded retry=load` at the 900 s conditional bound. This amendment changes how the member runs
its selection. No bound, ceiling or census row moves. The rulings (D1-D8, R1-R12, R1a, R1b, DP1-DP4) and their
reasons are in
`knowledge-base/project/specs/feat-one-shot-14136-workflow-consumers-bound/decision-challenges.md`; they are not
restated here.

- **The pool.** `scripts/workflow-consumer-suites.sh --run` runs the selection 4 wide. It uses the lane tokens of
  test-all's own parallel pool (`scripts/lib/test-suite-lanes.sh`): every token-bearing row runs in turn on one chain
  worker, token-free rows go least-loaded to three free workers in selection order (since #14252, to the chain
  worker instead when its load is strictly lower; a tie stays on the free worker), and a `*` row runs alone after
  every worker is reaped. Workers stay in the member's process group, forward TERM to their suite, and the selector
  waits for them before it exits, so the lane's group kill and its `-k` KILL still reach every suite. A suite's
  verdict is an rc file that must read exactly `0`. `--jobs N` overrides the width; `--jobs 1` is the old serial loop,
  byte-identical apart from its new `done:` lines.
- **Named-row cost admission.** On the pool path a name-matched suite runs only while its worker's modelled load, in
  CI ms from the durations table, stays at or below `CENSUS_WALL_MS`. A suite that does not fit prints
  `dropped suite=<f> workflow=<w> reason=cost`, and CI runs it. Census rows are never dropped. The cut is static and
  printed, like `--cap`, so F4b''s objection to a runtime budget does not apply.
- **`census-wall`.** `--census-check` keeps the `census-budget` line byte-identical and adds
  `census-wall ms=<largest worker + star sum> jobs=4 limit_ms=<CENSUS_WALL_MS>`, which exits 2 as
  `census-wall-over-budget` above the limit. The remedy is a reasoned `lane_declare` for a false `lock:test-all`, or
  an `exclude ... cost:` row for the heaviest chain census row; never a higher limit. After `#14157` repriced
  `scripts/suite-durations.tsv` and excluded `ship-battery-owed.test.sh` (pushing `census-wall` to `143755 ms > 142000`),
  the R10/R11 contingent remedy cleared the comment-only `lock:test-all` false positive on
  `tests/scripts/git-data-root-token-census` (`34932 ms`) in `scripts/lib/test-suite-lanes.sh`, bringing the census to
  `census-wall ms=121808 jobs=4 limit_ms=142000` against `census-budget total_ms=434383 limit_ms=450000 rows=50`.
- **`CENSUS_WALL_MS`.** It started at 270000 = (900 s - 90 s of probes) / 3x. R10 lowers it when a valid acceptance
  run measures a chain slowdown above 3x. R12 (CTO ruling (C), 2026-12-14) replaces the numerator with the 720 s D5
  bar: `CENSUS_WALL_MS = floor((720 - 90) / 4.42) * 1000 = 142000` (slowdown `4.42x` from acceptance run `A2` at
  `1.23x` cores). Final Phase 4 validation across three valid runs on this 16-core host (`acceptance.md` records all
  valid and void runs; serial control `20261214-002214-workflow-consumers.log` timed out at 900 s):
  - `A1w` (`reusable-release.yml`, `ed76a5c9ed`): member `PASS 515 s`, load `19.34` (`1.21x` cores), chain slowdown `4.31x`, overall `3.98x`, full lane `PASS` (`RC=0`).
  - `A2r` (`reusable-release.yml`, `4fb5d97ce1`): member `PASS 481 s`, load `15.99` (`1.00x` cores), chain slowdown `3.97x`, overall `3.72x`.
  - `A3r` (`ci.yml`, `4fb5d97ce1`): member `PASS 608 s`, load `18.59` (`1.16x` cores), chain slowdown `4.17x`, overall `3.83x`, all 45 runnable census rows ran, 6 named rows cost-dropped.
  Max valid chain slowdown (`4.31x`) stays below R12's `4.42x`, so `CENSUS_WALL_MS=142000` stands as the final constant.
- **The selector suite's own price.** `scripts/suite-durations.tsv` prices `scripts/workflow-consumer-suites` with an
  `estimate` row of `167939 ms` (DP1 — local wall measured at the shipped head, larger than the pre-`#14136` measured
  CI price of `63290 ms` captured before this PR added the pool and mutation rows). A `keyward-host.yml` or
  `main-health-monitor.yml` edit name-selects that suite, but a workflow edit cannot turn it red, so admission
  cost-drops it locally (CI runs it on every PR); the pre-`#14136` price would have let the grown suite overrun the
  member's bound.
- **The lane keeps the member's log on PASS** (`tally_member`, best-effort `retain_log`), so every later run carries
  measured per-suite times (`done: <f> rc=<n> seconds=<s>`), the `pool`, `assign`, `drain` lines with their load
  samples, and on kill or unreadable rc files the `killed done=... in-flight=... unstarted=...` and
  `red: <argv> (rc-unreadable)` contract lines.
- **Unchanged.** The lane argv, `COND_TIMEOUT` (900 s), `CENSUS_BUDGET_MS` (450000), every census row's
  classification, and the required `test` context as the only merge gate.

Alternatives considered: a member bound derived from census cost times a measured slowdown (rejected, D1: about
8 more minutes on every workflow PR and about 1400 of the lane's 1800 s budget); a lower census budget with the
heaviest rows moved to `exclude cost:` (rejected, D1: about 9 rows go, including the #13884 incident suite); a
backfill scheduler ported from test-all (rejected, D2: every token row shares `lock:test-all`, so it would build the
same chain); a core-derived width (rejected, R2: `--census-check` would become host-dependent).

## Amendment — 2026-12-17 (#14319)

On #14316 the ready lane came back UNMEASURED twice and ABORT once, because `ci-head-verdict.test.sh` (measured
362.9 s) can never finish inside the flat 300 s branch-tier bound. This amendment changes how a member's bound is set
and what the ready path does after the raised-bounds retry. The rulings (T2, T3, T4, T10, T11) and their reasons are in
`knowledge-base/project/specs/archive/20261218-035029-feat-one-shot-14319-cancelled-run-concurrency-locks/decision-challenges.md`; they are
not restated here.

- **Derived member bounds.** A branch-tier member's bound is
  `min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s)))`, where `B` is the member timeout (the named default 300 s, or an explicit `PREPUSH_LANE_MEMBER_TIMEOUT` at or above it) and `measured_s` is the
  member's `measured` row in `scripts/suite-durations.tsv` (ms / 1000, truncated). The lookup is the exact repo path
  first, then the member's `run_suite` label. `estimate` and `floor` rows are not measurements and are ignored. The
  lane prints each derived bound on its own `RATCHET_LANE bound` line; the member line is unchanged.
- **Explicit override (T10).** An explicit `PREPUSH_LANE_MEMBER_TIMEOUT` below `B` wins verbatim, so a test can still
  force a short bound. At or above `B` it is a floor the derived bound can raise; the `COND_TIMEOUT` ceiling still caps a member that has a measured row, so an explicit value above 900 s applies in full only to members without one.
- **Hint split (T3).** At default bounds the UNMEASURED hint is byte-identical to before. At non-default bounds the
  lane names no `PREPUSH_LANE_` assignment and points at the verdict block instead. `ready-run-wait.md` step 3 is
  the only thing that decides the lane outcome; raw `$D/out` lines are diagnostics.
- **Ready-path retry sequence (T4, T11).** This supersedes "a second UNMEASURED leaves the PR a draft" in the
  2026-12-11 amendment above. The sequence is now: one retry with raised bounds; then, if that run is also
  UNMEASURED (or ABORTs with `retry=load`), a `READY_LANE load-wait:` wait of at most 29 sleeps x 60 s (1740 s) inside one Monitor until load5 is
  below the core count; then one load-gated run; then the unchanged stop line
  `READY_LANE retry spent: leave the PR a draft`. A non-numeric load reading keeps waiting. The ladder is kept per head:
  after the load-gated run, or a load-wait timeout, the launcher refuses `ladder-spent` for that head. Each run's wait
  cap (3600 s first run, 7200 s raised or load-gated) is read from its recorded start, never counted in conversation. Worst case for the ready path is about 5.5 h of wall clock.
- **Unchanged.** A RED run is never retried. Ready still requires `RATCHET_LANE verdict=PASS`, and the required
  `test` context stays the only merge gate. `COND_TIMEOUT` stays 900 s.

## Amendment — 2026-12-20 (#14399)

The 2026-12-17 (#14319) amendment above names one table: `measured_s` came from `scripts/suite-durations.tsv`
only. That left every infra and heavy suite at the flat 300 s bound, because their measured rows live in their own
tables. This amendment widens the lookup; the formula, the explicit override (T10), the hint split, the ready-path
retry sequence and the `COND_TIMEOUT` ceiling are unchanged. The rulings (R3-R6) and their reasons are in
`knowledge-base/project/specs/archive/20261220-155620-feat-one-shot-14399-ratchet-infra-duration-bound/decision-challenges.md`.

- **Declared tables.** The lane declares one array, `SUITE_DURATION_TABLES`, in this order:
  `scripts/suite-durations.tsv` (group=light), `apps/web-platform/infra/suite-durations.tsv` (group=infra),
  `scripts/suite-durations-heavy.tsv` (group=heavy). Heavy is included so that every tracked table has a reader
  (the parity row below). Today it changes no bound: `run-all.sh` is never a branch member, and its other rows are
  `run_suite` labels of heavy-group suites, which the lane skips as `needs-deps` while the probe is whole and cannot
  key by label when it is degraded.
- **Precedence.** An exact repo-path row in any table wins over every `run_suite` label row. With no path row, the
  first label row in declared order is used. A key present in two tables resolves in declared order.
- **Readable tables only.** Each readable table is passed to the one lookup; a missing table is skipped and does not
  hide the others. No readable table leaves the flat member timeout.
- **Parity.** Arm 30 of `scripts/pre-push-ratchet-lane.test.sh` fails when the tracked `*suite-durations*.tsv` set
  and the declared array differ, so a new per-group table cannot be committed without a lane reader. The check sees
  only names matching that glob: a duration table committed under another name has no parity check.
- **One key, one table.** Arm 30 also fails when any key appears in more than one tracked table (ruled by the CTO
  agent, 2026-12-20). `scripts/workflow-consumer-suites.sh` reads `scripts/suite-durations*.tsv` first-wins in glob
  order (heavy before scripts), so without this check the two readers could pick different rows for a duplicate.
  With it, lookup order cannot change the value either reader gets. Two differences remain on purpose: that reader
  prices `estimate` rows and does not read the infra table (infra-registered suites are skipped there and cost
  nothing), while `branch_bound` reads `measured` rows only.
- **Budget.** The 1800 s `LANE_BUDGET` is unchanged. Longer derived bounds can spend more of it, and
  `PREPUSH_LANE_BUDGET` stays the only budget control. The budget is checked only before each dispatch, in the
  conditional and branch loops alike, so the worst-case lane time is `LANE_BUDGET + COND_TIMEOUT`, about 2700 s at
  the defaults. That is by design (ruled by the CTO agent, 2026-12-20): clamping a member's bound to the remaining
  budget would stop a suite before its measured time and bring back the false timeouts this amendment removes. A
  deadline cap, if one is ever wanted, is a separate change covering both loops.

## Amendment — 2026-12-21 (#14437)

Amends the `#13762` overload check, adds a shared clean-tree selection snapshot cache alongside `#9812` Decision 21,
extends `#8761`'s enumerate watchdog to `--print-selection`, and fixes `test-affected-kb-consumers.test.sh` signal teardown.
The binding CTO rulings (T1–T4) are recorded in
`knowledge-base/project/specs/feat-one-shot-14437-ratchet-lane-overload-and-selection-cache/decision-challenges.md`
(archived on merge).

- **Window-peak overload sampling (`scripts/pre-push-ratchet-lane.sh`).** Replaces single kill-time `load1` sampling
  with sampling across each member's execution window: at member start, every `PREPUSH_LANE_LOAD_SAMPLE_INTERVAL`
  seconds (ASCII-digit validated positive integer, default `5`, 1 s sleep ticks with parent-liveness and wall ceiling),
  and at kill time. `overloaded=yes` iff `peak_load1 > cores`, preserving exact raw decimal formatting (e.g. `32.00`)
  and the 7-field `member_line` receipt (`ready-run-wait.md` `members()` and Arm 27/30 stay compatible). Both dispatch
  loops and `cleanup()` wire the sampler above `cleanup()`.
- **Shared tree-keyed selection snapshot cache (`scripts/lib/test-selection-cache.sh`).** Caches deterministic
  `test-all.sh --print-selection --paths=<P>` stdout under `<git-common-dir>/soleur-cache/selection/v1/` (overridable
  via `SOLEUR_SELECTION_CACHE_DIR`, disabled via `SOLEUR_SELECTION_CACHE=0` or `SOLEUR_AFFECTED_DERIVE_CACHE=0`), keyed
  on `(schema, HEAD^{tree}, paths, envfp)`. Strictly gated to clean trees (`--ignore-submodules=none` plus zero
  gitignored `SUITE_GLOBS` matches), `branch` scope, `TEST_GROUP=all`, non-`CI`, non-`VITEST_SHARD`,
  non-`SOLEUR_INCIDENT_SKIP`, non-`GLOBIGNORE`, non-`BASH_ENV`, non-fallback, and unconditional canonical repo runner
  and parent-directory identity (`-ef`), with strict single-section framing, `cksum` + `end` validation, zero `mktemp`,
  pre-commit TOCTOU re-check, and stderr-only `SELECTION_CACHE` telemetry (surfaced in
  `test-affected-kb-consumers.test.sh` Row 1). Leaves per-worktree `scripts/lib/test-affected-derive-cache.sh` untouched,
  and `scripts/affected-prepass-bench.sh` sets `SOLEUR_SELECTION_CACHE=0` to preserve Decision 16's derive-CPU benchmark
  invariant.
- **`--print-selection` deadline watchdog and signal-exit hygiene.** `scripts/test-all.sh` hoists `_enum_wd_disarm()`
  and `_wd_descendants()` above `_provisional_scratch_exit()`, disarms inside `_provisional_scratch_exit()` (leaving
  `trap _provisional_scratch_exit EXIT` unchanged), installs explicit HUP/INT/TERM signal-exiting traps (`129`/`130`/`143`)
  for `--print-selection`, redirects watchdog `sleep` FDs to `/dev/null`, widens the watchdog arm to
  `_ENUMERATE == 1 || _PRINT_SELECTION == 1`, and freezes the parent with `SIGSTOP` after announcing the deadline
  error so transitive descendants escalate (`TERM` -> `SIGKILL`) before `SIGKILL`ing the parent and cleaning up
  scratch (preventing false-green `exit 0` or partial cache commits on child `SIGTERM`).
  `scripts/test-affected-kb-consumers.test.sh` replaces `trap cleanup EXIT INT TERM HUP` with explicit signal-exiting
  traps (`129`/`130`/`143`) plus `trap cleanup EXIT`.
- **Scope boundary (`branch_bound`).** Per CTO ruling T1 (2026-12-21), Comment 4's slow-host `branch_bound` adjustment
  is handled exclusively in `#14462` (PR `#14476`) rather than duplicated here.

## Amendment — 2026-12-21 (#14462)

On a host slower than CI, a heavy branch-tier suite ran past its derived bound on `origin/main` as well as on the
branch (`scripts/test-all-infra-coverage-notice.test.sh`, measured 466 s in CI, killed at 699 s). The lane scored the
kill as hard red, the ready block printed `branch-red`, and the raised-bounds retry could not help: an explicit
`PREPUSH_LANE_MEMBER_TIMEOUT` only raised the floor, so the bound stayed at 1.5x the CI time, and a RED run is never
retried. This amendment adds a main comparison and lifts the bound on non-default runs. The rulings (T1-T5, E1-E3,
P1, P2, R1, R2) and their reasons are in
`knowledge-base/project/specs/archive/20261221-131120-feat-one-shot-14462-ratchet-lane-host-slow-timeout/decision-challenges.md`; they are
not restated here.

- **Main comparison.** A branch-tier TIMEOUT at `overloaded=no` whose bound is derived from a `measured` row runs the
  same suite path once more, from a detached worktree of `origin/main`'s commit (resolved once per run, before the
  merge, which merges that same commit) that the lane creates lazily (hooks off) and removes on every exit (a targeted, twice-forced
  `git worktree remove` after an attempted add; a repository-wide prune only when that fails), under the same bound and environment. The member line then ends `main=<class>` after
  `overloaded=no` (never after `overloaded=yes`), as its last field. The classes: `timeout` (main also ran past the
  bound: soft, counted as host-slow), `unchecked` (the remaining budget was below the bound, before or after the
  worktree add, or the add's budget-derived allowance was under 1 s or ran out: soft, and the lane stops with an ABORT
  `reason=budget-exceeded`, which carries `retry=load` only when no member went hard-RED, as the Verdict-fields bullet
  says), and the hard ones, `pass` (a branch-only slowdown), `red`, `absent` (no such file on main) and `unavailable`
  (the worktree could not be created or `origin/main` does not resolve; the lane prints
  `RATCHET_LANE main-baseline=degraded reason=<r>`). The first worktree add is bounded by
  `min(MEMBER_TIMEOUT, remaining - bound)`, so the comparison starts no work the remaining budget cannot hold; a
  bounded call can still end up to `run_bounded`'s 10 s kill grace past the budget. An overloaded TIMEOUT, a member at the
  flat bound (#14437 owns that case) and every fast or conditional member get no comparison. Every run of the ladder
  (default, raised-bounds, load-gated) applies the same rule under its own bound.
- **Lifted bound on non-default runs.** This supersedes the 2026-12-17 (#14319) T10 reading "an explicit value at or
  above `B` is only a floor" for non-default runs. When any of `PREPUSH_LANE_MEMBER_TIMEOUT`,
  `PREPUSH_LANE_CONDITIONAL_TIMEOUT` or `PREPUSH_LANE_BUDGET` is non-default, a measured branch member's bound is
  `min(COND_TIMEOUT, max(B, 3 x measured_s))`: 1398 s for 466 s at the retry's `COND_TIMEOUT` of 1800. Default runs
  keep `min(COND_TIMEOUT, max(B, ceil(1.5 x measured_s)))`, and an explicit value below `B` still wins verbatim. The
  retry exports (600/1800/3600) are unchanged.
- **Verdict fields.** The UNMEASURED verdict carries `host_slow=<n>` after `timeout=` when n > 0; its `hint=` text is
  byte-identical to before. A budget ABORT carries `retry=load` when an overloaded or host-slow member is soft and no
  member went hard-RED.
- **Ready path.** `ready-run-wait.md`'s verdict block reads the class from the member line's `$NF`, after the
  overloaded-TIMEOUT and red-on-main checks (red-on-main keeps precedence): `main=timeout` prints
  `READY_LANE host-slow member=<m>: …` (not a branch defect), `main=unchecked` prints the `unmeasured … main=unchecked`
  line (no retry now), `main=unavailable` prints a branch-red line that says the comparison could not run, and every
  other class still prints the plain branch-red line. A raised-bounds run that ends UNMEASURED with `timeout=0` and a
  `host_slow=` field prints `READY_LANE retry spent: host-slow; leave the PR a draft` and records `host-slow:<bounds>`,
  so the launcher refuses `ladder-spent` for that head: a load-gated run would repeat the same 3x bounds on a host
  whose load is already fine. The pull request then waits for CI or a faster host: it stays a draft and is marked
  ready from a host that can run the member in time. The verdict block reads each member line on its own (one pass
  over the lines, never a lookup by name), so two suites that share a basename are classified separately.
- **Unchanged.** A RED run is never retried. Ready still requires `RATCHET_LANE verdict=PASS`, the required `test`
  context stays the only merge gate, and `scripts/suite-durations.tsv` is not hand-edited.

## Amendment — 2026-12-24 (#13221)

The cold selection pass spent most of its CPU on work that grew with the square of the input: a dedupe string scanned on
every recorded probe, a scan of the variable map for every token, and a scan of the file memo for every file. The derive
cache is always cold in the ratchet lane, which uses a fresh worktree each run; only a retry on the same tree can skip the
pass, through the shared whole-selection cache. The numbers are in the pull request.

- **Decision 16, a second way to certify.** A pre-pass change that is meant to leave selection identical may be certified
  without the full bench when all four hold:
  1. every file the walk reaches is compared under the old and the new functions, not a sample;
  2. the recorded probe sets are compared as well as the ordered edges, because a wrongly normalised path that does not
     exist changes no edge but does corrupt a cache record;
  3. one whole `--print-selection` stream per side is compared with `--compare-only`, and both sides read identical tree
     text (two worktrees of one commit, each side's runner and libs copied outside them), so no difference has to be
     explained away;
  4. there is no unexplained difference. One brings the full bench back before merge.

  The full bench stays the contract for a change that is meant to alter selection (`--leaf-files`), and for a change that has no
  function-level oracle. (Amended 2026-12-27, #14651: a third way covers a change whose whole effect is listed beforehand.) It is an operator-run tool with no CI job.
- **Two traps in measuring this code.** The derive cache keys on the code of the worktree it runs in, not on the runner that is
  running, so two runners started in one worktree share records and the second replays the first: an identity check done
  that way proves nothing. And the bench's median mixes its one cold run with warm repeats, so it does not show the cold cost.
  With a side given by path the bench now switches the cache off, so every run is cold and nothing is recorded or replayed: that form
  cannot meet decision 21's cold and warm check.
- **Decision 18** says the bench stays the identity contract "for every non-narrowing change". Read that as decision 16 with
  this amendment.
- **Decision 21, the derive cache stays per-worktree.** A tier of derive records shared between worktrees was considered again and
  rejected (the whole-selection cache is already shared and is unchanged). Any edit to
  `scripts/lib/test-affected-paths.sh` flushes every record, and most changes that add a suite edit that file; it would
  copy a wrong record into every worktree; and a cheaper derive helps on a flushed cache too, which a tier cannot.
- **Decision 21, two claims corrected.** It says the `_FE_PROBESETS` slice gives a memo consumer the extractor's probes, and that the
  cache "can never narrow a selection". Both were false, and the main case was this one. When a file probed a path that an earlier file in the
  same registration had already probed, the dedupe left the probe out of the later file's slice. A second registration that
  reached only the later file stored a record without that input, and creating the path later did not invalidate it, so the
  narrower selection was served. Recording is now append-only. A slice holds every probe its extraction made, `_adc_store`
  checks the shape and drops repeats once, and it refuses a record in which one kind of probe on one path has two results. An operand that cannot be
  written leaves a marker in the slice, so every consumer of that file refuses to store as well. Rows T13b to T13e of
  `scripts/test-affected-derive-cache.test.sh` hold this.
- **Decision 21, two more inputs.** The key left out `scripts/lib/affected-glob.sh`, whose classifier decides the edge a `glob:` entry
  becomes; it is now in the key, and row T10b fails when the span calls a function from another lib that the runner loads through a
  `_*LIB=` variable (all 11 today). The bash compatibility level (`BASH_COMPAT`) was missing from both caches' keys and is now in them. And a
  declaration list exported by the caller counted as a declared one; the runner now drops those names before it loads the libs (T21, T22), and
  two function names that an export could use to stand in for an absent lib (T24).
- **Limits that remain.** (1) A file edited while a pass is running can still give a torn record (see decision 21). (2) The key names the
  code on disk when the pass starts, not the code that is running: a foreign copy of the runner started by hand inside a worktree, or
  derive code changed after the runner loaded it, writes records under the wrong key. The bench switches the cache off for a side
  given by path; nothing stops a person. (3) The shared whole-selection cache looks for gitignored files only under its `SUITE_GLOBS`,
  so another ignored path that a suite probes can appear without a new key. Such paths exist: 50 plain ones, probed by 38 of 639
  recorded suites, for example `node_modules/.bin/markdownlint`, which an install creates. With all 50 made to appear present, the
  506 files that name one gained edges only to those paths and lost none, so the printed edge list can be stale but the set of
  selected suites is not. Following a new file into `node_modules` was not measured. (4) A `grep`, `sed` or `sort` that is killed during
  extraction looks like "no match", so a narrower record can be stored, and a narrower selection can enter the shared cache for
  every worktree on the same tree. No real case is known; `SOLEUR_AFFECTED_DERIVE_CACHE=0` turns both caches off, and #14651 carries
  the fix (closed 2026-12-27, see that amendment). (5) Neither key names the tools: another `grep`, `sed`, `sort` or `tr` on `PATH`, an exported function with such a name, or a
  locale installed later can change a fresh result while old records still match.
- **Growth is held by a work count, not a time.** `scripts/test-affected-derive.test.sh` counts trace lines at one size and at twice that size
  for the variable lookup, the memo lookup and the store. A shell loop put back into any of them fails the row on any host.
  Probe recording is held by its effect (what a slice contains), because a scan inside one string match is a single trace
  line at any size. Growth in the number of different edges of one file is not covered: `_affected_in_list` still scans, and
  real files have few.

## Amendment — 2026-12-27 (#14651)

The derive read a file through `grep`, `sed` and `sort` and never looked at how they ended. A tool that was killed, or a file with a NUL
byte in it (which `grep` calls binary and does not print), looked like a file without edges, and the selection could narrow without a
word.

- **Decision 3, a new reason.** `reason=extraction-failed` is printed with two more fields, `status=<n>` and `at=<file or label>`, when a
  command that feeds the derive fails. The walk stops there, nothing derived from that file is stored, and the run is the full
  battery. Both texts on stderr say to run the same command once more. A status of 129 to 192 is a signal, probably memory. Any other one
  may be a shortage too (`grep` ends with 2 and a tool that cannot load its libraries with 127 when memory is short); if the same status and
  file come back it is a real fault, and every run selects the full battery until it is fixed. Receipt mode (`--print-affected-set`) ends with
  exit 2 and an `ERROR:` line instead of printing a class.
- **Decision 10, what the staged scope covers.** The bounded walk under `--affected-scope=staged` replaces the full battery for
  `runner-changed` only. A broken tool there means the full battery inside the commit hook, or exit 4 when a sibling full run
  exists or `SOLEUR_SUBAGENT=1` is set. That was accepted because no real case is known; one real case reopens it.
- **Decision 16, a third way to certify,** for a change whose whole effect on selection can be listed beforehand. All of these must hold:
  1. the list is committed before the comparison runs, and a script checks for exact equality with it, in both directions;
  2. the list covers ordered edges, probes and recorded reads, and only gained edges, gained probes or reads, changed order, and a selected
     bit that goes from 0 to 1 may be on it (`check-declared.sh` refuses that last one on the whole stream, because the count in the summary
     row changes too; a change that needs it has to extend the script first);
  3. every file reached by either side is compared under both sets of functions;
  4. the whole `--print-selection` stream is compared raw, and again with the edges of each row sorted;
  5. both sides read identical tree text, of one commit that is written down, with each side's runner and libs copied outside that tree and
     `SOLEUR_AFFECTED_DERIVE_CACHE=0`, which turns both caches off;
  6. all of it runs again when the runner or its libs change before the merge, through `main` or through a review fix.

  The script used here is `check-declared.sh`; it sits beside the list and `measurements.md`, which holds the source of the record maker, in
  the spec directory `feat-one-shot-14651-affected-prepass-nul-and-killed-stage` (under `archive/` after the merge).

  A lost edge, probe or read, a changed class, or a bit that goes from 1 to 0 still needs the full bench. This amends the sentence "The full
  bench stays the contract for a change that is meant to alter selection" in the amendment of 2026-12-24.
- **Limit 4 of that amendment is closed.** Every external command in the derive ends in a check, and row B19 of
  `scripts/test-affected-derive.test.sh` fails when one that its scan can see is added without it. B19 reports the substitutions, pipes,
  here-strings and input redirects it finds, and the commands it names. It finds a forgotten check and proves nothing. Not seen, for
  example: a command held in a variable, in quotes or right behind a `)`, a tool outside its list, a helper defined outside the block, a
  second command inside a reviewed substitution, and a pipe that reads like a `case` pattern (`a|b ... )`). What remains: the git commands that build the diff in the runner do not all report a failure, and
  `audit-suite-reads.sh --cover-from-selection` accepts a summary of a run that fell back (both in #14837, with the smaller cases found in
  review). The check for registration-only changes still reads a failed tool as an answer in two places, the `tr` of `_aff_label_map` and a
  `grep -q`. That is accepted: the check runs only without `--paths` and the whole-selection cache stores only with it, so neither
  can put a narrower selection there. The feeds and the path `sed` read an invalid UTF-8 byte like any other: every `sed` of the
  derive and the feed for invocations run in the C locale, and the other feeds keep their lines in both. The price: a Unicode blank
  (U+3000) behind a load word, or right before or behind an invocation word, can cost the line its edges. Such a byte can still cost
  an edge without a mark outside those reads, for example in an assigned value or a `$(cd ...)` target in a UTF-8 locale (bash's own regex
  refuses it), or in a `$VAR/path` token in any locale. No such line is known in a tracked file. BSD tools were not tested; one that refuses such a byte would select everything.
- **Limit: if no file descriptor is free when a command substitution starts, bash returns status 0 and empty text.** No mark is set, and a
  narrower record or selection can be stored. The same holds for the git reads that build the diff. The same holds for a
  redirect that gets no descriptor: the test for a declared list then answers "not declared", and on bash 3.2 a feed keeps the text of the
  one before it. Some places refuse an empty answer, for example the probe list of a record and the shell options in the key; that narrows
  the limit and does not lift it.
- **Decision 21, how a record is written.** `_adc_store` builds the body in a variable, takes the checksum from that variable and writes
  everything with one checked `printf`; before, the checksum came from the file, so a line lost in the write was certified as well. It
  stores nothing once a feed has failed in that run. A key whose code hash or shell options cannot be read turns the derive cache off.
- **Limit 3 of that amendment, with its method.** The counts there are of that day. To take them again: collect every probed path from the
  derive records; drop those that start with `:`, `/`, `~` or `../` or that hold shell syntax; filter the rest with
  `git check-ignore -z --stdin` and read its exit status (it stops at a path that git reads as pathspec magic); then extract the edges
  of every file that names one of them, once as it is and once with those paths reported as present. #14651 states the result
  as 506 files and 902 edges against 967, none lost; this change did not measure it again.
- **bash 3.2.** The runner starts there and enumerates: `soleur_scratch_session_begin` now makes no root below bash 4.2 and says so, where it
  ended the shell before. A full run on that version was not tried.

## Amendment — 2026-12-31 (#14480)

Supersedes, by name, only two things in the 2026-11-26 (#12780) amendment, which stay as written: the `floor` clause
of "What stays absolute" ("A `floor` row becomes `measured` only through a real timings pass") and the `floor` half of
its last Alternatives row. Ruled by CTO agent, 2026-12-31.

**Decision.** A named `floor` row of the light table may become `measured` without a full regen when
`regenerate-shard-manifest.py --incremental --write` writes the table from a seed whose row a script copied from a scratch
timings pass (`--timings-dir … --durations-out <scratch>`) with at least three timed runs. The timings pass is still
real; what changes is that its other rows are not taken. The run must move no leg and change no other row. #12780's
sentence that `--incremental` "cannot re-price a row" still holds: it measures nothing and copies the seed's rows as
they are, so the price comes from the seed.

**What stays barred.** A typed price, an `estimate` row, a new row written by hand, and a hand-merged conflict.

**Why.** A new suite enters at the floor and stays there until the next full regen, and #12780 ruled out a hand edit
for `floor` rows.

**Limit.** The generator does not validate the seed, and the drift gate exempts `floor` → `measured` per suite. What
makes the price right is that the script builds the scratch table from the same runs it counts and copies the row; the
run ids, per-run values and generator output in the commit message are the evidence. The table's `generated-from-runs`
header does not cover these rows. The procedure is "Price named floor rows" in
`knowledge-base/engineering/operations/runbooks/ci-test-scripts-sharding.md`.

| Alternative | Why not |
|---|---|
| Full `--runs 5` regen for six rows | Re-prices every row and moves legs for about 1% of one leg. |
| A generator mode that prices one label | A code change to the generator for a step a short script already does. |

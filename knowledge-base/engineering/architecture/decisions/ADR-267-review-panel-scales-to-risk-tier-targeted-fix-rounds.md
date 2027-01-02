---
title: Review panel scales to the declared risk tier; fix commits get targeted seats
status: active
date: 2026-10-01
issue: 9399
related: [9339, 9412]
related_adrs: [ADR-127, ADR-053, ADR-084]
tags: [review, one-shot, plan, panel-scaling, cost]
brand_survival_threshold: none
---

# ADR-267: Review panel scales to the declared risk tier; fix commits get targeted seats

## Context

The review skill ran a fixed 11+ seat panel on every diff regardless of blast radius. PR #9339 — a small disk-leak fix — incurred the full panel, then multiple fix rounds each re-incurring broad review, totalling ~8 CI cycles. Two structural gaps compounded the cost: (a) the `brand_survival_threshold` declared at plan time never reached the review phase, so review had no signal to scale by; (b) post-panel fix commits — measured as the least-audited surface in the pipeline — had no re-review contract at all, so they got either zero review or an ad-hoc full re-panel.

## Decision

1. **One tier enum, no new vocabulary.** Review resolves the plan's `brand_survival_threshold` enum (`none` / `single-user incident` / `aggregate pattern`; `undeclared` is a parse state, never emitted) in order: PR body → linked plan → `undeclared`. The resolution is fail-closed: a `SENSITIVE_PATH_RE` diff that is `undeclared` — or `none` without an explicit `reason:` scope-out — clamps to `single-user incident`, and sensitive diffs always carry `security-sentinel` (mirrors preflight Check 6). Review never spawns fewer seats than declared; an over-declared tier is reported as `tierMismatch`, not silently down-tiered.
2. **Panel scaling** (`references/risk-tier-and-fix-rounds.md` is the normative table; `review.workflow.js` implements `resolveTier`/`scaleAlwaysOn`; `plugins/soleur/test/review-tier-parity.test.ts` pins all three copies): at `none`, the three broad always-on seats {data-integrity, agent-native, performance} are trigger-gated on their path-map surfaces; the floor seats never shed. `single-user incident` adds `user-impact-reviewer`; `aggregate pattern` adds it plus `SKEPTICS=3` and the mandatory design-validity pass.
3. **One map, two consumers.** `skills/review/scripts/fix-round-seats.sh` is the single committed path→seat map: it defines both the `none`-tier trigger predicates AND the seat set for a post-panel fix round ({reporting seats} ∪ {path-mapped seats} ∪ {conditional seats}; `code-quality-analyst` floor on unmatched source; `--finding-seats` registry-validated). Targeted rounds are report-only, capped at two before escalating to the full panel, and end with exactly one verification pass; `soleur:one-shot` Step 5 invokes `soleur:review <PR> --fix-round` after resolver commits.
4. **Reporting.** Reviews announce `Tier: <v> (source: …)` and record seats spawned vs tier; `emit-review-trailer.sh --risk-tier` emits `Reviewed-Risk-Tier:` with NO consumer (the ADR-127 argument — the field is recorded because retrofitting a key already in main's history is the expensive part). A fix round attests `Reviewed-Fix-Round:`/`Reviewed-Fix-Range:` over the fix range only — never `Reviewed-Coverage:` (ship's gate reads that key for the branch). Findings are deduped across seats into a canonical-defect ledger before any fix dispatch.
5. **Plan-side.** `plan-issue-templates.md` gains a `**Threshold decision (challengeable):**` line making the threshold explicit and disputable; challenges route to the ADR-084 `decision-challenges.md` channel.

## Consequences

- `none`-tier code diffs spawn a smaller panel; cheap classes (lockfile-only, non-code) are unchanged.
- Fix commits now get deterministic re-review instead of none-or-everything; the two-round cap prevents a targeted-review treadmill.
- `resolve-pr-parallel` wiring is deferred (follow-up #9412); the trailer field has no consumer by design.
- Three copies of the contract (reference table, workflow gating, shell map) are pinned by `review-tier-parity.test.ts`; a fourth `SENSITIVE_PATH_RE`/`GDPR_PATH_RE` literal lives in `fix-round-seats.sh` and is byte-pinned to the canonical sources.

## Addendum — 2026-11-26 (TypeScript reviewer)

Decision 3's "one map, two consumers" understated the map's reach before this change: the workflow's `hasMigration`, `hasTests` and `antiSlop` mechanical predicates already copied its arms to choose main-panel conditional seats. The TypeScript reviewer makes that a named third consumer. `fix-round-seats.sh` gains a `TS_RE` arm (`.ts`/`.tsx`/`.mts`/`.cts`, `tsconfig*.json`) that adds `typescript-reviewer` without counting as an area arm, so TypeScript files keep the `code-quality-analyst` floor. `review/SKILL.md` conditional block 14 runs the map over the changed-file list to choose the seat, `review.workflow.js` mirrors the arm as `hasTypeScript`, and `review-tier-parity.test.ts` pins the copy byte-identical. The principle is unchanged: one committed path→seat map, every copy pinned. A consequence: unlike the Rails pair, which returns to fix rounds only through `--finding-seats`, `typescript-reviewer` re-spawns on every fix round that touches TypeScript.

## Addendum 2026-11-27: lens-only conditional seats

The workflow's `nextjs-react` dimension (from `soleur:nextjs-react`) is the first conditional seat
with neither an `agentType` nor a `deterministic` tool: a lens over the default agent, whose checklist
lives in the skill. It has no `SEAT_REGISTRY` row and no `fix-round-seats.sh` arm, so a `--fix-round`
does not re-run it (`--finding-seats nextjs-react` prints `unknown-seat`). Accepted for now: the seat
is advisory framework guidance, and a fix round still runs the path-mapped seats that own
correctness. Revisit if a second lens-only seat lands or a fix round misses a Next.js regression.

## Addendum 2026-12-08: CI-red reduced round

Decision 3 says a third needed round, and any fix made after the verification pass, escalates to the full class
panel over the cumulative fix diff. One exception now exists. A fix commit F that turns a red required check green
by deleting words from `.md` files takes a reduced round (one fresh verification seat plus the path-mapped seats)
when `skills/review/scripts/ci-red-reduced-eligible.sh --head <F>` prints `ci-red-reduced: eligible`. The script
anchors on the latest first-parent `Reviewed-Coverage: full` commit since the merge-base with `origin/main` (the
caller passes no panel sha), takes V as F's parent, and checks the CTO's bounds A1-A7 in one fixed order. The
caller runs `git fetch --quiet origin main` first, and a failed fetch means the full class panel: a stale
`origin/main` can put main's own `Reviewed-Coverage: full` commits inside the range and anchor on another PR's
panel. Only `eligible` with rc 0 allows the reduced round; any reason, rc 2, rc 124 or 127, no line or a missing
script means the full class panel. Every diff the script reads passes `--no-color --no-ext-diff --no-textconv
--text --no-relative`, and a changed path whose diff parses no hunk fails closed, so user diff config cannot
empty the diff the bounds read.

- **A1:** the word diff V..F adds no word, and every changed path has status `M`.
- **A2:** only `.md` paths, none under `SENSITIVE_PATH_RE` (a fifth byte-pinned copy), `docs/legal/`,
  `knowledge-base/legal/` or a test or fixture path; the test the fix names is byte-identical between the anchor
  and F.
- **A3:** no removed word is a prohibition word (`never not no nor none nothing neither only must unless except
  always without refuse refuses refused refusing deny denies denied denying block blocks blocked blocking forbid
  forbids forbade forbidden forbidding cannot`; inflected forms are listed, not stemmed, and `n't` reads as `not`);
  no changed line sits inside a fenced code block in V and every removed token is a plain word, else
  `ineligible:code-text` (ruling RV1: `!`, `||`, backticked code, flags, variables, paths and numbers are gate
  text, not prose); the verifier re-reads each sentence that lost words.
- **A4:** F closes no review finding (its subject does not end `(P1)`/`(P2)`/`(P3)`), every other first-parent
  commit since the anchor is covered by a `Reviewed-Fix-Round: full` or `escalated` attestation (a commit carrying
  `CI-Red-Fix:` only by an `escalated` one), every first-parent merge since the anchor only syncs `origin/main`
  (its other parents are ancestors of `origin/main` and `git diff-tree --cc` of it is empty), and at least one
  `escalated` attestation exists, so the reduced round never replaces the first escalation. The escalation
  precedent is #13111: a lead-verified third fix was stamped `full 4/4`, and the panel it owed then found two
  P1s by reading the whole cumulative range. Ruling RV4 therefore gives the escalation its own value,
  `emit-review-trailer.sh --fix-round --mode escalated` (`Reviewed-Fix-Round: escalated`; N/N keeps
  `escalated`, fewer seats derive `degraded`, none `inline-fallback`), so a targeted round's `full` can no
  longer pass for it. `--mode` stays optional. (Since the 2026-12-10 addendum the escalation cap counts only a
  seated escalation, so pass `--agents-ran`/`--agents-expected` with it.)
- **A5:** any P1 or P2 from the reduced round brings back the full class panel over the cumulative fix diff.
- **A6:** F carries `CI-Red-Fix: check=<check> test=<test-file> row=<row-id> token=<token> local-pass=<F^{tree}>`.
  `local-pass` names F's tree, not a commit sha, because a commit cannot name its own sha (a ruled deviation). The
  round attests `emit-review-trailer.sh --fix-round --mode reduced` (`Reviewed-Fix-Round: reduced`, never `full`,
  never `Reviewed-Coverage:`).
- **A7:** the script prints `eligible` or `ineligible:<reason>` from 16 reasons (`code-text` added by RV1); any
  git failure is `ineligible:git-error`. `review-tier-parity.test.ts` checks that every reason item 4 of
  `references/risk-tier-and-fix-rounds.md` names is one the script prints (a subset since RV2 removed item 4's
  ordered list), pins the prohibition list and regex copy to item 4 and to `fix-round-seats.sh`, and pins
  `review.workflow.js`'s refusal of `--fix-round`.

A Review-Evidence comment posted after a reduced round keeps `coverage=full`, which there means the branch panel's
coverage; its `unresolved-P1-P2` comes from the reduced round and its `seats=` lists only the seats the reduced
round ran. No comment field is added. A second CI-red fix after a reduced round is always ineligible
(`uncovered-commit` unless an earlier reason fails), because a commit covered only by a reduced round is not
covered by a full or escalated one.

Alternatives rejected: a mode of `fix-round-seats.sh` (its git reads would break that script's pure argv-to-seats
map); a `coverage=reduced` Review-Evidence value (it would change the one pinned Arm check and every arm site); a
caller-supplied `--panel` sha (the latest `Reviewed-Coverage: full` commit already marks the panel and also covers
its inline fixes, and a passed sha could be wrong). Replays: the two motivating CI-red rewordings, 77ac470c4e and
5f073f2417, are `ineligible:added-words`; the finding fixes f914b39541 (`(P2)`) and c45b5c187f (`(P3)`) are
`ineligible:closes-finding` as synthesized twins and `ineligible:no-full-panel` as real commits, because their branch
carries no `Reviewed-Coverage: full` commit.

Revisit trigger: if no `eligible` verdict is recorded across 10 CI-red fixes, revisit A1.

## Addendum 2026-12-10: escalation cap

Decision 3 and the 2026-12-08 addendum let every fix after the verification pass escalate to the full class panel
again, with no bound. PR #13826 ran seven full panels before the operator stopped it as too costly (#13922). The
escalation is now capped.

- **The cap.** After 2 escalated class panels on one PR, a further fix gets ONE verification seat over the fix
  diff instead of another class panel. `skills/review/scripts/fix-round-cap.sh` decides and prints one line:
  `fix-round-cap: capped …` (rc 0, the single seat), `fix-round-cap: escalate …` (rc 1) or
  `fix-round-cap: unknown <reason>` (rc 2). Only `capped` with rc 0 allows the single seat; anything else runs the
  CI-red check, then the escalation. Precedence: cap check, then the CI-red reduced check, then escalation.
- **Where the cap is recorded.** The issue's `cap:fix_rounds` is recorded as the cap-only tally key
  `cap_escalations` (`pipeline-tally.sh init --max-escalations N`, shown as `cap:escalations=N` on `armed:` and
  `show`). Not `cap_fix_rounds`: test-fix-loop owns that dimension with STOP semantics, so its explicit
  `--max N` would raise the review cap and a cap of 2 would stop test-fix-loop after two iterations (ruling F1).
  `cap_escalations` is persisted and ratcheted like a cap, but it is never counted, gated, latched as `capped=`,
  and `--max-escalations` never triggers `capped-reset`.
- **The count** is read from commit trailers, not a counter (a counter stale-resets after 24h idle; ruling F2):
  distinct first-parent attestation commits since `merge-base(origin/main, HEAD)` (subject `review-fix-round: <summary>`,
  no file changed) carrying `Reviewed-Fix-Panel: escalated` (written by `emit-review-trailer.sh --mode escalated`
  whenever a seat ran, so a short escalation that derives `degraded` still counts) or a seated
  `Reviewed-Fix-Round: escalated <n>/<m> agents` value. A bare `escalated` value (no or zero seat counts) and an
  ordinary commit whose message quotes the keys never count.
- **The post-cap loop.** Each further fix gets one seat, attested `emit-review-trailer.sh --fix-round --mode
  capped --agents-ran 1 --agents-expected 1` (`Reviewed-Fix-Round: capped 1/1 agents`). `capped` is not branch coverage: ship's merge gate reads only
  `Reviewed-Coverage`, and `ci-red-reduced-eligible.sh` reads a `capped` commit as uncovered (fail-closed). An
  honest-edit P1 still blocks; P2/P3 after the cap are filed, not fixed in this PR (a P2 graded data loss or
  security exposure is a P1). The script also prints `post_cap=<m>`, the seated `capped` rounds counted from the
  same commits, so the bound survives a resumed session. The verdict is read before the round attests, so a
  `capped` line reading `post_cap=1` or more is the second post-cap round or later (ruling F6): when such a round
  still finds a P1, the run halts with the PR draft and `budget-capped: escalations=<n>/<cap> post_cap=<m+1>`
  plus one three-step `resume:` line (raise the cap with `init --branch <branch> --max-escalations <cap+1>`;
  delete the status, marker and resume lines; fix the P1 and re-run the `--fix-round` call). `post_cap` survives
  a raised cap, so after a resume the first post-cap round that still finds a P1 halts;
  the retry-budget ruling treats that marker as a terminal halt with no ruling spawn.
- **Who moves it.** Only operator argv. `--max-escalations N` raises it for every reader (the tally ratchet keeps
  the higher value); a lower value reaches only the calls that pass `fix-round-cap.sh --cap N`, which are
  one-shot's own fix rounds (argv beats the tally). A domain ruling never changes the cap; the script never
  reads `decision-challenges.md`, plans or `Ruled by` lines.
- **Residuals.** An unreadable or absent tally falls back to the built-in default 2 (`source=default`), even when
  the operator had raised the cap on the ledger (ruling F3). The same identity that runs review could run `init`
  itself or forge a `Reviewed-Fix-Panel:` trailer, or push an empty `review-fix-round:` commit shaped like an
  attestation; that is inside this ADR's trusted single-operator model: the cap bounds an honest pipeline, not a
  hostile committer. Commit ids are read only from `git rev-list`, never from log text, so a crafted subject
  cannot forge a count or reach git as an option, and merge commits never count. A
  squash or rebase that drops trailers lowers the count, which runs more panels (the safe direction). Unsafe
  direction, accepted: a branch stacked on an unmerged branch also counts the parent's escalations (the range is
  based on `origin/main`). Outside the cap's reach: a lowered `--cap` does not reach ship's CI-red check or the
  PR-body render (they read the tally); a fix routed to a bare `soleur:review` (the arm-check refusal remedy, an
  advisor or QA fix) gets a new class panel rather than the capped seat; merge and conflict-resolution commits
  pass the arm check with no seat. Tracked in #13951.
- **Alternatives rejected:** reusing `cap_fix_rounds` (F1); a tally counter for escalations (F2); reusing
  `--mode reduced` for the post-cap round (blurs the A4/A6 attestation; F4); lowering the cap through
  `init --reset` (zeroes the other budgets; F5); a mechanical plan-time detector for regex language checkers
  (itself a fragile regex; F7). Rulings are recorded in
  `knowledge-base/project/specs/archive/20261211-033544-feat-one-shot-13922-13917-fix-round-cap-hcl-lexer/decision-challenges.md`.

## Addendum 2027-01-02: single-use targeted-p2 round after a 0-P1 full escalation

Proposal `14958-01` (Ruled by CTO agent, 2027-01-02). When a full escalated class panel finds `0` P1s (only P2/P3), running a second full 11-seat class panel over the P2 cleanup fix burns ~1.3M tokens and seat budget without proportional risk reduction. A single-use `targeted-p2` round now handles that cleanup under four fail-closed structural controls:

- **Attestation (`emit-review-trailer.sh`).** `--p1-findings <n>` (validated `^(0|[1-9][0-9]{0,5})$`, accepted only with `--fix-round --mode escalated`) writes `Reviewed-Fix-P1: <n>` when at least one seat ran (`AGENTS_RAN >= 1`). `--mode targeted-p2` (accepted only with `--fix-round`) writes `Reviewed-Fix-Round: targeted-p2 <r>/<e> agents` when seated (0 seats still derives `inline-fallback`) and never writes `Reviewed-Fix-Panel: escalated` or `Reviewed-Coverage:`.
- **Cap verdict (`fix-round-cap.sh`).** Keeps `capped` (rc 0), `escalate` (rc 1), and `unknown <reason>` (rc 2) unchanged. Adds a 4th verdict `fix-round-cap: targeted-p2 escalations=<n> cap=<c> source=<...> shas=<...> post_cap=<m> p1_sha=<short>` with **rc 3**, emitted ONLY when: (a) `1 <= escalations < cap` (`escalations >= cap` always wins and returns `capped` rc 0); (b) the newest valid empty non-merge `review-fix-round: ` attestation commit in `merge-base(origin/main, HEAD)..HEAD` is a **full** seated escalation (`ran == expected >= 1`, never `degraded`); and (c) that commit carries **exactly one** `Reviewed-Fix-P1:` trailer line matching `^Reviewed-Fix-P1: 0$`. Missing, non-zero, duplicate, or malformed trailers, degraded escalations, or any newer `review-fix-round:` attestation (including a prior `targeted-p2`, `reduced`, `capped`, or `inline-fallback` round) fail closed to `escalate` (rc 1). Because `targeted-p2` uses `rc 3` and does not match `COVER_ROUND_RE` in `ci-red-reduced-eligible.sh`, stale callers fail closed to `escalate` and `ci-red-reduced-eligible.sh` stays unchanged.
- **Seat set and automatic escalation.** Runs `{seats that raised the P2s} ∪ {fix-round-seats.sh path-mapped seats for the fix diff} ∪ {1 fresh verification seat}` (preserving `SENSITIVE_PATH_RE` → `security-sentinel` and `code-quality-analyst` floors). Because the `targeted-p2` attestation becomes the newest `review-fix-round:` commit and does not increment `escalations`, any P1 or subsequent fix round automatically returns `fix-round-cap: escalate` (full class panel).
- **Alternatives rejected:** rejecting the relaxation outright (pays ~1.3M tokens per 0-P1 P2 cleanup); reusing `rc 0` or `--mode reduced` (blurs `capped` and CI-red reduced semantics); dropping `fix-round-seats.sh` path-mapped seats (would allow a P2 fix touching `SENSITIVE_PATH_RE` to skip `security-sentinel`).
- **Revisit trigger:** revert to Option B (always full panel until `cap`) if any `targeted-p2` round misses a P1 later caught in CI or post-merge.

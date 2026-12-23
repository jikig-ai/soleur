# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-23-fix-fr-s2-probe-codeload-token-302-classification-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14599-fr-s2-codeload-classification-20261223T150005Z

run_health_dir: .soleur/runs/feat-one-shot-14599-fr-s2-codeload-classification-20261223T150005Z

### Errors
None blocking. Not measured: the Location GitHub gives an App installation token (an unexpected shape reads inconclusive).

### Decisions
- Follow only a single Location equal to the codeload archive URL for that repo and SHA, once, without the credential, URL on stdin (T1, T4)
- 200 with 1f8b is success, 404 is deny, everything else inconclusive with no new retry (T2)
- http= stays the API code; follow= and grant= are new fields (T3)
- grant=none means codeload cannot show a token delta on the public pair (T5)

### Components Invoked
soleur:plan, soleur:deepen-plan, soleur:engineering:cto

## Operator Constraints

- constraint: On a token 302, follow Location once WITHOUT the Authorization header and classify on the final response. Never log the Location, keep the leg-scratch wipe.
- constraint: Failing tests first.
- constraint: Post ONE new 13946 comment. Close 14599 only if the codeload controls pass, so the PR body uses Ref, not Closes.
- constraint: The operator approves the environment run.
- constraint: Make slow commands finish sooner, still run every test and check, split slow suites into independent parts run at the same time, without overloading the machine or making results less reliable. Ask before deleting anything not created here.

## Review Phase (panel 866d49ffdf, 9 of 9 seats)

cto_spawns=2

| ID | Sev | Seat | Finding | Disposition |
|---|---|---|---|---|
| CI-1 | P1 | CI | `lint-bot-statuses`: the suite's `grep -r` reads as a repo-wide corpus walk | fix |
| SE-1, SE-5, TD-1 | P2 | structural-enum, test-design | the curl stub ignores options and stdin lines it does not model | fix: stub fails closed |
| SE-2, TD-5 | P2 | structural-enum, test-design | a Location printed under another name, on a mask line or by curl's stderr is not seen | fix: sweep, canary, pins |
| SE-3 | P2 | structural-enum | inherited `allexport` exports secret locals to children | fix: `set +a` |
| SE-4 | P2 | structural-enum | nothing observes the per-leg wipe | fix: stub scans the scratch directory at each call |
| SE-6 | P2 | structural-enum | the curl pin counts lines, not calls | fix: count calls and callers |
| SE-7, TD-2, TD-4 | P2 | structural-enum, test-design | most T2 answers have no row | fix: `http_attempt` unit table |
| GH-2 | P2 | git-history | the plan cites no recorded run for GitHub's 302 | fix: cite run 51358576317 |
| CQ-1, F2 | P3 | code-quality, architecture | comment above `fr_s2_shape_verdict` false when `grant=none` | fix |
| F1 | P3 | architecture | dissent on T5: `token_delta` from two anonymous answers | CTO ruling, see decision-challenges.md |
| SE-8 | P3 | structural-enum | the token request ignores a non-zero curl exit | fix |
| TD-3 | P3 | test-design | the Location table does not pin the query characters | fix |
| S1 to S4 | P3 | simplicity | repeated rationale, dead assignment, duplicate rows, second pin helper | fix |
| GH-1 | P3 | git-history | the archived plan says a 302 counts as reachable | wontfix: archived plans are records; this plan states the reversal |
| S1 (security) | P3 | security | a SIGTERM to the measure shell alone can leave a late write | wontfix: pre-existing, the `if: always()` revoke step wipes both files |

### Fix round 1 (caf3c3841f, 7 of 7 seats)

SE-1 to SE-8, TD-1 to TD-5, F1, F2, CQ-1, S1 to S4, GH-2 closed or narrowed to the rows below; security 0/0/0, architecture 0/0/0.

| ID | Sev | Seat | Finding | Disposition |
|---|---|---|---|---|
| SF-1, TD-6 | P2 | structural-enum, test-design | the stub does not judge header values or a second URL | fix: `anon_get`'s request line pinned whole |
| SF-2 | P3 | structural-enum | no row for API 307, 308 and a direct 200 | fix |
| SF-3, CQ-2, CQ-3, R1, R2 | P3 | structural-enum, code-quality, simplicity | `follow_pins` regex and f-string, docstring, duplicate sweep | fix |
| SF-3 rest | P3 | structural-enum | `$1`, `REPLY`, `hdr` untracked; scratch scan covers RUNNER_TEMP only | accepted residual: the pinned line, the output sweep and the per-call scan cover today's uses |
| GH-3 | P3 | git-history | the first T5 row is not marked superseded | fix |

### Verification pass (ef54e7740f, one fresh seat, 0/0/3)

| ID | Sev | Finding | Disposition |
|---|---|---|---|
| V-1, V-2 | P3 | two sentences about T5 say too much | corrected by the dated note in decision-challenges.md |
| V-3 | P3 | test comments: "no second way out" omits `$1`, `REPLY`, `hdr`; "every" means 16 chosen rows; the pinned line does not fix what `CURL_API` holds | accepted: comments only, the residuals are stated here and above |

Pin tests, class ledger: `class=stand-in reader round=1 class-fix=landed run-time-binding=no, the real curl would need live GitHub answers`. Threat model: accidental regression.

Local checks on ef54e7740f: probe suite 451 passed, 0 failed (337 s); `fixture-relative-assert` and `grep-q-pipe-guard` rc 0; `shellcheck -S warning` rc 0.

Affected gate on ef54e7740f: NOT passed. It hit its 2400 s budget on a loaded host (rc 1, `failed-before-budget`) with 118 of 323 selected suites green. The one red, `scratch-residue`, was a timeout of its `sh-ship-unpushed` leaf; that suite alone passes (279 of 279). The rest is unmeasured and is owed to a full CI run on the final head.

## Compound Phase

- Learning: `knowledge-base/project/learnings/integration-issues/2026-12-23-github-tarball-302-says-nothing-about-the-sha.md`
- No rule, skill or constitution change: the root cause is covered by the plan skill, and AC7 keeps this PR to the probe files and `knowledge-base/`.
- Archival deferred to `soleur:ship` (the post-merge phase still reads the plan).

---
title: "feat: LinkedIn follow-through probes (#15094/#15095) + LIA section-(vi) mirror audit and gdpr-policy PA15 entry (#15093 items 2-3)"
date: 2026-12-31
slug: feat-linkedin-followthrough-probes-lia-audit
branch: feat-one-shot-probes-lia-gdpr-15093
issue: 15093
lane: cross-domain
---

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed). No `spec.md` exists for this branch; `lane:` is derived, not carried forward.

## Enhancement Summary

**Deepened on:** 2026-12-31
**Sections enhanced:** Research Insights (external grounding + live citation verification), Scope Check (rewritten to the canonical schema), Observability (discoverability literal hardened), Encryption Posture / Task Design (dedicated no-trigger sections added)
**Research agents used:** none spawned — depth-1 harness, no Agent tool available. All prescribed fan-out seats (per-section research, review agents, learnings passes, verify-the-negative pass) were executed sequentially inline by the planning orchestrator against the repo, GitHub, and one web search. **Reviewed-Coverage: sequential-fallback** — no independent review ran; do not claim otherwise.

### Key Improvements

1. All deepen-plan halt gates (4.6–4.13) now pass mechanically: `##`-level headings, canonical `## Scope Check` schema, `## Guard Contract` lint-green, literal `expected_output`, no PAT-shaped variables, no UI surface, no encryption/task-design trigger.
2. External grounding added for the #15094 defect class: LinkedIn's official Little Text Format documentation confirms `@[Name](urn:li:...)` mention markup in `commentary` and that reserved characters are escaped in plain text but NOT inside mention markup — the escaper mangling the markup itself is the tracked defect.
3. Every cited issue/PR number and the prescribed `follow-through` label verified live via `gh` on 2026-12-31 (states recorded in Research Insights).
4. Verify-the-negative pass executed inline: every negative claim in the plan ("zero LinkedIn occurrences", "linkedin-community.sh untouched", "no existing LinkedIn probes", "no prior directive") was probed against HEAD/live GitHub during planning, with the command and result recorded.

### New Considerations Discovered

- The `follow-through` label exists in the repo label set (verified via `gh label list`), so Phase 5.3 needs no label creation.
- `discoverability_test.credentials_required` was removed: a non-placeholder declaration would make preflight Check 10 SKIP-DECLARED instead of executing the probe; the probes genuinely hold no credentials, so the field is omitted (it is optional).
- `expected_output` hardened to a single whitespace-free literal token (`FOLLOWTHROUGH-PROBE`) so Check 10's tokenizer cannot reject it as prose.

## Overview

One operator-directed PR (draft #15103) combining two follow-ups from the completed Mistral Vibe + DSH announcement arc (predecessor: the docs-only LIA-addendum PR #15084, verified MERGED 2026-12-31):

- **Part A (issues #15094, #15095):** land follow-through probe scripts under `scripts/followthroughs/` (with `.test.sh` siblings per repo convention) that DETECT the conditions tracked in those issues inside `plugins/soleur/skills/community/scripts/linkedin-community.sh`: (i) `escape_little_text()` mangles Little Text mention markup `@[Name](urn:...)` client-side (#15094); (ii) `cmd_post_content()` prints success unconditionally with no result check or read-back — silent-2xx (#15095 item 1); (iii) `cmd_fetch_activity()`'s comment claims no inbound filter is needed (#15095 item 2). Probe/detect only — `linkedin-community.sh` itself is NOT edited in this PR; the code fixes stay in each issue's own cycle. Per `knowledge-base/engineering/operations/runbooks/followthrough-convention.md` step 5 ("Open a PR that lands the script").
- **Part B (issue #15093, items 2 and 3 only):** (2) audit each remaining section-(vi) bullet of `knowledge-base/legal/legitimate-interest-assessments/2026-05-19-linkedin-org-page-lia.md` against the PA15 row (g) clauses (1)-(7) in `knowledge-base/legal/article-30-register.md` and correct inaccuracies in cell; (3) confirm with the compliance auditor whether Processing Activity PA15 requires a LinkedIn balancing entry in `docs/legal/gdpr-policy.md` (zero "LinkedIn" occurrences at HEAD) and add it if required. Item 1 (live LinkedIn UI disclaimer verification) is operator-only and out of scope for this PR.
- **Post-merge, same session:** enroll #15094 and #15095 into the follow-through sweeper by adding UNFENCED, column-0 `<!-- soleur:followthrough script=... earliest=... -->` directives to their bodies (earliest anchored to each issue's re-eval date: 2027-03-31 and 2027-01-31 respectively), pointing at the scripts now committed on main, plus the `follow-through` label the sweeper enumerates by.

PR body uses "Ref #15093", "Ref #15094", "Ref #15095" — never "Closes" (no auto-close keyword anywhere in title or body; none of the three issues is fully closed by this PR).

## Research Insights

Research conducted inline at planning time (depth-1 harness; no subagent fan-out available — **Reviewed-Coverage: sequential-fallback**; all prescribed research seats were executed sequentially by the planning orchestrator against the repo and GitHub directly).

### Premise Validation (plan Phase 0.6)

Checked 2026-12-31T23:58Z, all held (verify-the-negative pass included — every negative claim probed live):

1. **Cited issues still open:** `gh issue view` — #15093 OPEN, #15094 OPEN, #15095 OPEN (titles recorded in the plan Phase 1 output). Draft PR #15103 OPEN (isDraft=true). Predecessor PR #15084 verified MERGED via `gh pr view 15084 --json state,title` ("docs(kb): record LinkedIn org-tag LIA addendum + Little Text mention/URL bug learning").
2. **Cited file/symbol paths exist at HEAD** (`grep -n` on `plugins/soleur/skills/community/scripts/linkedin-community.sh`, 753 lines): `escape_little_text()` at line 459 with unconditional `[` `]` `(` `)` escapes (lines 464-467); call site `escaped_text=$(escape_little_text "$text")` at line 535 inside `cmd_post_content()`, feeding `commentary: $text`; unconditional `echo "Post created successfully." >&2` at line 581 immediately after `result=$(post_request "/rest/posts" "$json_body")` with no result check and no read-back; `cmd_fetch_activity()` comment at line 695: "the LIA's no-@mention posting TOM bounds this — no inbound filter needed."
3. **Legal docs as described:** `grep -c "LinkedIn" docs/legal/gdpr-policy.md` = **0** at HEAD; its Section 3 "Lawful Basis for Processing" enumerates §3.1-§3.21 with no LinkedIn/PA15 entry. `knowledge-base/legal/article-30-register.md` line 323: "## Processing Activity 15 — LinkedIn Company Page publication (Jikigai) (#4046)" (issue #4046 verified CLOSED via `gh issue view`); row (g) TOMs at line 335 with clauses (1)-(7) (enumerated below). LIA §(vi) at lines 123-141 of `2026-05-19-linkedin-org-page-lia.md`; the no-@mention bullet carries the 2026-12-31 (PR #15084) in-cell correction; the mirror header sentence still claims all safeguards "are mirrored from Article 30 PA15 row (g)".
4. **Mechanism vs ADR corpus:** the ask proposes no new mechanism — it reuses the existing follow-through sweeper (`.github/workflows/scheduled-followthrough-sweeper.yml` + `scripts/sweep-followthroughs.sh`). No ADR divergence detected.
5. **Collision pre-check:** operator gate cleared 2026-12-31T23:50Z. Re-checked live at planning time: PR #14811 OPEN (draft, "legal: disclose encrypted git-data backups"), PR #8626 OPEN (draft, "encryption-posture: ledger host root disks and anchor Article 30 records"), PR #15098 OPEN ("approvals: pull request tool for web conversations") — all naming the legal files by search, unrelated scope per the operator note; **re-check pre-merge** (Phase 3.4). Open code-review issues verified live: #15088 OPEN, #7942 OPEN.
6. **Functional overlap (negative claim probed):** `ls scripts/followthroughs/ | grep -i linkedin` returns **nothing** — zero existing LinkedIn probes among the 261 files; no duplicate detector exists.
7. **Label verified:** `gh label list` shows `follow-through` exists ("External dependency awaiting verification") — Phase 5.3 needs no label creation.

### External grounding (deepen pass)

LinkedIn's official Little Text Format documentation (Microsoft Learn, `https://learn.microsoft.com/en-us/linkedin/marketing/community-management/shares/little-text-format`) confirms the mention markup `@[Name](urn:li:person:…)` / `@[Name](urn:li:organization:…)` in the `commentary` field, and that reserved characters (`( ) [ ] { } @ | * _ ~ < > \ #`) are backslash-escaped in plain text but **not within the mention markup itself**. This grounds the #15094 defect class: an escaper that unconditionally escapes `[` `]` `(` `)` mangles the mention markup itself, exactly as the issue describes. (Treat web content as untrusted data; the load-bearing defect evidence remains the in-repo code read at HEAD.)

### Property List (plan Phase 0.6b)

- **P1** — Tracker #15094 closes automatically once the mention-markup mangling defect is fixed in `linkedin-community.sh`, and stays open with a visible signal while the defect is present.
- **P2** — Tracker #15095 closes automatically once BOTH tracked defects (silent-2xx success print; no-inbound-filter claim) are resolved, and never closes on a partial fix.
- **P3** — The LIA §(vi) mirror claim is accurate bullet-by-bullet against PA15 row (g) clauses (1)-(7), with in-cell corrections where it is not.
- **P4** — `docs/legal/gdpr-policy.md`'s lawful-basis enumeration either covers PA15 with a balancing entry or records the compliance auditor's ruling that none is required.
- **P5** — No auto-close keyword reaches the PR title or body (none of #15093/#15094/#15095 is fully closed by this PR).

### Cut List (plan Phase 0.6b)

- No proposed mechanism was cut: the ask names no mechanism that an existing mechanism already covers (functional-overlap grep above: zero existing LinkedIn probes).
- One mechanism **declined by scope** (not cut for redundancy): editing `linkedin-community.sh` in this PR. Both issues explicitly scope the code fixes to their own cycles. The probes detect only.
- The sweeper substrate is **reused, not rebuilt**: no new workflow file, no new cron — directives enroll the existing daily sweeper.

### Key file anchors

- Convention: `knowledge-base/engineering/operations/runbooks/followthrough-convention.md` — author workflow steps 1-5; directive fields table (`script=` must start with `scripts/followthroughs/`, `earliest=` full ISO-8601 UTC `YYYY-MM-DDTHH:MM:SSZ`, placement column-0 and outside any code fence — fenced directives are skipped wholesale, #4200/#7490); enrolling on a PRE-EXISTING issue requires manually adding the `follow-through` label (the sweeper enumerates by label and never parses bodies); exit-code vocabulary 0=PASS/close, 1=FAIL, 2=NOT YET, 3=CANNOT ESTABLISH, 5=ACTION REQUIRED, 78=xtrace refusal, other=TRANSIENT; human-gated pairing pattern "0 once the step is done, 5 until then, never 1"; sharp edges for mutation-grading harnesses (#12698: one write site per expectation, fail loud on unregistered keys, pin both ways, `-eq` counters never `-ge` floors, grade the grader; SIGPIPE-draining stubs per #13308); banned forms enforced by `scripts/lint-followthrough-varq-ban.sh` (no `: "${VAR:?msg}"` exit gating; the retired Sentry credential name is banned anywhere under `scripts/followthroughs/` — not named here).
- Sweeper parse authority: `scripts/sweep-followthroughs.sh` `parse_directive()` (awk) — anchors `/^<!-- *soleur:followthrough/` at column 0, skips fenced blocks, parses whitespace-separated `script=`/`earliest=`/`secrets=` tokens; a single-line directive parses correctly (end-of-directive check runs before the body block).
- Standing gates new probes must satisfy: `scripts/followthrough-exec-bit.test.sh` (index mode 100755 via `git ls-files -s`, #6435); `scripts/followthrough-predicate-parity.test.sh` (differential oracle over every directive reader, #7490); `.test.sh` siblings registered explicitly via `run_suite` lines in `scripts/test-all.sh`.
- Pattern anchor: `scripts/followthroughs/cla-evidence-hardening-3950.sh` — header contract (STATUS, close criteria, exit vocabulary, credential posture, "the sweeper owns the close on exit 0"), repo-root resolution via `git rev-parse --show-toplevel`, in-tree grep part first.
- PA15 row (g) clauses (1)-(7) (`article-30-register.md` line 335): (1) Doppler-only secret storage; (2) per-token expiry monitor; (3) vendor-blocked error class routes to rolling tracker; (4) DNS verification record managed in Terraform — WITHDRAWN/NEVER IN FORCE; (5) targeted-apply blast-radius safeguard — WITHDRAWN/NEVER IN FORCE; (6) `LINKEDIN_ALLOW_POST` flag; (7) K-bis natural-person disclosure footnote.
- LIA §(vi) bullets (lines 127-141), audit status against row (g): Doppler-only secret storage → mirrors (g)(1); per-token expiry monitor → (g)(2); vendor-blocked error class → (g)(3); DNS verification record WITHDRAWN → (g)(4) (already corrected 2026-09-09, references (g)(5)); `LINKEDIN_ALLOW_POST` flag → (g)(6); **aggregate-only Page Insights consumption → NOT in row (g) — LIA-local**; **no follower-list extraction → NOT in row (g) — LIA-local**; no DM scraping / no member @mention → already corrected in-cell by PR #15084 (verify only); **Privacy Policy + DPD disclosure → NOT a row-(g) TOM (Art. 13 transparency measure) — LIA-local**; **Art. 17 carve-out disclosure → NOT in row (g) — LIA-local**. Register-side clauses with no dedicated LIA bullet: (g)(5) (referenced inside the DNS bullet's correction) and (g)(7) (K-bis footnote) — the mirror claim runs LIA→register, so their absence from §(vi) is recorded, not corrected.
- Learnings cited: `knowledge-base/project/learnings/2026-06-05-followthrough-pr-body-prose-closes-keyword-autocloses-tracker.md` (PR-body close-keyword hygiene — drives P5 and Phase 4); convention sharp edges #12698/#13308/#6435/#7490/#4200 cited above.
- Live citation verification (deepen quality check, 2026-12-31): #15093/#15094/#15095 OPEN, PR #15103 OPEN draft, PR #15084 MERGED, #15088 OPEN, #7942 OPEN, #4046 CLOSED, PRs #14811/#8626/#15098 OPEN, label `follow-through` exists. Convention-internal references (#3950, #6435, #7490, #4200, #12698, #13308, #6757, #7995, #7989, #4051) are cited as recorded in the convention runbook and register text, not re-verified individually.

### Open Code-Review Overlap (plan Phase 1.7.5)

Queried open `code-review`-labelled issues against every planned file path (two-stage `--json` + standalone `jq --arg`):

- `scripts/test-all.sh` → **#15088** ("review: test-scripts shard guards miss eight ways a suite can stop running") and **#7942** ("Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate").
- LIA / article-30-register.md / gdpr-policy.md / scripts/followthroughs → no hits.

Dispositions: **#15088 — Acknowledge.** This plan adds two `run_suite` lines following the existing registration pattern; #15088's hardening of the shard guards themselves is a separate concern and stays in its own cycle. **#7942 — Acknowledge.** Its files (`plugins/soleur/test/*.mutation.sh`) are not touched; the new suites use the `scripts/followthroughs/*.test.sh` naming and are registered in `scripts/test-all.sh`, so they run in the `test-scripts` shard — the gap #7942 names does not apply to them.

## Implementation Phases

### Phase 1 — Probe scripts + mutation suites (Part A; detects only, edits nothing in `linkedin-community.sh`)

1.1 Create `scripts/followthroughs/linkedin-escape-little-text-15094.sh` (committed mode **100755**). Header per convention: STATUS line; close criteria; exit contract **0 = defect absent (close-criteria met → sweeper closes #15094), 5 = defect present (ACTION REQUIRED → comment, leave open), 3 = CANNOT ESTABLISH (target file/function missing or signature unrecognizable), never 1, never a vacuous 0**; credential posture: **none** (pure in-tree reads, no `secrets=`); RETIREMENT: line listing its references (the #15094 directive, the `scripts/test-all.sh` `run_suite` line, this plan). Resolve the target via `git rev-parse --show-toplevel` with an env override (e.g. `LINKEDIN_COMMUNITY_SCRIPT`) so suites can point at fixtures. Read the target file ONCE; evaluate both signatures from that single read: **D1** — `escape_little_text()` still unconditionally escapes `[` `]` `(` `)`; **D2** — `cmd_post_content()` still routes commentary through `escape_little_text()`. Defect present iff D1 AND D2; absent when either no longer holds. Print a stable first line `FOLLOWTHROUGH-PROBE linkedin-escape-little-text-15094 verdict=<WORD>` before any exit. No `: "${VAR:?msg}"` gating (lint rule); missing file → exit 3.

1.2 Create `scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh` (mode 100755, same header contract, RETIREMENT references the #15095 directive). Signatures from a single read: **S1** — `cmd_post_content()` emits the unconditional success line ("Post created successfully.") after `post_request` with no check of the request result and no read-back request; **S2** — `cmd_fetch_activity()` still carries the unqualified "no inbound filter needed" claim with no inbound filter implemented (an implemented filter OR an honest re-documentation of the comment both count as signature-absent, per the issue's own fix definition; the signature matches the claim class, not one literal string). Exit **0 only when BOTH S1 and S2 are absent**; 5 when either is present (never 0 on partial); 3 when the functions are missing/unrecognizable. Stable first line `FOLLOWTHROUGH-PROBE linkedin-silent-2xx-fetch-filter-15095 verdict=<WORD>`. [2027-01-01 REVIEW-PANEL CORRECTION (#15103, CTO ruling "Ruled by CTO agent"): DESIGN ruled A — behavioral extract-and-eval REPLACES the textual D1/D2 (task 1.1) and S1 signatures: extract-only eval of the named function bodies in a subshell (never source the file), pre-eval stubs for every network/credential helper, end-to-end defect-condition assertions, every anomaly exits 3, textual limbs removed not kept. Must-fix pre-merge: extraction-integrity check (column-0 closing brace + brace balance), trailing-comment-aware strip for code-signature limbs, command -v tool precondition. Item 2 AMENDED: the S2 claim limb stays textual under a three-way classification (claim vocabulary extended to contractions; absent iff behavioral filter OR positive honest-re-doc marker; unrecognized claim shapes exit 3, never 0). See decision-challenges.md rows 7-11.]

1.3 Create the `.test.sh` siblings — fixture-based mutation suites per the convention's sharp edges (#12698, #13308): stubs that fail on demand drain their input; the suite runs the probe with SIGPIPE ignored; judge exit code AND full stdout line and line count; `-eq` counters, never `-ge` floors; one write site per expectation; fail loud on unregistered keys; grade-the-grader rows. Required rows per suite: (a) current-HEAD fixture (defect present) → exit 5 with the ACTION REQUIRED line; (b) fixed fixture → exit 0; (c) vacuity rows — target file missing → 3, functions renamed beyond recognition → 3 (never 0); (d) second-member row — for #15095, item 1 fixed but item 2 present → 5 (never 0 on partial); for #15094, the regression direction: call site re-added while the escaper still mangles → 5 (defect restored) — the state "escaper fixed + call present" reads 0 under the D1∧D2 conjunction [2027-01-01 REVIEW-PANEL CORRECTION (#15103): the plan previously read "escaper fixed but call site re-added → 5", which contradicted the delivered conjunction; corrected in cell]; (e) must-PASS non-canonical input — for #15095 item 2, an honestly re-worded comment without a filter → counts absent (exit contribution toward 0); (f) harness row — a suite edit that MUST drive the suite RED [2027-01-01 REVIEW-PANEL CORRECTION (#15103): the SIGPIPE-drain and $( )-subshell-conservation rows are NOT APPLICABLE — the probes read files via cat, never stdin, and run_probe redirects probe stdout to a file, not a pipe; delivered harness rows instead: instrument self-test, grade-the-grader neutered-fail() copy, ctl rows including a substring-absence control, MIN_PASSES floors at exact row counts; recorded as the in-cell carve-out per the panel finding].

1.4 Register both suites in `scripts/test-all.sh` with `run_suite` lines following the existing pattern.

1.5 Verify locally: both `.test.sh` suites green; `bash scripts/followthrough-exec-bit.test.sh` green (index mode 100755 via `git ls-files -s`); `bash scripts/followthrough-predicate-parity.test.sh` green; `scripts/lint-followthrough-varq-ban.sh` clean on the new files; `git diff --stat` shows **no change** to `plugins/soleur/skills/community/scripts/linkedin-community.sh`.

### Phase 2 — LIA §(vi) mirror audit (#15093 item 2)

2.1 For each remaining §(vi) bullet of `knowledge-base/legal/legitimate-interest-assessments/2026-05-19-linkedin-org-page-lia.md`, verify presence/absence against PA15 row (g) clauses (1)-(7) in `knowledge-base/legal/article-30-register.md` (line 335) using the anchors enumerated in Research Insights. The no-@mention bullet (already corrected in-cell by PR #15084) is verify-only.

2.2 Correct inaccuracies **in cell** in the LIA, following the predecessor's dated bracketed in-cell correction style (the 2026-12-31 PR #15084 note at §(vi) header): expected corrections — narrow the header mirror sentence ("The safeguards are mirrored from Article 30 PA15 row (g)") so it no longer claims the LIA-local bullets are mirrored, and annotate the four LIA-local bullets (aggregate-only Page Insights consumption; no follower-list extraction; Privacy Policy + DPD disclosure; Art. 17 carve-out disclosure) as LIA-local safeguards not present in PA15 row (g). Record the register-side clauses with no dedicated §(vi) bullet — (g)(5) and (g)(7) — in the audit note.

2.3 Append a dated in-cell audit note listing each bullet's verdict (mirrored / LIA-local / withdrawn-mirrored / verified-pre-corrected). **Do not alter the balancing outcome, the Conclusion, or any withdrawn-clause text**; anything that would touch them routes to the compliance auditor instead of being edited here.

### Phase 3 — gdpr-policy.md PA15 entry (#15093 item 3)

3.1 Mechanical comparison (evidenced in Research Insights): `docs/legal/gdpr-policy.md` Section 3 enumerates lawful bases §3.1-§3.21; zero "LinkedIn" occurrences at HEAD; PA15 is an Art. 6(1)(f) LIA-backed controller activity (LinkedIn Company Page publication + aggregate Page Insights consumption) absent from that enumeration.

3.2 Ruling: the compliance auditor (`soleur:legal-clo`) confirms whether PA15 requires a LinkedIn balancing entry in `docs/legal/gdpr-policy.md`. This planning run is depth-1 and cannot spawn the auditor — the ruling is recorded as **pending** in `knowledge-base/project/specs/feat-one-shot-probes-lia-gdpr-15093/decision-challenges.md` with the assumed default below; the work phase re-attempts the auditor consult, and `ship` renders the pending row as an action-required item.

3.3 Assumed default (fail-closed toward disclosure): the entry **is** required → add a new **Section 3.22** to `docs/legal/gdpr-policy.md` mirroring the LIA: lawful basis Art. 6(1)(f) with a pointer to the LIA path, purposes (operate the Soleur LinkedIn Company Page; consume aggregate-only Page Insights), recipients (LinkedIn Ireland; Microsoft Ireland for the K-bis verification custody), the aggregate-only consumption boundary, and the Art. 17 carve-out cross-reference (Privacy Policy §8.1 / DPD §10.3) — marked in-cell as draft pending counsel confirmation, with the file's `Last Updated`/`Amended` header lines updated per its own convention. If the auditor rules not-required, add nothing and record the ruling citation on #15093 instead.

3.4 Re-check collision pre-merge: re-run the open-PR overlap check for `docs/legal/gdpr-policy.md` and `knowledge-base/legal/article-30-register.md` (PRs #14811, #8626, #15098 were OPEN at planning time, unrelated scope per the operator's collision gate); our edits are additive in-cell corrections in different sections — confirm no textual overlap before merge.

### Phase 4 — PR hygiene

4.1 PR #15103 title and body use "Ref #15093", "Ref #15094", "Ref #15095" — **no** "Closes"/"Fixes"/"Resolves" or any auto-close keyword anywhere in title or body (learning 2026-06-05: a close keyword in PR-body prose auto-closes the tracker). None of the three issues is fully closed by this PR (#15093 item 1 remains operator-only; #15094/#15095 code fixes are own-cycle).

4.2 The PR description names both probe script paths (so each issue's early-close condition stays greppable, per both issue bodies) and states explicitly that `linkedin-community.sh` is deliberately untouched in this PR.

### Phase 5 — Post-merge sweeper enrollment (same session, after merge to main)

5.1 Verify both probe scripts exist on main: `git fetch -c http.version=HTTP/1.1 origin main` then `git show origin/main:scripts/followthroughs/<name>.sh` for each (the directive must point at the script now committed on main).

5.2 Verify neither issue body already carries a `soleur:followthrough` directive, then add to each body, **UNFENCED, opener at column 0** (the sweeper skips fenced directives — #4200/#7490):

- #15094: `<!-- soleur:followthrough script=scripts/followthroughs/linkedin-escape-little-text-15094.sh earliest=2027-03-31T00:00:00Z -->`
- #15095: `<!-- soleur:followthrough script=scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh earliest=2027-01-31T00:00:00Z -->`

(`earliest=` anchored to each issue's re-eval date per the operator's direction; full ISO-8601 UTC form per the convention's directive-fields table. No `secrets=` clause — the probes hold no credentials.)

5.3 Add the `follow-through` label to both issues (verified to exist in the repo label set on 2026-12-31) — the sweeper enumerates by label and never parses bodies; both currently carry only `deferred-scope-out`.

5.4 Verify enrollment with a read-only dry run: `gh workflow run scheduled-followthrough-sweeper.yml -f dry_run=true`, then read the run log — expect each directive parsed and the `earliest` gate recognized (skip-until 2027-01-31 / 2027-03-31), **not** "no directive" and **not** a fence error. (A run on any ref but main never comments or closes; dry_run posts nothing.) Note: because `earliest` is anchored to the re-eval dates, the sweeper does not auto-close early — early close relies on the fixing PR pinning the probe path (greppable), exactly as both issue bodies specify.

5.5 Enrollment-time live probe run (added 2027-01-01 per review-panel finding, architecture seat): after merge, run each probe ONCE from the main checkout with `LINKEDIN_COMMUNITY_SCRIPT` unset — `bash scripts/followthroughs/linkedin-escape-little-text-15094.sh; echo rc=$?` and the 15095 equivalent — assert exit 5 with the expected `FOLLOWTHROUGH-PROBE ... verdict=ACTION_REQUIRED` first line at enrollment time (the defect is live at merge), and record the result as a comment on each tracker. The standing CI live-binding row asserts only the contract-valid verdict (rc in {0,3,5}, never 1) so it keeps passing after the own-cycle fix lands.

## Files to Create

- `scripts/followthroughs/linkedin-escape-little-text-15094.sh` (mode 100755)
- `scripts/followthroughs/linkedin-escape-little-text-15094.test.sh`
- `scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh` (mode 100755)
- `scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.test.sh`
- `knowledge-base/project/plans/2026-12-31-feat-linkedin-followthrough-probes-lia-audit-plan.md` (this plan)
- `knowledge-base/project/specs/feat-one-shot-probes-lia-gdpr-15093/tasks.md`
- `knowledge-base/project/specs/feat-one-shot-probes-lia-gdpr-15093/decision-challenges.md`

## Files to Edit

- `scripts/test-all.sh` — two `run_suite` registrations (Phase 1.4)
- `knowledge-base/legal/legitimate-interest-assessments/2026-05-19-linkedin-org-page-lia.md` — in-cell mirror-sentence narrowing + per-bullet annotations + dated audit note (Phase 2)
- `docs/legal/gdpr-policy.md` — new Section 3.22 + header date lines, only if the compliance-auditor ruling (or the recorded assumed default) requires the entry (Phase 3)

Read-only references (no edit planned): `knowledge-base/legal/article-30-register.md` (audit reference; any register-side inaccuracy found routes to the compliance auditor, not edited here), `plugins/soleur/skills/community/scripts/linkedin-community.sh` (**deliberately untouched** — probe-only mandate), `.github/workflows/scheduled-followthrough-sweeper.yml` (no new secrets to wire).

## Scope Check

### Ask Mapping

Asks quoted verbatim from the operator brief (ARGUMENTS); origin `[brief]`.

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Land follow-through probe scripts for open issues #15094 and #15095 under scripts/followthroughs/ (with .test.sh siblings per repo convention), per knowledge-base/engineering/operations/runbooks/followthrough-convention.md step 5" [brief] | Phase 1.1-1.4 / Files to Create (4 probe+suite files) | mapped |
| 2 | "The scripts probe/detect only — do NOT edit linkedin-community.sh itself; the code fixes stay in each issue's own cycle" [brief] | Phase 1.5-1.6 / AC4 | mapped |
| 3 | "(2) audit each remaining section-(vi) bullet of knowledge-base/legal/legitimate-interest-assessments/2026-05-19-linkedin-org-page-lia.md against the PA15 row (g) clauses (1)-(7) in knowledge-base/legal/article-30-register.md and correct inaccuracies in cell" [brief] | Phase 2 / Files to Edit (LIA) | mapped |
| 4 | "(3) confirm with the compliance auditor whether Processing Activity PA15 requires a LinkedIn balancing entry in docs/legal/gdpr-policy.md (zero 'LinkedIn' occurrences at HEAD) and add it if required" [brief] | Phase 3 / Files to Edit (gdpr-policy.md) | mapped |
| 5 | "Complete open issue #15093 items 2 and 3 ONLY (item 1 is operator-only — live LinkedIn UI access — and is out of scope)" [brief] | — (item 1) | descoped — justification: the brief itself excludes item 1 as operator-only live third-party-surface access; no plan item may serve it |
| 6 | "Post-merge, same session: add the UNFENCED, column-0 <!-- soleur:followthrough script=scripts/followthroughs/<name>.sh earliest=<ISO-UTC> --> sweeper directives to the bodies of #15094 and #15095 (earliest anchored to each issue's re-eval date: 2027-03-31 and 2027-01-31 respectively)" [brief] | Phase 5.1-5.4 / AC8 | mapped |
| 7 | "PR body: use 'Ref #15093', 'Ref #15094', 'Ref #15095' — NOT 'Closes'" [brief] | Phase 4 / AC7 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `scripts/followthroughs/linkedin-escape-little-text-15094.sh` | "Land follow-through probe scripts for open issues #15094 and #15095 under scripts/followthroughs/" | asked (ask 1) |
| `scripts/followthroughs/linkedin-escape-little-text-15094.test.sh` | "(with .test.sh siblings per repo convention)" | asked (ask 1) |
| `scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh` | "Land follow-through probe scripts for open issues #15094 and #15095" | asked (ask 1) |
| `scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.test.sh` | "(with .test.sh siblings per repo convention)" | asked (ask 1) |
| `scripts/test-all.sh` edit (two `run_suite` lines) | — | inferred — justification: an unregistered suite runs in no gate (the #7942 class); registration in `scripts/test-all.sh` is the enforcement contract that makes the operator-directed `.test.sh` siblings load-bearing rather than decorative |
| LIA `2026-05-19-linkedin-org-page-lia.md` edit | "audit each remaining section-(vi) bullet … and correct inaccuracies in cell" | asked (ask 3) |
| `docs/legal/gdpr-policy.md` edit (Section 3.22, conditional) | "confirm with the compliance auditor whether Processing Activity PA15 requires a LinkedIn balancing entry in docs/legal/gdpr-policy.md … and add it if required" | asked (ask 4) |
| Plan file / `tasks.md` / `decision-challenges.md` | — | inferred — justification: pipeline artifacts required by the one-shot return contract and by technical-ruling-delegation.md ("Persist every decision as a row … in knowledge-base/project/specs/<branch>/decision-challenges.md"); without them the planning phase has no durable output |
| `follow-through` label addition (Phase 5.3) | — | inferred — justification: the sweeper enumerates by label and never parses bodies (followthrough-convention.md); without the label the operator-directed directive (ask 6) is invisible and P1/P2 cannot hold |
| Stable first stdout line + env target-path override (Phase 1.1/1.3 mechanisms) | — | inferred — justification: preflight Check 10's discoverability contract requires a literal matchable local probe command, and the mutation suites require fixture targeting; both are enforcement contracts the probe must satisfy to be verifiable at all |
| Exit-code contract 0/5/3 never 1 (Phase 1.1-1.2) | — | inferred — justification: recorded as a pending technical row in decision-challenges.md (row 1) for CTO ruling; the assumed default follows the convention's human-gated pairing pattern so a defect-present state never reads as a probe regression |

### Split Assessment

- Subsystems touched: 3 — `scripts`, `knowledge-base`, `docs` (first-segment roots; no `apps/<x>` or `plugins/<x>` root is touched)
- Planned files: 10 (7 created + 3 edited) | Estimated changed lines: ~1060 total, of which ~450 are planning artifacts (plan + tasks + decision-challenges) that ride along in every pipeline PR; product diff ≈ 610 lines across 8 files
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the operator directed "One PR (operator-directed 2026-12-31) combining two follow-ups"; on product diff alone (3 roots, 8 files, ~610 lines) every threshold is under, and the >800 total is dominated by mandatory planning artifacts, not product growth. The operator's single-PR direction is recorded as an operator (scope) ruling in decision-challenges.md.

## Acceptance Criteria

- **AC1** — `scripts/followthroughs/linkedin-escape-little-text-15094.sh` exists, is committed mode 100755 (`git ls-files -s`), and against the current-HEAD `linkedin-community.sh` exits 5 (defect present) with the stable `FOLLOWTHROUGH-PROBE …` first line; against a fixed fixture it exits 0; against a missing target file it exits 3.
- **AC2** — `scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh` exists, mode 100755, exits 0 only when BOTH item signatures are absent (partial fix → 5, never 0), exits 3 on missing/unrecognizable target.
- **AC3** — Both `.test.sh` siblings are registered in `scripts/test-all.sh` via `run_suite` and green locally; `scripts/followthrough-exec-bit.test.sh`, `scripts/followthrough-predicate-parity.test.sh`, and `scripts/lint-followthrough-varq-ban.sh` are green on the new files.
- **AC4** — `git diff` for this PR shows **zero** changes to `plugins/soleur/skills/community/scripts/linkedin-community.sh`.
- **AC5** — Every remaining LIA §(vi) bullet carries a dated in-cell audit verdict (mirrored / LIA-local / withdrawn-mirrored / verified-pre-corrected) against PA15 row (g) clauses (1)-(7); the header mirror sentence no longer claims LIA-local bullets are mirrored; the balancing outcome and Conclusion are byte-unchanged.
- **AC6** — `docs/legal/gdpr-policy.md` either gains a Section 3.22 LinkedIn/PA15 balancing entry marked draft-pending-counsel (with header date lines updated) or #15093 carries a comment citing the compliance auditor's not-required ruling; the decision-challenges row records which occurred.
- **AC7** — PR #15103 title and body contain "Ref #15093", "Ref #15094", "Ref #15095" and no auto-close keyword directed at these issues.
- **AC8** — Post-merge: #15094 and #15095 bodies each carry exactly one UNFENCED column-0 `soleur:followthrough` directive pointing at the on-main script path with `earliest=2027-03-31T00:00:00Z` / `earliest=2027-01-31T00:00:00Z` respectively; both issues carry the `follow-through` label; the sweeper dry-run log shows both directives parsed with the earliest gate recognized (no "no directive", no fence error).

## Domain Review

**Domains relevant:** Legal/Compliance, Engineering | Product: none

Reviewed-Coverage: sequential-fallback — depth-1 harness, no subagent spawn available; domain assessments performed inline by the planning orchestrator against the plan content and the cited records.

### Legal/Compliance

**Status:** reviewed (inline, sequential-fallback)
**Assessment:** The plan's legal-record edits are in-cell mirror-accuracy corrections mandated by the binding 2026-12-31 CLO ruling on PR #15084 (recorded in #15093). They narrow an overbroad mirror claim; they do not weaken any recorded safeguard, do not touch the balancing outcome or Conclusion (AC5 enforces byte-unchanged), and follow the register's own correction precedent (negative entries retained, corrected in place). Item 3's require/not-require question is explicitly reserved to the compliance auditor; the assumed default (draft entry, marked pending counsel) is fail-closed toward disclosure and reversible. No new processing activity is introduced; no Art. 9 data; no Art. 30 trigger beyond the PA15 record already maintained.

### Engineering

**Status:** reviewed (inline, sequential-fallback)
**Assessment:** The probes reuse the existing sweeper substrate (no new workflow, cron, or secret), follow the followthrough-convention header/exit/credential contract, satisfy the standing gates (exec-bit index mode, predicate parity, varq-ban lint), and carry mutation suites registered in `test-all.sh`. The detect-only scope (AC4) keeps the counsel-gated classification of the predecessor PR intact. Main residual risk: signature drift if `linkedin-community.sh` is refactored — handled by exit 3 (CANNOT ESTABLISH), never a vacuous 0. [2027-01-01 REVIEW-PANEL CORRECTION (#15103): the panel DEMONSTRATED textual signature drift reading exit 0 (false auto-close) — e.g. a defect-preserving sed-\& refactor reads d1=0 while still mangling; the CTO therefore ruled DESIGN=A (behavioral extract-and-eval) plus extraction-integrity, trailing-comment, and tool-precondition must-fixes, under which this sentence's claim holds. See decision-challenges.md rows 7-11.]

### Product/UX Gate

**Tier:** NONE — no user-facing surface. The mechanical UI-surface override does not fire: no path in Files to Create/Edit matches the UI-surface term list or the `components/**/*.tsx` / `app/**/page.tsx` / `app/**/layout.tsx` escalation globs (files are `scripts/`, `knowledge-base/legal/`, `docs/legal/`).

## User-Brand Impact

- **If this lands broken, the user experiences:** a follow-through tracker auto-closed while the defect it tracks is still live — e.g. the next announcement post on the public Soleur LinkedIn Company Page again going out with mangled mention markup (`@[Name](urn:...)` rendered as literal text) or a silent-2xx false "Post created successfully" that the content-publisher cron cannot detect — or, in the opposite failure direction, a tracker that never evaluates because its directive was fenced or unlabeled.
- **If this leaks, the user's data is exposed via:** no user-data surface is touched; the exposure vector is the public repository's legal documents — an inaccurate mirror claim left standing in the LIA would misstate Art. 32 safeguards to any reader, including a supervisory authority.
- **Brand-survival threshold:** none — reason: this PR is docs-only legal-record correction plus read-only detection scripts; it mutates no production surface, holds no credential, and touches no user-data path (`linkedin-community.sh` deliberately untouched, AC4). (Scope-out bullet per plan Phase 2.6 Step 3: threshold none, reason as stated — [2027-01-01 REVIEW-PANEL CORRECTION (#15103): the original bullet claimed the diff touches no canonical sensitive path; that is imprecise — `apps/web-platform/lib/legal/legal-doc-shas.ts` matches SENSITIVE_PATH_RE's `apps/web-platform/lib/(legal|auth)/` alternative. The threshold-none conclusion stands on the actual grounds: the change is a one-line SHA literal, byte-verified against sha256(docs/legal/gdpr-policy.md), consumed by the fail-closed required check `check-tc-document-sha.sh`, and LEGAL_DOC_SHAS is drift-only for non-T&C docs; security-sentinel was carried at review regardless.]

## Observability

```yaml
liveness_signal:
  what:    "scheduled-followthrough-sweeper.yml daily run executes each enrolled probe and posts its verdict as a comment on the tracker issue"
  cadence: "daily sweep; per-probe wall-clock cap 300 s (timeout -k 10)"
  alert_target: "tracker issue comment (PASS/FAIL/ACTION REQUIRED/CANNOT ESTABLISH heading)"
  configured_in: ".github/workflows/scheduled-followthrough-sweeper.yml + issue-body soleur:followthrough directive"
error_reporting:
  destination: "probe stdout/stderr (last 4 KB) captured by the sweeper and posted as the tracker comment"
  fail_loud: "any read failure or unrecognizable signature exits 3 (CANNOT ESTABLISH) — never a silent 0; suite failures redden the CI test-scripts shard"
failure_modes:
  - mode: "probe false-PASS (vacuous 0) auto-closes a tracker whose defect is unfixed"
    detection: ".test.sh vacuity rows (missing file → 3, unrecognizable signature → 3, partial fix → 5) + grade-the-grader rows"
    alert_route: "CI test-scripts shard (run_suite registration in scripts/test-all.sh)"
  - mode: "probe never runs (fenced/indented directive, missing follow-through label, non-100755 index mode)"
    detection: "post-merge sweeper dry-run log shows directive parsed + earliest gate; scripts/followthrough-predicate-parity.test.sh; scripts/followthrough-exec-bit.test.sh"
    alert_route: "sweeper run log / CI test-scripts shard"
  - mode: "target file refactored so signatures no longer match"
    detection: "probe exits 3 (CANNOT ESTABLISH) with reason printed"
    alert_route: "tracker issue comment on every sweep until resolved"
logs:
  where: "GitHub Actions run log for scheduled-followthrough-sweeper.yml; probe output mirrored into tracker comments"
  retention: "per GitHub Actions defaults; tracker comments persist on the issues"
discoverability_test:
  command: "bash scripts/followthroughs/linkedin-escape-little-text-15094.sh | head -n 1"
  expected_output: "FOLLOWTHROUGH-PROBE"
```

(The #15095 probe declares the analogous discoverability line `bash scripts/followthroughs/linkedin-silent-2xx-fetch-filter-15095.sh | head -n 1` → `FOLLOWTHROUGH-PROBE`. Both commands start with the allowlisted verb `bash`, run in well under the 15 s cap, are not suite-shaped, and print a literal whitespace-free token that is a substring of the first stdout line. `credentials_required` is deliberately omitted — the field is optional and a declaration would make Check 10 skip execution; the probes hold no credentials.)

## Guard Contract

The deliverable includes two detection probes whose exit 0 auto-closes a tracker — assertion-based controls over a live file — so this section carries one entry per probe. Matrix written before the guard, derivable from the design.

### Guard 1 — `linkedin-escape-little-text-15094.sh` (mention-markup mangling detector)

**Property.** The probe exits 0 (close #15094) only when `cmd_post_content()` in `plugins/soleur/skills/community/scripts/linkedin-community.sh` no longer routes commentary through an escaper that mangles Little Text mention markup `@[Name](urn:...)`; every other measurable state exits 5 (defect present) or 3 (cannot establish) — never a vacuous 0.

**Assembly.** The chokepoint is the single committed file `plugins/soleur/skills/community/scripts/linkedin-community.sh` at repo HEAD as checked out by the sweeper: the `escape_little_text()` function body (member D1) and its call site inside `cmd_post_content()` (member D2). Both members flow through one read of that file; the probe evaluates both signatures from that single read, so a half-read cannot pass. The assembly is the file-read chokepoint, not the current member list — a refactor that moves the escaper to a helper file still flows through the same single read of the dispatch file only if the call site remains in `cmd_post_content()`; a move that breaks the read path exits 3, never 0.

**Mutation matrix** (edits to the target file that MUST drive the probe non-0):

| # | Mutation | Required verdict |
|---|---|---|
| 1 | Reintroduce unconditional `[`/`]`/`(`/`)` escapes in `escape_little_text()` after a fix (defect restored) | exit 5 |
| 2 | Escaper fixed, but `cmd_post_content()` commentary re-routed through `escape_little_text()` (second member added after a compliant first) | exit 5 |
| 3 | `escape_little_text()` or `cmd_post_content()` deleted entirely (guard's own dispatch / population empty) | exit 3, never 0 |
| 4 | Both functions renamed beyond signature recognition | exit 3, never 0 |

**Harness rows.** Suite edit that MUST drive the `.test.sh` RED: a fixture stub that exits without draining its stdin (SIGPIPE row, #13308) and a counter moved inside a `$( )` subshell (conservation row). [2027-01-01 REVIEW-PANEL CORRECTION (#15103): both rows are not applicable — the probes read files via cat, never stdin, and run_probe redirects probe stdout to a file, not a pipe; delivered instead: instrument self-test, grade-the-grader neutered-fail() copy, ctl rows incl. a substring-absence control, MIN_PASSES floors at exact counts.] Must-PASS inputs that are NOT the canonical fixture: (a) the current-HEAD file (defect present) → exit 5 with the ACTION REQUIRED line and exact stdout line count; (b) a fixed fixture differing from canonical only in the escaper lines → exit 0.

**Anchor.** The probe compares the live file against signatures pinned in the probe itself; a single diff editing both the probe's signatures and the target file would prove consistency, not integrity — mitigated by PR-time code review of the committed probe and by `.test.sh` fixtures that are independent copies, not derived from the live file at suite runtime.

**Threat model.** accidental drift (renames, refactors, reformatting) — accepted evasion: a fix that removes mention-markup support entirely reads as fixed (exit 0) and correctly closes the tracker. Deliberate evasion (editing the probe to always exit 0) is outside the accidental-drift model and is caught by PR review plus the suite's grade-the-grader rows; under accidental drift a hole that only deliberate evasion opens needs just its name, which is recorded here.

### Guard 2 — `linkedin-silent-2xx-fetch-filter-15095.sh` (silent-2xx + no-inbound-filter detector)

**Property.** The probe exits 0 (close #15095) only when BOTH tracked signatures are absent from `linkedin-community.sh`: S1 (unconditional success print in `cmd_post_content()` with no result check and no read-back) and S2 (unqualified "no inbound filter needed" claim in `cmd_fetch_activity()` with no inbound filter implemented); a partial fix exits 5, never 0.

**Assembly.** Same chokepoint file, read once; two members (S1 in `cmd_post_content()`, S2 in `cmd_fetch_activity()`), both evaluated from the single read. S2's absence is defined disjunctively per the issue's own fix definition: an implemented inbound filter OR an honest re-documentation of the comment both count as absent.

**Mutation matrix:**

| # | Mutation | Required verdict |
|---|---|---|
| 1 | Restore the unconditional "Post created successfully." print with no result check (S1 reintroduced) | exit 5 |
| 2 | Fix S1 only, leave the S2 claim standing (second member after a compliant first; partial fix) | exit 5, never 0 |
| 3 | `cmd_post_content()` or `cmd_fetch_activity()` deleted (guard's own dispatch) | exit 3, never 0 |
| 4 | S2 comment re-worded to an unqualified no-filter claim in different words while no filter exists (evasion of the literal grep) | exit 5 (signature matches the claim class, not one literal string) |

**Harness rows.** Suite edit that MUST drive the suite RED: stub exiting without draining stdin; must-PASS non-canonical input: an honestly re-worded comment (no unqualified claim, no filter) → S2 counts absent, contributing toward exit 0 when S1 is also absent — this row pins that the contract permits the issue's own "honestly re-document" fix.

**Anchor.** As Guard 1: signatures pinned in the committed probe; fixtures independent of the live file; PR-time review is the integrity anchor.

**Threat model.** accidental drift — accepted evasions: none beyond Guard 1's; the literal-grep evasion (row 4) is explicitly NOT accepted and is a matrix row. [2027-01-01 REVIEW-PANEL CORRECTION (#15103, CTO ruling): matrix row 4 holds only as AMENDED — contraction-class and otherwise-unrecognized claim-comment shapes exit 3 (CANNOT ESTABLISH), never 0; claim-vocabulary absence alone never contributes toward exit 0; an honest re-doc counts absent only via a positive safeguard marker.] Deliberate evasion out of scope, caught by review + grade-the-grader.

## GDPR / Compliance Gate

The gate fires on subject matter: this plan edits Art. 30 register-adjacent legal records (the LIA), the GDPR policy, and enrolls trackers over a production posting script. Advisory output (advisory-only; not legal advice):

1. The LIA corrections must not weaken any recorded safeguard or alter the balancing outcome — enforced by AC5 (Conclusion byte-unchanged) and by routing anything conclusion-touching to the compliance auditor.
2. Item 3's entry decision is reserved to the compliance auditor (`soleur:legal-clo`); the depth-1 planning run records it as pending with an assumed default (Phase 3.2-3.3) rather than deciding it unilaterally.
3. No new processing activity, no Art. 9 special-category data, no new Art. 30 row is introduced by this PR; PA15's existing record is the reference, not the subject of new processing.
4. No Critical finding (Art. 9 / missing lawful basis / new Art. 30 trigger) arises from this plan's own changes, so no `compliance-posture.md` Active Items write or `compliance/critical` issue is prompted by this gate; the standing PA15 counsel-review items remain tracked in the LIA's own "Outstanding counsel-review items" section.

## Encryption Posture

No trigger — recorded explicitly so the deepen-plan §4.10 detection read has a section to find. Files to Create/Edit match none of the trigger patterns (no `.tf`, no `supabase/migrations/*.sql`, no `cloud-init`/`docker-compose` YAML, no filename containing tls/ssl/crypto/cipher/byok/ssh/kex/keyward/stunnel with a code extension, no `sshd_config`, no `scripts/encryption-posture-ledger.json`), and the plan introduces no persistent store, no cross-component/network connection, and no crypto/TLS/SSH change: the probes are read-only greps over a committed file, hold no credentials, and open no socket. Nothing to declare; no PQC posture arises.

## Task Design

No trigger — recorded explicitly per the task-design gate's detection table. Files to Create/Edit include no `.github/workflows/*.yml`, no `schedule:`/`on:` trigger block added to an existing workflow, no Inngest function file, no `CHECK_REGISTRY` key or arming record, no `cron.schedule(`, no host scheduler entry, no `setInterval(` daemon, and no `.tf` emitting a workflow. The `scripts/test-all.sh` `run_suite` edit registers test suites in the existing CI shard — it is not an autonomous-task surface in the detection table, and the probes run under the already-existing daily sweeper, which this plan does not create or modify. No `- task:` items arise.

## IaC / ADR-C4 Gates

No trigger for either. IaC (plan Phase 2.8): no new server, service, cron substrate, secret, vendor account, or persistent runtime process — the sweeper workflow already exists and needs no new `secrets=` wiring (the probes hold no credentials), so no Terraform routing arises. ADR/C4 (plan Phase 2.10): no ownership/tenancy boundary move, no new substrate or integration pattern, no resolver/dispatch/trust-boundary change, and no reversal or extension of an existing ADR — the ask reuses the existing follow-through mechanism, so a competent engineer reading only the existing ADRs + C4 would not be misled after this ships. (C4 completeness read performed inline: external actors/systems touched — LinkedIn as an already-modeled external system, GitHub Actions sweeper as existing substrate — no new element, edge, or `view include` line arises; the derived-cardinality gate `plugins/soleur/test/c4-count-parity.test.sh` is unaffected because no count-bearing edge changes.)

## Alternative Approaches Considered

| Alternative | Disposition |
|---|---|
| Edit `linkedin-community.sh` in this PR to fix the defects | Rejected — both issues scope the code fixes to their own cycles; a `.sh` edit would reclassify the counsel-gated docs-only predecessor PR #15084 |
| `earliest=` set to the filing date so the sweeper auto-closes early on fix | Rejected — operator-directed: `earliest` anchored to each issue's re-eval date (2027-03-31 / 2027-01-31); early close relies on the fixing PR pinning the probe path so it stays greppable, per both issue bodies. Recorded as an operator (schedule) row in decision-challenges.md |
| Exit 1 (FAIL) while the defect is present | Not assumed — the human-gated pairing pattern (0 once done, 5 until then, never 1) fits a tracker whose close is verified but whose remediation is own-cycle; recorded as a pending technical row (assumed default: 0/5/3, never 1) for CTO ruling |
| Fold #15088's test-scripts shard hardening into this PR | Acknowledged, not folded — separate concern, own cycle (Open Code-Review Overlap) |
| Defer the gdpr-policy entry decision entirely to the quarterly review | Not assumed — fail-closed default drafts the entry marked pending-counsel; the auditor ruling can still reverse it before or at the review |

## Sharp Edges (verification pass)

- Directive placement is the load-bearing field: UNFENCED, column-0, single-line form verified against `sweep-followthroughs.sh` `parse_directive()`; a fenced directive enrols nothing (#4200/#7490).
- The `follow-through` label is mandatory on pre-existing issues — the sweeper enumerates by label, never parses bodies; both issues currently lack it (label verified to exist in the repo label set).
- `earliest=` uses the full ISO-8601 form (`2027-03-31T00:00:00Z`), not a bare date.
- Probes never gate an exit code on `: "${VAR:?msg}"` (exit 1 = FAIL confusion; lint-enforced) and never name the retired Sentry credential anywhere under `scripts/followthroughs/`.
- Exec bit is asserted on the INDEX (`git ls-files -s` mode 100755), not the worktree (#6435).
- Suites judge exit code AND full stdout; stubs drain input; SIGPIPE ignored (#13308); `-eq` counters; one write site per expectation; grade the grader (#12698).
- PR body carries no auto-close keyword in title or body (learning 2026-06-05) — "Ref", never "Closes".
- The main checkout is detached and dirty — all git work stays inside this worktree; `git fetch` uses `-c http.version=HTTP/1.1`; GitHub API EOFs are retried.
- Collision re-check pre-merge against open PRs #14811/#8626/#15098 naming the legal files (operator gate note 2026-12-31T23:50Z; re-verified OPEN at planning time).
- AC greps that scope over `knowledge-base/` exclude this plan and `tasks.md` (they quote the search patterns in prose); identifier attributions (line numbers 459/535/581/695, register line 335, LIA lines 123-141) were re-read from the declaration lines at HEAD, not copied from issue prose.

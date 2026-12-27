# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-03-fix-pull-request-target-actions-policy-plan.md
- Status: complete
- cto_spawns=1 (pre-plan ruling from the parent session; the planning subagent's own CTO consults are recorded in decision-challenges.md)

### Errors
- iac-plan-write-guard flagged "out-of-band" wording; reworded, no opt-out.
- plan-sharp-edges.md (275 KB) read by heading index plus the relevant entries only.
- R8 misfiled as technical, then reclassified as taste.
- markdownlint MD022/MD032 fixed; an ERR-trap gap (set -u) replaced by an EXIT trap plus a completion flag.

### Decisions
- The static guard (scripts/lint-actions-event-policy.py) is the sole control, because any event policy lifts GitHub's default block repo-wide (measured 2026-12-03: dev-ledger-reconcile started while only the CLA policy existed).
- The canonical JSON matches live policies 20687 and 20709 exactly; --apply uses PUT with the full body.
- Policy drift files its own issue, Sentry reports error on any probe non-success, and the token is passed via a mode-0600 file.
- Cut: --dry-run, the C4 edit, and most of the ADR addendum. Kept: CODEOWNERS rows (R10) and a separate issue title (R11).

### Components Invoked
soleur:plan, soleur:plan-review, soleur:deepen-plan; CTO, terraform-architect, spec-flow-analyzer, repo-research, learnings, functional-discovery, framework-docs, security-sentinel, observability, test-design, DHH/Kieran/simplicity reviewers.

## Live state (operator-authorized 2026-12-03)
- Policy 20687 allow-pull_request_target-cla and policy 20709 allow-pull_request_target-dev-ledger-reconcile were created around 10:00Z; CLA checks verified green.

### Work phase (2026-12-03)

- Implemented via 3 parallel subagents; commits e0153448c1 (docs), 2c9eb06c16 (CI wiring), 2ba4eaf5be (scripts + tests).
- Verified by lead: lint OK (3 declare pull_request_target, 2 policies), no-arg exit 64, live read-only `--check` verdict=clean, CODEOWNERS count 4, orphan lint rc 0.
- Local affected gate: REFUSED rc=4 (apps/web-platform node_modules absent; `npm ci` OOM-killed, rc 137). Operator directed: rely on CI instead of local tests. Local runs stopped.
- Deviation: the policy-drift issue body points to the README for rollback instead of printing `gh api -X DELETE` (ADR-282 2026-10-15 addendum; enforced by token-drift-workflow-causes.test.sh R1).

### Review phase (2026-12-03) — dedup ledger (panel SHA fd1312807a)

Design pass: simplicity + architecture (no mechanism deleted). Panel: 11 seats (security, structural, test-design, code-quality, pattern, history, user-impact, performance, data-integrity, agent-native, semgrep-sast). Scan gate `ok findings=28 unscannable=0` excluding scripts/test-all.sh (unscannable on main too, #13222); 1 PR-introduced finding = intentional SC2016.

| # | Finding | Seats | Sev | Disposition |
|---|---|---|---|---|
| 1 | apply.sh missing #7797 xtrace refusal (CI lint-bot-statuses red) | CI | P1 | fix inline |
| 2 | `--check` norm keeps 5 fields; unknown widening live key reads clean | code-quality, data-integrity, security, structural B4 | P2 | fix inline + test row |
| 3 | Drift issue never closed on clean; one title for drift vs unverifiable | pattern, agent-native | P2 | fix inline |
| 4 | Drift comments claim pwn-request exposure (false under repo-wide lift) | simplicity | P2 | fix inline |
| 5 | Rollback text: deleting one policy re-blocks (false) | architecture | P3 | fix inline |
| 6 | test suite: fail() self-check reports via fail(); first-item-only lint rows; --check lacks enforcement/target/exclude/include/empty-live rows | test-design | P2 | fix inline |
| 7 | step-order T4 has no in-suite must-FAIL control; loose if: pins; TITLE pin not comment-stripped | test-design | P2/P3 | fix inline |
| 8 | Dedupe `gh issue list \| head` without pipefail → silent duplicate filing; shared error slug | code-quality, pattern | P3 | fix inline |
| 9 | Issue step lacks timeout-minutes | performance | P3 | fix inline |
| 10 | gh host/config not pinned (GH_HOST, GH_CONFIG_DIR, enterprise tokens) | security | P3 | fix inline |
| 11 | Detail response id/source_type not checked vs list entry | security | P3 | fix inline |
| 12 | Merge keys `<<` skip duplicate check | security, structural | P3 | fix inline (fail closed) |
| 13 | Lint REMEDY printed for file-shape failures; lacks Hold line | user-impact, agent-native | P3 | fix inline |
| 14 | Lint vacuity exits 1 not 2 | pattern | P3 | fix inline |
| 15 | required-checks.txt member list stale | architecture | P3 | fix inline |
| 16 | No AP-register row for AP-001 exception | architecture | P3 | fix inline |
| 17 | Claims say "workflows" — guard covers entry-point `on:` only; residual paths (admin bypass, default-branch change, org required workflows, probe gap) undocumented | architecture, structural | P3 | fix inline (README) |
| 18 | ADR-282 citation overstated (rule = ADR-282 2026-10-15 addendum + token-drift-workflow-causes.test.sh R1) | history | P2 | fix inline |
| 19 | CSafeLoader when available | performance | P3 | fix inline |
| 20 | GH_TOKEN_FILE "0600" documented, not checked; minted token not revoked | pattern | P3 | fix inline (reword / comment) |
| 21 | Policy rename never settles; policy ids go stale | data-integrity, pattern | P3 | fix inline (README) |
| 22 | Non-default-base fork PR runs base copy (user-impact P2-1) | user-impact | — | REFUTED: GitHub changelog 2025-11-07, effective 2025-12-08 — workflow file always from default branch |
| 23 | Config-only probe can't see startup_failure from GitHub semantics change | user-impact | P2 | defer → issue (new capability, needs actions:read) |
| 24 | ci.yml wiring of lint step unpinned | architecture | P3 | fix inline (test row) |
| 25 | Simplifications: drop --apply, email-subject rewrite, dup canonical validation, dead lint branches | simplicity | P3 | decline: operator-repeatable apply kept; fail-closed branches kept |
| 26 | Merge-freeze drift filed under Post-MVP milestone | user-impact | P3 | decline: email+Sentry still page |
| 27 | Collision risk test-all.sh / model.c4 with open PRs | history | info | rebase at ship |

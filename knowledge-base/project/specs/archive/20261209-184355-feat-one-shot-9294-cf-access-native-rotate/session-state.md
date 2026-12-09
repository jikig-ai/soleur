# Session State

## Plan Phase

- Plan file: knowledge-base/project/plans/2026-12-08-feat-cf-access-deploy-token-native-rotate-plan.md
- Status: complete
- Plan artifact: complete (selector=branch)
- Technical-ruling gate: PASS (18 rows)

### Errors

- Opus weekly limit exhausted until 2026-12-13; every subagent runs on sonnet.

### Decisions

- Salvage only four files from the abandoned feat-9294-rotation-prep WIP (mint script, rotate test, runbook, tunnel.tf comment); the other hunks already merged in #13382.
- The re-date of the four cf-access-deploy-token-mint trio-baseline rows (2026-12-15 to 2027-01-31) goes in a sibling baseline/ADR-only PR-0, because the census admits a re-date only in a diff touching just those files.
- Keep the DEPLOY_TOKEN_UUID literal plus a membership parity check against tunnel.tf (CTO ruling); keep read_rotate_token as a separate copy of read_mint_token (CTO ruling).
- No _PREV name staged; apply-mode Doppler write probe on both holders before the POST (CTO Q3, Q4).

### Components Invoked

soleur:plan, soleur:deepen-plan, soleur:engineering:cto, code-simplicity-reviewer, kieran-rails-reviewer, dhh-rails-reviewer, security-sentinel, learnings-researcher, test-design-reviewer (all sonnet)

## Operator Constraints

- Hold: Operator-authorizes: run the rotation. The rotation needs the operator's typed go naming the exact command; values are never printed.
- Merge order: PR-0 (re-date), then #13751 (hygiene), then this PR, by 2026-12-12 (fallback: the two-PR id swap).
- Merging this PR rotates nothing.

## Review Round 1 — dedup ledger (panel SHA 49646964e7, tier `aggregate pattern`, 12 seats)

Structural-cause roll-up: every P2 on the script traces to one cause, the post-POST window where the new secret
lives only in the script process (write-timeout misdiagnosis raised by 5 seats, no retry, SIGPIPE, no-verdict
recovery, digest-mismatch restore direction). Fixed as one class: `write-timeout` cause, one retry, `PIPE` in the
trap, a `say` helper, and compare-first runbook branches. All findings pr-introduced and fixed inline unless marked.

| # | Sev | Finding | Seats | Disposition |
|---|-----|---------|-------|-------------|
| 1 | P1 | pipe-guard red: rotate jq pass-through shim unlisted, PJ_TRIPLES 438 vs derived 439 | code-quality (lead-verified) | fixed: exempt pass-through row, PJ_TRIPLES=439 |
| 2 | P2 | a killed or timed-out holder write was classed write-refused ("secret lost") | security, data-integrity, structural, code-quality, architecture | fixed: cause=write-timeout, compare-first recovery |
| 3 | P2 | no retry on a post-POST holder write | performance | fixed: one retry per holder |
| 4 | P2 | SIGPIPE not ignored after the POST | security, data-integrity | fixed: trap PIPE plus `say` helper |
| 5 | P2 | token `expires_at` never read | user-impact, pattern, architecture | fixed: `token_expires_at=` line; runbook step 4 with /refresh (whether /rotate renews it is unverified) |
| 6 | P2 | a disabled (leaked) token was refused | architecture | fixed: revoke-now accepts it, prints note=token-disabled; re-enabling is a separate step (Cloudflare docs) |
| 7 | P2 | digest-mismatch restore could overwrite the only copy | data-integrity | fixed: canary holder 1 first |
| 8 | P2 | leaked-path step 3 contradicted the partial-write bullets | data-integrity | fixed |
| 9 | P2 | write-probe-failed recovery missing from the runbook | pattern | fixed |
| 10 | P2 | runbook agent-parity labels, step 4/5 commands, --apply timeout guidance | agent-native | fixed |
| 11 | P2 | post-POST refusals did not say whether a rotation occurred | agent-native | fixed: occurred=maybe or yes |
| 12 | P2 | emits() arms could not reject; QUIT untested; `timeout -s KILL` unpinned | test-design | fixed (the QUIT trap mutant is a visible skip on bash 5.3, which ignores QUIT at startup) |
| 13 | P2 | durations row at the 4000 floor; no per-suite bound | performance, code-quality | fixed: 60000 estimate, _SUITE_BOUNDS 600 |
| 14 | P2 | first-mint `--apply` has no UUID pin | structural | pre-existing, not fixed (first-mint refuses while the token exists) |
| 15 | P3 | pre-POST refusal slugs undocumented, no reverse coverage | pattern, structural | fixed: runbook table plus reverse-coverage row |
| 16 | P3 | compare recipe printed equal for two empty holders (zero-byte and newline forms) | data-integrity, lead | fixed, both forms |
| 17 | P3 | curl stub ignored flags; skew fixtures one-directional | test-design, security | fixed |
| 18 | P3 | gnu_date_ok on the revoke path; first-mint partial line lacked action= | architecture, pattern | fixed |
| 19 | P3 | stale Key Details, #12937 citation, frontmatter date, superseded markers, branch-only SHA | architecture, pattern, git-history | fixed |
| 20 | P3 | "empty body" wording while the code sends `{}` | code-quality | fixed |
| 21 | P3 | floor behind a helper, invisible to the vacuity gate (deferral ledger 48 against 47) | code-quality, lead gate run | fixed: inlined and promoted |
| 22 | P3 | no concurrency lock | data-integrity, user-impact | documented single-operator; no code |
| 23 | P3 | first-mint refusal text says to check the dashboard; ambient DOPPLER_TOKEN scope | agent-native, data-integrity | pre-existing, not fixed |
| 24 | P3 | Guard 1 misses heredoc or indirection decoys | structural | accepted: the runtime target check still blocks a wrong token |

Rows 2, 3 and 13 were superseded by round 2: a killed write is never retried, and the durations row is 100000.
Rows 14 and 23 are filed as #13830.

## Review Round 2 — fix round (9 seats on 49646964e7..e9b0962d16) and verification

| # | Sev | Finding | Seats | Disposition (8b4b1895b4 unless marked) |
|---|-----|---------|-------|-------------|
| 25 | P2 | the retry relabelled a killed write as write-refused when a later attempt failed fast | data-integrity, agent-native, performance, security, code-quality | fixed: no retry after rc 124/137 |
| 26 | P2 | compare printed differ on a failed read, read as "holder 1 has the new secret" | data-integrity | fixed: unreadable |
| 27 | P2 | digest-mismatch and no-verdict canary is meaningless during an --expires-at overlap | pattern, architecture | fixed: mode-aware recovery |
| 28 | P2 | readback-failed text lacked the equal branch | pattern | fixed |
| 29 | P2 | --apply worst case (810 s) exceeds a Bash-tool timeout | security, agent-native | fixed: detached run with a log |
| 30 | P2 | log filter hid note=token-disabled; refresh step had no recipe | user-impact, agent-native, architecture | fixed |
| 31 | P3 | post-POST timeout 60 s, names_of unbounded, timeouts unpinned, durations row low | performance, security, test-design, code-quality | fixed: 25 s, bounded, pinned, 100000 |
| 32 | P3 | leaked-path wording, step-5 recipe pipe, key-name coverage, probe recipe direction, dead floor_ok, comment control | several | fixed |
| 33 | P3 | census red at e9b0962d16 (mutant patterns spelled a doppler read shape) | fix agent | fixed |
| 34 | P3 | step-3 log filter drops the script's ::error recovery lines | verifier | filed #13839 (a fix after verification would escalate to a full panel) |

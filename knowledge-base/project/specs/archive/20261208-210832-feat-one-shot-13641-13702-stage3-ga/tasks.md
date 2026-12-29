# Tasks: feat-one-shot-13641-13702-stage3-ga

## Phase 1: Fix #13641 — AT4 Diagnostics & CI Fail-Fast (`plugins/soleur/test/kb-semantic.test.ts`)

- [x] 1.1 Write failing unit tests in `plugins/soleur/test/kb-semantic.test.ts` for `canResolveTransformers` (bare `@huggingface/transformers` fallback on `ERR_PACKAGE_PATH_NOT_EXPORTED` + all-miss `false`), `assertAt4TransformersAvailable` (CI fail-fast + local skip + present pass), and `formatAt4SubprocessFailure` (`probeExitCodes: true` mapping `3`/`4`/`5`, `probeExitCodes: false` no mislabel, `null` + `SIGKILL`, `error: ENOENT`, `<empty>`, and `2000`-char tail truncation)
- [x] 1.2 Implement `canResolveTransformers`, `assertAt4TransformersAvailable`, and `formatAt4SubprocessFailure`, and wire diagnostics into AT4's `run`, `strictRun` (`status === 0 || status === null`), and `probeRun` (`probeExitCodes: true`, including `JSON.parse` failure context)
- [x] 1.3 Run `bun test plugins/soleur/test/kb-semantic.test.ts` and verify local pass + `CI=true` fail-fast message clarity

## Phase 2: Implement #13702 Part 1 — LUKS Readiness Surfacing & Runbook §5

- [x] 2.1 Add opt-in `MON_SENTRY_DSN` (doppler stub) and `MON_SENTRY_BODY_FILE` (`-d` body-only capture in curl stub) to `apps/web-platform/infra/workspaces-luks-harness.sh` without changing default `MON_READYZ_BODY`
- [x] 2.2 Write failing tests in `apps/web-platform/infra/luks-monitor.test.sh` (all outside `[ -r /etc/default/luks-monitor ]`: direct `wl_probe_readyz` compact + spaced JSON scraping, pre-PR-3b `unknown` fallback, 4-var per-attempt reset, end-to-end `mon_run` `readyz_not_ready` logging + Sentry 4-tag JSON `jq -e`, green `SOLEUR_WORKSPACES_READYZ` 4-field line, static pin for `workspaces_luks_emit()` tags, and `workspaces-cutover.sh:775` 4-field `die` parity) and 1 regression row in `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh`
- [x] 2.3 Update `apps/web-platform/infra/workspaces-luks-emit.sh` (`wl_probe_readyz` pre-loop init, per-attempt reset, whitespace-normalized `body_c` 4-field `case` scraping, `export`, 4 additive `_wl_scrub`-wrapped `readyz_*` tags after `covered_inode_immutable` in `workspaces_luks_emit()`, and updated header comments)
- [x] 2.4 Update `apps/web-platform/infra/luks-monitor.sh` (`emit_readiness_and_die()` exports + `FAIL` log line, and append 4 fields to `SOLEUR_WORKSPACES_READYZ` preserving prefix anchor and `:481` `OK:` line) and `apps/web-platform/infra/workspaces-cutover.sh:775` (`app_canary` `die` message parity)
- [x] 2.5 Add the matching §5 worktree/transcript LUKS failure triage row to `knowledge-base/engineering/operations/runbooks/workspaces-luks-cutover-6604.md` (impersonal phrasing; zero `lint-infra-no-human-steps.py` violations)
- [x] 2.6 Update `EXPECTED_PASSES` and `LUKS_MONITOR_MIN_PASS` (`EXPECTED_PASSES - 2`) in `apps/web-platform/infra/luks-monitor.test.sh` and `WF_MIN_ASSERTIONS` in `apps/web-platform/infra/workspaces-luks-verify-workflow.test.sh`, then run all LUKS test suites

## Phase 3: Implement #13702 Part 2 — Canary `workspaces_writable` Assertion

- [x] 3.1 Update `apps/web-platform/infra/worktrees-luks-deploy.test.sh`: extend Test `6e` (`web-2` `http=503`) to assert `workspaces_writable=true`; add failing Test `6h` (`has_check == "true"` + `workspaces_writable:false` rolls back with `canary_worktrees_luks_failed`, logs `workspaces_writable=false`, emits Sentry, reaps `canary-*`, preserves prior `prod-*`); add failing Test `6i` (string `"workspaces_writable":"true"` and string `"worktrees_on_luks":"true"` fail closed)
- [x] 3.2 Update `worktrees_luks_canary_check` in `apps/web-platform/infra/ci-deploy.sh` to hoist `ws_wr` above `has_check`, standardize all 5 checks (`ws_wr`, `wt_luks`, `wt_wr`, `tr_luks`, `tr_wr`) on strict boolean `jq -r '.checks.<k> == true'`, require all 5 `true` when `worktrees_on_luks` is present, and log `workspaces_writable=${ws_wr}` immediately after `http=${http_code}` in both `WORKTREES_LUKS_CANARY: ok` and `DEPLOY_ROLLBACK` / `worktrees_luks_emit`
- [x] 3.3 Raise `MIN_PASS` in `apps/web-platform/infra/worktrees-luks-deploy.test.sh` to exact green pass count and run `bash apps/web-platform/infra/worktrees-luks-deploy.test.sh`

## Phase 4: Draft ADR-337 Stage 3 GA Launch Announcement (CMO Beat 2)

- [x] 4.1 Create `knowledge-base/marketing/distribution-content/2026-12-08-kb-semantic-stage3-hosted-ga.md` (`status: parked`, `publish_date: ""`, `channels: discord, x, linkedin-personal`, `pr_reference: "#13716"`) with `## Discord`, `## X/Twitter Thread` (1–3 labeled tweets `<= 280` weighted chars), `## LinkedIn Personal` (~1,300 chars, Jean Deruelle first-person), `## Founder Blog` (`### ` subheadings, do-not-submit-to-HN, General register, zero jargon, single plain-word link to `ADR-337` at end), and `## Hacker News`
- [x] 4.2 Run `bash scripts/lint-distribution-content.sh`, `bash plugins/soleur/skills/content-writer/scripts/blog-jargon-scan.sh`, `bun test plugins/soleur/test/distribution-content-format.test.ts`, and a direct parked-file `bun -e` verification (exact `CHANNEL_TO_SECTION` headings, zero relative `/blog/` links, weighted X tweet lengths `<= 280`, Discord `<= 2,000`, LinkedIn `<= 3,000`, zero banned jargon/phrases, and `isReadyDraft(...) === false`)

## Phase 5: Full Verification & Census Guards

- [x] 5.1 Run direct + census test suites: `kb-semantic.test.ts`, `distribution-content-format.test.ts`, `luks-monitor.test.sh`, `worktrees-luks-deploy.test.sh`, `workspaces-luks-freeze.test.sh`, `workspaces-luks-verify-workflow.test.sh`, `luks-monitor-install.test.sh`, `sentry-workspaces-luks-drift-alert-op-contract.test.ts`, `betterstack-send-failed-alert-mutation.test.sh`, `deadman-heartbeat-feeder.test.sh`, `guard-vacuity-floor.test.sh`
- [x] 5.2 Run linters: `python3 scripts/lint-shell-capture-exit.py`, `bash .claude/hooks/grep-q-pipe-guard.test.sh`, `python3 scripts/lint-infra-no-human-steps.py`, and `soleur:gdpr-gate` (work Phase 2 exit)

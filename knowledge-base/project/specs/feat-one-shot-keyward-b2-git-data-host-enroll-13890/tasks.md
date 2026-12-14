# Tasks: keyward slice B-2 (#13890)

Plan: `knowledge-base/project/plans/2026-12-14-feat-keyward-b2-wire-keyward-host-into-git-data-plan.md`
Rulings: `decision-challenges.md` (T1-T12, A1-A7, S4-S14, R1-R2, CPO N1-N4, plan-review PR-D1..D6 and PR-C1..C10; PR-C and deepen DP-D1..D5 rows supersede earlier ones where they conflict).
Local gate: ratchet lane (`PREPUSH_LANE_CONDITIONAL_TIMEOUT=3000 PREPUSH_LANE_BUDGET=3500`) plus the suites named per task; full battery = CI's required `test` check on the pushed head. Go env: `PATH=/var/tmp/claude-go/go/bin:$PATH GOPATH=/var/tmp/claude-go/gopath GOCACHE=/var/tmp/claude-go/cache GOTOOLCHAIN=local GOFLAGS=`, `-p 1`. Guards with `CLAUDE_PLUGIN_ROOT=<worktree>/plugins/soleur`. Never read `admin-full.key`, `admin-lock.key`, `age-identity.txt`, `$KEYWARD_HOME`, `~/.config/keyward`; tests use per-run tmp keys.

## 1. Setup

<!-- lint-infra-ignore start: Phase 0 probes are agent-run read-only control calls; the reboot route is the CI workflow git-data-host-reboot.yml -->
- 1.0 Surface probes (Phase 0): Hetzner primary-IP read and the reboot route's write tier (privileged-tier census), Sentry rule read by name, Better Stack read, names-only Doppler listing (`BETTERSTACK_LOGS_TOKEN`, `GIT_DATA_LUKS_KEY`), `terraform validate` on the real `hcloud_primary_ip` arguments.
<!-- lint-infra-ignore end -->
- 1.0a Request the operator's O1 recipient commit; commit an all-zero placeholder pin with a required test that fails on zeros (A5).

- 1.1 Re-measure `bash apps/web-platform/infra/git-data-userdata-budget.sh --json` on the branch head; record it.
- 1.2 Confirm B-3 (PR #13975) key names: Sentry rule `git-data-unavailable`, file `apps/web-platform/server/git-data-availability.ts`.
- 1.3 Count `workflow_dispatch` inputs in `apply-web-platform-infra.yml` (11 today, 13 after; cap 25) and its size (474,352 B; own ceiling 488,000 B; #8385 counter trigger 485,000 B, C10).

## 2. Tests first (RED) — Guard Contract matrices

- 2.1 Guard 1 pin format + filled-slot comparison rows.
- 2.2 Guard 2 budget `--min-headroom` rows and mirror parity.
- 2.3 Guard 3 preconditions lib rows + call-site census.
- 2.4 Guard 4 reopen runtime rows (exit 0, 2, 10-19, 124, 137, missing binary; single emission; status re-read).
- 2.5 Guard 5 key-form census (presence tests and `"%s"` inside `sh -c` PASS; every keyward-host call starts with `env -i PATH=… HOME=/nonexistent`; stub environ is exactly {PATH,HOME} with DOPPLER_TOKEN set in the caller; DP-D1).
- 2.6 Guard 6 re-hold rows: liveness files, the pin file, `keyward-enroll.{sh,service}`, non-literal pin read → ABORT.
- 2.7 Guard 7 rows GD7-1 (live tree) and GD7-2 (mutation rows) in the new `terraform-target-parity.test.ts` describe block (IP per-merge targeted, not excluded; server not per-merge; `refClosure` has no `hcloud_server.*`). The planned plan-shape fixture row (GD7-3) was removed in review.
- 2.7a Guard 8 bump-issue lifecycle rows (title sanitizer, `--limit 200`, label create, filer unreachable on a skipped producer; no `wontfix` branch).
- 2.8 Enroll wrapper rows (birth path, per-boot reprint only); readback rows; `publish-pinned-release.sh` rows; watcher dedupe rows; `enroll.go` phase-enrolled `age_r` rows.

## 3. keyward-host module (`apps/keyward/host`, `keyward-host.yml`)

- 3.1 #13942 item 1 code fix in `internal/enroll/enroll.go` + test; items 2-4 comments and wording.
- 3.2 `internal/wire/live_probe_test.go` (`//go:build liveprobe`).
- 3.3 `keyward-host.yml`: filled-slot mode, `chain-probe`, `publish` (job-level `contents: write`, `needs` all verify jobs; checks `repro` release-mode artifacts against the committed pin before any release call, C6; calls `scripts/lib/publish-pinned-release.sh`, C5; `environment: release-publish`, tags suffixed `-g<N>` from `apps/keyward/host/release-generation`, DP-D2); update the D5 assumption in `build.sh`; `apps/keyward/bin/keyward-window-line.ts` + test (PR-D1; `--commit <sha>` recipient check against the operator identity, DP-D4); explicit `.github/CODEOWNERS` lines (documentation only).
- 3.3a `plugins/soleur/test/keyward-host-publish-workflow.test.sh` (workflow shape of `publish` and `publish-git-data-assets.yml`).
- 3.4 Suites: `bash apps/keyward/host/test.sh`, `bash apps/keyward/host/build.test.sh`.

## 4. Liveness assets (T1)

- 4.1 `scripts/lib/publish-pinned-release.sh` + stub-`gh` test; `.github/workflows/publish-git-data-assets.yml` calling it under `environment: release-publish`, tags `-g<N>` from `modules/git-data-userdata/asset-generation` (DP-D2).
- 4.2 Module `{url, sha256}` keys via `filesha256()`; cloud-init `liveness_fetch` stage (explicit fail-closed `sha256sum -c`, boot continues).
- 4.3 Budget mirror update; strip-parity suite; rung-2 bound-set test.

## 5. Host wiring

- 5.1 `keyward_host_dl` stage; module pin `regex()`; `/var/lib/keyward` 0700.
- 5.2 `keyward-enroll.sh` + template `keyward-enroll@.service` (`reprint` instance per boot runs only the no-secret reprint when `enrolled.json` exists; `birth` instance runs the key-bearing enroll, started from runcmd with `systemctl start --no-block keyward-enroll@birth.service || emit launch_failed` after `luks_open`; `--deadline 1500s` with arithmetic test; TERM trap emits `class=signal reason=sigterm`; `op` tag; rc from `doppler run`, no `PIPESTATUS`; `Type=exec`, `RuntimeMaxSec=1700`, reopen unit's env lines incl. `KEYWARD_LABEL`, `sh -c` pipe inside `doppler run` with absolute paths; C3) + test.
- 5.3 Reopen dual path in `git-data-luks-reopen.sh` (`--deadline 60s`, `env -u … timeout -k 5 130`, `rc=0; … || rc=$?`, `phase keyward-unlock`, `KEYWARD_HOST_SHA256` re-check (`binary_mismatch`), `env -i` prefix (DP-D1), `kw_warn=1` on prd exit-19 rows (DP-D5), final `$LOG` line carrying keyward class on double failure, status re-read, `late_open`/`already_open`, one row emitted at the decision point before mount/identity, `mounted` row tagged `preopened`, `label`/`server_id` tags, `class=unparsed`; C4); `TimeoutStartSec` 300 → 430 with the arithmetic test; `KEYWARD_LABEL` `Environment=` in the reopen unit; render var in both callers.
- 5.4 Budget `--min-headroom 512` wired into the suite on the real render; re-measure with the real stanzas; if under 512 B apply the C9 fallback (gc set as pinned assets, `gc_fetch` stage, Guard 6 rows).
- 5.5 Suites: `git-data-luks-reopen.test.sh`, `git-data-emit.test.sh`, budget, rung-2 input-surface pin.

## 6. Network, dispatch, reboot, rehearsal

- 6.1 `hcloud_primary_ip.git_data_v4`; `public_net.ipv4`; per-merge `-target`; `non_store_types`; `terraform validate` + Guard 7 rows (verify provider argument set).
- 6.2 `scripts/lib/git-data-keyward-preconditions.sh` (order: assets, B-3 via `/health` `build_sha` (`b3_absent`/`b3_unverifiable`), primary-IP read + printed helper command (`pin_unreadable` on failure), 20-min window poll last; `plan_only` runs static checks once and exits 0; override bypasses only `no_window`; override audit per DP-D3: Sentry + Better Stack with actor/run_id/URL/reason before apply, UNAUDITED annotation + action-required issue on any sink failure, `audit_unsent` only if all three fail; input handling via `env:` only, `unpaired_reason` capped and stripped, `build_sha` regex + `--end-of-options` + ancestor-of-main check) + one unconditional step after plan/destroy-guard and before the anchor step in replace and create jobs; inputs `unpaired_replace`, `unpaired_reason` (`required: false`); `timeout-minutes` +30 on both jobs with S19 `need`; one replace-gate fixture row (server `update` with `public_net` → RED; no-op IP passes; IP `update` → `out_of_scope`); `git_data_primary_ipv4` output + per-merge summary line.
- 6.3 `scripts/lib/keyward-enroll-readback.sh` + step placed after pin-load and the readiness note (order test); ack deadline printed; also matches `keyward_enroll` error rows (early `::error::`), `::warning::` on timeout; `server_id` regex and `label` choice before SQL; `lint-betterstack-emitter-read.sh` entry.
- 6.4 `.github/workflows/git-data-host-reboot.yml` (`mode` verify/readback, refuse while birth < 1,700 s with no enroll row, no override, green only on a positive count) + test.
- 6.5 `git-data-rung2-rehearsal.yml`: B10 check (newest scheduled run succeeded ≤48 h, C7), readback in the evidence step, asset precondition, evidence assertions (no birth fatals, `keyward_enroll_ok`, keyward reboot), second-window print with 30-min timeout and teardown; rehearsal root `keyward_label = "rehearsal"`.
- 6.5a Sweep `git grep -ln 'hcloud_primary_ip\|public_net\|-target=\|git_data_host_replace\|git_data_host_create' -- tests plugins/soleur/test apps/web-platform/test scripts` and update every pinned suite.
- 6.6 Suites: `terraform-target-parity.test.ts`, `workflow-file-size.test.ts`, replace-gate tests, `test-git-data-boot-signal-poll.sh`, `git-data-rung2-rehearsal.test.sh`.

## 7. Sentry and watcher

- 7.1 Rules `git-data-keyward` (50), `git-data-keyward-hygiene` (9), `git-data-keyward-unpaired` (8), all `label eq prd`; fatal-list stages; `alert-reference.json`; new `apps/web-platform/test/sentry-git-data-keyward-op-contract.test.ts` (stage set-equality with emitters; each new frequency unused elsewhere in the root, taken-set check).
- 7.2 `scheduled-keyward-host-watch.yml` (gate-override marker; regex-token titles, `--body-file`; `heartbeat` job `needs: [watch, chain-probe]`, `if: always()`) + test; cron monitor + `sentry-monitor-iac-parity.test.ts`; `scheduled_keyward_host_watch` in `local.cron_monitor_alert_unrouted` (two-PR rule; routing on the evidence PR).
- 7.3 Suites: `scripts/sentry-alert-reference-gate.sh`, op-contract test, parity test.

## 8. Records

- 8.1 Ledger rows (`scripts/encryption-posture-ledger.json`) + `python3 scripts/lint-encryption-posture.py`.
- 8.2 C4 edges + `scripts/regenerate-c4-model.sh`; `c4-model-freshness.test.sh`, `c4-count-parity.test.sh`.
- 8.3 ADR-341 amendment; ADR-231 addendum + ceiling comment (C10); runbook T5 deadlock exits (C8) and breach-triage routing; `article-30-register.md` PA-36 amendment effective at O5 and `compliance-posture.md` Keyward DPA line (gdpr-gate); README §Host client/§Operating; runbooks (incl. the Rollback recipes, run once in a scratch worktree); expenses row; CQA-V1/V2.

## 9. Operator recipient and pin

- 9.1 Wait for the operator's O1 commit to `apps/keyward/host/recipient.txt` (never written by an agent).
- 9.2 Copy the filled-slot job's printed pin into `apps/keyward/host/keyward-host.sha256`; CI filled-slot comparison green.

## 10. Ship

- 10.1 `python3 scripts/lint-infra-no-human-steps.py --changed`; check commit authors.
- 10.2 PR body: first line states what the merge does to production; `Closes #13762`, `Closes #13890`, `Closes #13942` (operator's scope; dissent in decision-challenges T12a); link to the `action-required` tracking issue holding the Operator Handover; `## Changelog`; run `.claude/hooks/ship-operator-step-gate.sh` on the draft.
- 10.2a After merge: `gh workflow run scheduled-keyward-host-watch.yml` once and verify; confirm the four prereleases exist.
- 10.3 File the tracking issue for O3-O7 and link it from #13762 and #13890.

# Tasks: keyward slice B-2 (#13890)

Plan: `knowledge-base/project/plans/2026-12-14-feat-keyward-b2-wire-keyward-host-into-git-data-plan.md`
Rulings: `decision-challenges.md` (T1-T12, A1-A7, S4-S14, R1-R2, CPO N1-N4, plan-review PR-D1..D6 and PR-C1..C10; PR-C rows supersede earlier ones where they conflict).
Local gate: ratchet lane (`PREPUSH_LANE_CONDITIONAL_TIMEOUT=3000 PREPUSH_LANE_BUDGET=3500`) plus the suites named per task; full battery = CI's required `test` check on the pushed head. Go env: `PATH=/var/tmp/claude-go/go/bin:$PATH GOPATH=/var/tmp/claude-go/gopath GOCACHE=/var/tmp/claude-go/cache GOTOOLCHAIN=local GOFLAGS=`, `-p 1`. Guards with `CLAUDE_PLUGIN_ROOT=<worktree>/plugins/soleur`. Never read `admin-full.key`, `admin-lock.key`, `age-identity.txt`, `$KEYWARD_HOME`, `~/.config/keyward`; tests use per-run tmp keys.

## 1. Setup

- 1.0 Surface probes (Phase 0): Hetzner primary-IP read and the reboot route's write tier (privileged-tier census), Sentry rule read by name, Better Stack read, names-only Doppler listing (`BETTERSTACK_LOGS_TOKEN`, `GIT_DATA_LUKS_KEY`), `terraform validate` on the real `hcloud_primary_ip` arguments.
- 1.0a Request the operator's O1 recipient commit; commit an all-zero placeholder pin with a required test that fails on zeros (A5).

- 1.1 Re-measure `bash apps/web-platform/infra/git-data-userdata-budget.sh --json` on the branch head; record it.
- 1.2 Confirm B-3 (PR #13975) key names: Sentry rule `git-data-unavailable`, file `apps/web-platform/server/git-data-availability.ts`.
- 1.3 Count `workflow_dispatch` inputs in `apply-web-platform-infra.yml` (11 today, 13 after; cap 25) and its size (474,352 B; own ceiling 488,000 B; #8385 counter trigger 485,000 B, C10).

## 2. Tests first (RED) — Guard Contract matrices

- 2.1 Guard 1 pin format + filled-slot comparison rows.
- 2.2 Guard 2 budget `--min-headroom` rows and mirror parity.
- 2.3 Guard 3 preconditions lib rows + call-site census.
- 2.4 Guard 4 reopen runtime rows (exit 0, 2, 10-19, 124, 137, missing binary; single emission; status re-read).
- 2.5 Guard 5 key-form census (presence tests and `"%s"` inside `sh -c` PASS).
- 2.6 Guard 6 re-hold rows: liveness files, the pin file, `keyward-enroll.{sh,service}`, non-literal pin read → ABORT.
- 2.7 Guard 7 merge-apply plan-shape rows (fixture from `terraform show -json`) and the new `terraform-target-parity.test.ts` describe block (IP per-merge targeted, not excluded; server not per-merge; `refClosure` has no `hcloud_server.*`).
- 2.7a Guard 8 bump-issue lifecycle rows (title sanitizer, `--limit 200`, label create, filer unreachable on a skipped producer; no `wontfix` branch).
- 2.8 Enroll wrapper rows (birth path, per-boot reprint only); readback rows; `publish-pinned-release.sh` rows; watcher dedupe rows; `enroll.go` phase-enrolled `age_r` rows.

## 3. keyward-host module (`apps/keyward/host`, `keyward-host.yml`)

- 3.1 #13942 item 1 code fix in `internal/enroll/enroll.go` + test; items 2-4 comments and wording.
- 3.2 `internal/wire/live_probe_test.go` (`//go:build liveprobe`).
- 3.3 `keyward-host.yml`: filled-slot mode, `chain-probe`, `publish` (job-level `contents: write`, `needs` all verify jobs; checks `repro` release-mode artifacts against the committed pin before any release call, C6; calls `scripts/lib/publish-pinned-release.sh`, C5); update the D5 assumption in `build.sh`; `apps/keyward/bin/keyward-window-line.ts` + test (PR-D1).
- 3.4 Suites: `bash apps/keyward/host/test.sh`, `bash apps/keyward/host/build.test.sh`.

## 4. Liveness assets (T1)

- 4.1 `scripts/lib/publish-pinned-release.sh` + stub-`gh` test; `.github/workflows/publish-git-data-assets.yml` calling it.
- 4.2 Module `{url, sha256}` keys via `filesha256()`; cloud-init `liveness_fetch` stage (explicit fail-closed `sha256sum -c`, boot continues).
- 4.3 Budget mirror update; strip-parity suite; rung-2 bound-set test.

## 5. Host wiring

- 5.1 `keyward_host_dl` stage; module pin `regex()`; `/var/lib/keyward` 0700.
- 5.2 `keyward-enroll.sh` + `keyward-enroll.service` (per-boot unit runs only the no-secret reprint when `enrolled.json` exists; `--birth` path runs the key-bearing enroll from runcmd via `systemd-run --no-block` after `luks_open`; `Type=exec`, `RuntimeMaxSec=1700`, reopen unit's env lines incl. `KEYWARD_LABEL`, `sh -c` pipe inside `doppler run`, `PIPESTATUS`; C3) + test.
- 5.3 Reopen dual path in `git-data-luks-reopen.sh` (`--deadline 60s`, `env -u … timeout -k 5 130`, `rc=0; … || rc=$?`, status re-read, `late_open`/`already_open`, one row emitted at the decision point before mount/identity, `mounted` row tagged `preopened`, `label`/`server_id` tags, `class=unparsed`; C4); `TimeoutStartSec` 300 → 430 with the arithmetic test; `KEYWARD_LABEL` `Environment=` in the reopen unit; render var in both callers.
- 5.4 Budget `--min-headroom 512` wired into the suite on the real render; re-measure with the real stanzas; if under 512 B apply the C9 fallback (gc set as pinned assets, `gc_fetch` stage, Guard 6 rows).
- 5.5 Suites: `git-data-luks-reopen.test.sh`, `git-data-emit.test.sh`, budget, rung-2 input-surface pin.

## 6. Network, dispatch, reboot, rehearsal

- 6.1 `hcloud_primary_ip.git_data_v4`; `public_net.ipv4`; per-merge `-target`; `non_store_types`; `terraform validate` + plan-shape test (verify provider argument set).
- 6.2 `scripts/lib/git-data-keyward-preconditions.sh` (order: assets, B-3 via `/health` `build_sha`, primary-IP read + printed helper command, 20-min window poll last; `plan_only` runs static checks once and exits 0; override bypasses only `no_window`) + one unconditional step after plan/destroy-guard and before the anchor step in replace and create jobs; inputs `unpaired_replace`, `unpaired_reason` (`required: false`); `timeout-minutes` +30 on both jobs with S19 `need`; one replace-gate fixture row (server `update` with `public_net` → RED; no-op IP passes; IP `update` → `out_of_scope`); `git_data_primary_ipv4` output + per-merge summary line.
- 6.3 `scripts/lib/keyward-enroll-readback.sh` + step placed after pin-load and the readiness note (order test); ack deadline printed; `lint-betterstack-emitter-read.sh` entry.
- 6.4 `.github/workflows/git-data-host-reboot.yml` (`mode` verify/readback, refuse while birth < 1,700 s with no enroll row, no override, green only on a positive count) + test.
- 6.5 `git-data-rung2-rehearsal.yml`: B10 check (newest scheduled run succeeded ≤48 h, C7), readback in the evidence step, asset precondition, evidence assertions (no birth fatals, `keyward_enroll_ok`, keyward reboot), second-window print with 30-min timeout and teardown; rehearsal root `keyward_label = "rehearsal"`.
- 6.5a Sweep `git grep -ln 'hcloud_primary_ip\|public_net\|-target=\|git_data_host_replace\|git_data_host_create' -- tests plugins/soleur/test apps/web-platform/test scripts` and update every pinned suite.
- 6.6 Suites: `terraform-target-parity.test.ts`, `workflow-file-size.test.ts`, replace-gate tests, `test-git-data-boot-signal-poll.sh`, `git-data-rung2-rehearsal.test.sh`.

## 7. Sentry and watcher

- 7.1 Rules `git-data-keyward` (50), `git-data-keyward-hygiene` (9), `git-data-keyward-unpaired` (8), all `label eq prd`; fatal-list stages; `alert-reference.json`; new `apps/web-platform/test/sentry-git-data-keyward-op-contract.test.ts` (stage set-equality with emitters, root-wide frequency uniqueness).
- 7.2 `scheduled-keyward-host-watch.yml` (gate-override marker; `heartbeat` job `needs: [watch, chain-probe]`, `if: always()`) + test; cron monitor + `sentry-monitor-iac-parity.test.ts`.
- 7.3 Suites: `scripts/sentry-alert-reference-gate.sh`, op-contract test, parity test.

## 8. Records

- 8.1 Ledger rows (`scripts/encryption-posture-ledger.json`) + `python3 scripts/lint-encryption-posture.py`.
- 8.2 C4 edges + `scripts/regenerate-c4-model.sh`; `c4-model-freshness.test.sh`, `c4-count-parity.test.sh`.
- 8.3 ADR-341 amendment; ADR-231 addendum + ceiling comment (C10); runbook T5 deadlock exits (C8); README §Host client/§Operating; runbooks (incl. the Rollback recipes, run once in a scratch worktree); expenses row; CQA-V1/V2.

## 9. Operator recipient and pin

- 9.1 Wait for the operator's O1 commit to `apps/keyward/host/recipient.txt` (never written by an agent).
- 9.2 Copy the filled-slot job's printed pin into `apps/keyward/host/keyward-host.sha256`; CI filled-slot comparison green.

## 10. Ship

- 10.1 `python3 scripts/lint-infra-no-human-steps.py --changed`; check commit authors.
- 10.2 PR body: first line states what the merge does to production; `Closes #13762`, `Closes #13890`, `Closes #13942` (operator's scope; dissent in decision-challenges T12a); link to the `action-required` tracking issue holding the Operator Handover; `## Changelog`; run `.claude/hooks/ship-operator-step-gate.sh` on the draft.
- 10.2a After merge: `gh workflow run scheduled-keyward-host-watch.yml` once and verify; confirm the four prereleases exist.
- 10.3 File the tracking issue for O3-O7 and link it from #13762 and #13890.

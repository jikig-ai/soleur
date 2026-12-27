---
title: cloudflared PostQuantumStrict 15s install timeout, live follow-through API truncation, and phantom heredoc comments
date: 2026-12-10
category: infrastructure
module: apps/web-platform/infra/soleur-host-bootstrap.sh, scripts/followthroughs/cloudflared-pq-tunnel-13770.sh, scripts/tunnel-connector-census.test.sh
tags: [pqc, cloudflared, systemd, follow-through, github-api, guard-vacuity-floor]
issue: 13770
pr: 13910
---

# Learning: `cloudflared` PQ `TimeoutStartSec=15`, live follow-through API filters, and comment phantom heredocs

## Problem

Three concrete production and CI-gate failure modes surfaced during `#13770` (Cloudflare TLS 1.3 pinning and `web-2` `cloudflared` `PostQuantumStrict` tunnel enablement):

1. **Upstream `cloudflared service install` sets `TimeoutStartSec=15` with `defer removeTokenFile`.**
   Enabling `Environment=TUNNEL_POST_QUANTUM=true` via `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` without overriding `TimeoutStartSec` leaves the unit on upstream's 15-second start timeout. If QUIC (UDP/7844) PQ handshake falls back to HTTP/2 (TCP/7844) over >15s, systemd kills the start and `cloudflared`'s `removeTokenFile` cleanup deletes `/etc/cloudflared/token`, bricking the tunnel on fresh boot.
2. **Unfiltered `gh api .../actions/workflows/<wf>/runs?per_page=100` truncates silently against live repo history.**
   Unit tests with 2–5 stubbed runs pass cleanly, but the live repository already holds >200 `apply-web-platform-infra.yml` runs and >2,500 `scheduled-inngest-health.yml` runs. Fetching without server-side `branch=main&created=%3E%3D<date>` hits the pagination truncation guard (`exit 3`) immediately in production.
3. **Markdown backticked `<<TAG` inside shell comments trips `guard-vacuity-floor.test.sh`.**
   A comment in `scripts/tunnel-connector-census.test.sh` documenting `` `evidence<<CENSUS_EOF` `` matched `guard-vacuity-floor.test.sh`'s `heredoc_lines_of` scanner, causing it to treat the rest of the file (including `MIN_CASES`) as inside an unclosed heredoc and drop the suite's firing status.

## Solution

1. **Systemd drop-in timeout override (`0 B` `user_data` cost):** Added `TimeoutStartSec=60` alongside `Environment=TUNNEL_POST_QUANTUM=true` in `/etc/systemd/system/cloudflared.service.d/10-post-quantum.conf` authored in `apps/web-platform/infra/soleur-host-bootstrap.sh`, and verified both lines plus `0644` regular-file invariants in `STAGE=assert_baked`.
2. **Server-side filtered + bounded live API queries:** In `scripts/followthroughs/cloudflared-pq-tunnel-13770.sh`, passed `branch=main&status=completed&created=%3E%3D${EARLIEST_DATE}` for `apply-web-platform-infra.yml`, anchored the `scheduled-inngest-health.yml` query to `created=%3E%3D${REPLACE_READY_DATE}`, and evaluated a bounded newest-24 (`MAX_CENSUS_RUNS=24`) post-replace window with `timeout 30` and portable `python3` ISO-8601 epoch comparison.
3. **Avoid literal `<<` tokens in test comments:** Rephrased the comment in `scripts/tunnel-connector-census.test.sh` to `heredoc delimiter CENSUS_EOF`, verified all four `#13770` suites score `FIRES` in `scripts/guard-vacuity-floor.test.sh`.

## Prevention

- Whenever writing a systemd drop-in for a vendor-generated unit (`cloudflared service install`, etc.), inspect the vendor's generated unit template for short `TimeoutStartSec` / one-shot cleanup hooks (`removeTokenFile`).
- For every follow-through script that queries GitHub Actions workflow runs, pass server-side `branch=main&status=completed&created=%3E%3D<YYYY-MM-DD>` query params (and bound the evaluation window) instead of relying solely on client-side `jq` filtering over a capped page.
- After editing any shell test suite in `COVERED_DIRS`, run `bash scripts/guard-vacuity-floor.test.sh` (or inspect `heredoc_lines_of` coverage) and avoid literal `<<WORD` tokens inside prose comments.

## Session Errors

1. **`python3 - <<'PY' <<<"$step_log"` stdin collision in `cloudflared-pq-tunnel-13770.sh`:** The trailing here-string overwrote the heredoc on stdin, raising `SyntaxError`. Fixed by switching to `python3 -c '...' <<<"$step_log"`.
   **Prevention:** Never combine a heredoc (`<<'PY'`) and a here-string (`<<<`) on the same command; use `python3 -c '...' <<<"$var"` when feeding stdin via here-string.
2. **`scripts/lint-orphan-test-suites.sh` flagged new untracked test files before staging:** New test files were checked before `git add -N`.
   **Prevention:** Stage new test files (or `git add -N`) before running git-tracked inventory lints.
3. **`run-health-emit.sh --dir` unknown flag typo:** Passed `--dir` instead of `--run-dir`.
   **Prevention:** Check script `--help` or `run-health-schema.md` exact flags (`--run-dir`) before invoking.
4. **CI `lint-bot-statuses` caught missing `GH_ENTERPRISE_TOKEN` and `GITHUB_TOKEN` in `#7797` xtrace guard:** `cloudflared-pq-tunnel-13770.sh` only listed `GH_TOKEN` on first push; CI `lint-shell-trace-credential-refusal.py` failed. Fixed by checking all three tokens.
   **Prevention:** Run `python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main` locally before pushing any new shell script.
5. **CI `deploy-script-tests` caught `nic-wait-gate.test.sh` AC6 regression:** Splitting `soleur-boot-emit "$STAGE" fatal; exit 1` across two lines in `soleur-host-bootstrap.sh` broke AC6's single-line anchor. Fixed by keeping them on one line.
   **Prevention:** Run all consumer suites of `soleur-host-bootstrap.sh` (`nic-wait-gate.test.sh`, `doppler-download-error-channel.test.sh`, `soleur-host-bootstrap-observability.test.sh`) locally before pushing.
6. **Double `ZZ` suffix in `${jstart%%.*}Z` timestamp normalization:** Failed Case 15 when `jstart` already ended in `Z`. Fixed by passing raw ISO-8601 directly to `ts_to_epoch`.
   **Prevention:** Parse ISO-8601 timestamps with `datetime.fromisoformat(s.replace("Z", "+00:00"))` instead of string-slicing suffixes in bash.
7. **CI `lint-infra-no-human-steps.py` flagged imperative operator wording in `plan.md`:** A prose sentence in `## Downtime & Cutover` matched the manual-step regex. Fixed by rewording neutrally.
   **Prevention:** Run `python3 scripts/lint-infra-no-human-steps.py` locally after editing plans that describe infra cutover steps.
8. **Comment `` `evidence<<CENSUS_EOF` `` in `scripts/tunnel-connector-census.test.sh` tripped `guard-vacuity-floor.test.sh`:** `heredoc_lines_of` swallowed `MIN_CASES`. Fixed by rephrasing the comment.
   **Prevention:** Avoid literal `<<WORD` in shell test comments and verify firing status via `guard-vacuity-floor.test.sh`.
9. **Transient `review-scan-gate.sh` timeout under host load (`load=58.24/16`):** Timed out once on `scripts/test-all.sh`; succeeded cleanly on retry.
   **Prevention:** Rely on CI for heavy local mutation batteries when host load is contended and re-run targeted scan gates when transient load spikes clear.
